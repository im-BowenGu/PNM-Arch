# iCE40 HX8K place-and-route: 16x8 ternary matvec tile

This folder's `ternary_matvec_tile.v` is the 16x8 BitNet b1.58 profile
(`N=16`, `EFF=8`, `CAS=1`, `PREFETCH=8`). This page records a real
Yosys + nextpnr + icepack run for that tile on an iCE40 HX8K.

The tile is a resource/timing artifact, not a board design. The numbers below
are from the route of a single clock domain with no board pin assignment.

> P2 update: these numbers are measured on the current configurable RTL:
> runtime `cfg_op` op select plus the memory-mapped config word written through
> the host write port. The routed build is `MEM_STYLE = 1` (block RAM). The
> tied-op mapping baselines and the config-path mapping delta are in
> [`README.md`](README.md#runtime-op-select-resource-delta) and
> `tile_cfg_report.sh`.

## Result (measured in this checkout)

| Quantity | Value | Source |
| --- | ---: | --- |
| Logic cells after mapping | 2653 | Yosys 0.51 `stat` |
| `SB_LUT4` | 1433 | same |
| `SB_DFF*` (DFF/DFFE/DFFER/DFFR/DFFS) | 926 (17/137/716/55/1) | same |
| `SB_CARRY` | 290 | same |
| `SB_RAM40_4K` | 1 | block RAM inference from `node_mem_bram` |
| nextpnr `ICESTORM_LC` | 2217 / 7680 (28%) | nextpnr 0.11.1 |
| nextpnr `ICESTORM_RAM` | 1 / 32 (3%) | same |
| nextpnr `SB_IO` (auto-placed) | 121 / 206 (58%) | same |
| nextpnr `SB_GB` | 2 / 8 (25%) | same |
| Routed Fmax, clock `clk` | **76.86 MHz** | nextpnr report (`76.86395263671875 MHz`), target 50 MHz, PASS |
| 16x8 RTL simulation | 1491 cycles | `tb_ternary_matvec_tile`, CAS=1, PREFETCH=8 |
| Cycles @ Fmax | **19.398 us** | calculated: 1491 / 76.86395263671875 MHz |
| Packed bitstream | 135100 bytes | `icepack` |

The 19.398 us figure is **calculated from the simulation cycle count and the
routed Fmax**. It is not a board-measured latency. The simulation cycle count
is itself deterministic RTL behavior, not silicon.

For reference, the same 1491 cycles at the 50 MHz constraint would be 29.82 us;
the achieved 76.86 MHz Fmax is what the table reports.

## Block RAM variant

`HDL/core/node_mem_bram.v` is the block-RAM variant of `node_mem`. It keeps the
same ports and the same external timing for a given `CAS`, but uses one
synchronous-read bank per channel with `(* ram_style = "block" *)` so Yosys
infers `SB_RAM40_4K` instead of LUT RAM. The tile selects it with
`MEM_STYLE = 1`; the default `MEM_STYLE = 0` remains the behavioural
`node_mem`, so the existing simulation path is unchanged.

Simulation results for the same 16x8 tile:

| `MEM_STYLE` | `CAS` | Cycles | Result |
| ---: | ---: | ---: | --- |
| 0 (default) | 1 | 1491 | PASS |
| 1 (BRAM) | 1 | 1491 | PASS |
| 0 | 2 | 1523 | PASS |
| 1 | 2 | 1523 | PASS |
| 0 | 0 | 1459 | PASS |
| 1 | 0 | 1459 | PASS |

The small 4x2 smoke configuration is 105 cycles in both styles; the larger
32x16 parameterization is 5859 cycles in both styles. The `pnmt hdl-profiles`
category (default behavioural path) still passes.

The existing `tb_node_mem` interleave oracle was also run against
`node_mem_bram` (through a module alias) at `CHANNELS` 2/4/8 and `CAS` 1/2/5:
9/9 cases bit-exact.

For context, the same Yosys mapping flow with the default behavioural
`MEM_STYLE = 0` maps the current configurable tile to LUT RAM: 6852 cells,
3709 `SB_LUT4`, 2893 `SB_DFF*`, 247 `SB_CARRY`, and 0 `SB_RAM40_4K` (from
`tile_cfg_report.sh`). With the config address and `cfg_op` tied for a
ternary-only baseline, the same flow gives 3600 cells / 2092 `SB_LUT4` / 1258
`SB_DFF*` / 247 `SB_CARRY`. Those LUT-RAM variants were not routed for this
page; they show why the PnR target uses `MEM_STYLE = 1`. The BRAM routed build
reduces the configurable mapped LUT4 count from 3709 to 1433.

## Exact commands

The wrapper is `pnr_ice40.sh` at the repository root. The measured numbers on
this page used an 8 GB address-space cap:

```sh
PNM_SYNTH_MEM_GB=8 ./pnr_ice40.sh
```

It synthesizes with `MEM_STYLE=1`, routes on `--hx8k --package ct256`, packs the
bitstream, and prints the utilization/Fmax/latency summary. Optional
`PNM_SYNTH_MEM_GB=N` caps address space for Yosys and nextpnr; unset means no
cap.

Equivalent raw commands (paths abbreviated; the script fills in the tool
locations and `/tmp/pnm_pnr` output directory):

```sh
env -u LD_LIBRARY_PATH yosys -p '
  read_verilog -I HDL/core \
    implementations/profiles/ternary_matvec_tile.v \
    HDL/core/node.v HDL/core/node_mem.v HDL/core/node_mem_bram.v \
    HDL/core/arith_unit.v HDL/core/bf16_fma.v HDL/core/fma_core.v \
    HDL/clk_gate.v;
  chparam -set MEM_STYLE 1 ternary_matvec_tile;
  hierarchy -top ternary_matvec_tile;
  synth_ice40 -noabc -noabc9 -top ternary_matvec_tile \
    -json /tmp/pnm_pnr/tile_ice40.json;
  stat'

nix shell nixpkgs#nextpnr nixpkgs#icestorm --command \
  nextpnr-ice40 --hx8k --package ct256 \
    --json /tmp/pnm_pnr/tile_ice40.json \
    --pcf implementations/profiles/pnr_ice40.pcf \
    --pcf-allow-unconstrained --freq 50 --timing-allow-fail \
    --asc /tmp/pnm_pnr/tile_ice40.asc \
    --report /tmp/pnm_pnr/tile_ice40.report.json

nix shell nixpkgs#nextpnr nixpkgs#icestorm --command \
  icepack /tmp/pnm_pnr/tile_ice40.asc /tmp/pnm_pnr/tile_ice40.bin
```

`pnr_ice40.pcf` only sets the 50 MHz target for `clk`. It deliberately has no
`set_io` lines: the design is not tied to one HX8K board, so nextpnr is run
with `--pcf-allow-unconstrained` and places every port automatically. Add board
pins to the PCF for a real board.

### BRAM simulation check

```sh
export PATH=/tmp/pnm-bin:/nix/store/7rgq5ypf8s7lv7x7y0j4v6v341wvzx4b-iverilog-13.0/bin:$PATH
iverilog -g2005 -I HDL/core -o /tmp/tb_tile_bram.out \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  -P tb_ternary_matvec_tile.MEM_STYLE=1 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/node_mem_bram.v \
  HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_bram.out
```

Default path (behavioural `node_mem`, no extra sources):

```sh
iverilog -g2005 -I HDL/core -o /tmp/tb_tile_16x8.out \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_16x8.out
```

## Caveats

- **Fmax is a routed estimate, not a measurement.** nextpnr computes it from
  its iCE40 delay model for the routed design. There is no board, no
  oscillator, and no oscilloscope trace behind 76.86 MHz.
- **No pin/bank/IO timing constraints.** All top-level ports are
  auto-placed. The 121 `SB_IO` cells and board-level setup/hold are not
  validated.
- **ABC is unavailable in this environment** (`yosys-abc` exits 127), so the
  synthesis is `synth_ice40 -noabc -noabc9`. The LUT count is a
  pre-optimization mapping count and could change with a working ABC9. The
  place-and-route and Fmax are measured on this exact mapped netlist.
- **One clock domain.** The tile has no CDC or clock-domain crossings; `clk`
  is the only timed domain.
- **The latency is calculated.** 1491 cycles / 76.86395263671875 MHz = 19.398
  us. It assumes one cycle per simulated clock and the routed Fmax, and
  excludes I/O and clock-generation effects. Do not present it as a measured
  end-to-end system latency.
- **The routed build includes the runtime config path.** Its `cfg_op` input and
  the memory-mapped config word are both live, so both ternary and
  binary-presence datapaths remain in the netlist. A tied-op elaboration would
  map smaller; see `README.md` for the mapping deltas.
- **BRAM sizing.** The 16x8 tile stores 2*N*EFF = 256 bytes in `node_mem`.
  Yosys maps it to one 4096-bit `SB_RAM40_4K`. Larger `MEM_DEPTH` values or
  more channels would increase the RAM block count, not the LUT count.
