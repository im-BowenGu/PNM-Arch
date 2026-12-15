# FORSS link wrapper

Status: draft specification for the FORSS adaptation. No measured link result exists yet.

## Goal

Retime the PNM flit discipline onto FPGA board-local links. The wrapper
preserves the PNM word-level transport contract (`data`, `valid`, `sop`,
`eop`, ready/credit backpressure) while adding the framing, clock-domain
crossing, flow control, and error detection required by real FPGA I/O.

This document specifies the v0 wire behavior needed for Gate 1/2 bring-up and
for the link simulation in `sim/internal/forss/link/`. It is not a measured
bandwidth or BER result.

## Scope

In scope (v0):

- board-local point-to-point link between two FPGA nodes;
- source-synchronous or slow-SERDES physical assumption;
- fixed-width flit framing with CRC;
- credit-based flow control;
- CDC between node clock and link clock;
- deterministic error detection and counter/status reporting.

Out of scope (v0):

- high-rate transceiver gearbox / PCS;
- adaptive routing, retransmission protocol, or multi-path failover;
- switch fabrics, multi-drop topologies, or in-band management;
- measured signal-integrity, eye, BER, or power numbers.

## Physical assumption (target)

Gate 1/2 assumption (target): one bidirectional board-local link per neighbor,
carried as source-synchronous parallel/LVDS data plus a forwarded clock, or as
a slow SERDES lane when the selected device/class exposes it without a
high-rate gearbox. The first article does not depend on a high-rate transceiver
PCS.

The physical layer carries a fixed lane word. The lane width, line rate, and
encoding are selected per class and recorded in the 0002 link-budget artifact;
this spec fixes only the logical wrapper contract.

Rationale: board-local source-synchronous/LVDS keeps Gate 1 bring-up observable
and avoids locking the architecture to a device-specific gearbox before node
service rate is measured (see 0002 open item "board-local link technology").

## Flit discipline and framing

The wrapper transports the PNM flit discipline as a fixed-width logical flit:

| Field | Width | Meaning |
| --- | --- | --- |
| `sop` | 1 | Start of packet/flit stream marker (pass-through). |
| `eop` | 1 | End of packet/flit stream marker (pass-through). |
| `payload` | `W` bits | Data word; `W` is a parameter (PNM optical_link uses 128-bit words). |
| `seq` | 8 | Per-link sender sequence number, wraps modulo 256. |
| `crc16` | 16 | CRC-16/CCITT-FALSE over `{sop,eop,payload,seq}`. |

Derived size: one logical flit carries `W` payload bits plus 26 bits of wrapper
overhead (2 marker + 8 seq + 16 CRC), before any physical encoding.

A v0 lane frame is:

```
| SYNC/IDLE | FLIT(sop,eop,payload,seq,crc16) | ... |
```

Rules:

- `valid` is implicit: a framed FLIT word is valid; SYNC/IDLE carries no
  payload.
- `sop`/`eop` semantics are end-to-end and are not interpreted by the wrapper
  except for counters/telemetry.
- The wrapper does not fragment payload words; fragmentation, if needed, is a
  higher-layer decision and is out of scope for v0.
- The byte-level PNM packet CRC defined in `HDL/pnm_defs.vh` remains
  end-to-end at the destination node; the link CRC is an additional hop-level
  integrity check for the FPGA transport.

## Clock-domain crossing

Each direction is a CDC boundary:

1. **TX node clock -> link clock.** Flits accepted in the node clock domain are
   written into an async FIFO. The link-clock transmitter drains the FIFO when a
   credit is available and emits framed lane words.
2. **Link clock -> RX node clock.** Received lane words are checked, then
   written into an async FIFO and drained in the node clock domain as
   `rx_valid/rx_sop/rx_eop/rx_data`.

The CDC discipline matches the PNM `optical_link.v` intent (gray-pointer async
FIFO, no combinational cross-domain paths). Reset is active-low and synchronized
into each clock domain before use (implementation detail; the simulation models
the logical effect, not analog timing).

## Flow control (credits)

v0 uses credit-based flow control. Credits count receive-buffer flit slots, not
bytes.

Parameters (target, per link direction):

| Parameter | Meaning |
| --- | --- |
| `CREDIT_DEPTH` | Number of flit slots in the receiver buffer; default target 16, same order as PNM `FIFO_DEPTH`. |
| `CREDIT_INIT` | Initial sender credits; equals `CREDIT_DEPTH` after link reset. |

Rules:

- Sender decrements one credit per transmitted flit. It must not transmit when
  credits are zero.
- Receiver returns one credit when it drains one flit from the RX buffer to the
  node domain (or when it deliberately discards a flit under a declared error
  policy; v0 policy is "drop and do not return credit" until explicit reset, so
  corruption is visible as backpressure/stall rather than silent loss).
