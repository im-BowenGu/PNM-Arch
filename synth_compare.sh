#!/usr/bin/env bash
# synth_compare.sh — measured iCE40 resource comparison: ternary vs BF16.
#
# Maps four tops with Yosys 0.51 and reports iCE40 cell counts:
#   * the MAC units       (ternary_acc, bf16_fma)
#   * the compute node    (HDL/core/node.v) at one N/EFF shape, CU_TYPE=8
#     (ternary select-add, INT8) and CU_TYPE=0 (BF16 FMA + SwiGLU GELU).
# This is a resource proxy (pre-place-and-route cell counts), not power, not
# timing closure, and not a system-level throughput claim.
#
# Flow: synth_ice40 -noabc -noabc9 (ABC is broken in this environment:
# `--: not found`), with the SAT-based `share` pass skipped. The stock
# synth_ice40 `share` pass blows up on the BF16 node (std::bad_alloc at a
# 40 GB cap) because it solves mutually-exclusive multiplication cones; the
# rest of the coarse stage is run unchanged. Skipping `share` leaves the
# ternary numbers unchanged and makes the BF16 node complete. Without ABC the
# LUT counts are pre-optimisation upper bounds, comparable within this flow.
#
# Optional env:
#   PNM_SYNTH_MEM_GB=N   cap yosys address space (recommended; BF16 is large)
#   N=8 EFF=4            node shape override (defaults)
#
# Run from the repo root.
set -euo pipefail
cd "$(dirname "$0")"
HDL=HDL
N=${N:-8}
EFF=${EFF:-4}
FLOW_DESC="synth_ice40 -noabc -noabc9, SAT share skipped"
# synth_ice40 coarse stage with `share` removed (see header comment). Kept in
# sync with Yosys 0.51's `help synth_ice40` command list.
COARSE='opt_expr; opt_clean; check; opt -nodffe -nosdff; fsm; opt; wreduce;
        peepopt; opt_clean; techmap -map +/cmp2lut.v -D LUT_WIDTH=4;
        opt_expr; opt_clean; memory_dff -no-rw-check; wreduce t:$mul;
        alumacc; opt; memory -nomap; opt_clean'
COARSE=$(printf '%s' "$COARSE" | tr '\n' ' ' | tr -s ' ')

run_yosys() {
    if [ -n "${PNM_SYNTH_MEM_GB:-}" ]; then
        local lim_bytes=$((PNM_SYNTH_MEM_GB * 1024 * 1024 * 1024))
        if command -v prlimit >/dev/null 2>&1; then
            prlimit --as="$lim_bytes" -- yosys "$@"
        else
            local lim_kb=$((PNM_SYNTH_MEM_GB * 1024 * 1024))
            (ulimit -v "$lim_kb"; exec yosys "$@")
        fi
    else
        yosys "$@"
    fi
}

# synth_top <label> <shape> <top> <read files> [chparam...]
# Prints one table row; returns non-zero if yosys failed (OOM or error).
synth_top() {
    local label="$1" shape="$2" top="$3" files="$4"; shift 4
    local param=""
    if [ "$#" -gt 0 ]; then
        param="chparam $* $top;"
    fi
    local log
    log=$(mktemp)
    printf "  %-26s %-7s" "$label" "$shape"
    if run_yosys -p "read_verilog -I $HDL/core $files; $param \
            synth_ice40 -top $top -noabc -noabc9 -run begin:coarse; \
            $COARSE; \
            synth_ice40 -top $top -noabc -noabc9 -run map_ram:; stat" \
            >"$log" 2>&1; then
        local block cells lut4 dff carry
        block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$log")
        cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
        lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
        dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
        carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
        printf " %8s %8s %8s %8s  completed\n" "${cells:-?}" "${lut4:-?}" "${dff:-?}" "${carry:-?}"
        rm -f "$log"
        return 0
    else
        local rc=$?
        if grep -qiE 'out of memory|killed|bad_alloc|Cannot allocate' "$log"; then
            printf " %8s %8s %8s %8s  FAILED (OOM/killed, rc=%s)\n" - - - - "$rc"
        else
            printf " %8s %8s %8s %8s  FAILED (rc=%s)\n" - - - - "$rc"
            tail -10 "$log" | sed 's/^/    /'
        fi
        rm -f "$log"
        return 1
    fi
}

MAC_FILES="$HDL/core/arith_unit.v $HDL/core/bf16_fma.v $HDL/core/fma_core.v"
NODE_FILES="$HDL/core/node.v $MAC_FILES $HDL/clk_gate.v"

echo "ternary vs BF16, iCE40 resource proxy (no ABC, no place-and-route, no power)"
echo "  flow:     $FLOW_DESC"
echo "  mem_cap:  ${PNM_SYNTH_MEM_GB:-none} GB"
echo "  yosys:    $(command -v yosys || echo yosys)"
echo ""
printf "  %-26s %-7s %8s %8s %8s %8s  %s\n" impl shape cells SB_LUT4 SB_DFF* SB_CARRY result

fail=0
synth_top "ternary_acc CU=11 W=8"  MAC ternary_acc "$MAC_FILES $HDL/core/ternary_acc.v" \
    || fail=$((fail + 1))
synth_top "bf16_fma CU=0 W=16"     MAC bf16_fma "$MAC_FILES" \
    || fail=$((fail + 1))
synth_top "ternary node CU=8 W=8"  "${N}x${EFF}" node "$NODE_FILES" \
    "-set N $N -set EFF $EFF -set CU_TYPE 8 -set WIDTH 8 -set STREAM_WEIGHTS 1" \
    || fail=$((fail + 1))
synth_top "BF16 node CU=0 W=16"    "${N}x${EFF}" node "$NODE_FILES" \
    "-set N $N -set EFF $EFF -set CU_TYPE 0 -set WIDTH 16 -set STREAM_WEIGHTS 1" \
    || fail=$((fail + 1))

if [ "$fail" -ne 0 ]; then
    echo ""
    echo "$fail row(s) failed; see the notes above." >&2
    exit 1
fi
