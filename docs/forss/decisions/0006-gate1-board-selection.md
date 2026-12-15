# 0006 - Gate 1 board selection

Status: accepted for Gate 1 bring-up planning (`target`/planning). No board has
been purchased and no Gate 1 measurement has been recorded.

## Decision

- **First bring-up board class:** ECP5-85F (class S). This is the Gate 1
  contract-bring-up class because it has a fully open Yosys/nextpnr/prjtrellis
  flow and low-risk USB/JTAG/UART access on common development boards.
- **Preferred first board candidate:** ULX3S 85F. Its commonly available 32 MB
  SDRAM, onboard USB-JTAG/UART path, microSD/flash options, and expansion I/O
  make it the lowest-friction candidate for BMS, node-shell, and link bring-up.
  This is a planning selection based on public board properties, not a measured
  board evaluation.
- **Secondary candidate:** OrangeCrab 85F (r0.2 class). It remains viable when a
  compact board is preferred, but DDR3L capacity and the debug workflow must be
  verified against the exact revision before purchase.
- **Reference only:** Versa ECP5 5G is kept as a serdes/Ethernet reference
  board. It is not an 85F Gate 1 bring-up target.
- **Class M remains the first capacity article.** Gate 1 on ECP5-85F does not
  satisfy class M capacity, bandwidth, or power targets.
- **Class M capacity target remains >=64 GB per node.** A COTS class M bring-up
  board may be used only with its actual populated memory recorded as
  `measured`/observed board fact in the artifact; it must not be described as a
  >=64 GB node unless that memory is actually populated.

## Rationale

Gate 1 needs a low-risk path to prove the FORSS contract: BMS lifecycle,
node-shell behavior, link discipline, and measurement artifacts. ECP5-85F
provides that path with a fully open toolchain. The capacity question is
separately owned by class M and requires a memory subsystem designed for the
>=64 GB per-node target.

## Consequences

- Gate 1 evidence is class S contract evidence. It is not a class M or class L
  capacity result.
- The selected ULX3S 85F SDRAM size is a board convenience for bring-up, not
  the FORSS class M memory target.
- Any board-specific claim (memory size, connector, JTAG path, power rail) must
  be confirmed before purchase and recorded as a measured/observed artifact
  field after purchase.

## Gate 1 acceptance checklist

A Gate 1 board-selection record is complete when:

- [ ] The purchased board is recorded with exact board name, revision/vendor
      listing, FPGA part, serial/identifier, and populated memory.
- [ ] The programming/debug path is recorded (JTAG adapter, USB path, tool
      command, and host OS).
- [ ] The UART/BMS console path is recorded (device path, baud rate, cable/adapter).
- [ ] The power-measurement path is recorded (meter model, range, and whether
      measurement is board-input or rail-level).
- [ ] A bitstream build command is recorded with repo commit and tool versions.
- [ ] A `forss.measurement-artifact/v0` JSON artifact is emitted for the run,
      with command provenance and artifact hashes.
- [ ] BMS identify/load/verify/activate/reset transcript is captured.
- [ ] At least one bounded workload command is captured with a known-correct
      result or an explicit failure record.
- [ ] Idle and active board-input power samples are captured and labeled
      `measured` (or the run is marked `fail`/`partial` with notes).
- [ ] The artifact records actual board memory as populated; no >=64 GB class M
      claim is made from an ECP5-85F board.

## Open items

- Confirm ULX3S 85F revision/vendor listing before purchase (SDRAM, flash,
  connector, and JTAG details).
- Confirm OrangeCrab 85F revision DDR3L capacity and debug workflow before
  purchase if it is selected instead.
- Select the Gate 1 power meter and define board-input vs rail-level capture.
- Define the first bounded workload (loopback, OpenTile matvec, or MAC-array
  personality) and its known-correct result.
- Define the Tier 1 BMS client implementation (Python or Go) and UART message
  capture format.
- Select the class M carrier memory topology (DIMM/SODIMM/soldered DDR3L, rank,
  width, ECC) for the >=64 GB/node target.
