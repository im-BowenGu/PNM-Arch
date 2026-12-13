#!/usr/bin/env bash
# fpga_fabric_demo.sh — generate, compile, and self-check the LUT-level 2x2
# soft-FPGA fabric mapped to a 2-bit ripple-carry adder.
#
# Flow:
#   1. fabric/gen_fabric_config.py packs the checked-in netlist spec into a
#      Verilog localparam header, a hex image, and a comment map.
#   2. iverilog -g2005 compiles fabric/lut4_ff.v + fabric/fpga_fabric.v +
#      fabric/tb_fpga_fabric.v.
#   3. vvp runs the exhaustive 32-vector adder check and the direct lut4_ff
#      combinational/registered/reset check.  The script fails unless both PASS
#      lines appear.
#
# This is an RTL simulation of a hand-mapped small fabric.  It is not a
# Verilog-to-bitstream toolchain and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_demo}

rm -rf "$OUT"
mkdir -p "$OUT"

echo "== generate fabric config =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2.json \
    --out "$OUT"

echo "== compile =="
"$IVERILOG" -g2005 -I "$OUT" -I fabric -o "$OUT/tb_fpga_fabric.vvp" \
    fabric/tb_fpga_fabric.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run exhaustive self-check =="
LOG="$OUT/tb_fpga_fabric.log"
"$VVP" "$OUT/tb_fpga_fabric.vvp" | tee "$LOG"

grep -q 'LUT-LEVEL FPGA FABRIC ADDER TEST PASSED' "$LOG" || {
    echo "fpga_fabric_demo: missing adder PASS line" >&2
    exit 1
}
grep -q 'LUT4 + FF TILE TEST PASSED' "$LOG" || {
    echo "fpga_fabric_demo: missing LUT4+FF PASS line" >&2
    exit 1
}

cfg_w=$(sed -n 's/^localparam integer FABRIC_CONFIG_W = \([0-9][0-9]*\);/\1/p' "$OUT/adder_2x2.vh")
ntiles=$(sed -n 's/^localparam integer FABRIC_NTILES = \([0-9][0-9]*\);/\1/p' "$OUT/adder_2x2.vh")
[ -n "$cfg_w" ] && [ -n "$ntiles" ] || {
    echo "fpga_fabric_demo: could not read generated header fields" >&2
    exit 1
}

echo ""
echo "VeriFabric LUT-level fabric demo"
echo "  spec:      fabric/specs/adder_2x2.json"
echo "  fabric:    2x2 = ${ntiles} LUT4+FF tiles (feed-forward input routing)"
echo "  config:    ${cfg_w} bits, loaded from the generated .vh localparam vector"
echo "  mapping:   T0=s0, T1=carry1, T2=s1, T3=cout"
echo "  check:     32/32 input vectors x (runtime-load + fixed-config) + LUT4/FF/reset"
echo "  artifacts: $OUT/adder_2x2.vh"
echo "             $OUT/adder_2x2.hex"
echo "             $OUT/adder_2x2.map.txt"
echo "PASS: LUT-level fabric adder simulation (${ntiles} tiles, ${cfg_w}-bit config)"
