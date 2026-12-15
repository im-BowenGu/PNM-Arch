# FORSS reconfiguration scheduler

Status: draft scheduler contract. This document defines the deterministic
scheduler interface and the schedule artifact it emits. It does not report
measured swap timing; any timing values in examples or plans are `target`,
`derived`, or `projected` until a named gate measures them.

## Purpose

Decision [0003](decisions/0003-reconfiguration.md) makes reconfiguration a
scheduled event: the compiler places it, the BMS executes it, and the cost is
accounted for like any other resource. This document defines the scheduler that
turns a set of requested personality swaps into a deterministic schedule JSON
that the BMS can execute.

The scheduler is a planning component. It does not load bitstreams, touch
hardware, or claim that a planned swap succeeded. The BMS reports actual swap
outcomes using the same fields.

## Inputs

The scheduler accepts one planning request containing:

| Input | Required | Meaning |
| --- | --- | --- |
| `personality_map` | yes | Current node -> personality assignment at schedule epoch (`t=0`). |
| `node_availability` | yes | Per-node availability window (`available_from_ms`, `available_until_ms`). A node absent from availability is not schedulable. |
| `swap_cost_model` | yes | Planning estimates for `quiesce`, `drain`, `load`, `verify`, `activate`, `resume` by node or by class. Every cost entry carries a label (`derived`, `target`, or `projected`). |
| `workload_windows` | yes | Per-node busy windows. A swap boundary may not be placed inside a workload window; the scheduler delays the swap until the next legal boundary. |
| `requested_swaps` | yes | Requested swaps: node, target personality/version, reason, optional deadline. |

Rules:

- Node identity is the BMS node ID from [0004](decisions/0004-bms.md).
- Personality identity is the manifest `id` and `version` from
  [0003](decisions/0003-reconfiguration.md).
- A cost model entry may select by `node` or by `class`; an explicit node
  entry takes precedence over a class entry.
- Workload windows are planning constraints supplied by the compiler/runtime.
  They are not permission to dispatch to an unroutable node.
- The request is rejected if a requested node is unknown, unavailable, has no
  cost model, or already has a requested swap in the same request (one
  in-flight swap per node).

## Output

The scheduler emits one deterministic JSON document conforming to
[`artifacts/schedule.schema.json`](artifacts/schedule.schema.json) with
`schema: "forss.reconfiguration-schedule/v0"`.

Top-level fields:

| Field | Meaning |
| --- | --- |
| `schema` | Schedule schema identifier. |
| `label` | Whole-schedule label: `derived`, `target`, or `projected`. A plan is not a measured result. |
| `inputs` | Echo of the planning inputs used to produce the schedule. |
| `schedule` | Ordered swap entries. |
| `invariants` | Contract invariants asserted by the scheduler. |
| `metrics` | Aggregate planning metrics. |

Each schedule entry contains:

| Field | Meaning |
| --- | --- |
| `index` | Deterministic position in execution order (0-based). |
| `node` | Target node. |
| `from` | Current personality (`id`, `version`) at planning time. |
| `to` | Requested personality (`id`, `version`). |
| `reason` | Operator/compiler-supplied reason string. |
| `windows` | Planned `quiesce`, `drain`, `load`, `verify`, `activate`, `resume` windows. |
| `unroutable` | Window where the fabric must not dispatch to the node. |
| `rollback` | Contingent rollback plan executed on `verify_failure`. |
| `metrics` | Per-swap planning metrics. |

### Deterministic ordering

For identical inputs, the scheduler emits byte-identical logical output (same
entry order and same window values). Ordering is:

1. ascending `start_ms` (after workload-window and availability placement);
2. ascending node ID (lexicographic, stable tie-break);
3. ascending request index (stable tie-break).

The scheduler does not reorder swaps for the same node; a node may have at most
one swap in a request.

## Invariants

The emitted schedule must satisfy these invariants:

| Invariant | Meaning |
| --- | --- |
| `no_dispatch_to_draining_or_loading_node` | The `unroutable` window covers `quiesce` through `resume` on the success path. The fabric/compiler must not dispatch to a node in that window. |
| `one_inflight_swap_per_node` | A node has no overlapping swap windows. The scheduler rejects requests that would create overlap. |
| `rollback_on_verify_failure` | Every entry contains a rollback plan. On verify failure the BMS restores the previous known-good bitstream using the rollback windows and keeps the node unroutable until rollback resume completes. |
| `deterministic_ordering` | Identical inputs produce identical schedule ordering and window placement. |

Additional invariants enforced by the mock scheduler:

- No swap window may overlap a workload window for the same node.
- No swap window may start before node availability or end after node
  availability.
- `load` begins only after `drain` ends.
- `activate` begins only after `verify` ends.
- The success-path `unroutable.end_ms` equals `resume.end_ms`.
- The rollback path keeps the node unroutable until rollback `resume.end_ms`.

## Rollback

Rollback is planned, not exceptional control flow. If `VERIFY` fails, the BMS
executes:

```
VERIFY(fail) -> LOAD(previous known-good) -> VERIFY -> ACTIVATE -> RESUME
```

The schedule carries the rollback windows for this path. Rollback cost uses the
same swap cost model as a forward swap. A failed activate or a node that cannot
roll back is outside this scheduler's scope and is handled by the BMS fault
path in [0004](decisions/0004-bms.md).

## Metrics emitted

Per-entry metrics (planned):

| Metric | Meaning |
| --- | --- |
| `swap_total_ms` | `resume.end_ms - quiesce.start_ms` on the success path. |
| `unroutable_ms` | Duration the node is not dispatchable on the success path. |
| `label` | `derived`, `target`, or `projected`. |

Aggregate metrics:

| Metric | Meaning |
| --- | --- |
| `swap_count` | Number of schedule entries. |
| `max_unroutable_ms` | Maximum per-node unroutable duration in the schedule. |
| `total_unroutable_node_ms` | Sum of per-entry unroutable durations. |
| `label` | `derived`, `target`, or `projected`. |

Runtime swap reports (emitted by BMS, not by this planner) should additionally
record the measured fields named in [0003](decisions/0003-reconfiguration.md):
`t_quiesce`, `t_drain`, `t_load`, `t_verify`, `t_activate`, `t_resume`,
`lost_cycles`, `power_delta`, repeatability, and success/rollback outcome.
Those fields are `measured` only when produced by a named gate artifact.

## BMS handoff

The compiler emits the schedule; the BMS executes it:

1. BMS validates the schedule schema and invariants.
2. BMS refuses execution if the running personality map does not match
   `inputs.personality_map`.
3. BMS marks nodes unroutable at `unroutable.start_ms` and admits no new work.
4. BMS executes lifecycle phases in order and records measured timings.
5. BMS executes the rollback plan on verify failure.
6. BMS reports completion, miss, or rollback; it does not silently stretch a
   missed window.

## Non-claims

- This is a planning contract and a deterministic mock scheduler, not a
  production BMS scheduler.
- No measured swap timings are claimed here.
- No partial reconfiguration, preemption, or state-preservation claim.
- No guarantee that a planned schedule is feasible under failures outside the
  stated rollback path.
