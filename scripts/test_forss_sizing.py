#!/usr/bin/env python3
import unittest

from forss_sizing import CLASSES, chassis_envelope, pnm_reference, projected_link_budget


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


if __name__ == "__main__":
    unittest.main()
