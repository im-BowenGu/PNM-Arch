# FORSS board options

Status: working note (`target`/planning). No board has been purchased or measured.

This note records board-selection constraints for the first FORSS bring-up. It
does not make a measured claim.

## Decision inputs

- First bring-up board: **ECP5-85F** (class S), selected for a fully open
  bitstream flow and low-risk BMS/node-shell/link bring-up.
- First capacity article: **class M** (Artix-7 200T class), targeting >=64 GB
  per node on a custom carrier.
- Bring-up transport: UART/SPI (Tier 1), Ethernet (Tier 2).
- First links: LVDS/parallel or low-rate source-synchronous; defer high-rate
  SerDes/gearbox complexity until Gate 1/2 evidence exists.

## Candidate boards

| Option | Class | Memory (board) | Links / IO | Toolchain | Gate fit | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Lattice ECP5-85F dev board (ULX3S / OrangeCrab class) | S | typically 32-128 MB SDRAM/DDR3 on COTS boards | GPIO, some SerDes-capable variants | Fully open (Yosys/nextpnr/prjtrellis) | bench, Gate 1 contract bring-up | Good for BMS/shell/fabric contract. Not a capacity article. |
| Digilent Nexys Video (Artix-7 200T) class | M | 512 MB DDR3 on COTS board | FMC, limited high-speed links exposed | Vendor/Vivado; open PnR path has maturity caveats | Gate 1 bring-up only if memory limit accepted | COTS memory is far below the >=64 GB target; record actual memory in manifest. |
| Custom Artix-7 200T carrier | M | >=64 GB DDR3/DDR3L (design target) | board-defined | Vendor/open mixed (decision open) | class M capacity article | Requires board design, SI/PI, and validation. |
| Kintex-7 / UltraScale+ class | L | DDR3 or LPDDR4/DDR4/HBM depending device/board | device-defined | Vendor flow | Gate 2+ capacity/perf exploration | Not a first bring-up target. |

## Consequences

- An ECP5-85F bring-up proves the contract (BMS lifecycle, shell, link
  discipline, measurement artifacts). It does **not** satisfy class M capacity,
  bandwidth, or power targets.
- A COTS Artix-7 200T board can prove Gate 1 control/compute behavior but must
  not be described as a >=64 GB node unless the memory is actually populated.
- The >=64 GB per-node target requires a custom carrier or a board class whose
  memory subsystem is designed for that capacity.

## Open items

- Select the specific ECP5-85F board and confirm DDR, flash, and exposed IO.
- Select the class M carrier memory topology (DIMM/SODIMM/soldered DDR3L, rank,
  width, ECC).
- Define the Gate 1 measurement harness (power meter, UART capture, bitstream
  hash, artifact directory).
