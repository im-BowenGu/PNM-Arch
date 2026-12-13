#!/usr/bin/env bash
# tile_profiles_demo.sh — run the OpenTile integration profiles with iverilog.
#
# These are the eight configurations behind
# `cd sim && go run ./cmd/pnmt hdl-profiles`, run here as a standalone shell
# flow. The verification matrix uses this script so a clean checkout can check
# the profiles without building the sim Go module (which also carries
# unrelated in-progress benchmark work).
#
# Prints "PROFILE PASS <name>" per configuration and a final
# "PASS: opentile profiles (N/N)" line; exits non-zero on compile, run, or
# check failure.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$PWD
HDL=$ROOT/HDL
IMPL=$ROOT/implementations/profiles
IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
OUT=${TMPDIR:-/tmp}/verifabric_tile_profiles
mkdir -p "$OUT"

TILE=(
    "$IMPL/tb_ternary_matvec_tile.v"
    "$IMPL/ternary_matvec_tile.v"
    "$HDL/core/node.v" "$HDL/core/node_mem.v"
    "$HDL/core/arith_unit.v" "$HDL/clk_gate.v"
)
ARRAY=(
    "$IMPL/tb_open_tile_array.v"
    "$IMPL/open_tile_array.v"
    "$IMPL/ternary_matvec_tile.v"
    "$HDL/core/node.v" "$HDL/core/node_mem.v"
    "$HDL/core/arith_unit.v" "$HDL/clk_gate.v"
)

pass=0
total=0

# run_profile <name> <top> [param ...] -- <source ...>
run_profile() {
    local name=$1 top=$2
    shift 2
    local params=() files=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do params+=("$1"); shift; done
    [ $# -gt 0 ] && shift
    files=("$@")
    total=$((total + 1))

    local log=$OUT/$name.log
    printf '\n== %s ==\n' "$name"
    if ! "$IVERILOG" -g2005 -I "$HDL/core" -s "$top" "${params[@]}" \
        -o "$OUT/$name" "${files[@]}" 2>&1; then
        printf 'PROFILE FAIL %s (compile)\n' "$name"
        exit 1
    fi
    if ! "$VVP" "$OUT/$name" >"$log" 2>&1; then
        cat "$log"
        printf 'PROFILE FAIL %s (run)\n' "$name"
        exit 1
    fi
    if ! grep -q 'TEST PASSED' "$log" || grep -qi 'TEST FAILED' "$log"; then
        cat "$log"
        printf 'PROFILE FAIL %s (check)\n' "$name"
        exit 1
    fi
    grep -E 'TEST PASSED' "$log" | sed 's/^\*\*\* //; s/ \*\*\*$//'
    printf 'PROFILE PASS %s\n' "$name"
    pass=$((pass + 1))
}

run_profile ternary_matvec_tile tb_ternary_matvec_tile -- "${TILE[@]}"
run_profile ternary_matvec_tile_16x8 tb_ternary_matvec_tile \
    -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 -- "${TILE[@]}"
run_profile ternary_matvec_tile_bram tb_ternary_matvec_tile \
    -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
    -P tb_ternary_matvec_tile.MEM_STYLE=1 -- "${TILE[@]}" "$HDL/core/node_mem_bram.v"
run_profile ternary_matvec_tile_binpres tb_ternary_matvec_tile \
    -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
    -P tb_ternary_matvec_tile.MODE=1 -- "${TILE[@]}"
run_profile ternary_matvec_tile_multimode tb_ternary_matvec_tile \
    -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
    -P tb_ternary_matvec_tile.MODE=2 -- "${TILE[@]}"
run_profile ternary_matvec_tile_memimage tb_ternary_matvec_tile \
    -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
    -P tb_ternary_matvec_tile.MODE=3 -- "${TILE[@]}"
run_profile open_tile_array tb_open_tile_array \
    -P tb_open_tile_array.EXPECTED_CYCLES=105 -- "${ARRAY[@]}"
run_profile open_tile_array_16x8 tb_open_tile_array \
    -P tb_open_tile_array.N=16 -P tb_open_tile_array.EFF=8 \
    -P tb_open_tile_array.EXPECTED_CYCLES=1491 -- "${ARRAY[@]}"

printf '\nPASS: opentile profiles (%d/%d)\n' "$pass" "$total"
