# VeriFabric verification entry points.
#
# `make verify` runs the fast matrix: structural self-check, both generator
# unit-test suites, the OpenTile profile simulations, and the fast
# fabric/tile demos.  `make verify-fabric` adds the cheap Yosys config mapping
# and is the target CI runs.  `make verify-full` adds the remaining Yosys
# mapping and nextpnr/icepack place-and-route scripts under an 8 GiB
# address-space cap.
#
# All targets write reports/report.json and reports/report.md, then run
# scripts/check_report.py, which fails when a measured invariant drifts.  Every
# metric in those files is labelled simulation, yosys-mapping, nextpnr-route,
# or calculated; see scripts/verifabric_report.py.  scripts/snapshot_report.py
# renders the committed snapshot docs/results.md from a full report.

SHELL := bash
PYTHON ?= python3
REPORT := $(PYTHON) scripts/verifabric_report.py
CHECK := $(PYTHON) scripts/check_report.py

.PHONY: verify report verify-fabric verify-full report-full clean

verify report:
	$(REPORT) --fast
	$(CHECK)

# Fast matrix plus the cheap OpenTile config mapping; no place-and-route.
# This is the target the Nix `verify-fabric` package and CI run.
verify-fabric:
	$(REPORT) --fast --cheap-mapping
	$(CHECK)

verify-full report-full:
	$(REPORT) --full
	$(CHECK)

clean:
	rm -rf reports
