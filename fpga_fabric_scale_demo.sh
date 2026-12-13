#!/usr/bin/env bash
# fpga_fabric_scale_demo.sh — 8-bit adder on the larger 8x4/8x8 fabrics.
#
# Flow:
#   1. Generate the 8-bit ripple-carry adder image on the 8x4 (32-tile) and
#      8x8 (64-tile) fabrics with sparse/local input routing (SPARSE=1,
#      WINDOW=4).  The 16 used tiles sit along the carry chain in feed-forward
#      order, so the t-1 / t-2 local window routes every carry; the rest of the
#      larger fabric stays spare.
#   2. Compile fabric/tb_fpga_fabric_adder8_serial.v against each generated
#      header with fpga_fabric_serial configured for SPARSE=1.
#   3. Shift the LSB-first bitstream in, pulse cfg_load, and exhaustively check
#      all 2^17 = 131072 (a,b,cin) vectors against an exact integer oracle.
#      The script fails unless both PASS lines appear.
#
# This is a simplified connection-block/switchbox stand-in, not a commercial
# FPGA switchbox and not an FPGA place-and-route run.  The mapped adder is
# combinational (latency 0); the fabric mapping/PnR numbers are reported by
# fabric/synth_fabric.sh and fabric/pnr_fabric.sh.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_SCALE_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_scale_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_SCALE_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_scale_demo}
GEN8X4="$OUT/adder8_8x4_sparse"
GEN8X8="$OUT/adder8_8x8_sparse"

rm -rf "$OUT"
mkdir -p "$GEN8X4" "$GEN8X8"

echo "== generate 8-bit adder images on 8x4 and 8x8 =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_sparse.json \
    --out "$GEN8X4"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x8_sparse.json \
    --out "$GEN8X8"

echo "== compile 8x4 8-bit serial bench =="
"$IVERILOG" -g2005 -I "$GEN8X4" -I fabric -o "$OUT/tb_adder8_8x4.vvp" \
    fabric/tb_fpga_fabric_adder8_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 8x8 8-bit serial bench =="
"$IVERILOG" -g2005 -DADDER8_8X8 -I "$GEN8X8" -I fabric -o "$OUT/tb_adder8_8x8.vvp" \
    fabric/tb_fpga_fabric_adder8_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 8x4 8-bit serial load (131072/131072) =="
LOG8X4="$OUT/tb_adder8_8x4.log"
START8X4=$(date +%s%N)
"$VVP" "$OUT/tb_adder8_8x4.vvp" +bitstream="$GEN8X4/bitstream.hex" | tee "$LOG8X4"
END8X4=$(date +%s%N)
grep -q 'SPARSE SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED' "$LOG8X4" || {
    echo "fpga_fabric_scale_demo: missing 8x4 8-bit PASS line" >&2
    exit 1
}

echo "== run 8x8 8-bit serial load (131072/131072) =="
LOG8X8="$OUT/tb_adder8_8x8.log"
START8X8=$(date +%s%N)
"$VVP" "$OUT/tb_adder8_8x8.vvp" +bitstream="$GEN8X8/bitstream.hex" | tee "$LOG8X8"
END8X8=$(date +%s%N)
grep -q 'SPARSE SERIAL BITSTREAM 8x8 8-BIT ADDER TEST PASSED' "$LOG8X8" || {
    echo "fpga_fabric_scale_demo: missing 8x8 8-bit PASS line" >&2
    exit 1
}

bits8x4=$(wc -l <"$GEN8X4/bitstream.hex" | tr -d " ")
bits8x8=$(wc -l <"$GEN8X8/bitstream.hex" | tr -d " ")
ms8x4=$(( (END8X4 - START8X4) / 1000000 ))
ms8x8=$(( (END8X8 - START8X8) / 1000000 ))
win8x4=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN8X4/adder8_8x4_sparse.vh")
win8x8=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN8X8/adder8_8x8_sparse.vh")

echo ""
echo "VeriFabric LUT-level fabric scaling demo (8-bit ripple-carry adder)"
echo "  spec 8x4:  fabric/specs/adder8_8x4_sparse.json  (32 tiles, 16 used)"
echo "  spec 8x8:  fabric/specs/adder8_8x8_sparse.json  (64 tiles, 16 used)"
echo "  routing:   local window of ${win8x4}/${win8x8} previous tiles per input, plus ext/constants"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 8x4 ${bits8x4} bits, 8x8 ${bits8x8} bits"
echo "  check:     8x4 131072/131072 vectors (${ms8x4} ms vvp), 8x8 131072/131072 vectors (${ms8x8} ms vvp)"
echo "  latency:   0 clock edges (combinational mapped adder)"
echo "  artifacts: $GEN8X4/bitstream.hex"
echo "             $GEN8X8/bitstream.hex"
echo "PASS: 8-bit adder scale demo (8x4 ${bits8x4}-bit, 8x8 ${bits8x8}-bit)"
