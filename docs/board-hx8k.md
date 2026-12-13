# Running VeriFabric on an iCE40 HX8K board

This page describes how to take the routed iCE40 output and put it on a
physical HX8K board. **No board was programmed to produce the numbers in this
repository.** Everything here is a bring-up procedure, not a measurement
result. The routed Fmax in the reports is a nextpnr estimate for one clock
domain.

## What the current flow produces

`fabric/pnr_fabric.sh` runs Yosys → nextpnr → icepack and writes, per row,
`.json`, `.asc`, `.bin`, and a nextpnr report under `${PNM_PNR_OUT}` (default
`/tmp/verifabric_fpga_pnr`). `pnr_ice40.sh` does the same for the OpenTile
16x8 tile under `${PNM_PNR_OUT}` (default `/tmp/pnm_pnr`).

Two properties of that output matter for a board:

1. **The PCF is a timing target, not a pinout.** `fabric/pnr_fabric.pcf` sets
   `set_frequency clk 50` and nextpnr is run with `--pcf-allow-unconstrained`,
   so top-level ports are placed automatically. A `.bin` from this flow will
   not drive the right pins on any specific board.
2. **The clock constraint is a placeholder.** The real board oscillator is
   whatever the board has (check the schematic; common values are 12, 48, or
   100 MHz). Re-run the flow with that frequency instead of assuming 50 MHz.

So the current `.bin` is a fit and timing artifact. A board bitstream needs a
pinout and, usually, a small I/O wrapper.

## Making a board bitstream

1. **Pick the fabric top and build the image.** For the serial fabric demo:

   ```bash
   bash fabric/pnr_fabric.sh
   ls /tmp/verifabric_fpga_pnr/*.bin
   ```

   For the OpenTile tile:

   ```bash
   ./pnr_ice40.sh
   ls /tmp/pnm_pnr/*.bin
   ```

2. **Match the device and package.** The scripts default to
   `--hx8k --package ct256`. If your board uses a different HX8K package, set
   `PNM_ICE40_PACKAGE` (both scripts) and verify the device is still `hx8k`.

3. **Write a real PCF.** Replace the timing-only PCF with one that assigns
   every top-level port to a physical pin from your board's schematic and
   sets the real clock frequency:

   ```text
   # example shape only; use your board's actual pins and oscillator
   set_io clk    <pin>
   set_io rst    <pin>
   set_io <out>  <pin>
   set_frequency clk 100
   ```

   For the serial fabric, the top-level ports are the clock, reset, the
   serial config input/enable, and the observed outputs
   (`fabric/fpga_fabric_serial.v`). For the OpenTile tile, use
   `implementations/profiles/pnr_ice40.pcf` as the starting point.

4. **Add an observable wrapper if needed.** A mapped adder or FSM with no
   board-visible output is hard to confirm. A small wrapper that clocks the
   fabric and drives LEDs from a counter or a selected output is enough to see
   that configuration loaded and the clock is running. Keep the wrapper out of
   the measured rows; it changes the design.

5. **Set the frequency and re-route.**

   ```bash
   PNM_ICE40_FREQ=100 PNM_ICE40_PACKAGE=ct256 bash fabric/pnr_fabric.sh
   # or
   PNM_ICE40_FREQ=100 ./pnr_ice40.sh
   ```

   Read the reported Fmax and confirm it clears your board clock. If it does
   not, the design is not guaranteed to run at that clock; lower the clock or
   use the pipelined variants.

6. **Program the device.** `iceprog` is part of IceStorm:

   ```bash
   nix shell nixpkgs#icestorm --command iceprog /tmp/verifabric_fpga_pnr/<row>.bin
   ```

   On a Linux host you may need the usual udev rule for the programmer; check
   your distribution's `icestorm` / `iceprog` notes.

## What to expect, and what not to claim

- The serial loader needs one clock edge per config bit. A 1238-bit image is
  1238 clock edges before the fabric has a valid image; at a slow board clock
  that load is visible. Account for it in any bring-up check.
- A successful `iceprog` and blinking LEDs demonstrate that the image loaded
  and the clock runs. They do not demonstrate throughput, power, thermal
  behavior, or that a mapped design meets a system requirement.
- This repository has no board, no power measurement, and no silicon result.
  The honest claim after bring-up is "the routed image loaded and the mapped
  design behaved as simulated on this board", with the clock and pinout you
  used recorded alongside it.
- The LUT fabric is a small hand-mapped demonstration, not a general FPGA.
  Programming a board does not change that scope.
