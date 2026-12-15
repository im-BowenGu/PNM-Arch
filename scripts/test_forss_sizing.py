#!/usr/bin/env python3
import json
import subprocess
import sys
import unittest

from forss_sizing import (
    CLASSES,
    DEFAULT_MGMT_LINK_GBPS,
    DEFAULT_PER_LINK_GBPS,
    chassis_envelope,
    pnm_reference,
    projected_link_budget,
    projected_link_budget_row,
    projected_swap_cost,
    required_link_count,
)


class ForssSizingTests(unittest.TestCase):
    def test_pnm_reference_round_trip_rate(self):
        ref = pnm_reference()
        self.assertAlmostEqual(ref.service_round_trips_per_s, 2.029e8, delta=0.01e8)
        self.assertEqual(ref.label, "derived")

    def test_class_m_64gb_envelope(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        env = chassis_envelope(m)
        self.assertEqual(env["capacity_tb"], 32.0)
        self.assertAlmostEqual(env["aggregate_bw_tbs"], 12.8, places=3)
        self.assertEqual(env["label"], "target")

    def test_projected_link_budget_scales_with_bandwidth(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        low = projected_link_budget(m, alpha=0.25)
        high = projected_link_budget(m, alpha=0.875)
        self.assertGreater(high.required_spine_gbps, low.required_spine_gbps)
        self.assertEqual(low.label, "projected")

    def test_all_classes_present(self):
        names = {c.name for c in CLASSES}
        self.assertEqual(names, {"S", "M", "L"})

    def test_required_link_count_ceils(self):
        self.assertEqual(required_link_count(250.0, 100.0), 3)
        self.assertEqual(required_link_count(200.0, 100.0), 2)
        self.assertEqual(required_link_count(0.0, 100.0), 0)

    def test_projected_link_budget_row_has_link_count_and_labels(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        row = projected_link_budget_row(m, alpha=0.25, per_link_gbps=100.0)
        self.assertEqual(row.name, "FORSS class M")
        self.assertEqual(row.payload_bytes, 11264)
        self.assertAlmostEqual(row.alpha, 0.25)
        self.assertAlmostEqual(row.required_spine_gbps, 6.25, places=6)
        self.assertEqual(row.per_link_gbps, 100.0)
        self.assertEqual(row.required_links, 1)
        self.assertEqual(row.label, "projected")
        self.assertEqual(row.per_link_label, "target-assumption")

    def test_projected_link_budget_row_scales_links_with_per_link_rate(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        fast = projected_link_budget_row(m, alpha=0.875, per_link_gbps=100.0)
        slow = projected_link_budget_row(m, alpha=0.875, per_link_gbps=10.0)
        self.assertEqual(fast.required_links, 1)
        self.assertEqual(slow.required_links, 3)
        self.assertGreater(slow.required_links, fast.required_links)

    def test_projected_swap_cost_model(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        swap = projected_swap_cost(
            m,
            bitstream_mb=80.0,
            mgmt_link_gbps=1.0,
            verify_rate_mb_per_s=500.0,
            activate_ms=50.0,
            resume_ms=10.0,
        )
        self.assertEqual(swap.name, "FORSS class M")
        self.assertAlmostEqual(swap.load_ms, 640.0, places=6)
        self.assertAlmostEqual(swap.verify_ms, 160.0, places=6)
        self.assertAlmostEqual(swap.activate_ms, 50.0, places=6)
        self.assertAlmostEqual(swap.resume_ms, 10.0, places=6)
        self.assertAlmostEqual(swap.total_ms, 860.0, places=6)
        self.assertEqual(swap.label, "projected")
        self.assertEqual(swap.assumption_label, "projected-assumption")

    def test_swap_cost_scales_with_mgmt_link_rate(self):
        m = [c for c in CLASSES if c.name == "M"][0]
        slow = projected_swap_cost(m, bitstream_mb=80.0, mgmt_link_gbps=1.0)
        fast = projected_swap_cost(m, bitstream_mb=80.0, mgmt_link_gbps=10.0)
        self.assertGreater(slow.load_ms, fast.load_ms)
        self.assertEqual(slow.verify_ms, fast.verify_ms)  # verify is local, not link-bound

    def test_json_output_contains_new_models(self):
        from pathlib import Path

        repo = Path(__file__).resolve().parents[1]
        proc = subprocess.run(
            [sys.executable, str(repo / "scripts" / "forss_sizing.py"), "--json"],
            cwd=repo,
            capture_output=True,
            text=True,
            check=True,
        )
        payload = json.loads(proc.stdout)
        self.assertIn("class_link_budget_rows", payload)
        self.assertIn("swap_costs", payload)
        self.assertIn("assumptions", payload)
        row = payload["class_link_budget_rows"][0]
        for key in ["alpha", "payload_bytes", "required_spine_gbps", "required_links", "per_link_gbps", "label"]:
            self.assertIn(key, row)
        self.assertEqual(row["label"], "projected")
        self.assertEqual(row["per_link_label"], "target-assumption")
        swap = payload["swap_costs"][0]
        for key in ["load_ms", "verify_ms", "activate_ms", "resume_ms", "total_ms", "bitstream_mb", "mgmt_link_gbps", "label"]:
            self.assertIn(key, swap)
        self.assertEqual(swap["label"], "projected")
        self.assertEqual(payload["assumptions"]["per_link_gbps"], DEFAULT_PER_LINK_GBPS)
        self.assertEqual(payload["assumptions"]["mgmt_link_gbps"], DEFAULT_MGMT_LINK_GBPS)
        # existing fields remain
        self.assertIn("class_link_budgets", payload)
        self.assertIn("chassis_envelopes", payload)
        self.assertIn("pnm_reference", payload)


if __name__ == "__main__":
    unittest.main()
