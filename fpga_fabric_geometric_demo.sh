#!/usr/bin/env bash
# fpga_fabric_geometric_demo.sh — geometric sparse/local routing demo.
#
# Flow:
#   1. Generate the 2x2, 4x4, and 8x4 adder images with geometric sparse/local
#      input routing (SPARSE=1, GEOMETRIC=1, Manhattan radius 2 on the
#      snake-mapped grid).  Each tile input may select external inputs,
#      constants, and strictly earlier tiles within the radius; the external
#      output mux still uses the full shared pool.
#   2. Compile fabric/tb_fpga_fabric_geometric_serial.v against each generated
#      header with fpga_fabric_serial configured for SPARSE=1, GEOMETRIC=1.
#   3. Shift each bitstream in LSB-first, pulse cfg_load, and run the exhaustive
#      adder check: 32/32 vectors for 2x2, 512/512 for 4x4, 131072/131072 for
#      8x4.  The script fails unless all three geometric PASS lines appear.
#
# This is a simplified Manhattan-window connection block, not a commercial
# FPGA switchbox, not placement, and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_GEOMETRIC_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_geometric_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_GEOMETRIC_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_geometric_demo}
GEN2="$OUT/adder_2x2_geometric"
GEN4="$OUT/adder4_4x4_geometric"
GEN8="$OUT/adder8_8x4_geometric"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4" "$GEN8"

echo "== generate geometric fabric configs and bitstreams =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_geometric.json \
    --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_geometric.json \
    --out "$GEN4"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_geometric.json \
    --out "$GEN8"

echo "== compile 2x2 geometric serial bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_geo_2x2.vvp" \
    fabric/tb_fpga_fabric_geometric_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 geometric serial bench =="
"$IVERILOG" -g2005 -DADDER4 -P tb_fpga_fabric_geometric_serial.BITS=4 \
    -I "$GEN4" -I fabric -o "$OUT/tb_geo_4x4.vvp" \
    fabric/tb_fpga_fabric_geometric_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 8x4 geometric serial bench =="
"$IVERILOG" -g2005 -DADDER8 -P tb_fpga_fabric_geometric_serial.BITS=8 \
    -I "$GEN8" -I fabric -o "$OUT/tb_geo_8x4.vvp" \
    fabric/tb_fpga_fabric_geometric_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 geometric serial load (32/32) =="
LOG2="$OUT/tb_geo_2x2.log"
"$VVP" "$OUT/tb_geo_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'GEOMETRIC SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_geometric_demo: missing 2x2 geometric PASS line" >&2
    exit 1
}

echo "== run 4x4 geometric serial load (512/512) =="
LOG4="$OUT/tb_geo_4x4.log"
"$VVP" "$OUT/tb_geo_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'GEOMETRIC SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_geometric_demo: missing 4x4 geometric PASS line" >&2
    exit 1
}

echo "== run 8x4 geometric serial load (131072/131072) =="
LOG8="$OUT/tb_geo_8x4.log"
"$VVP" "$OUT/tb_geo_8x4.vvp" +bitstream="$GEN8/bitstream.hex" | tee "$LOG8"
grep -q 'GEOMETRIC SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED' "$LOG8" || {
    echo "fpga_fabric_geometric_demo: missing 8x4 geometric PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex")
bits4=$(wc -l <"$GEN4/bitstream.hex")
bits8=$(wc -l <"$GEN8/bitstream.hex")
win2=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_geometric.vh")
taps2=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_geometric.vh")
taps4=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_geometric.vh")
taps8=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN8/adder8_8x4_geometric.vh")

echo ""
echo "VeriFabric LUT-level fabric geometric sparse/local routing demo"
echo "  spec 2x2:  fabric/specs/adder_2x2_geometric.json"
echo "  spec 4x4:  fabric/specs/adder4_4x4_geometric.json"
echo "  spec 8x4:  fabric/specs/adder8_8x4_geometric.json"
echo "  routing:   Manhattan radius ${win2} on a snake row-major grid"
echo "             (row 0 L->R, row 1 R->L, ...); strictly earlier tiles only"
echo "  max taps:  2x2 ${taps2}, 4x4 ${taps4}, 8x4 ${taps8} earlier in-window tiles"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits, 8x4 ${bits8} bits"
echo "  check:     2x2 32/32, 4x4 512/512, 8x4 131072/131072 vectors, serial load"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "             $GEN8/bitstream.hex"
echo "PASS: geometric sparse/local routing serial load (2x2 ${bits2}-bit, 4x4 ${bits4}-bit, 8x4 ${bits8}-bit)"
