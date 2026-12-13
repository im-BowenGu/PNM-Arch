# 0003 - Reconfiguration

Status: accepted for the FORSS adaptation.

## Decision

FORSS uses **full-device reconfiguration** as its baseline. A node runs one
personality bitstream at a time. Partial reconfiguration is deferred until an
open flow supports it across the target classes, and it is not required to
demonstrate flexibility.

Reconfiguration is a **scheduled event**, not an operator action: the compiler
places it, the BMS executes it, and the cost is measured like any other
resource.

## Node model

```
+--------------------------------------------------+
| fixed shell                                      |
|  management | fabric ports | memory port | telemetry |
|  clock/reset | identity | watchdog               |
+----------------------+---------------------------+
                       |
              personality bitstream
              (full device, one at a time)
```

The shell is the contract. A personality may use the fabric ports, the memory
port, and the telemetry counters. It may not redefine the management protocol,
the fabric wire format, or the node identity.

## Lifecycle

```
READY -> QUIESCE -> DRAIN -> LOAD -> VERIFY -> ACTIVATE -> RESUME
                                      |
                                      +--> ROLLBACK on failure
```

| State | Meaning | Owner |
| --- | --- | --- |
| `READY` | Personality running, node routable | BMS |
| `QUIESCE` | No new work admitted; fabric marks the node busy | BMS + compiler |
| `DRAIN` | In-flight work completes or is reassigned | BMS + fabric |
| `LOAD` | Bitstream written to the device | BMS |
| `VERIFY` | Checksum, identity, and manifest match | BMS |
| `ACTIVATE` | Device reset/released into the new personality | BMS |
| `RESUME` | Node rejoins the fabric and accepts work | BMS + compiler |
| `ROLLBACK` | Previous known-good bitstream restored | BMS |

The lifecycle is explicit so that a failed swap has a defined recovery path and
a measured cost, rather than an undefined outage.

## Manifest

Every bitstream carries a manifest. The manifest is the unit of versioning,
placement, and attestation.

| Field | Purpose |
| --- | --- |
| `schema` | Manifest schema version |
| `id`, `version` | Stable personality identity |
| `class` | S, M, or L |
| `device` | Exact part and package |
| `sha256` | Bitstream content hash |
| `provenance` | Source commit, tool versions, reproducible-build hash |
| `resources` | LUT, DSP, BRAM, IO, clock domains |
| `timing` | Clock target, pipeline latency, measured or target Fmax |
| `interfaces` | Fabric and BMS protocol versions |
| `swap` | Measured or target load and verify time |
| `qualification` | Suite version and pass record |
| `license` | SPDX identifier |

A bitstream without a valid manifest is not loadable in managed mode.

## Swap metrics

Every swap records:

- `t_quiesce`, `t_drain`, `t_load`, `t_verify`, `t_activate`, `t_resume`;
- `lost_cycles` and lost work at the compiler's schedule boundary;
- `power_delta` across the swap;
- `repeatability`: the same swap repeated N times, with the cycle counts
  compared;
- `success_rate`, including rollback outcomes.

The first article's target is a single-digit-millisecond load for class S and a
sub-second load for class L, but those are `target` values until measured. The
published result is the measured distribution, not the target.

## Scheduling

- The compiler emits a **personality map** (node -> manifest) and a
  **reconfiguration schedule** (node, window, reason).
- The BMS executes the queue and refuses a swap that would violate the current
  schedule.
- There is no preemption inside a personality. A swap happens at a schedule
  boundary after drain.
- The fabric marks a draining or loading node unroutable; the compiler must not
  dispatch to it.
- A swap that misses its window is reported, not silently stretched.

## Failure and rollback

- A failed `VERIFY` returns the node to the previous known-good bitstream.
- A failed `ACTIVATE` triggers a watchdog reset and rollback.
- A node that cannot roll back is marked `FAULT` and removed from placement.
- Rollback is measured with the same metrics as a forward swap.

## Security

- Manifests are signed; the BMS verifies the signature and the content hash
  before load.
- Managed mode refuses unsigned bitstreams.
- The BMS records the running manifest identity and exposes it for attestation.
- A recovery image is retained for every node class.

## Non-claims

- No partial reconfiguration in the baseline.
- No zero-downtime claim. A full-device swap makes the node unavailable for a
  measured interval.
- No state-preservation claim. Personalities are assumed stateless at a swap
  boundary unless a future design explicitly adds state export.
- No claim that a swap is free because it is scheduled; the schedule pays for
  it in lost work.

## Open items

- Whether the first article supports state export for long-running
  personalities.
- Management-link bandwidth and its effect on `t_load`.
- Whether a dual-bank flash layout can shorten rollback.
- Whether class L has a viable open partial-reconfiguration path; until it
  does, the baseline does not depend on one.
