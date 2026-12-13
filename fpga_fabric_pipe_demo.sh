#!/usr/bin/env bash
# fpga_fabric_pipe_demo.sh — pipelined-image demo for the LUT fabric.
#
# Flow:
#   1. Generate the 2x2 and 4x4 pipelined adder images with
#      "register_tiles": true (every tile's cfg[16] is 1) and their
#      bitstream.hex.  The generated headers carry FABRIC_IMG_LATENCY (2 and 4)
#      and the per-output latency.
#   2. Compile fabric/tb_fpga_fabric_pipe.v against each generated header.
#   3. Shift the bitstream into fpga_fabric_serial (LSB-first), pulse cfg_load,
#      and run the exhaustive adder check: 32/32 vectors for 2x2, 512/512 for
#      4x4.  The bench steps the clock edge by edge and checks each output at
#      its generated latency.  The script fails unless both PASS lines appear.
#
# This is an RTL simulation of the same fabric with the registered-output
# configuration bit set.  It is not a vendor bitstream engine and not an FPGA
# place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_PIPE_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_pipe_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_PIPE_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_pipe_demo}
GEN2="$OUT/adder_2x2_pipe"
GEN4="$OUT/adder4_4x4_pipe"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4"

echo "== generate pipelined fabric configs and bitstreams =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_pipe.json \
    --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_pipe.json \
    --out "$GEN4"

echo "== compile 2x2 pipelined bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_pipe_2x2.vvp" \
    fabric/tb_fpga_fabric_pipe.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 pipelined bench =="
"$IVERILOG" -g2005 -DADDER4 -P tb_fpga_fabric_pipe.BITS=4 \
    -I "$GEN4" -I fabric -o "$OUT/tb_pipe_4x4.vvp" \
    fabric/tb_fpga_fabric_pipe.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 pipelined load (32/32, latency 2) =="
LOG2="$OUT/tb_pipe_2x2.log"
"$VVP" "$OUT/tb_pipe_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'SERIAL BITSTREAM 2x2 PIPELINED ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_pipe_demo: missing 2x2 pipelined PASS line" >&2
    exit 1
}

echo "== run 4x4 pipelined load (512/512, latency 4) =="
LOG4="$OUT/tb_pipe_4x4.log"
"$VVP" "$OUT/tb_pipe_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'SERIAL BITSTREAM 4x4 PIPELINED ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_pipe_demo: missing 4x4 pipelined PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex")
bits4=$(wc -l <"$GEN4/bitstream.hex")
lat2=$(sed -n 's/^localparam integer FABRIC_IMG_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_pipe.vh")
lat4=$(sed -n 's/^localparam integer FABRIC_IMG_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_pipe.vh")

echo ""
echo "VeriFabric LUT-level fabric pipelined-config demo"
echo "  spec 2x2:  fabric/specs/adder_2x2_pipe.json (register_tiles=true)"
echo "  spec 4x4:  fabric/specs/adder4_4x4_pipe.json (register_tiles=true)"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits"
echo "  latency:   2x2 ${lat2} clock edges, 4x4 ${lat4} clock edges"
echo "  check:     2x2 32/32, 4x4 512/512, per-output latency verified"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "PASS: pipelined serial load (2x2 ${bits2}-bit latency ${lat2}, 4x4 ${bits4}-bit latency ${lat4})"
