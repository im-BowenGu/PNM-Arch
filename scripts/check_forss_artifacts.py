#!/usr/bin/env python3
"""Validate FORSS manifest/artifact examples against the v0 schemas.

This is a lightweight structural validator (no jsonschema dependency).
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def load(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def require(cond: bool, msg: str, errors: list[str]) -> None:
    if not cond:
        errors.append(msg)


def check_manifest(data: dict, errors: list[str]) -> None:
    for key in ["schema", "id", "version", "class", "device", "sha256", "provenance", "resources", "timing", "interfaces", "swap", "qualification", "license"]:
        require(key in data, f"manifest missing {key}", errors)
    require(data.get("schema") == "forss.personality-manifest/v0", "manifest schema mismatch", errors)
    require(data.get("class") in {"S", "M", "L"}, "manifest class invalid", errors)
    require(bool(re.fullmatch(r"[a-f0-9]{64}", str(data.get("sha256", "")))), "manifest sha256 must be 64 hex chars", errors)
    require(data.get("swap", {}).get("label") in {"measured", "derived", "target", "projected"}, "manifest swap.label invalid", errors)
    require(data.get("qualification", {}).get("status") in {"not-run", "pass", "fail"}, "manifest qualification.status invalid", errors)


def check_artifact(data: dict, errors: list[str]) -> None:
    for key in ["schema", "gate", "label", "date", "status", "hardware", "software", "measurements"]:
        require(key in data, f"artifact missing {key}", errors)
    require(data.get("schema") == "forss.measurement-artifact/v0", "artifact schema mismatch", errors)
    require(data.get("gate") in {f"gate{i}" for i in range(6)}, "artifact gate invalid", errors)
    require(data.get("label") in {"measured", "derived"}, "artifact label invalid", errors)
    require(data.get("status") in {"pass", "fail", "partial"}, "artifact status invalid", errors)
    measurements = data.get("measurements")
    require(isinstance(measurements, list) and len(measurements) > 0, "artifact measurements must be non-empty", errors)
    if isinstance(measurements, list):
        for i, m in enumerate(measurements):
            for key in ["name", "value", "unit", "label"]:
                require(key in m, f"measurement[{i}] missing {key}", errors)
            require(m.get("label") in {"measured", "derived"}, f"measurement[{i}] label invalid", errors)


def check_schedule(data: dict, errors: list[str]) -> None:
    for key in ["schema", "label", "inputs", "schedule", "invariants", "metrics"]:
        require(key in data, f"schedule missing {key}", errors)
    require(data.get("schema") == "forss.reconfiguration-schedule/v0", "schedule schema mismatch", errors)
    require(data.get("label") in {"derived", "target", "projected"}, "schedule label invalid", errors)
    inv = data.get("invariants", {})
    for key in ["no_dispatch_to_draining_loading_node", "one_inflight_swap_per_node", "rollback_on_verify_failure"]:
        require(inv.get(key) is True, f"schedule invariant {key} must be true", errors)
    metrics = data.get("metrics", {})
    require(metrics.get("label") in {"derived", "target", "projected"}, "schedule metrics.label invalid", errors)
    for i, entry in enumerate(data.get("schedule", [])):
        for key in ["node", "start_ms", "end_ms", "unroutable", "windows", "rollback"]:
            require(key in entry, f"schedule[{i}] missing {key}", errors)
        require(entry.get("cost_label") in {"derived", "target", "projected"}, f"schedule[{i}] cost_label invalid", errors)


def main() -> int:
    errors: list[str] = []
    manifest = load(ROOT / "docs/forss/manifests/open-tile-matvec.example.json")
    artifact = load(ROOT / "docs/forss/artifacts/gate1.example.json")
    schedule = load(ROOT / "docs/forss/artifacts/schedule.example.json")
    check_manifest(manifest, errors)
    check_artifact(artifact, errors)
    check_schedule(schedule, errors)
    # Ensure schemas are valid JSON.
    load(ROOT / "docs/forss/manifests/schema.json")
    load(ROOT / "docs/forss/artifacts/schema.json")
    load(ROOT / "docs/forss/artifacts/schedule.schema.json")
    if errors:
        print(f"check_forss_artifacts: {len(errors)} error(s)")
        for e in errors:
            print(f"  ERROR {e}")
        return 1
    print("check_forss_artifacts: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
