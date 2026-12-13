#!/usr/bin/env bash
# fpga_fabric_sparse_demo.sh — sparse/local routing demo for the LUT fabric.
#
# Flow:
#   1. Generate the 2x2 and 4x4 adder images with sparse/local input routing
#      (SPARSE=1, WINDOW=4).  The generator's wider shared pool is still used
#      for the external output muxes; each tile input mux sees only external
#      inputs, constants, and the previous four tile outputs.
#   2. Compile fabric/tb_fpga_fabric_sparse_serial.v against each generated
#      header with fpga_fabric_serial configured for SPARSE=1.
#   3. Shift the bitstream in LSB-first, pulse cfg_load, and run the exhaustive
#      adder check: 32/32 vectors for 2x2, 512/512 for 4x4.  The script fails
#      unless both sparse PASS lines appear.
#
# This is a simplified connection-block/switchbox stand-in, not a commercial
# FPGA switchbox and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_SPARSE_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_sparse_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_SPARSE_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_sparse_demo}
GEN2="$OUT/adder_2x2_sparse"
GEN4="$OUT/adder4_4x4_sparse"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4"

echo "== generate sparse fabric configs and bitstreams =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_sparse.json \
    --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_sparse.json \
    --out "$GEN4"

echo "== compile 2x2 sparse serial bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_sparse_2x2.vvp" \
    fabric/tb_fpga_fabric_sparse_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 sparse serial bench =="
"$IVERILOG" -g2005 -DADDER4 -P tb_fpga_fabric_sparse_serial.BITS=4 \
    -I "$GEN4" -I fabric -o "$OUT/tb_sparse_4x4.vvp" \
    fabric/tb_fpga_fabric_sparse_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 sparse serial load (32/32) =="
LOG2="$OUT/tb_sparse_2x2.log"
"$VVP" "$OUT/tb_sparse_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'SPARSE SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_sparse_demo: missing 2x2 sparse PASS line" >&2
    exit 1
}

echo "== run 4x4 sparse serial load (512/512) =="
LOG4="$OUT/tb_sparse_4x4.log"
"$VVP" "$OUT/tb_sparse_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'SPARSE SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_sparse_demo: missing 4x4 sparse PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex")
bits4=$(wc -l <"$GEN4/bitstream.hex")
win2=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_sparse.vh")
win4=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_sparse.vh")

echo ""
echo "VeriFabric LUT-level fabric sparse/local routing demo"
echo "  spec 2x2:  fabric/specs/adder_2x2_sparse.json"
echo "  spec 4x4:  fabric/specs/adder4_4x4_sparse.json"
echo "  routing:   local window of ${win2}/${win4} previous tiles per input, plus ext/constants"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits"
echo "  check:     2x2 32/32 vectors, 4x4 512/512 vectors, serial shift + cfg_load"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "PASS: sparse/local routing serial load (2x2 ${bits2}-bit, 4x4 ${bits4}-bit)"
