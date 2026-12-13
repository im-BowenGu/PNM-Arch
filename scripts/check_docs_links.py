#!/usr/bin/env python3
"""Check relative Markdown links in the repository docs.

Scans README.md and every ``*.md`` under ``docs/`` and verifies that each
relative link target exists. External URLs, mail links, and pure anchors are
ignored. Exits non-zero and prints one line per broken link.

Usage:
    python3 scripts/check_docs_links.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
SKIP_PREFIXES = ("http://", "https://", "mailto:", "#")


def markdown_files() -> list[Path]:
    files = [ROOT / "README.md"]
    files.extend(sorted((ROOT / "docs").rglob("*.md")))
    return [p for p in files if p.is_file()]


def check_file(path: Path) -> list[str]:
    broken: list[str] = []
    text = path.read_text(encoding="utf-8")
    for match in LINK_RE.finditer(text):
        target = match.group(1).strip()
        if not target or target.startswith(SKIP_PREFIXES):
            continue
        target = target.split("#", 1)[0]
        if not target:
            continue
        resolved = (path.parent / target).resolve()
        if not resolved.exists():
            rel = path.relative_to(ROOT)
            broken.append(f"{rel}: {match.group(1)}")
    return broken


def main() -> int:
    files = markdown_files()
    broken: list[str] = []
    for path in files:
        broken.extend(check_file(path))

    if broken:
        print(f"check_docs_links: {len(broken)} broken link(s) in {len(files)} file(s)")
        for item in broken:
            print(f"  BROKEN {item}")
        return 1

    print(f"check_docs_links: OK ({len(files)} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
