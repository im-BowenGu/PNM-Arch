#!/usr/bin/env bash
# fpga_fabric_pipe_route_demo.sh — true routing-pipelined fabric demo.
#
# Flow:
#   1. Generate the 2x2 and 4x4 routing-pipelined adder images.  The specs set
#      "pipeline": true, so the generated headers carry
#      FABRIC_PIPELINE_ROUTING=1 and FABRIC_IMG_PIPE_LATENCY (2 and 4), while
#      the packed configuration stays bit-identical to the non-pipelined image.
#   2. Compile fabric/tb_fpga_fabric_pipe_route.v against each generated header.
#   3. Shift the bitstream into fpga_fabric_serial with PIPELINE=1 (LSB-first),
#      pulse cfg_load, and run the exhaustive adder check: 32/32 vectors for
#      2x2, 512/512 for 4x4.  The bench checks the pre-edge state, steps to the
#      computed routing latency, and checks that the outputs hold afterwards.
#      It also requires observations where an output is still different before
#      its latency edge, which is the direct no-combinational-bypass check.
#
# This is an RTL simulation of the PIPELINE=1 elaboration.  It is not a vendor
# bitstream engine and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_PIPE_ROUTE_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_pipe_route_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_PIPE_ROUTE_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_pipe_route_demo}
GEN2="$OUT/adder_2x2_pipe_route"
GEN4="$OUT/adder4_4x4_pipe_route"
BASE2="$OUT/base_2x2"
BASE4="$OUT/base_4x4"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4" "$BASE2" "$BASE4"

echo "== generate routing-pipelined and reference configs =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_pipe_route.json --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_pipe_route.json --out "$GEN4"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2.json --out "$BASE2" --quiet
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4.json --out "$BASE4" --quiet

echo "== check the routing-pipelined image is bit-identical to the plain image =="
cmp "$GEN2/bitstream.hex" "$BASE2/bitstream.hex"
cmp "$GEN2/adder_2x2_pipe_route.hex" "$BASE2/adder_2x2.hex"
cmp "$GEN4/bitstream.hex" "$BASE4/bitstream.hex"
cmp "$GEN4/adder4_4x4_pipe_route.hex" "$BASE4/adder4_4x4.hex"

echo "== compile 2x2 routing-pipelined bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_pipe_route_2x2.vvp" \
    fabric/tb_fpga_fabric_pipe_route.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 routing-pipelined bench =="
"$IVERILOG" -g2005 -DADDER4 -P tb_fpga_fabric_pipe_route.BITS=4 \
    -I "$GEN4" -I fabric -o "$OUT/tb_pipe_route_4x4.vvp" \
    fabric/tb_fpga_fabric_pipe_route.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 routing-pipelined load (32/32, latency 2) =="
LOG2="$OUT/tb_pipe_route_2x2.log"
"$VVP" "$OUT/tb_pipe_route_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'SERIAL BITSTREAM 2x2 ROUTING-PIPELINED ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_pipe_route_demo: missing 2x2 routing-pipelined PASS line" >&2
    exit 1
}

echo "== run 4x4 routing-pipelined load (512/512, latency 4) =="
LOG4="$OUT/tb_pipe_route_4x4.log"
"$VVP" "$OUT/tb_pipe_route_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'SERIAL BITSTREAM 4x4 ROUTING-PIPELINED ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_pipe_route_demo: missing 4x4 routing-pipelined PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex")
bits4=$(wc -l <"$GEN4/bitstream.hex")
lat2=$(sed -n 's/^localparam integer FABRIC_IMG_PIPE_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_pipe_route.vh")
lat4=$(sed -n 's/^localparam integer FABRIC_IMG_PIPE_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_pipe_route.vh")

echo ""
echo "VeriFabric LUT-level fabric routing-pipeline demo"
echo "  spec 2x2:  fabric/specs/adder_2x2_pipe_route.json (pipeline=true)"
echo "  spec 4x4:  fabric/specs/adder4_4x4_pipe_route.json (pipeline=true)"
echo "  fabric:    fpga_fabric_serial with PIPELINE=1 (register per tile output)"
echo "  image:     bit-identical to the plain image (routing registers are RTL)"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits"
echo "  latency:   2x2 ${lat2} clock edges, 4x4 ${lat4} clock edges"
echo "  check:     2x2 32/32, 4x4 512/512, pre-latency state observed for every output"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "PASS: routing-pipelined serial load (2x2 ${bits2}-bit latency ${lat2}, 4x4 ${bits4}-bit latency ${lat4})"
