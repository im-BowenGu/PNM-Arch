# 0002 - Link budget

Status: accepted for the FORSS adaptation.

## Decision

The FORSS spine is sized from the **measured service rate of the FPGA node**
and the compiler's cross-layer traffic fraction, not from PNM's 2 TB/s figure.

The topology stays the same: a single spine, dimension-order intra-board
routing, coordinate arithmetic, and exactly one legal route between any pair of
nodes. What changes is the arithmetic that provisions it.

## Why

PNM's spine is sized for 512 ASIC nodes with ~512 GB/s of node-local memory
bandwidth. An FPGA node has roughly one-tenth to one-twentieth of that
bandwidth. Sizing the FORSS spine to PNM's number would over-provision the most
expensive part of the machine and hide the actual trade.

Sizing to the node's service rate keeps the machine balanced and turns the
reduced bisection into a published result rather than an apology.

## The sizing rule

The PNM sizing rule is reused unchanged:

```
R = B / (alpha x S)
```

where:

- `R` is the sustained cross-layer round-trip rate (round trips/s);
- `B` is the spine bandwidth per direction (bytes/s);
- `alpha` is the cross-layer traffic fraction, a compile-time constant derived
  from placement;
- `S` is the bytes moved per cross-layer round trip.

The PNM values are `S = 11,264 B` (the hidden state out and the
result back at the reference width) and a spine of roughly 128 x 16 GB/s, about
2 TB/s per direction. That yields about `2.0e8` round trips/s at `alpha = 7/8`
and more than `5e8` at `alpha = 1/4`.

For FORSS, `B` is the output, not the input:

```
B = alpha x S x R
```

The procedure is:

1. **Measure the node.** Record `b_node` (GB/s) and the compute service rate
   for the benchmark personality. Both are `measured` at the gate.
2. **Choose the benchmark's `S`.** Use the workload's actual cross-layer
   payload. Keep PNM's `11,264 B` only as a reference point, not as a default.
3. **Compute `alpha`.** Report both the naive placement and the placed
   schedule; the compiler owns the second number.
4. **Bound `R`.** `R` is the lesser of the aggregate dispatch rate and the
   aggregate compute service rate. A spine faster than the nodes can consume is
   wasted hardware.
5. **Provision `B`.** Add a stated headroom, round up to the link granularity,
   and record the link count, per-link rate, and bisection.
6. **Validate with a trace.** At 16 and 64 nodes, compare predicted latency and
   throughput against a measured trace. A model that does not match the trace
   is corrected before it is published.

## Topology and link classes

- **Intra-board:** dimension-order X then Y, using board-local parallel/LVDS
  links or the low-Gb/s SerDes class. No spine entry for local traffic.
- **Inter-board:** one spine attachment per board tier, with the spine carrying
  only cross-layer traffic.
- **One legal route:** source-routed coordinate comparison, no search, no
  adaptive routing, no congestion sensing.
- **External PHY tier:** a future option for a high-bandwidth spine, not a
  baseline requirement. It adds cost, power, and board complexity before the
  first article has measured anything.

## What must be published

At each gate, the link-budget artifact contains:

| Field | Meaning |
| --- | --- |
| `b_node` | Measured node memory bandwidth |
| `p_node` | Measured compute service rate for the benchmark |
| `S` | Bytes per cross-layer round trip for the benchmark |
| `alpha` | Naive and placed cross-layer fractions |
| `R` | Required round-trip rate |
| `B` | Provisioned spine bandwidth per direction |
| `links` | Link count, per-link rate, and encoding |
| `bisection` | Measured or derived bisection |
| `predicted_vs_trace` | Latency and throughput error at the validation gate |

Every field carries a label. `predicted_vs_trace` is the one that decides
whether the model is trustworthy.

## Non-claims

- No PNM bandwidth parity.
- No claim that the spine is cheap or free; it is the dominant board-level
  cost at chassis scale.
- No published `R` before the node service rate is measured.
- No comparison of a FORSS link rate to a PNM link rate without stating the
  topology and the traffic fraction.

## Open items

- The first article's board-local link technology: parallel/LVDS or low-rate source-synchronous links for Gate 1/2; defer high-rate SerDes/gearbox complexity until the shell and BMS work.
- The class M device's usable SerDes count and line rate (must be derived from the selected device and measured service rate before sizing the spine).
- Whether the first spine tier is a passive board or an FPGA repeater.
