#!/usr/bin/env python3
"""Write a sanitized, deterministic results snapshot from a VeriFabric report.

``scripts/verifabric_report.py`` writes ``reports/report.json`` with timestamps,
working directories, durations, and tool paths.  The report is gitignored and
is not what a reader should consume.  This script renders a committed Markdown
snapshot (``docs/results.md`` by default) that keeps the measured rows and drops
everything environment-specific.

Usage:
    python3 scripts/snapshot_report.py
    python3 scripts/snapshot_report.py --report reports/report.json --out docs/results.md

Output is ordered by name and uses stable column order so reruns of the same
report produce identical bytes.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_REPORT = ROOT / "reports" / "report.json"
DEFAULT_OUT = ROOT / "docs" / "results.md"

FORBIDDEN_ROOTS = ("/nix/store", "/tmp/", "/data/", "/home/")
ISO_TIMESTAMP_RE = re.compile(r"\d{4}-\d{2}-\d{2}T[0-9:.+\-]*")
ABSOLUTE_PATH_RE = re.compile(r"/(?:[^\s/()\[\]|]+/)+([^\s/()\[\]|]+)")

UNIT_TEST_SUITES = (
    ("generator-unit-tests-opentile", "OpenTile generator"),
    ("generator-unit-tests-fabric", "Fabric generator"),
)


def sanitize(text) -> str:
    """Strip absolute paths, timestamps, and the report's generated marker."""
    value = str(text)
    value = ABSOLUTE_PATH_RE.sub(r"\1", value)
    for token in FORBIDDEN_ROOTS:
        value = value.replace(token, "")
    value = value.replace("generated_at", "")
    value = ISO_TIMESTAMP_RE.sub("", value)
    return value


def cell(value) -> str:
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, float):
        return sanitize(f"{value:g}")
    if isinstance(value, (list, tuple)):
        return sanitize(", ".join(cell(item) for item in value))
    return sanitize(value)


def table(headers: list[str], aligns: list[str], rows: list[list]) -> list[str]:
    lines = [
        "| " + " | ".join(headers) + " |",
        "| " + " | ".join(aligns) + " |",
    ]
    for row in rows:
        lines.append("| " + " | ".join(cell(value) for value in row) + " |")
    return lines


def find_check(report: dict, name: str) -> dict | None:
    for check in report.get("checks") or []:
        if isinstance(check, dict) and check.get("name") == name:
            return check
    return None


def version_text(info: dict) -> str:
    version = info.get("version") if isinstance(info, dict) else info
    if not version:
        return "unknown"
    first_line = str(version).splitlines()[0].strip()
    return sanitize(first_line) or "unknown"


def render_toolchain(report: dict) -> list[str]:
    tools = report.get("tools") or {}
    rows = [[name, version_text(tools[name])] for name in sorted(tools)]
    return ["## Toolchain", ""] + table(
        ["Tool", "Version"], ["---", "---"], rows
    ) + [""]


def render_summary(report: dict) -> list[str]:
    summary = report.get("summary") or {}
    cap = report.get("memory_cap_gb")
    cap_text = f"{cell(cap)} GiB" if cap else "not used"
    return [
        "## Summary",
        "",
        f"- Mode: `{cell(report.get('mode'))}`",
        f"- Checks: {cell(summary.get('passed'))}/{cell(summary.get('total'))} passed"
        f" ({cell(summary.get('failed'))} failed)",
        f"- Synthesis memory cap: {cap_text}",
        "",
    ]


def render_unit_tests(report: dict) -> list[str]:
    rows = []
    for name, label in UNIT_TEST_SUITES:
        check = find_check(report, name)
        if check is None:
            rows.append([label, "—", "—"])
            continue
        metrics = (check.get("metrics") or {}).get("unit-test") or {}
        run = metrics.get("tests_run")
        result = metrics.get("result")
        passed = run if result == "OK" and run is not None else 0
        ratio = f"{passed}/{run}" if run is not None else "—"
        rows.append([label, ratio, result])
    return ["## Unit tests", ""] + table(
        ["Suite", "Passed/total", "Result"], ["---", "---:", "---"], rows
    ) + [""]


