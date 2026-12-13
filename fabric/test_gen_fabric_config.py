#!/usr/bin/env python3
"""Unit tests for fabric/gen_fabric_config.py.

Run from the repository root:
  python3 -m unittest discover -s fabric -p 'test_gen_fabric_config.py' -v
"""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import gen_fabric_config as g  # noqa: E402

SPEC_PATH = HERE / "specs" / "adder_2x2.json"
SPEC4_PATH = HERE / "specs" / "adder4_4x4.json"
SPEC_PIPE_PATH = HERE / "specs" / "adder_2x2_pipe.json"
SPEC4_PIPE_PATH = HERE / "specs" / "adder4_4x4_pipe.json"
SPEC_PIPE_ROUTE_PATH = HERE / "specs" / "adder_2x2_pipe_route.json"
SPEC4_PIPE_ROUTE_PATH = HERE / "specs" / "adder4_4x4_pipe_route.json"
SPEC_SPARSE_PATH = HERE / "specs" / "adder_2x2_sparse.json"
SPEC4_SPARSE_PATH = HERE / "specs" / "adder4_4x4_sparse.json"
SPEC8_8X4_PATH = HERE / "specs" / "adder8_8x4_sparse.json"
SPEC8_8X8_PATH = HERE / "specs" / "adder8_8x8_sparse.json"
SPEC_SPARSE_PIPE_PATH = HERE / "specs" / "adder_2x2_sparse_pipe.json"
SPEC4_SPARSE_PIPE_PATH = HERE / "specs" / "adder4_4x4_sparse_pipe.json"
SPEC8_8X4_SPARSE_PIPE_PATH = HERE / "specs" / "adder8_8x4_sparse_pipe.json"
SPEC4_REGFB_COUNTER_PATH = HERE / "specs" / "counter4_4x4_regfb.json"
SPEC4_REGFB_FSM_PATH = HERE / "specs" / "fsm3_4x4_regfb.json"
SPEC_GEO_2X2_PATH = HERE / "specs" / "adder_2x2_geometric.json"
SPEC_GEO_4X4_PATH = HERE / "specs" / "adder4_4x4_geometric.json"
SPEC_GEO_8X4_PATH = HERE / "specs" / "adder8_8x4_geometric.json"
SPEC_GEO_PIPE_2X2_PATH = HERE / "specs" / "adder_2x2_geometric_pipe.json"
SPEC_GEO_PIPE_4X4_PATH = HERE / "specs" / "adder4_4x4_geometric_pipe.json"
SPEC_GEO_PIPE_8X4_PATH = HERE / "specs" / "adder8_8x4_geometric_pipe.json"


def load_spec() -> dict:
    return json.loads(SPEC_PATH.read_text())


def load_spec4() -> dict:
    return json.loads(SPEC4_PATH.read_text())


def load_spec_pipe() -> dict:
    return json.loads(SPEC_PIPE_PATH.read_text())


def load_spec4_pipe() -> dict:
    return json.loads(SPEC4_PIPE_PATH.read_text())


def load_spec_pipe_route() -> dict:
    return json.loads(SPEC_PIPE_ROUTE_PATH.read_text())


def load_spec4_pipe_route() -> dict:
    return json.loads(SPEC4_PIPE_ROUTE_PATH.read_text())


def load_spec_sparse() -> dict:
    return json.loads(SPEC_SPARSE_PATH.read_text())


def load_spec4_sparse() -> dict:
    return json.loads(SPEC4_SPARSE_PATH.read_text())


def load_spec8_8x4() -> dict:
    return json.loads(SPEC8_8X4_PATH.read_text())


def load_spec8_8x8() -> dict:
    return json.loads(SPEC8_8X8_PATH.read_text())


def load_spec_sparse_pipe() -> dict:
    return json.loads(SPEC_SPARSE_PIPE_PATH.read_text())


def load_spec4_sparse_pipe() -> dict:
    return json.loads(SPEC4_SPARSE_PIPE_PATH.read_text())


def load_spec8_8x4_sparse_pipe() -> dict:
    return json.loads(SPEC8_8X4_SPARSE_PIPE_PATH.read_text())


def load_spec4_regfb_counter() -> dict:
    return json.loads(SPEC4_REGFB_COUNTER_PATH.read_text())


def load_spec4_regfb_fsm() -> dict:
    return json.loads(SPEC4_REGFB_FSM_PATH.read_text())


def load_spec_geo_2x2() -> dict:
    return json.loads(SPEC_GEO_2X2_PATH.read_text())


def load_spec_geo_4x4() -> dict:
    return json.loads(SPEC_GEO_4X4_PATH.read_text())


def load_spec_geo_8x4() -> dict:
    return json.loads(SPEC_GEO_8X4_PATH.read_text())


def load_spec_geo_pipe_2x2() -> dict:
    return json.loads(SPEC_GEO_PIPE_2X2_PATH.read_text())


def load_spec_geo_pipe_4x4() -> dict:
    return json.loads(SPEC_GEO_PIPE_4X4_PATH.read_text())


def load_spec_geo_pipe_8x4() -> dict:
    return json.loads(SPEC_GEO_PIPE_8X4_PATH.read_text())


def combinational_eval(plan: dict, ext_values: dict[str, int]) -> dict[str, int]:
    """Evaluate a packed acyclic combinational fabric image in Python.

    Register-select fields are required to be 0 for this helper; the generated
    adder image is fully combinational.  The pool is recomputed until it
    settles, which is the same fixed point the Verilog continuous assignments
    reach for an acyclic graph.
    """
    layout = plan["layout"]
    decoded = g.decode_config(plan, plan["config"])
    ntiles = layout["ntiles"]
    pool_slots = layout["pool_slots"]

    ext = [ext_values[name] for name in plan["inputs"]]
    tile_vals = [0] * ntiles

    def pool_vector() -> list[int]:
        vals = list(ext) + list(tile_vals) + [0, 1]
        vals.extend([0] * (pool_slots - len(vals)))
        return vals

    def tile_pool(t: int) -> list[int]:
        if not plan["sparse"]:
            return pool_vector()
        local = list(ext)
        if plan.get("geometric"):
            candidates = g.geometric_candidates(
                t, layout["rows"], layout["cols"], plan["window"]
            )
            for j in range(layout["max_geo_taps"]):
                local.append(tile_vals[candidates[j]] if j < len(candidates) else 0)
        else:
            for w in range(plan["window"]):
                src = t - 1 - w
                local.append(tile_vals[src] if src >= 0 else 0)
        local.extend([0, 1])
        local.extend([0] * (layout["in_slots"] - len(local)))
        return local

    for _ in range(ntiles + 2):
        for t in range(ntiles):
            field = decoded["tiles"][t]
            if field["ff"]:
                raise AssertionError("combinational_eval does not model registered tiles")
            pool = tile_pool(t)
            index = 0
            for k, sel in enumerate(field["selects"]):
                index |= (pool[sel] & 1) << k
            tile_vals[t] = (field["lut"] >> index) & 1

    pool = pool_vector()
    return {
        name: pool[sel]
        for name, sel in zip(plan["outputs"], decoded["output_selects"])
    }


def eval_sparse_ordered(plan: dict, ext_values: dict[str, int]) -> list[int]:
    """Evaluate a sparse image in tile order (single pass, no fixed point).

    Sparse/local routing only exposes lower-index tiles, so a tile-order pass is
    exact.  Used for the larger 8-bit adder specs; the 16 used tiles sit along
    the carry chain and every spare tile is constant.
    """
    layout = plan["layout"]
    decoded = g.decode_config(plan, plan["config"])
    ext = [ext_values[name] for name in plan["inputs"]]
    tile_vals: list[int] = []
    for t in range(layout["ntiles"]):
        local = list(ext)
        if plan.get("geometric"):
            candidates = g.geometric_candidates(
                t, layout["rows"], layout["cols"], plan["window"]
            )
            for j in range(layout["max_geo_taps"]):
                local.append(tile_vals[candidates[j]] if j < len(candidates) else 0)
        else:
            for w in range(plan["window"]):
                src = t - 1 - w
                local.append(tile_vals[src] if src >= 0 else 0)
        local.extend([0, 1])
        field = decoded["tiles"][t]
        index = 0
        for k, sel in enumerate(field["selects"]):
            index |= (local[sel] & 1) << k
        tile_vals.append((field["lut"] >> index) & 1)
    pool = ext + tile_vals + [0, 1]
    return [pool[sel] for sel in decoded["output_selects"]]


def regfb_cycle(plan: dict, cycles: int, ext_values: dict[str, int] | None = None) -> list[dict[str, int]]:
    """Evaluate a REG_FEEDBACK image cycle by cycle.

    Models ``fpga_fabric.v`` with ``REG_FEEDBACK=1``: the taps start at zero
    after synchronous reset, the external outputs read the current taps, and
    each clock replaces the taps with the tile LUT outputs computed from the
    current taps and external inputs.  ``history[0]`` is the post-reset state;
    ``history[i]`` is the state after ``i`` clock edges.
    """
    layout = plan["layout"]
    decoded = g.decode_config(plan, plan["config"])
    ext = [
        (ext_values or {}).get(name, 0) for name in plan["inputs"]
    ]
    ntiles = layout["ntiles"]
    pool_slots = layout["pool_slots"]
    taps = [0] * ntiles
    history: list[dict[str, int]] = []

    for _ in range(cycles + 1):
        pool = list(ext) + list(taps) + [0, 1]
        pool.extend([0] * (pool_slots - len(pool)))
        history.append(
            {
                name: pool[sel]
                for name, sel in zip(plan["outputs"], decoded["output_selects"])
            }
        )

        next_taps = []
        for t in range(ntiles):
            field = decoded["tiles"][t]
            if field["ff"]:
                raise AssertionError(
                    "regfb_cycle expects state in the taps, not cfg[16] tile FFs"
                )
            index = 0
            for k, sel in enumerate(field["selects"]):
                index |= (pool[sel] & 1) << k
            next_taps.append((field["lut"] >> index) & 1)
        taps = next_taps

    return history


