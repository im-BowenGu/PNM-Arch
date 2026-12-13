#!/usr/bin/env bash
# pnr_fabric.sh — place-and-route the LUT-level fabric on iCE40 HX8K.
#
# Flow (the 2x2 rows share the generated 144-bit adder image; the 4x4 serial
# row uses the 617-bit image and the serial wrapper):
#   Yosys 0.51      synth_ice40 -noabc -noabc9
#   nextpnr-ice40   --hx8k --package ct256, PCF timing target, auto-placed IO
#   icepack         .asc -> .bin
#
# Default rows:
#   fixed    fpga_fabric_adder_top     STATIC_CONFIG=1, feed-forward image
#   pipe2    fpga_fabric_pipe_top      STATIC_CONFIG=1, 2x2 pipelined image
#   pipe4    fpga_fabric_pipe_top      STATIC_CONFIG=1, 4x4 pipelined image
#   runtime  fpga_fabric_adder_rt_top  STATIC_CONFIG=0, FEEDFORWARD=1 (default)
#
# The runtime row is the PnR-clean programmable fabric: the feed-forward mask
# makes the routing graph a DAG, so nextpnr can complete timing analysis and
# report an Fmax.  The fixed non-pipelined row is a constant-folded
# combinational adder with no interior timing paths, so it usually reports no
# Fmax; that is expected.  The pipe rows fold the pipelined image, so the tile
# output registers are real timing endpoints and nextpnr reports an Fmax.
#
# The serial runtime rows are configuration-blind: the fabric already contains
# every tile's output register, and cfg[16] only selects it at runtime.  The
# serial2p/serial4p rows re-run the same RTL with the pipelined image generated
# to measure that explicitly; their netlists and Fmax are expected to match
# serial2/serial4.
#
# Optional experimental row:
#   PNM_PNR_FULL_CROSSBAR=1  also route STATIC_CONFIG=0, FEEDFORWARD=0.  The
#   legacy fully-connected crossbar is not PnR-clean and nextpnr is expected to
#   fail timing analysis with combinational loops.
#
# Serial-config rows (always routed):
#   serial2  fpga_fabric_serial, defaults (2x2, 144-bit shift register)
#   serial4  fpga_fabric_serial, ROWS=4 COLS=4 N_IN=9 N_OUT=5 (617-bit shift
#            register).  The serial wrapper keeps the runtime configurable
#            fabric and adds the shift register; it uses 19 top-level I/O.  A
#            parallel 4x4 config bus would need 617 cfg-in pins plus the 19
#            signal pins, far beyond HX8K's 206, which is why the 4x4 runtime
#            point uses the serial loader.
#   serial2r fpga_fabric_serial with PIPELINE=1, 2x2
#   serial4r fpga_fabric_serial with PIPELINE=1, ROWS=4 COLS=4 N_IN=9 N_OUT=5
#            These are the true routing-pipelined runtime fabrics: every tile
#            output enters the routing pool through a register, so there is no
#            combinational inter-tile tile-output path.  The packed image is
#            identical to the plain serial rows (routing registers are RTL,
#            not configuration bits); the difference is the netlist and the
#            reported timing, not the bitstream.
#   serial2s fpga_fabric_serial with SPARSE=1, 2x2
#   serial4s fpga_fabric_serial with SPARSE=1, ROWS=4 COLS=4 N_IN=9 N_OUT=5
#            Sparse/local input routing: each tile input mux sees external
#            inputs, constants, and the previous WINDOW=4 tile outputs.  The
#            4x4 image shrinks from 617 to 553 config bits.  This is a
#            simplified connection-block stand-in, not a commercial switchbox.
#   sparse2r  fpga_fabric_serial with SPARSE=1 and PIPELINE=1, 2x2
#   sparse4r  fpga_fabric_serial with SPARSE=1 and PIPELINE=1, 4x4
#   sparse8x4r fpga_fabric_serial with SPARSE=1 and PIPELINE=1, 8x4
#            The combined point: the sparse local-window muxes plus one routing
#            register per tile output.  The packed image is identical to the
#            corresponding sparse row; only the netlist and route latency
#            differ (2/4/8 clock edges for the adders).
#   geo2     fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2, 2x2
#   geo4     fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2, 4x4
#   geo8x4   fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2, 8x4
#            Geometric sparse/local window: each tile input sees external
#            inputs, constants, and the strictly earlier tiles inside Manhattan
#            distance 2 on the snake-mapped grid.  The strictly-earlier filter
#            keeps the routing DAG.  2x2/8x4 images match linear sparse; the 4x4
#            image grows to 617 bits because the window has 6 distinct
#            predecessors.  Still a simplified connection block, not placement.
#   geo2r    fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2 PIPELINE=1
#   geo4r    fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2 PIPELINE=1
#   geo8x4r  fpga_fabric_serial with SPARSE=1 GEOMETRIC=1 WINDOW=2 PIPELINE=1
#            The combined geometric+routing-pipeline point: the Manhattan-window
#            muxes plus one routing register per tile output.  The packed image
#            is identical to the geometric row; only the netlist and route
#            latency differ (2/4/8 clock edges for the adders).
#   regfb4counter fpga_fabric_regfb_top with the 4-bit counter image
#   regfb4fsm     fpga_fabric_regfb_top with the 2-bit mod-3 FSM image
#            STATIC_CONFIG=1, REG_FEEDBACK=1.  State lives in the routing taps,
#            so the tile graph may contain cycles and nextpnr must still report
#            no combinational loops.  These are the mapped sequential designs.
#   serial4rc fpga_fabric_serial with REG_FEEDBACK=1, counter shape
#   serial4rf fpga_fabric_serial with REG_FEEDBACK=1, FSM shape
#            Config-blind runtime fabric in registered-feedback mode: dense pool
#            (612/602-bit config), 16 tap registers, plus the serial loader.
#   serial4rfb fpga_fabric_serial with REG_FEEDBACK=1, dense adder shape
#            The 617-bit dense runtime shape with tap registers, for comparison
#            with serial4 (the same shape without registered feedback).
#
# Optional environment:
#   PNM_SYNTH_MEM_GB=N       address-space cap in GiB (default 8; 0 = no cap)
#   PNM_ICE40_FREQ=N         timing target in MHz (default 50)
#   PNM_ICE40_PACKAGE=       nextpnr package (default ct256)
#   PNM_PNR_OUT=DIR          output directory (default /tmp/verifabric_fpga_pnr)
#   FABRIC_GEN_DIR=DIR       generated-header directory
#   YOSYS=path               yosys binary
#   NEXTPNR=path             nextpnr-ice40 binary
#   ICEPACK=path             icepack binary
#
# Run from the repository root:
#   PNM_SYNTH_MEM_GB=8 bash fabric/pnr_fabric.sh
# or with the tools from a Nix shell:
#   nix shell nixpkgs#nextpnr nixpkgs#icestorm --command \
#     env PNM_SYNTH_MEM_GB=8 bash fabric/pnr_fabric.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GEN=${FABRIC_GEN_DIR:-${TMPDIR:-/tmp}/verifabric_fpga_pnr_gen}
OUT=${PNM_PNR_OUT:-${TMPDIR:-/tmp}/verifabric_fpga_pnr}
FREQ=${PNM_ICE40_FREQ:-50}
PACKAGE=${PNM_ICE40_PACKAGE:-ct256}
DEVICE=${PNM_ICE40_DEVICE:---hx8k}
FULL=${PNM_PNR_FULL_CROSSBAR:-0}