def render_simulation(report: dict) -> list[str]:
    rows = []
    flat = []
    for check in report.get("checks") or []:
        if not isinstance(check, dict):
            continue
        simulation = (check.get("metrics") or {}).get("simulation")
        if not isinstance(simulation, dict):
            continue
        check_name = check.get("name")
        for key in sorted(simulation):
            value = simulation[key]
            if not isinstance(value, dict):
                flat.append((check_name, key, value))
                continue
            if value.get("vectors_passed") is not None or value.get("vectors_total") is not None:
                vectors = f"{cell(value.get('vectors_passed'))}/{cell(value.get('vectors_total'))}"
            else:
                vectors = "—"
            latency = value.get("max_latency")
            if latency is None:
                latency = value.get("latency")
            rows.append([
                check_name,
                key,
                vectors,
                value.get("config_bits"),
                latency,
                value.get("checks"),
                value.get("proofs"),
                value.get("window"),
            ])

    rows.sort(key=lambda row: (str(row[0]), str(row[1])))
    lines = ["## Simulation checks", ""]
    lines += table(
        ["Check", "Metric", "Vectors", "Config bits", "Latency", "Checks", "Proofs", "Window"],
        ["---", "---", "---:", "---:", "---:", "---:", "---:", "---:"],
        rows,
    )
    if flat:
        lines += ["", "Additional simulation metrics:", ""]
        for check_name, key, value in sorted(flat, key=lambda item: (str(item[0]), str(item[1]))):
            lines.append(f"- `{cell(check_name)}` / `{cell(key)}`: {cell(value)}")
    lines.append("")
    return lines


def render_yosys(report: dict) -> list[str]:
    rows = []
    for check in report.get("checks") or []:
        if not isinstance(check, dict) or check.get("measurement") != "yosys-mapping":
            continue
        mapping = (check.get("metrics") or {}).get("yosys-mapping")
        if not isinstance(mapping, dict):
            continue
        for key, row in mapping.items():
            if not isinstance(row, dict):
                continue
            cells = row.get("cells", row.get("hardware_cells"))
            rows.append([
                key,
                cells,
                row.get("cells_incl_scopeinfo"),
                row.get("lut4"),
                row.get("dff"),
                row.get("carry"),
                row.get("bram"),
            ])
    rows.sort(key=lambda row: str(row[0]))
    return ["## Yosys mapping", ""] + table(
        ["Row", "Cells", "Incl. scopeinfo", "LUT4", "DFF", "CARRY", "BRAM"],
        ["---", "---:", "---:", "---:", "---:", "---:", "---:"],
        rows,
    ) + [""]


def render_route(report: dict) -> list[str]:
    rows = []
    for check in report.get("checks") or []:
        if not isinstance(check, dict) or check.get("measurement") != "nextpnr-route":
            continue
        route = (check.get("metrics") or {}).get("nextpnr-route")
        if not isinstance(route, dict):
            continue
        if route and all(isinstance(value, dict) for value in route.values()):
            for key, row in route.items():
                rows.append([
                    key,
                    row.get("lc"),
                    row.get("lc_pct"),
                    row.get("io"),
                    row.get("gb"),
                    row.get("fmax"),
                    row.get("loops"),
                ])
        else:
            fmax = route.get("fmax")
            if fmax is None and route.get("fmax_mhz") is not None:
                fmax = f"{cell(route.get('fmax_mhz'))} MHz"
            rows.append([
                check.get("name"),
                route.get("lc"),
                route.get("lc_pct"),
                route.get("io"),
                route.get("gb"),
                fmax,
                route.get("loops"),
            ])
    rows.sort(key=lambda row: str(row[0]))
    return ["## nextpnr route", ""] + table(
        ["Row", "LC", "LC%", "IO", "GB", "Fmax", "loops"],
        ["---", "---:", "---:", "---:", "---:", "---:", "---"],
        rows,
    ) + [""]


def render_notes() -> list[str]:
    return [
        "## Notes",
        "",
        "- Measurement types in the source report are simulation, unit-test,"
        " structural-check, yosys-mapping, nextpnr-route, and calculated.",
        "- Routed Fmax is a nextpnr estimate; placement is not deterministic, so"
        " reruns can vary between runs at the same footprint.",
        "- No board, power, thermal, silicon, or system-throughput measurement is"
        " reported here.",
        "",
    ]


def render(report: dict) -> str:
    lines = [
        "# VeriFabric measured results",
        "",
        "Generated from `reports/report.json` by"
        " `python3 scripts/snapshot_report.py`; regenerate after `make verify-full`.",
        "",
    ]
    lines += render_toolchain(report)
    lines += render_summary(report)
    lines += render_unit_tests(report)
    lines += render_simulation(report)
    lines += render_yosys(report)
    lines += render_route(report)
    lines += render_notes()
    return sanitize("\n".join(lines).rstrip() + "\n")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, default=None,
                        help="input report JSON (default: reports/report.json)")
    parser.add_argument("--out", type=Path, default=None,
                        help="output Markdown (default: docs/results.md)")
    args = parser.parse_args(argv)

    report_path = args.report if args.report is not None else DEFAULT_REPORT
    out_path = args.out if args.out is not None else DEFAULT_OUT

    try:
        report = json.loads(report_path.read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"snapshot_report: cannot read {report_path}: {exc}", file=sys.stderr)
        return 1
    except json.JSONDecodeError as exc:
        print(f"snapshot_report: invalid JSON in {report_path}: {exc}", file=sys.stderr)
        return 1
    if not isinstance(report, dict):
        print(f"snapshot_report: {report_path} is not a JSON object", file=sys.stderr)
        return 1

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(render(report), encoding="utf-8")
    print(f"wrote {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
