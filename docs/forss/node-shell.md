# FORSS node shell (v0)

Status: draft contract. This document defines the fixed node-shell interface for
FORSS. It is a specification and an RTL skeleton contract, not a measured
hardware result.

The node shell is the fixed part of a FORSS node. A personality is a
full-device bitstream loaded into the personality slot; it does not redefine
the management contract, the node identity, or the fabric wire format. The
contract aligns with the BMS role and lifecycle in
[decisions/0004-bms.md](decisions/0004-bms.md), the full-device
reconfiguration lifecycle in
[decisions/0003-reconfiguration.md](decisions/0003-reconfiguration.md), and
the BMS message semantics in
[decisions/0005-bms-wire-format.md](decisions/0005-bms-wire-format.md).

## Scope

- Defines the shell/personality boundary and the local management register map
  used by a BMS endpoint.
- Covers Tier 1 bring-up operations (`HELLO`, `IDENTIFY`, `CAPABILITIES`,
  bitstream load/verify/activate, reset, telemetry read, attestation) and the
  Tier 2 `ROUTE_PROGRAM` register hook.
- Does not define a board power-sequencing circuit, a fabric switch, a memory
  controller, or a signed-manifest format. Those are board-tier or later
  contracts.

## Block view

```
                 BMS management link
                 (UART/SPI/Ethernet adapter)
                           |
                    +------v------+
                    |  mgmt MMIO  |
                    |  decode     |
                    +------+------+
                           |
+---------------------------------------------------------------+
| fixed node shell                                              |
|  identity  lifecycle  bitstream ctrl  telemetry  route shadow |
|  watchdog  reset/clock gating                                 |
+----+-------------------+-------------------+------------------+
     |                   |                   |
  fabric ports        memory port      personality slot
  (pass-through)      (pass-through)   (control + status)
     |                   |                   |
     +-------------------+---------+---------+
                                   |
                          personality bitstream
                          (one full device at a time)
```

The shell owns management, identity, lifecycle, and reset. The personality owns
the datapath behind the slot boundary.

## Interfaces

All signal directions are named from the node-shell perspective. Widths are
parameters in the RTL skeleton; the values below are the v0 contract defaults.

### BMS management (local MMIO)

A simple synchronous request/response register interface. A transport adapter
(UART, SPI, or Ethernet-side bridge) translates BMS wire messages into these
register accesses; the message semantics are those of 0005.

| Signal | Dir | Width | Meaning |
| --- | --- | --- | --- |
| `clk` | in | 1 | Shell clock. |
| `rst_n` | in | 1 | Active-low hard reset. |
| `mgmt_addr` | in | 16 | Word address (16-bit register window). |
| `mgmt_wdata` | in | 32 | Write data. |
| `mgmt_rdata` | out | 32 | Read data. |
| `mgmt_we` | in | 1 | Write enable. |
| `mgmt_valid` | in | 1 | Request valid. |
| `mgmt_ready` | out | 1 | Request accepted/complete. |

Timing (v0 target): one request completes in one or two cycles; `mgmt_ready`
asserts when `mgmt_rdata` is valid for a read or the write has taken effect.
The transport adapter serializes requests.

### Fabric ports

The shell exposes fabric ports as pass-through wires to the personality slot.
The shell does not inspect or modify flits.

| Signal group | Dir | Meaning |
| --- | --- | --- |
| `fab_in_*` | in | Incoming fabric byte/valid/sop/eop/ready/vc (PNM wire format). |
| `fab_out_*` | out | Outgoing fabric byte/valid/sop/eop/ready/vc. |

v0 skeleton: the RTL exposes a parameterized byte-stream port stub; a board
integration connects it to the fabric PHY/repeater.

### Memory port

The shell exposes a local memory request/response port as pass-through wires.
Memory technology is class-defined (0001); the port is a generic valid/ready
channel.

| Signal group | Dir | Meaning |
| --- | --- | --- |
| `mem_req_*` | out | Address/len/write/read/valid from personality. |
| `mem_rsp_*` | in | Read data/valid/ready to personality. |

v0 skeleton: pass-through only; no memory controller is included.

### Telemetry

| Signal | Dir | Width | Meaning |
| --- | --- | --- | --- |
| `temp_raw` | in | 16 | Board sensor raw value (class/board-defined units). |
| `power_raw` | in | 16 | Board sensor raw value. |
| `link_up` | in | 1 | Fabric link training/up status. |
| `fault_in` | in | 1 | Board-level fault input. |

