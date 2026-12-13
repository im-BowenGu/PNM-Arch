# VeriFabric measured results

Generated from `reports/report.json` by `python3 scripts/snapshot_report.py`; regenerate after `make verify-full`.

## Toolchain

| Tool | Version |
| --- | --- |
| go | go version go1.24.10 linux/amd64 |
| icepack | unknown (icepack has no --version flag) |
| iverilog | Icarus Verilog version 13.0 (stable) (v13_0) |
| nextpnr | "nextpnr-ice40" -- Next Generation Place and Route (Version 0.11.1) |
| python | Python 3.14.10 |
| vvp | Icarus Verilog runtime version 13.0 (stable) (v13_0) |
| yosys | Yosys 0.51 (git sha1 c4b5190229616f7ebf8197f43990b4429de3e420, g++ 14.3.0 -fPIC -O3) |

## Summary

- Mode: `full`
- Checks: 21/21 passed (0 failed)
- Synthesis memory cap: 8 GiB

## Unit tests

| Suite | Passed/total | Result |
| --- | ---: | --- |
| OpenTile generator | 12/12 | OK |
| Fabric generator | 112/112 | OK |

## Simulation checks

| Check | Metric | Vectors | Config bits | Latency | Checks | Proofs | Window |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| fabric-adder-demo | lut4_ff_tile | — | — | — | 22 | — | — |
| fabric-adder-demo | lut_level_fpga_fabric_adder | 32/32 | 144 | — | 448 | — | — |
| fabric-geometric-demo | geometric_serial_bitstream_2x2_2_bit_adder | 32/32 | 144 | — | 96 | — | 2 |
| fabric-geometric-demo | geometric_serial_bitstream_4x4_4_bit_adder | 512/512 | 617 | — | 2560 | — | 2 |
| fabric-geometric-demo | geometric_serial_bitstream_8x4_8_bit_adder | 131072/131072 | 1238 | — | 1179648 | — | 2 |
| fabric-geometric-pipe-demo | geometric_routing_pipelined_serial_2x2_2_bit_adder | 32/32 | 144 | 2 | 224 | 58 | 2 |
| fabric-geometric-pipe-demo | geometric_routing_pipelined_serial_4x4_4_bit_adder | 512/512 | 617 | 4 | 8192 | 1446 | 2 |
| fabric-geometric-pipe-demo | geometric_routing_pipelined_serial_8x4_8_bit_adder | 131072/131072 | 1238 | 8 | 6029312 | 430750 | 2 |
| fabric-pipe-demo | serial_bitstream_2x2_pipelined_adder | 32/32 | 144 | 2 | 128 | 23 | — |
| fabric-pipe-demo | serial_bitstream_4x4_pipelined_adder | 512/512 | 617 | 4 | 5632 | 797 | — |
| fabric-pipe-route-demo | serial_bitstream_2x2_routing_pipelined_adder | 32/32 | 144 | 2 | 224 | 58 | — |
| fabric-pipe-route-demo | serial_bitstream_4x4_routing_pipelined_adder | 512/512 | 617 | 4 | 8192 | 1446 | — |
| fabric-regfb-demo | registered_feedback_4x4_4_bit_counter | — | 612 | — | 21 | — | — |
| fabric-regfb-demo | registered_feedback_4x4_mod_3_fsm | — | 602 | — | 10 | — | — |
| fabric-scale-demo | sparse_serial_bitstream_8x4_8_bit_adder | 131072/131072 | 1238 | 0 | 1179648 | — | 4 |
| fabric-scale-demo | sparse_serial_bitstream_8x8_8_bit_adder | 131072/131072 | 2431 | 0 | 1179648 | — | 4 |
| fabric-serial-demo | serial_bitstream_2x2_2_bit_adder | 32/32 | 144 | — | 96 | — | — |
| fabric-serial-demo | serial_bitstream_4x4_4_bit_adder | 512/512 | 617 | — | 2560 | — | — |
| fabric-sparse-demo | sparse_serial_bitstream_2x2_2_bit_adder | 32/32 | 144 | — | 96 | — | 4 |
| fabric-sparse-demo | sparse_serial_bitstream_4x4_4_bit_adder | 512/512 | 553 | — | 2560 | — | 4 |
| fabric-sparse-pipe-demo | sparse_routing_pipelined_serial_2x2_2_bit_adder | 32/32 | 144 | 2 | 224 | 58 | 4 |
| fabric-sparse-pipe-demo | sparse_routing_pipelined_serial_4x4_4_bit_adder | 512/512 | 553 | 4 | 8192 | 1446 | 4 |
| fabric-sparse-pipe-demo | sparse_routing_pipelined_serial_8x4_8_bit_adder | 131072/131072 | 1238 | 8 | 6029312 | 430750 | 4 |

