# 0005 - BMS wire format

Status: proposed for the FORSS adaptation.

## Decision

Define a small, transport-agnostic BMS message envelope for Tier 1 bring-up.
The first implementation uses a framed binary envelope over UART or SPI. The
same message bodies are carried over Ethernet in Tier 2 without changing field
names or semantics.

This document defines the wire contract needed to implement a mock BMS and a
node-shell management endpoint. It is not a measured protocol result.

## Envelope

All multi-byte integers are little-endian.

| Field | Size | Meaning |
| --- | --- | --- |
| `magic` | 2 | `0x46 0x53` (`"FS"`) |
| `version` | 1 | `0x00` for v0 |
| `msg_type` | 1 | Message code |
| `flags` | 2 | Bit 0 = response, bit 1 = error, bit 2 = event |
| `request_id` | 4 | Caller-chosen ID; response echoes it |
| `payload_len` | 2 | Payload bytes (0-1024 for v0) |
| `payload` | N | TLV payload |
| `crc32` | 4 | CRC-32 of header+payload |

Requests with an unknown `version`, unknown `msg_type`, invalid length, or bad
CRC are rejected with an error response (`flags.error=1`) and no state change.

## TLV payload

Each payload is a sequence of TLVs:

| Field | Size | Meaning |
| --- | --- | --- |
| `tag` | 1 | Field tag |
| `len` | 1 | Value length |
| `value` | N | Value bytes |

Unknown tags in a request are ignored unless the tag is marked required by the
message definition. Missing required tags produce `ERR_BAD_REQUEST`.

## Message codes (v0)

| Code | Name | Tier | Notes |
| --- | --- | --- | --- |
| 0x01 | HELLO | 1 | negotiates version/capabilities |
| 0x02 | IDENTIFY | 1 | returns node class/device/memory/serial |
| 0x03 | CAPABILITIES | 1 | declares controller/node capabilities |
| 0x10 | BITSTREAM_LOAD | 1 | carries manifest hash + chunk metadata |
| 0x11 | BITSTREAM_VERIFY | 1 | verifies loaded image |
| 0x12 | BITSTREAM_ACTIVATE | 1 | activates verified image |
| 0x20 | RESET | 1 | resets node shell/personality |
| 0x30 | TELEMETRY_READ | 1/2 | status-only in Tier 1 |
| 0x40 | ROUTE_PROGRAM | 2 | carries routing bitmap |
| 0x50 | FAULT_REPORT | 2 | event |
| 0x60 | ATTEST | 2/3 | returns running manifest identity |

v0 intentionally omits power sequencing and chassis queue messages except as
capability bits; those are Tier 3 extensions.

## Error codes

| Code | Meaning |
| --- | --- |
| 0x00 | OK |
| 0x01 | BAD_REQUEST |
| 0x02 | UNSUPPORTED |
| 0x03 | BAD_STATE |
| 0x04 | CRC_MISMATCH |
| 0x05 | HASH_MISMATCH |
| 0x06 | TIMEOUT |
| 0x07 | BUSY |

## Idempotency and timeouts

- Every state-changing request carries a `request_id`. Replaying the same
  `request_id` with the same payload returns the previous result.
- Replaying the same `request_id` with a different payload returns
  `ERR_BAD_REQUEST`.
- Tier 1 default timeout: 100 ms for local commands, 5000 ms for bitstream load
  operations. Timeouts are targets until measured.

## Node-shell mapping

The wire format maps to the node lifecycle in
[0004-bms.md](0004-bms.md): IDENTIFY/CAPABILITIES move a node to `MANAGED`;
BITSTREAM_LOAD/VERIFY/ACTIVATE move it to `PROGRAMMED`; ROUTE_PROGRAM moves it
to `ROUTED`; a scheduler admission moves it to `READY`.

## Open items

- Final CRC polynomial/seed (v0 uses CRC-32/ISO-HDLC for tooling convenience).
- Maximum bitstream chunk size over UART/SPI.
- Whether Tier 2 Ethernet uses the same framing over TCP or a UDP discovery
  wrapper.
- Signed manifest/bitstream verification format (ties to 0003 security).
- Telemetry field encoding for power/temperature sensors.