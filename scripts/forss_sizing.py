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


CLASSES = [
    NodeClass("S", 8, 12.8, 60.0, 8.0),
    NodeClass("M", 64, 25.0, 285.0, 17.5),
    NodeClass("L", 64, 25.0, 1000.0, 32.0),
]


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
        "chassis_envelopes": [chassis_envelope(node) for node in CLASSES],
    }
    if args.json:
        print(json.dumps(payload, indent=2, sort_keys=True))
    else:
        print(render_text())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
