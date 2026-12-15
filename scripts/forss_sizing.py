#!/usr/bin/env python3
"""FORSS first-order sizing model.

This model emits *projected* numbers from stated inputs. It does not emit
measured results. Run it to reproduce the PNM link-budget reference point and
to compute class S/M/L target envelopes.

Usage:
    python3 scripts/forss_sizing.py
    python3 scripts/forss_sizing.py --json
"""

from __future__ import annotations

import argparse
import json
import math
from dataclasses import asdict, dataclass


@dataclass(frozen=True)
class NodeClass:
    name: str
    memory_gb: int
    node_bw_gbps: float
    node_peak_gops_int8: float
    node_power_w: float
    label: str = "target"


@dataclass(frozen=True)
class LinkBudget:
    name: str
    node_bw_gbps: float
    payload_bytes: int
    alpha: float
    service_round_trips_per_s: float
    required_spine_gbps: float
    label: str


@dataclass(frozen=True)
class LinkBudgetRow:
    name: str
    node_bw_gbps: float
    payload_bytes: int
    alpha: float
    service_round_trips_per_s: float
    required_spine_gbps: float
    per_link_gbps: float
    required_links: int
    label: str
    per_link_label: str = "target-assumption"


@dataclass(frozen=True)
class SwapCost:
    name: str
    bitstream_mb: float
    mgmt_link_gbps: float
    verify_rate_mb_per_s: float
    load_ms: float
    verify_ms: float
    activate_ms: float
    resume_ms: float
    total_ms: float
    label: str
    assumption_label: str = "projected-assumption"


CLASSES = [
    NodeClass("S", 8, 12.8, 60.0, 8.0),
    NodeClass("M", 64, 25.0, 285.0, 17.5),
    NodeClass("L", 64, 25.0, 1000.0, 32.0),
]

# Assumed per-link data rate for planning (target assumption, not measured).
DEFAULT_PER_LINK_GBPS = 100.0
# Assumed management-link rate for personality swap planning (target assumption).
DEFAULT_MGMT_LINK_GBPS = 1.0
# Assumed local bitstream verify throughput (projected assumption, not measured).
DEFAULT_VERIFY_RATE_MB_PER_S = 500.0
# Assumed activation/resume planning constants (projected assumptions, not measured).
DEFAULT_ACTIVATE_MS = 50.0
DEFAULT_RESUME_MS = 10.0
# Planning bitstream sizes per class (projected assumptions, not measured).
DEFAULT_BITSTREAM_MB = {
    "S": 20.0,
    "M": 80.0,
    "L": 120.0,
}


def spine_gbps(alpha: float, payload_bytes: int, round_trips_per_s: float) -> float:
    """R = B / (alpha * S) => B = alpha * S * R. Returns GB/s."""
    return alpha * payload_bytes * round_trips_per_s / 1e9


def pnm_reference() -> LinkBudget:
    # PNM reference from docs/forss/decisions/0002-link-budget.md:
    # S = 11,264 B, B ~= 2 TB/s per direction, alpha = 7/8.
    alpha = 7 / 8
    payload = 11264
    b_gbps = 2000.0
    r = (b_gbps * 1e9) / (alpha * payload)
    return LinkBudget(
        name="PNM reference",
        node_bw_gbps=512.0,
        payload_bytes=payload,
        alpha=alpha,
        service_round_trips_per_s=r,
        required_spine_gbps=b_gbps,
        label="derived",
    )


def projected_link_budget(node: NodeClass, payload_bytes: int = 11264, alpha: float = 0.25) -> LinkBudget:
    """Project spine bandwidth from node service rate.

    The service rate is bounded by node memory bandwidth: one round trip moves
    payload_bytes across the node boundary, so R <= node_bw / payload_bytes.
    This is a sizing upper bound, not a measured service rate.
    """
    service_r = (node.node_bw_gbps * 1e9) / payload_bytes
    b = spine_gbps(alpha, payload_bytes, service_r)
    return LinkBudget(
        name=f"FORSS class {node.name}",
        node_bw_gbps=node.node_bw_gbps,
        payload_bytes=payload_bytes,
        alpha=alpha,
        service_round_trips_per_s=service_r,
        required_spine_gbps=b,
        label="projected",
    )


