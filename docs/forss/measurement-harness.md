# FORSS measurement harness

Status: planning note. No measurements have been recorded.

This document defines the minimum harness needed to produce a Gate 1 artifact
for the ECP5-85F bring-up board.

## Goal

Produce a reproducible `forss.measurement-artifact/v0` record for one node:

- identify the board and loaded bitstream;
- load/verify/activate through the BMS path;
- run one bounded workload;
- record power and wall-clock/telemetry values with command provenance.

## Minimum equipment (target)

| Item | Purpose | Label |
| --- | --- | --- |
| ECP5-85F development board | bring-up target | target |
| USB UART adapter | Tier 1 BMS console | target |
| Inline USB power meter or DC power meter | board power measurement | target |
| Host computer running the repo | builds, BMS client, artifact capture | target |
| JTAG programmer supported by open tools | bitstream load/debug | target |

## Capture procedure (Gate 1)

1. Record board identity, serial, memory population, and tool versions.
2. Build the bitstream from a clean commit and record the commit hash.
3. Compute SHA-256 of the bitstream and the manifest.
4. Load the bitstream through the selected BMS path; capture the transcript.
5. Read telemetry/identify registers; record running manifest identity.
6. Run the selected workload with a fixed command line; capture stdout/stderr.
7. Sample power during idle and active windows; record meter model and range.
8. Emit a JSON artifact matching `docs/forss/artifacts/schema.json`.

## Evidence rules

- A result without command provenance and artifact hash is not a measured Gate 1 result.
- COTS board memory capacity is recorded as populated, not as the class M target.
- Power values are measured at the board input unless a rail-level probe is documented.
- If a step fails, record the failure artifact; do not promote partial data to a pass.

## Open items

- Select the exact ECP5-85F board and JTAG/programming path.
- Define the first workload (loopback, OpenTile matvec, or MAC-array personality).
- Choose the BMS client implementation (Python/Go) for Tier 1 UART.
- Define rail-level measurement points if board input power is too coarse.