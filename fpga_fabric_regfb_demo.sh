#!/usr/bin/env bash
# fpga_fabric_regfb_demo.sh — registered-feedback sequential demo for the
# LUT-level fabric.
#
# Flow:
#   1. Generate two dense 4x4 images from specs that set "reg_feedback": true:
#        counter4_4x4_regfb.json  free-running 4-bit binary counter
#        fsm3_4x4_regfb.json      two-bit mod-3 FSM (00 -> 10 -> 01 -> 00)
#      The headers carry FABRIC_REG_FEEDBACK=1, FABRIC_SEQ_PERIOD=1, and
#      FABRIC_IMG_LATENCY=-1.  State lives in the routing taps; tile cfg[16]=0.
#   2. Compile fabric/tb_fpga_fabric_regfb_serial.v against each header with
#      fpga_fabric_serial configured for REG_FEEDBACK=1.
#   3. Shift the bitstream in LSB-first, pulse cfg_load, and check one state per
#      clock against an exact cycle-by-cycle oracle: 20 counter updates (wraps
#      through zero) and 9 FSM updates (three full cycles).  The script fails
#      unless both PASS lines appear, and the bench also fails on a stall.
#
# This is a simplified connection-block/switchbox stand-in, not a commercial
# FPGA switchbox and not an FPGA place-and-route run.  The mapped designs are
# fixed images; mapping/PnR numbers are reported by fabric/synth_fabric.sh and
# fabric/pnr_fabric.sh.
#
# Environment overrides: IVERILOG, VVP, PYTHON, FABRIC_REGFB_DEMO_OUT.
# Run from anywhere:
#   bash fpga_fabric_regfb_demo.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
PYTHON=${PYTHON:-python3}
OUT=${FABRIC_REGFB_DEMO_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_regfb_demo}
GEN_COUNTER="$OUT/counter4_4x4_regfb"
GEN_FSM="$OUT/fsm3_4x4_regfb"

rm -rf "$OUT"
mkdir -p "$GEN_COUNTER" "$GEN_FSM"

echo "== generate registered-feedback fabric configs and bitstreams =="
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/counter4_4x4_regfb.json \
    --out "$GEN_COUNTER"
"$PYTHON" fabric/gen_fabric_config.py \
    --spec fabric/specs/fsm3_4x4_regfb.json \
    --out "$GEN_FSM"

echo "== compile 4x4 counter registered-feedback bench =="
"$IVERILOG" -g2005 -I "$GEN_COUNTER" -I fabric -o "$OUT/tb_regfb_counter.vvp" \
    fabric/tb_fpga_fabric_regfb_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== compile 4x4 mod-3 FSM registered-feedback bench =="
"$IVERILOG" -g2005 -DREGFB_FSM -I "$GEN_FSM" -I fabric -o "$OUT/tb_regfb_fsm.vvp" \
    fabric/tb_fpga_fabric_regfb_serial.v \
    fabric/fpga_fabric_serial.v \
    fabric/fpga_fabric.v \
    fabric/lut4_ff.v

echo "== run 4x4 counter (20 updates, wraps through zero) =="
LOG_COUNTER="$OUT/tb_regfb_counter.log"
"$VVP" "$OUT/tb_regfb_counter.vvp" +bitstream="$GEN_COUNTER/bitstream.hex" | tee "$LOG_COUNTER"
grep -q 'REGISTERED-FEEDBACK 4x4 4-BIT COUNTER TEST PASSED' "$LOG_COUNTER" || {
    echo "fpga_fabric_regfb_demo: missing counter PASS line" >&2
    exit 1
}

echo "== run 4x4 mod-3 FSM (9 updates, three full cycles) =="
LOG_FSM="$OUT/tb_regfb_fsm.log"
"$VVP" "$OUT/tb_regfb_fsm.vvp" +bitstream="$GEN_FSM/bitstream.hex" | tee "$LOG_FSM"
grep -q 'REGISTERED-FEEDBACK 4x4 MOD-3 FSM TEST PASSED' "$LOG_FSM" || {
    echo "fpga_fabric_regfb_demo: missing FSM PASS line" >&2
    exit 1
}

counter_bits=$(wc -l <"$GEN_COUNTER/bitstream.hex")
fsm_bits=$(wc -l <"$GEN_FSM/bitstream.hex")
counter_seq=$(sed -n 's/^State sequence://p' "$LOG_COUNTER")
fsm_seq=$(sed -n 's/^State sequence://p' "$LOG_FSM")
counter_cfg=$(sed -n 's/^localparam integer FABRIC_CONFIG_W = \([0-9][0-9]*\);/\1/p' "$GEN_COUNTER/counter4_4x4_regfb.vh")
fsm_cfg=$(sed -n 's/^localparam integer FABRIC_CONFIG_W = \([0-9][0-9]*\);/\1/p' "$GEN_FSM/fsm3_4x4_regfb.vh")
seq_period=$(sed -n 's/^localparam integer FABRIC_SEQ_PERIOD = \([0-9][0-9]*\);/\1/p' "$GEN_COUNTER/counter4_4x4_regfb.vh")

echo ""
echo "VeriFabric LUT-level fabric registered-feedback demo"
echo "  spec counter: fabric/specs/counter4_4x4_regfb.json"
echo "  spec FSM:     fabric/specs/fsm3_4x4_regfb.json"
echo "  routing:      registered taps, any tap selectable, dense pool (SEL_W=5)"
echo "  sequence:     ${seq_period} state update per clock (post-reset taps are 0)"
echo "  counter:      ${counter_cfg} config bits, ${counter_bits}-bit bitstream, 20 updates"
echo "  counter seq: ${counter_seq}"
echo "  FSM:          ${fsm_cfg} config bits, ${fsm_bits}-bit bitstream, 9 updates"
echo "  FSM seq:     ${fsm_seq}"
echo "  bit order:    LSB-first (bitstream line 0 -> config bit 0)"
echo "  artifacts:    $GEN_COUNTER/bitstream.hex"
echo "                $GEN_FSM/bitstream.hex"
echo "PASS: registered-feedback serial load (counter ${counter_bits}-bit, FSM ${fsm_bits}-bit)"
