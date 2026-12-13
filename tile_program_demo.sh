#!/usr/bin/env bash
# tile_program_demo.sh — spec -> memory image -> self-checking RTL sim.
#
# Generates two OpenTile images (ternary and binary-presence) into a temporary
# directory, compiles the config-image bench once per image (the generated
# expected.vh is included at compile time), loads each image through the host
# write port, and checks every output byte.  Exits non-zero on failure.
#
# This is a convenience demo of the runtime memory/config-image programming
# path.  It is not a Verilog-to-bitstream compiler.
#
# Usage (from the repository root):
#   bash tile_program_demo.sh
#
# Environment:
#   PNM_TILE_PROGRAM_DIR   reuse/generate images in this directory
#   PNM_TILE_PROGRAM_KEEP  set to keep the temporary directory (prints path)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GEN="$ROOT/implementations/profiles/gen_tile_config.py"
TB="$ROOT/implementations/profiles/tb_tile_config_image.v"
TILE="$ROOT/implementations/profiles/ternary_matvec_tile.v"
CORE="$ROOT/HDL/core"
CLK_GATE="$ROOT/HDL/clk_gate.v"
SPEC_DIR="$ROOT/implementations/profiles/specs"

for tool in python3 iverilog vvp; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "tile_program_demo.sh: required tool not on PATH: $tool" >&2
        exit 127
    fi
done

if [ -n "${PNM_TILE_PROGRAM_DIR:-}" ]; then
    TMP="$PNM_TILE_PROGRAM_DIR"
    mkdir -p "$TMP"
    CLEANUP=0
else
    TMP="$(mktemp -d "${TMPDIR:-/tmp}/pnm_tile_program.XXXXXX")"
    CLEANUP=1
fi
if [ "$CLEANUP" = 1 ] && [ -z "${PNM_TILE_PROGRAM_KEEP:-}" ]; then
    trap 'rm -rf "$TMP"' EXIT
fi

# Print N EFF CAS PREFETCH for a spec without importing the generator.
spec_params() {
    python3 - "$1" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    spec = json.load(handle)
n = spec["N"]
eff = spec["EFF"]
print(n, eff, spec.get("cas", 1), spec.get("prefetch", 8))
PY
}

run_image() {
    local name="$1"
    local spec="$2"
    local out="$TMP/$name"
    local n eff cas prefetch
    local pass_line cycles

    mkdir -p "$out"
    python3 "$GEN" --spec "$spec" --out "$out"
    read -r n eff cas prefetch < <(spec_params "$spec")

    iverilog -g2005 -I "$CORE" -I "$out" -o "$out/tb_tile_config_image.out" \
        -P "tb_tile_config_image.N=$n" \
        -P "tb_tile_config_image.EFF=$eff" \
        -P "tb_tile_config_image.CAS=$cas" \
        -P "tb_tile_config_image.PREFETCH=$prefetch" \
        "$TB" "$TILE" \
        "$CORE/node.v" "$CORE/node_mem.v" "$CORE/arith_unit.v" "$CLK_GATE"

    vvp "$out/tb_tile_config_image.out" \
        +WEIGHTS="$out/weights.hex" \
        +HIDDEN="$out/hidden.hex" \
        +CONFIG="$out/config.hex" | tee "$out/run.log"

    if ! grep -q 'TILE CONFIG-IMAGE TEST PASSED' "$out/run.log"; then
        echo "tile_program_demo.sh: $name image did not pass" >&2
        exit 1
    fi

    pass_line="$(grep 'TILE CONFIG-IMAGE TEST PASSED' "$out/run.log" | tail -1)"
    cycles="$(printf '%s\n' "$pass_line" | sed -n 's/.*cycles=\([0-9][0-9]*\).*/\1/p')"
    echo "tile_program_demo: $name PASS (cycles=${cycles:-?})"
}

run_image ternary "$SPEC_DIR/ternary_8x4.json"
run_image binpres "$SPEC_DIR/binpres_8x4.json"

echo "tile_program_demo: both generated images passed"
if [ "$CLEANUP" = 0 ] || [ -n "${PNM_TILE_PROGRAM_KEEP:-}" ]; then
    echo "tile_program_demo: images kept in $TMP"
fi