def adder8_inputs(value: int) -> tuple[dict[str, int], int]:
    """Build the spec input map and integer total for a 17-bit vector.

    The spec input order is a0,b0,a1,b1,...,a7,b7,cin: bit 2i is a_i, bit 2i+1
    is b_i, and bit 16 is cin.  Returns (ext_values, a + b + cin).
    """
    ext: dict[str, int] = {}
    a = b = 0
    for i in range(8):
        a |= ((value >> (2 * i)) & 1) << i
        b |= ((value >> (2 * i + 1)) & 1) << i
        ext[f"a{i}"] = (a >> i) & 1
        ext[f"b{i}"] = (b >> i) & 1
    cin = (value >> 16) & 1
    ext["cin"] = cin
    return ext, a + b + cin


class LayoutTests(unittest.TestCase):
    def test_default_2x2_layout(self):
        layout = g.fabric_layout(5, 2, 2, 3)
        self.assertEqual(layout["ntiles"], 4)
        self.assertEqual(layout["pool_n"], 5 + 4 + 2)
        self.assertEqual(layout["sel_w"], 4)  # 11 sources -> 4 bits, 5 reserved slots
        self.assertEqual(layout["pool_slots"], 16)
        self.assertEqual(layout["tile_cfg_w"], 17 + 4 * 4)
        self.assertEqual(layout["config_w"], 4 * 33 + 3 * 4)
        self.assertEqual(layout["config_w"], 144)
        self.assertEqual(layout["hex_digits"], 36)

    def test_clog2(self):
        self.assertEqual(g.clog2(1), 0)
        self.assertEqual(g.clog2(2), 1)
        self.assertEqual(g.clog2(3), 2)
        self.assertEqual(g.clog2(8), 3)
        self.assertEqual(g.clog2(9), 4)

    def test_pool_order(self):
        inputs = ["a0", "b0", "a1", "b1", "cin"]
        tiles = ["t0", "t1", "t2", "t3"]
        pool = g.pool_names(inputs, tiles)
        self.assertEqual(pool[0], "a0")
        self.assertEqual(pool[4], "cin")
        self.assertEqual(pool[5], "t0")
        self.assertEqual(pool[8], "t3")
        self.assertEqual(pool[9], "zero")
        self.assertEqual(pool[10], "one")


class ParseLutTests(unittest.TestCase):
    def test_forms_agree(self):
        # bit k = 1 for odd k
        bits = [k & 1 for k in range(16)]
        self.assertEqual(g.parse_lut(bits), 0xAAAA)
        self.assertEqual(g.parse_lut("0xaaaa"), 0xAAAA)
        self.assertEqual(g.parse_lut(0xAAAA), 0xAAAA)

    def test_rejects_bad_values(self):
        for bad in (-1, 0x10000, "zz", "0x10000", [0] * 15, [0] * 17, [2] + [0] * 15):
            with self.subTest(bad=bad):
                with self.assertRaises(g.ConfigError):
                    g.parse_lut(bad)


class AdderMappingTests(unittest.TestCase):
    def setUp(self):
        self.spec = load_spec()
        self.plan = g.build_config(self.spec)
        self.layout = self.plan["layout"]

    def test_checked_in_config_fields(self):
        decoded = g.decode_config(self.plan, self.plan["config"])
        self.assertEqual(
            [t["lut"] for t in decoded["tiles"]],
            [0x9696, 0xE8E8, 0x9696, 0xE8E8],
        )
        self.assertEqual([t["ff"] for t in decoded["tiles"]], [0, 0, 0, 0])
        self.assertEqual(
            [t["selects"] for t in decoded["tiles"]],
            [
                [0, 1, 4, 9],  # a0, b0, cin, zero
                [0, 1, 4, 9],
                [2, 3, 6, 9],  # a1, b1, t1_c1, zero
                [2, 3, 6, 9],
            ],
        )
        self.assertEqual(decoded["output_selects"], [5, 7, 8])  # t0_s0, t2_s1, t3_cout
        self.assertEqual(self.layout["config_w"], 144)
        self.assertEqual(self.plan["config"].bit_length() <= 144, True)

    def test_lut_truth_tables_match_adder_functions(self):
        # Index k = {i3,i2,i1,i0}; the fourth input is zero in this mapping.
        xor3 = g.parse_lut([0, 1, 1, 0, 1, 0, 0, 1] * 2)
        majority3 = g.parse_lut([0, 0, 0, 1, 0, 1, 1, 1] * 2)
        self.assertEqual(xor3, 0x9696)
        self.assertEqual(majority3, 0xE8E8)
        self.assertEqual(self.plan["tiles"][0]["lut"], xor3)
        self.assertEqual(self.plan["tiles"][1]["lut"], majority3)

    def test_exhaustive_adder_equivalence(self):
        for value in range(32):
            a0 = (value >> 0) & 1
            b0 = (value >> 1) & 1
            a1 = (value >> 2) & 1
            b1 = (value >> 3) & 1
            cin = (value >> 4) & 1
            outs = combinational_eval(
                self.plan,
                {"a0": a0, "b0": b0, "a1": a1, "b1": b1, "cin": cin},
            )
            total = a0 + b0 + cin + 2 * a1 + 2 * b1
            self.assertEqual(outs["s0"], total & 1, msg=f"value={value}")
            self.assertEqual(outs["s1"], (total >> 1) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 2) & 1, msg=f"value={value}")

    def test_config_hex_is_bit_identical(self):
        expected = "875963274744b1925a5a5041d1d128209696"
        self.assertEqual(f"{self.plan['config']:036x}", expected)
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(self.plan, Path(tmp), str(SPEC_PATH))
            self.assertEqual(paths["hex"].read_text().strip(), expected)

    def test_config_hex_and_header(self):
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(self.plan, Path(tmp), str(SPEC_PATH))
            hex_text = paths["hex"].read_text().strip()
            self.assertEqual(len(hex_text), 36)
            self.assertEqual(int(hex_text, 16), self.plan["config"])

            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_CONFIG_W = 144;", header)
            self.assertIn("localparam [FABRIC_CONFIG_W-1:0] FABRIC_CONFIG = 144'h", header)
            self.assertIn("T1 t1_c1", header)
            self.assertIn("cout", header)

            map_text = paths["map"].read_text()
            self.assertIn("shape:      2x2 = 4 LUT4+FF tiles", map_text)
            self.assertIn("s0     = t0_s0", map_text)
            self.assertIn("s1     = t2_s1", map_text)
            self.assertIn("cout   = t3_cout", map_text)


class BitstreamTests(unittest.TestCase):
    def test_bitstream_is_lsb_first_and_matches_packed_config(self):
        plan = g.build_config(load_spec())
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC_PATH))
            lines = paths["bits"].read_text().splitlines()
            self.assertEqual(len(lines), plan["layout"]["config_w"])
            self.assertEqual(len(lines), 144)
            self.assertTrue(set(lines).issubset({"0", "1"}))
            # Line i is config bit i: reconstructing from MSB to LSB requires
            # reversing the line order.
            rebuilt = int("".join(reversed(lines)), 2)
            self.assertEqual(rebuilt, plan["config"])
            self.assertEqual(lines[0], "0")
            self.assertEqual(lines[16], f"{(plan['config'] >> 16) & 1}")

    def test_bitstream_4x4_length_and_order(self):
        plan = g.build_config(load_spec4())
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC4_PATH))
            lines = paths["bits"].read_text().splitlines()
            self.assertEqual(plan["layout"]["config_w"], 617)
            self.assertEqual(len(lines), 617)
            self.assertEqual(int("".join(reversed(lines)), 2), plan["config"])
            # Changing one high field bit must show up at the same line index.
            bit = plan["layout"]["config_w"] - 1
            self.assertEqual(lines[bit], "1")

    def test_format_bitstream_length(self):
        for spec in (load_spec(), load_spec4()):
            with self.subTest(name=spec["name"]):
                plan = g.build_config(spec)
                text = g.format_bitstream(plan)
                self.assertEqual(text.count("\n"), plan["layout"]["config_w"])
                self.assertTrue(all(line in ("0", "1") for line in text.splitlines()))


class Adder4MappingTests(unittest.TestCase):
    def setUp(self):
        self.plan = g.build_config(load_spec4())
        self.layout = self.plan["layout"]

    def test_4x4_layout(self):
        layout = g.fabric_layout(9, 4, 4, 5)
        self.assertEqual(layout["ntiles"], 16)
        self.assertEqual(layout["pool_n"], 9 + 16 + 2)
        self.assertEqual(layout["sel_w"], 5)
        self.assertEqual(layout["pool_slots"], 32)
        self.assertEqual(layout["tile_cfg_w"], 17 + 4 * 5)
        self.assertEqual(layout["config_w"], 16 * 37 + 5 * 5)
        self.assertEqual(layout["config_w"], 617)
        self.assertEqual(layout["hex_digits"], 155)

    def test_4x4_mapping_fields(self):
        self.assertEqual(self.layout["config_w"], 617)
        self.assertEqual(
            self.plan["output_select_indices"],
            [9, 11, 13, 15, 16],
            "T0, T2, T4, T6, T7 follow the 9 external inputs in the pool",
        )
        decoded = g.decode_config(self.plan, self.plan["config"])
        self.assertEqual(decoded["tiles"][0]["lut"], 0x9696)
        self.assertEqual(decoded["tiles"][1]["lut"], 0xE8E8)
        self.assertEqual(decoded["tiles"][2]["selects"], [2, 3, 10, 25])
        self.assertEqual(decoded["tiles"][3]["selects"], [2, 3, 10, 25])
        self.assertEqual(decoded["tiles"][7]["selects"], [6, 7, 14, 25])
        self.assertEqual(decoded["output_selects"], [9, 11, 13, 15, 16])

    def test_4x4_exhaustive_adder_equivalence(self):
        for value in range(512):
            # Input order is a0,b0,a1,b1,...,cin; rebuild a/b accordingly.
            a = sum(((value >> (2 * i)) & 1) << i for i in range(4))
            b = sum(((value >> (2 * i + 1)) & 1) << i for i in range(4))
            cin = (value >> 8) & 1
            outs = combinational_eval(
                self.plan,
                {
                    "a0": (a >> 0) & 1,
                    "b0": (b >> 0) & 1,
                    "a1": (a >> 1) & 1,
                    "b1": (b >> 1) & 1,
                    "a2": (a >> 2) & 1,
                    "b2": (b >> 2) & 1,
                    "a3": (a >> 3) & 1,
                    "b3": (b >> 3) & 1,
                    "cin": cin,
                },
            )
            total = a + b + cin
            self.assertEqual(outs["s0"], total & 1, msg=f"value={value}")
            self.assertEqual(outs["s1"], (total >> 1) & 1, msg=f"value={value}")
            self.assertEqual(outs["s2"], (total >> 2) & 1, msg=f"value={value}")
            self.assertEqual(outs["s3"], (total >> 3) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 4) & 1, msg=f"value={value}")


