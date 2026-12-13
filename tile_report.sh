#!/usr/bin/env bash
# tile_report.sh — one-command measured report for the VeriFabric/OpenTile
# ternary-matvec example configuration.
#
# Runs the self-checking RTL simulation, the iCE40 resource mapping, and
# prints params, cycle count, cells, and tool versions. When Yosys is
# available it also appends the measured runtime cfg_op resource delta from
# tile_cfg_report.sh. Optionally writes the same report to a file
# (e.g. --out out/tile_report.txt; out/ is gitignored).
#
# Run from the repo root:
#   bash tile_report.sh
#   bash tile_report.sh --out out/tile_report.txt
#   SKIP_SYNTH=1 bash tile_report.sh          # sim-only, no yosys needed
#
# Environment overrides:
#   IVERILOG, VVP, YOSYS    tool binaries
#   PNM_SYNTH_MEM_GB=N      cap yosys address space (passed to synth_tile.sh)
set -euo pipefail
cd "$(dirname "$0")"

IVERILOG=${IVERILOG:-iverilog}
VVP=${VVP:-vvp}
YOSYS=${YOSYS:-yosys}
OUT_FILE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUT_FILE=${2:-}; shift 2 ;;
        --out=*) OUT_FILE=${1#--out=}; shift ;;
        -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "tile_report.sh: unknown argument: $1" >&2; exit 2 ;;
    esac
done

HDL=HDL
TMP=$(mktemp)
trap 'rm -f "$TMP" /tmp/pnm_tile_report.vvp' EXIT

# --- simulation ------------------------------------------------------------
"$IVERILOG" -g2005 -I "$HDL/core" -o /tmp/pnm_tile_report.vvp \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  "$HDL/core/node.v" "$HDL/core/node_mem.v" "$HDL/core/arith_unit.v" "$HDL/clk_gate.v" \
  >"$TMP" 2>&1 || { cat "$TMP"; exit 1; }

sim=$("$VVP" /tmp/pnm_tile_report.vvp)
echo "$sim" | grep -q 'TERNARY MATVEC TILE TEST PASSED' || { echo "$sim"; exit 1; }
cycles=$(echo "$sim" | sed -n 's/.*(cycles=\([0-9]*\)).*/\1/p' | tail -1)

# --- synthesis (optional) --------------------------------------------------
cells=? lut4=? dff=? carry=? ram=? flow=unavailable
if [ "${SKIP_SYNTH:-0}" != 1 ] && command -v "$YOSYS" >/dev/null 2>&1; then
    if synth=$(bash synth_tile.sh 2>&1); then
        cells=$(printf '%s\n' "$synth" | awk '$1=="cells"{print $2; exit}')
        lut4=$(printf '%s\n' "$synth" | awk '$1=="SB_LUT4"{print $2; exit}')
        dff=$(printf '%s\n' "$synth" | awk '$1=="SB_DFF*"{print $2; exit}')
        carry=$(printf '%s\n' "$synth" | awk '$1=="SB_CARRY"{print $2; exit}')
        ram=$(printf '%s\n' "$synth" | awk '$1=="SB_RAM40"{print $2; exit}')
        flow=$(printf '%s\n' "$synth" | sed -n 's/.*flow=\([a-z0-9]*\).*/\1/p' | head -1)
    else
        flow=failed
    fi
fi

iverilog_ver=$("$IVERILOG" -V 2>&1 | head -1 || echo unknown)
yosys_ver="unavailable"
if command -v "$YOSYS" >/dev/null 2>&1; then
    yosys_ver=$("$YOSYS" -V 2>&1 | head -1 || echo unknown)
fi

report=$(cat <<EOF
VeriFabric / OpenTile ternary matvec report
  shape:        N=16 EFF=8 (16 outputs, 8-wide ternary dot products)
  weights:      2-bit ternary codes (01=+1, 10=-1, else 0), streamed from node_mem
  activation:   INT8 input, INT32 accumulate, identity activation (CU_TYPE=8)
  sim:          PASS (self-checking integer oracle)
  cycles:       ${cycles:-?} (CAS=1, PREFETCH=8; deterministic RTL counter, not silicon timing)
  MAC:          select-add, no multiplier (arith_unit CU 11)
  op select:    runtime cfg_op (0=ternary, 1=binary-presence), latched at start
  iCE40 map:    flow=${flow}; cells=${cells} LUT4=${lut4} DFF=${dff} CARRY=${carry} RAM40=${ram}
  (mapping proxy; no ABC; no power. Routed Fmax/latency: ./pnr_ice40.sh)
  tools:        ${iverilog_ver}
                ${yosys_ver}
EOF
)

# -- runtime op-select resource delta (measured, optional) ------------------
delta=""
if [ "${SKIP_SYNTH:-0}" != 1 ] && command -v "$YOSYS" >/dev/null 2>&1; then
    if delta=$(YOSYS="$YOSYS" bash tile_cfg_report.sh 2>&1); then
        :
    else
        delta="tile_cfg_report.sh failed:
$delta"
    fi
fi

printf '%s\n' "$report"
if [ -n "$delta" ]; then
    printf '\n%s\n' "$delta"
fi
if [ -n "$OUT_FILE" ]; then
    mkdir -p "$(dirname "$OUT_FILE")"
    {
        printf '%s\n' "$report"
        if [ -n "$delta" ]; then
            printf '\n%s\n' "$delta"
        fi
    } >"$OUT_FILE"
    echo "wrote $OUT_FILE"
fi
