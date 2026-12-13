#!/usr/bin/env bash
# synth_fabric.sh — map the LUT-level fabric (2x2 and 4x4) to iCE40 cells.
#
# This is a resource proxy, not place-and-route, timing closure, or power.
# It runs Yosys `synth_ice40 -noabc -noabc9` on wrappers that use the
# generated adder images:
#
#   fpga_fabric_adder_top     STATIC_CONFIG=1: the configured 2x2 adder is
#                             constant-folded through the crossbar/LUTs.  This
#                             is the "mapped design" row.
#   fpga_fabric_adder_rt_top  STATIC_CONFIG=0, FEEDFORWARD=1: the config bus,
#                             144 config registers, and the feed-forward muxes
#                             are kept.  This is the default runtime fabric.
#   fpga_fabric_adder_rt_top  STATIC_CONFIG=0, FEEDFORWARD=0: the experimental
#                             fully-connected crossbar, for the mapping delta.
#   fpga_fabric_serial        2x2 and 4x4 serial-config wrappers: the same
#                             fabric plus a CONFIG_W-bit shift register
#                             (144 and 617 bits; 553 for sparse 4x4).  These
#                             price the runtime fabric a serial loader drives.
#                             The same wrappers are also mapped with PIPELINE=1,
#                             which adds one routing register per tile output;
#                             the packed image is unchanged.  Sparse/local rows
#                             set SPARSE=1: the per-tile input muxes shrink to
#                             the local window, while the external output muxes
#                             keep the full pool.  Sparse+pipeline rows combine
#                             SPARSE=1 with PIPELINE=1: the sparse muxes plus one
#                             routing register per tile output.  Geometric rows
#                             set SPARSE=1, GEOMETRIC=1, WINDOW=2: a Manhattan
#                             window on the snake-mapped grid, strictly earlier
#                             tiles only (same connection-block stand-in, not a
#                             placement rule).  Geometric+pipeline rows combine
#                             GEOMETRIC=1 with PIPELINE=1 on the geometric muxes.
#   fpga_fabric_pipe_top      STATIC_CONFIG=1 with the generated pipelined
#                             image (every tile cfg[16]=1).  This is the real
#                             configured pipeline: Yosys sees the registers.
#                             The serial runtime wrappers are config-blind, so
#                             their mapping is unchanged by the pipelined image;
#                             those rows are included to make that explicit.
#   fpga_fabric_regfb_top     STATIC_CONFIG=1, REG_FEEDBACK=1 with the generated
#                             counter/FSM images.  State lives in the routing
#                             taps, so Yosys sees the actual sequential design.
#                             The serial runtime rows with REG_FEEDBACK=1 price
#                             the same mode config-blind (taps plus loader).
#
# The rows are reported so the difference between "the mapped adder" and "the
# programmable fabric that can hold it" is explicit.
#
# Environment:
#   YOSYS=path             yosys binary (default: 0.51 store path, then PATH)
#   PNM_SYNTH_MEM_GB=N     address-space cap in GiB (default 8; 0 = no cap)
#   FABRIC_GEN_DIR=DIR     generated-header directory (default /tmp/...)
#
# Run from the repository root:
#   PNM_SYNTH_MEM_GB=8 bash fabric/synth_fabric.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GEN=${FABRIC_GEN_DIR:-${TMPDIR:-/tmp}/verifabric_fpga_synth}
mkdir -p "$GEN"
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_pipe_route.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_pipe_route.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_sparse.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_sparse.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_sparse.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x8_sparse.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_sparse_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_sparse_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_sparse_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/counter4_4x4_regfb.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/fsm3_4x4_regfb.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_geometric.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_geometric.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_geometric.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2_geometric_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder4_4x4_geometric_pipe.json --out "$GEN" --quiet
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder8_8x4_geometric_pipe.json --out "$GEN" --quiet