class PipelineTests(unittest.TestCase):
    def test_register_tiles_false_is_bit_identical(self):
        base = g.build_config(load_spec())
        explicit = load_spec()
        explicit["register_tiles"] = False
        self.assertEqual(g.build_config(explicit)["config"], base["config"])
        self.assertEqual(base["latency"], 0)
        self.assertFalse(base["register_tiles"])
        self.assertEqual(base["registered_tiles"], [])

    def test_2x2_pipe_config_differs_only_in_ff_bits(self):
        base = g.build_config(load_spec())
        pipe = g.build_config(load_spec_pipe())
        layout = base["layout"]
        ff_mask = sum(
            1 << (t * layout["tile_cfg_w"] + g.FF_BIT)
            for t in range(layout["ntiles"])
        )
        self.assertEqual(pipe["config"], base["config"] | ff_mask)
        self.assertEqual(f"{base['config']:036x}", "875963274744b1925a5a5041d1d128209696")
        self.assertEqual(pipe["latency"], 2)
        self.assertEqual(pipe["output_latency"], [1, 2, 2])
        self.assertEqual(len(pipe["registered_tiles"]), 4)

    def test_2x2_pipe_all_cfg16_set(self):
        plan = g.build_config(load_spec_pipe())
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual([t["ff"] for t in decoded["tiles"]], [1, 1, 1, 1])

    def test_4x4_pipe_all_cfg16_set_and_latency(self):
        plan = g.build_config(load_spec4_pipe())
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual(len(decoded["tiles"]), 16)
        self.assertTrue(all(t["ff"] == 1 for t in decoded["tiles"]))
        self.assertEqual(plan["latency"], 4)
        self.assertEqual(plan["output_latency"], [1, 2, 3, 4, 4])
        self.assertEqual(plan["layout"]["config_w"], 617)

    def test_4x4_pipe_header_latency_nibbles(self):
        plan = g.build_config(load_spec4_pipe())
        header = g.format_header(plan, "<test>")
        self.assertIn("localparam integer FABRIC_IMG_LATENCY = 4;", header)
        self.assertIn(
            "localparam [FABRIC_N_OUT*4-1:0] FABRIC_OUTPUT_LATENCY = 20'h44321;",
            header,
        )

    def test_4x4_pipe_differs_only_in_ff_bits(self):
        base = g.build_config(load_spec4())
        pipe = g.build_config(load_spec4_pipe())
        layout = base["layout"]
        ff_mask = sum(
            1 << (t * layout["tile_cfg_w"] + g.FF_BIT)
            for t in range(layout["ntiles"])
        )
        self.assertEqual(pipe["config"], base["config"] | ff_mask)
        self.assertEqual(base["latency"], 0)

    def test_pipe_bitstream_length_matches_non_pipe(self):
        for base_spec, pipe_spec in (
            (load_spec(), load_spec_pipe()),
            (load_spec4(), load_spec4_pipe()),
        ):
            with self.subTest(name=pipe_spec["name"]):
                base = g.build_config(base_spec)
                pipe = g.build_config(pipe_spec)
                self.assertEqual(
                    g.format_bitstream(base).count("\n"),
                    g.format_bitstream(pipe).count("\n"),
                )

    def test_pipe_header_and_map_report_latency(self):
        plan = g.build_config(load_spec_pipe())
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC_PIPE_PATH))
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_IMG_LATENCY = 2;", header)
            self.assertIn("localparam integer FABRIC_REGISTERED_TILES = 4;", header)
            self.assertIn(
                "localparam [FABRIC_N_OUT*4-1:0] FABRIC_OUTPUT_LATENCY = 12'h221;",
                header,
            )
            self.assertIn("localparam integer FABRIC_OUT_LAT_0 = 1;", header)
            self.assertIn("localparam integer FABRIC_OUT_LAT_1 = 2;", header)
            self.assertIn("localparam integer FABRIC_OUT_LAT_2 = 2;", header)
            map_text = paths["map"].read_text()
            self.assertIn("all tiles registered (cfg[16]=1 for every tile)", map_text)
            self.assertIn("latency:    2 clock edges", map_text)
            self.assertIn("per-output: s0=1, s1=2, cout=2", map_text)

    def test_register_tiles_list_registers_only_named_tiles(self):
        spec = load_spec()
        spec["register_tiles"] = ["t1_c1", "t2_s1"]
        plan = g.build_config(spec)
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual([t["ff"] for t in decoded["tiles"]], [0, 1, 1, 0])
        # s1 is produced by registered t2, which depends on registered t1, so
        # its level is 2; s0 (level 0) and cout (level 1) are shallower.
        self.assertEqual(plan["latency"], 2)
        self.assertEqual(plan["registered_tiles"], ["t1_c1", "t2_s1"])

    def test_register_tiles_rejects_unknown_name(self):
        spec = load_spec()
        spec["register_tiles"] = ["not_a_tile"]
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_register_tiles_rejects_duplicate_names(self):
        spec = load_spec()
        spec["register_tiles"] = ["t0_s0", "t0_s0"]
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_register_tiles_rejects_bad_type(self):
        for bad in ("all", 1, {"t0_s0": True}, [1]):
            with self.subTest(bad=bad):
                spec = load_spec()
                spec["register_tiles"] = bad
                with self.assertRaises(g.ConfigError):
                    g.build_config(spec)

    def test_register_tiles_breaks_experimental_loop(self):
        # In the experimental crossbar, registering both sides of a t0<->t1
        # loop is legal; the generator then reports no fixed latency.
        spec = {
            "name": "feedback",
            "rows": 2,
            "cols": 2,
            "register_tiles": True,
            "inputs": ["a"],
            "outputs": ["o"],
            "tiles": [
                {"name": "t0", "inputs": ["a", "t1", "zero", "zero"], "lut": "0x0001"},
                {"name": "t1", "inputs": ["a", "t0", "zero", "zero"], "lut": "0x0001"},
                {"name": "t2", "inputs": ["zero", "zero", "zero", "zero"], "lut": "0x0000"},
                {"name": "t3", "inputs": ["zero", "zero", "zero", "zero"], "lut": "0x0000"},
            ],
            "output_select": ["t0"],
        }
        plan = g.build_config(spec, feedforward=False)
        self.assertIsNone(plan["latency"])
        header = g.format_header(plan, "<test>")
        self.assertIn("localparam integer FABRIC_IMG_LATENCY = -1;", header)


