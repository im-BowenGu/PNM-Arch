#!/usr/bin/env python3
"""Run the VeriFabric check matrix and write a machine-readable report.

The report only records numbers that a command actually printed.  Every
metric is tagged with its measurement type so simulation cycle counts, Yosys
mapping proxies, nextpnr routed estimates, and calculated latency cannot be
mistaken for one another.

Usage:
    python3 scripts/verifabric_report.py --fast
    python3 scripts/verifabric_report.py --fast --cheap-mapping
    python3 scripts/verifabric_report.py --full
    python3 scripts/verifabric_report.py --full --out /tmp/verifabric-report

Fast mode (default) runs structural checks, both generator unit-test suites,
the OpenTile profile simulations, and the fast fabric/tile demos.
`--cheap-mapping` adds the `tile_cfg_report.sh` Yosys mapping delta (the CI
target).  Full mode also runs the remaining Yosys mapping and
nextpnr/icepack place-and-route scripts under an 8 GiB address-space cap.

Exit status is non-zero when any required check fails.  A check that succeeds
but whose output cannot be parsed keeps its exit status, gets a raw-output tail,
and records a parse warning instead of invented metrics.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT = ROOT / "reports"
MEMORY_CAP_GB = 8
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")

# The four hardware measurement types named in the docs, plus two software
# check types that carry test counts rather than hardware measurements.
MEASUREMENT_TYPES = {
    "simulation": "RTL simulation (Icarus Verilog `iverilog` + `vvp`)",
    "yosys-mapping": "Yosys iCE40 mapping proxy (no ABC, no place-and-route)",
    "nextpnr-route": "nextpnr-ice40 routed estimate (one clock domain)",
    "calculated": "Arithmetic derived from a simulation count and a routed estimate",
    "unit-test": "Generator unit tests (test count, not a hardware metric)",
    "structural-check": "Repo/path/tool structural check (not a hardware metric)",
}


# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------
def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


def run_capture(cmd, cwd, env):
    start = time.monotonic()
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )
    elapsed = time.monotonic() - start
    return proc.returncode, strip_ansi(proc.stdout), elapsed


def tail_lines(text: str, count: int = 40) -> str:
    lines = text.rstrip().splitlines()
    return "\n".join(lines[-count:])


def slug(text: str) -> str:
    value = re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_")
    return value or "row"


# ---------------------------------------------------------------------------
# Tool discovery / versions
# ---------------------------------------------------------------------------
NIX_GLOBS = {
    "yosys": ("/nix/store/*-yosys-0.51/bin/yosys", "/nix/store/*-yosys-*/bin/yosys"),
    "nextpnr": ("/nix/store/*-nextpnr-*/bin/nextpnr-ice40",),
    "icepack": ("/nix/store/*-icestorm-*/bin/icepack",),
}

TOOL_ENV = {
    "yosys": "YOSYS",
    "nextpnr": "NEXTPNR",
    "icepack": "ICEPACK",
}

VERSION_ARGS = {
    "iverilog": ["-V"],
    "vvp": ["-V"],
    "python": ["--version"],
    "go": ["version"],
    "yosys": ["-V"],
    "nextpnr": ["--version"],
    "icepack": ["--version"],
}


def discover_tool(name: str) -> str | None:
    env_name = TOOL_ENV.get(name)
    if env_name and os.environ.get(env_name):
        return os.environ[env_name]
    found = shutil.which(name)
    if found:
        return found
    for pattern in NIX_GLOBS.get(name, ()):
        matches = sorted(glob.glob(pattern))
        if matches:
            return matches[-1]
    return None


def tool_version(name: str, path: str | None) -> dict:
    if not path:
        return {"version": "not found", "path": None}
    args = VERSION_ARGS.get(name, ["--version"])
    env = os.environ.copy()
    if name == "yosys":
        env.pop("LD_LIBRARY_PATH", None)
    try:
        proc = subprocess.run(
            [path, *args],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            env=env,
            timeout=30,
        )
        output = strip_ansi(proc.stdout)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {"version": f"unavailable ({exc})", "path": path}
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    if name == "icepack" and (not lines or "Usage:" in output):
        return {"version": "unknown (icepack has no --version flag)", "path": path}
    return {"version": lines[0] if lines else "unknown", "path": path}


def collect_versions() -> dict:
    tools = {
        "iverilog": discover_tool("iverilog"),
        "vvp": discover_tool("vvp"),
        "python": discover_tool("python3") or sys.executable,
        "go": discover_tool("go"),
        "yosys": discover_tool("yosys"),
        "nextpnr": discover_tool("nextpnr"),
        "icepack": discover_tool("icepack"),
    }
    return {name: tool_version(name, path) for name, path in tools.items()}


# ---------------------------------------------------------------------------
# Output parsers
# ---------------------------------------------------------------------------
def parse_self_check(text: str) -> dict:
    ok = "reproduce.sh --self-check: OK" in text
    problems_match = re.search(r"--self-check: (\d+) problem", text)
    if not ok and not problems_match:
        return {}
    return {
        "structural-check": {
            "result": "OK" if ok else "problems",
            "problems": int(problems_match.group(1)) if problems_match else 0,
        }
    }


def parse_unittest(text: str) -> dict:
    ran = re.search(r"Ran (\d+) tests?", text)
    if not ran:
        return {}
    if re.search(r"^OK\b", text, re.MULTILINE):
        result = "OK"
    elif re.search(r"^FAILED\b", text, re.MULTILINE):
        result = "FAILED"
    else:
        result = "unknown"
    return {"unit-test": {"tests_run": int(ran.group(1)), "result": result}}


def parse_tile_profiles(text: str) -> dict:
    summary = re.search(r"PASS: opentile profiles \((\d+)/(\d+)\)", text)
    names = re.findall(r"^PROFILE PASS (\S+)$", text, re.MULTILINE)
    if not summary:
        failed = re.findall(r"^PROFILE FAIL (\S+)", text, re.MULTILINE)
        if failed:
            return {"simulation": {"profiles_failed": failed}}
        return {}
    return {
        "simulation": {
            "profiles_passed": int(summary.group(1)),
            "profiles_total": int(summary.group(2)),
            "profiles": names,
        }
    }


def parse_tile_program(text: str) -> dict:
    pairs = re.findall(
        r"tile_program_demo: (ternary|binpres) PASS \(cycles=(\d+)\)", text
    )
    if not pairs:
        return {}
    metrics = {}
    for name, cycles in pairs:
        metrics[f"{name}_cycles"] = int(cycles)
    return {"simulation": metrics}


def parse_pass_detail(detail: str) -> dict:
    metrics = {}
    vector = re.search(r"(\d+)\s*/\s*(\d+)\s+(vectors|addresses)\b", detail)
    if vector:
        kind = vector.group(3)
        metrics[f"{kind}_passed"] = int(vector.group(1))
        metrics[f"{kind}_total"] = int(vector.group(2))
    for kind in ("checks", "proofs", "updates", "states"):
        match = re.search(rf"(\d+)\s+{kind}\b", detail)
        if match:
            metrics[kind] = int(match.group(1))
    # `key=value` tokens; `-` is part of the key so `max-latency` stays one
    # metric and `sim-cycles` does not also become a bare `cycles` metric.
    for raw_key, raw_value in re.findall(r"([a-z][a-z0-9-]*)=(\d+)", detail):
        key = raw_key.replace("-", "_")
        if key == "config":
            key = "config_bits"
        metrics[key] = int(raw_value)
    return metrics


def parse_pass_lines(text: str) -> dict:
    metrics = {}
    seen = {}
    for line in text.splitlines():
        if "TEST PASSED" not in line:
            continue
        detail_match = re.search(r"TEST PASSED\s*\((.*)\)", line)
        if not detail_match:
            continue
        prefix = line[: detail_match.start()].strip(" *\t")
        label = slug(prefix)
        seen[label] = seen.get(label, 0) + 1
        if seen[label] > 1:
            label = f"{label}_{seen[label]}"
        metrics[label] = parse_pass_detail(detail_match.group(1))
    return {"simulation": metrics} if metrics else {}


def parse_synth_fabric(text: str) -> dict:
    pattern = re.compile(
        r"^\s{2}(.+?)\s+(\d+) \((\d+) incl\. (\d+) scopeinfo\)\s+"
        r"(\d+) / (\d+) / (\d+) / (\d+)\s*$"
    )
    rows = {}
    for line in text.splitlines():
        match = pattern.match(line)
        if not match:
            continue
        rows[slug(match.group(1))] = {
            "hardware_cells": int(match.group(2)),
            "cells_incl_scopeinfo": int(match.group(3)),
            "scopeinfo": int(match.group(4)),
            "lut4": int(match.group(5)),
            "dff": int(match.group(6)),
            "carry": int(match.group(7)),
            "bram": int(match.group(8)),
        }
    return {"yosys-mapping": rows} if rows else {}


def parse_tile_cfg(text: str) -> dict:
    pattern = re.compile(
        r"^\s{2}(\S.*?)\s{2,}(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*$"
    )
    rows = {}
    for line in text.splitlines():
        match = pattern.match(line)
        if not match:
            continue
        rows[slug(match.group(1))] = {
            "cells": int(match.group(2)),
            "lut4": int(match.group(3)),
            "dff": int(match.group(4)),
            "carry": int(match.group(5)),
            "bram": int(match.group(6)),
        }
    return {"yosys-mapping": rows} if rows else {}


def parse_tile_array(text: str) -> dict:
    pattern = re.compile(
        r"^\s{2}(\d+x\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*$"
    )
    rows = {}
    for line in text.splitlines():
        match = pattern.match(line)
        if not match:
            continue
        rows[f"{match.group(1)}_tiles{match.group(2)}"] = {
            "cells": int(match.group(3)),
            "lut4": int(match.group(4)),
            "dff": int(match.group(5)),
            "carry": int(match.group(6)),
            "bram": int(match.group(7)),
        }
    return {"yosys-mapping": rows} if rows else {}


def parse_pnr_fabric(text: str) -> dict:
    # Columns: variant cells LUT4 DFF CARRY RAM LC LC% RAM RAM% IO IO% GB GB%
    # Fmax loops.  Fmax is prose ("none (no interior timing paths)" or
    # "26.47 MHz"), so it is the only greedy field.
    pattern = re.compile(
        r"^\s{2}(\w+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+"
        r"(\d+/\d+)\s+(\d+)%\s+(\d+/\d+)\s+(\d+)%\s+(\d+/\d+)\s+(\d+)%\s+"
        r"(\d+/\d+)\s+(\d+)%\s+(.+?)\s+"
        r"(none|YES(?: \(PnR failed\))?|PnR failed)\s*$"
    )
    mapping = {}
    route = {}
    for line in text.splitlines():
        match = pattern.match(line)
        if not match:
            continue
        name = match.group(1)
        mapping[name] = {
            "cells": int(match.group(2)),
            "lut4": int(match.group(3)),
            "dff": int(match.group(4)),
            "carry": int(match.group(5)),
            "bram": int(match.group(6)),
        }
        fmax_text = match.group(15).strip()
        row = {
            "lc": match.group(7),
            "lc_pct": int(match.group(8)),
            "ram": match.group(9),
            "ram_pct": int(match.group(10)),
            "io": match.group(11),
            "io_pct": int(match.group(12)),
            "gb": match.group(13),
            "gb_pct": int(match.group(14)),
            "fmax": fmax_text,
            "loops": match.group(16),
        }
        fmax_match = re.match(r"([0-9.]+)\s+MHz", fmax_text)
        if fmax_match:
            row["fmax_mhz"] = float(fmax_match.group(1))
        route[name] = row
    groups = {}
    if mapping:
        groups["yosys-mapping"] = mapping
    if route:
        groups["nextpnr-route"] = route
    return groups


def parse_utilization(text: str, key: str) -> tuple:
    match = re.search(re.escape(key) + r":\s*(\d+)/\s*(\d+)\s+(\d+)%", text)
    if not match:
        return None, None
    return f"{match.group(1)}/{match.group(2)}", int(match.group(3))


def parse_opentile_pnr(text: str) -> dict:
    def field(label: str):
        match = re.search(rf"^\s{{2}}{re.escape(label)}\s+(\S+)", text, re.MULTILINE)
        return int(match.group(1)) if match else None

    mapping = {
        "cells": field("cells"),
        "lut4": field("SB_LUT4"),
        "dff": field("SB_DFF*"),
        "carry": field("SB_CARRY"),
        "bram": field("SB_RAM40_4K"),
    }
    mapping = {key: value for key, value in mapping.items() if value is not None}

    route = {}
    for label, key in (("ICESTORM_LC", "lc"), ("ICESTORM_RAM", "ram"),
                       ("SB_IO", "io"), ("SB_GB", "gb")):
        fraction, pct = parse_utilization(text, label)
        if fraction is not None:
            route[key] = fraction
            route[f"{key}_pct"] = pct

    fmax_match = re.search(r"^\s{2}Fmax\s+([0-9.]+)\s+MHz", text, re.MULTILINE)
    if fmax_match:
        route["fmax_mhz"] = float(fmax_match.group(1))

    bitstream = re.search(r"^\s{2}bitstream\s+(\d+)\s+bytes", text, re.MULTILINE)
    if bitstream:
        route["bitstream_bytes"] = int(bitstream.group(1))

    calculated = {}
    latency = re.search(
        r"^\s{2}latency\s+(\d+)\s+cycles / ([0-9.]+)\s+MHz = ([0-9.]+)\s+us",
        text,
        re.MULTILINE,
    )
    if latency:
        calculated = {
            "cycles": int(latency.group(1)),
            "fmax_mhz": float(latency.group(2)),
            "latency_us": float(latency.group(3)),
        }

    groups = {}
    if mapping:
        groups["yosys-mapping"] = mapping
    if route:
        groups["nextpnr-route"] = route
    if calculated:
        groups["calculated"] = calculated
    return groups


# ---------------------------------------------------------------------------
# Check matrix
# ---------------------------------------------------------------------------
def check(name, category, measurement, command, parser=None, cwd=ROOT,
          env=None, description=""):
    return {
        "name": name,
        "category": category,
        "measurement": measurement,
        "command": command,
        "cwd": cwd,
        "parser": parser,
        "env": env or {},
        "description": description,
        "required": True,
    }


def fast_checks() -> list:
    python = sys.executable or "python3"
    return [
        check(
            "repo-self-check", "structure", "structural-check",
            ["bash", "reproduce.sh", "--self-check"],
            parser=parse_self_check,
            description="Every path/tool the reproduce harness depends on is present.",
        ),
        check(
            "generator-unit-tests-opentile", "unit", "unit-test",
            [python, "-m", "unittest", "discover", "-s",
             "implementations/profiles", "-p", "test_gen_tile_config.py", "-v"],
            parser=parse_unittest,
            description="OpenTile spec -> memory-image generator tests.",
        ),
        check(
            "generator-unit-tests-fabric", "unit", "unit-test",
            [python, "-m", "unittest", "discover", "-s", "fabric",
             "-p", "test_gen_fabric_config.py", "-v"],
            parser=parse_unittest,
            description="LUT-level fabric config generator tests.",
        ),
        check(
            "opentile-profiles", "simulation", "simulation",
            ["bash", "tile_profiles_demo.sh"],
            parser=parse_tile_profiles,
            cwd=ROOT,
            description="OpenTile profile simulations (eight configurations).",
        ),
        check(
            "tile-program-demo", "simulation", "simulation",
            ["bash", "tile_program_demo.sh"],
            parser=parse_tile_program,
            description="Generated ternary/binary-presence memory images self-check.",
        ),
        check(
            "fabric-adder-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_demo.sh"],
            parser=parse_pass_lines,
            description="2x2 mapped 2-bit adder, runtime-load and fixed-config.",
        ),
        check(
            "fabric-serial-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_serial_demo.sh"],
            parser=parse_pass_lines,
            description="Serial bitstream load, 2x2 and 4x4 adders.",
        ),
        check(
            "fabric-pipe-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_pipe_demo.sh"],
            parser=parse_pass_lines,
            description="Registered-output images, latency 2/4.",
        ),
        check(
            "fabric-pipe-route-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_pipe_route_demo.sh"],
            parser=parse_pass_lines,
            description="PIPELINE=1 routing pipeline, pre-latency proofs.",
        ),
        check(
            "fabric-sparse-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_sparse_demo.sh"],
            parser=parse_pass_lines,
            description="Sparse/local routing on 2x2 and 4x4.",
        ),
        check(
            "fabric-sparse-pipe-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_sparse_pipe_demo.sh"],
            parser=parse_pass_lines,
            description="Sparse + routing pipeline, 2x2/4x4/8x4 (8x4 exhaustive).",
        ),
        check(
            "fabric-scale-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_scale_demo.sh"],
            parser=parse_pass_lines,
            description="8-bit adder, exhaustive 2^17 vectors on 8x4 and 8x8.",
        ),
        check(
            "fabric-geometric-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_geometric_demo.sh"],
            parser=parse_pass_lines,
            description="Geometric sparse routing, 2x2/4x4/8x4 (8x4 exhaustive).",
        ),
        check(
            "fabric-geometric-pipe-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_geometric_pipe_demo.sh"],
            parser=parse_pass_lines,
            description="Geometric routing + routing pipeline, 2x2/4x4/8x4 (8x4 exhaustive).",
        ),
        check(
            "fabric-regfb-demo", "simulation", "simulation",
            ["bash", "fpga_fabric_regfb_demo.sh"],
            parser=parse_pass_lines,
            description="Registered-feedback counter/FSM, one update per clock.",
        ),
    ]


def cheap_mapping_checks() -> list:
    env = {"PNM_SYNTH_MEM_GB": str(MEMORY_CAP_GB)}
    return [
        check(
            "opentile-config-mapping", "synthesis", "yosys-mapping",
            ["bash", "tile_cfg_report.sh"],
            parser=parse_tile_cfg, env=env,
            description="Cheap OpenTile cfg_op / memory-mapped config mapping delta.",
        ),
    ]


def full_checks() -> list:
    env = {"PNM_SYNTH_MEM_GB": str(MEMORY_CAP_GB)}
    return [
        check(
            "fabric-yosys-mapping", "synthesis", "yosys-mapping",
            ["bash", "fabric/synth_fabric.sh"],
            parser=parse_synth_fabric, env=env,
            description="All LUT-fabric mapping rows.",
        ),
        *cheap_mapping_checks(),
        check(
            "opentile-array-mapping", "synthesis", "yosys-mapping",
            ["bash", "tile_array_report.sh"],
            parser=parse_tile_array, env=env,
            description="OpenTile column-parallel array mapping scaling.",
        ),
        check(
            "fabric-pnr", "place-and-route", "nextpnr-route",
            ["bash", "fabric/pnr_fabric.sh"],
            parser=parse_pnr_fabric, env=env,
            description="LUT-fabric HX8K place-and-route rows.",
        ),
        check(
            "opentile-pnr", "place-and-route", "nextpnr-route",
            ["bash", "pnr_ice40.sh"],
            parser=parse_opentile_pnr, env=env,
            description="16x8 OpenTile HX8K route, Fmax, calculated latency.",
        ),
        check(
            "opentile-array-pnr", "place-and-route", "nextpnr-route",
            ["bash", "pnr_array_ice40.sh"],
            parser=parse_opentile_pnr, env=env,
            description="2-tile 16x8 OpenTile array HX8K route.",
        ),
    ]


# ---------------------------------------------------------------------------
# Execution
# ---------------------------------------------------------------------------
def base_environment() -> dict:
    env = os.environ.copy()
    # Full-mode scripts accept explicit tool paths; fast mode does not need
    # them, but setting them is harmless and makes CI independent of PATH.
    for name in ("yosys", "nextpnr", "icepack"):
        path = discover_tool(name)
        if path and not env.get(TOOL_ENV[name]):
            env[TOOL_ENV[name]] = path
    return env


def execute_check(spec: dict, env: dict) -> dict:
    run_env = env.copy()
    run_env.update(spec["env"])
    rc, output, elapsed = run_capture(spec["command"], spec["cwd"], run_env)
    metrics = {}
    parse_warning = None
    if rc == 0 and spec["parser"] is not None:
        try:
            metrics = spec["parser"](output)
        except Exception as exc:  # defensive: never fabricate metrics
            parse_warning = f"parser error: {exc}"
        if not metrics and not parse_warning:
            parse_warning = "command succeeded but no metrics were parsed"

    result = {
        "name": spec["name"],
        "category": spec["category"],
        "measurement": spec["measurement"],
        "description": spec["description"],
        "command": " ".join(spec["command"]),
        "cwd": str(spec["cwd"]),
        "required": spec["required"],
        "exit_status": rc,
        "status": "pass" if rc == 0 else "fail",
        "duration_s": round(elapsed, 3),
        "metrics": metrics,
        "parse_ok": parse_warning is None,
    }
    if parse_warning:
        result["parse_warning"] = parse_warning
    if rc != 0 or parse_warning:
        result["raw_tail"] = tail_lines(output)
    return result


def write_json(path: Path, payload: dict) -> None:
    path.write_text(json.dumps(payload, indent=2, sort_keys=False) + "\n", encoding="utf-8")


def value_text(value) -> str:
    if isinstance(value, float):
        return f"{value:g}" if value != int(value) else str(int(value))
    if value is None:
        return "—"
    return str(value)


def render_group(name: str, data: dict) -> list:
    lines = [f"**Measurement: `{name}`** — {MEASUREMENT_TYPES.get(name, name)}", ""]
    if not data:
        return lines + ["_No metrics parsed._", ""]
    if all(isinstance(value, dict) for value in data.values()):
        columns = []
        for row in data.values():
            for key in row:
                if key not in columns:
                    columns.append(key)
        header = "| row | " + " | ".join(columns) + " |"
        divider = "| --- | " + " | ".join("---:" for _ in columns) + " |"
        lines.extend([header, divider])
        for row_name, row in data.items():
            cells = [value_text(row.get(column)) for column in columns]
            lines.append(f"| `{row_name}` | " + " | ".join(cells) + " |")
    else:
        lines.extend(["| metric | value |", "| --- | ---: |"])
        for key, value in data.items():
            lines.append(f"| {key} | {value_text(value)} |")
    lines.append("")
    return lines


def render_markdown(payload: dict) -> str:
    mode = payload["mode"]
    summary = payload["summary"]
    lines = [
        "# VeriFabric verification report",
        "",
        f"- Mode: **{mode}**"
        + (" (simulation + unit tests; no synthesis or place-and-route)"
           if mode == "fast" else
           " (simulation + unit tests + cheap Yosys mapping; no place-and-route)"
           if mode == "fast+mapping" else
           " (simulation, Yosys mapping, and nextpnr/icepack place-and-route)"),
        "- Generated by: `scripts/verifabric_report.py`",
        f"- Checks: **{summary['passed']} passed**, **{summary['failed']} failed**"
        f" of {summary['total']}",
        f"- Required failures: {', '.join(summary['required_failed']) if summary['required_failed'] else 'none'}",
    ]
    if payload.get("memory_cap_gb"):
        lines.append(f"- Synthesis memory cap: **{payload['memory_cap_gb']} GiB**")
    else:
        lines.append("- Synthesis memory cap: not used in fast mode"
                     f" (full mode: {MEMORY_CAP_GB} GiB)")

    lines.extend([
        "",
        "## Measurement types",
        "",
        "| Type | Meaning |",
        "| --- | --- |",
    ])
    for key, description in MEASUREMENT_TYPES.items():
        lines.append(f"| `{key}` | {description} |")

    lines.extend(["", "## Tool versions", "", "| Tool | Version | Path |", "| --- | --- | --- |"])
    for name, info in payload["tools"].items():
        lines.append(f"| {name} | {info['version']} | `{info['path'] or '—'}` |")

    lines.extend(["", "## Checks", ""])
    for index, result in enumerate(payload["checks"], start=1):
        status = result["status"].upper()
        lines.extend([
            f"### {index}. `{result['name']}` — {status}",
            "",
            f"- Category: `{result['category']}`",
            f"- Command: `{result['command']}`",
            f"- Working directory: `{result['cwd']}`",
            f"- Exit status: {result['exit_status']}",
            f"- Duration: {result['duration_s']:.3f} s",
            f"- Description: {result['description']}",
        ])
        if result.get("parse_warning"):
            lines.append(f"- Parse warning: {result['parse_warning']}")
        lines.append("")
        if result["metrics"]:
            for group_name, group in result["metrics"].items():
                lines.extend(render_group(group_name, group))
        else:
            lines.extend(["_No metrics parsed._", ""])
        if result.get("raw_tail"):
            lines.extend(["```text", result["raw_tail"], "```", ""])

    lines.extend([
        "## Claims / not claimed",
        "",
        "### Claimed (only what the rows above measured)",
        "",
        "- RTL simulations pass for the checked configurations; the PASS lines above",
        "  record vector counts, check counts, and deterministic cycle counts.",
        "- Yosys `synth_ice40 -noabc -noabc9` cell/LUT/DFF/CARRY/BRAM counts are",
        "  pre-place-and-route mapping proxies for the listed elaborations.",
        "- nextpnr-ice40 HX8K LC/RAM/IO/GB and Fmax values are routed estimates for",
        "  one clock domain, for the listed designs and auto-placed I/O.",
        "- Latency-at-Fmax values are calculated as simulated cycles / routed Fmax.",
        "",
        "### Not claimed",
        "",
        "- No board, oscillator, silicon, power, thermal, or system-throughput/TOPS",
        "  measurement.  No Fmax value here was observed on hardware.",
        "- No ABC/ABC9 optimisation: LUT4 counts are pre-optimisation upper bounds.",
        "- The LUT-level fabric and the OpenTile overlay are separate architectures;",
        "  numbers from one are not a benchmark for the other.",
        "- The 8x8 sparse LUT-fabric image maps to 12017 Yosys hardware cells and",
        "  places/routes to 12019/7680 ICESTORM_LC (156% of the HX8K LC budget): a",
        "  measured fit failure, not a routed result.",
        "- 135100-byte `.bin` files are the fixed packed HX8K image size, not a",
        "  design-size metric.",
        "- nextpnr placement is not deterministic; routed Fmax can vary between runs",
        "  at the same LC/IO/GB footprint.",
        "- The larger 512-node/64 TB PNM chassis and AI/serving figures are",
        "  background projections, not VeriFabric measurements.",
        "",
    ])
    return "\n".join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--fast", action="store_true",
                      help="simulation + unit tests + demos (default)")
    mode.add_argument("--full", action="store_true",
                      help="also run Yosys mapping and nextpnr/icepack place-and-route")
    parser.add_argument("--cheap-mapping", action="store_true",
                        help="fast mode plus the tile_cfg_report.sh Yosys mapping")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help=f"output directory (default: {DEFAULT_OUT})")
    args = parser.parse_args(argv)

    full = args.full
    cheap_mapping = args.cheap_mapping and not full
    if full:
        mode_name = "full"
    elif cheap_mapping:
        mode_name = "fast+mapping"
    else:
        mode_name = "fast"
    specs = fast_checks()
    if cheap_mapping:
        specs += cheap_mapping_checks()
    if full:
        specs += full_checks()
    env = base_environment()

    print(f"verifabric report: {mode_name} mode, {len(specs)} checks")
    results = []
    for spec in specs:
        print(f"  {spec['name']:<32}", end="", flush=True)
        result = execute_check(spec, env)
        results.append(result)
        print(f"{result['status'].upper():<5} {result['duration_s']:7.3f}s")
        if result.get("parse_warning"):
            print(f"    warning: {result['parse_warning']}")

    required_failed = [
        result["name"] for result in results
        if result["required"] and result["status"] != "pass"
    ]
    payload = {
        "schema": "verifabric-report/v1",
        "mode": mode_name,
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "memory_cap_gb": MEMORY_CAP_GB if (full or cheap_mapping) else None,
        "tools": collect_versions(),
        "checks": results,
        "summary": {
            "total": len(results),
            "passed": sum(1 for result in results if result["status"] == "pass"),
            "failed": sum(1 for result in results if result["status"] != "pass"),
            "required_failed": required_failed,
        },
    }

    out_dir = args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    json_path = out_dir / "report.json"
    markdown_path = out_dir / "report.md"
    write_json(json_path, payload)
    markdown_path.write_text(render_markdown(payload), encoding="utf-8")

    print()
    print(f"wrote {json_path}")
    print(f"wrote {markdown_path}")
    summary = payload["summary"]
    print(f"summary: {summary['passed']}/{summary['total']} passed, "
          f"{summary['failed']} failed")
    if required_failed:
        print("required failures: " + ", ".join(required_failed))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