The shell timestamps and counts events; sensor scaling is board metadata.

### Clock/reset

| Signal | Dir | Meaning |
| --- | --- | --- |
| `clk` | in | Shell clock. |
| `rst_n` | in | Hard reset (board/BMS). |
| `pers_clk_en` | out | Personality clock enable (gated during LOAD/ROLLBACK). |
| `pers_rst_n` | out | Personality soft reset (active-low), asserted by RESET or lifecycle transitions. |

`pers_rst_n` is asserted during hard reset, during `RESET`, and on
`ACTIVATE`/`ROLLBACK` until the shell releases the personality.

### Identity

Identity is read-only after reset except where noted.

| Field | Source |
| --- | --- |
| Node class | Strap/parameter (`S`/`M`/`L` encoded). |
| Device ID | Strap/parameter (board/device-specific). |
| Node serial / instance | Strap/parameter. |
| Shell version | RTL constant. |
| Running manifest hash/ID | Written by load/verify/activate flow. |

## Register map (v0)

Register addresses are 16-bit word addresses; the MMIO data bus is 32 bits.
Reserved bits read as 0 and ignore writes unless stated. All registers are
little-endian field-aligned.

The map is intentionally small: it covers the BMS v0 messages named in 0005.
Fields marked `RO` are read-only; `RW` are read/write; `WO` are write actions;
`W1C` clear by writing 1.

| Addr | Name | Access | Reset | BMS mapping / purpose |
| --- | --- | --- | --- | --- |
| 0x0000 | `ID_MAGIC` | RO | 0x4653534E (`FSSN`) | IDENTIFY: node-shell magic. |
| 0x0001 | `ID_VERSION` | RO | 0x0000_0000 | HELLO/IDENTIFY: v0 version (major/minor/patch fields). |
| 0x0002 | `ID_CLASS_DEVICE` | RO | parameter | IDENTIFY: class (bits [31:24]), device id (bits [23:0]). |
| 0x0003 | `ID_SERIAL_LO` | RO | parameter | IDENTIFY: node serial/instance low 32 bits. |
| 0x0004 | `ID_SERIAL_HI` | RO | parameter | IDENTIFY: node serial/instance high 32 bits. |
| 0x0005 | `CAPABILITIES_LO` | RO | parameter | CAPABILITIES: capability bits (tier/features). |
| 0x0006 | `CAPABILITIES_HI` | RO | parameter | CAPABILITIES: extension bits/reserved. |
| 0x0010 | `LIFECYCLE_STATE` | RO | `DISCOVERED` | Lifecycle state (see encoding). |
| 0x0011 | `LIFECYCLE_CTRL` | WO | 0 | State-change command (see encoding). |
| 0x0012 | `LAST_ERROR` | RO/W1C | 0 | Last error code (0005 error space). |
| 0x0013 | `REQUEST_ID` | RW | 0 | BMS request id echoed by adapter; used for idempotency tracking. |
| 0x0020 | `BITSTREAM_LEN` | RW | 0 | BITSTREAM_LOAD: image length in bytes. |
| 0x0021 | `BITSTREAM_HASH_LO` | RW | 0 | BITSTREAM_LOAD/VERIFY: expected SHA-256 low 32 bits (v0 shortcut word). |
| 0x0022 | `BITSTREAM_HASH_HI` | RW | 0 | BITSTREAM_LOAD/VERIFY: expected hash high 32 bits (v0 shortcut word). |
| 0x0023 | `BITSTREAM_CTRL` | WO | 0 | BITSTREAM_* actions: LOAD_ACCEPT/VERIFY/ACTIVATE. |
| 0x0024 | `BITSTREAM_STATUS` | RO | 0 | Load/verify progress and result. |
| 0x0025 | `LOADED_HASH_LO` | RW | 0 | Loader hook (v0 skeleton): observed loaded hash low word. |
| 0x0026 | `LOADED_HASH_HI` | RW | 0 | Loader hook (v0 skeleton): observed loaded hash high word. |
| 0x0027 | `LOADED_LEN` | RW | 0 | Loader hook (v0 skeleton): observed loaded length. |
| 0x0030 | `ROUTE_BITMAP_LO` | RW | 0 | ROUTE_PROGRAM: routing bitmap low 32 bits (PNM format). |
| 0x0031 | `ROUTE_BITMAP_HI` | RW | 0 | ROUTE_PROGRAM: routing bitmap high bits / extension. |
| 0x0032 | `ROUTE_STATUS` | RO | 0 | ROUTE_PROGRAM: installed/invalid. |
| 0x0040 | `TELEMETRY_CYCLE_LO` | RO | 0 | TELEMETRY_READ: free-running cycle counter low. |
| 0x0041 | `TELEMETRY_CYCLE_HI` | RO | 0 | TELEMETRY_READ: cycle counter high. |
| 0x0042 | `TELEMETRY_SWAP_CNT` | RO | 0 | TELEMETRY_READ: completed swap/activate count. |
| 0x0043 | `TELEMETRY_ERR_CNT` | RO | 0 | TELEMETRY_READ: error/rollback count. |
| 0x0044 | `TELEMETRY_TEMP_RAW` | RO | 0 | TELEMETRY_READ: `temp_raw` sample. |
| 0x0045 | `TELEMETRY_POWER_RAW` | RO | 0 | TELEMETRY_READ: `power_raw` sample. |
| 0x0046 | `TELEMETRY_LINK_STATUS` | RO | 0 | TELEMETRY_READ: link up / fault inputs. |
| 0x0050 | `ATTEST_MANIFEST_LO` | RO | 0 | ATTEST: running manifest hash/id low 32 bits. |
| 0x0051 | `ATTEST_MANIFEST_HI` | RO | 0 | ATTEST: running manifest hash/id high 32 bits. |
| 0x0052 | `ATTEST_STATE` | RO | 0 | ATTEST: running state + manifest-valid bit. |

