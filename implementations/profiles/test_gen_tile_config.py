#!/usr/bin/env python3
"""Unit tests for the OpenTile config-image generator.

Run from the repository root:

  python3 -m unittest discover -s implementations/profiles \
    -p 'test_gen_tile_config.py' -v
"""

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_tile_config as gen  # noqa: E402


def small_spec(op="ternary"):
    return {
        "N": 2,
        "EFF": 2,
        "op": op,
        "weights": {
            "mode": "explicit",
            "wu": [0x01, 0x02, 0x01, 0x01],
            "wd": [0x01, 0x01, 0x02, 0x01],
        },
        "hidden": {"mode": "explicit", "values": [0x01, 0x02]},
    }


class SpecValidationTests(unittest.TestCase):
    def test_bad_op(self):
        spec = small_spec()
        spec["op"] = "int8"
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)

    def test_nonpositive_shape(self):
        for field in ("N", "EFF"):
            spec = small_spec()
            spec[field] = 0
            with self.assertRaises(gen.SpecError):
                gen.build_image(spec)

    def test_wrong_weight_counts(self):
        spec = small_spec()
        spec["weights"]["wu"] = [0x01]
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)

        spec = small_spec()
        spec["weights"]["wd"] = [0x01]
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)

    def test_weight_out_of_range(self):
        spec = small_spec()
        spec["weights"]["wu"][0] = 0x100
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)

    def test_short_memory_depth(self):
        spec = small_spec()
        spec["mem_depth"] = 3  # needs 2*N*EFF = 4
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)

    def test_unknown_pattern(self):
        spec = small_spec()
        spec["weights"] = {"mode": "pattern", "pattern": "nope"}
        with self.assertRaises(gen.SpecError):
            gen.build_image(spec)


class ImageTests(unittest.TestCase):
    def test_hex_length_and_order(self):
        image = gen.build_image(small_spec())
        self.assertEqual(image["weights"],
                         [0x01, 0x02, 0x01, 0x01,
                          0x01, 0x01, 0x02, 0x01])
        self.assertEqual(image["hidden"], [0x01, 0x02])
        self.assertEqual(image["config_word"], 0x02)

        with tempfile.TemporaryDirectory() as tmp:
            gen.write_image(image, tmp)
            weights = (Path(tmp) / "weights.hex").read_text().splitlines()
            config = (Path(tmp) / "config.hex").read_text().splitlines()
            hidden = (Path(tmp) / "hidden.hex").read_text().splitlines()

        self.assertEqual(weights, ["01", "02", "01", "01",
                                   "01", "01", "02", "01"])
        self.assertEqual(config, ["02"])
        self.assertEqual(hidden, ["01", "02"])
        self.assertEqual(len(weights), 2 * image["N"] * image["EFF"])

    def test_hand_computed_ternary(self):
        image = gen.build_image(small_spec("ternary"))
        # gate[0] = 1*1 + (-1)*2 = -1 = 0xff
        # gate[1] = 1*1 + 1*2 = 3 = 0x03
        # act = [0xff (-1), 0x03 (3)]
        # out[0] = 1*(-1) + 1*3 = 2 = 0x02
        # out[1] = (-1)*(-1) + 1*3 = 4 = 0x04
        self.assertEqual(image["gate"], [0xFF, 0x03])
        self.assertEqual(image["act"], [0xFF, 0x03])
        self.assertEqual(image["out"], [0x02, 0x04])
        self.assertEqual(image["config_word"], 0x02)

    def test_hand_computed_binpres(self):
        image = gen.build_image(small_spec("binpres"))
        # Every weight byte is nonzero: gate = [1+2, 1+2] = [3, 3].
        # out = [1*3 + 1*3, 1*3 + 1*3] = [6, 6].
        self.assertEqual(image["gate"], [0x03, 0x03])
        self.assertEqual(image["act"], [0x03, 0x03])
        self.assertEqual(image["out"], [0x06, 0x06])
        self.assertEqual(image["config_word"], 0x03)
        self.assertEqual(image["op_binpres"], 1)

    def test_pattern_is_deterministic_and_bench_compatible(self):
        spec = {
            "N": 4,
            "EFF": 2,
            "weights": {"mode": "pattern", "pattern": "bench"},
            "hidden": {"mode": "pattern", "pattern": "bench"},
        }
        a = gen.build_image(spec)
        b = gen.build_image(spec)
        self.assertEqual(a["weights"], b["weights"])
        self.assertEqual(a["hidden"], b["hidden"])
        # Original MODE 0 gate pattern is 01,02,00; down pattern 01,02,01.
        self.assertEqual(a["weights"][:3], [0x01, 0x02, 0x00])
        self.assertEqual(a["weights"][a["N"] * a["EFF"]:][:3],
                         [0x01, 0x02, 0x01])

    def test_expected_header_has_every_row(self):
        image = gen.build_image(small_spec())
        text = gen.expected_header(image)
        self.assertIn("localparam integer IMG_N = 2;", text)
        self.assertIn("localparam integer IMG_EFF = 2;", text)
        self.assertIn("localparam [7:0] IMG_CFG_WORD = 8'h02;", text)
        self.assertIn("0: img_expected_gate = 8'hff;", text)
        self.assertIn("0: img_expected_out = 8'h02;", text)
        self.assertIn("1: img_expected_out = 8'h04;", text)

    def test_json_round_trip(self):
        with tempfile.TemporaryDirectory() as tmp:
            spec_path = Path(tmp) / "spec.json"
            spec_path.write_text(json.dumps(small_spec()))
            out = Path(tmp) / "image"
            self.assertEqual(gen.main(["--spec", str(spec_path),
                                       "--out", str(out), "--quiet"]), 0)
            for name in ("weights.hex", "hidden.hex", "config.hex",
                         "expected.vh"):
                self.assertTrue((out / name).is_file(), name)


if __name__ == "__main__":
    unittest.main()