# -- tool discovery ----------------------------------------------------------
YOSYS=${YOSYS:-}
if [ -z "$YOSYS" ]; then
    YOSYS=$(ls -d /nix/store/*-yosys-0.51/bin/yosys 2>/dev/null | sort -V | tail -n 1 || true)
    if [ -z "$YOSYS" ] && command -v yosys >/dev/null 2>&1; then
        YOSYS=$(command -v yosys)
    fi
    if [ -z "$YOSYS" ]; then
        YOSYS=$(ls -d /nix/store/*-yosys-*/bin/yosys 2>/dev/null | sort -V | tail -n 1 || true)
    fi
fi
[ -n "$YOSYS" ] && [ -x "$YOSYS" ] || {
    echo "synth_fabric: yosys not found; set YOSYS=path or use nix develop" >&2
    exit 1
}

cap_run() {
    local gb="${PNM_SYNTH_MEM_GB:-8}"
    if [ "$gb" = "0" ] || [ -z "$gb" ]; then
        "$@"
        return
    fi
    local bytes=$((gb * 1024 * 1024 * 1024))
    local kb=$((gb * 1024 * 1024))
    if command -v prlimit >/dev/null 2>&1; then
        prlimit --as="$bytes" -- "$@"
    else
        ( ulimit -v "$kb"; exec "$@" )
    fi
}

# Final statistics block only (earlier passes print their own).
parse_stat() {
    local log=$1
    local block
    block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$log")
    cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
    lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
    dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
    carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
    ram=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_RAM40/{s+=$2} END{print s+0}')
    scope=$(printf '%s\n' "$block" | awk '$1=="$scopeinfo"{print $2; exit}')
    cells=${cells:-0}
    lut4=${lut4:-0}
    dff=${dff:-0}
    carry=${carry:-0}
    ram=${ram:-0}
    scope=${scope:-0}
}

run_top() {
    local top=$1 log=$2 pre=${3:-} rdef=${4:-}
    local read="read_verilog $rdef -I $GEN fabric/lut4_ff.v fabric/fpga_fabric.v fabric/$top.v; \
                $pre synth_ice40 -noabc -noabc9 -top $top; stat"
    if ! cap_run env -u LD_LIBRARY_PATH "$YOSYS" -p "$read" >"$log" 2>&1; then
        echo "synth_fabric: yosys failed for $top (see $log)" >&2
        tail -20 "$log" >&2
        exit 1
    fi
}

echo "== Yosys: synth_ice40 -noabc -noabc9 =="
echo "   $("$YOSYS" -V 2>&1 | head -1)"
echo "   cap: PNM_SYNTH_MEM_GB=${PNM_SYNTH_MEM_GB:-8}"

run_top fpga_fabric_adder_top "$GEN/adder_fixed.yosys.log"
parse_stat "$GEN/adder_fixed.yosys.log"
fixed_cells=$cells fixed_lut4=$lut4 fixed_dff=$dff fixed_carry=$carry fixed_ram=$ram fixed_scope=$scope
fixed_hw=$((fixed_cells - fixed_scope))

run_top fpga_fabric_adder_rt_top "$GEN/adder_rt.yosys.log"
parse_stat "$GEN/adder_rt.yosys.log"
rt_cells=$cells rt_lut4=$lut4 rt_dff=$dff rt_carry=$carry rt_ram=$ram rt_scope=$scope
rt_hw=$((rt_cells - rt_scope))

run_top fpga_fabric_adder_rt_top "$GEN/adder_rt_full.yosys.log" \
    "chparam -set FEEDFORWARD 0 fpga_fabric_adder_rt_top;"
parse_stat "$GEN/adder_rt_full.yosys.log"
full_cells=$cells full_lut4=$lut4 full_dff=$dff full_carry=$carry full_ram=$ram full_scope=$scope
full_hw=$((full_cells - full_scope))

# Configured pipeline (STATIC_CONFIG=1, generated pipelined image).  Yosys
# constant-folds the image and keeps the tile output registers, so these rows
# price the actual pipeline rather than the runtime config-blind fabric.
run_top fpga_fabric_pipe_top "$GEN/pipe_2x2.yosys.log"
parse_stat "$GEN/pipe_2x2.yosys.log"
pipe2_cells=$cells pipe2_lut4=$lut4 pipe2_dff=$dff pipe2_carry=$carry pipe2_ram=$ram pipe2_scope=$scope
pipe2_hw=$((pipe2_cells - pipe2_scope))