### Lifecycle encoding (`LIFECYCLE_STATE`)

The encoding packs the BMS node lifecycle (0004) and the reconfiguration
lifecycle (0003). Values are v0 contract values.

| Value | Name | Meaning |
| --- | --- | --- |
| 0x0 | `DISCOVERED` | Shell reset complete; identity readable. |
| 0x1 | `MANAGED` | BMS session/capability exchange completed. |
| 0x2 | `READY` | Personality running, node routable. |
| 0x3 | `QUIESCE` | New work not admitted. |
| 0x4 | `DRAIN` | In-flight work draining. |
| 0x5 | `LOAD` | Bitstream load in progress. |
| 0x6 | `VERIFY` | Image/manifest verification in progress. |
| 0x7 | `ACTIVATE` | Personality reset/release in progress. |
| 0x8 | `RESUME` | Rejoin fabric/accept work. |
| 0x9 | `PROGRAMMED` | Verified bitstream loaded (0004 state). |
| 0xA | `ROUTED` | Routing bitmap installed (0004 state). |
| 0xB | `ROLLBACK` | Restoring previous known-good image. |
| 0xF | `FAULT` | Isolated; no work dispatched. |

`READY` corresponds to 0004 `READY`; `PROGRAMMED`/`ROUTED` are BMS-visible
states reached by the same control plane.

### Control encoding (`LIFECYCLE_CTRL`, WO)

| Value | Action | Allowed from | Result |
| --- | --- | --- | --- |
| 0x0000_0001 | `HELLO_ACK` | DISCOVERED | -> MANAGED |
| 0x0000_0002 | `QUIESCE` | READY/ROUTED | -> QUIESCE |
| 0x0000_0003 | `DRAIN` | QUIESCE | -> DRAIN |
| 0x0000_0004 | `RESUME` | ACTIVATE/PROGRAMMED/ROUTED | -> RESUME/READY (per route state) |
| 0x0000_0005 | `MARK_ROUTED` | PROGRAMMED | -> ROUTED |
| 0x0000_0006 | `MARK_READY` | ROUTED/RESUME | -> READY |
| 0x0000_0007 | `FAULT_CLEAR` | FAULT (BMS-directed recovery) | -> RECOVERY/ROLLBACK path |
| 0x0000_00FF | `RESET_SOFT` | any | soft reset personality, lifecycle per reset rule |

Invalid transitions set `LAST_ERROR=ERR_BAD_STATE` and leave state unchanged.

### Bitstream control (`BITSTREAM_CTRL`, WO)