class RoutingPipelineTests(unittest.TestCase):
    def test_route_spec_config_is_bit_identical(self):
        for base_spec, route_spec in (
            (load_spec(), load_spec_pipe_route()),
            (load_spec4(), load_spec4_pipe_route()),
        ):
            with self.subTest(name=route_spec["name"]):
                base = g.build_config(base_spec)
                route = g.build_config(route_spec)
                self.assertEqual(route["config"], base["config"])
                self.assertEqual(
                    g.format_bitstream(route), g.format_bitstream(base)
                )
                self.assertTrue(route["pipeline"])
                self.assertFalse(base["pipeline"])

    def test_2x2_route_latency(self):
        plan = g.build_config(load_spec_pipe_route())
        self.assertEqual(plan["pipe_latency"], 2)
        self.assertEqual(plan["pipe_output_latency"], [1, 2, 2])
        # The routing registers are elaboration, so cfg[16] stays 0 and the
        # cfg[16]-pipeline latency remains 0 for this image.
        self.assertEqual(plan["latency"], 0)
        self.assertEqual(plan["registered_tiles"], [])

    def test_4x4_route_latency(self):
        plan = g.build_config(load_spec4_pipe_route())
        self.assertEqual(plan["pipe_latency"], 4)
        self.assertEqual(plan["pipe_output_latency"], [1, 2, 3, 4, 4])
        self.assertEqual(plan["latency"], 0)

    def test_pipeline_cli_flag_matches_spec_field(self):
        from_spec = g.build_config(load_spec_pipe_route())
        from_flag = g.build_config(load_spec(), pipeline=True)
        fallback = load_spec_pipe_route()
        fallback.pop("pipeline")
        from_spec_file = g.build_config(fallback, pipeline=True)
        self.assertEqual(from_spec["config"], from_flag["config"])
        self.assertEqual(from_spec["pipe_latency"], 2)
        self.assertEqual(from_flag["pipe_latency"], 2)
        self.assertEqual(from_spec_file["pipe_latency"], 2)

    def test_pipeline_is_additive_with_cfg16_tile_ff(self):
        spec = load_spec()
        spec["register_tiles"] = True
        plan = g.build_config(spec, pipeline=True)
        # T0/T1 = cfg16 FF + routing register = 2 edges; T2/T3 add both again.
        self.assertEqual(plan["pipe_latency"], 4)
        self.assertEqual(plan["pipe_output_latency"], [2, 4, 4])

    def test_route_header_localparams(self):
        with tempfile.TemporaryDirectory() as tmp:
            plan = g.build_config(load_spec_pipe_route())
            paths = g.write_outputs(plan, Path(tmp), str(SPEC_PIPE_ROUTE_PATH))
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_PIPELINE_ROUTING = 1;", header)
            self.assertIn("localparam integer FABRIC_IMG_PIPE_LATENCY = 2;", header)
            self.assertIn(
                "localparam [FABRIC_N_OUT*4-1:0] FABRIC_PIPE_OUTPUT_LATENCY = 12'h221;",
                header,
            )
            self.assertIn("localparam integer FABRIC_OUT_PIPE_LAT_0 = 1;", header)
            self.assertIn("localparam integer FABRIC_OUT_PIPE_LAT_1 = 2;", header)
            self.assertIn("localparam integer FABRIC_OUT_PIPE_LAT_2 = 2;", header)
            self.assertIn("localparam integer FABRIC_IMG_LATENCY = 0;", header)
            map_text = paths["map"].read_text()
            self.assertIn("route pipe: registered (PIPELINE=1", map_text)
            self.assertIn("pipe lat:   2 clock edges", map_text)
            self.assertIn("per-output: s0=1, s1=2, cout=2", map_text)

    def test_non_pipeline_header_reports_no_route_pipeline(self):
        plan = g.build_config(load_spec())
        header = g.format_header(plan, "<test>")
        self.assertIn("localparam integer FABRIC_PIPELINE_ROUTING = 0;", header)
        self.assertIn("localparam integer FABRIC_IMG_PIPE_LATENCY = -1;", header)
        self.assertIn(
            "localparam [FABRIC_N_OUT*4-1:0] FABRIC_PIPE_OUTPUT_LATENCY = 12'h000;",
            header,
        )

    def test_rejects_bad_pipeline_field(self):
        for bad in ("yes", 1, None):
            with self.subTest(bad=bad):
                spec = load_spec()
                spec["pipeline"] = bad
                with self.assertRaises(g.ConfigError):
                    g.build_config(spec)


class SparseRoutingTests(unittest.TestCase):
    def test_sparse_2x2_layout(self):
        layout = g.fabric_layout(5, 2, 2, 3, sparse=True, window=4)
        self.assertEqual(layout["in_pool_n"], 5 + 4 + 2)
        self.assertEqual(layout["in_sel_w"], 4)
        self.assertEqual(layout["in_slots"], 16)
        self.assertEqual(layout["tile_cfg_w"], 17 + 4 * 4)
        self.assertEqual(layout["config_w"], 4 * 33 + 3 * 4)
        self.assertEqual(layout["config_w"], 144)
        self.assertEqual(layout["sel_w"], 4)
        self.assertEqual(layout["pool_n"], 11)
        self.assertTrue(layout["sparse"])

    def test_sparse_4x4_layout(self):
        layout = g.fabric_layout(9, 4, 4, 5, sparse=True, window=4)
        self.assertEqual(layout["in_pool_n"], 9 + 4 + 2)
        self.assertEqual(layout["in_sel_w"], 4)
        self.assertEqual(layout["tile_cfg_w"], 17 + 4 * 4)
        self.assertEqual(layout["config_w"], 16 * 33 + 5 * 5)
        self.assertEqual(layout["config_w"], 553)
        self.assertEqual(layout["sel_w"], 5)

    def test_sparse_local_pool_order(self):
        inputs = ["a0", "b0", "a1", "b1", "cin"]
        tiles = ["t0_s0", "t1_c1", "t2_s1", "t3_cout"]
        local, index = g.sparse_local_pool(3, inputs, tiles, 4)
        self.assertEqual(local[:5], inputs)
        self.assertEqual(local[5], "t2_s1")  # t-1
        self.assertEqual(local[6], "t1_c1")  # t-2
        self.assertEqual(local[7], "t0_s0")  # t-3
        self.assertIsNone(local[8])          # t-4 is before tile 0
        self.assertEqual(local[9], "zero")
        self.assertEqual(local[10], "one")
        self.assertEqual(index["t1_c1"], 6)
        self.assertNotIn(None, index)
        # Tile 0 has no previous tiles, so only ext/constants are selectable.
        _, index0 = g.sparse_local_pool(0, inputs, tiles, 4)
        self.assertEqual(set(index0), set(inputs) | {"zero", "one"})

    def test_sparse_2x2_maps_original_spec(self):
        plan = g.build_config(load_spec(), sparse=True)
        self.assertTrue(plan["sparse"])
        self.assertEqual(plan["routing"], "sparse")
        self.assertEqual(plan["window"], 4)
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual(
            [t["selects"] for t in decoded["tiles"]],
            [
                [0, 1, 4, 9],  # t0: a0,b0,cin,zero
                [0, 1, 4, 9],  # t1
                [2, 3, 5, 9],  # t2: a1,b1,t1_c1 (previous tile), zero
                [2, 3, 6, 9],  # t3: a1,b1,t1_c1 (two tiles back), zero
            ],
        )
        self.assertEqual(decoded["output_selects"], [5, 7, 8])

    def test_sparse_4x4_maps_original_spec(self):
        plan = g.build_config(load_spec4(), sparse=True)
        self.assertEqual(plan["layout"]["config_w"], 553)
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual(decoded["tiles"][7]["selects"], [6, 7, 10, 13])
        self.assertEqual(decoded["output_selects"], [9, 11, 13, 15, 16])

    def test_sparse_2x2_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec_sparse())
        for value in range(32):
            a0 = (value >> 0) & 1
            b0 = (value >> 1) & 1
            a1 = (value >> 2) & 1
            b1 = (value >> 3) & 1
            cin = (value >> 4) & 1
            outs = combinational_eval(
                plan,
                {"a0": a0, "b0": b0, "a1": a1, "b1": b1, "cin": cin},
            )
            total = a0 + b0 + cin + 2 * a1 + 2 * b1
            self.assertEqual(outs["s0"], total & 1, msg=f"value={value}")
            self.assertEqual(outs["s1"], (total >> 1) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 2) & 1, msg=f"value={value}")

    def test_sparse_4x4_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec4_sparse())
        for value in range(512):
            a = sum(((value >> (2 * i)) & 1) << i for i in range(4))
            b = sum(((value >> (2 * i + 1)) & 1) << i for i in range(4))
            cin = (value >> 8) & 1
            outs = combinational_eval(
                plan,
                {
                    "a0": (a >> 0) & 1,
                    "b0": (b >> 0) & 1,
                    "a1": (a >> 1) & 1,
                    "b1": (b >> 1) & 1,
                    "a2": (a >> 2) & 1,
                    "b2": (b >> 2) & 1,
                    "a3": (a >> 3) & 1,
                    "b3": (b >> 3) & 1,
                    "cin": cin,
                },
            )
            total = a + b + cin
            self.assertEqual(outs["s0"], total & 1, msg=f"value={value}")
            self.assertEqual(outs["s1"], (total >> 1) & 1, msg=f"value={value}")
            self.assertEqual(outs["s2"], (total >> 2) & 1, msg=f"value={value}")
            self.assertEqual(outs["s3"], (total >> 3) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 4) & 1, msg=f"value={value}")

    def test_sparse_cli_flag_matches_spec_field(self):
        from_flag = g.build_config(load_spec(), sparse=True)
        from_spec = g.build_config(load_spec_sparse())
        self.assertEqual(from_flag["config"], from_spec["config"])
        self.assertEqual(from_flag["layout"]["config_w"], from_spec["layout"]["config_w"])

    def test_sparse_rejects_dependency_outside_window(self):
        # adder_2x2's t3_cout selects t1_c1, two tiles back.  Window 1 only
        # exposes t-1, so the generator must reject the mapping.
        with self.assertRaises(g.ConfigError):
            g.build_config(load_spec(), sparse=True, window=1)

    def test_sparse_rejects_no_feedforward(self):
        with self.assertRaises(g.ConfigError):
            g.build_config(load_spec(), feedforward=False, sparse=True)

    def test_sparse_rejects_bad_routing_field(self):
        spec = load_spec()
        spec["routing"] = "switchbox"
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_sparse_header_and_map(self):
        with tempfile.TemporaryDirectory() as tmp:
            plan = g.build_config(load_spec4_sparse())
            paths = g.write_outputs(plan, Path(tmp), str(SPEC4_SPARSE_PATH))
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_ROUTING_SPARSE = 1;", header)
            self.assertIn("localparam integer FABRIC_ROUTING_WINDOW = 4;", header)
            self.assertIn("localparam integer FABRIC_IN_SEL_W = 4;", header)
            self.assertIn("localparam integer FABRIC_CONFIG_W = 553;", header)
            map_text = paths["map"].read_text()
            self.assertIn("routing:    sparse/local window", map_text)
            self.assertIn("local[9] (pool[10])", map_text)

    def test_sparse_pipeline_latency(self):
        plan = g.build_config(load_spec_sparse(), pipeline=True)
        self.assertTrue(plan["pipeline"])
        self.assertEqual(plan["pipe_latency"], 2)
        self.assertEqual(plan["pipe_output_latency"], [1, 2, 2])

    def test_sparse_image_differs_from_default(self):
        for spec in (load_spec(), load_spec4()):
            with self.subTest(name=spec["name"]):
                default = g.build_config(spec)
                sparse = g.build_config(spec, sparse=True)
                self.assertNotEqual(default["config"], sparse["config"])


