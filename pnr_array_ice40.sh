#!/usr/bin/env bash
# pnr_array_ice40.sh — place-and-route the 2-tile OpenTile array on iCE40 HX8K.
#
# Flow (the same measured flow as pnr_ice40.sh):
#   Yosys 0.51      synth_ice40 -noabc -noabc9, MEM_STYLE=1 (BRAM banks)
#   nextpnr-ice40   --hx8k --package ct256, PCF timing target, auto-placed IO
#   icepack         .asc -> .bin
#
# Default scale point: TILES=2, N=16, EFF=8, MEM_DEPTH=256, MEM_STYLE=1.
# The array runs the tiles concurrently, so the simulation cycle count is the
# same as one tile (1491 for 16x8); the derived latency is cycles / routed Fmax.
# If the 2-tile 16x8 design does not fit, lower PNM_ARRAY_N/EFF and state the
# reason in the report; this script does not silently substitute a smaller
# shape.
#
# Optional environment:
#   PNM_SYNTH_MEM_GB=N    cap address space for yosys and nextpnr (unset = none)
#   PNM_ICE40_FREQ=N      timing target in MHz (default 50)
#   PNM_ICE40_PACKAGE=    nextpnr package (default ct256)
#   PNM_PNR_OUT=DIR       output directory (default /tmp/pnm_pnr_array)
#   PNM_ARRAY_TILES=N     tile count (default 2)
#   PNM_ARRAY_N=N         hidden width (default 16)
#   PNM_ARRAY_EFF=N       intermediate width (default 8)
#   PNM_ARRAY_MEM_DEPTH=N words per tile node_mem (default 2*N*EFF = 256)
#   PNM_ARRAY_CYCLES=N    simulation cycle count for the latency derivation
#                         (default 1491, measured 2-tile 16x8 parallel value)
#   YOSYS=path            yosys binary (default: nix store yosys-0.51, then PATH)
#   NEXTPNR=path          nextpnr-ice40 binary (default: PATH, then nix shell)
#   ICEPACK=path          icepack binary (default: PATH, then nix shell)
#
# Run from anywhere:
#   PNM_SYNTH_MEM_GB=8 ./pnr_array_ice40.sh
# or, from a checkout without the tools on PATH:
#   nix shell nixpkgs#nextpnr nixpkgs#icestorm --command ./pnr_array_ice40.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"

TOP=open_tile_array
PROFILE=${PROFILE:-$ROOT/implementations/profiles/open_tile_array.v}
TILE=${TILE:-$ROOT/implementations/profiles/ternary_matvec_tile.v}
PCF=${PCF:-$ROOT/implementations/profiles/pnr_ice40.pcf}
OUT=${PNM_PNR_OUT:-/tmp/pnm_pnr_array}
FREQ=${PNM_ICE40_FREQ:-50}
PACKAGE=${PNM_ICE40_PACKAGE:-ct256}
DEVICE=${PNM_ICE40_DEVICE:---hx8k}
TILES=${PNM_ARRAY_TILES:-2}
N=${PNM_ARRAY_N:-16}
EFF=${PNM_ARRAY_EFF:-8}
MEM_DEPTH=${PNM_ARRAY_MEM_DEPTH:-$((2 * N * EFF))}
CYCLES=${PNM_ARRAY_CYCLES:-1491}

mkdir -p "$OUT"
YOSYS_LOG=$OUT/yosys_ice40.log
PNR_LOG=$OUT/nextpnr_ice40.log
JSON=$OUT/array_ice40.json
ASC=$OUT/array_ice40.asc
BIN=$OUT/array_ice40.bin
REPORT=$OUT/array_ice40.report.json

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
    echo "pnr_array_ice40: yosys not found; set YOSYS=path or use nix develop" >&2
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
    echo "pnr_array_ice40: nextpnr-ice40 not found; set NEXTPNR=path or use nix shell" >&2
    exit 1
fi
if [ -n "${ICEPACK:-}" ]; then
    ICEPACK_CMD=("$ICEPACK")
elif command -v icepack >/dev/null 2>&1; then
    ICEPACK_CMD=(icepack)
