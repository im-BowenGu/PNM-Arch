#!/usr/bin/env bash
# fpga_fabric_geometric_pipe_demo.sh — combined geometric sparse/local routing +
# routing pipeline demo for the LUT-level fabric.
#
# This closes the remaining measurement gap: the same checked-in adder netlists
# are mapped with SPARSE=1 / GEOMETRIC=1 / WINDOW=2 and elaborated with
# PIPELINE=1, so each inter-tile hop costs one routing register and one clock
# edge on top of the Manhattan-radius-2 window.
#
# Flow:
#   1. Generate the 2x2, 4x4, and 8x4 geometric+pipeline adder images.  The
#      specs set "routing": "sparse", "window": 2, "geometric": true, and
#      "pipeline": true, so the headers carry FABRIC_ROUTING_SPARSE=1,
#      FABRIC_GEOMETRIC=1, FABRIC_PIPELINE_ROUTING=1, and the per-output route
#      latency.  The packed image is bit-identical to the plain geometric image:
#      the routing registers are elaboration, not config bits.
#   2. Compile fabric/tb_fpga_fabric_geometric_pipe_serial.v against each header
#      with fpga_fabric_serial configured for SPARSE=1, GEOMETRIC=1 and PIPELINE=1.
#   3. Shift the bitstream in LSB-first, pulse cfg_load, and check every vector
#      at its computed route latency: 32/32 (2x2, latency 2), 512/512 (4x4,
#      latency 4), and all 2^17 = 131072 (8x4, latency 8).  The bench also counts
#      pre-latency observations per output, so a combinational bypass fails the
#      run.
#
# This is an RTL simulation of the combined elaboration.  It is not a vendor
# bitstream engine and not an FPGA place-and-route run.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_GEOMETRIC_PIPE_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_geometric_pipe_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_GEOMETRIC_PIPE_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_geometric_pipe_demo}
GEN2="$OUT/adder_2x2_geometric_pipe"
GEN4="$OUT/adder4_4x4_geometric_pipe"
GEN8="$OUT/adder8_8x4_geometric_pipe"
BASE2="$OUT/base_2x2_geometric"
BASE4="$OUT/base_4x4_geometric"
BASE8="$OUT/base_8x4_geometric"

rm -rf "$OUT"
mkdir -p "$GEN2" "$GEN4" "$GEN8" "$BASE2" "$BASE4" "$BASE8"

echo "== generate combined geometric+pipeline and reference geometric configs =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_geometric_pipe.json --out "$GEN2"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_geometric_pipe.json --out "$GEN4"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_geometric_pipe.json --out "$GEN8"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_geometric.json --out "$BASE2" --quiet
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_geometric.json --out "$BASE4" --quiet
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_geometric.json --out "$BASE8" --quiet

echo "== check the combined images are bit-identical to the geometric images =="
cmp "$GEN2/bitstream.hex" "$BASE2/bitstream.hex"
cmp "$GEN2/adder_2x2_geometric_pipe.hex" "$BASE2/adder_2x2_geometric.hex"
cmp "$GEN4/bitstream.hex" "$BASE4/bitstream.hex"
cmp "$GEN4/adder4_4x4_geometric_pipe.hex" "$BASE4/adder4_4x4_geometric.hex"
cmp "$GEN8/bitstream.hex" "$BASE8/bitstream.hex"
cmp "$GEN8/adder8_8x4_geometric_pipe.hex" "$BASE8/adder8_8x4_geometric.hex"

echo "== compile 2x2 geometric+pipeline bench =="
"$IVERILOG" -g2005 -I "$GEN2" -I fabric -o "$OUT/tb_geo_pipe_2x2.vvp" \
    fabric/tb_fpga_fabric_geometric_pipe_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 geometric+pipeline bench =="
"$IVERILOG" -g2005 -DADDER4 -I "$GEN4" -I fabric -o "$OUT/tb_geo_pipe_4x4.vvp" \
    fabric/tb_fpga_fabric_geometric_pipe_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 8x4 geometric+pipeline bench =="
"$IVERILOG" -g2005 -DADDER8 -I "$GEN8" -I fabric -o "$OUT/tb_geo_pipe_8x4.vvp" \
    fabric/tb_fpga_fabric_geometric_pipe_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 2x2 geometric+pipeline load (32/32, latency 2) =="
LOG2="$OUT/tb_geo_pipe_2x2.log"
"$VVP" "$OUT/tb_geo_pipe_2x2.vvp" +bitstream="$GEN2/bitstream.hex" | tee "$LOG2"
grep -q 'GEOMETRIC ROUTING-PIPELINED SERIAL 2x2 2-BIT ADDER TEST PASSED' "$LOG2" || {
    echo "fpga_fabric_geometric_pipe_demo: missing 2x2 geometric+pipeline PASS line" >&2
    exit 1
}