class SparsePipelineTests(unittest.TestCase):
    """Combined SPARSE=1 + PIPELINE=1 (local window + routing registers)."""

    CASES = (
        (SPEC_SPARSE_PATH, SPEC_SPARSE_PIPE_PATH, 2, [1, 2, 2]),
        (SPEC4_SPARSE_PATH, SPEC4_SPARSE_PIPE_PATH, 4, [1, 2, 3, 4, 4]),
        (
            SPEC8_8X4_PATH,
            SPEC8_8X4_SPARSE_PIPE_PATH,
            8,
            [1, 2, 3, 4, 5, 6, 7, 8, 8],
        ),
    )

    def test_combined_specs_keep_the_sparse_image_and_add_route_latency(self):
        for base_path, combo_path, latency, out_lat in self.CASES:
            with self.subTest(name=combo_path.stem):
                base = g.build_config(json.loads(base_path.read_text()))
                combo = g.build_config(json.loads(combo_path.read_text()))
                self.assertTrue(combo["sparse"])
                self.assertTrue(combo["pipeline"])
                self.assertEqual(combo["routing"], "sparse")
                self.assertEqual(combo["window"], 4)
                # The routing registers are elaboration, not configuration bits.
                self.assertEqual(combo["config"], base["config"])
                self.assertEqual(
                    g.format_bitstream(combo), g.format_bitstream(base)
                )
                self.assertEqual(combo["layout"]["config_w"], base["layout"]["config_w"])
                # The cfg[16] tile pipeline stays unused; the route latency is
                # one edge per tile hop plus the carry-chain depth.
                self.assertEqual(combo["latency"], 0)
                self.assertEqual(combo["registered_tiles"], [])
                self.assertEqual(combo["pipe_latency"], latency)
                self.assertEqual(combo["pipe_output_latency"], out_lat)

    def test_combined_flags_match_the_combined_specs(self):
        for base_path, combo_path, latency, out_lat in self.CASES:
            with self.subTest(name=combo_path.stem):
                from_flags = g.build_config(
                    json.loads(base_path.read_text()), sparse=True, pipeline=True
                )
                from_spec = g.build_config(json.loads(combo_path.read_text()))
                self.assertEqual(from_flags["config"], from_spec["config"])
                self.assertEqual(from_flags["pipe_latency"], latency)
                self.assertEqual(from_spec["pipe_latency"], latency)
                self.assertEqual(from_flags["pipe_output_latency"], out_lat)
                self.assertEqual(from_spec["pipe_output_latency"], out_lat)

    def test_combined_header_and_map_report_both_modes(self):
        with tempfile.TemporaryDirectory() as tmp:
            plan = g.build_config(load_spec8_8x4_sparse_pipe())
            paths = g.write_outputs(plan, Path(tmp), str(SPEC8_8X4_SPARSE_PIPE_PATH))
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_ROUTING_SPARSE = 1;", header)
            self.assertIn("localparam integer FABRIC_PIPELINE_ROUTING = 1;", header)
            self.assertIn("localparam integer FABRIC_CONFIG_W = 1238;", header)
            self.assertIn("localparam integer FABRIC_IMG_LATENCY = 0;", header)
            self.assertIn("localparam integer FABRIC_IMG_PIPE_LATENCY = 8;", header)
            self.assertIn(
                "localparam [FABRIC_N_OUT*4-1:0] FABRIC_PIPE_OUTPUT_LATENCY = "
                "36'h887654321;",
                header,
            )
            self.assertIn(
                "localparam integer FABRIC_OUT_PIPE_LAT_8 = 8;", header
            )
            map_text = paths["map"].read_text()
            self.assertIn("routing:    sparse/local window", map_text)
            self.assertIn("pipe lat:   8 clock edges", map_text)
            self.assertIn(
                "per-output: s0=1, s1=2, s2=3, s3=4, s4=5, s5=6, s6=7, s7=8, cout=8",
                map_text,
            )


class GeometricPipelineTests(unittest.TestCase):
    """Combined GEOMETRIC=1 + PIPELINE=1 (Manhattan window + route registers)."""

    CASES = (
        (SPEC_GEO_2X2_PATH, SPEC_GEO_PIPE_2X2_PATH, 2, [1, 2, 2]),
        (SPEC_GEO_4X4_PATH, SPEC_GEO_PIPE_4X4_PATH, 4, [1, 2, 3, 4, 4]),
        (
            SPEC_GEO_8X4_PATH,
            SPEC_GEO_PIPE_8X4_PATH,
            8,
            [1, 2, 3, 4, 5, 6, 7, 8, 8],
        ),
    )

    def test_combined_specs_keep_the_geometric_image_and_add_route_latency(self):
        for base_path, combo_path, latency, out_lat in self.CASES:
            with self.subTest(name=combo_path.stem):
                base = g.build_config(json.loads(base_path.read_text()))
                combo = g.build_config(json.loads(combo_path.read_text()))
                self.assertTrue(combo["sparse"])
                self.assertTrue(combo["geometric"])
                self.assertTrue(combo["pipeline"])
                self.assertEqual(combo["routing"], "geometric")
                self.assertEqual(combo["window"], 2)
                # The routing registers are elaboration, not configuration bits.
                self.assertEqual(combo["config"], base["config"])
                self.assertEqual(
                    g.format_bitstream(combo), g.format_bitstream(base)
                )
                self.assertEqual(combo["layout"]["config_w"], base["layout"]["config_w"])
                # The cfg[16] tile pipeline stays unused; the route latency is
                # one edge per tile hop plus the carry-chain depth.
                self.assertEqual(combo["latency"], 0)
                self.assertEqual(combo["registered_tiles"], [])
                self.assertEqual(combo["pipe_latency"], latency)
                self.assertEqual(combo["pipe_output_latency"], out_lat)

    def test_combined_flags_match_the_combined_specs(self):
        for base_path, combo_path, latency, out_lat in self.CASES:
            with self.subTest(name=combo_path.stem):
                from_flags = g.build_config(
                    json.loads(base_path.read_text()),
                    sparse=True,
                    geometric=True,
                    pipeline=True,
                    window=2,
                )
                from_spec = g.build_config(json.loads(combo_path.read_text()))
                self.assertEqual(from_flags["config"], from_spec["config"])
                self.assertEqual(from_flags["pipe_latency"], latency)
                self.assertEqual(from_spec["pipe_latency"], latency)
                self.assertEqual(from_flags["pipe_output_latency"], out_lat)
                self.assertEqual(from_spec["pipe_output_latency"], out_lat)

    def test_combined_header_and_map_report_both_modes(self):
        with tempfile.TemporaryDirectory() as tmp:
            for base_path, combo_path, latency, _ in self.CASES:
                with self.subTest(name=combo_path.stem):
                    plan = g.build_config(json.loads(combo_path.read_text()))
                    paths = g.write_outputs(plan, Path(tmp), str(combo_path))
                    header = paths["vh"].read_text()
                    self.assertIn(
                        "localparam integer FABRIC_ROUTING_SPARSE = 1;", header
                    )
                    self.assertIn("localparam integer FABRIC_GEOMETRIC = 1;", header)
                    self.assertIn(
                        "localparam integer FABRIC_PIPELINE_ROUTING = 1;", header
                    )
                    self.assertIn(
                        f"localparam integer FABRIC_IMG_PIPE_LATENCY = {latency};",
                        header,
                    )
                    self.assertIn(
                        "localparam integer FABRIC_GEO_MAX_TAPS =", header
                    )
                    self.assertIn("routing:    geometric", paths["map"].read_text())

    def test_pipeline_flag_on_geometric_spec_matches_combined(self):
        for base_path, combo_path, latency, out_lat in self.CASES:
            with self.subTest(name=combo_path.stem):
                geo_spec = json.loads(base_path.read_text())
                from_flag = g.build_config(geo_spec, pipeline=True)
                from_spec = g.build_config(json.loads(combo_path.read_text()))
                self.assertEqual(from_flag["config"], from_spec["config"])
                self.assertEqual(from_flag["pipe_latency"], latency)
                self.assertEqual(from_flag["pipe_output_latency"], out_lat)
                self.assertEqual(from_flag["layout"]["config_w"], from_spec["layout"]["config_w"])