elif command -v nix >/dev/null 2>&1; then
    ICEPACK_CMD=(nix shell nixpkgs#nextpnr nixpkgs#icestorm --command icepack)
else
    echo "pnr_array_ice40: icepack not found; set ICEPACK=path or use nix shell" >&2
    exit 1
fi

# -- optional memory cap ------------------------------------------------------
cap_run() {
    local gb="${PNM_SYNTH_MEM_GB:-}"
    if [ -z "$gb" ]; then
        "$@"
        return
    fi
    local bytes=$((gb * 1024 * 1024 * 1024))
    local kb=$((gb * 1024 * 1024))
    if command -v prlimit >/dev/null 2>&1; then
        prlimit --as="$bytes" -- "$@"
    else
        (ulimit -v "$kb"; exec "$@")
    fi
}

# -- synthesis ----------------------------------------------------------------
# chparam derives a parameterized module named $paramod...; the explicit
# hierarchy below makes it the current top, so synth_ice40 runs without -top.
READ="read_verilog -I $ROOT/HDL/core $PROFILE $TILE \
      $ROOT/HDL/core/node.v $ROOT/HDL/core/node_mem.v \
      $ROOT/HDL/core/node_mem_bram.v $ROOT/HDL/core/arith_unit.v \
      $ROOT/HDL/core/bf16_fma.v $ROOT/HDL/core/fma_core.v \
      $ROOT/HDL/clk_gate.v; \
      chparam -set TILES $TILES -set N $N -set EFF $EFF \
              -set MEM_DEPTH $MEM_DEPTH -set MEM_STYLE 1 $TOP; \
      hierarchy -top $TOP; \
      synth_ice40 -noabc -noabc9 -json $JSON; \
      stat"

echo "== yosys: synth_ice40 (TILES=$TILES, N=$N, EFF=$EFF, MEM_STYLE=1) =="
if ! cap_run env -u LD_LIBRARY_PATH "$YOSYS" -p "$READ" >"$YOSYS_LOG" 2>&1; then
    echo "pnr_array_ice40: yosys failed (see $YOSYS_LOG)" >&2
    tail -20 "$YOSYS_LOG" >&2
    exit 1
fi

block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$YOSYS_LOG")
cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
ram=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_RAM40/{s+=$2} END{print s+0}')

# -- place and route ----------------------------------------------------------
echo "== nextpnr-ice40: $DEVICE --package $PACKAGE --freq $FREQ =="
if ! cap_run "${NEXTPNR_CMD[@]}" \
    "$DEVICE" --package "$PACKAGE" \
    --json "$JSON" --pcf "$PCF" --pcf-allow-unconstrained \
    --freq "$FREQ" --timing-allow-fail \
    --asc "$ASC" --report "$REPORT" >"$PNR_LOG" 2>&1; then
    echo "pnr_array_ice40: nextpnr failed (see $PNR_LOG)" >&2
    tail -20 "$PNR_LOG" >&2
    exit 1
fi

echo "== icepack =="
cap_run "${ICEPACK_CMD[@]}" "$ASC" "$BIN"

# -- report -------------------------------------------------------------------
fmax=$(grep -oE "Max frequency for clock '[^']+': [0-9.]+ MHz" "$PNR_LOG" | tail -n 1 | grep -oE '[0-9.]+' || true)
[ -n "$fmax" ] || fmax="?"

nascent=$(command -v python3 2>/dev/null || true)
if [ -n "$nascent" ] && [ -f "$REPORT" ]; then
    fmax_json=$("$nascent" -c \
        "import json,sys;d=json.load(open(sys.argv[1]));print(next(iter(d['fmax'].values()))['achieved'])" \
        "$REPORT" 2>/dev/null || true)
    [ -n "$fmax_json" ] && fmax=$fmax_json
fi

lat_us=$(awk -v c="$CYCLES" -v f="$fmax" 'BEGIN{ if (f+0 > 0) printf "%.3f", c/f; else print "?" }')
bit_bytes=$(wc -c < "$BIN" | tr -d ' ')

echo
echo "open_tile_array (TILES=$TILES, N=$N, EFF=$EFF, CAS=1, PREFETCH=8, MEM_STYLE=1), iCE40 HX8K"
echo "  flow            synth_ice40 -noabc -noabc9 (ABC unavailable) + nextpnr-ice40"
printf "  %-14s %s\n" "cells" "${cells:-?}"
printf "  %-14s %s\n" "SB_LUT4" "${lut4:-?}"
printf "  %-14s %s\n" "SB_DFF*" "${dff:-?}"
printf "  %-14s %s\n" "SB_CARRY" "${carry:-?}"
printf "  %-14s %s\n" "SB_RAM40_4K" "${ram:-?}"
echo "  nextpnr utilization:"
grep -E "ICESTORM_LC:|ICESTORM_RAM:|SB_IO:|SB_GB:" "$PNR_LOG" | sed 's/^Info: */    /'
printf "  %-14s %s MHz\n" "Fmax" "$fmax"
printf "  %-14s %s cycles / %s MHz = %s us (calculated, not board-measured)\n" \
    "latency" "$CYCLES" "$fmax" "$lat_us"
printf "  %-14s %s bytes\n" "bitstream" "$bit_bytes"
echo "  artifacts      $JSON"
echo "                 $ASC"
echo "                 $BIN"
echo "                 $REPORT"