echo "== run 4x4 geometric+pipeline load (512/512, latency 4) =="
LOG4="$OUT/tb_geo_pipe_4x4.log"
"$VVP" "$OUT/tb_geo_pipe_4x4.vvp" +bitstream="$GEN4/bitstream.hex" | tee "$LOG4"
grep -q 'GEOMETRIC ROUTING-PIPELINED SERIAL 4x4 4-BIT ADDER TEST PASSED' "$LOG4" || {
    echo "fpga_fabric_geometric_pipe_demo: missing 4x4 geometric+pipeline PASS line" >&2
    exit 1
}

echo "== run 8x4 geometric+pipeline load (131072/131072, latency 8) =="
LOG8="$OUT/tb_geo_pipe_8x4.log"
START8=$(date +%s%N)
"$VVP" "$OUT/tb_geo_pipe_8x4.vvp" +bitstream="$GEN8/bitstream.hex" | tee "$LOG8"
END8=$(date +%s%N)
grep -q 'GEOMETRIC ROUTING-PIPELINED SERIAL 8x4 8-BIT ADDER TEST PASSED' "$LOG8" || {
    echo "fpga_fabric_geometric_pipe_demo: missing 8x4 geometric+pipeline PASS line" >&2
    exit 1
}

bits2=$(wc -l <"$GEN2/bitstream.hex" | tr -d " ")
bits4=$(wc -l <"$GEN4/bitstream.hex" | tr -d " ")
bits8=$(wc -l <"$GEN8/bitstream.hex" | tr -d " ")
lat2=$(sed -n 's/^localparam integer FABRIC_IMG_PIPE_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_geometric_pipe.vh")
lat4=$(sed -n 's/^localparam integer FABRIC_IMG_PIPE_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_geometric_pipe.vh")
lat8=$(sed -n 's/^localparam integer FABRIC_IMG_PIPE_LATENCY = \([0-9][0-9]*\);/\1/p' "$GEN8/adder8_8x4_geometric_pipe.vh")
win2=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_geometric_pipe.vh")
win4=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_geometric_pipe.vh")
win8=$(sed -n 's/^localparam integer FABRIC_ROUTING_WINDOW = \([0-9][0-9]*\);/\1/p' "$GEN8/adder8_8x4_geometric_pipe.vh")
taps2=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN2/adder_2x2_geometric_pipe.vh")
taps4=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN4/adder4_4x4_geometric_pipe.vh")
taps8=$(sed -n 's/^localparam integer FABRIC_GEO_MAX_TAPS = \([0-9][0-9]*\);/\1/p' "$GEN8/adder8_8x4_geometric_pipe.vh")
ms8=$(( (END8 - START8) / 1000000 ))

echo ""
echo "VeriFabric LUT-level fabric geometric+route-pipeline demo"
echo "  spec 2x2:  fabric/specs/adder_2x2_geometric_pipe.json  (GEOMETRIC=1, PIPELINE=1)"
echo "  spec 4x4:  fabric/specs/adder4_4x4_geometric_pipe.json (GEOMETRIC=1, PIPELINE=1)"
echo "  spec 8x4:  fabric/specs/adder8_8x4_geometric_pipe.json (GEOMETRIC=1, PIPELINE=1)"
echo "  routing:   Manhattan radius ${win2} on the snake-mapped grid; ${taps2}/${taps4}/${taps8} candidate slots"
echo "  image:     bit-identical to the geometric image (routing registers are RTL)"
echo "  bit order: LSB-first (bitstream line 0 -> config bit 0)"
echo "  bitstream: 2x2 ${bits2} bits, 4x4 ${bits4} bits, 8x4 ${bits8} bits"
echo "  latency:   2x2 ${lat2}, 4x4 ${lat4}, 8x4 ${lat8} clock edges (one per tile hop)"
echo "  check:     2x2 32/32, 4x4 512/512, 8x4 131072/131072 vectors (${ms8} ms vvp)"
echo "             pre-latency state observed for every nonzero-latency output"
echo "  artifacts: $GEN2/bitstream.hex"
echo "             $GEN4/bitstream.hex"
echo "             $GEN8/bitstream.hex"
echo "PASS: geometric+route-pipeline serial load (2x2 ${bits2}-bit latency ${lat2}, 4x4 ${bits4}-bit latency ${lat4}, 8x4 ${bits8}-bit latency ${lat8})"
