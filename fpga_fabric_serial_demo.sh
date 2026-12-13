#!/usr/bin/env bash
# fpga_fabric_serial_demo.sh — serial-bitstream load demo for the LUT fabric.
#
# Flow:
#   1. Generate the 2x2 adder image and its bitstream.hex (144 bits) and the
#      4x4 4-bit adder image and bitstream.hex (617 bits).
#   2. Compile fabric/tb_fpga_fabric_serial.v against each generated header.
#   3. Shift the bitstream into fpga_fabric_serial (LSB-first), pulse cfg_load,
#      and run the exhaustive adder check: 32/32 vectors for 2x2, 512/512 for
#      4x4.  The script fails unless both PASS lines appear.
#
# This is an RTL simulation of a simple shift-register configuration path.  It
# is not a vendor bitstream engine and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_SERIAL_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_serial_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_SERIAL_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_serial_demo}
GEN2="$OUT/adder_2x2"
GEN4="$OUT/adder4_4x4"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4"

echo "== generate fabric configs and bitstreams =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2.json \
    --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4.json \
    --out "$GEN4"

echo "== compile 2x2 serial bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_serial_2x2.vvp" \
    fabric/tb_fpga_fabric_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 serial bench =="
"$IVERILOG" -g2005 -DADDER4 -P tb_fpga_fabric_serial.BITS=4 \
    -I "$GEN4" -I fabric -o "$OUT/tb_serial_4x4.vvp" \
    fabric/tb_fpga_fabric_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 serial load (32/32) =="
LOG2="$OUT/tb_serial_2x2.log"
"$VVP" "$OUT/tb_serial_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_serial_demo: missing 2x2 serial PASS line" >&2
    exit 1
}

echo "== run 4x4 serial load (512/512) =="
LOG4="$OUT/tb_serial_4x4.log"
"$VVP" "$OUT/tb_serial_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_serial_demo: missing 4x4 serial PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex")
bits4=$(wc -l <"$GEN4/bitstream.hex")

echo ""
echo "VeriFabric LUT-level fabric serial-config demo"
echo "  spec 2x2:  fabric/specs/adder_2x2.json"
echo "  spec 4x4:  fabric/specs/adder4_4x4.json"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits"
echo "  check:     2x2 32/32 vectors, 4x4 512/512 vectors, serial shift + cfg_load"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "PASS: serial bitstream load (2x2 ${bits2}-bit, 4x4 ${bits4}-bit)"
