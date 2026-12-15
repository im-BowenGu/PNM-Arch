# FORSS

**FORSS: A Free, Open, Reprogrammable, Scalable Supercomputing Architecture**

Status: draft architecture specification. This directory defines FORSS, the
FPGA adaptation of the PNM spatial architecture. It does not yet contain RTL,
board files, or measured FORSS results. Every number marked `target` is a
sizing goal, not a result.

## What FORSS is

FORSS is not a numbered successor to PNM. It is an adaptation. PNM is a
512-node spatial chassis built around fixed-function MAC ASICs, commodity
LPDDR6 modules, a deterministic single-spine fabric, and a BMC-class host
bridge. FORSS keeps the spatial contract and replaces the fixed compute element
with an FPGA node whose function is a scheduled resource:

- the **fabric** stays deterministic, coordinate-routed, and byte-exact;
- the **node** becomes a fixed shell plus a full-device personality bitstream;
- the **BMS** becomes a portable, capability-tiered role that owns the
  personality library, placement metadata, and reconfiguration queue;
- the **compiler** keeps its ahead-of-time schedule and gains reconfiguration
  events as first-class work.

The result is not a faster ASIC. It is a machine whose capacity scales by
replication, whose compute scales by personality, and whose flexibility is
intended to be measured rather than assumed.

## Thesis

> Capacity scales by replication. Compute scales by personality. Flexibility is
> scheduled. Every tier is measured before it is claimed.

## Naming

| Name | Scope |
| --- | --- |
| **FORSS** | The adaptation: free, open, reprogrammable, scalable supercomputing on FPGA nodes. |
| **PNM** | The existing 512-node spatial chassis built around fixed-function MAC ASICs. Background, not a FORSS result. |
| **VeriFabric** | The compute-element work in this repository: LUT fabric and OpenTile. Candidate FORSS personalities also include a table-lookup datapath and a MAC array; they are not packaged as FORSS personalities yet. |
| **OpenTile** | The measured matvec personality inside VeriFabric. |

The acronym is ordered: **F**ree, **O**pen, **R**eprogrammable, **S**calable,
**S**upercomputing.

FORSS is an adaptation of PNM, not a new version of it. PNM remains the
baseline that FORSS is measured against; no FORSS result replaces a PNM result.

## What changes from PNM

| Layer | PNM chassis | FORSS |
| --- | --- | --- |
| Compute element | Fixed MAC ASIC, `CU_TYPE` at build time | FPGA shell plus a full-device personality bitstream |
| Node memory | 2 x 64 GB LPDDR6, 384-bit, ~512 GB/s | Class-defined commodity memory, 8-128 GB, ~13-100 GB/s |
| Fabric | Deterministic single spine, stateless repeaters, one legal route | Same wire format, routing discipline, and determinism, retimed onto FPGA links |
| Management | BMC-class host bridge | Capability-tiered BMS: external host, on-board SBC, or detachable cartridge |
| Programming | AOT compiler and static dispatch | Same, plus personality constraints and reconfiguration events |
| Scale | 512 nodes, 64 TB, ~9.9 kW | 512 nodes, tier-defined capacity and power |
| Evidence | Co-simulation, bit-exact replay, closed-form latency | Same contract, plus measured swap cost and scaling efficiency |

The reusable assets are the wire format, coordinate routing, stateless
repeater discipline, ahead-of-time compiler, and co-simulation harness. The
node and the management plane are what FORSS redesigns.

## Four planes

```
        external dev system  /  detachable SBC  /  on-board SBC
                     \              |              /
                      \------ management network ------/
                                     |
                          BMS controller(s)
                     boot - power - telemetry - bitstreams
                     route load - reconfiguration queue - attest
                                     |
                     sideband + data fabric (deterministic)
                                     |
        [FPGA node] --- [FPGA node] --- ... --- [FPGA node]   x 512
             |               |                       |
          memory          memory                  memory
```