def required_link_count(required_spine_gbps: float, per_link_gbps: float) -> int:
    """Return the minimum whole-link count for a required spine bandwidth."""
    if per_link_gbps <= 0:
        raise ValueError("per_link_gbps must be positive")
    if required_spine_gbps <= 0:
        return 0
    return int(math.ceil(required_spine_gbps / per_link_gbps))


def projected_link_budget_row(
    node: NodeClass,
    payload_bytes: int = 11264,
    alpha: float = 0.25,
    per_link_gbps: float = DEFAULT_PER_LINK_GBPS,
) -> LinkBudgetRow:
    """Project per-class link-budget row including link count (projected)."""
    b = projected_link_budget(node, payload_bytes=payload_bytes, alpha=alpha)
    links = required_link_count(b.required_spine_gbps, per_link_gbps)
    return LinkBudgetRow(
        name=b.name,
        node_bw_gbps=b.node_bw_gbps,
        payload_bytes=b.payload_bytes,
        alpha=b.alpha,
        service_round_trips_per_s=b.service_round_trips_per_s,
        required_spine_gbps=b.required_spine_gbps,
        per_link_gbps=per_link_gbps,
        required_links=links,
        label="projected",
        per_link_label="target-assumption",
    )


def projected_swap_cost(
    node: NodeClass,
    bitstream_mb: float | None = None,
    mgmt_link_gbps: float = DEFAULT_MGMT_LINK_GBPS,
    verify_rate_mb_per_s: float = DEFAULT_VERIFY_RATE_MB_PER_S,
    activate_ms: float = DEFAULT_ACTIVATE_MS,
    resume_ms: float = DEFAULT_RESUME_MS,
) -> SwapCost:
    """Project personality swap cost (load/verify/activate/resume).

    All inputs are planning assumptions; output is projected, not measured.
    """
    if bitstream_mb is None:
        bitstream_mb = DEFAULT_BITSTREAM_MB[node.name]
    if mgmt_link_gbps <= 0:
        raise ValueError("mgmt_link_gbps must be positive")
    if verify_rate_mb_per_s <= 0:
        raise ValueError("verify_rate_mb_per_s must be positive")
    load_ms = (bitstream_mb * 8.0) / mgmt_link_gbps
    verify_ms = (bitstream_mb / verify_rate_mb_per_s) * 1000.0
    total_ms = load_ms + verify_ms + activate_ms + resume_ms
    return SwapCost(
        name=f"FORSS class {node.name}",
        bitstream_mb=bitstream_mb,
        mgmt_link_gbps=mgmt_link_gbps,
        verify_rate_mb_per_s=verify_rate_mb_per_s,
        load_ms=load_ms,
        verify_ms=verify_ms,
        activate_ms=activate_ms,
        resume_ms=resume_ms,
        total_ms=total_ms,
        label="projected",
        assumption_label="projected-assumption",
    )


def chassis_envelope(node: NodeClass, nodes: int = 512) -> dict[str, object]:
    return {
        "class": node.name,
        "nodes": nodes,
        "capacity_tb": node.memory_gb * nodes / 1024,
        "aggregate_bw_tbs": node.node_bw_gbps * nodes / 1000.0,
        "aggregate_peak_tops_int8": node.node_peak_gops_int8 * nodes / 1000.0,
        "chassis_power_kw": node.node_power_w * nodes / 1000.0,
        "label": "target",
    }


