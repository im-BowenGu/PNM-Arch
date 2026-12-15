#!/usr/bin/env python3
"""Structural checks for FORSS specification docs.

These checks catch cross-document drift (stale version labels, missing open
items, and known corrected PNM figures). They do not validate hardware claims.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORSS = ROOT / "docs" / "forss"

REQUIRED_FILES = [
    FORSS / "README.md",
    FORSS / "capability-model.md",
    FORSS / "measurement-ladder.md",
    FORSS / "board-options.md",
    FORSS / "measurement-harness.md",
    FORSS / "node-shell.md",
    FORSS / "link.md",
    FORSS / "reconfiguration-scheduler.md",
    FORSS / "implementation-status.md",
    FORSS / "decisions" / "0001-silicon-tiers.md",
    FORSS / "decisions" / "0002-link-budget.md",
    FORSS / "decisions" / "0003-reconfiguration.md",
    FORSS / "decisions" / "0004-bms.md",
    FORSS / "decisions" / "0005-bms-wire-format.md",
    FORSS / "decisions" / "0006-gate1-board-selection.md",
    FORSS / "decisions" / "0007-security-attestation.md",
]

FORBIDDEN = [
    (re.compile(r"\bFORSS 2\.0\b"), "versioned FORSS label"),
    (re.compile(r"\bPNM 1\.0\b"), "versioned PNM label"),
    (re.compile(r"\bPNM reference design\b", re.IGNORECASE), "forbidden PNM reference design phrasing"),
    (re.compile(r"\bthe reference design\b", re.IGNORECASE), "ambiguous reference design phrasing"),
]


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def main() -> int:
    errors: list[str] = []
    for path in REQUIRED_FILES:
        if not path.exists():
            errors.append(f"missing required file: {path.relative_to(ROOT)}")

    for path in sorted(FORSS.rglob("*.md")):
        text = read(path)
        rel = path.relative_to(ROOT)
        for pattern, name in FORBIDDEN:
            if pattern.search(text):
                errors.append(f"{rel}: contains {name} ({pattern.pattern})")
        if "decisions/" in str(rel):
            if "## Open items" not in text:
                errors.append(f"{rel}: decision doc missing '## Open items'")
            if not re.search(r"^Status:", text, re.MULTILINE):
                errors.append(f"{rel}: decision doc missing Status line")

    capability = read(FORSS / "capability-model.md")
    if ">=64 GB" not in capability:
        errors.append("docs/forss/capability-model.md: missing >=64 GB class M memory target")
    if "4 x 6.6 Gb/s" in capability:
        errors.append("docs/forss/capability-model.md: stale fixed class M link-rate claim; size links per 0002")

    readme = read(FORSS / "README.md")
    if "ECP5-85F" not in readme:
        errors.append("docs/forss/README.md: missing ECP5-85F bring-up board decision")
    if not re.search(r"64 GB or\s+(more|larger)", readme):
        errors.append("docs/forss/README.md: missing 64 GB class M capacity target")

    pnm_doc = read(ROOT / "docs" / "pnm.md")
    for needle in ["~19 W", "~9.9 kW"]:
        if needle not in pnm_doc:
            errors.append(f"docs/pnm.md: missing corrected figure {needle!r}")
    stale = "roughly fifteen watts: about nine for the arithmetic die, five for its DRAM module"
    if stale in pnm_doc:
        errors.append("docs/pnm.md: stale pre-correction power paragraph still present")

    if errors:
        print(f"check_forss_docs: {len(errors)} error(s)")
        for err in errors:
            print(f"  ERROR {err}")
        return 1
    print(f"check_forss_docs: OK ({len(list(FORSS.rglob('*.md')))} FORSS docs)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