mkdir -p "$GEN" "$OUT"
python3 fabric/gen_fabric_config.py \
    --spec fabric/specs/adder_2x2.json --out "$GEN" --quiet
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
    echo "pnr_fabric: yosys not found; set YOSYS=path or use nix develop" >&2
    exit 1
}

NEXTPNR_CMD=()
ICEPACK_CMD=()
if [ -n "${NEXTPNR:-}" ]; then
    NEXTPNR_CMD=("$NEXTPNR")
elif command -v nextpnr-ice40 >/dev/null 2>&1; then
    NEXTPNR_CMD=(nextpnr-ice40)
elif command -v nix >/dev/null 2>&1; then
    NEXTPNR_CMD=(nix shell nixpkgs#nextpnr nixpkgs#icestorm --command nextpnr-ice40)
else
    echo "pnr_fabric: nextpnr-ice40 not found; set NEXTPNR=path or use nix shell" >&2
    exit 1
fi
if [ -n "${ICEPACK:-}" ]; then
    ICEPACK_CMD=("$ICEPACK")
elif command -v icepack >/dev/null 2>&1; then
    ICEPACK_CMD=(icepack)
elif command -v nix >/dev/null 2>&1; then
    ICEPACK_CMD=(nix shell nixpkgs#nextpnr nixpkgs#icestorm --command icepack)
else
    echo "pnr_fabric: icepack not found; set ICEPACK=path or use nix shell" >&2
    exit 1
fi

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

declare -A S_CELLS S_LUT4 S_DFF S_CARRY S_RAM S_SCOPE
declare -A P_OK P_LC P_RAM P_IO P_GB P_FMAX P_LOOPS P_BIN
STATUS=0

parse_yosys() {
    local log=$1
    local block
    block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$log")
    cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
    lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
    dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
    carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
    ram=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_RAM40/{s+=$2} END{print s+0}')
    scope=$(printf '%s\n' "$block" | awk '$1=="$scopeinfo"{print $2; exit}')
    cells=${cells:-0}; lut4=${lut4:-0}; dff=${dff:-0}
    carry=${carry:-0}; ram=${ram:-0}; scope=${scope:-0}
}

synth() {
    local name=$1 top=$2 pre=${3:-} rdef=${4:-}
    local log=$OUT/${name}.yosys.log
    local json=$OUT/${name}.json
    local read="read_verilog $rdef -I $GEN fabric/lut4_ff.v fabric/fpga_fabric.v fabric/$top.v; \
                ${pre} synth_ice40 -noabc -noabc9 -top $top -json $json; stat"
    if ! cap_run env -u LD_LIBRARY_PATH "$YOSYS" -p "$read" >"$log" 2>&1; then
        echo "pnr_fabric: yosys failed for $name (see $log)" >&2
        tail -20 "$log" >&2
        exit 1
    fi
    parse_yosys "$log"
    S_CELLS[$name]=$cells S_LUT4[$name]=$lut4 S_DFF[$name]=$dff
    S_CARRY[$name]=$carry S_RAM[$name]=$ram S_SCOPE[$name]=$scope
}

util_field() {
    local log=$1 key=$2 value
    value=$(grep -E "$key:[[:space:]]+[0-9]" "$log" | tail -n 1 \
        | sed -E "s/^.*$key:[[:space:]]*//; s/[[:space:]]+/ /g; s#/ #/#; s/^ //; s/ $//" || true)
    [ -n "$value" ] || value="?"
    printf '%s' "$value"
}

pnr() {
    local name=$1
    local log=$OUT/${name}.nextpnr.log
    local json=$OUT/${name}.json
    local asc=$OUT/${name}.asc
    local bin=$OUT/${name}.bin
    local report=$OUT/${name}.report.json
    P_LOOPS[$name]=0
    P_FMAX[$name]="none"
    P_BIN[$name]="none"
    P_OK[$name]=1

    if ! cap_run "${NEXTPNR_CMD[@]}" \
        "$DEVICE" --package "$PACKAGE" \
        --json "$json" --pcf fabric/pnr_fabric.pcf \
        --pcf-allow-unconstrained \
        --freq "$FREQ" --timing-allow-fail \
        --asc "$asc" --report "$report" >"$log" 2>&1; then
        P_OK[$name]=0
    fi

    P_LC[$name]=$(util_field "$log" "ICESTORM_LC")
    P_RAM[$name]=$(util_field "$log" "ICESTORM_RAM")
    P_IO[$name]=$(util_field "$log" "SB_IO")
    P_GB[$name]=$(util_field "$log" "SB_GB")

    if grep -qi "combinational loops" "$log"; then
        P_LOOPS[$name]=1
    fi

    local fmax
    fmax=$(grep -oE "Max frequency for clock '[^']+': [0-9.]+ MHz" "$log" | tail -n 1 || true)
    if [ -n "$fmax" ]; then
        P_FMAX[$name]=$(printf '%s\n' "$fmax" | grep -oE '[0-9.]+ MHz')
    elif grep -q "No Fmax available" "$log"; then
        P_FMAX[$name]="none (no interior timing paths)"
    fi

    # Prefer the report JSON's achieved value when nextpnr wrote one.
    if [ -f "$report" ]; then
        local fmax_json
        fmax_json=$(python3 -c \
            "import json,sys;d=json.load(open(sys.argv[1]));print(round(next(iter(d['fmax'].values()))['achieved'],2))" \
            "$report" 2>/dev/null || true)
        [ -n "$fmax_json" ] && P_FMAX[$name]="$fmax_json MHz"
    fi

    if [ "${P_OK[$name]}" = "1" ] && [ -f "$asc" ]; then
        if cap_run "${ICEPACK_CMD[@]}" "$asc" "$bin" >"$OUT/${name}.icepack.log" 2>&1; then
            P_BIN[$name]=$(wc -c <"$bin" 2>/dev/null | tr -d ' ' || echo "?")
            [ -n "${P_BIN[$name]}" ] && P_BIN[$name]="${P_BIN[$name]} bytes"
        fi
    fi

    if [ "${P_OK[$name]}" = "0" ]; then
        echo "pnr_fabric: nextpnr did not complete for $name (see $log)" >&2
        tail -8 "$log" >&2
    fi
}

echo "== Yosys: synth_ice40 -noabc -noabc9 =="
echo "   $("$YOSYS" -V 2>&1 | head -1)"
echo "   cap: PNM_SYNTH_MEM_GB=${PNM_SYNTH_MEM_GB:-8}"

synth fixed fpga_fabric_adder_top
synth pipe2 fpga_fabric_pipe_top
synth pipe4 fpga_fabric_pipe_top "" "-D FABRIC_PIPE_4X4"
synth runtime fpga_fabric_adder_rt_top
if [ "$FULL" = "1" ]; then
    synth full fpga_fabric_adder_rt_top "chparam -set FEEDFORWARD 0 fpga_fabric_adder_rt_top;"
fi
synth serial2 fpga_fabric_serial
synth serial4 fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 fpga_fabric_serial;"
synth serial2p fpga_fabric_serial
synth serial4p fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 fpga_fabric_serial;"
synth serial2r fpga_fabric_serial "chparam -set PIPELINE 1 fpga_fabric_serial;"
synth serial4r fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set PIPELINE 1 fpga_fabric_serial;"
synth serial2s fpga_fabric_serial "chparam -set SPARSE 1 fpga_fabric_serial;"
synth serial4s fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 fpga_fabric_serial;"
synth serial8x4s fpga_fabric_serial \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 fpga_fabric_serial;"
synth sparse2r fpga_fabric_serial \
    "chparam -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
synth sparse4r fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
synth sparse8x4r fpga_fabric_serial \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set PIPELINE 1 fpga_fabric_serial;"
synth geo2 fpga_fabric_serial \
    "chparam -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
synth geo4 fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
synth geo8x4 fpga_fabric_serial \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 fpga_fabric_serial;"
synth geo2r fpga_fabric_serial \
    "chparam -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
synth geo4r fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
synth geo8x4r fpga_fabric_serial \
    "chparam -set ROWS 8 -set COLS 4 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 -set GEOMETRIC 1 -set WINDOW 2 -set PIPELINE 1 fpga_fabric_serial;"
synth regfb4counter fpga_fabric_regfb_top
synth regfb4fsm fpga_fabric_regfb_top "" "-D FABRIC_REGFB_FSM"
synth serial4rfb fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 9 -set N_OUT 5 -set REG_FEEDBACK 1 fpga_fabric_serial;"
synth serial4rc fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 1 -set N_OUT 4 -set REG_FEEDBACK 1 fpga_fabric_serial;"
synth serial4rf fpga_fabric_serial \
    "chparam -set ROWS 4 -set COLS 4 -set N_IN 1 -set N_OUT 2 -set REG_FEEDBACK 1 fpga_fabric_serial;"
if [ "${PNM_PNR_SCALE_8X8:-0}" = "1" ]; then
    synth serial8x8s fpga_fabric_serial \
        "chparam -set ROWS 8 -set COLS 8 -set N_IN 17 -set N_OUT 9 -set SPARSE 1 fpga_fabric_serial;"
fi

echo "== nextpnr-ice40: $DEVICE --package $PACKAGE --freq $FREQ =="
pnr fixed
pnr pipe2
pnr pipe4
pnr runtime
if [ "$FULL" = "1" ]; then
    pnr full
fi
pnr serial2
pnr serial4
pnr serial2p
pnr serial4p
pnr serial2r
pnr serial4r
pnr serial2s
pnr serial4s
pnr serial8x4s
pnr sparse2r
pnr sparse4r
pnr sparse8x4r
pnr geo2
pnr geo4
pnr geo8x4
pnr geo2r
pnr geo4r
pnr geo8x4r
pnr regfb4counter
pnr regfb4fsm
pnr serial4rfb
pnr serial4rc
pnr serial4rf
if [ "${PNM_PNR_SCALE_8X8:-0}" = "1" ]; then
    pnr serial8x8s
fi

echo ""
echo "LUT-level fabric, iCE40 HX8K place-and-route (nextpnr routed estimate)"
echo "  images: adder_2x2 (144-bit config, 4 tiles); adder4_4x4 (617-bit config, 16 tiles)"
echo "          sparse adder_2x2 (144-bit); sparse adder4_4x4 (553-bit)"
echo "          sparse adder8_8x4 (1238-bit, 32 tiles); sparse adder8_8x8 (2431-bit, 64 tiles)"
echo "          sparse+pipeline reuse the sparse images (route registers are RTL)"
echo "          geometric 2x2/4x4/8x4 (144/617/1238-bit, Manhattan radius 2)"
echo "          geometric+pipeline reuse the geometric images (route registers are RTL)"
echo "          regfb4 counter/FSM (612/602-bit dense images, 16-tile registered taps)"
echo "  pcf: fabric/pnr_fabric.pcf"
echo "  mapped cells = Yosys total including \$scopeinfo; LC/RAM/IO/GB = nextpnr utilization"
printf "  %-10s %-6s %-5s %-5s %-5s %-5s %-5s %-16s %-14s %-11s %-13s %s\n" \
    "variant" "cells" "LUT4" "DFF" "CARRY" "RAM" "LC" "RAM" "IO" "GB" "Fmax" "loops"
for name in fixed pipe2 pipe4 runtime full serial2 serial4 serial2p serial4p serial2r serial4r serial2s serial4s serial8x4s sparse2r sparse4r sparse8x4r geo2 geo4 geo8x4 geo2r geo4r geo8x4r regfb4counter regfb4fsm serial4rfb serial4rc serial4rf serial8x8s; do
    [ -n "${S_CELLS[$name]:-}" ] || continue
    if [ "${P_LOOPS[$name]:-0}" = "1" ]; then
        loops="YES"
        [ "${P_OK[$name]}" = "0" ] && loops="YES (PnR failed)"
    elif [ "${P_OK[$name]}" = "0" ]; then
        loops="PnR failed"
    else
        loops="none"
    fi
    printf "  %-10s %-6s %-5s %-5s %-5s %-5s %-5s %-16s %-14s %-11s %-13s %s\n" \
        "$name" "${S_CELLS[$name]}" "${S_LUT4[$name]}" "${S_DFF[$name]}" \
        "${S_CARRY[$name]}" "${S_RAM[$name]}" "${P_LC[$name]:-?}" \
        "${P_RAM[$name]:-?}" "${P_IO[$name]:-?}" "${P_GB[$name]:-?}" \
        "${P_FMAX[$name]:-?}" "$loops"
done
echo "  (nextpnr routed timing estimate, not board-measured; fixed row is combinational)"
echo "  pipe rows fold the pipelined image (cfg[16]=1), so their Fmax is a real"
echo "  clocked estimate at latency 2 (2x2) / 4 (4x4).  serial2p/serial4p re-run"
echo "  the same serial RTL with the pipelined image: config-blind, so they are"
echo "  expected to match serial2/serial4.  serial2r/serial4r keep the plain"
echo "  image but elaborate PIPELINE=1, adding one routing register per tile"
echo "  output; their Fmax is the routing-pipelined runtime estimate."
echo "  serial2s/serial4s elaborate SPARSE=1 (local window of 4 previous tiles"
echo "  per input); the 4x4 image shrinks from 617 to 553 config bits."
echo "  serial8x4s is the 8-bit-adder scale point (8x4 = 32 tiles, 1238-bit"
echo "  image); it is the largest new fabric that fits HX8K.  Set"
echo "  PNM_PNR_SCALE_8X8=1 to also attempt the 8x8 (64-tile, 2431-bit) row;"
echo "  it does not fit HX8K and is reported as a measured fit failure."
echo "  sparse2r/sparse4r/sparse8x4r combine SPARSE=1 with PIPELINE=1: same"
echo "  packed image as the sparse rows, +NTILES routing DFF, and adder latency"
echo "  2/4/8 (one cycle per tile hop).  Their Fmax is the sparse+pipeline"
echo "  runtime estimate."
echo "  geo2/geo4/geo8x4 elaborate SPARSE=1 GEOMETRIC=1 WINDOW=2: each tile input"
echo "  sees strictly earlier tiles within Manhattan distance 2 on the snake-mapped"
echo "  grid (row 0 L->R, row 1 R->L, ...).  The earlier-tile filter keeps the"
echo "  graph a DAG, so these rows must route loop-free.  The 4x4 window reserves"
echo "  17 local sources (617-bit image); 2x2/8x4 widths match linear sparse."
echo "  geo2r/geo4r/geo8x4r add PIPELINE=1 to that geometric fabric: same packed"
echo "  image, +NTILES routing DFF, and adder latency 2/4/8 (one cycle per hop)."
echo "  regfb4counter/regfb4fsm fold the counter/FSM image with REG_FEEDBACK=1;"
echo "  the taps are real state elements and the tile graph may be cyclic, but"
echo "  every tile-to-tile path crosses a tap, so nextpnr must report no loops."
echo "  serial4rc/serial4rf price the same mode config-blind at 612/602 config"
echo "  bits plus the 16 tap registers; their Fmax is one tap update per clock."
echo "  serial4rfb is the 617-bit dense runtime shape with tap registers, for"
echo "  direct comparison with serial4 (same shape, no registered feedback)."
echo "  serial rows use the shift-register config path; a parallel 4x4 config bus"
echo "  (617 cfg pins) would exceed the HX8K's 206 I/O."
echo "  packed bitstream (device-fixed size): fixed=${P_BIN[fixed]:-?}, runtime=${P_BIN[runtime]:-?}"
echo "  logs/artifacts: $OUT"

# The default runtime fabric must place-and-route without combinational loops.
if [ "${P_OK[runtime]}" != "1" ] || [ "${P_LOOPS[runtime]}" != "0" ]; then
    echo "pnr_fabric: runtime fabric is not PnR-clean" >&2
    STATUS=1
fi
# The fixed pipelined designs must also route loop-free with a clocked Fmax.
for name in pipe2 pipe4; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name pipelined fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# The serial 4x4 route is the scale-up point; it must also be loop-free.  It
# misses the 50 MHz target, which --timing-allow-fail reports but does not fail.
if [ "${P_OK[serial4]:-0}" != "1" ] || [ "${P_LOOPS[serial4]:-0}" != "0" ]; then
    echo "pnr_fabric: 4x4 serial fabric is not PnR-clean" >&2
    STATUS=1
fi
# The routing-pipelined serial rows must route loop-free too.  They carry the
# same image as the plain rows; only the routing registers differ.
for name in serial2r serial4r; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name routing-pipelined fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# Sparse/local rows are DAG-clean by construction (the local pool only contains
# lower-index tiles), so they must also route without loops.
for name in serial2s serial4s; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name sparse/local fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# The 8x4 sparse/local row is the largest new fabric that fits HX8K.  It must
# route loop-free; it misses the 50 MHz target, which --timing-allow-fail
# reports but does not fail.
if [ "${P_OK[serial8x4s]:-0}" != "1" ] || [ "${P_LOOPS[serial8x4s]:-0}" != "0" ]; then
    echo "pnr_fabric: 8x4 serial scale fabric is not PnR-clean" >&2
    STATUS=1
fi
# The combined sparse+pipeline rows must route loop-free.  sparse8x4r is also
# the 8x4 fit check for the combined mode: it must place on HX8K (the plain
# 8x4 sparse row already fits at about 79% LC).
for name in sparse2r sparse4r sparse8x4r; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name sparse+pipeline fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# Geometric rows keep the strictly-earlier-tile filter, so the routing graph is
# still a DAG and must route loop-free.  geo8x4 is the 8x4 fit check.
for name in geo2 geo4 geo8x4; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name geometric fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# The combined geometric+pipeline rows keep the same DAG and add routing
# registers, so they must route loop-free too.  geo8x4r is the 8x4 fit check.
for name in geo2r geo4r geo8x4r; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name geometric+pipeline fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# Registered-feedback rows: the tile graph may be cyclic, but every tile-to-tile
# path crosses a tap register, so nextpnr must still report no combinational
# loops.  Both the folded design and the config-blind runtime rows are checked.
for name in regfb4counter regfb4fsm serial4rfb serial4rc serial4rf; do
    if [ "${P_OK[$name]:-0}" != "1" ] || [ "${P_LOOPS[$name]:-0}" != "0" ]; then
        echo "pnr_fabric: $name registered-feedback fabric is not PnR-clean" >&2
        STATUS=1
    fi
done
# The optional 8x8 row is expected not to fit HX8K; it is measured, not required.
if [ "${PNM_PNR_SCALE_8X8:-0}" = "1" ] && [ "${P_OK[serial8x8s]:-0}" = "1" ]; then
    echo "pnr_fabric: warning: 8x8 scale fabric unexpectedly fit HX8K" >&2
fi
if [ "$FULL" = "1" ] && [ "${P_LOOPS[full]:-0}" = "0" ]; then
    echo "pnr_fabric: warning: experimental full crossbar unexpectedly reported no loops" >&2
fi

exit "$STATUS"
