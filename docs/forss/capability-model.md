# FORSS capability model

This document defines what FORSS is supposed to deliver, how it is measured,
and what the numbers mean. It is a sizing model, not a results page.

## Four axes

| Axis | Question | Primary metrics | Secondary metrics |
| --- | --- | --- | --- |
| Capacity | How much memory and compute per node, board, chassis? | GB, GB/s, GOPS/TOPS per precision | bytes per MAC/s, memory per node |
| Flexibility | How many functions can a node take, and at what cost? | personalities, swap time, concurrent mix | resource utilization, fragmentation |
| Scalability | What stays linear from 1 to 512? | strong/weak efficiency, spine bisection | boot time, compile time, power |
| Reusability | What carries across workloads, tiers, and generations? | workloads per personality, tiers per architecture | reused PNM assets, qualification suite coverage |

A design that improves one axis at the cost of another is not automatically
better. The model makes the trade explicit.

## Node classes

The node contract is fixed; the silicon class is a deployment choice. The
numbers below are `target` values for the first article and its neighbors. They
are peak DSP-based estimates before memory constraints, and they will be
replaced by `measured` values at each gate.

| Class | Device class | Logic cells (LUT/FF) | DSP | BRAM | Memory/node (target) | Node memory BW (target) | Link budget (target) | INT8 peak/node (target) | Power/node (target) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S | ECP5-85F | 84k LUT4 cells | 156 | 3.7 Mb | 8 GB | ~12.8 GB/s (1x DDR3L-1600 x64) | 4 x low-Gb/s, board-local; spine sized per 0002 | ~60 GOPS | ~8 W |
| M | Artix-7 200T | 215k logic cells (134.6k 6-LUT) | 740 | 13 Mb | >=64 GB (custom carrier); COTS bring-up may be smaller | ~25 GB/s (2x DDR3L-1600 x64, target) | link count/rate sized from measured service rate (0002) | ~200-370 GOPS | ~15-20 W |
| L | Kintex-7 410T / UltraScale+ class | 400k+ logic cells | 1540+ | 28 Mb+ | >=64 GB | ~25-100 GB/s (memory-technology dependent) | device-defined, sized per 0002 | ~0.5-3 TOPS | ~25-40 W |

Class S and M assume commodity DDR3/DDR3L memory. Class L spans DDR3
(Kintex-7) through hard LPDDR4/DDR4/HBM (UltraScale+/Versal); the memory
technology is part of the class L manifest, not the architecture.

The "Memory/node" column is a target, not a COTS board guarantee. The first
class M bring-up board may ship less memory; a class M capacity article targets
64 GB or more per node on a custom carrier. Any measured bring-up records the
actual populated memory in its manifest.

Assumptions:

- `INT8 peak/node = DSP count x clock x 2`, at 200/250/300 MHz for S/M/L.
- Memory bandwidth assumes one or two commodity channels per node, not the
  384-bit LPDDR6 interface of the PNM node.
- Power is a board-level operating target including memory and links, not a
  silicon measurement.
- Class L is device-defined because vendor-flow parts differ widely; it is a
  capacity tier, not a single part number.

## 512-node envelope

`N = 512`. Capacity and bandwidth scale by replication. Compute scales by
personality and is bounded by power.

| Class | Capacity (target) | Aggregate BW (target) | INT8 peak (target) | Chassis power (target) |
| --- | --- | --- | --- | --- |
| S | 4 TB | ~6.5 TB/s | ~30 TOPS | ~4-6 kW |
| M | >=32 TB (64 GB/node) | ~13 TB/s | ~100-190 TOPS | ~8-12 kW |
| L | 32-64 TB (64-128 GB/node) | ~13-51 TB/s | ~0.25-1.5 POPS | ~13-20 kW |

Every entry in this table is `target`. The class M row assumes the 64 GB/node
capacity target; a bring-up article with smaller populated memory is recorded
as measured, not substituted into this target row. The first measured row
replaces the corresponding target row; the others remain labeled.

## Relationship to PNM

PNM: 512 nodes, 64 TB, ~262 TB/s node-local aggregate, 197 TFLOPS FP64 as
specified, 1.024 TFLOPS as instantiated, ~19 W/node, ~9.9 kW chassis.

| Property | PNM chassis | FORSS class L (target) | FORSS class M (target) |
| --- | --- | --- | --- |
| Capacity | 64 TB | 32-64 TB | >=32 TB (64 GB/node) |
| Node bandwidth | ~512 GB/s | ~25-100 GB/s | ~25 GB/s |
| Chassis bandwidth | ~262 TB/s | ~13-51 TB/s | ~13 TB/s |
| Compute basis | FP64 MAC ASIC | FPGA DSP / soft logic | FPGA DSP / soft logic |
| Power | ~9.9 kW | ~13-20 kW | ~8-12 kW |