class Adder8ScaleTests(unittest.TestCase):
    """8-bit adder on the larger 8x4 (32-tile) and 8x8 (64-tile) fabrics."""

    def test_8x4_layout(self):
        layout = g.fabric_layout(17, 8, 4, 9, sparse=True, window=4)
        self.assertEqual(layout["ntiles"], 32)
        self.assertEqual(layout["pool_n"], 17 + 32 + 2)
        self.assertEqual(layout["sel_w"], 6)      # 51 sources
        self.assertEqual(layout["in_pool_n"], 17 + 4 + 2)
        self.assertEqual(layout["in_sel_w"], 5)   # 23 local sources
        self.assertEqual(layout["tile_cfg_w"], 17 + 4 * 5)
        self.assertEqual(layout["config_w"], 32 * 37 + 9 * 6)
        self.assertEqual(layout["config_w"], 1238)
        self.assertEqual(layout["hex_digits"], 310)

    def test_8x8_layout(self):
        layout = g.fabric_layout(17, 8, 8, 9, sparse=True, window=4)
        self.assertEqual(layout["ntiles"], 64)
        self.assertEqual(layout["pool_n"], 17 + 64 + 2)
        self.assertEqual(layout["sel_w"], 7)      # 83 sources
        self.assertEqual(layout["in_sel_w"], 5)
        self.assertEqual(layout["tile_cfg_w"], 37)
        self.assertEqual(layout["config_w"], 64 * 37 + 9 * 7)
        self.assertEqual(layout["config_w"], 2431)
        self.assertEqual(layout["hex_digits"], 608)

    def test_8x4_uses_16_carry_chain_tiles(self):
        plan = g.build_config(load_spec8_8x4())
        decoded = g.decode_config(plan, plan["config"])
        luts = [t["lut"] for t in decoded["tiles"]]
        self.assertEqual(luts[:2], [0x9696, 0xE8E8])
        self.assertEqual(luts[14:16], [0x9696, 0xE8E8])
        self.assertTrue(all(lut == 0x0000 for lut in luts[16:]))
        # Sum tile t=2i sees the carry at t-1; carry tile t=2i+1 at t-2.
        self.assertEqual(decoded["tiles"][2]["selects"], [2, 3, 17, 21])
        self.assertEqual(decoded["tiles"][3]["selects"], [2, 3, 18, 21])
        self.assertEqual(decoded["tiles"][15]["selects"], [14, 15, 18, 21])
        # Pool: 17 external inputs, then t at 17+t.  s0..s7 = t0,t2,..,t14;
        # cout = t15.
        self.assertEqual(
            decoded["output_selects"], [17, 19, 21, 23, 25, 27, 29, 31, 32]
        )

    def test_8x8_keeps_the_same_16_used_tiles(self):
        plan = g.build_config(load_spec8_8x8())
        decoded = g.decode_config(plan, plan["config"])
        luts = [t["lut"] for t in decoded["tiles"]]
        self.assertTrue(all(lut == 0x0000 for lut in luts[16:]))
        self.assertEqual(
            decoded["output_selects"], [17, 19, 21, 23, 25, 27, 29, 31, 32]
        )

    def test_8x4_and_8x8_are_combinational(self):
        for spec in (load_spec8_8x4(), load_spec8_8x8()):
            with self.subTest(name=spec["name"]):
                plan = g.build_config(spec)
                self.assertTrue(plan["sparse"])
                self.assertEqual(plan["latency"], 0)
                self.assertEqual(plan["output_latency"], [0] * 9)
                self.assertIsNone(plan["pipe_latency"])
                self.assertEqual(plan["registered_tiles"], [])

    def test_8x4_config_hex_is_bit_identical(self):
        expected = "207dd6d95d54d1ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ac9ee7474562f725a5ab26b1d1d158b589696ac96a7474562b525a5ab24a1d1d158a509696ac8e674745627325a5ab2291d1d1589489696ac86274745623125a5ab0081d1d1580409696"
        plan = g.build_config(load_spec8_8x4())
        self.assertEqual(f"{plan['config']:0310x}", expected)
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC8_8X4_PATH))
            self.assertEqual(paths["hex"].read_text().strip(), expected)
            self.assertEqual(len(paths["bits"].read_text().splitlines()), 1238)

    def test_8x8_config_hex_is_bit_identical(self):
        expected = "203e74d992e54991ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ac9ee7474562f725a5ab26b1d1d158b589696ac96a7474562b525a5ab24a1d1d158a509696ac8e674745627325a5ab2291d1d1589489696ac86274745623125a5ab0081d1d1580409696"
        plan = g.build_config(load_spec8_8x8())
        self.assertEqual(f"{plan['config']:0608x}", expected)
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC8_8X8_PATH))
            self.assertEqual(paths["hex"].read_text().strip(), expected)
            self.assertEqual(len(paths["bits"].read_text().splitlines()), 2431)

    def test_8x4_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec8_8x4())
        for value in range(1 << 17):
            ext, total = adder8_inputs(value)
            outs = eval_sparse_ordered(plan, ext)
            for i in range(8):
                self.assertEqual(outs[i], (total >> i) & 1, msg=f"value={value} s{i}")
            self.assertEqual(outs[8], (total >> 8) & 1, msg=f"value={value} cout")

    def test_8x8_structured_adder_equivalence(self):
        # The 8x8 image is the same netlist on a larger fabric; check a
        # structured subset that covers zero/all-ones, alternating patterns,
        # carry-chain boundaries, and a strided sweep of the 17-bit space.
        plan = g.build_config(load_spec8_8x8())
        values = set(range(0, 1 << 17, 31))
        for a in (0x00, 0x01, 0x55, 0x7F, 0x80, 0xAA, 0xFE, 0xFF):
            for b in (0x00, 0x01, 0x55, 0x7F, 0x80, 0xAA, 0xFE, 0xFF):
                for cin in (0, 1):
                    value = 0
                    for i in range(8):
                        value |= ((a >> i) & 1) << (2 * i)
                        value |= ((b >> i) & 1) << (2 * i + 1)
                    value |= cin << 16
                    values.add(value)
        for value in sorted(values):
            ext, total = adder8_inputs(value)
            outs = eval_sparse_ordered(plan, ext)
            for i in range(8):
                self.assertEqual(outs[i], (total >> i) & 1, msg=f"value={value} s{i}")
            self.assertEqual(outs[8], (total >> 8) & 1, msg=f"value={value} cout")

    def test_8x4_window_one_rejects_two_back_carry(self):
        # The carry tile sees the previous carry at t-2, so a one-tile window
        # cannot route the chain.
        spec = load_spec8_8x4()
        spec["window"] = 1
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_8x4_header_reports_scale_shape(self):
        plan = g.build_config(load_spec8_8x4())
        header = g.format_header(plan, "<test>")
        self.assertIn("localparam integer FABRIC_NTILES = 32;", header)
        self.assertIn("localparam integer FABRIC_N_IN = 17;", header)
        self.assertIn("localparam integer FABRIC_N_OUT = 9;", header)
        self.assertIn("localparam integer FABRIC_CONFIG_W = 1238;", header)
        self.assertIn("localparam integer FABRIC_ROUTING_SPARSE = 1;", header)
        self.assertIn("localparam integer FABRIC_IMG_LATENCY = 0;", header)


class RegisteredFeedbackTests(unittest.TestCase):
    """REG_FEEDBACK=1: registered taps, dense pool, cyclic netlists allowed."""

    def test_counter_layout_and_truth_tables(self):
        plan = g.build_config(load_spec4_regfb_counter())
        layout = plan["layout"]
        self.assertTrue(plan["reg_feedback"])
        self.assertFalse(plan["sparse"])
        self.assertFalse(plan["pipeline"])
        self.assertEqual(plan["routing"], "reg_feedback")
        self.assertIsNone(plan["latency"])
        self.assertEqual(layout["ntiles"], 16)
        self.assertEqual(layout["sel_w"], 5)
        self.assertEqual(layout["pool_n"], 1 + 16 + 2)
        self.assertEqual(layout["tile_cfg_w"], 37)
        # Dense layout, N_OUT=4: 16*37 + 4*5.
        self.assertEqual(layout["config_w"], 612)
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual(
            [t["lut"] for t in decoded["tiles"][:4]],
            [0x5555, 0x6666, 0x7878, 0x7F80],
        )
        self.assertEqual([t["ff"] for t in decoded["tiles"][:4]], [0, 0, 0, 0])
        self.assertEqual(
            [t["selects"][:4] for t in decoded["tiles"][:4]],
            [
                [1, 17, 17, 17],  # q0, zero
                [1, 2, 17, 17],   # q0, q1, zero
                [1, 2, 3, 17],    # q0, q1, q2, zero
                [1, 2, 3, 4],     # q0, q1, q2, q3
            ],
        )
        self.assertEqual(decoded["output_selects"], [1, 2, 3, 4])

    def test_counter_cycle_by_cycle_oracle(self):
        plan = g.build_config(load_spec4_regfb_counter())
        history = regfb_cycle(plan, 20)
        for cycle, out in enumerate(history):
            value = (
                out["q0"]
                | (out["q1"] << 1)
                | (out["q2"] << 2)
                | (out["q3"] << 3)
            )
            self.assertEqual(value, cycle & 0xF, msg=f"cycle={cycle}")
        # It wraps through zero after 16 updates and never stalls.
        self.assertEqual([sum(out.values()) for out in history[15:19]], [4, 0, 1, 1])

    def test_fsm_layout_and_truth_tables(self):
        plan = g.build_config(load_spec4_regfb_fsm())
        layout = plan["layout"]
        self.assertTrue(plan["reg_feedback"])
        self.assertEqual(layout["sel_w"], 5)
        # Dense layout, N_OUT=2: 16*37 + 2*5.
        self.assertEqual(layout["config_w"], 602)
        decoded = g.decode_config(plan, plan["config"])
        self.assertEqual(
            [t["lut"] for t in decoded["tiles"][:2]], [0x1111, 0x2222]
        )
        self.assertEqual(
            [t["selects"][:4] for t in decoded["tiles"][:2]],
            [[1, 2, 17, 17], [1, 2, 17, 17]],
        )
        self.assertEqual(decoded["output_selects"], [1, 2])

    def test_fsm_cycle_by_cycle_oracle(self):
        plan = g.build_config(load_spec4_regfb_fsm())
        history = regfb_cycle(plan, 9)
        states = [
            out["state0"] | (out["state1"] << 1) for out in history
        ]
        self.assertEqual(states, [0, 1, 2, 0, 1, 2, 0, 1, 2, 0])
        self.assertNotIn(3, states, "mod-3 FSM must never enter the 11 state")

    def test_cli_flag_matches_spec_field(self):
        from_spec = g.build_config(load_spec4_regfb_counter())
        spec = load_spec4_regfb_counter()
        spec.pop("reg_feedback")
        from_flag = g.build_config(spec, reg_feedback=True)
        self.assertEqual(from_flag["config"], from_spec["config"])
        self.assertEqual(
            from_flag["layout"]["config_w"], from_spec["layout"]["config_w"]
        )

    def test_reg_feedback_accepts_cycle_that_default_rejects(self):
        spec = {
            "name": "selfloop",
            "rows": 2,
            "cols": 2,
            "inputs": ["a"],
            "outputs": ["o"],
            "tiles": [
                {"name": "t0", "inputs": ["t0", "a", "zero", "zero"], "lut": "0x5555"},
                {"name": "t1", "inputs": ["t1", "a", "zero", "zero"], "lut": "0x5555"},
                {"name": "t2", "inputs": ["zero", "zero", "zero", "zero"], "lut": "0x0000"},
                {"name": "t3", "inputs": ["zero", "zero", "zero", "zero"], "lut": "0x0000"},
            ],
            "output_select": ["t0"],
        }
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)
        plan = g.build_config(spec, reg_feedback=True)
        self.assertTrue(plan["reg_feedback"])
        self.assertIsNone(plan["latency"])
        layout = g.fabric_layout(1, 2, 2, 1)
        self.assertEqual(plan["layout"]["config_w"], layout["config_w"])

    def test_reg_feedback_rejects_sparse(self):
        with self.assertRaises(g.ConfigError):
            g.build_config(load_spec4_regfb_counter(), sparse=True)
        spec = load_spec4_regfb_fsm()
        spec["sparse"] = True
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_reg_feedback_rejects_bad_field(self):
        for bad in ("yes", 1, None):
            with self.subTest(bad=bad):
                spec = load_spec4_regfb_counter()
                spec["reg_feedback"] = bad
                with self.assertRaises(g.ConfigError):
                    g.build_config(spec)

    def test_reg_feedback_supersedes_pipeline(self):
        plan = g.build_config(load_spec4_regfb_counter(), pipeline=True)
        self.assertTrue(plan["reg_feedback"])
        self.assertFalse(plan["pipeline"])
        self.assertIsNone(plan["pipe_latency"])
        self.assertIsNone(plan["output_latency"])

    def test_reg_feedback_header_and_bitstream(self):
        plan = g.build_config(load_spec4_regfb_counter())
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(
                plan, Path(tmp), str(SPEC4_REGFB_COUNTER_PATH)
            )
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_REG_FEEDBACK = 1;", header)
            self.assertIn("localparam integer FABRIC_SEQ_PERIOD = 1;", header)
            self.assertIn("localparam integer FABRIC_ROUTING_SPARSE = 0;", header)
            self.assertIn("localparam integer FABRIC_CONFIG_W = 612;", header)
            self.assertIn("localparam integer FABRIC_IMG_LATENCY = -1;", header)
            self.assertIn("localparam integer FABRIC_PIPELINE_ROUTING = 0;", header)
            map_text = paths["map"].read_text()
            self.assertIn("routing:    registered feedback (REG_FEEDBACK=1", map_text)
            self.assertIn("route pipe: registered (REG_FEEDBACK=1", map_text)
            lines = paths["bits"].read_text().splitlines()
            self.assertEqual(len(lines), 612)
            self.assertEqual(int("".join(reversed(lines)), 2), plan["config"])

    def test_dense_config_is_bit_identical_with_or_without_reg_feedback(self):
        # A feed-forward spec builds the same dense image whether the mode is
        # selected by the spec field or the CLI flag; only elaboration changes.
        spec = load_spec4()
        base = g.build_config(spec)
        regfb = g.build_config(spec, reg_feedback=True)
        self.assertFalse(base["reg_feedback"])
        self.assertTrue(regfb["reg_feedback"])
        self.assertEqual(base["config"], regfb["config"])
        self.assertEqual(base["layout"]["config_w"], regfb["layout"]["config_w"])

    def test_default_header_reports_no_reg_feedback(self):
        header = g.format_header(g.build_config(load_spec()), "<test>")
        self.assertIn("localparam integer FABRIC_REG_FEEDBACK = 0;", header)
        self.assertIn("localparam integer FABRIC_SEQ_PERIOD = 0;", header)


