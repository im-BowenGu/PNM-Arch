#!/usr/bin/env bash
# tile_cfg_report.sh — measured iCE40 mapping cost of the runtime config path
# in the OpenTile ternary matvec tile.
#
# The tile has a runtime op input, cfg_op, and a memory-mapped config word
# written through the host write port:
#   cfg_op = 0 / config op=0: ternary {-1,0,+1} select-add matvec (default)
#   cfg_op = 1 / config op=1: binary-presence accumulate (nonzero byte -> +1)
#
# This script maps three elaborations with Yosys `synth_ice40`, all through the
# same flow, and reports the cell delta:
#   1. ternary baseline:    cfg_op tied to 2'b00, config address disabled
#   2. binary-only:         cfg_op tied to 2'b01, config address disabled
#   3. runtime configurable: cfg_op input and config address both live (shipped)
#
# The two tied baselines also tie wr_addr[15] low so a host write can never hit
# the reserved all-ones config address; this keeps the config register folded
# away and measures the op datapaths without the memory-mapped config path.  The
# weight region is below 2^15 for these shapes, so tying the top address bit
# does not change the weight store.  The runtime configurable row leaves both
# live, so either op is reachable from the config word after reset.
#
# Only measured pre-place-and-route iCE40 cell counts are printed. This is a
# resource proxy, not power, not timing, and not a system-level claim. ABC is
# not used (`-noabc -noabc9`), matching synth_tile.sh's fallback flow in this
# environment; LUT4 counts are pre-optimisation upper bounds.
#
# Optional environment:
#   YOSYS=path           yosys binary (default: nix store yosys-0.51, then PATH)
#   PNM_SYNTH_MEM_GB=N   cap yosys address space (recommended: 8)
#
# Run from the repo root:
#   bash tile_cfg_report.sh
#   PNM_SYNTH_MEM_GB=8 bash tile_cfg_report.sh
set -euo pipefail
cd "$(dirname "$0")"

HDL=HDL
PROFILE=implementations/profiles/ternary_matvec_tile.v
TOP=ternary_matvec_tile
READ="read_verilog -I $HDL/core $PROFILE \
      $HDL/core/node.v $HDL/core/node_mem.v $HDL/core/arith_unit.v \
      $HDL/core/bf16_fma.v $HDL/core/fma_core.v $HDL/clk_gate.v"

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
    echo "tile_cfg_report: yosys not found; set YOSYS=path or use nix develop" >&2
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

# synth_variant <tie>  : tie is "" (input), "0", or "1".
# Echoes "cells lut4 dff carry ram" or exits non-zero.
synth_variant() {
    local tie="$1"
    local pre="hierarchy -top $TOP; proc; select -clear;"
    if [ -n "$tie" ]; then
        # Disable the reserved all-ones config address (ADDRW=16 default) so the
        # config register folds to its reset value; the weight region for these
        # shapes stays below 2^15, so this does not touch the weight store.
        pre="$pre select -module $TOP; select w:wr_addr; connect -set wr_addr[15] 1'b0; select -clear;"
        pre="$pre select w:cfg_op; connect -set cfg_op 2'b$tie; select -clear;"
    fi
    local log
    log=$(mktemp)
    if ! run_yosys -Q -p "$READ; $pre \
            synth_ice40 -noabc -noabc9 -top $TOP; stat" >"$log" 2>&1; then
        echo "tile_cfg_report: yosys failed (cfg_op tie='$tie')" >&2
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
echo "runtime op-select mapping cost (iCE40 proxy, no place-and-route, no power)"
echo "  flow:    synth_ice40 -noabc -noabc9 (ABC unavailable in this environment)"
echo "  mem_cap: ${PNM_SYNTH_MEM_GB:-none} GB"
echo "  yosys:   $yosys_ver"
echo ""

printf "  %-38s %8s %8s %8s %8s %6s\n" variant cells SB_LUT4 SB_DFF* SB_CARRY RAM40
rows=""
for spec in "ternary baseline (op=0, cfg off):0" \
            "binary-only (op=1, cfg off):1" \
            "runtime configurable (op input + cfg):"; do
    label=${spec%:*}
    tie=${spec##*:}
    set -- $(synth_variant "$tie")
    printf "  %-38s %8s %8s %8s %8s %6s\n" "$label" "$1" "$2" "$3" "$4" "$5"
    rows="$rows $label $1 $2 $3 $4 $5;"
done

echo ""
echo "  deltas (runtime configurable minus reference):"
python3 - "$rows" <<'PY'
import sys
rows = {}
for rec in sys.argv[1].split(';'):
    rec = rec.strip()
    if not rec:
        continue
    # The label is everything before the five numeric cell-count fields.
    parts = rec.split()
    label = ' '.join(parts[:-5])
    vals = [int(x) for x in parts[-5:]]
    rows[label] = vals

cfg = rows['runtime configurable (op input + cfg)']
base = rows['ternary baseline (op=0, cfg off)']
binonly = rows['binary-only (op=1, cfg off)']
names = ['cells', 'SB_LUT4', 'SB_DFF*', 'SB_CARRY', 'RAM40']
for label, ref in (('ternary baseline', base), ('binary-only', binonly)):
    print(f"    vs {label}:")
    for i, n in enumerate(names):
        d = cfg[i] - ref[i]
        print(f"      {n:<9} {d:+d}")
PY
echo ""
echo "  Caveats:"
echo "    - The ternary-only baseline needs just the low 2 tag bits of each"
echo "      weight byte; binary presence tests the full byte, so the mapping"
echo "      keeps all 8 node_mem bits live.  Most of the DFF delta is that"
echo "      retained memory state, not the config word: the binary-only"
echo "      elaboration is within a few LUTs/cells of the configurable build."
echo "    - The config word adds the memory-mapped write path; its own cost is"
echo "      best read as configurable minus binary-only (one valid bit, one op"
echo "      bit, and the CFG_ADDR write compare)."
echo "    - Pre-ABC cell/LUT counts are upper bounds."