- Credit updates are carried in the reverse-direction link wrapper metadata (v0
  simulation models an explicit credit-return channel; physical encoding is an
  open item).
- The sender's advertised `tx_ready` is the logical AND of local FIFO space and
  available link credit.

This keeps the PNM ready/valid discipline at the node interface while making
the inter-FPGA link lossless in the absence of CRC faults.

## CRC and error handling

CRC algorithm (v0): CRC-16/CCITT-FALSE (poly `0x1021`, init `0xFFFF`), computed
over the logical flit fields `{sop,eop,payload,seq}` in a fixed byte order.
This matches the CRC family already used by PNM for DMA/doorbell integrity;
final polynomial/seed selection for the physical lane is an open item.

On receive:

- **CRC match:** accept flit into RX FIFO, increment `rx_ok`, return credit on
  drain.
- **CRC mismatch:** drop flit, increment `crc_err`, assert a sticky
  `link_error` status bit, do not deliver payload to the node. v0 default is
  no automatic retry; recovery is link reset/reprogram by the BMS.
- **Sequence gap:** increment `seq_err` and surface status. v0 does not
  retransmit; a gap after a CRC error is expected. A gap without a CRC error is
  a link fault.
- **Overflow:** if the RX FIFO cannot accept a valid flit because credits were
  mis-accounted, increment `overflow_err` and treat as link fault (should not
  occur in a correct implementation).

All counters are telemetry-visible and are cleared only by link reset.

## Mapping to 0002 link budget

This wrapper supplies the physical/logical link that 0002 sizes.

0002 definitions reused:

- `S` - bytes per cross-layer round trip (benchmark payload; PNM's 11,264 B is
  a reference point, not a FORSS default).
- `alpha` - cross-layer traffic fraction (naive and placed).
- `R` - required sustained cross-layer round-trip rate (round trips/s), bounded
  by measured node service rate and dispatch rate.
- `B = alpha * S * R` - provisioned spine bandwidth per direction (bytes/s).

Wrapper mapping (derived):

- `P = W / 8` - payload bytes per logical flit.
- `F_rt = ceil(S / P)` - flits per cross-layer round trip (derived, benchmark-
  specific).
- `F_rate = alpha * R * F_rt` - required goodput flit rate per direction
  (flits/s), counting only cross-layer traffic.
- `L_rate >= F_rate / E` - required lane flit rate after overhead. `E` is link
  efficiency: `E = P / (P + O)` for payload bytes `P` and wrapper/encoding
  overhead bytes `O` (CRC, seq, markers, line encoding, idle/alignment). `E` is
  `derived` from the chosen encoding and `target` until measured.
- `B_link = L_rate * P` - nominal payload bandwidth per direction supplied by
  one link at line rate. A spine tier with `N` parallel links provides
  `B = N * B_link * E_margin` (derived).

Credit sizing (derived sanity check): to sustain `L_rate` over one-way link
latency `T_lat` seconds, the receiver window must cover the bandwidth-delay
product:

```
CREDIT_DEPTH >= ceil(L_rate * T_lat) + pipeline_slack
```

`T_lat` and `pipeline_slack` are `target` before bring-up and `measured` at the
link gate. An under-credited link is reported as a throughput shortfall, not as
a correctness failure.

The 0002 artifact field `links` records `N`, per-link rate, encoding, and the
resulting `B`; `predicted_vs_trace` validates that the measured round-trip rate
and latency match this model.

## Simulation model

`sim/internal/forss/link/` contains a deterministic Go model of this wrapper for
two nodes:

- flit send/receive over a bounded-latency link;
- credit-based backpressure;
- optional bit-error injection on payload/metadata;
- CRC-16/CCITT-FALSE check and error counters.

The simulation is a logical model (cycle-free event steps), not a timing-accurate
RTL co-simulation. It exists to prove the wrapper contract: bit-exact delivery
without faults, and no buffer overflow under backpressure.

## Open items

- Physical encoding for Gate 1: parallel/LVDS pin map vs. slow SERDES primitive
  for the selected class S/M device.
- Final lane CRC polynomial/seed and whether to keep CRC-16 or widen to CRC-32
  for higher line rates (BER-dependent; no measured BER yet).
- Credit return encoding on the reverse channel (in-band credit flit vs.
  sideband).
- Error policy beyond detect/count/reset: selective replay / NACK window, and
  its interaction with deterministic replay.
- Link training/sync word, lane alignment, and elastic-buffer depth (target;
  requires board timing measurement).
- Whether the link clock is forwarded, recovered, or locally generated with CDC
  only at the FIFO boundary.
- Maximum sustained `L_rate` and `E` on class S and class M boards (measured).
- Integration point with the BMS telemetry surface (0004/0005) for per-link
  counters and fault reporting.