class GeometricRoutingTests(unittest.TestCase):
    """GEOMETRIC=1: Manhattan window on the snake-mapped grid."""

    def test_snake_coordinates_2x2(self):
        self.assertEqual(
            [g.snake_coord(i, 2, 2) for i in range(4)],
            [(0, 0), (0, 1), (1, 1), (1, 0)],
        )

    def test_snake_coordinates_4x4_rows(self):
        # Row 0 left-to-right, row 1 right-to-left, row 2 left-to-right.
        self.assertEqual(g.snake_coord(0, 4, 4), (0, 0))
        self.assertEqual(g.snake_coord(3, 4, 4), (0, 3))
        self.assertEqual(g.snake_coord(4, 4, 4), (1, 3))
        self.assertEqual(g.snake_coord(7, 4, 4), (1, 0))
        self.assertEqual(g.snake_coord(8, 4, 4), (2, 0))
        self.assertEqual(g.snake_coord(15, 4, 4), (3, 0))

    def test_snake_coordinates_8x4(self):
        self.assertEqual(g.snake_coord(0, 8, 4), (0, 0))
        self.assertEqual(g.snake_coord(4, 8, 4), (1, 3))
        self.assertEqual(g.snake_coord(8, 8, 4), (2, 0))
        self.assertEqual(g.snake_coord(31, 8, 4), (7, 0))
        # Consecutive indices are always Manhattan-adjacent, including turns.
        coords = [g.snake_coord(i, 8, 4) for i in range(32)]
        for i in range(1, 32):
            self.assertEqual(g.manhattan(coords[i - 1], coords[i]), 1)

    def test_candidates_are_earlier_and_in_window(self):
        for rows, cols in ((2, 2), (4, 4), (8, 4)):
            for t in range(rows * cols):
                coord = g.snake_coord(t, rows, cols)
                candidates = g.geometric_candidates(t, rows, cols, 2)
                self.assertTrue(all(u < t for u in candidates))
                self.assertTrue(
                    all(g.manhattan(coord, g.snake_coord(u, rows, cols)) <= 2
                        for u in candidates)
                )

    def test_geometric_layouts_match_rtl_widths(self):
        two = g.fabric_layout(5, 2, 2, 3, sparse=True, window=2, geometric=True)
        self.assertEqual(two["max_geo_taps"], 3)
        self.assertEqual(two["in_pool_n"], 5 + 3 + 2)
        self.assertEqual(two["in_sel_w"], 4)
        self.assertEqual(two["config_w"], 144)
        self.assertTrue(two["geometric"])

        four = g.fabric_layout(9, 4, 4, 5, sparse=True, window=2, geometric=True)
        self.assertEqual(four["max_geo_taps"], 6)
        self.assertEqual(four["in_pool_n"], 9 + 6 + 2)
        self.assertEqual(four["in_sel_w"], 5)
        self.assertEqual(four["config_w"], 617)

        eight = g.fabric_layout(17, 8, 4, 9, sparse=True, window=2, geometric=True)
        self.assertEqual(eight["max_geo_taps"], 6)
        self.assertEqual(eight["in_pool_n"], 17 + 6 + 2)
        self.assertEqual(eight["in_sel_w"], 5)
        self.assertEqual(eight["config_w"], 1238)

    def test_geometric_local_pool_order(self):
        inputs = ["a0", "b0", "a1", "b1", "cin"]
        tiles = ["t0_s0", "t1_c1", "t2_s1", "t3_cout"]
        local, index = g.geometric_local_pool(3, inputs, tiles, 2, 2, 2, 3)
        self.assertEqual(local[:5], inputs)
        # Earlier tiles inside radius 2, increasing index: t0, t1, t2.
        self.assertEqual(local[5:8], ["t0_s0", "t1_c1", "t2_s1"])
        self.assertEqual(local[8], "zero")
        self.assertEqual(local[9], "one")
        self.assertEqual(index["t1_c1"], 6)
        # Tile 0 has no earlier tiles; its candidate slots read 0.
        local0, index0 = g.geometric_local_pool(0, inputs, tiles, 2, 2, 2, 3)
        self.assertEqual(local0[5:8], [None, None, None])
        self.assertEqual(index0["zero"], 8)
        self.assertNotIn(None, index0)

    def test_geometric_specs_are_accepted(self):
        for spec, cfg_w, taps in (
            (load_spec_geo_2x2(), 144, 3),
            (load_spec_geo_4x4(), 617, 6),
            (load_spec_geo_8x4(), 1238, 6),
        ):
            with self.subTest(name=spec["name"]):
                plan = g.build_config(spec)
                self.assertTrue(plan["sparse"])
                self.assertTrue(plan["geometric"])
                self.assertEqual(plan["routing"], "geometric")
                self.assertEqual(plan["window"], 2)
                self.assertEqual(plan["layout"]["config_w"], cfg_w)
                self.assertEqual(plan["layout"]["max_geo_taps"], taps)

    def test_geometric_cli_flag_matches_spec_field(self):
        for path in (SPEC_GEO_2X2_PATH, SPEC_GEO_4X4_PATH, SPEC_GEO_8X4_PATH):
            with self.subTest(name=path.stem):
                spec = json.loads(path.read_text())
                from_spec = g.build_config(spec)
                spec.pop("geometric")
                spec.pop("window")
                from_flag = g.build_config(spec, sparse=True, geometric=True, window=2)
                self.assertEqual(from_spec["config"], from_flag["config"])
                self.assertEqual(
                    from_spec["layout"]["config_w"],
                    from_flag["layout"]["config_w"],
                )

    def test_geometric_2x2_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec_geo_2x2())
        for value in range(32):
            a0 = (value >> 0) & 1
            b0 = (value >> 1) & 1
            a1 = (value >> 2) & 1
            b1 = (value >> 3) & 1
            cin = (value >> 4) & 1
            outs = combinational_eval(
                plan,
                {"a0": a0, "b0": b0, "a1": a1, "b1": b1, "cin": cin},
            )
            total = a0 + b0 + cin + 2 * a1 + 2 * b1
            self.assertEqual(outs["s0"], total & 1, msg=f"value={value}")
            self.assertEqual(outs["s1"], (total >> 1) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 2) & 1, msg=f"value={value}")

    def test_geometric_4x4_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec_geo_4x4())
        for value in range(512):
            a = sum(((value >> (2 * i)) & 1) << i for i in range(4))
            b = sum(((value >> (2 * i + 1)) & 1) << i for i in range(4))
            cin = (value >> 8) & 1
            outs = combinational_eval(
                plan,
                {
                    "a0": (a >> 0) & 1,
                    "b0": (b >> 0) & 1,
                    "a1": (a >> 1) & 1,
                    "b1": (b >> 1) & 1,
                    "a2": (a >> 2) & 1,
                    "b2": (b >> 2) & 1,
                    "a3": (a >> 3) & 1,
                    "b3": (b >> 3) & 1,
                    "cin": cin,
                },
            )
            total = a + b + cin
            for i in range(4):
                self.assertEqual(outs[f"s{i}"], (total >> i) & 1, msg=f"value={value}")
            self.assertEqual(outs["cout"], (total >> 4) & 1, msg=f"value={value}")

    def test_geometric_8x4_exhaustive_adder_equivalence(self):
        plan = g.build_config(load_spec_geo_8x4())
        for value in range(1 << 17):
            ext, total = adder8_inputs(value)
            outs = eval_sparse_ordered(plan, ext)
            for i in range(8):
                self.assertEqual(outs[i], (total >> i) & 1, msg=f"value={value} s{i}")
            self.assertEqual(outs[8], (total >> 8) & 1, msg=f"value={value} cout")

    def test_geometric_needs_radius_two_for_two_back_carry(self):
        # The carry tile reads the previous carry at linear t-2.  On the snake
        # grid that is Manhattan distance 2, so radius 1 must reject it and
        # radius 2 must accept it on every grid.
        for loader in (load_spec_geo_2x2, load_spec_geo_4x4, load_spec_geo_8x4):
            spec = loader()
            with self.subTest(name=spec["name"]):
                spec["window"] = 1
                with self.assertRaises(g.ConfigError):
                    g.build_config(spec)
                spec["window"] = 2
                plan = g.build_config(spec)
                self.assertTrue(plan["geometric"])

    def test_geometric_rejects_out_of_window_tile_with_coordinates(self):
        spec = {
            "name": "geo_out_of_window",
            "rows": 2,
            "cols": 2,
            "sparse": True,
            "geometric": True,
            "window": 1,
            "inputs": ["a"],
            "outputs": ["o"],
            "tiles": [
                {"name": "t0", "inputs": ["a", "zero", "zero", "zero"], "lut": "0x0001"},
                {"name": "t1", "inputs": ["a", "zero", "zero", "zero"], "lut": "0x0001"},
                {
                    "name": "t2",
                    "inputs": ["a", "zero", "zero", "zero"],
                    "lut": "0x0001",
                },
                {
                    "name": "t3",
                    "inputs": ["t0", "a", "zero", "zero"],
                    "lut": "0x0001",
                },
            ],
            "output_select": ["t3"],
        }
        # t3 (1,0) -> t0 (0,0) is distance 1 (accepted); t3 -> t1 (0,1) is 2.
        spec["tiles"][3]["inputs"][0] = "t1"
        with self.assertRaises(g.ConfigError) as ctx:
            g.build_config(spec)
        text = str(ctx.exception)
        self.assertIn("Manhattan distance 2", text)
        self.assertIn("radius 1", text)
        self.assertIn("strictly earlier", text)

    def test_geometric_requires_sparse(self):
        spec = load_spec4()
        spec["geometric"] = True
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)
        with self.assertRaises(g.ConfigError):
            g.build_config(load_spec4(), geometric=True)

    def test_geometric_rejects_reg_feedback(self):
        spec = load_spec_geo_2x2()
        spec["reg_feedback"] = True
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)
        with self.assertRaises(g.ConfigError):
            g.build_config(load_spec_geo_2x2(), reg_feedback=True)

    def test_geometric_header_and_map_fields(self):
        plan = g.build_config(load_spec_geo_4x4())
        with tempfile.TemporaryDirectory() as tmp:
            paths = g.write_outputs(plan, Path(tmp), str(SPEC_GEO_4X4_PATH))
            header = paths["vh"].read_text()
            self.assertIn("localparam integer FABRIC_ROUTING_SPARSE = 1;", header)
            self.assertIn("localparam integer FABRIC_GEOMETRIC = 1;", header)
            self.assertIn("localparam integer FABRIC_GEO_SNAKE_ROW_MAJOR = 1;", header)
            self.assertIn("localparam integer FABRIC_GEO_MAX_TAPS = 6;", header)
            self.assertIn("localparam integer FABRIC_ROUTING_WINDOW = 2;", header)
            self.assertIn("snake row-major", header)
            map_text = paths["map"].read_text()
            self.assertIn("routing:    geometric sparse/local window", map_text)
            self.assertIn("geometry:   snake row-major", map_text)
            self.assertIn("Manhattan radius 2", map_text)

    def test_non_geometric_headers_stay_unchanged(self):
        # The geometric fields are additive only for geometric images, so an
        # existing sparse image keeps the same header text.
        plan = g.build_config(load_spec4_sparse())
        header = g.format_header(plan, "<test>")
        self.assertNotIn("FABRIC_GEOMETRIC", header)
        self.assertNotIn("snake row-major", header)

    def test_geometric_image_differs_from_linear_sparse(self):
        # The slot order changes (geometric candidates are increasing-index,
        # linear slots are nearest-first), so the packed image is not the same
        # bit pattern even when it maps the same adder.
        for sparse_path, geo_path in (
            (SPEC4_SPARSE_PATH, SPEC_GEO_4X4_PATH),
            (SPEC8_8X4_PATH, SPEC_GEO_8X4_PATH),
        ):
            with self.subTest(geo=geo_path.stem):
                sparse = g.build_config(json.loads(sparse_path.read_text()))
                geo = g.build_config(json.loads(geo_path.read_text()))
                self.assertEqual(geo["window"], 2)
                self.assertNotEqual(sparse["config"], geo["config"])

    def test_geometric_2x2_same_width_as_linear_sparse(self):
        sparse = g.build_config(load_spec_sparse())
        geo = g.build_config(load_spec_geo_2x2())
        self.assertEqual(sparse["layout"]["config_w"], geo["layout"]["config_w"])
        self.assertEqual(sparse["layout"]["in_sel_w"], geo["layout"]["in_sel_w"])