1. **Management plane** - the BMS protocol over Ethernet, SPI, or UART.
2. **Control plane** - boot state, manifests, route programming, dispatch.
3. **Data plane** - flits, coordinate routing, doorbells, closed-form latency.
4. **Personality plane** - the bitstream currently loaded on each node.

## Reference point

The design point is the same 512-node chassis as PNM: eight 64-node boards,
one spine, one legal route between any pair of coordinates. The physical build
is earned in stages; see [measurement-ladder.md](measurement-ladder.md).

## Silicon tiers

The architecture is tier-agnostic. Three classes share one node contract, one
BMS protocol, one wire format, and one compiler IR:

- **S** - fully open bitstream flow, small capacity, control-plane and
  personality-development platform.
- **M** - open-bitstream 7-series class, the first buildable capacity article.
- **L** - vendor-flow devices with commodity DDR3 through hard LPDDR/HBM
  controllers, the capacity-parity tier.

The first bring-up board is class S (ECP5-85F) to exercise the open flow, BMS,
and node shell. Class M remains the first capacity article, with a 64 GB or
larger memory target per node.

See [decisions/0001-silicon-tiers.md](decisions/0001-silicon-tiers.md).

## Non-claims

- FORSS is not built. No FORSS performance, power, or scaling result exists
  yet.
- No claim of bandwidth parity with PNM. The FPGA node is capacity-oriented,
  not bandwidth-oriented.
- No comparison of INT8 peak against PNM's specified FP64 peak; the bases
  differ.
- No partial reconfiguration claim. Full-device reconfiguration is the
  baseline.
- No claim that a vendor-flow tier is fully open. Full-stack openness is a
  tier property; the architecture and its interfaces are open at every tier.
- No 512-node claim before the 64-node gate is measured.

## Documents

- [capability-model.md](capability-model.md) - the four axes, metrics, and
  target envelope.
- [measurement-ladder.md](measurement-ladder.md) - 1/4/16/64/512 gates.
- [board-options.md](board-options.md) - bring-up board options and selection.
- [measurement-harness.md](measurement-harness.md) - minimum Gate 1 capture procedure.
- [node-shell.md](node-shell.md) - fixed shell contract, register map, personality boundary.
- [link.md](link.md) - board-local link wrapper and flit retiming contract.
- [reconfiguration-scheduler.md](reconfiguration-scheduler.md) - deterministic swap planning contract.
- [implementation-status.md](implementation-status.md) - repo snapshot of what is implemented vs unbuilt.
- [decisions/0001-silicon-tiers.md](decisions/0001-silicon-tiers.md) - S/M/L
  contracts and tier invariance.
- [decisions/0002-link-budget.md](decisions/0002-link-budget.md) - spine sizing
  from measured node service rate.
- [decisions/0003-reconfiguration.md](decisions/0003-reconfiguration.md) -
  full-device lifecycle, manifests, and swap metrics.
- [decisions/0004-bms.md](decisions/0004-bms.md) - capability tiers, protocol,
  and boot flows.
- [decisions/0005-bms-wire-format.md](decisions/0005-bms-wire-format.md) -
  v0 wire envelope, TLV payload, and message codes.
- [decisions/0006-gate1-board-selection.md](decisions/0006-gate1-board-selection.md) -
  Gate 1 ECP5-85F bring-up board selection and acceptance checklist.
- [decisions/0007-security-attestation.md](decisions/0007-security-attestation.md) -
  hash/manifest baseline, attestation, and staged signing requirements.

## Labeling rule

Every number in FORSS carries one of these labels:

| Label | Meaning |
| --- | --- |
| `measured` | Produced by a named command on named hardware, with a stored artifact. |
| `derived` | Arithmetic over measured values, with the formula and inputs stated. |
| `target` | A sizing goal for a future gate. Not a result. |
| `projected` | A model of a future system. Never mixed with measured data. |

A document may contain `target` and `projected` numbers. A result section may
not.
