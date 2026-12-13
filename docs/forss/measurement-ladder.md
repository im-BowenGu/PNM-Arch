# FORSS measurement ladder

The 512-node reference is the design point. The ladder is how the claim is
earned. Each gate has a build, a measurement set, a pass criterion, and a
stored artifact. A gate that fails is published as a failure; it does not
advance.

## Labeling

Every result carries one label from
[README.md](README.md#labeling-rule): `measured`, `derived`, `target`, or
`projected`. A result section may contain only `measured` and `derived` values.

## Gate 0 - specification

| Item | Requirement |
| --- | --- |
| Build | This directory: charter, capability model, four decisions, ladder |
| Measure | Nothing hardware; internal consistency and cross-references |
| Pass | All documents agree on names, tiers, lifecycle, and labels |
| Artifact | The FORSS document set, committed as one change |
| Claim allowed | "The architecture is specified." Nothing more. |

## Gate 1 - one node

| Item | Requirement |
| --- | --- |
| Build | One class M node, fixed shell, management link, one personality |
| Measure | Identify, bitstream load, verify, activate, reset; memory bandwidth; idle and active power; one functional workload |
| Pass | BMS completes the lifecycle; the personality produces a known-correct result; power and bandwidth are recorded with a meter and a command |
| Artifact | Node manifest, bitstream hash, BMS transcript, measurement log |
| Claim allowed | "One node runs one personality under BMS control." |

The first personality should be the simplest one that exercises the fabric and
memory ports. The VeriFabric LUT fabric or the OpenTile matvec tile are
candidates; neither is a system-level performance claim.

## Gate 2 - four nodes

| Item | Requirement |
| --- | --- |
| Build | Four nodes on one board or bench, one management controller, real links |
| Measure | Ping-pong latency, link bandwidth, bit-exact flit delivery, replay determinism, a 4-node collective or halo exchange |
| Pass | Byte-exact delivery; measured latency matches the closed-form model within a stated tolerance; replay is bit-identical across N runs |
| Artifact | Link trace, replay hashes, latency table, topology diagram |
| Claim allowed | "The fabric is deterministic at four nodes." |

This is the first gate that tests the fabric rather than a single node. It is
also the first place the link budget in
[decisions/0002-link-budget.md](decisions/0002-link-budget.md) is checked
against a trace.

## Gate 3 - sixteen nodes

| Item | Requirement |
| --- | --- |
| Build | Sixteen nodes, board-level BMS, route programming, two personalities |
| Measure | Boot and discovery time, route load time, one real workload end to end, one personality swap while the other nodes run, swap cost and repeatability |
| Pass | The workload completes with a correct result; the swap meets its schedule window; the swap cost is measured, not estimated; the other nodes continue |
| Artifact | Workload trace, swap timeline, power trace, compiler placement map |
| Claim allowed | "Two personalities run concurrently, and one node can be reprogrammed without stopping the others." |

This is the gate that justifies the FORSS thesis. If the swap cannot be
scheduled and measured here, the architecture's central claim is not
supported.

## Gate 4 - sixty-four nodes

| Item | Requirement |
| --- | --- |
| Build | One full board plus a spine attachment |
| Measure | Spine bisection, cross-layer latency, strong and weak scaling on a fixed benchmark, boot time, compiler placement time, chassis power |
| Pass | Bisection matches the sized value within a stated tolerance; scaling efficiency is reported with both `T(1)` and `T(64)`; compiler time is bounded and recorded |
| Artifact | Bisection measurement, scaling table, compiler timing, power log |
| Claim allowed | "One board scales with a measured spine, and the compiler places 64 nodes deterministically." |

No 512-node claim is allowed before this gate. A 64-node result is not a
512-node projection.

## Gate 5 - 512 nodes

| Item | Requirement |
| --- | --- |
| Build | Eight boards, full spine, chassis BMS |
| Measure | Capacity, aggregate bandwidth, compute per personality, power, boot time, swapping at chassis scale, strong and weak scaling, fault injection and recovery |
| Pass | Every value in the capability envelope that is claimed is `measured`; failures are published; the scaling table includes the points that did not scale |
| Artifact | Full chassis report, per-gate artifacts, reproducibility instructions |
| Claim allowed | "The 512-node reference has a measured envelope." |

The output is an envelope with measured rows, not a single hero number.

## Benchmark set

| Benchmark | What it measures | Gate |
| --- | --- | --- |
| Memory triad | Per-node copy/scale/add bandwidth | 1 |
| Ping-pong | Link latency and bandwidth | 2 |
| Halo exchange | Deterministic fabric under a stencil pattern | 2, 3 |
| Dense GEMM | Compute per personality, INT8 and BF16 | 3, 4 |
| MoE dispatch trace | Capacity-bound expert movement | 3, 4 |
| Ternary matvec | Table-lookup personality | 3 |
| Swap microbenchmark | Quiesce, load, verify, resume, repeatability | 3, 5 |
| Fault injection | Rollback and degraded operation | 3, 5 |

Each benchmark stores its inputs, its command line, and its output artifact.
A benchmark without a stored artifact is an anecdote.

## Failure handling

- A failed gate is recorded with its failure mode, not omitted.
- A fit failure, a link that does not train, or a swap that misses its window
  is a result.
- The ladder stops at the failed gate; later gates are not claimed.
- A target that is not met is relabeled, not quietly removed.

## Non-claims

- No 512-node claim before Gate 4 passes.
- No application throughput derived from peak DSP counts.
- No power claim without a meter and a recorded trace.
- No scaling claim without both `T(1)` and `T(N)` at the same problem size.
- No comparison to PNM that mixes precision bases or measurement types.
- No claim that a class L result applies to class M or S.
