#!/usr/bin/env bash
# tile_array_report.sh — measured iCE40 mapping cost of the OpenTile
# column-parallel array (open_tile_array.v) at TILES=1/2/4 scale points.
#
# Each row maps an elaboration with Yosys `synth_ice40 -noabc -noabc9` and
# MEM_STYLE=1 (block RAM), through the same flow for every row:
#
#   N=16 EFF=8  TILES=1,2      main scale point (the routed 2-tile design)
#   N=8  EFF=4  TILES=1,2,4    small-shape 4-tile point
#
# The gate projection (wu) is duplicated in every tile, so the mapping cost is
# expected to grow roughly with TILES; the numbers printed here are measured,
# not a model. This is a pre-place-and-route resource proxy: no timing, no
# power, no board. ABC is unavailable in this environment, so LUT4 counts are
# pre-optimisation upper bounds.
#
# Optional environment:
#   YOSYS=path           yosys binary (default: nix store yosys-0.51, then PATH)
#   PNM_SYNTH_MEM_GB=N   cap yosys address space (recommended: 8)
#
# Run from the repo root:
#   bash tile_array_report.sh
#   PNM_SYNTH_MEM_GB=8 bash tile_array_report.sh
set -euo pipefail
cd "$(dirname "$0")"

HDL=HDL
PROFILE=implementations/profiles/open_tile_array.v
TILE=implementations/profiles/ternary_matvec_tile.v
TOP=open_tile_array
READ="read_verilog -I $HDL/core $PROFILE $TILE \
      $HDL/core/node.v $HDL/core/node_mem.v $HDL/core/node_mem_bram.v \
      $HDL/core/arith_unit.v $HDL/core/bf16_fma.v $HDL/core/fma_core.v \
      $HDL/clk_gate.v"

YOSYS=${YOSYS:-}
if [ -n "$YOSYS" ] && [ ! -x "$YOSYS" ] && command -v "$YOSYS" >/dev/null 2>&1; then
    YOSYS=$(command -v "$YOSYS")
fi
if [ -z "$YOSYS" ]; then
    YOSYS=$(ls -d /nix/store/*-yosys-0.51/bin/yosys 2>/dev/null | sort -V | tail -n 1 || true)
fi
if [ -z "$YOSYS" ] && command -v yosys >/dev/null 2>&1; then
    YOSYS=$(command -v yosys)
fi
if [ -z "$YOSYS" ] && [ -x /nix/store/59yj1qzai8ks4kl9xc79g5rwg0bdsl3z-yosys-0.51/bin/yosys ]; then
    YOSYS=/nix/store/59yj1qzai8ks4kl9xc79g5rwg0bdsl3z-yosys-0.51/bin/yosys
fi
[ -n "$YOSYS" ] && [ -x "$YOSYS" ] || {
    echo "tile_array_report: yosys not found; set YOSYS=path or use nix develop" >&2
    exit 1
}

run_yosys() {
    if [ -n "${PNM_SYNTH_MEM_GB:-}" ]; then
        local lim_bytes=$((PNM_SYNTH_MEM_GB * 1024 * 1024 * 1024))
        if command -v prlimit >/dev/null 2>&1; then
            prlimit --as="$lim_bytes" -- env -u LD_LIBRARY_PATH "$YOSYS" "$@"
        else
            local lim_kb=$((PNM_SYNTH_MEM_GB * 1024 * 1024))
            (ulimit -v "$lim_kb"; exec env -u LD_LIBRARY_PATH "$YOSYS" "$@")
        fi
    else
        env -u LD_LIBRARY_PATH "$YOSYS" "$@"
    fi
}

# synth_shape <tiles> <n> <eff> <mem_depth> -> "cells lut4 dff carry ram"
# chparam derives a parameterized module and the explicit hierarchy selects it
# as the current top, so synth_ice40 runs without -top (the derived module is
# named $paramod..., not the bare module name).
synth_shape() {
    local tiles="$1" n="$2" eff="$3" depth="$4"
    local log
    log=$(mktemp)
    if ! run_yosys -Q -p "$READ; \
            chparam -set TILES $tiles -set N $n -set EFF $eff \
                    -set MEM_DEPTH $depth -set MEM_STYLE 1 $TOP; \
            hierarchy -top $TOP; \
            synth_ice40 -noabc -noabc9; stat" >"$log" 2>&1; then
        echo "tile_array_report: yosys failed (TILES=$tiles N=$n EFF=$eff)" >&2
        tail -10 "$log" >&2
        rm -f "$log"
        exit 1
    fi
    local block cells lut4 dff carry ram
    block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$log")
    cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
    lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
    dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
    carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
    ram=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_RAM40/{s+=$2} END{print s+0}')
    rm -f "$log"
    echo "${cells:-?} ${lut4:-?} ${dff:-?} ${carry:-?} ${ram:-0}"
}

yosys_ver=$("$YOSYS" -V 2>&1 | head -1 || echo unknown)
echo "open_tile_array mapping cost (iCE40 proxy, no place-and-route, no power)"
echo "  flow:    synth_ice40 -noabc -noabc9, MEM_STYLE=1 (BRAM)"
echo "  mem_cap: ${PNM_SYNTH_MEM_GB:-none} GB"
echo "  yosys:   $yosys_ver"
echo ""

printf "  %-18s %6s %8s %8s %8s %8s %6s\n" shape TILES cells SB_LUT4 SB_DFF* SB_CARRY RAM40
rows=""
for spec in "16x8:16:8:256:1" "16x8:16:8:256:2" \
            "8x4:8:4:64:1" "8x4:8:4:64:2" "8x4:8:4:64:4"; do
    IFS=: read -r label n eff depth tiles <<<"$spec"
    set -- $(synth_shape "$tiles" "$n" "$eff" "$depth")
    printf "  %-18s %6s %8s %8s %8s %8s %6s\n" "$label" "$tiles" "$1" "$2" "$3" "$4" "$5"
    rows="$rows $label $tiles $1 $2 $3 $4 $5;"
done

echo ""
echo "  deltas (per shape, TILES=2/4 minus TILES=1):"
python3 - "$rows" <<'PY'
import sys
rows = {}
for rec in sys.argv[1].split(';'):
    rec = rec.strip()
    if not rec:
        continue
    parts = rec.split()
    label = parts[0]
    vals = [int(x) for x in parts[1:]]
    rows[(label, vals[0])] = vals[1:]
names = ['cells', 'SB_LUT4', 'SB_DFF*', 'SB_CARRY', 'RAM40']
for shape in ('16x8', '8x4'):
    base = rows[(shape, 1)]
    for tiles in (2, 4):
        if (shape, tiles) not in rows:
            continue
        cur = rows[(shape, tiles)]
        print(f"    {shape} TILES={tiles}:")
        for i, n in enumerate(names):
            print(f"      {n:<9} {cur[i] - base[i]:+d}")
PY
echo ""
echo "  Caveats:"
echo "    - This is pre-place-and-route mapping, not timing/power/board data."
echo "    - Every tile stores the same gate weights (wu), so area and BRAM grow"
echo "      roughly with TILES; that duplication is the column-parallel MVP's"
echo "      cost, not a shared-weight or NoC result."
echo "    - Pre-ABC cell/LUT counts are upper bounds (ABC unavailable here)."
