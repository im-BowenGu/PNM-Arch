#!/usr/bin/env bash
# synth_tile.sh — map the OpenTile ternary matvec (VeriFabric example config) to iCE40 cells.
#
# This is a resource estimate, not place-and-route and not timing closure.
# It reports the iCE40 LUT4/DFF/RAM40 counts from yosys `synth_ice40` for the
# shipped N=16, EFF=8 profile.
#
# The normal flow uses ABC9. If this environment's ABC invocation fails (the
# shell wrapper exits 127 with "--: not found"), the script retries with
# `-noabc -noabc9`, which maps without logic optimisation; the printed flow
# says which path produced the numbers.
#
# Optional: set PNM_SYNTH_MEM_GB=N to cap yosys address space (e.g. 8).
# Run from the repo root. Requires yosys on PATH (`nix develop`).
set -euo pipefail
cd "$(dirname "$0")"
HDL=HDL
PROFILE=implementations/profiles/ternary_matvec_tile.v
TOP=ternary_matvec_tile
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT

READ="read_verilog -I $HDL/core $PROFILE \
      $HDL/core/node.v $HDL/core/node_mem.v $HDL/core/arith_unit.v \
      $HDL/core/bf16_fma.v $HDL/core/fma_core.v $HDL/clk_gate.v"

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

flow=abc
if ! run_yosys -p "$READ; synth_ice40 -top $TOP; stat" >"$LOG" 2>&1; then
    flow=noabc
    if ! run_yosys -p "$READ; synth_ice40 -noabc -noabc9 -top $TOP; stat" >"$LOG" 2>&1; then
        echo "synth_tile: yosys failed" >&2
        tail -20 "$LOG" >&2
        exit 1
    fi
fi

# Parse only the final statistics block (earlier passes print their own).
block=$(awk '/Number of cells:/{n=NR} {line[NR]=$0} END{for(i=n;i<=NR;i++) print line[i]}' "$LOG")
cells=$(printf '%s\n' "$block" | grep -oE 'Number of cells:[[:space:]]+[0-9]+' | grep -oE '[0-9]+$' || true)
lut4=$(printf '%s\n' "$block" | awk '$1=="SB_LUT4"{print $2; exit}')
dff=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_DFF/{s+=$2} END{print s+0}')
carry=$(printf '%s\n' "$block" | awk '$1=="SB_CARRY"{print $2; exit}')
ram=$(printf '%s\n' "$block" | awk '$1 ~ /^SB_RAM40/{s+=$2} END{print s+0}')

echo "ternary_matvec_tile (N=16, EFF=8, CAS=1, PREFETCH=8), iCE40 mapping, flow=$flow"
printf "  %-10s %s\n" cells "${cells:-?}"
printf "  %-10s %s\n" "SB_LUT4" "${lut4:-?}"
printf "  %-10s %s\n" "SB_DFF*" "${dff:-?}"
printf "  %-10s %s\n" "SB_CARRY" "${carry:-?}"
printf "  %-10s %s\n" "SB_RAM40" "${ram:-?}"
if [ "$flow" = noabc ]; then
    echo "  (ABC unavailable; LUT count is a pre-optimisation upper bound)"
fi
