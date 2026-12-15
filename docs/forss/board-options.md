# FORSS board options

Status: working note (`target`/planning). No board has been purchased or measured.

This note records board-selection constraints for the first FORSS bring-up. It
does not make a measured claim.

## Decision inputs

- First bring-up board class: **ECP5-85F** (class S), selected for a fully open
  bitstream flow and low-risk BMS/node-shell/link bring-up.
- First capacity article: **class M** (Artix-7 200T class), targeting >=64 GB
  per node on a custom carrier.
- Bring-up transport: UART/SPI (Tier 1), Ethernet (Tier 2).
- First links: LVDS/parallel or low-rate source-synchronous; defer high-rate
  SerDes/gearbox complexity until Gate 1/2 evidence exists.

## ECP5-85F comparison (Gate 1 bring-up)

Facts below are public board-level properties for selection planning (`target`
/planning context). They are not hardware measurements. Marked items must be
verified against the exact board revision/vendor listing before purchase.

| Property | ULX3S (85F) | OrangeCrab (85F, r0.2 class) | Versa ECP5 5G (reference) |
| --- | --- | --- | --- |
| Role | Candidate Gate 1 bring-up board | Candidate Gate 1 bring-up board | Serdes/Ethernet reference board (not an 85F Gate 1 target) |
| FPGA | LFE5U-85F (ECP5-85k class) | LFE5U-85F (ECP5-85k class) | LFE5UM5G-45F (ECP5-45k with serdes) |
| Onboard RAM | 32 MB SDRAM (common 85F variant; verify) | DDR3L onboard (small capacity, revision-dependent; verify exact size before purchase) | DDR3 onboard (capacity/layout verify before purchase) |
| Non-volatile storage | microSD; onboard SPI flash (size variant-dependent; verify) | microSD; onboard QSPI flash (size revision-dependent; verify) | SPI flash (size verify before purchase) |
| USB / JTAG / UART | USB-C with onboard FTDI USB-JTAG/UART path (exact chip/revision verify) | USB-C; bootloader/DFU JTAG path, UART via FPGA/USB path (revision-dependent; verify) | USB onboard for JTAG/UART (verify exact interface) |
| Ethernet | No onboard Gigabit Ethernet PHY; expansion/PMOD options only (verify) | No onboard Ethernet PHY; expansion required (verify) | 2x Gigabit Ethernet PHYs exposed (board reference feature) |
| GPIO / PMOD / expansion | Multiple GPIO/PMOD-style expansion headers; HDMI/misc I/O (verify pinout) | User I/O/PMOD-style expansion; compact form factor (verify pinout) | Expansion connectors; PCIe edge; high-speed/serdes-oriented I/O |
| Serdes exposure | No 5G serdes device (ECP5-85F non-5G) | No 5G serdes device (ECP5-85F non-5G) | ECP5-5G serdes exposed (board capability; Gate 2+ relevance only) |
| Open toolchain fit | Yosys/nextpnr/prjtrellis (class S, target) | Yosys/nextpnr/prjtrellis (class S, target) | Yosys/nextpnr/prjtrellis possible for supported device/flow (verify 5G support/constraints) |
| Gate 1 fit | Strong: easy JTAG/UART bring-up, ample I/O, larger SDRAM than OrangeCrab | Viable: compact/open flow, but smaller DDR3L and less convenient debug/IO | Reference only: useful for later Ethernet/serdes evaluation, not the 85F bring-up board |

## Selection note (Gate 1)

- **Selected board class:** ECP5-85F (class S) for Gate 1 contract bring-up.
- **Preferred first board candidate:** ULX3S 85F, because its onboard SDRAM,
  USB-JTAG/UART convenience, and expansion I/O reduce bring-up risk for
  BMS/shell/link work. This is a planning selection, not a measured result.
- **Secondary candidate:** OrangeCrab 85F, viable when compact form factor is
  preferred; verify DDR3L capacity and debug path before purchase.
- **Reference board:** Versa ECP5 5G is retained as a reference for Ethernet
  and serdes exposure; it is not the first 85F Gate 1 bring-up target.

## Capacity-class context (not Gate 1)

| Option | Class | Memory (board) | Links / IO | Toolchain | Gate fit | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Digilent Nexys Video (Artix-7 200T) class | M | 512 MB DDR3 on COTS board (public board spec; verify revision) | FMC, limited high-speed links exposed | Vendor/Vivado; open PnR path has maturity caveats | Gate 1 bring-up only if memory limit accepted | COTS memory is far below the >=64 GB target; record actual memory in manifest. |
| Custom Artix-7 200T carrier | M | >=64 GB DDR3/DDR3L (design target) | board-defined | Vendor/open mixed (decision open) | class M capacity article | Requires board design, SI/PI, and validation. |
| Kintex-7 / UltraScale+ class | L | DDR3 or LPDDR4/DDR4/HBM depending device/board (target/design-dependent) | device-defined | Vendor flow | Gate 2+ capacity/perf exploration | Not a first bring-up target. |

## Consequences

- An ECP5-85F bring-up proves the contract (BMS lifecycle, shell, link
  discipline, measurement artifacts). It does **not** satisfy class M capacity,
  bandwidth, or power targets.
- A COTS Artix-7 200T board can prove Gate 1 control/compute behavior but must
  not be described as a >=64 GB node unless the memory is actually populated.
- The >=64 GB per-node target requires a custom carrier or a board class whose
  memory subsystem is designed for that capacity.
- Board-selection facts used here are planning inputs; purchase-time checks must
  confirm revision-specific memory, JTAG path, and connector pinouts.

## Open items

- Confirm the exact ULX3S 85F revision/vendor listing (SDRAM size, flash size,
  connector set) before purchase.
- Confirm OrangeCrab 85F revision DDR3L capacity and debug workflow before
  purchase.
- Select the class M carrier memory topology (DIMM/SODIMM/soldered DDR3L, rank,
  width, ECC).
- Define the Gate 1 measurement harness (power meter, UART capture, bitstream
  hash, artifact directory).
- Record the purchased board's actual populated memory and serial in the Gate 1
  artifact.