Additional simulation metrics:

- `opentile-profiles` / `profiles`: ternary_matvec_tile, ternary_matvec_tile_16x8, ternary_matvec_tile_bram, ternary_matvec_tile_binpres, ternary_matvec_tile_multimode, ternary_matvec_tile_memimage, open_tile_array, open_tile_array_16x8
- `opentile-profiles` / `profiles_passed`: 8
- `opentile-profiles` / `profiles_total`: 8
- `tile-program-demo` / `binpres_cycles`: 387
- `tile-program-demo` / `ternary_cycles`: 387

## Yosys mapping

| Row | Cells | Incl. scopeinfo | LUT4 | DFF | CARRY | BRAM |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 16x8_tiles1 | 2438 | — | 1283 | 864 | 286 | 1 |
| 16x8_tiles2 | 4704 | — | 2476 | 1679 | 539 | 2 |
| 2x2_experimental_full_crossbar_feedforward_0 | 384 | 389 | 236 | 148 | 0 | 0 |
| 2x2_runtime_fabric_feed_forward_static_config_0 | 364 | 369 | 216 | 148 | 0 | 0 |
| 2x2_serial_runtime_144_bit_shift_reg | 509 | 514 | 217 | 292 | 0 | 0 |
| 2x2_serial_runtime_geometric_pipeline_geo_1_p_1 | 513 | 518 | 217 | 296 | 0 | 0 |
| 2x2_serial_runtime_geometric_sparse_1_geo_1_w_2 | 509 | 514 | 217 | 292 | 0 | 0 |
| 2x2_serial_runtime_pipelined_image_config_blind | 509 | 514 | 217 | 292 | 0 | 0 |
| 2x2_serial_runtime_routing_pipelined_pipeline_1 | 513 | 518 | 217 | 296 | 0 | 0 |
| 2x2_serial_runtime_sparse_local_sparse_1_w_4 | 509 | 514 | 217 | 292 | 0 | 0 |
| 2x2_serial_runtime_sparse_pipeline_sparse_1_p_1 | 513 | 518 | 217 | 296 | 0 | 0 |
| 4x4_serial_runtime_617_bit_shift_reg | 2769 | 2786 | 1519 | 1250 | 0 | 0 |
| 4x4_serial_runtime_geometric_pipeline_geo_1_p_1 | 2533 | 2550 | 1267 | 1266 | 0 | 0 |
| 4x4_serial_runtime_geometric_sparse_1_geo_1_w_2 | 2517 | 2534 | 1267 | 1250 | 0 | 0 |
| 4x4_serial_runtime_pipelined_image_config_blind | 2769 | 2786 | 1519 | 1250 | 0 | 0 |
| 4x4_serial_runtime_regfb_counter_612_bit | 2671 | 2688 | 1415 | 1256 | 0 | 0 |
| 4x4_serial_runtime_regfb_dense_shape_617_bit | 3249 | 3266 | 1983 | 1266 | 0 | 0 |
| 4x4_serial_runtime_regfb_mod_3_fsm_602_bit | 2616 | 2633 | 1380 | 1236 | 0 | 0 |
| 4x4_serial_runtime_routing_pipelined_pipeline_1 | 2785 | 2802 | 1519 | 1266 | 0 | 0 |
| 4x4_serial_runtime_sparse_local_sparse_1_w_4 | 2297 | 2314 | 1175 | 1122 | 0 | 0 |
| 4x4_serial_runtime_sparse_pipeline_sparse_1_p_1 | 2313 | 2330 | 1175 | 1138 | 0 | 0 |
| 8x4_serial_runtime_geometric_pipeline_geo_1_p_1 | 6347 | 6380 | 3807 | 2540 | 0 | 0 |
| 8x4_serial_runtime_geometric_sparse_1_geo_1_w_2 | 6315 | 6348 | 3807 | 2508 | 0 | 0 |
| 8x4_serial_runtime_sparse_local_sparse_1_w_4 | 6112 | 6145 | 3604 | 2508 | 0 | 0 |
| 8x4_serial_runtime_sparse_pipeline_sparse_1_p_1 | 6143 | 6176 | 3603 | 2540 | 0 | 0 |
| 8x4_tiles1 | 2008 | — | 1045 | 668 | 290 | 1 |
| 8x4_tiles2 | 3871 | — | 2026 | 1289 | 546 | 2 |
| 8x4_tiles4 | 7609 | — | 4000 | 2531 | 1058 | 4 |
| 8x8_serial_runtime_sparse_local_sparse_1_w_4 | 12017 | 12082 | 7091 | 4926 | 0 | 0 |
| binary_only_op_1_cfg_off | 6843 | — | 3702 | 2891 | 247 | 0 |
| configured_adder_static_config_1 | 10 | 15 | 10 | 0 | 0 | 0 |
| configured_pipelined_adder_2x2_latency_2 | 14 | 19 | 10 | 4 | 0 | 0 |
| configured_pipelined_adder_4x4_latency_4 | 28 | 45 | 20 | 8 | 0 | 0 |
| configured_regfb_4x4_counter_reg_feedback_1 | 10 | 27 | 6 | 4 | 0 | 0 |
| configured_regfb_4x4_mod_3_fsm_reg_feedback_1 | 4 | 21 | 2 | 2 | 0 | 0 |
| runtime_configurable_op_input_cfg | 6852 | — | 3709 | 2893 | 247 | 0 |
| ternary_baseline_op_0_cfg_off | 3600 | — | 2092 | 1258 | 247 | 0 |

