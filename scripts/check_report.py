#!/usr/bin/env python3
"""Validate a VeriFabric report against the measured invariants.

The report in ``reports/report.json`` is produced by
``scripts/verifabric_report.py``.  This checker reads that report and fails when
a number the documentation depends on drifts.  It only reads the report; it
never runs a simulation, synthesis, or place-and-route step.

Usage:
    python3 scripts/check_report.py [report.json]

The default input is ``reports/report.json`` (resolved from the repository
root).  Exit status is 0 when every invariant holds and 1 otherwise, with one
line per failing invariant that names the row and field.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_REPORT = ROOT / "reports" / "report.json"
RESULTS_DOC = ROOT / "docs" / "results.md"

SCHEMA = "verifabric-report/v1"

# Unit-test counts are exact; a dropped or added test must be a deliberate edit.
EXPECTED_UNIT_TESTS = {
    "generator-unit-tests-opentile": 12,
    "generator-unit-tests-fabric": 112,
}

# Every config width the simulation benches are allowed to report.
ALLOWED_CONFIG_BITS = {144, 553, 617, 1238, 2431, 602, 612}

# The checked matrix must exercise these vector counts and route latencies.
REQUIRED_TOTAL_VECTORS = {32, 512, 131072}
REQUIRED_MAX_LATENCY = {2, 4, 8}

# Routing-mode config widths, looked up by simulation metric row key.
EXPECTED_ROUTING_CONFIG_BITS = {
    "sparse_serial_bitstream_4x4_4_bit_adder": 553,
    "geometric_serial_bitstream_4x4_4_bit_adder": 617,
    "geometric_serial_bitstream_8x4_8_bit_adder": 1238,
    "sparse_serial_bitstream_8x8_8_bit_adder": 2431,
}

# Geometric + routing-pipeline rows: (config_bits, max_latency).
EXPECTED_GEOMETRIC_PIPELINE = {
    "geometric_routing_pipelined_serial_2x2_2_bit_adder": (144, 2),
    "geometric_routing_pipelined_serial_4x4_4_bit_adder": (617, 4),
    "geometric_routing_pipelined_serial_8x4_8_bit_adder": (1238, 8),
}

# Exact Yosys mapping rows from the full-mode ``fabric-yosys-mapping`` check.
EXPECTED_YOSYS_ROWS = {
    "8x4_serial_runtime_sparse_local_sparse_1_w_4": {
        "hardware_cells": 6112,
        "cells_incl_scopeinfo": 6145,
        "lut4": 3604,
        "dff": 2508,
    },
    "8x4_serial_runtime_sparse_pipeline_sparse_1_p_1": {
        "hardware_cells": 6143,
        "cells_incl_scopeinfo": 6176,
        "lut4": 3603,
        "dff": 2540,
    },
    "8x8_serial_runtime_sparse_local_sparse_1_w_4": {
        "hardware_cells": 12017,
        "cells_incl_scopeinfo": 12082,
        "lut4": 7091,
        "dff": 4926,
    },
    "2x2_serial_runtime_geometric_sparse_1_geo_1_w_2": {
        "hardware_cells": 509,
        "cells_incl_scopeinfo": 514,
        "lut4": 217,
        "dff": 292,
    },
    "4x4_serial_runtime_geometric_sparse_1_geo_1_w_2": {
        "hardware_cells": 2517,
        "cells_incl_scopeinfo": 2534,
        "lut4": 1267,
        "dff": 1250,
    },
    "8x4_serial_runtime_geometric_sparse_1_geo_1_w_2": {
        "hardware_cells": 6315,
        "cells_incl_scopeinfo": 6348,
        "lut4": 3807,
        "dff": 2508,
    },
    "2x2_serial_runtime_geometric_pipeline_geo_1_p_1": {
        "hardware_cells": 513,
        "cells_incl_scopeinfo": 518,
        "lut4": 217,
        "dff": 296,
    },
    "4x4_serial_runtime_geometric_pipeline_geo_1_p_1": {
        "hardware_cells": 2533,
        "cells_incl_scopeinfo": 2550,
        "lut4": 1267,
        "dff": 1266,
    },
    "8x4_serial_runtime_geometric_pipeline_geo_1_p_1": {
        "hardware_cells": 6347,
        "cells_incl_scopeinfo": 6380,
        "lut4": 3807,
        "dff": 2540,
    },
}

# nextpnr rows that must be present in the fabric place-and-route check.
REQUIRED_PNR_ROWS = ("geo2r", "geo4r", "geo8x4r", "sparse8x4r")
FORBIDDEN_SNAPSHOT_STRINGS = ("/nix/store", "/tmp/", "/data/", "/home/", "generated_at")
ISO_TIMESTAMP_RE = re.compile(r"\d{4}-\d{2}-\d{2}T")


class Checker:
    """Accumulate invariant results without stopping at the first failure."""

    def __init__(self) -> None:
        self.total = 0
        self.errors: list[str] = []

    def check(self, ok: bool, message: str) -> None:
        self.total += 1
        if not ok:
            self.errors.append(message)


def find_check(report: dict, name: str) -> dict | None:
    for check in report.get("checks") or []:
        if isinstance(check, dict) and check.get("name") == name:
            return check
    return None


def collect_simulation_rows(report: dict) -> dict[str, list[tuple[str, dict]]]:
    """Map a simulation row key to (check name, row) entries."""
    rows: dict[str, list[tuple[str, dict]]] = {}
    for check in report.get("checks") or []:
        if not isinstance(check, dict):
            continue
        simulation = (check.get("metrics") or {}).get("simulation")
        if not isinstance(simulation, dict):
            continue
        for key, value in simulation.items():
            if isinstance(value, dict):
                rows.setdefault(key, []).append((check.get("name"), value))
    return rows


def simulation_row(
    checker: Checker,
    rows: dict[str, list[tuple[str, dict]]],
    key: str,
) -> dict | None:
    entries = rows.get(key)
    if not entries:
        checker.check(False, f"simulation row `{key}` is missing")
        return None
    if len(entries) > 1:
        checker.check(
            False,
            f"simulation row `{key}` is ambiguous ({len(entries)} occurrences)",
        )
        return None
    return entries[0][1]


def validate_status(report: dict, checker: Checker) -> None:
    checker.check(report.get("schema") == SCHEMA,
                  f"schema is {report.get('schema')!r}, expected {SCHEMA!r}")

    checks = report.get("checks")
    if not isinstance(checks, list) or not checks:
        checker.check(False, "report has no checks")
        checks = []

    for check in checks:
        if not isinstance(check, dict):
            checker.check(False, "check entry is not an object")
            continue
        name = check.get("name")
        status = str(check.get("status", "")).strip().lower()
        checker.check(status == "pass", f"check `{name}`: status={check.get('status')!r}, expected 'PASS'")
        checker.check(check.get("exit_status") == 0,
                      f"check `{name}`: exit_status={check.get('exit_status')!r}, expected 0")

    summary = report.get("summary") or {}
    checker.check(summary.get("failed") == 0,
                  f"summary.failed={summary.get('failed')!r}, expected 0")
    checker.check(summary.get("required_failed") == [],
                  f"summary.required_failed={summary.get('required_failed')!r}, expected []")


def validate_unit_tests(report: dict, checker: Checker) -> None:
    for name, expected in EXPECTED_UNIT_TESTS.items():
        check = find_check(report, name)
        if check is None:
            checker.check(False, f"unit-test check `{name}` is missing")
            continue
        metrics = (check.get("metrics") or {}).get("unit-test") or {}
        actual = metrics.get("tests_run")
        checker.check(actual == expected,
                      f"unit-test check `{name}`: tests_run={actual!r}, expected {expected}")


def validate_simulation(report: dict, checker: Checker) -> None:
    rows = collect_simulation_rows(report)
    totals: set[int] = set()
    configs: set[int] = set()
    latencies: set[int] = set()

    for check in report.get("checks") or []:
        if not isinstance(check, dict):
            continue
        simulation = (check.get("metrics") or {}).get("simulation")
        if not isinstance(simulation, dict):
            continue
        for key, row in simulation.items():
            if not isinstance(row, dict):
                continue
            if "vectors_passed" in row or "vectors_total" in row:
                passed = row.get("vectors_passed")
                total = row.get("vectors_total")
                checker.check(passed == total,
                              f"simulation row `{key}`: vectors_passed={passed!r} != "
                              f"vectors_total={total!r}")
                if total is not None:
                    totals.add(total)
            if "config_bits" in row:
                configs.add(row["config_bits"])
            if "max_latency" in row:
                latencies.add(row["max_latency"])

    missing_totals = sorted(REQUIRED_TOTAL_VECTORS - totals)
    checker.check(not missing_totals,
                  f"total-vector set is missing {missing_totals} (observed {sorted(totals)})")
    unexpected_configs = sorted(configs - ALLOWED_CONFIG_BITS)
    checker.check(not unexpected_configs,
                  f"config widths contain unexpected values {unexpected_configs} "
                  f"(observed {sorted(configs)})")
    missing_latencies = sorted(REQUIRED_MAX_LATENCY - latencies)
    checker.check(not missing_latencies,
                  f"route latencies are missing {missing_latencies} "
                  f"(observed {sorted(latencies)})")

    for key, expected in EXPECTED_ROUTING_CONFIG_BITS.items():
        row = simulation_row(checker, rows, key)
        if row is None:
            continue
        actual = row.get("config_bits")
        checker.check(actual == expected,
                      f"simulation row `{key}`: config_bits={actual!r}, expected {expected}")

    for key, (expected_config, expected_latency) in EXPECTED_GEOMETRIC_PIPELINE.items():
        row = simulation_row(checker, rows, key)
        if row is None:
            continue
        actual_config = row.get("config_bits")
        actual_latency = row.get("max_latency")
        checker.check(actual_config == expected_config,
                      f"simulation row `{key}`: config_bits={actual_config!r}, "
                      f"expected {expected_config}")
        checker.check(actual_latency == expected_latency,
                      f"simulation row `{key}`: max_latency={actual_latency!r}, "
                      f"expected {expected_latency}")


def validate_yosys_mapping(report: dict, checker: Checker) -> None:
    check = find_check(report, "fabric-yosys-mapping")
    if check is None:
        print("check_report: notice: no fabric-yosys-mapping check; "
              "skipping Yosys mapping invariants", file=sys.stderr)
        return

    rows = (check.get("metrics") or {}).get("yosys-mapping") or {}
    for row_key, expected_fields in EXPECTED_YOSYS_ROWS.items():
        row = rows.get(row_key)
        if not isinstance(row, dict):
            checker.check(False, f"fabric-yosys-mapping row `{row_key}` is missing")
            continue
        for field, expected in expected_fields.items():
            actual = row.get(field)
            checker.check(actual == expected,
                          f"fabric-yosys-mapping row `{row_key}`: "
                          f"{field}={actual!r}, expected {expected}")


def validate_pnr(report: dict, checker: Checker) -> None:
    check = find_check(report, "fabric-pnr")
    if check is None:
        print("check_report: notice: no fabric-pnr check; "
              "skipping nextpnr invariants", file=sys.stderr)
        return

    routes = (check.get("metrics") or {}).get("nextpnr-route") or {}
    checker.check(bool(routes), "fabric-pnr has no nextpnr-route metrics")

    for row_key, row in routes.items():
        if not isinstance(row, dict):
            checker.check(False, f"fabric-pnr route row `{row_key}` is not an object")
            continue
        checker.check(row.get("loops") == "none",
                      f"fabric-pnr route row `{row_key}`: loops={row.get('loops')!r}, "
                      "expected 'none'")

    for row_key in REQUIRED_PNR_ROWS:
        checker.check(row_key in routes,
                      f"fabric-pnr route row `{row_key}` is missing")

    for row_key, row in routes.items():
        if not isinstance(row, dict):
            continue
        lc_pct = row.get("lc_pct")
        checker.check(isinstance(lc_pct, (int, float)) and lc_pct <= 100,
                      f"fabric-pnr route row `{row_key}`: lc_pct={lc_pct!r}, "
                      "expected <= 100")

    geo = routes.get("geo8x4r")
    if isinstance(geo, dict):
        lc_pct = geo.get("lc_pct")
        checker.check(isinstance(lc_pct, (int, float)) and 81 <= lc_pct <= 83,
                      f"fabric-pnr route row `geo8x4r`: lc_pct={lc_pct!r}, "
                      "expected in [81, 83]")
    else:
        checker.check(False, "fabric-pnr route row `geo8x4r` is missing for the LC bracket")


def validate_snapshot(checker: Checker) -> None:
    if not RESULTS_DOC.exists():
        print("check_report: notice: docs/results.md not found; "
              "skipping snapshot sanitization invariants", file=sys.stderr)
        return

    text = RESULTS_DOC.read_text(encoding="utf-8")
    for token in FORBIDDEN_SNAPSHOT_STRINGS:
        checker.check(token not in text,
                      f"docs/results.md contains forbidden string `{token}`")
    checker.check(ISO_TIMESTAMP_RE.search(text) is None,
                  "docs/results.md contains an ISO-8601 timestamp")


def validate(report: dict, checker: Checker) -> None:
    validate_status(report, checker)
    validate_unit_tests(report, checker)
    validate_simulation(report, checker)
    validate_yosys_mapping(report, checker)
    validate_pnr(report, checker)
    validate_snapshot(checker)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", nargs="?", type=Path, default=None,
                        help="report JSON (default: reports/report.json)")
    args = parser.parse_args(argv)

    path = args.report if args.report is not None else DEFAULT_REPORT
    try:
        report = json.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"check_report: cannot read {path}: {exc}", file=sys.stderr)
        return 1
    except json.JSONDecodeError as exc:
        print(f"check_report: invalid JSON in {path}: {exc}", file=sys.stderr)
        return 1

    if not isinstance(report, dict):
        print(f"check_report: {path} is not a JSON object", file=sys.stderr)
        return 1

    checker = Checker()
    validate(report, checker)

    if checker.errors:
        print(f"check_report: FAILED ({len(checker.errors)} of {checker.total} "
              "invariants)", file=sys.stderr)
        for error in checker.errors:
            print(f"  - {error}", file=sys.stderr)
        return 1

    print(f"check_report: OK ({checker.total} invariants, mode={report.get('mode')})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