class ValidationTests(unittest.TestCase):
    def base_spec(self) -> dict:
        """A deliberate t0 <-> t1 combinational cycle."""
        return {
            "name": "cycle",
            "rows": 2,
            "cols": 2,
            "inputs": ["a", "b"],
            "outputs": ["o"],
            "tiles": [
                {"name": "t0", "inputs": ["a", "b", "t1", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t1", "inputs": ["a", "b", "t0", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t2", "inputs": ["a", "b", "zero", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t3", "inputs": ["a", "b", "zero", "zero"], "lut": "0x0001", "ff": 0},
            ],
            "output_select": ["t0"],
        }

    def forward_spec(self) -> dict:
        """A lower-index-only (feed-forward clean) spec."""
        return {
            "name": "forward",
            "rows": 2,
            "cols": 2,
            "inputs": ["a", "b"],
            "outputs": ["o"],
            "tiles": [
                {"name": "t0", "inputs": ["a", "b", "zero", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t1", "inputs": ["a", "b", "t0", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t2", "inputs": ["a", "b", "t1", "zero"], "lut": "0x0001", "ff": 0},
                {"name": "t3", "inputs": ["a", "b", "t2", "zero"], "lut": "0x0001", "ff": 0},
            ],
            "output_select": ["t3"],
        }

    def test_feedforward_accepts_lower_index_tiles(self):
        plan = g.build_config(self.forward_spec())
        self.assertTrue(plan["feedforward"])
        self.assertEqual(
            [t["selects"] for t in g.decode_config(plan, plan["config"])["tiles"]],
            [[0, 1, 6, 6], [0, 1, 2, 6], [0, 1, 3, 6], [0, 1, 4, 6]],
        )

    def test_feedforward_default_rejects_higher_index_tile(self):
        with self.assertRaises(g.ConfigError):
            g.build_config(self.base_spec())

    def test_feedforward_rejects_self_reference(self):
        spec = self.forward_spec()
        spec["tiles"][0]["inputs"][2] = "t0"
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_feedforward_rejects_registered_higher_index_tile(self):
        spec = self.base_spec()
        spec["tiles"][1]["ff"] = 1  # registering t1 would break a loop, not the contract
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_experimental_mode_rejects_combinational_cycle(self):
        with self.assertRaises(g.ConfigError):
            g.build_config(self.base_spec(), feedforward=False)

    def test_experimental_mode_registered_tile_breaks_cycle(self):
        spec = self.base_spec()
        spec["tiles"][0]["ff"] = 1
        plan = g.build_config(spec, feedforward=False)  # t0 -> t1 is registered at t0
        self.assertEqual(plan["tiles"][0]["ff"], 1)
        self.assertFalse(plan["feedforward"])

    def test_rejects_unknown_source(self):
        spec = self.forward_spec()
        spec["tiles"][0]["inputs"][0] = "nope"
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_rejects_wrong_tile_count(self):
        spec = self.forward_spec()
        spec["tiles"].pop()
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_rejects_duplicate_tile_names(self):
        spec = self.forward_spec()
        spec["tiles"][1]["name"] = "t0"
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_rejects_output_length_mismatch(self):
        spec = self.forward_spec()
        spec["output_select"] = ["t0", "t1"]
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_rejects_name_collision(self):
        spec = self.forward_spec()
        spec["tiles"][0]["name"] = "zero"
        with self.assertRaises(g.ConfigError):
            g.build_config(spec)

    def test_output_select_can_use_constant(self):
        spec = self.forward_spec()
        spec["tiles"][0]["ff"] = 1
        spec["output_select"] = ["one"]
        plan = g.build_config(spec)
        self.assertEqual(g.decode_config(plan, plan["config"])["output_selects"], [7])


if __name__ == "__main__":
    unittest.main()