## nextpnr route

| Row | LC | LC% | IO | GB | Fmax | loops |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| fixed | 12/7680 | 0 | 14/206 | 0/8 | none (no interior timing paths) | none |
| geo2 | 511/7680 | 6 | 13/206 | 4/8 | 27.7 MHz | none |
| geo2r | 511/7680 | 6 | 13/206 | 4/8 | 96.14 MHz | none |
| geo4 | 2519/7680 | 32 | 19/206 | 4/8 | 6.39 MHz | none |
| geo4r | 2519/7680 | 32 | 19/206 | 4/8 | 76.27 MHz | none |
| geo8x4 | 6317/7680 | 82 | 31/206 | 4/8 | 3.16 MHz | none |
| geo8x4r | 6317/7680 | 82 | 31/206 | 4/8 | 73.02 MHz | none |
| opentile-array-pnr | 3881/7680 | 50 | 93/206 | 2/8 | 71.5512 MHz | — |
| opentile-pnr | 2217/7680 | 28 | 121/206 | 2/8 | 76.864 MHz | — |
| pipe2 | 12/7680 | 0 | 14/206 | 1/8 | 655.31 MHz | none |
| pipe4 | 22/7680 | 0 | 32/206 | 1/8 | 345.07 MHz | none |
| regfb4counter | 12/7680 | 0 | 23/206 | 1/8 | 217.11 MHz | none |
| regfb4fsm | 6/7680 | 0 | 21/206 | 1/8 | 379.94 MHz | none |
| runtime | 366/7680 | 4 | 159/206 | 3/8 | 26.1 MHz | none |
| serial2 | 511/7680 | 6 | 13/206 | 4/8 | 27.87 MHz | none |
| serial2p | 511/7680 | 6 | 13/206 | 4/8 | 27.87 MHz | none |
| serial2r | 511/7680 | 6 | 13/206 | 4/8 | 93.31 MHz | none |
| serial2s | 511/7680 | 6 | 13/206 | 4/8 | 27.44 MHz | none |
| serial4 | 2771/7680 | 36 | 19/206 | 4/8 | 6.32 MHz | none |
| serial4p | 2771/7680 | 36 | 19/206 | 4/8 | 6.32 MHz | none |
| serial4r | 2771/7680 | 36 | 19/206 | 4/8 | 74.72 MHz | none |
| serial4rc | 2657/7680 | 34 | 10/206 | 4/8 | 72.11 MHz | none |
| serial4rf | 2602/7680 | 33 | 8/206 | 4/8 | 70.23 MHz | none |
| serial4rfb | 3235/7680 | 42 | 19/206 | 4/8 | 73.49 MHz | none |
| serial4s | 2299/7680 | 29 | 19/206 | 4/8 | 6.36 MHz | none |
| serial8x4s | 6114/7680 | 79 | 31/206 | 4/8 | 3.12 MHz | none |
| sparse2r | 511/7680 | 6 | 13/206 | 4/8 | 96.07 MHz | none |
| sparse4r | 2299/7680 | 29 | 19/206 | 4/8 | 84.17 MHz | none |
| sparse8x4r | 6113/7680 | 79 | 31/206 | 4/8 | 79.54 MHz | none |

## Notes

- Measurement types in the source report are simulation, unit-test, structural-check, yosys-mapping, nextpnr-route, and calculated.
- Routed Fmax is a nextpnr estimate; placement is not deterministic, so reruns can vary between runs at the same footprint.
- No board, power, thermal, silicon, or system-throughput measurement is reported here.
