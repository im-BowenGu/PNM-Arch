# FORSS implementation status

Status: snapshot of repo state. This file records what exists in the repository;
it is not a hardware result.

## Gates

| Gate | Status | Evidence in repo | Still required |
| --- | --- | --- | --- |
| Gate 0 - specification | in progress | `docs/forss/*.md`, `docs/forss/decisions/0001-0005`, schema/checker scripts | resolve open items, add remaining contracts, keep docs consistent |
| Gate 1 - one node | not started | measurement harness/board options docs, node-shell RTL skeleton + testbench | real ECP5-85F board, BMS transport, bitstream, power/BW measurement, artifact |
| Gate 2 - four nodes | not started | link spec + 2-node sim tests | 4-node bench, real links, trace artifacts |
| Gate 3 - sixteen nodes | not started | scheduler spec/mock | 16-node build, two personalities, measured swap |
| Gate 4 - sixty-four nodes | not started | none | board + spine + scaling artifacts |
| Gate 5 - 512 nodes | not started | none | full chassis artifacts |

## Contracts and mocks

| Item | Status | Path |
| --- | --- | --- |
| BMS lifecycle/state model | mock (Go tests) | `sim/internal/forss/bms/` |
| BMS wire envelope v0 | proposed spec + codec mock | `docs/forss/decisions/0005-bms-wire-format.md`, `sim/internal/forss/bms/wire.go` |
| Bring-up transcript | deterministic command + schema/example | `sim/cmd/forssbms/`, `docs/forss/artifacts/bringup-transcript.schema.json` |
| Node shell | spec + RTL skeleton + iverilog testbench | `docs/forss/node-shell.md`, `forss/rtl/` |
| Link wrapper | draft spec + 2-node deterministic sim | `docs/forss/link.md`, `sim/internal/forss/link/` |
| Reconfiguration scheduler | draft spec + deterministic mock | `docs/forss/reconfiguration-scheduler.md`, `sim/internal/forss/schedule/` |
| Measurement/manifest schemas | v0 schemas + examples | `docs/forss/artifacts/`, `docs/forss/manifests/` |
| Sizing model | projected/derived calculator | `scripts/forss_sizing.py` |

## Measured vs projected

- Measured in this repo: VeriFabric/OpenTile simulations, Yosys/nextpnr reports, PNM co-simulation tests, Go model tests.
- Not measured: any FORSS FPGA board, link, swap, power, bandwidth, or scaling result.
- Projected/target: all FORSS capacity/bandwidth/power/swap numbers in `docs/forss/`.