| Bit/value | Action | Meaning |
| --- | --- | --- |
| 0x1 | `LOAD_ACCEPT` | Accept `BITSTREAM_LEN/HASH_*` for a pending load; moves DRAIN->LOAD. |
| 0x2 | `VERIFY` | Verify loaded image against hash/manifest metadata; LOAD->VERIFY. |
| 0x4 | `ACTIVATE` | Activate verified image; VERIFY->ACTIVATE then PROGRAMMED. |
| 0x8 | `ROLLBACK` | Restore previous known-good image; -> ROLLBACK. |

v0 skeleton behavior: `LOAD_ACCEPT` and `VERIFY` are management-visible state
transitions with hash/length checks over the register-provided metadata. Actual
bitstream transport is board/transport specific and may be implemented as a
separate DMA path; the shell records the control/result contract.

### Telemetry/attestation notes

- `TELEMETRY_CYCLE_*` is a free-running shell cycle counter (wraps naturally).
- `TELEMETRY_SWAP_CNT` increments on successful `ACTIVATE`.
- `TELEMETRY_ERR_CNT` increments on verification failure, invalid transition, or
  rollback.
- `ATTEST_MANIFEST_*` reflects the running manifest hash/ID after a successful
  `ACTIVATE`; after rollback it reflects the restored image.
- Temperature/power fields are raw pass-through samples (`target`: physical
  units defined by board manifest).

## Personality slot boundary

The personality slot is the only place where a bitstream-specific datapath
connects to the fixed shell.

| Signal group | Dir (shell view) | Contract |
| --- | --- | --- |
| `pers_clk` | out | Shell clock gated by `pers_clk_en`. |
| `pers_rst_n` | out | Active-low soft reset controlled by lifecycle. |
| `pers_enable` | out | High only when personality may service work (`READY/RESUME` window). |
| `pers_fab_in_*` | out | Fabric ingress bytes delivered to personality. |
| `pers_fab_out_*` | in | Fabric egress bytes produced by personality. |
| `pers_mem_*` | both | Memory request/response pass-through. |
| `pers_telemetry_*` | in | Optional personality counters/status (v0: ready/ident). |
| `pers_ready` | in | Personality indicates it is ready after reset/activate. |
| `pers_ident` | in | Personality-local ident/version word for debug. |
| `pers_fault` | in | Personality fault request; shell latches into `LAST_ERROR`/`FAULT`. |

Rules:

- The personality must not drive management registers directly.
- The personality must treat `pers_enable=0` as quiesced/no-new-work.
- The shell may assert `pers_rst_n` at any lifecycle boundary; personality state
  is not preserved across a full-device swap (0003 non-claim).
- Fabric byte order and framing are unchanged by the personality (0003).

## Reset and boot behavior

1. **Hard reset (`rst_n=0`)**: shell registers return to reset values;
   `LIFECYCLE_STATE=DISCOVERED`; `pers_rst_n=0`; `pers_clk_en=0`;
   `pers_enable=0`; counters clear except where board sensors free-run.
2. **Out of reset**: identity/capability registers are readable immediately.
   The shell enters `DISCOVERED`.
3. **BMS HELLO/IDENTIFY/CAPABILITIES**: adapter reads ID/capability registers;
   `HELLO_ACK` moves state to `MANAGED`.
4. **Program/route**: bitstream load/verify/activate moves through
   `DRAIN/LOAD/VERIFY/ACTIVATE/PROGRAMMED`; `ROUTE_PROGRAM` installs the routing
   bitmap; `MARK_READY` admits work (`READY`).
5. **Soft reset (`RESET_SOFT`)**: asserts `pers_rst_n`, deasserts `pers_enable`,
   preserves shell identity and BMS session state; lifecycle returns to
   `MANAGED` (or `PROGRAMMED` when a verified image is still considered valid by
   the integration policy; v0 skeleton returns to `MANAGED`).
6. **Fault/rollback**: verification failure or personality fault moves to
   `FAULT`/`ROLLBACK`; rollback restores the previous known-good manifest hash
   in attestation registers and increments `TELEMETRY_ERR_CNT`.

## v0 implementation note

The RTL skeleton in `forss/rtl/` implements the register map, lifecycle
transitions, telemetry counters, and a loopback personality slot example. It
models bitstream load/verify as management-controlled metadata transitions (no
configuration DMA). Board-specific transport adapters, real bitstream delivery,
sensor scaling, and fabric/memory controllers are integration work outside this
skeleton.
