# VeriFabric

[![verify](https://github.com/im-BowenGu/PNM-Arch/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/im-BowenGu/PNM-Arch/actions/workflows/verify.yml)
[![license: AGPL-3.0-or-later](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue.svg)](LICENSE)

> An efficient, scalable, reprogrammable, reusable compute fabric in Verilog.

> **FORSS is in progress.** The FPGA adaptation of the PNM spatial architecture
> is specified in [docs/forss/](docs/forss/README.md). The measured
> VeriFabric/OpenTile artifact below remains the compute-element evidence; PNM
> remains the background chassis.

VeriFabric is a small, FOSS **soft reconfigurable compute fabric** described
in plain Verilog. It has two related front doors:

- **OpenTile compute overlay** (`implementations/profiles/`) — parameterized
  compute tiles and a local memory/streaming interface, configured in Verilog
  and/or by runtime memory/config images, measured with simulation and an
  iCE40 flow.
- **LUT-level fabric MVP** (`fabric/`) — a small, hand-mapped LUT4+FF soft
  FPGA fabric (2x2 default, 4x4 and 8x4/8x8 scale-ups) with feed-forward input
  routing and a documented sparse/local window mode, a parallel configuration
  bus plus a serial shift-register wrapper, mapped 2-bit/4-bit/8-bit
  ripple-carry adder demos, and a registered-feedback sequential mode that
  maps a 4-bit counter and a 2-bit FSM.

Neither is a general LUT-level FPGA clone or a full Verilog-to-bitstream
toolchain. The OpenTile overlay is the primary compute artifact; the LUT-level
MVP is a separate, deliberately small architecture demo. There is no custom
synthesis/map/PnR/bitgen flow for arbitrary Verilog.
[docs/architecture.md](docs/architecture.md) explains how the two tracks relate
and where the boundaries are.

## Two fabrics at a glance

| | OpenTile compute overlay | LUT-level fabric MVP |
| --- | --- | --- |
| Path | `implementations/profiles/` | `fabric/` |
| What it is | Ternary/binary matvec tile, local memory, 1-4 tile column-parallel array | 2x2 (default), 4x4, 8x4, and 8x8 LUT4+FF tiles with feed-forward input routing; optional sparse/local window mode, linear or geometric; registered-feedback sequential mode over the dense pool |
| Programming | Verilog parameters; runtime `cfg_op` / memory-mapped config image | Generated 144-bit (2x2), 617-bit (4x4), 1238-bit (8x4), or 2431-bit (8x8) config vector (`.vh`/`.hex`/`bitstream.hex`) + `cfg_load`, parallel or serial shift register; fixed image for synthesis; sparse mode keeps 144 bits (2x2) and shrinks 4x4 to 553 bits; geometric radius-2 mode keeps 144 bits (2x2) and 1238 bits (8x4) but grows 4x4 to 617 bits |
| Verification | Self-checking matvec, array, and config-image benches | 32/32 (2x2), 512/512 (4x4), and exhaustive 131072/131072 (8-bit on 8x4/8x8) adder vectors, plus LUT4/FF truth-table/register/reset checks; sparse and geometric images re-check the same vectors; geometric+pipeline re-checks the same vectors at route latency 2/4/8 with pre-latency proofs; registered-feedback counter/FSM check one state per clock (20 counter updates, nine FSM updates) with stall/timeout detection |
| Measured proxy | iCE40 mapping and one routed HX8K point | 10 `SB_LUT4` mapped adder; 216 `SB_LUT4`/148 DFF 2x2 runtime fabric (26.66 MHz routed); 1519 `SB_LUT4`/1250 DFF 4x4 serial fabric at 2771 LC (6.36 MHz routed); sparse/local 4x4 serial is 1175 `SB_LUT4`/1122 DFF at 2299 LC (6.32 MHz routed), sparse 2x2 is unchanged at 511 LC; geometric radius-2 is 217/1267/3807 `SB_LUT4` at 511/2519/6317 LC (27.70/6.39/3.16 MHz routed on 2x2/4x4/8x4, no loops); geometric+pipeline keeps those images and LC, +4/+16/+32 DFF, routed at 96.14/76.27/73.02 MHz with latency 2/4/8; the 8-bit 8x4 scale point maps to 3604 `SB_LUT4`/2508 DFF at 6113 LC (79%, 3.11 MHz routed) and 8x8 maps to 7091 `SB_LUT4`/4926 DFF but is 4339 LC over HX8K; `register_tiles` images leave the runtime routes unchanged (27.91/6.36 MHz); the true `PIPELINE=1` routing pipeline keeps the same image and LC at +4/+16 DFF and routes at 95.62/78.06 MHz with adder latency 2/4; folded fixed images reach 655.31/345.07 MHz only as a separate design point; `REG_FEEDBACK=1` maps a 4-bit counter and 2-bit mod-3 FSM with 612/602-bit images, config-blind runtime rows at 70.44/72.95/69.98 MHz, no loops; Yosys + nextpnr, no ABC |
| Scope | Compute overlay, not a LUT-level FPGA | Small hand-mapped fabric, not a general FPGA toolchain |

See [`fabric/README.md`](fabric/README.md) for the LUT-level architecture,
configuration bit layout, exact commands, measured numbers, and caveats.

## Programming model (honest)

VeriFabric is "programmable" in the overlay sense:

- **Configure in Verilog.** Tile shape and behavior are selected with
  parameters/generics (for example `N`, `EFF`, memory depth/latency, prefetch,
  and the compute-unit selection). A static configuration change is a rebuild
  (resim/resynth) of that configuration.
- **Select an op at runtime.** A tile can also expose a runtime op-select
  input; the ternary matvec tile's `cfg_op` changes the operation on the same
  synthesized image (default ternary; mode 1 binary-presence accumulate). The
  same op can be reprogrammed by writing a reserved config address through the
  host write port, so an op/config image loads like a memory image.
- **Load data / a memory image at runtime.** The tile exposes a host write port
  and local memory; weights / memory contents can be loaded with `$readmemh` in
  simulation or written by a host at runtime. Reloading the memory image
  reprograms the tile's workload **without resynthesizing** the logic.
- **Generate the image from a spec.** `implementations/profiles/gen_tile_config.py`
  turns a small JSON spec (shape, op, weight/activation pattern or explicit
  values) into a `$readmemh`-loadable weight/hidden/config image plus an exact
  expected-result header. `bash tile_program_demo.sh` generates and self-checks
  both supported ops. This is convenience tooling, not a Verilog→bitstream
  compiler.
- **Measured, not magical.** What is proven for a configuration is what the
  checked-in sim/synth/PnR scripts measure (cycles, cell counts, routed Fmax).
  Claims are scoped to those measurements.

The LUT-level MVP uses a different mechanism: a generated parallel configuration
vector loaded with `cfg_load`, or a fixed `localparam` image for synthesis. It
is documented separately and does not change the OpenTile programming model
above.

There is no custom place-and-route/bitstream compiler in this repo. "Bitstream"
below, when used informally, means a memory-image/configuration image loaded
into the fabric's local memory; the FPGA implementation flow uses the normal
open-source FPGA tools (Yosys/nextpnr/icepack).

## What's in this repo now

A separate LUT-level MVP lives in [`fabric/`](fabric/README.md): a hand-mapped
2x2 (default) or 4x4 LUT4+FF fabric with feed-forward input routing, a parallel
configuration bus, a serial shift-register wrapper, and mapped 2-bit/4-bit/8-bit
adders. The default 2x2 runtime fabric places and routes on HX8K with a
26.66 MHz nextpnr estimate and no combinational loops; the 4x4 serial fabric
routes at 2771/7680 LC with a 6.36 MHz estimate, and the legacy fully-connected
crossbar is an explicit experimental mode. A `register_tiles` spec field sets
every tile's registered-output `cfg[16]`, giving latency 2 (2x2) and 4 (4x4).
The serial runtime wrapper is config-blind, so that image maps and routes
identically (27.91/6.36 MHz, no Fmax gain). The true routing pipeline
(`PIPELINE=1`) is elaboration, not configuration: it inserts one register per
tile output, keeps the same packed image and LC/IO/GB footprint, adds 4/16 DFF,
and routes at 95.62/78.06 MHz at adder latency 2/4. The fixed folded `cfg[16]`
pipeline is a separate, much smaller design at 655.31/345.07 MHz, not a
like-for-like speedup. Pipelining trades latency for frequency, and all Fmax
values are nextpnr routed estimates, not board measurements. It is not the
OpenTile compute overlay and is not used by the matvec measurements below.

`SPARSE=1` (`--sparse`, `WINDOW=4`) is a documented simplification for the same
fabric: each tile input selects from external inputs, constants, and only the
previous four tile outputs instead of the full pool. It stays feed-forward by
construction and keeps the checked-in adder maps. The dense default is
unchanged. Sparse pays off only at 4x4: the serial image shrinks from 617 to 553
config bits and from 2771 to 2299 LC, with essentially unchanged routed Fmax
(6.32 versus 6.36 MHz); the 2x2 sparse image is the same 144 bits and 511 LC.
That is an area result, not a speedup, and it is not a commercial switchbox.

The sparse local routing composes with the routing pipeline: `SPARSE=1` +
`PIPELINE=1` keeps the sparse image byte-for-byte, adds only one register per
tile output (+4/+16/+32 DFF), and raises the routed estimate from
26.89/6.32/3.11 MHz (sparse combinational) to **96.14/84.13/81.99 MHz** at
2x2/4x4/8x4. The price is route latency 2/4/8 clock edges, one per tile hop;
the self-checking bench observes the pre-latency state for every nonzero-latency
output, so no combinational bypass is hidden. The combined 8x4 design still fits
HX8K at 6113/7680 LC (79%) with no loops. These are nextpnr routed estimates,
not board or throughput claims; the 8x8 fabric remains a mapping/simulation
scale point that does not fit HX8K.

`GEOMETRIC=1` (default `0`, requires `SPARSE=1`) is a second locality rule on
the same fabric: it keeps strictly earlier tiles inside a Manhattan radius
(`WINDOW=2`) on a snake-mapped grid (row 0 left-to-right, row 1 right-to-left,
...) instead of the linear previous-four window. It keeps the checked-in adder
maps and passes 32/32, 512/512, and 131072/131072 vectors. The 2x2 and 8x4
images keep the sparse width (144 and 1238 bits); 4x4 grows from 553 to 617 bits
because radius 2 has six distinct earlier predecessors. Routed on HX8K: 2x2 at
511 LC / 27.70 MHz, 4x4 at 2519 LC / 6.39 MHz, 8x4 at 6317 LC (82%) / 3.16 MHz,
all with no combinational loops. Versus linear sparse that is equal area on 2x2,
+220 LC on 4x4, and +203 LC on 8x4, with Fmax inside nextpnr's placement spread;
it is a locality experiment, not a speedup or a real placement/channel router.

Geometric local routing also composes with the routing pipeline: `GEOMETRIC=1` +
`PIPELINE=1` keeps the geometric image byte-for-byte (144/617/1238 bits), adds
only one routing register per tile output (+4/+16/+32 DFF, mapping to
217/1267/3807 `SB_LUT4`), and checks the same 32/32, 512/512, and 131072/131072
vectors at route latency 2/4/8. It is a measured composition of two documented
modes, not a new bitstream format or a board/throughput claim.

Registered feedback (`REG_FEEDBACK=1`, default `0`) turns the same dense fabric
into a sequential one: every tile output is registered in a routing tap, the
input pool is driven by the taps, and a tile may select its own or a higher-index
tap. The tile dependency graph may then be cyclic while the combinational route
stays acyclic. It is an elaboration parameter, not a config bit, and reuses the
dense pool, so the packed image width is unchanged. Two hand-mapped designs are
checked cycle by cycle: a 4-bit counter (612-bit image, 20 updates including the
wrap) and a 2-bit mod-3 FSM (602-bit image, nine updates, three full cycles),
one state update per clock after synchronous reset from all-zero taps. nextpnr
reports no loops on the folded and config-blind rows; the config-blind runtime
rows route at **70.44/72.95/69.98 MHz** (617/612/602-bit shapes). This is not a
general FSM compiler, placement, or routing flow, and it makes no board, power,
or throughput claim.

The scaling evidence is an 8-bit ripple-carry adder (17 inputs, 9 outputs,
two LUTs per bit, 16 used tiles laid along the carry chain) mapped on an 8x4
(32-tile, 1238-bit image) and an 8x8 (64-tile, 2431-bit image) sparse fabric.
Both images serial-load and pass an exhaustive `2^17 = 131072`-vector
self-check (1,179,648 output checks) against an integer oracle; the mapped adder
is combinational (latency 0). Yosys maps 8x4 to 3604 `SB_LUT4`/2508 DFF
(6145 cells incl. 33 `$scopeinfo`) and 8x8 to 7091 `SB_LUT4`/4926 DFF (12082
cells incl. 65 `$scopeinfo`). On HX8K the 8x4 row routes at 6113/7680 LC (79%)
with **3.11 MHz** routed and no loops; the 8x8 row is 12019/7680 LC (156%,
4339 over) and nextpnr fails placement. The 8x4 point is the largest new fabric
that fits, and 8x8 is a mapping/simulation scale point only. These are
nextpnr routed estimates for one clock domain, not board or throughput
measurements; the 8-bit design does not use `SB_CARRY`.

The front-door artifact is **OpenTile**, a reusable tile IP in
`implementations/profiles/ternary_matvec_tile.v`. The measured example
configuration is a **ternary matvec** (BitNet b1.58-style): ternary
`{-1,0,+1}` weights × INT8 activations, INT32 accumulation, no multiplier in
the MAC path, weights streamed from local memory over an explicit
request/ready port. It instantiates the existing ternary compute node
(`HDL/core/node.v`, `CU_TYPE=8`) and a local memory model
(`HDL/core/node_mem.v`) behind the node's `wreq_*` streaming interface. A
block-RAM variant (`HDL/core/node_mem_bram.v`, selected with `MEM_STYLE=1`)
keeps the same port contract and cycle count and is the memory used by the
iCE40 place-and-route target.

The tile also carries a runtime `cfg_op` input: `2'b00` (default) is the
ternary matvec, `2'b01` is a binary-presence accumulate (nonzero weight byte
contributes `+1`) on the same synthesized RTL. A self-checking combined test
runs both ops with one weight image and reconfigures `cfg_op` between passes.
The op can also be reprogrammed by writing a config word through the host write
port to a reserved memory-mapped address, so a config image loads like a weight
image and the next pass uses the new op without reset or resynthesis. The routed
PnR row below is measured on this configurable RTL.

The point is a measurable, reproducible tile/configuration — not a claim about
a whole system.

**Measured (this checkout, reproducible):**

| Metric | Result | How measured |
|---|---:|---|
| Functional correctness | PASS, N=4/EFF=2, 16/8, 32/16 | `iverilog -g2005` + `vvp`, self-checking oracle in `implementations/profiles/tb_ternary_matvec_tile.v` |
| 16x8 deterministic latency | 1491 cycles (CAS=1, PREFETCH=8) | same RTL sim; `cycles` counter in the tile |
| 32x16 deterministic latency | 5859 cycles (CAS=1, PREFETCH=8) | same RTL sim, parameter override |
| Ternary compute node (16x8) iCE40 cells | 1625 (948 LUT4, 574 DFF, 101 CARRY) | Yosys 0.51, `synth_ice40 -noabc -noabc9` (SAT `share` skipped), node-only top |
| 16x8 tile mapped + routed (iCE40 HX8K) | 2653 cells / 1433 LUT4 / 926 DFF / 290 CARRY / 1 `SB_RAM40_4K`; 2217/7680 LC (28%) | Yosys `synth_ice40` (`MEM_STYLE=1`) + nextpnr-ice40 0.11.1 + icepack |
| 16x8 routed Fmax | **76.86 MHz** (nextpnr, target 50 MHz, PASS) | `PNM_SYNTH_MEM_GB=8 ./pnr_ice40.sh`; routed timing estimate, not board-measured |
| 16x8 latency at Fmax | **19.398 us** (calculated: 1491 cycles / 76.864 MHz) | simulation cycle count ÷ routed Fmax; not silicon |
| MAC unit: `ternary_acc` vs `bf16_fma` | 266 cells (106 LUT4) vs 2157 (1784 LUT4) | same Yosys/iCE40 flow; same-role MAC datapath comparison (select-add vs BF16 FMA) |
| MAC datapath | select-add (`+a`, `-a`, `0`), no multiplier | RTL: `arith_unit` CU 11 / `ternary_acc` |
| Weight format | 2-bit ternary code in low bits (`01`=+1, `10`=-1, else 0) | RTL contract; testbench checks exact integer oracle |
| Activation / accumulate | INT8 activations, INT32 accumulate | RTL contract |

**Measured ternary-vs-BF16 comparison (Yosys 0.51, iCE40 `synth_ice40 -noabc -noabc9`, `STREAM_WEIGHTS=1`, `PNM_SYNTH_MEM_GB=40`):**

| Scope | Shape | Impl | Cells | SB_LUT4 | SB_DFF* | SB_CARRY | Result |
|---|---|---:|---:|---:|---:|---:|---|
| MAC | — | `ternary_acc` (CU=11, W=8) | 266 | 106 | 98 | 61 | completed |
| MAC | — | `bf16_fma` (CU=0, W=16) | 2157 | 1784 | 87 | 284 | completed |
| node | 4x2 | ternary node (CU=8, W=8) | 793 | 446 | 236 | 109 | completed |
| node | 4x2 | BF16 node (CU=0, W=16) | 17373 | 12747 | 447 | 4176 | completed |
| node | 8x4 | ternary node (CU=8, W=8) | 1096 | 640 | 349 | 105 | completed |
| node | 8x4 | BF16 node (CU=0, W=16) | 17946 | 13099 | 672 | 4172 | completed |

All rows completed under a 40 GB address-space cap; no row is extrapolated.
The node rows are the same `HDL/core/node.v` top with `CU_TYPE` selecting the
engine, so the BF16 node also contains its SwiGLU (tanh GELU) activation and
16-bit FMA path while the ternary node's activation is the identity. That is
the real node-level difference, not a MAC-only ratio.

Yosys's stock `synth_ice40` runs a SAT-based `share` pass that does not finish
within 40 GB on the BF16 node (`std::bad_alloc`). `synth_compare.sh` runs the
same coarse stage with `share` skipped; the ternary cell counts are unchanged
by that skip (verified against the earlier runs), and the BF16 rows complete.
Without ABC, LUT counts are pre-optimisation upper bounds, comparable within
this flow. Reproduce the MAC and 8x4 node rows with one command (Yosys 0.51 on
`PATH`, e.g. `nix develop`):

```bash
PNM_SYNTH_MEM_GB=40 bash synth_compare.sh
```

The 4x2 rows use the same script with the shape overridden:

```bash
N=4 EFF=2 PNM_SYNTH_MEM_GB=40 bash synth_compare.sh
```

These numbers are RTL simulation + Yosys iCE40 mapping. The 76.86 MHz /
19.398 us rows add a real nextpnr-ice40 route of the configurable 16x8 tile; the
Fmax is nextpnr's routed timing estimate for one clock domain, and the latency
is calculated from the simulated cycle count. Everything here is an **iCE40
resource/timing proxy: no ABC, no board, no board-measured power**. It is not a
silicon measurement and not a system-level throughput claim. The full route
log, utilization, and caveats are in
[`implementations/profiles/pnr_ice40.md`](implementations/profiles/pnr_ice40.md).

## Why this is interesting

- **Power/area direction:** ternary weights remove multiplication from the MAC
  and shrink weight storage (2 bits/weight vs 8/16-bit). In the same Yosys
  iCE40 mapping (`noabc-noabc9`), `ternary_acc` is 266 cells / 106 LUT4 vs
  `bf16_fma` 2157 cells / 1784 LUT4; the 16x8 ternary node is 1625 cells / 948
  LUT4. (Mapping is a resource proxy, not measured power.)
- **Deterministic latency:** the tile has no cache, no runtime scheduler, and
  no data-dependent control path in the matvec. The cycle count is fixed by
  shape + memory latency (1491 cycles for 16x8), which is 19.398 us at the
  routed 76.86 MHz — calculated, not board-measured.
- **Near-memory weight streaming:** weights are fetched from local memory over
  `wreq_*` one word at a time (with a small read-ahead FIFO in the tile
  profile), matching the "bring compute next to weights" fabric story.
- **Honest scope:** the artifact is one tile configuration. It proves the
  ternary select-add path, a runtime-selected binary-presence op, local-memory
  streaming, and parameterized sizing; it does not prove a full accelerator,
  model accuracy, a true INT8 multiplier mode, or end-to-end serving.

## Scaling: column-parallel tile array (measured)

`implementations/profiles/open_tile_array.v` composes `TILES` OpenTile
instances behind one broadcast `start`/hidden stream, a per-tile host write
port, and a result mux. It is a **column-parallel array, not a NoC**: there is
no inter-tile routing or shared memory, and the gate weights are duplicated in
each tile. Both are stated in the file and the profiles README.

Measured iCE40 mapping (`PNM_SYNTH_MEM_GB=8 bash tile_array_report.sh`, Yosys
0.51 `synth_ice40 -noabc -noabc9`, `MEM_STYLE=1`):

| Shape | TILES | Cells | SB_LUT4 | SB_DFF* | SB_RAM40_4K |
|---|---:|---:|---:|---:|---:|
| 16x8 | 1 | 2438 | 1283 | 864 | 1 |
| 16x8 | 2 | 4704 | 2476 | 1679 | 2 |
| 8x4 | 1 | 2008 | 1045 | 668 | 1 |
| 8x4 | 2 | 3871 | 2026 | 1289 | 2 |
| 8x4 | 4 | 7609 | 4000 | 2531 | 4 |

A 2-tile 16x8 design also routes on HX8K (`PNM_SYNTH_MEM_GB=8 bash
pnr_array_ice40.sh`): 4704 mapped cells, 3881/7680 logic cells (50%), 2/32
RAM, **71.55 MHz** routed Fmax, and the same 1491 cycles → **20.838 us**
(calculated), not board-measured. These are resource/timing proxies, not a
scaling law or a system throughput claim.

## The OpenTile example in 30 seconds

```text
host write port ──> node_mem (local) ──> wreq_* ──> node (CU_TYPE=8, ternary)
hidden stream  ───────────────────────────────────> node
node out/debug <────────────────────────────────── tile ports
```

- `implementations/profiles/ternary_matvec_tile.v` — synthesizable top (node +
  local memory + read-ahead FIFO + cycle counter). The "OpenTile: ternary
  matvec" example configuration.
- `implementations/profiles/tb_ternary_matvec_tile.v` — self-checking testbench
  with an exact integer oracle; parameterized for larger shapes.
- `implementations/profiles/README.md` — memory map, handshake, commands.
- `implementations/profiles/pnr_ice40.md` — measured HX8K utilization/Fmax and
  the place-and-route caveats.

Run it:

```bash
# self-checking RTL sim (16x8)
iverilog -g2005 -I HDL/core -o /tmp/tb_tile.vvp \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile.vvp

# iCE40 resource estimate (Yosys 0.51)
bash synth_tile.sh

# measured ternary-vs-BF16 comparison (MAC units + 8x4 node, capped)
PNM_SYNTH_MEM_GB=40 bash synth_compare.sh

# one-command measured report (sim + iCE40 map)
bash tile_report.sh

# spec -> memory image -> self-checking sim (both ops)
bash tile_program_demo.sh

# iCE40 HX8K place-and-route: utilization, Fmax, derived latency
./pnr_ice40.sh

# through the project test runner
cd sim && go run ./cmd/pnmt hdl-profiles
```

## Background / motivation: the larger PNM chassis

This tile is extracted from a larger "Breaking the HBM wall" architecture study
in the same repo: a 512-node / 64 TB distributed spatial PNM chassis built
around commodity LPDDR6, deterministic wormhole routing, and a hardware
doorbell. That larger design is useful context and motivation (including
BitNet/AI-style workloads as a motivating class), but its system-level numbers
are **projections** unless labelled otherwise, and are kept in the paper/docs —
not presented as measured VeriFabric tile results. The datapath shipped here is
one FMA per node, so single-stream serving is compute-bound at ~0.2 tokens/s;
the 197 TFLOPS FP64 figure describes the specified 192-MAC node, not the
instantiated one.

| Background chassis figure | Value (projection unless noted) |
|---|---|
| Reference shape | 512 nodes (8 layers × 8×8), 64 TB |
| Node-local DRAM bandwidth | ~262 TB/s aggregate (512 × ~512 GB/s), not fabric bandwidth |
| Fabric bandwidth | ~2 TB/s per direction across the spine |
| Compute | 197 TFLOPS FP64 as specified; 1.024 TFLOPS as instantiated (one FMA per node) |
| Serving | ~0.2 tokens/s single stream, compute-bound; the fabric ceiling is ~8.4e5 tokens/s |
| Chassis power (fully active) | ~9.9 kW (~19 W per node); ~52% DRAM refresh floor (~93% at idle) |
| Gate | Hardware doorbell (1-cycle in testbench) |
| Status | Architecture/spec + RTL co-sim + Go/C harness; no silicon |

The paper and full architecture are in [`paper/`](paper/) and
[`docs/pnm.md`](docs/pnm.md).

## Repository layout

```
implementations/profiles/  OpenTile example config (ternary matvec) + testbench (front door)
HDL/                      Verilog-2005 RTL: compute node, node_mem, fabric,
                          gating ASIC, host bridge, memory models, testbenches
sim/                      Go co-simulation harness (stdlib only): model compiler,
                          inference client, source-language front ends, benchmarks
fw/                       C firmware: host-side dispatch, the plan codec
pcb/                      LibrePCB board designs
paper/                    manuscript / build pipeline / arXiv bundle (background)
docs/pnm.md               detailed architecture/harness documentation
```

## Build and run

Requires [Nix](https://nixos.org) with flake support.

```bash
nix develop                                    # iverilog, go, yosys, pdflatex, pandoc
cd sim && go run ./cmd/pnmt                    # the whole test suite
cd sim && go run ./cmd/pnmt hdl-profiles       # OpenTile profile only
bash synth_tile.sh                             # iCE40 resource estimate
./pnr_ice40.sh                                 # iCE40 HX8K route + Fmax
bash reproduce.sh                              # every step, end to end
python3 paper/build.py                         # the paper (docx, pdf, arXiv bundle)
```

Real checkpoint weights are optional: `./download_model.sh` fetches the gated
Gemma-4-26B-A4B checkpoint, and `reproduce.sh --real-weights` runs the
real-slice checks. Nothing in the default suite needs it.

## Verify / reproduce

`make verify` runs the fast evidence matrix: `reproduce.sh --self-check`, both
generator unit-test suites, the OpenTile profile simulations, and the fast
fabric/tile demos. It writes `reports/report.json` and `reports/report.md` and
fails when any required check fails. `make report` is an alias.

```bash
make verify          # fast: simulation + unit tests + demos (a few minutes)
make verify-fabric   # fast + cheap Yosys config mapping (CI target)
make verify-full     # also full Yosys mapping and nextpnr/icepack PnR
make clean           # remove reports/
```

`make verify-fabric` adds the `tile_cfg_report.sh` mapping delta under the 8 GiB
cap but still needs no place-and-route. `make verify-full` sets
`PNM_SYNTH_MEM_GB=8` and needs `yosys`, `nextpnr-ice40`, and `icepack`; the PnR
scripts fall back to `nix shell nixpkgs#nextpnr nixpkgs#icestorm` when the
latter two are not on `PATH`. CI builds `.#verify-fabric` in
[.github/workflows/verify.yml](.github/workflows/verify.yml), which runs `make
verify-fabric`, and uploads the report artifact.

Each report row records the exact command, working directory, exit status,
duration, parsed metrics, and a short raw-output tail on failure. Metrics are
labelled `simulation`, `yosys-mapping`, `nextpnr-route`, or `calculated`; the
report's "claims / not claimed" section states the boundary. In particular, no
Fmax was measured on a board, Yosys rows are pre-place-and-route proxies without
ABC, nextpnr values are routed estimates for one clock domain, and latency is
calculated from simulated cycles and routed Fmax.

## Documentation

| | |
|---|---|
| [docs/forss/](docs/forss/README.md) | FORSS: free, open, reprogrammable, scalable supercomputing on FPGA nodes (specification) |
| [implementations/profiles/README.md](implementations/profiles/README.md) | OpenTile profile: memory map, handshake, verification commands |
| [implementations/profiles/pnr_ice40.md](implementations/profiles/pnr_ice40.md) | Measured iCE40 HX8K route: utilization, Fmax, derived latency |
| [docs/architecture.md](docs/architecture.md) | How the OpenTile overlay and the LUT-level fabric fit together, and what is not claimed |
| [docs/board-hx8k.md](docs/board-hx8k.md) | Bringing a routed image to a physical HX8K board (procedure only; no board measurement) |
| [docs/roadmap.md](docs/roadmap.md) | Phased roadmap: milestones, proof, allowed claims |
| [scripts/verifabric_report.py](scripts/verifabric_report.py) | Verification matrix; writes `reports/report.json` and `reports/report.md` |
| [docs/results.md](docs/results.md) | Committed snapshot of the full verification matrix |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Toolchain, checks, claims policy, and license scope for contributors |
| [docs/pnm.md](docs/pnm.md) | background chassis documentation: architecture study, RTL, harness, boards, real weights |
| [paper/submission/arxiv/](paper/submission/arxiv/) | paper abstract + self-contained arXiv source (background chassis) |

## License

Three-way split, see [LICENSE](LICENSE):

| Scope | License |
|-------|---------|
| `paper/` (manuscript, build pipeline, submission) | CC BY-SA 4.0 |
| `HDL/`, `pcb/` (Verilog RTL, PCB designs) | CERN-OHL-S v2 |
| Everything else (`sim/`, `fw/`, `docs/`, toolchains) | AGPL-3.0-or-later |
