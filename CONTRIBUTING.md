# Contributing

Thanks for looking at VeriFabric. This repository is public, so keep issues,
pull requests, commits, tests, and documentation free of private paths,
credentials, customer data, and internal context.

## What is here

VeriFabric has two measured tracks and one system-level adaptation:

- **OpenTile compute overlay** (`implementations/profiles/`, `HDL/`) —
  parameterized compute tiles with runtime configuration images and a local
  memory/streaming interface.
- **LUT-level fabric** (`fabric/`) — a hand-mapped LUT4+FF fabric used as a
  programmable-substrate demonstration, with checked-in adder images, a
  counter, and a small FSM.
- **FORSS** (`docs/forss/`) — the FPGA adaptation of the PNM spatial chassis:
  a specification, not a measured VeriFabric result.

The LUT fabric is not a general Verilog-to-bitstream toolchain, a vendor
bitstream format, or a commercial FPGA architecture. Keep changes scoped to
the behavior they measure.

## Toolchain

The managed path is the Nix flake:

```sh
nix develop
nix build .#verify-fabric
```

A host toolchain needs `iverilog` (with `vvp`), `yosys`, `nextpnr-ice40`,
`icepack`, `python3`, and `bash`. The full matrix targets an iCE40 HX8K and
uses Yosys `synth_ice40` without ABC. Mapping counts therefore include
`$scopeinfo` cells; see `fabric/README.md` for the exact caveat.

## Checks

Run the narrowest check while iterating, then broaden before opening a pull
request.

| Scope | Command |
| --- | --- |
| Fast matrix (simulation + unit tests, no place-and-route) | `make verify` |
| Fast matrix plus cheap OpenTile mapping | `make verify-fabric` |
| Full matrix (mapping + nextpnr/icepack, 8 GiB cap) | `make verify-full` |
| Prerequisite/path self-check | `bash reproduce.sh --self-check` |
| Fabric generator tests | `python3 -m unittest discover -s fabric -p 'test_gen_fabric_config.py' -v` |

`make verify-full` writes `reports/report.json` and `reports/report.md`. Both
are generated and ignored by Git. The committed reader-facing snapshot is
`docs/results.md`; regenerate it after a full run:

```sh
make verify-full
python3 scripts/snapshot_report.py
```

`scripts/check_report.py` is wired into all three `make` targets and fails when
a measured invariant in the report drifts.

## Claims

Only publish numbers the scripts print. Label each number by what produced it:

- `simulation` — an `iverilog`/`vvp` self-check.
- `unit-test` — a Python generator or structural test.
- `structural-check` — a file/path or interface invariant.
- `yosys-mapping` — pre-place-and-route iCE40 cell counts.
- `nextpnr-route` — a routed estimate for one HX8K clock domain.
- `calculated` — arithmetic over measured values.

Do not claim board measurements, silicon results, power, thermal behavior,
system throughput, TOPS, or model accuracy. Routed Fmax is a nextpnr estimate;
placement is not deterministic, so treat small differences as run-to-run
spread. When a measured result misses a documented expectation, publish the
measured value and the caveat rather than tuning the text to a guess.

## Pull requests

- Use atomic conventional commits.
- Describe the problem, the change, and the evidence that supports it. Link
  the tracking issue by key if one exists.
- For a behavior change, update the tests and every affected document,
  including the locale siblings where they exist.
- For a UI change, attach a screenshot or recording.
- Do not add compatibility shims, dual writes, or legacy adapters unless the
  change explicitly needs them.
- Keep internal module names, file paths, and test strings stable unless the
  change is explicitly about renaming them.

## License

This repository contains three categories of work:

- Paper manuscript and paper artifacts: CC BY-SA 4.0.
- Verilog HDL under `HDL/`, `paper/HDL/`, and PCB designs under `pcb/`:
  CERN-OHL-S.
- All other files: AGPL-3.0-or-later.

See `LICENSE` for the exact scope. By contributing, you agree that your
contribution is licensed under the license that covers the files you change.
