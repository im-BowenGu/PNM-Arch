# VeriFabric architecture

This page explains how the pieces fit together and where the boundaries are.
For measured numbers and per-phase evidence, see
[roadmap.md](roadmap.md); for the generated check matrix, see
`reports/report.md` after `make verify`.

## One umbrella, two measured tracks, one adaptation

VeriFabric is a soft reconfigurable compute fabric written in plain Verilog.
It currently has two separately measured tracks that share a repository and a
programming philosophy, but not yet a single toolchain:

| Track | Location | What it is | What it demonstrates |
| --- | --- | --- | --- |
| **OpenTile compute overlay** | `implementations/profiles/` | Parameterized compute tiles with a local memory/streaming interface, configured by ports or by a memory image | A concrete matrix-vector tile and a column-parallel array, with a measured iCE40 flow |
| **LUT-level fabric** | `fabric/` | A small LUT4+FF array with a configuration bus, a serial loader, and a JSON-netlist-to-image generator | A programmable substrate: adders, a counter, and an FSM mapped into a soft fabric |

The OpenTile overlay is the primary compute artifact. The LUT-level fabric is
the programmable-substrate demonstration: it shows the mechanism (LUTs,
routing, configuration, timing) at a small, inspectable scale.

They are **not** two views of one bitstream. Nothing in this repository maps an
OpenTile design onto the LUT fabric, and nothing maps arbitrary Verilog to
either one.

## The FORSS adaptation

[FORSS](forss/README.md) is a separate system-level specification: it adapts
the PNM spatial chassis from fixed-function MAC ASICs to FPGA nodes whose
personalities are scheduled and measured. FORSS does not change the measured
VeriFabric tracks above, and none of its numbers are VeriFabric results. It
reuses the fabric wire format, coordinate routing, ahead-of-time compiler, and
co-simulation harness; the OpenTile and LUT-fabric artifacts are its
compute-element evidence.

## Layers

```
        host / memory images / config writes
                        |
              +---------+---------+
              |  OpenTile overlay |   compute tiles, local memory, streaming
              +---------+---------+
                        |
              +---------+---------+
              |  LUT-level fabric |   LUT4 + FF, local input routing, config
              +---------+---------+
                        |
                 iCE40 HX8K flow    Yosys mapping, nextpnr route, icepack
```

The vertical arrows are conceptual. The two tracks are synthesized and
measured separately; the overlay is not placed onto the LUT fabric.

## Configuration and state

The two tracks have different configuration models, and the difference is
intentional:

- **OpenTile** keeps its operating mode in a register (`cfg_op`) and can also
  take a reserved config word through the host write port at `CFG_ADDR`
  (all-ones address). A memory image can therefore reprogram the operation
  after reset. Mode precedence is: valid memory-image config, then `cfg_op`,
  then the default ternary mode.
- **LUT-level fabric** stores a routing and LUT-truth-table image. The image is
  loaded either over a parallel config bus or through a serial shift register.
  The generator turns a JSON netlist into the packed config vector, a `.hex`
  image, and an LSB-first bitstream.

Neither format is a vendor bitstream. The fabric image configures this
repository's RTL; the iCE40 `.bin` produced by the place-and-route flow
configures the HX8K device.

## Timing model

Three timing concepts appear in the fabric track, and they are not
interchangeable:

- **Combinational latency** is reported by the generator for feed-forward
  designs. It counts tile hops from mapped input to mapped output.
- **Routing-pipeline latency** (`PIPELINE=1`) inserts a register on every tile
  output used as a routing tap. It raises the routed Fmax and adds one clock
  per hop (2/4/8 cycles on the 2x2/4x4/8x4 adders). Geometric local routing
  composes with it: `GEOMETRIC=1` and `PIPELINE=1` are both measured modes, and
  the combined mode reuses the geometric configuration image.
- **Sequential state** (`REG_FEEDBACK=1`) registers every tile output and lets a
  tile read any tap, including its own. A design is then a state machine that
  updates one state per clock; there is no finite feed-forward latency to
  report.

Routed Fmax values are **nextpnr estimates for one clock domain**, not board
measurements. Derived microsecond figures multiply a simulated cycle count by
that estimate and are labelled `calculated` in the report.

## Programming model, honestly

- The LUT fabric is **hand-mapped**. `fabric/gen_fabric_config.py` packs a JSON
  netlist into the config image; it does not place or route. The adder,
  counter, and FSM structures are written in the spec files on purpose.
- The locality rule is a **linear index window** by default, with an optional
  **Manhattan window** on a snake-mapped grid that additionally requires the
  source tile to be strictly earlier (which keeps the routing graph a DAG). It
  is not a switchbox, channel router, or commercial FPGA routing architecture.
- The OpenTile profiles are RTL parameterizations, not a compiler. Changing
  `N`, `EFF`, `TILES`, or `MEM_STYLE` re-elaborates the same RTL.
- There is no general Verilog-to-bitstream flow, no vendor toolchain
  compatibility claim, and no claim that the LUT fabric is an FPGA clone.

## The AI example

The ternary/binary-presence matrix-vector tile is one example workload. It
exists because a quantized neural-network tile is a realistic way to exercise
the overlay: streamed weights, a hidden vector, a local accumulator, and a
mode change at runtime.

It is an **example**, not a benchmark claim. This repository does not claim
model accuracy, tokens per second, system throughput, TOPS, board power, or
silicon results. The AI/chassis material under `paper/` and `docs/pnm.md` is
background and projection, not measured VeriFabric evidence.

## What is measured, and how it is labelled

Every metric in the generated report carries one of these labels:

| Label | Source |
| --- | --- |
| `simulation` | RTL simulation with Icarus Verilog |
| `yosys-mapping` | Yosys iCE40 mapping proxy (no ABC, no place-and-route) |
| `nextpnr-route` | nextpnr-ice40 routed estimate for one clock domain |
| `calculated` | Arithmetic derived from a simulated count and a routed estimate |

`make verify` runs the simulation and unit-test matrix. `make verify-full`
adds synthesis and place-and-route under an 8 GiB cap. The report is the
single place where a published figure can be traced to the command that
produced it.

## Non-claims

VeriFabric does **not** claim:

- silicon, board, power, thermal, or system-throughput measurement;
- a general LUT-level FPGA clone, vendor bitstream format, or commercial
  switchbox parity;
- INT8xINT8 arithmetic for the binary-presence op (it accumulates presence, not
  products);
- an end-to-end compiler from Verilog or a neural-network graph to a fabric
  image;
- that the AI material is measured hardware performance.

Those boundaries are deliberate. The artifact is a small, reproducible,
Verilog-first fabric with measured simulation and iCE40 estimates. To move a
routed image to hardware, see [board-hx8k.md](board-hx8k.md); that procedure is
not a measurement result.