The comparison is structural, not a benchmark. FORSS trades bandwidth density
for reprogrammability and commodity silicon. It does not claim bandwidth
parity, and it does not compare INT8 peak with FP64 peak.

The practical consequence: FORSS is a **capacity-first, residency-oriented
machine**. Workloads whose resident set fits the chassis and whose arithmetic
intensity is low are the natural fit. Workloads that need PNM's per-node
bandwidth are not.

## Workload fit

Arithmetic intensity `AI = operations / bytes moved`. A node is
bandwidth-bound when the workload's required AI exceeds `P/B`.

| Workload class | Typical AI | FORSS fit |
| --- | --- | --- |
| MoE decode, batch 1 | ~2 FLOP/byte | Capacity-bound; fits if weights are resident |
| FP64 stencil | ~0.3-0.5 FLOP/byte | Bandwidth-bound; class L or tiled locality |
| Dense GEMM | high, tile-dependent | Compute-bound; personality and tiling decide |
| Ternary / low-bit matvec | low | Table-lookup personality; capacity-oriented |
| KV / activation movement | ~0 | Memory mover; link-bound |

These are workload properties, not FORSS results. Each fit claim must be
replaced by a measured run at a gate.

## Flexibility

Flexibility is a first-class capability, not a slogan. It is measured on four
dimensions:

1. **Personality count** - how many distinct bitstreams a node class supports.
   Initial target: five (MAC array, table-lookup datapath, LUT fabric, stencil
   engine, memory mover).
2. **Swap cost** - quiesce, drain, load, verify, and resume time; lost cycles;
   power delta. Full-device only; see
   [decisions/0003-reconfiguration.md](decisions/0003-reconfiguration.md).
3. **Heterogeneity** - how many different personalities can run concurrently
   across the chassis, and how the compiler places them. First-article target:
   at least two concurrent personalities.
4. **Utilization** - fraction of the limiting resource used by each
   personality. Target: at least 50% of the limiting resource for the primary
   personality at its gate. A personality that uses 10% of the device is a
   control-plane tool, not a compute result.

A useful composite is **useful work per device-hour**:

```
W = (workload_throughput x active_fraction) / (power x (1 + swap_overhead))
```

It rewards both utilization and cheap reconfiguration. It is `derived` only
when all inputs are `measured`.

## Scalability

| Resource | Scaling law | What can break it |
| --- | --- | --- |
| Capacity | `C = N x c_node` | Memory population per board |
| Bandwidth | `B = N x b_node` | Memory controllers, link lanes |
| Compute | `P = N x p_node(personality)` | Power and thermal budget |
| Fabric | Spine sized from `R = B / (alpha x S)` | Bisection, link count |
| Management | Hierarchical: board -> chassis -> optional root | Boot and telemetry fan-in |
| Compiler | Deterministic, bounded | Placement and schedule time |

Definitions:

- **Strong scaling efficiency** for a fixed problem: `E_s(N) = T(1) / (N x T(N))`.
- **Weak scaling efficiency** for a problem that grows with `N`:
  `E_w(N) = T(1) / T(N)`.
- **Capacity efficiency**: delivered `GB` and `GB/s` per watt at each gate.

A scaling claim requires both a measured `T(1)` and a measured `T(N)` at the
same problem size, with the benchmark and inputs stored as artifacts.

## Reusability

Reusability is a matrix, not a narrative. The target matrix is
`personality x tier x workload`, with a pass/fail and a measured cost per cell.

| Reuse kind | What is reused | Evidence |
| --- | --- | --- |
| Node | One board runs any personality | bitstream load and qualification pass |
| Tier | BMS, fabric, compiler, manifests | same protocol and IR on S/M/L |
| Software | PNM wire format, routing, AOT compiler, co-simulation | cross-version conformance test |
| Evidence | VeriFabric exhaustive checks as the qualification suite | personality passes the same contract |

A personality is **supported** on a tier only when it passes the qualification
suite and its manifest declares the measured resource and swap costs. Passing
on one tier says nothing about another until the matrix cell is filled.

## What this model does not do

- It does not predict benchmark results.
- It does not convert peak DSP counts into application throughput.
- It does not assume the fabric keeps up; the spine is sized and measured.
- It does not treat vendor-flow tiers as fully open; openness is a tier
  property.
- It does not replace the gate in
  [measurement-ladder.md](measurement-ladder.md). A target becomes a result
  only when the gate produces an artifact.
