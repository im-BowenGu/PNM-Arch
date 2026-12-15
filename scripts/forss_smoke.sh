#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="${TMPDIR:-/tmp}/forss-bringup-transcript.json"

(cd "$ROOT/sim" && go run ./cmd/forssbms > "$TMP")
python3 - "$TMP" <<'PY'
import json, sys
path = sys.argv[1]
d = json.load(open(path))
assert d["schema"] == "forss.bringup-transcript/v0"
assert d["status"] == "ok"
assert d["final_node_state"] == "MANAGED"
names = [s["request"] for s in d["steps"]]
for req in ["HELLO","IDENTIFY","CAPABILITIES","BITSTREAM_LOAD","BITSTREAM_VERIFY","BITSTREAM_ACTIVATE","ROUTE_PROGRAM","TELEMETRY_READ","ATTEST","RESET"]:
    assert req in names, req
print("forss_smoke: OK")
PY