run_top fpga_fabric_pipe_top "$GEN/pipe_4x4.yosys.log" "" "-D FABRIC_PIPE_4X4"
parse_stat "$GEN/pipe_4x4.yosys.log"
pipe4_cells=$cells pipe4_lut4=$lut4 pipe4_dff=$dff pipe4_carry=$carry pipe4_ram=$ram pipe4_scope=$scope
pipe4_hw=$((pipe4_cells - pipe4_scope))

# Serial-configuration wrapper (fpga_fabric_serial.v).  The wrapper keeps the
# same fabric and adds the CONFIG_W-bit shift register, so these rows price the
# runtime-configurable design that a serial loader drives.
run_top fpga_fabric_serial "$GEN/serial_2x2.yosys.log"
parse_stat "$GEN/serial_2x2.yosys.log"
serial2_cells=$cells serial2_lut4=$lut4 serial2_dff=$dff serial2_carry=$carry serial2_ram=$ram serial2_scope=$scope
serial2_hw=$((serial2_cells - serial2_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4.yosys.log"
serial4_cells=$cells serial4_lut4=$lut4 serial4_dff=$dff serial4_carry=$carry serial4_ram=$ram serial4_scope=$scope
serial4_hw=$((serial4_cells - serial4_scope))

# Same serial RTL with the pipelined image generated: the image is runtime
# configuration, so the netlist and mapping are expected to be identical.
run_top fpga_fabric_serial "$GEN/serial_2x2_pipe.yosys.log"
parse_stat "$GEN/serial_2x2_pipe.yosys.log"
serial2p_cells=$cells serial2p_lut4=$lut4 serial2p_dff=$dff serial2p_carry=$carry serial2p_ram=$ram serial2p_scope=$scope
serial2p_hw=$((serial2p_cells - serial2p_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_pipe.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_pipe.yosys.log"
serial4p_cells=$cells serial4p_lut4=$lut4 serial4p_dff=$dff serial4p_carry=$carry serial4p_ram=$ram serial4p_scope=$scope
serial4p_hw=$((serial4p_cells - serial4p_scope))

# Routing-pipelined serial wrappers (PIPELINE=1).  These keep the same
# configuration image and add one routing register per tile output, so the
# mapping delta versus the plain serial rows is NTILES extra DFFs.
run_top fpga_fabric_serial "$GEN/serial_2x2_pipe_route.yosys.log" \
    "chparam -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_2x2_pipe_route.yosys.log"
serial2r_cells=$cells serial2r_lut4=$lut4 serial2r_dff=$dff serial2r_carry=$carry serial2r_ram=$ram serial2r_scope=$scope
serial2r_hw=$((serial2r_cells - serial2r_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_pipe_route.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_pipe_route.yosys.log"
serial4r_cells=$cells serial4r_lut4=$lut4 serial4r_dff=$dff serial4r_carry=$carry serial4r_ram=$ram serial4r_scope=$scope
serial4r_hw=$((serial4r_cells - serial4r_scope))

# Sparse/local input routing (SPARSE=1): same fabric and serial loader, but
# each tile input mux sees only external inputs, constants, and the previous
# WINDOW tile outputs.  The packed image changes (smaller input selects), so
# the generated sparse headers are used by the demos; these Yosys rows are
# config-blind like the other serial rows and price the runtime netlist.
run_top fpga_fabric_serial "$GEN/serial_2x2_sparse.yosys.log" \
    "chparam -set SPARSE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_2x2_sparse.yosys.log"
serial2s_cells=$cells serial2s_lut4=$lut4 serial2s_dff=$dff serial2s_carry=$carry serial2s_ram=$ram serial2s_scope=$scope
serial2s_hw=$((serial2s_cells - serial2s_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_sparse.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_sparse.yosys.log"
serial4s_cells=$cells serial4s_lut4=$lut4 serial4s_dff=$dff serial4s_carry=$carry serial4s_ram=$ram serial4s_scope=$scope
serial4s_hw=$((serial4s_cells - serial4s_scope))

# 8-bit adder scale points: 8x4 (32 tiles) and 8x8 (64 tiles), sparse/local.
# The 8-bit ripple-carry adder uses 16 tiles; the remaining tiles are spares.
# These rows price the larger runtime fabrics, not the mapped adder itself.
run_top fpga_fabric_serial "$GEN/serial_8x4_sparse.yosys.log" \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_8x4_sparse.yosys.log"
serial8x4s_cells=$cells serial8x4s_lut4=$lut4 serial8x4s_dff=$dff serial8x4s_carry=$carry serial8x4s_ram=$ram serial8x4s_scope=$scope
serial8x4s_hw=$((serial8x4s_cells - serial8x4s_scope))

run_top fpga_fabric_serial "$GEN/serial_8x8_sparse.yosys.log" \
    "chparam -set ROWS 8 -set COLS 8 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_8x8_sparse.yosys.log"
serial8x8s_cells=$cells serial8x8s_lut4=$lut4 serial8x8s_dff=$dff serial8x8s_carry=$carry serial8x8s_ram=$ram serial8x8s_scope=$scope
serial8x8s_hw=$((serial8x8s_cells - serial8x8s_scope))

# Combined sparse/local + routing pipeline (SPARSE=1, PIPELINE=1).  These keep
# the sparse input muxes (and therefore the sparse configuration width) and add
# one routing register per tile output.  They are the mapping half of the
# measured sparse+pipeline scaling point.
run_top fpga_fabric_serial "$GEN/sparse_2x2_pipe_route.yosys.log" \
    "chparam -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/sparse_2x2_pipe_route.yosys.log"
sparse2r_cells=$cells sparse2r_lut4=$lut4 sparse2r_dff=$dff sparse2r_carry=$carry sparse2r_ram=$ram sparse2r_scope=$scope
sparse2r_hw=$((sparse2r_cells - sparse2r_scope))

run_top fpga_fabric_serial "$GEN/sparse_4x4_pipe_route.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/sparse_4x4_pipe_route.yosys.log"
sparse4r_cells=$cells sparse4r_lut4=$lut4 sparse4r_dff=$dff sparse4r_carry=$carry sparse4r_ram=$ram sparse4r_scope=$scope
sparse4r_hw=$((sparse4r_cells - sparse4r_scope))

run_top fpga_fabric_serial "$GEN/sparse_8x4_pipe_route.yosys.log" \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/sparse_8x4_pipe_route.yosys.log"
sparse8x4r_cells=$cells sparse8x4r_lut4=$lut4 sparse8x4r_dff=$dff sparse8x4r_carry=$carry sparse8x4r_ram=$ram sparse8x4r_scope=$scope
sparse8x4r_hw=$((sparse8x4r_cells - sparse8x4r_scope))

# Geometric sparse/local input routing (SPARSE=1, GEOMETRIC=1, WINDOW=2).  Each
# tile input sees external inputs, constants, and the strictly earlier tiles
# inside Manhattan distance 2 on the snake-mapped grid.  The netlist is
# config-blind like the other serial rows, so these rows price the runtime
# fabric.  The 2x2/8x4 widths match linear sparse; the 4x4 grows to 617 bits
# because the Manhattan window has more distinct predecessors than W=4.
run_top fpga_fabric_serial "$GEN/geo_2x2.yosys.log" \
    "chparam -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
parse_stat "$GEN/geo_2x2.yosys.log"
geo2_cells=$cells geo2_lut4=$lut4 geo2_dff=$dff geo2_carry=$carry geo2_ram=$ram geo2_scope=$scope
geo2_hw=$((geo2_cells - geo2_scope))

run_top fpga_fabric_serial "$GEN/geo_4x4.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
parse_stat "$GEN/geo_4x4.yosys.log"
geo4_cells=$cells geo4_lut4=$lut4 geo4_dff=$dff geo4_carry=$carry geo4_ram=$ram geo4_scope=$scope
geo4_hw=$((geo4_cells - geo4_scope))

run_top fpga_fabric_serial "$GEN/geo_8x4.yosys.log" \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
parse_stat "$GEN/geo_8x4.yosys.log"
geo8x4_cells=$cells geo8x4_lut4=$lut4 geo8x4_dff=$dff geo8x4_carry=$carry geo8x4_ram=$ram geo8x4_scope=$scope
geo8x4_hw=$((geo8x4_cells - geo8x4_scope))

# Combined geometric + routing pipeline (SPARSE=1, GEOMETRIC=1, WINDOW=2,
# PIPELINE=1).  These keep the geometric input muxes (and therefore the
# geometric configuration width) and add one routing register per tile output.
# They are the mapping half of the measured geometric+pipeline scaling point.
run_top fpga_fabric_serial "$GEN/geo_2x2_pipe_route.yosys.log" \
    "chparam -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/geo_2x2_pipe_route.yosys.log"
geo2r_cells=$cells geo2r_lut4=$lut4 geo2r_dff=$dff geo2r_carry=$carry geo2r_ram=$ram geo2r_scope=$scope
geo2r_hw=$((geo2r_cells - geo2r_scope))

run_top fpga_fabric_serial "$GEN/geo_4x4_pipe_route.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/geo_4x4_pipe_route.yosys.log"
geo4r_cells=$cells geo4r_lut4=$lut4 geo4r_dff=$dff geo4r_carry=$carry geo4r_ram=$ram geo4r_scope=$scope
geo4r_hw=$((geo4r_cells - geo4r_scope))

run_top fpga_fabric_serial "$GEN/geo_8x4_pipe_route.yosys.log" \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
parse_stat "$GEN/geo_8x4_pipe_route.yosys.log"
geo8x4r_cells=$cells geo8x4r_lut4=$lut4 geo8x4r_dff=$dff geo8x4r_carry=$carry geo8x4r_ram=$ram geo8x4r_scope=$scope
geo8x4r_hw=$((geo8x4r_cells - geo8x4r_scope))

# Registered-feedback sequential images (REG_FEEDBACK=1).  The fixed rows fold
# the counter/FSM image and keep the tap registers, so they price the actual
# mapped sequential design.  The serial runtime rows keep the whole config-blind
# fabric: the dense 612/602-bit config path plus one tap register per tile.
run_top fpga_fabric_regfb_top "$GEN/regfb4_counter.yosys.log"
parse_stat "$GEN/regfb4_counter.yosys.log"
regfb4c_cells=$cells regfb4c_lut4=$lut4 regfb4c_dff=$dff regfb4c_carry=$carry regfb4c_ram=$ram regfb4c_scope=$scope
regfb4c_hw=$((regfb4c_cells - regfb4c_scope))

run_top fpga_fabric_regfb_top "$GEN/regfb4_fsm.yosys.log" "" "-D FABRIC_REGFB_FSM"
parse_stat "$GEN/regfb4_fsm.yosys.log"
regfb4f_cells=$cells regfb4f_lut4=$lut4 regfb4f_dff=$dff regfb4f_carry=$carry regfb4f_ram=$ram regfb4f_scope=$scope
regfb4f_hw=$((regfb4f_cells - regfb4f_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_regfb.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set REG_FEEDBACK 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_regfb.yosys.log"
serial4rfb_cells=$cells serial4rfb_lut4=$lut4 serial4rfb_dff=$dff serial4rfb_carry=$carry serial4rfb_ram=$ram serial4rfb_scope=$scope
serial4rfb_hw=$((serial4rfb_cells - serial4rfb_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_regfb_counter.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 1 -set N_OUT 4 -set REG_FEEDBACK 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_regfb_counter.yosys.log"
serial4rc_cells=$cells serial4rc_lut4=$lut4 serial4rc_dff=$dff serial4rc_carry=$carry serial4rc_ram=$ram serial4rc_scope=$scope
serial4rc_hw=$((serial4rc_cells - serial4rc_scope))

run_top fpga_fabric_serial "$GEN/serial_4x4_regfb_fsm.yosys.log" \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 1 -set N_OUT 2 -set REG_FEEDBACK 1 fpga_fabric_serial;"
parse_stat "$GEN/serial_4x4_regfb_fsm.yosys.log"
serial4rf_cells=$cells serial4rf_lut4=$lut4 serial4rf_dff=$dff serial4rf_carry=$carry serial4rf_ram=$ram serial4rf_scope=$scope
serial4rf_hw=$((serial4rf_cells - serial4rf_scope))

echo ""
echo "LUT-level fabric, iCE40 mapping (Yosys 0.51, no ABC, no PnR)"
echo "  images: adder_2x2 (144-bit config, 4 tiles); adder4_4x4 (617-bit config, 16 tiles)"
echo "          sparse adder_2x2 (144-bit); sparse adder4_4x4 (553-bit);"
echo "          sparse adder8_8x4 (1238-bit, 32 tiles); sparse adder8_8x8 (2431-bit, 64 tiles)"
echo "          sparse+pipeline reuse the sparse images (route registers are RTL)"
echo "          geometric 2x2/4x4/8x4 (144/617/1238-bit, Manhattan radius 2)"
echo "          geometric+pipeline reuse the geometric images (route registers are RTL)"
echo "          regfb4 counter/FSM (612/602-bit dense images, 16-tile registered taps)"
printf "  %-46s %-38s %s\n" "variant" "hardware cells (Yosys total)" "SB_LUT4 / SB_DFF* / SB_CARRY / SB_RAM40"
printf "  %-46s %-38s %s\n" \
    "configured adder (STATIC_CONFIG=1)" \
    "$fixed_hw ($fixed_cells incl. $fixed_scope scopeinfo)" \
    "$fixed_lut4 / $fixed_dff / $fixed_carry / $fixed_ram"
printf "  %-46s %-38s %s\n" \
    "configured pipelined adder 2x2 (latency 2)" \
    "$pipe2_hw ($pipe2_cells incl. $pipe2_scope scopeinfo)" \
    "$pipe2_lut4 / $pipe2_dff / $pipe2_carry / $pipe2_ram"
printf "  %-46s %-38s %s\n" \
    "configured pipelined adder 4x4 (latency 4)" \
    "$pipe4_hw ($pipe4_cells incl. $pipe4_scope scopeinfo)" \
    "$pipe4_lut4 / $pipe4_dff / $pipe4_carry / $pipe4_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 runtime fabric, feed-forward (STATIC_CONFIG=0)" \
    "$rt_hw ($rt_cells incl. $rt_scope scopeinfo)" \
    "$rt_lut4 / $rt_dff / $rt_carry / $rt_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 experimental full crossbar (FEEDFORWARD=0)" \
    "$full_hw ($full_cells incl. $full_scope scopeinfo)" \
    "$full_lut4 / $full_dff / $full_carry / $full_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime (144-bit shift reg)" \
    "$serial2_hw ($serial2_cells incl. $serial2_scope scopeinfo)" \
    "$serial2_lut4 / $serial2_dff / $serial2_carry / $serial2_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime (617-bit shift reg)" \
    "$serial4_hw ($serial4_cells incl. $serial4_scope scopeinfo)" \
    "$serial4_lut4 / $serial4_dff / $serial4_carry / $serial4_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, pipelined image (config-blind)" \
    "$serial2p_hw ($serial2p_cells incl. $serial2p_scope scopeinfo)" \
    "$serial2p_lut4 / $serial2p_dff / $serial2p_carry / $serial2p_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, pipelined image (config-blind)" \
    "$serial4p_hw ($serial4p_cells incl. $serial4p_scope scopeinfo)" \
    "$serial4p_lut4 / $serial4p_dff / $serial4p_carry / $serial4p_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, routing-pipelined (PIPELINE=1)" \
    "$serial2r_hw ($serial2r_cells incl. $serial2r_scope scopeinfo)" \
    "$serial2r_lut4 / $serial2r_dff / $serial2r_carry / $serial2r_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, routing-pipelined (PIPELINE=1)" \
    "$serial4r_hw ($serial4r_cells incl. $serial4r_scope scopeinfo)" \
    "$serial4r_lut4 / $serial4r_dff / $serial4r_carry / $serial4r_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, sparse/local (SPARSE=1, W=4)" \
    "$serial2s_hw ($serial2s_cells incl. $serial2s_scope scopeinfo)" \
    "$serial2s_lut4 / $serial2s_dff / $serial2s_carry / $serial2s_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, sparse/local (SPARSE=1, W=4)" \
    "$serial4s_hw ($serial4s_cells incl. $serial4s_scope scopeinfo)" \
    "$serial4s_lut4 / $serial4s_dff / $serial4s_carry / $serial4s_ram"
printf "  %-46s %-38s %s\n" \
    "8x4 serial runtime, sparse/local (SPARSE=1, W=4)" \
    "$serial8x4s_hw ($serial8x4s_cells incl. $serial8x4s_scope scopeinfo)" \
    "$serial8x4s_lut4 / $serial8x4s_dff / $serial8x4s_carry / $serial8x4s_ram"
printf "  %-46s %-38s %s\n" \
    "8x8 serial runtime, sparse/local (SPARSE=1, W=4)" \
    "$serial8x8s_hw ($serial8x8s_cells incl. $serial8x8s_scope scopeinfo)" \
    "$serial8x8s_lut4 / $serial8x8s_dff / $serial8x8s_carry / $serial8x8s_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, sparse+pipeline (SPARSE=1, P=1)" \
    "$sparse2r_hw ($sparse2r_cells incl. $sparse2r_scope scopeinfo)" \
    "$sparse2r_lut4 / $sparse2r_dff / $sparse2r_carry / $sparse2r_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, sparse+pipeline (SPARSE=1, P=1)" \
    "$sparse4r_hw ($sparse4r_cells incl. $sparse4r_scope scopeinfo)" \
    "$sparse4r_lut4 / $sparse4r_dff / $sparse4r_carry / $sparse4r_ram"
printf "  %-46s %-38s %s\n" \
    "8x4 serial runtime, sparse+pipeline (SPARSE=1, P=1)" \
    "$sparse8x4r_hw ($sparse8x4r_cells incl. $sparse8x4r_scope scopeinfo)" \
    "$sparse8x4r_lut4 / $sparse8x4r_dff / $sparse8x4r_carry / $sparse8x4r_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, geometric (SPARSE=1, GEO=1, W=2)" \
    "$geo2_hw ($geo2_cells incl. $geo2_scope scopeinfo)" \
    "$geo2_lut4 / $geo2_dff / $geo2_carry / $geo2_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, geometric (SPARSE=1, GEO=1, W=2)" \
    "$geo4_hw ($geo4_cells incl. $geo4_scope scopeinfo)" \
    "$geo4_lut4 / $geo4_dff / $geo4_carry / $geo4_ram"
printf "  %-46s %-38s %s\n" \
    "8x4 serial runtime, geometric (SPARSE=1, GEO=1, W=2)" \
    "$geo8x4_hw ($geo8x4_cells incl. $geo8x4_scope scopeinfo)" \
    "$geo8x4_lut4 / $geo8x4_dff / $geo8x4_carry / $geo8x4_ram"
printf "  %-46s %-38s %s\n" \
    "2x2 serial runtime, geometric+pipeline (GEO=1, P=1)" \
    "$geo2r_hw ($geo2r_cells incl. $geo2r_scope scopeinfo)" \
    "$geo2r_lut4 / $geo2r_dff / $geo2r_carry / $geo2r_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, geometric+pipeline (GEO=1, P=1)" \
    "$geo4r_hw ($geo4r_cells incl. $geo4r_scope scopeinfo)" \
    "$geo4r_lut4 / $geo4r_dff / $geo4r_carry / $geo4r_ram"
printf "  %-46s %-38s %s\n" \
    "8x4 serial runtime, geometric+pipeline (GEO=1, P=1)" \
    "$geo8x4r_hw ($geo8x4r_cells incl. $geo8x4r_scope scopeinfo)" \
    "$geo8x4r_lut4 / $geo8x4r_dff / $geo8x4r_carry / $geo8x4r_ram"
printf "  %-46s %-38s %s\n" \
    "configured regfb 4x4 counter (REG_FEEDBACK=1)" \
    "$regfb4c_hw ($regfb4c_cells incl. $regfb4c_scope scopeinfo)" \
    "$regfb4c_lut4 / $regfb4c_dff / $regfb4c_carry / $regfb4c_ram"
printf "  %-46s %-38s %s\n" \
    "configured regfb 4x4 mod-3 FSM (REG_FEEDBACK=1)" \
    "$regfb4f_hw ($regfb4f_cells incl. $regfb4f_scope scopeinfo)" \
    "$regfb4f_lut4 / $regfb4f_dff / $regfb4f_carry / $regfb4f_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, regfb dense shape (617-bit)" \
    "$serial4rfb_hw ($serial4rfb_cells incl. $serial4rfb_scope scopeinfo)" \
    "$serial4rfb_lut4 / $serial4rfb_dff / $serial4rfb_carry / $serial4rfb_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, regfb counter (612-bit)" \
    "$serial4rc_hw ($serial4rc_cells incl. $serial4rc_scope scopeinfo)" \
    "$serial4rc_lut4 / $serial4rc_dff / $serial4rc_carry / $serial4rc_ram"
printf "  %-46s %-38s %s\n" \
    "4x4 serial runtime, regfb mod-3 FSM (602-bit)" \
    "$serial4rf_hw ($serial4rf_cells incl. $serial4rf_scope scopeinfo)" \
    "$serial4rf_lut4 / $serial4rf_dff / $serial4rf_carry / $serial4rf_ram"
echo "  (pre-place-and-route mapping proxy; no ABC, board, timing, or power)"
echo "  configured pipeline rows set cfg[16]=1 and let Yosys fold the image;"
echo "  the serial runtime rows are config-blind and add no pipeline hardware."
echo "  routing-pipelined rows add NTILES routing registers (4 or 16 DFF) and"
echo "  keep the same packed image."
echo "  regfb rows keep the tap registers (16 DFF) and let the tile graph contain"
echo "  cycles; the fixed rows fold the counter/FSM image, the serial rows price"
echo "  the config-blind runtime fabric."
echo "  geometric rows elaborate SPARSE=1 GEOMETRIC=1 WINDOW=2: a Manhattan-radius"
echo "  window on the snake-mapped grid, strictly earlier tiles only.  The 4x4"
echo "  window reserves 17 local sources (617-bit image); 2x2/8x4 match sparse."
echo "  geometric+pipeline rows add PIPELINE=1 on the same geometric muxes: one"
echo "  routing register per tile output, keeping the same packed image."
echo "  logs: $GEN/adder_fixed.yosys.log"
echo "        $GEN/adder_rt.yosys.log"
echo "        $GEN/adder_rt_full.yosys.log"
echo "        $GEN/pipe_2x2.yosys.log"
echo "        $GEN/pipe_4x4.yosys.log"
echo "        $GEN/serial_2x2.yosys.log"
echo "        $GEN/serial_4x4.yosys.log"
echo "        $GEN/serial_2x2_pipe_route.yosys.log"
echo "        $GEN/serial_4x4_pipe_route.yosys.log"
echo "        $GEN/serial_2x2_sparse.yosys.log"
echo "        $GEN/serial_4x4_sparse.yosys.log"
echo "        $GEN/serial_8x4_sparse.yosys.log"
echo "        $GEN/serial_8x8_sparse.yosys.log"
echo "        $GEN/sparse_2x2_pipe_route.yosys.log"
echo "        $GEN/sparse_4x4_pipe_route.yosys.log"
echo "        $GEN/sparse_8x4_pipe_route.yosys.log"
echo "        $GEN/regfb4_counter.yosys.log"
echo "        $GEN/regfb4_fsm.yosys.log"
echo "        $GEN/serial_4x4_regfb.yosys.log"
echo "        $GEN/serial_4x4_regfb_counter.yosys.log"
echo "        $GEN/serial_4x4_regfb_fsm.yosys.log"
echo "        $GEN/geo_2x2.yosys.log"
echo "        $GEN/geo_4x4.yosys.log"
echo "        $GEN/geo_8x4.yosys.log"
echo "        $GEN/geo_2x2_pipe_route.yosys.log"
echo "        $GEN/geo_4x4_pipe_route.yosys.log"
echo "        $GEN/geo_8x4_pipe_route.yosys.log"
