#!/usr/bin/env python3
"""Emit a Gate 1 FORSS measurement-artifact skeleton.

This script emits placeholder JSON only. It does not access hardware, run
measurements, or produce a measured result.

Usage:
    python3 scripts/gate1_capture_template.py
    python3 scripts/gate1_capture_template.py --output /tmp/gate1.json
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

TEMPLATE = {
    "schema": "forss.measurement-artifact/v0",
    "gate": "gate1",
    "label": "measured",
    "date": "TODO-YYYY-MM-DD",
    "status": "partial",
    "hardware": {
        "class": "S",
        "device": "LFE5U-85F",
        "board": "TODO-board-name-and-revision",
        "memory_gb": 0.0,
        "node_count": 1,
        "serials": ["TODO-board-serial"],
        "TODO_purchase_record": "TODO-record-vendor-listing-revision-and-populated-memory",
    },
    "software": {
        "repo_commit": "TODO-git-commit-sha",
        "tool_versions": {
            "yosys": "TODO-version",
            "nextpnr-ecp5": "TODO-version",
            "prjtrellis": "TODO-version",
            "python3": "TODO-version",
        },
        "commands": [
            "TODO-build-command",
            "TODO-bms-identify-load-verify-activate-command",
            "TODO-workload-command",
        ],
    },
    "measurements": [
        {
            "name": "boot.identify_ms",
            "value": "TODO-measured-number",
            "unit": "ms",
            "label": "measured",
            "notes": "TODO-capture BMS IDENTIFY latency from transcript timestamp delta.",
        },
        {
            "name": "power.idle_w",
            "value": "TODO-measured-number",
            "unit": "W",
            "label": "measured",
            "notes": "TODO-record board-input idle power with meter model/range.",
        },
        {
            "name": "power.active_w",
            "value": "TODO-measured-number",
            "unit": "W",
            "label": "measured",
            "notes": "TODO-record board-input active power during bounded workload.",
        },
        {
            "name": "workload.result",
            "value": "TODO-pass-or-fail",
            "unit": "bool",
            "label": "measured",
            "notes": "TODO-record known-correct workload outcome and command.",
        },
    ],
    "artifacts": [
        {
            "path": "TODO-path-to-bitstream-or-log",
            "sha256": "TODO-64-lowercase-hex-sha256",
        }
    ],
    "notes": "TEMPLATE ONLY: not a measured result. Replace TODO fields with captured values, command provenance, and artifact hashes before treating as Gate 1 evidence.",
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="Write JSON to this path instead of stdout.")
    args = parser.parse_args()

    payload = json.dumps(TEMPLATE, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(payload, encoding="utf-8")
    else:
        print(payload, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
