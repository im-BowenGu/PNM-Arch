# 0001 - Silicon tiers

Status: accepted for the FORSS adaptation.

## Decision

FORSS defines **one node contract** and **three silicon classes**. The
architecture, BMS protocol, fabric wire format, compiler IR, and manifest
schema are identical across classes. Only the device, memory technology, link
rates, and bitstream flow change.

## Why

Tying FORSS to a single FPGA family would make one of two claims by accident:

- a fully open flow, which caps capacity and link rate; or
- a vendor flow, which caps openness.

Neither is the architecture. The architecture is the contract between node,
fabric, BMS, and compiler. Silicon should be a deployment choice, the same way
a BMC firmware image can run on different baseboard controllers.

## Node contract

Every node, regardless of class, exposes:

| Interface | Contract |
| --- | --- |
| Management | The BMS message set in [0004-bms.md](0004-bms.md), over the board's management transport |
| Data fabric | The PNM flit format, coordinate header, doorbell discipline, byte-exact delivery |
| Memory | Class-defined capacity and bandwidth; the node reports both in its manifest |
| Personality slot | One full-device bitstream at a time; no partial reconfiguration in the baseline |
| Telemetry | Power, temperature, link status, bitstream identity, error counters |
| Clock/reset | Controlled by the BMS or the board controller |
| Identity | Stable node ID, class, device ID, and capability record |

The shell around the personality is fixed. A personality may use the fabric
ports, the memory port, and the telemetry counters; it may not redefine the
management or fabric contract.

## Classes

| Class | Device class | Bitstream flow | Memory | Intended role |
| --- | --- | --- | --- | --- |
| S | ECP5-85F | Fully open: Yosys + nextpnr + prjtrellis | Commodity DDR3 class, 8 GB target | Fully open floor; control-plane and personality development; first bring-up board |
| M | Artix-7 200T class | Open bitstream documentation and open PnR path, with maturity caveats; vendor synthesis may be used | Commodity DDR3/DDR3L class, >=64 GB target per node (COTS bring-up may be smaller) | First buildable capacity article; open-bitstream tier |
| L | Kintex-7 410T / UltraScale+ class | Vendor flow | DDR3 (Kintex-7) or hard LPDDR4/DDR4/HBM (UltraScale+/Versal), >=64 GB target | Capacity-parity tier; highest compute and memory |

Class L is intentionally a family, not a part number. The node manifest records
the exact device; the architecture does not depend on it.

## Tier invariance rule

A change that requires a tier-specific change to any of the following is an
architecture change, not a tier choice:

- the BMS message set or state machine;
- the flit format, routing header, or doorbell discipline;
- the compiler IR or dispatch-plan wire format;
- the personality manifest schema;
- the qualification suite's pass criteria.

Tier-specific values (device ID, memory size, link rate, bitstream size) live in
the manifest. They do not live in the protocol.

## Selection rule

- **First bring-up board: class S (ECP5-85F).** It has a fully open flow and is
  the lowest-risk bench for BMS, node-shell, and link bring-up. It does not
  satisfy the class M capacity target.
- **First capacity article: class M.** It is the best balance of capability and
  open-bitstream availability, and it is large enough to run a real personality
  and a real link. Capacity articles target 64 GB or more per node.
- **Capacity parity: class L.** Use it when the question is "can the
  architecture reach PNM-class capacity," not for the first bring-up.

The same measurement ladder applies to every class. A class that has not passed
a gate has no result, regardless of its device. A bring-up result on class S is
bench evidence for the contract, not a class M or class L capacity result.

## Consequences

- **Memory technology matters.** Classes S and M cannot assume PNM's 384-bit
  LPDDR6 interface. Capacity and bandwidth targets are lower, and the workload
  fit changes accordingly.
- **Link rate matters.** Class S and M SerDes are in the low-Gb/s range. The
  spine is sized from the measured node service rate, not from PNM's 2 TB/s.
- **Power matters.** Class L approaches PNM's chassis power with less compute
  per watt. That is a capacity trade, not a performance claim.
- **Openness is tiered.** Class S is fully open. Class M is open at the
  bitstream-documentation level. Class L is open at the architecture and
  interface level, not the bitstream flow. Every tier must say which it is.

## Alternatives considered

| Alternative | Why not |
| --- | --- |
| One device family for all of FORSS | Couples the architecture to silicon and forecloses either capacity or openness. |
| Vendor-only high-end devices | Maximizes capability but makes "Free and Open" a false headline. |
| Fully open devices only | Strongest openness claim; capacity and link rate are too low to be a credible PNM replacement. |
| Partial reconfiguration in the baseline | Not supportable across the class S/M flows; makes the first article depend on a toolchain feature that is not generally available. |

## Open items

- Exact class M device and board memory topology for a >=64 GB/node carrier.
- ECP5-85F bring-up board selection (ULX3S, OrangeCrab, or custom) and its DDR3 topology.
- Class L device shortlist and whether LPDDR4/5 or HBM is the first target.
- Whether class M synthesis uses Yosys alone or a vendor front end; the
  bitstream flow remains documented either way.
- BMS transport for the first article: UART/SPI for Tier 1 bring-up, Ethernet for Tier 2.