def render_text() -> str:
    lines: list[str] = []
    ref = pnm_reference()
    lines.append("FORSS sizing model (projected/derived; no measured FORSS results)")
    lines.append("")
    lines.append("PNM reference (derived from documented inputs):")
    lines.append(
        f"  S={ref.payload_bytes} B alpha={ref.alpha:.3f} B={ref.required_spine_gbps:.0f} GB/s => R={ref.service_round_trips_per_s:.3e} round trips/s [{ref.label}]"
    )
    lines.append("")
    lines.append("Projected class link budgets (sized from node memory BW, not measured service rate):")
    for node in CLASSES:
        for alpha in (0.25, 7 / 8):
            b = projected_link_budget(node, alpha=alpha)
            lines.append(
                f"  class {node.name}: node_bw={node.node_bw_gbps:.1f} GB/s alpha={alpha:.3f} S={b.payload_bytes} B => R={b.service_round_trips_per_s:.3e} rt/s, spine B={b.required_spine_gbps:.2f} GB/s [{b.label}]"
            )
    lines.append("")
    lines.append(
        f"Projected per-class link-budget rows (per-link rate is a target assumption, not measured): per_link={DEFAULT_PER_LINK_GBPS:.0f} GB/s"
    )
    for node in CLASSES:
        for alpha in (0.25, 7 / 8):
            row = projected_link_budget_row(node, alpha=alpha)
            lines.append(
                f"  class {node.name}: alpha={row.alpha:.3f} S={row.payload_bytes} B spine B={row.required_spine_gbps:.2f} GB/s per_link={row.per_link_gbps:.0f} GB/s links={row.required_links} [{row.label}, per-link {row.per_link_label}]"
            )
    lines.append("")
    lines.append("Projected swap-cost planning model (assumptions, not measured):")
    for node in CLASSES:
        s = projected_swap_cost(node)
        lines.append(
            f"  class {node.name}: bitstream={s.bitstream_mb:.0f} MB mgmt={s.mgmt_link_gbps:.2f} GB/s verify={s.verify_rate_mb_per_s:.0f} MB/s => load={s.load_ms:.1f} ms verify={s.verify_ms:.1f} ms activate={s.activate_ms:.1f} ms resume={s.resume_ms:.1f} ms total={s.total_ms:.1f} ms [{s.label}]"
        )
    lines.append("")
    lines.append("512-node envelope (target):")
    for node in CLASSES:
        env = chassis_envelope(node)
        lines.append(
            f"  class {env['class']}: capacity={env['capacity_tb']:.1f} TB aggregate_bw={env['aggregate_bw_tbs']:.2f} TB/s peak={env['aggregate_peak_tops_int8']:.2f} TOPS power={env['chassis_power_kw']:.2f} kW [{env['label']}]"
        )
    lines.append("")
    lines.append("Note: class M link budget must be derived from measured node service rate at Gate 1/2.")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    payload = {
        "label": "projected",
        "pnm_reference": asdict(pnm_reference()),
        "class_link_budgets": [
            asdict(projected_link_budget(node, alpha=alpha))
            for node in CLASSES
            for alpha in (0.25, 7 / 8)
        ],
        "class_link_budget_rows": [
            asdict(projected_link_budget_row(node, alpha=alpha))
            for node in CLASSES
            for alpha in (0.25, 7 / 8)
        ],
        "swap_costs": [asdict(projected_swap_cost(node)) for node in CLASSES],
        "chassis_envelopes": [chassis_envelope(node) for node in CLASSES],
        "assumptions": {
            "per_link_gbps": DEFAULT_PER_LINK_GBPS,
            "per_link_label": "target-assumption",
            "mgmt_link_gbps": DEFAULT_MGMT_LINK_GBPS,
            "verify_rate_mb_per_s": DEFAULT_VERIFY_RATE_MB_PER_S,
            "activate_ms": DEFAULT_ACTIVATE_MS,
            "resume_ms": DEFAULT_RESUME_MS,
            "bitstream_mb": DEFAULT_BITSTREAM_MB,
            "label": "projected-assumption",
        },
    }
    if args.json:
        print(json.dumps(payload, indent=2, sort_keys=True))
    else:
        print(render_text())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
