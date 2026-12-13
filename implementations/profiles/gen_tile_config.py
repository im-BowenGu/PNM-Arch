#!/usr/bin/env python3
"""Generate an OpenTile config/memory image from a small JSON spec.

This is a convenience image generator, not an HDL compiler, synthesizer,
place-and-route tool, or bitstream compiler.  Given a shape, an op, and a
deterministic weight/activation description, it writes the files the RTL
profile consumes:

  weights.hex  2*N*EFF weight words for node_mem, one 2-hex-digit byte per
               line in address order: gate rows first, then down rows.
  hidden.hex   N INT8 activation beats, one 2-hex-digit byte per line.
  config.hex   one config word (bit 0 = op, bit 1 = valid), the value written
               through the host write port to CFG_ADDR.
  expected.vh  localparams plus case functions for the exact expected gate,
               act, and output bytes.

The expected bytes use the tile's exact integer contract: ternary/presence
weight decode, signed INT8 activations, low byte of each accumulation, and the
down projection consuming the low byte of each gate result as a signed INT8.

Usage (from the repository root):

  python3 implementations/profiles/gen_tile_config.py \
    --spec implementations/profiles/specs/ternary_8x4.json \
    --out /tmp/tile_ternary

Spec fields (JSON object):

  N, EFF          positive integers (required)
  op              "ternary" (default) or "binpres"
  cas             node_mem read latency (default 1, >= 0)
  prefetch        read-ahead burst length (default 8, > 0)
  mem_depth       optional local memory depth; must be >= 2*N*EFF
  weights         {"mode": "pattern", "pattern": "bench"|"mixed"}
                  or {"mode": "explicit", "wu": [...], "wd": [...]}
  hidden          {"mode": "pattern", "pattern": "bench"}
                  or {"mode": "explicit", "values": [...]}

The "bench" weight pattern reproduces the original ternary testbench weight
bytes (wu = 01,02,00; wd = 01,02,01); the "mixed" pattern (01,02,00,04,FC)
makes the ternary and binary-presence ops differ on one image.  The bench hidden pattern
is the original 05,FD,7F,80 INT8 cycle.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

MIXED_WEIGHTS = (0x01, 0x02, 0x00, 0x04, 0xFC)
WEIGHT_PATTERNS = {
    # Reproduces tb_ternary_matvec_tile MODE 0 for the default 4x2 shape.
    "bench": {"wu": (0x01, 0x02, 0x00), "wd": (0x01, 0x02, 0x01)},
    # Bytes that are ternary 0 but binary-present (04, FC), and ternary -1 but
    # binary-present (02), so the two supported ops differ on one image.
    "mixed": {"wu": MIXED_WEIGHTS, "wd": MIXED_WEIGHTS},
}
HIDDEN_PATTERNS = {
    "bench": (0x05, 0xFD, 0x7F, 0x80),
}
OPS = ("ternary", "binpres")


class SpecError(ValueError):
    """Raised when the JSON spec is invalid."""


def _as_int(value, field):
    if isinstance(value, bool):
        raise SpecError("%s must be an integer" % field)
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        try:
            return int(value, 0)
        except ValueError:
            raise SpecError("%s must be an integer, got %r" % (field, value))
    raise SpecError("%s must be an integer, got %r" % (field, value))


def _positive_int(mapping, field, default=None):
    if field not in mapping:
        if default is None:
            raise SpecError("missing required field %s" % field)
        value = default
    else:
        value = mapping[field]
    value = _as_int(value, field)
    if value <= 0:
        raise SpecError("%s must be positive, got %d" % (field, value))
    return value


def _nonnegative_int(mapping, field, default):
    value = _as_int(mapping.get(field, default), field)
    if value < 0:
        raise SpecError("%s must be non-negative, got %d" % (field, value))
    return value


def _byte_list(values, length, field):
    if not isinstance(values, list):
        raise SpecError("%s must be a list" % field)
    if len(values) != length:
        raise SpecError("%s must contain %d words, got %d"
                        % (field, length, len(values)))
    out = []
    for index, value in enumerate(values):
        byte = _as_int(value, "%s[%d]" % (field, index))
        if not 0 <= byte <= 0xFF:
            raise SpecError("%s[%d] out of byte range: %d"
                            % (field, index, byte))
        out.append(byte)
    return out


def _pattern(mapping, field, patterns):
    if not isinstance(mapping, dict):
        raise SpecError("%s must be an object" % field)
    mode = mapping.get("mode", "pattern")
    if mode == "pattern":
        name = mapping.get("pattern", "bench")
        if name not in patterns:
            raise SpecError("%s.pattern must be one of %s, got %r"
                            % (field, sorted(patterns), name))
        return "pattern", patterns[name]
    if mode == "explicit":
        return "explicit", mapping
    raise SpecError("%s.mode must be 'pattern' or 'explicit', got %r"
                    % (field, mode))


def normalize_spec(raw):
    if not isinstance(raw, dict):
        raise SpecError("spec must be a JSON object")

    n = _positive_int(raw, "N")
    eff = _positive_int(raw, "EFF")
    op = raw.get("op", "ternary")
    if op not in OPS:
        raise SpecError("op must be one of %s, got %r" % (list(OPS), op))
    cas = _nonnegative_int(raw, "cas", 1)
    prefetch = _positive_int(raw, "prefetch", 8)

    total_words = 2 * n * eff
    mem_depth = _nonnegative_int(raw, "mem_depth", total_words)
    if mem_depth < total_words:
        raise SpecError("mem_depth must be >= 2*N*EFF = %d, got %d"
                        % (total_words, mem_depth))

    weight_mode, weights = _pattern(
        raw.get("weights", {}), "weights", WEIGHT_PATTERNS)
    if weight_mode == "pattern":
        wu = [weights["wu"][i % len(weights["wu"])] for i in range(eff * n)]
        wd = [weights["wd"][i % len(weights["wd"])] for i in range(n * eff)]
    else:
        wu = _byte_list(weights.get("wu"), eff * n, "weights.wu")
        wd = _byte_list(weights.get("wd"), n * eff, "weights.wd")

    hidden_mode, hidden = _pattern(
        raw.get("hidden", {}), "hidden", HIDDEN_PATTERNS)
    if hidden_mode == "pattern":
        values = hidden
        xv = [values[i % len(values)] for i in range(n)]
    else:
        xv = _byte_list(hidden.get("values"), n, "hidden.values")

    return {
        "N": n,
        "EFF": eff,
        "op": op,
        "cas": cas,
        "prefetch": prefetch,
        "mem_depth": mem_depth,
        "wu": wu,
        "wd": wd,
        "hidden": xv,
    }


def _tern(word):
    code = word & 0x03
    if code == 0x01:
        return 1
    if code == 0x02:
        return -1
    return 0


def _present(word):
    return 1 if word != 0 else 0


def _s8(byte):
    return byte - 0x100 if byte & 0x80 else byte


def build_image(raw):
    spec = normalize_spec(raw)
    n = spec["N"]
    eff = spec["EFF"]
    weight = _present if spec["op"] == "binpres" else _tern

    gate = []
    act = []
    for row in range(eff):
        acc = 0
        for col in range(n):
            acc += weight(spec["wu"][row * n + col]) * _s8(spec["hidden"][col])
        low = acc & 0xFF
        gate.append(low)
        act.append(low)

    out = []
    for row in range(n):
        acc = 0
        for col in range(eff):
            acc += weight(spec["wd"][row * eff + col]) * _s8(act[col])
        out.append(acc & 0xFF)

    return {
        "N": n,
        "EFF": eff,
        "op": spec["op"],
        "op_binpres": 1 if spec["op"] == "binpres" else 0,
        "cas": spec["cas"],
        "prefetch": spec["prefetch"],
        "mem_depth": spec["mem_depth"],
        "config_word": 0x02 | (1 if spec["op"] == "binpres" else 0),
        "weights": spec["wu"] + spec["wd"],
        "hidden": spec["hidden"],
        "gate": gate,
        "act": act,
        "out": out,
    }


def _hex_lines(words):
    return "".join("%02x\n" % word for word in words)


def _case_function(name, values):
    lines = [
        "function [7:0] %s;" % name,
        "    input integer idx;",
        "    begin",
        "        case (idx)",
    ]
    for index, value in enumerate(values):
        lines.append("            %d: %s = 8'h%02x;" % (index, name, value))
    lines.extend([
        "            default: %s = 8'h00;" % name,
        "        endcase",
        "    end",
        "endfunction",
    ])
    return "\n".join(lines)


def expected_header(image):
    lines = [
        "// Generated by gen_tile_config.py; do not edit.",
        "// op=%s N=%d EFF=%d CAS=%d PREFETCH=%d MEM_DEPTH=%d"
        % (image["op"], image["N"], image["EFF"], image["cas"],
           image["prefetch"], image["mem_depth"]),
        "localparam integer IMG_N = %d;" % image["N"],
        "localparam integer IMG_EFF = %d;" % image["EFF"],
        "localparam integer IMG_CAS = %d;" % image["cas"],
        "localparam integer IMG_PREFETCH = %d;" % image["prefetch"],
        "localparam integer IMG_MEM_DEPTH = %d;" % image["mem_depth"],
        "localparam integer IMG_OP_BINPRES = %d;" % image["op_binpres"],
        "localparam [7:0] IMG_CFG_WORD = 8'h%02x;" % image["config_word"],
        "",
        _case_function("img_expected_gate", image["gate"]),
        "",
        _case_function("img_expected_act", image["act"]),
        "",
        _case_function("img_expected_out", image["out"]),
        "",
    ]
    return "\n".join(lines)


def write_image(image, out_dir):
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    (out / "weights.hex").write_text(_hex_lines(image["weights"]))
    (out / "hidden.hex").write_text(_hex_lines(image["hidden"]))
    (out / "config.hex").write_text("%02x\n" % image["config_word"])
    (out / "expected.vh").write_text(expected_header(image))


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Generate an OpenTile node_mem/config image from a JSON spec")
    parser.add_argument("--spec", required=True, help="input JSON spec")
    parser.add_argument("--out", required=True, help="output directory")
    parser.add_argument("--quiet", action="store_true",
                        help="do not print the one-line summary")
    args = parser.parse_args(argv)

    try:
        with open(args.spec, "r", encoding="utf-8") as handle:
            raw = json.load(handle)
        image = build_image(raw)
        write_image(image, args.out)
    except (OSError, json.JSONDecodeError, SpecError) as exc:
        print("gen_tile_config: %s" % exc, file=sys.stderr)
        return 2

    if not args.quiet:
        print("gen_tile_config: op=%s N=%d EFF=%d weights=%d cfg=%02x -> %s"
              % (image["op"], image["N"], image["EFF"],
                 len(image["weights"]), image["config_word"], args.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
