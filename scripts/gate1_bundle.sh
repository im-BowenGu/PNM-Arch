#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-${TMPDIR:-/tmp}/forss-gate1-bundle}"
mkdir -p "$OUT"

if command -v git >/dev/null 2>&1 && git -C "$ROOT" rev-parse HEAD >/dev/null 2>&1; then
  COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
else
  COMMIT="unknown"
fi
DATE="$(date -u +%Y-%m-%d)"

(cd "$ROOT/sim" && go run ./cmd/forssbms > "$OUT/bringup-transcript.json")
python3 "$ROOT/scripts/gate1_capture_template.py" --output "$OUT/gate1-artifact-template.json"

cat > "$OUT/manifest.json" <<JSON
{
  "schema": "forss.gate1-bundle/v0",
  "label": "derived",
  "date": "$DATE",
  "repo_commit": "$COMMIT",
  "notes": "Template bundle. Not a measured Gate 1 result.",
  "files": [
    "bringup-transcript.json",
    "gate1-artifact-template.json"
  ]
}
JSON

echo "gate1_bundle: OK ($OUT)"
