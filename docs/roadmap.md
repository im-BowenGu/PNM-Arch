# VeriFabric roadmap

Phased plan for VeriFabric: a FOSS soft reconfigurable compute fabric
(overlay) described in Verilog. Each phase has a **measurable milestone**,
what is **proven** at exit, and the **claims allowed**. The roadmap is grounded
in the artifacts that already exist in this repo.

## Naming / scope (applies to every phase)

- **VeriFabric** — the project: a reusable, reconfigurable compute fabric
  overlay in Verilog.
- **OpenTile** — the tile IP / family. The current measured example
  configuration is `ternary_matvec_tile` (BitNet b1.58-style ternary matvec).
- **FORSS** — the system-level adaptation of PNM to FPGA nodes, specified in
  [forss/README.md](forss/README.md). It is not a VeriFabric result and does
  not change the measured phases below.

## Honesty notes (non-negotiable)

- **No LUT-level FPGA clone claim.** VeriFabric is an overlay / soft fabric,
  not a drop-in FPGA fabric implementation.
- **No full Verilog-to-bitstream toolchain claim.** There is no custom
  place-and-route or bitstream compiler here. "Programming" means Verilog
  configuration/parameters plus a memory-image/config image loaded at runtime
  (`$readmemh` / host write port). FPGA implementation uses the normal
  open-source flow (Yosys/nextpnr/icepack).
- **"Programmable using Verilog" is qualified.** Static parameter changes
  require rebuild/resynth of that configuration. Runtime reload means loading a
  new memory/config image into the fabric without resynthesizing logic.
- **Numbers are proxies unless stated otherwise.** Simulation cycle counts,
  Yosys cell/LUT counts, and nextpnr routed Fmax are measured proxies; they are
  not silicon measurements, not board-measured timing/power, and not
  system-level throughput claims.
- **No power/TOPS claims unless measured.** Do not publish power, TOPS, TOPS/W,
  or equivalent system performance numbers without a stated measurement method
  and reproduced result.
- **Projections are labeled projections.** The larger 512-node/64 TB PNM
  chassis and AI/BitNet end-to-end serving figures are motivation/background
  projections, not measured VeriFabric results.

## Phases

### P0 — Baseline & reframing (this phase)

**Milestone (measurable):**
- README, profile docs, and report banner present VeriFabric/OpenTile naming and
  the honest programming model.
- Existing measured baseline remains reproducible:
  - `bash reproduce.sh --self-check`
  - `cd sim && go run ./cmd/pnmt hdl-profiles`
  - (when tools available) `bash tile_report.sh`, `bash synth_tile.sh`,
    `./pnr_ice40.sh`

**Proven at exit:**
- The repo has a clear front door (VeriFabric) and a named tile IP (OpenTile).
- The ternary matvec example configuration still passes its self-checking RTL
  sim and keeps its recorded measured numbers/caveats.

**Claims allowed:**
- "FOSS soft reconfigurable compute fabric overlay in Verilog, with a measured
  OpenTile ternary-matvec example configuration."
- The specific measured sim/synth/PnR numbers already recorded, with their
  stated caveats.

**Not claimed:** LUT-level FPGA clone, full bitstream toolchain, silicon,
board-measured power/timing, system/AI throughput.

### P1 — Reusable tile IP hardening

**Milestone (measurable):**
- OpenTile interface documented as a stable contract (ports, memory map,
  handshake, parameters, reset/start/done semantics).
- Parameterized configurations (at least the existing 4x2 smoke and 16x8
  default, plus one larger shape) pass self-checking sim with deterministic
  cycle counts recorded.
- `tile_report.sh` (or equivalent) reports shape/params/cycles/cells/tool
  versions for a chosen configuration.

**Proven at exit:**
- The tile is reusable as an IP block with a documented, test-checked
  contract; shape/config changes are driven by parameters.

**Claims allowed:**
- "Parameterized, reusable OpenTile IP with self-checking sims and measured
  cycle/cell reports for selected configurations."

**Not claimed:** General-purpose FPGA fabric; performance beyond measured
configs.

**P1 implementation status (runtime-configurable PE, measured):**

- [x] `cfg_op[1:0]` is a runtime input on `ternary_matvec_tile.v`, latched at
  `start`; it is additive and does not change or rename existing ports or
  parameters. `cfg_op = 2'b00` preserves the pre-P1 ternary behavior and
  cycle count bit-for-bit (16x8: 1491 cycles).
- [x] `cfg_op = 2'b01` selects a real second op: **binary-presence
  accumulate** (any nonzero weight byte contributes `+1`, zero contributes
  `0`) feeding the existing select-add engine. This is not an INT8×INT8
  multiplier and is not claimed as one.
- [x] Self-checking evidence: 16x8 binary-presence passes with an exact
  integer oracle at 1491 cycles; the combined `MODE=2` run loads one weight
  image, runs ternary, reconfigures `cfg_op` at runtime, runs binary presence,
  checks both exact oracles, and requires the two result vectors to differ.
  Both passes are 1491 cycles.
- [x] `cd sim && go run ./cmd/pnmt hdl-profiles` covers default 4x2, 16x8,
  BRAM, binary-presence, and combined runtime reconfiguration.
- [x] Measured mapping delta with Yosys 0.51 `synth_ice40 -noabc -noabc9`,
  `PNM_SYNTH_MEM_GB=8` via `tile_cfg_report.sh`. The initial P1 measurement
  (before the P2 memory-mapped config path) was configurable tile 6844 cells /
  3703 `SB_LUT4` / 2891 `SB_DFF*` / 247 `SB_CARRY`; ternary-only baseline
  (`cfg_op` tied 0) 3600 / 2092 / 1258 / 247; binary-only (`cfg_op` tied 1)
  6843 / 3702 / 2891 / 247. Most of the delta versus ternary-only is retained
  full-byte `node_mem` state, not the 1-bit config register (configurable is
  within one LUT/cell of binary-only). P2 re-measures the current tile at
  6852 cells; see P2 below.
- Caveats: the delta is a pre-place-and-route mapping proxy, not power or
  timing; P2 below refreshes both the mapping and routed numbers for the
  memory-mapped config path. The op-select input is one runtime mode bit, not
  arbitrary Verilog reconfiguration or a bitstream toolchain.

### P2 — Config / programming surface

**Milestone (measurable):**
- A documented memory-image/config format for tile contents (weights/data) and
  a loader path (host write port / `$readmemh`) with a self-checking test.
- A runtime reload demo: load image A, run, load image B, run, both pass
  without resynthesis (sim; FPGA demo if available).
- Config examples checked in as named profiles/configs.

**Proven at exit:**
- Runtime reprogramming of workload data/config image without resynthesizing
  logic is demonstrated and reproducible.

**Claims allowed:**
- "Runtime-reloadable overlay configuration via memory image / host write path;
  static logic config via Verilog parameters (rebuild/resynth for logic
  changes)."

**Not claimed:** Bitstream compatibility with vendor FPGAs; full software
toolchain.

**P2 implementation status (memory-image config, measured):**

- [x] The tile reserves host-write address `CFG_ADDR = {ADDRW{1'b1}}`
  (`16'hFFFF` at the default `ADDRW=16`), outside the weight region and
  `MEM_DEPTH`. The write is intercepted and not forwarded to `node_mem`;
  weight writes and the memory depth need are unchanged.
- [x] Writing `CFG_ADDR` latches a config word: bit 0 selects the op
  (`0` ternary, `1` binary presence), bit 1 is valid/enable, remaining bits
  reserved. Reset leaves the word `0` (invalid), so the default path is
  bit-identical and keeps 1491 cycles for 16x8.
- [x] Effective op precedence is explicit and sampled at the accepted `start`:
  valid memory-mapped config word, else the existing `cfg_op` input, else
  ternary. The op is not re-sampled mid-pass.
- [x] Self-checking evidence (`MODE=3`): load one weight image, write the
  config word through the host write port, run ternary, overwrite the word,
  run binary presence, with no reset and no resynthesis. Both exact oracles
  pass at 1491 cycles, the result vectors must differ, and `cfg_op` is held at
  `2'b01` for both passes so the valid ternary config word must win the first
  pass. PASS line:
  `*** MEMORY-IMAGE RECONFIG TILE TEST PASSED (ternary cycles=1491, binpres cycles=1491) ***`.
- [x] `cd sim && go run ./cmd/pnmt hdl-profiles` covers default 4x2, 16x8,
  BRAM, binary-presence, combined `cfg_op` reconfiguration, and the
  host-write-port config-image case (6 tests).
- [x] Refreshed mapping and routed numbers for the current configurable RTL
  (Yosys 0.51 `synth_ice40 -noabc -noabc9`, `PNM_SYNTH_MEM_GB=8`):
  - LUT-RAM mapping (`MEM_STYLE=0`, `tile_cfg_report.sh`): runtime configurable
    6852 cells / 3709 `SB_LUT4` / 2893 `SB_DFF*` / 247 `SB_CARRY`; binary-only
    baseline (`cfg_op=1`, config address disabled) 6843 / 3702 / 2891 / 247;
    ternary-only baseline (`cfg_op=0`, config address disabled) 3600 / 2092 /
    1258 / 247. The memory-mapped config path is +9 cells / +7 LUT4 / +2 DFF
    over binary-only.
  - Routed (`MEM_STYLE=1`, `PNM_SYNTH_MEM_GB=8 ./pnr_ice40.sh`): 2653 cells /
    1433 `SB_LUT4` / 926 `SB_DFF*` / 290 `SB_CARRY` / 1 `SB_RAM40_4K`;
    2217/7680 logic cells (28%); routed Fmax 76.86 MHz; 1491 cycles = 19.398 us
    at Fmax; 135100-byte bitstream. `pnr_ice40.md` and the front-door README
    table carry these numbers.
- Caveats: the "config image" is a memory/config word loaded through the host
  write port, not a vendor FPGA bitstream; there is no custom bitstream
  toolchain. Only the op-select and valid bits are defined in the config word
  (remaining bits reserved). The routed Fmax/latency are a nextpnr estimate and
  a calculated latency (no ABC, no board, no power); the mapping deltas are
  pre-place-and-route proxies. This slice adds the runtime config-image path;
  it does not add a separate named static-profile/config-file library.

### P3 — Fabric scaling

**Milestone (measurable):**
- Multi-tile composition (>=2 tiles) with a documented streaming/interconnect
  contract and a self-checking end-to-end sim.
- Synthesis/PnR resource and timing reported per configuration/scale point.
- Deterministic cycle count (or bounded, documented latency) for the composed
  flow.

**Proven at exit:**
- Tiles compose into a small fabric with measured scaling behavior.

**Claims allowed:**
- "Composable OpenTile fabric with measured area/timing/cycle scaling for N
  tested configurations."

**Not claimed:** Unlimited scaling; bandwidth/latency beyond measured configs.

**P3 implementation status (column-parallel array, measured):**

- [x] `implementations/profiles/open_tile_array.v` instantiates `TILES`
  (default 2) copies of `ternary_matvec_tile` with pass-through `N`, `EFF`,
  `MEM_DEPTH`, `CAS`, `ADDRW`, `WIDTH`, `PREFETCH`, `MEM_STYLE`.
  - `start` is broadcast; `done` is a one-cycle pulse when every tile has
    finished (per-tile done mask; equal tiles finish together); `cycles` is the
    maximum of the per-tile counters, equal to tile 0's count for equal tiles,
    and stops on the same edge as `done`.
  - `hidden_valid/hidden_data` are broadcast (one shared hidden vector).
  - Host write: `wr_tile` selects a tile; its `wr_en/wr_addr/wr_data` (including
    the reserved per-tile `CFG_ADDR`) are local to that tile.
  - Read: `out_tile` + `out_addr` select one tile's result word.
  - `cfg_op` is `[TILES*2-1:0]`, two bits per tile; tile `t` uses
    `cfg_op[2*t +: 2]`.
  - Each tile computes the same gate/act projection and its own down slice, so
    the array produces `TILES*N` output rows. Gate weights are duplicated in
    every tile (`TILES*EFF*N` gate words); this is a column-parallel MVP, not a
    NoC, and there is no inter-tile traffic or shared memory.
- [x] `implementations/profiles/tb_open_tile_array.v` self-checks exact integer
  oracles for every `(tile,row)` pair at `TILES=2`, 4x2 (105 cycles) and 16x8
  (1491 cycles), with `-P` overrides. It loads the same `wu` and a distinct
  `wd` slice per tile, streams one hidden vector, and checks per-tile
  configuration independence:
  - pass A: per-tile `cfg_op` (even ternary, odd binary presence);
  - pass B: write the opposite op into each tile's own `CFG_ADDR` while holding
    `cfg_op` at the pass-A value; the valid per-tile config word must win and
    each tile's result must flip.
  PASS lines:
  `*** PER-TILE CONFIG CHECK PASSED (TILES=2, cfg_op + CFG_ADDR) ***` and
  `*** OPEN TILE ARRAY TEST PASSED (TILES=2, N=4|16, EFF=2|8, cycles=105|1491) ***`.
  The same bench also passes at `TILES=4`, 4x2 (105 cycles).
- [x] `cd sim && go run ./cmd/pnmt hdl-profiles` includes the array default and
  16x8 cases with the existing six profile tests: 8/8 pass.
- [x] `bash reproduce.sh --self-check` covers the new RTL, bench, and scripts:
  OK.
- [x] Measured mapping scaling (Yosys 0.51 `synth_ice40 -noabc -noabc9`,
  `MEM_STYLE=1`, `PNM_SYNTH_MEM_GB=8`, `bash tile_array_report.sh`; pre-PnR
  proxy, no timing/power/ABC):
  - 16x8: `TILES=1` 2438 cells / 1283 `SB_LUT4` / 864 `SB_DFF*` / 286
    `SB_CARRY` / 1 `SB_RAM40_4K`; `TILES=2` 4704 / 2476 / 1679 / 539 / 2.
  - 8x4: `TILES=1` 2008 / 1045 / 668 / 290 / 1; `TILES=2` 3871 / 2026 / 1289 /
    546 / 2; `TILES=4` 7609 / 4000 / 2531 / 1058 / 4.
  - The `TILES=1` row is the array top (no per-tile debug peek ports), so it is
    the scaling baseline, not the standalone tile's 2653-cell routed build.
- [x] Measured 2-tile 16x8 PnR on iCE40 HX8K
  (`PNM_SYNTH_MEM_GB=8 bash pnr_array_ice40.sh`; nextpnr routed estimate):
  4704 mapped cells / 2476 `SB_LUT4` / 1679 `SB_DFF*` / 539 `SB_CARRY` / 2
  `SB_RAM40_4K`; 3881/7680 `ICESTORM_LC` (50%), 2/32 `ICESTORM_RAM`, 93/206
  `SB_IO`, 2/8 `SB_GB`; routed Fmax **71.55123138427734 MHz**; 1491 cycles =
  **20.838 us** derived; 135100-byte packed bitstream (fixed HX8K image size).
  The 2-tile 16x8 design fits without downscaling. Against the single-tile
  routed baseline (2217 LC, 76.86 MHz, 19.398 us), the second tile adds 1.75x
  the nextpnr LC and 7.4% derived latency while doubling the output rows
  (`2*N` vs `N`) per pass.
- Caveats: this is column-parallel composition, not a general NoC; gate
  weights are duplicated per tile; only `TILES=1,2,4` mapping and the `TILES=2`
  16x8 route were measured; the Fmax is a nextpnr estimate and the latency is
  calculated from the simulation cycle count; no ABC, board measurement, power,
  or system-level throughput claim. The bitstream size is device-fixed and not
  a design-size metric.

### P4 — Workload / config library

**Milestone (measurable):**
- A small library of measured example configs (e.g. multiple matvec shapes;
  optionally one additional simple kernel) each with a self-checking test and
  recorded sim/synth numbers.
- A reproducible report matrix (command -> config -> cycles/cells/Fmax).

**Proven at exit:**
- The fabric is reusable across more than one measured configuration/workload
  shape.

**Claims allowed:**
- "Reusable fabric with a library of measured configurations; results are
  configuration-specific and reproducible."

**Not claimed:** Complete ML operator coverage; end-to-end model accuracy.

**P4 implementation status (spec → memory-image generator, measured):**

- [x] `implementations/profiles/gen_tile_config.py` turns a small JSON spec
  (`N`, `EFF`, `op`, `cas`, `prefetch`, optional `mem_depth`, weight/hidden
  pattern or explicit lists) into `weights.hex` (`2*N*EFF` address-ordered
  words), `hidden.hex` (`N` INT8 beats), `config.hex` (one valid config word),
  and `expected.vh` (exact expected gate/act/out bytes). It is deterministic
  and rejects a bad op, non-positive `N`/`EFF`, wrong explicit weight counts,
  out-of-byte values, and too-small `mem_depth`.
- [x] `implementations/profiles/tb_tile_config_image.v` loads a generated image
  with `$readmemh`, writes the weights through the host write port, writes the
  generated config word to `CFG_ADDR`, streams the generated hidden vector, and
  checks every gate/act/output byte against the included `expected.vh`. It
  drives `cfg_op` with the opposite op of the image so the valid config word
  must win; `$fatal` on shape/header mismatch, output mismatch, or timeout.
- [x] Two checked-in demo specs (`specs/ternary_8x4.json`,
  `specs/binpres_8x4.json`) both pass at `N=8`, `EFF=4`, `CAS=1`,
  `PREFETCH=8`, 64 weight words, in 387 cycles each:
  `*** TILE CONFIG-IMAGE TEST PASSED (op=ternary, ... cycles=387) ***` and
  `*** TILE CONFIG-IMAGE TEST PASSED (op=binpres, ... cycles=387) ***`.
  The count matches the existing `tb_ternary_matvec_tile` 8x4 run.
- [x] `implementations/profiles/test_gen_tile_config.py` has 12 `unittest`
  cases covering validation, hex length/order, deterministic patterns,
  header contents, and hand-computed ternary/binary-presence oracles. Run:
  `python3 -m unittest discover -s implementations/profiles -p 'test_gen_tile_config.py' -v`.
- [x] `bash tile_program_demo.sh` generates both images into a temp directory,
  compiles/runs the bench with `iverilog`/`vvp`, and fails unless both PASS
  lines appear. `bash reproduce.sh --self-check` knows the new files, and the
  non-self-check run executes the generator unit tests and the demo.
- [x] Existing `cd sim && go run ./cmd/pnmt hdl-profiles` is unchanged and
  still passes all 8 profile tests.
- Caveats: this is a convenience spec→memory/config-image generator, not a
  custom HDL compiler, synthesizer, place-and-route tool, or bitstream
  compiler. It changes runtime data/config images only; `N`/`EFF` changes still
  require resynthesis. Only the 8x4 demo point is measured here, and this slice
  does not add new synthesis/Fmax points or additional workload kernels.

### P5 — Evidence & packaging

**Milestone (measurable):**
- Reproduce/CI/self-check covers the supported config matrix; release artifact
  bundles include logs/reports.
- Board-target evidence where feasible (explicitly labeled as board-measured vs
  routed-estimate vs sim).
- Docs clearly separate measured results, proxies, and projections.

**Proven at exit:**
- A third party can run the documented commands and reproduce the reported
  measured numbers for supported configurations.

**Claims allowed:**
- "Reproducible, measured evidence for the supported VeriFabric/OpenTile
  configurations, with explicit measurement method and caveats."

**Not claimed:** Production silicon, tapeout-ready signoff, or any claim that
  violates the honesty notes above.

**Status (P5 evidence tooling in this checkout):**
- `make verify` (alias `make report`) runs
  `scripts/verifabric_report.py --fast`: the structural self-check, both
  generator unit-test suites (12 + 112 cases), `bash tile_profiles_demo.sh`
  (the same eight OpenTile profile configurations as
  `cd sim && go run ./cmd/pnmt hdl-profiles`), and the fast fabric/tile demos.
  The profile demo is a standalone shell flow so the matrix does not need the
  sim Go module to build. It writes `reports/report.json` and
  `reports/report.md` and exits non-zero when a required check fails.
- `make verify-full` (alias `make report-full`) adds the Yosys mapping scripts
  (`fabric/synth_fabric.sh`, `tile_cfg_report.sh`, `tile_array_report.sh`) and
  the nextpnr/icepack place-and-route scripts (`fabric/pnr_fabric.sh`,
  `pnr_ice40.sh`, `pnr_array_ice40.sh`) under `PNM_SYNTH_MEM_GB=8`.
- Every row records its command, working directory, exit status, duration,
  parsed metrics, and a short raw-output tail on failure. Metrics are labelled
  `simulation`, `yosys-mapping`, `nextpnr-route`, or `calculated`; a successful
  command with unparsable output keeps its status and tail instead of inventing
  numbers.
- `make verify-fabric` adds the cheap `tile_cfg_report.sh` Yosys mapping to the
  fast matrix under the same 8 GiB cap; it still needs no place-and-route.
- CI: `.github/workflows/verify.yml` builds `.#verify-fabric`, which runs `make
  verify-fabric` (deliberately without nextpnr/icestorm by omitting those
  inputs) and uploads `reports/`. `reproduce.sh --self-check` lists the new
  Makefile, report script, and workflow paths.
- Still not covered: board/silicon/power/thermal measurement, ABC-optimised
  mapping, multi-clock timing, and deterministic bitstream comparison (nextpnr
  placement varies between runs). The 8x8 sparse image is a measured fit
  failure on HX8K, not a routed result.

### LUT-level fabric MVP (separate architecture demo, measured)

This is a deliberately small LUT-level soft-FPGA fabric, parallel to the
OpenTile overlay above and documented in [`fabric/README.md`](../fabric/README.md).
It exists to make the literal "LUT-level FPGA in Verilog" part of the project
concrete without conflating it with the OpenTile compute overlay.

**Milestone (measurable):**
- `fabric/lut4_ff.v`: a 4-input LUT with 16 truth-table bits and an optional
  registered output selected by one config bit.
- `fabric/fpga_fabric.v`: a parameterized `ROWS x COLS` (default 2x2) LUT4+FF
  fabric with feed-forward input routing (`FEEDFORWARD=1`, default), a parallel
  config bus with `cfg_load`, and a `STATIC_CONFIG` fixed-image mode.
  `FEEDFORWARD=0` preserves the legacy fully-connected crossbar as an explicit
  experimental mode. `SPARSE=1` (default `0`) selects a local input pool:
  external inputs, constants 0/1, and the previous `WINDOW` tiles (default 4) per
  tile input, with the shared pool still driving the external output muxes.
  `GEOMETRIC=1` (default `0`, requires `SPARSE=1`) replaces the linear window
  with strictly earlier tiles inside a Manhattan radius `WINDOW` on a
  snake-mapped grid (row 0 left-to-right, row 1 right-to-left, ...).
  `PIPELINE=1` registers every tile output in the inter-tile
  route (no combinational tile-output-to-tile-input bypass); default `0` keeps
  the combinational route.
- `fabric/fabric_layout.vh`: shared width formulas (`NTILES`, `POOL_N`,
  `SEL_W`, `TILE_CFG_W`, `CONFIG_W`) included by the parallel and serial
  fabric modules so their configuration widths cannot drift, plus the sparse
  and geometric modes' `IN_POOL_N`, `IN_SEL_W`, `IN_SLOTS`, and mode-aware
  tile/config widths.
- `fabric/fabric_geometry.vh`: constant snake-grid functions (`row`, `col`,
  Manhattan `dist`, in-window `count`/`max_count`, `tap`) included inside the
  fabric modules for `GEOMETRIC=1`; no state and no configuration bits.
- `fabric/fpga_fabric_serial.v`: a serial-config wrapper that shifts a
  `CONFIG_W`-bit LSB-first stream into a register and drives the same parallel
  bus on `cfg_load`. It is a simple shift register, not a vendor bitstream;
  `PIPELINE`, `SPARSE`, `GEOMETRIC`, and `WINDOW` pass through to the fabric.
- A hand-written mapper (`fabric/gen_fabric_config.py`) that packs a small JSON
  netlist into a Verilog `localparam` header, a hex image, a comment map, and a
  LSB-first `bitstream.hex`, with validation and default feed-forward rejection
  (lower-index tile inputs only); `--no-feedforward` keeps the experimental
  combinational-cycle check. `--pipeline` / spec `"pipeline": true` records the
  `PIPELINE=1` route-latency accounting (`FABRIC_IMG_PIPE_LATENCY` and per-output
  pipe latencies) without changing packed image bytes. `--sparse` /
  `"routing": "sparse"` (or `"sparse": true`) plus `--window` selects the
  local-window mode and rejects a source outside the window and the
  `--no-feedforward --sparse` combination. `--geometric` / `"geometric": true`
  (or `"routing": "geometric"`) selects the snake-grid Manhattan window, requires
  sparse routing, and rejects a source that is not strictly earlier or outside
  the radius with a message naming both tiles' coordinates and the distance.
- Specs for a 2-bit adder on 2x2 (`fabric/specs/adder_2x2.json`) and a 4-bit
  adder on 4x4 (`fabric/specs/adder4_4x4.json`, 8 LUTs used, 8 spare tiles).
  Sparse variants reuse the same netlists: `fabric/specs/adder_2x2_sparse.json`
  and `fabric/specs/adder4_4x4_sparse.json` (`"routing": "sparse"`,
  `"window": 4`).
- Scale-point specs for an 8-bit ripple-carry adder (17 inputs, 9 outputs, two
  LUTs per bit, 16 used tiles in carry-chain order) on the larger sparse
  fabrics: `fabric/specs/adder8_8x4_sparse.json` (32 tiles, 1238-bit image) and
  `fabric/specs/adder8_8x8_sparse.json` (64 tiles, 2431-bit image); the unused
  tiles are constant spares.
- Geometric-routing specs reuse the same adder netlists with
  `"routing": "geometric"`, `"window": 2`:
  `fabric/specs/adder_2x2_geometric.json` (144-bit image, 3 candidate slots),
  `fabric/specs/adder4_4x4_geometric.json` (617-bit image, 6 candidate slots),
  and `fabric/specs/adder8_8x4_geometric.json` (1238-bit image, 6 candidate
  slots).`WINDOW=2` is the smallest radius that accepts the carry chain; the tab
  at `t-2` is Manhattan distance 2.
- Combined sparse+pipeline specs (`"routing": "sparse"`, `"window": 4`,
  `"pipeline": true`): `fabric/specs/adder_2x2_sparse_pipe.json`,
  `fabric/specs/adder4_4x4_sparse_pipe.json`, and
  `fabric/specs/adder8_8x4_sparse_pipe.json` map the same netlists with
  `SPARSE=1` + `PIPELINE=1`. Their `.hex`/`bitstream.hex` are byte-identical to
  the plain sparse specs (route registers are elaboration, not configuration)
  and their route latency is 2/4/8.
- A `register_tiles` spec field (`true`, a tile-name list, or default `false`)
  that sets the per-tile registered-output bit `cfg[16]`. The generator emits
  `FABRIC_IMG_LATENCY`, `FABRIC_REGISTERED_TILES`, and per-output latency in the
  header/map; latency is the registered-tile depth `level(t) = ff(t) +
  max(level(sources))`. Pipelined specs: `fabric/specs/adder_2x2_pipe.json` and
  `fabric/specs/adder4_4x4_pipe.json` (latency 2 and 4). Routing-pipelined specs:
  `fabric/specs/adder_2x2_pipe_route.json` and
  `fabric/specs/adder4_4x4_pipe_route.json` (`pipeline: true`, same packed image,
  route latency 2 and 4).
- A self-checking bench (`fabric/tb_fpga_fabric.v`) that loads the generated
  image and exhaustively checks all 32 input combinations of a mapped 2-bit
  ripple-carry adder, in both runtime-load and fixed-config instances, plus a
  direct LUT4+FF truth-table/register/reset check.
- A self-checking serial bench (`fabric/tb_fpga_fabric_serial.v`) that shifts
  `bitstream.hex` in LSB-first, pulses `cfg_load`, and checks 32/32 vectors
  (2x2, 144-bit) or 512/512 vectors (4x4, 617-bit, compile-time `ADDER4`).
- A self-checking pipelined bench (`fabric/tb_fpga_fabric_pipe.v`) that loads
  the pipe bitstream, checks each output at its generated latency edge, and
  counts cases where the latency is actually required;
  `fabric/fpga_fabric_pipe_top.v` is the fixed-config synthesis wrapper.
- A self-checking routing-pipeline bench (`fabric/tb_fpga_fabric_pipe_route.v`)
  that loads the same plain image into `PIPELINE=1`, checks pre-edge state,
  computed route latency, and post-latency hold, and requires pre-latency
  observations for every output with nonzero latency (a direct no-combinational-
  bypass check).
- A self-checking sparse bench (`fabric/tb_fpga_fabric_sparse_serial.v`) that
  instantiates `SPARSE=1`/the generated window, shifts the sparse bitstream, and
  re-checks 32/32 (2x2) and 512/512 (4x4) vectors with distinct PASS lines.
- A self-checking geometric bench
  (`fabric/tb_fpga_fabric_geometric_serial.v`) that instantiates `SPARSE=1` +
  `GEOMETRIC=1` with the header's window, shifts the geometric bitstream, checks
  the header's geometric fields and candidate count, and re-checks 32/32 (2x2),
  512/512 (4x4), and 131072/131072 (8x4) vectors with distinct PASS lines and
  `$fatal` on mismatch or timeout.
- A self-checking combined sparse+pipeline bench
  (`fabric/tb_fpga_fabric_sparse_pipe_serial.v`) that instantiates `SPARSE=1` +
  `PIPELINE=1`, shifts the same sparse bitstream, and checks 32/32 (2x2,
  latency 2), 512/512 (4x4, latency 4), and 131072/131072 (8x4, latency 8)
  vectors at the generated per-output route latency, requiring a pre-latency
  observation for every nonzero-latency output.
- A self-checking 8-bit scale bench (`fabric/tb_fpga_fabric_adder8_serial.v`)
  that shifts the 8x4 (1238-bit) or 8x8 (2431-bit) sparse bitstream, pulses
  `cfg_load`, and checks all `2^17 = 131072` `(a,b,cin)` vectors against an
  exact integer oracle (`$fatal` on mismatch).
- Registered-feedback sequential mode (`REG_FEEDBACK=1`, default `0`): every
  tile output is registered into a routing tap and the pool's tile slots are
  driven by the taps, so a tile may reference its own or a higher-index tap and
  the tile dependency graph may contain cycles while the combinational route
  stays acyclic. It reuses the dense pool layout (same `CONFIG_W` and packed
  image as `SPARSE=0`), ignores `SPARSE`, supersedes `PIPELINE`, and is an
  elaboration parameter, not a config bit. Reset is the only state
  initialization: all taps start at `0`, with no seed/load port.
- Cyclic netlist support in the mapper: `fabric/gen_fabric_config.py`
  `--reg-feedback` (or spec `"reg_feedback": true`) uses the dense pool, rejects
  `--sparse`, accepts a cyclic netlist only in this mode, records
  `FABRIC_REG_FEEDBACK=1` and `FABRIC_SEQ_PERIOD=1`, and reports
  `FABRIC_IMG_LATENCY=-1` (no fixed input-to-output latency).
- Sequential specs and self-checking bench:
  `fabric/specs/counter4_4x4_regfb.json` (4-bit free-running counter, 612-bit
  image) and `fabric/specs/fsm3_4x4_regfb.json` (2-bit mod-3 FSM, 602-bit
  image). `fabric/tb_fpga_fabric_regfb_serial.v` shifts each bitstream into
  `REG_FEEDBACK=1`, checks the post-reset all-zero state, then one update per
  clock for 20 counter updates (including the wrap) and nine FSM updates (three
  full cycles), and fails on mismatch, stall, or timeout.
- Reproducible commands: `bash fpga_fabric_demo.sh`,
  `bash fpga_fabric_serial_demo.sh`, `bash fpga_fabric_pipe_demo.sh`,
  `bash fpga_fabric_pipe_route_demo.sh`, `bash fpga_fabric_sparse_demo.sh`,
  `bash fpga_fabric_sparse_pipe_demo.sh`, `bash fpga_fabric_scale_demo.sh`,
  `bash fpga_fabric_geometric_demo.sh`,
  `bash fpga_fabric_regfb_demo.sh`,
  `python3 -m unittest discover -s fabric -p 'test_gen_fabric_config.py' -v`,
  `PNM_SYNTH_MEM_GB=8 bash fabric/synth_fabric.sh`, and
  `PNM_SYNTH_MEM_GB=8 bash fabric/pnr_fabric.sh`.

**Proven at exit:**
- A 2x2 LUT4+FF fabric holds a hand-mapped 2-bit ripple-carry adder whose
  carry is routed through the input muxes rather than a dedicated carry wire.
- The generated 144-bit configuration image drives both a runtime-loadable
  instance and a constant-folded synthesis wrapper, and passes 32/32 input
  vectors against an integer oracle. The packed image is bit-identical with
  feed-forward enforced or disabled.
- The serial wrapper shifts the 144-bit/617-bit LSB-first bitstream into the
  fabric and the serial-adders bench passes 32/32 (96 checks) and 512/512
  (2560 checks) vectors after `cfg_load`. The generator's `bitstream.hex` line
  order is unit-tested against the packed config.
- The pipelined images set `cfg[16]=1` for every tile and change no other
  configuration bit. The pipe bench passes 2x2 32/32 (128 checks) at latency 2
  with per-output latency 1/2/2, and 4x4 512/512 (5632 checks) at latency 4 with
  1/2/3/4/4; 23 and 797 output-edge observations show an output still different
  before its latency edge, so the latency is required, not incidental.
- The routing-pipelined variant (`PIPELINE=1`) uses the same packed image bytes
  as the plain specs (bit-identical `.hex`/`bitstream.hex`) but registers every
  tile output in the routing pool, so no combinational tile-output-to-tile-input
  bypass exists. The route bench passes 2x2 32/32 (224 checks, max-latency 2,
  58 pre-latency proofs) and 4x4 512/512 (8192 checks, max-latency 4, 1446
  pre-latency proofs). The generator suite is 112/112 tests.
- Sparse/local routing (`SPARSE=1`, `WINDOW=4`) maps both checked-in adder
  specs and passes the same exhaustive checks: 2x2 32/32 (96 checks, 144-bit
  image) and 4x4 512/512 (2560 checks, 553-bit image, down from 617). The local
  pool is ordered as external inputs, then `t-1 .. t-WINDOW`, then constants
  0/1; a source outside that window and `--no-feedforward --sparse` are
  rejected. The 2x2 sparse image keeps the default 144-bit width because its
  11-source local pool still needs 4 select bits.
- Geometric sparse/local routing (`SPARSE=1`, `GEOMETRIC=1`, `WINDOW=2`) maps
  the same three adder netlists and passes the same exhaustive checks: 2x2 32/32
  (144-bit image, 3 candidate slots), 4x4 512/512 (617-bit image, 6 candidate
  slots), and 8x4 131072/131072 (1238-bit image, 6 candidate slots). The local
  pool is external inputs, then earlier in-window tiles in increasing index
  order, then constants 0/1; unused candidate slots read 0. A source that is not
  strictly earlier, or outside the Manhattan radius, is rejected with both
  tiles' `(row, col)` and the distance. `GEOMETRIC` requires `SPARSE`; a
  `WINDOW=1` image is rejected because the carry chain's `t-2` hop is distance 2.
  The 2x2 and 8x4 geometric widths equal linear sparse; the 4x4 image grows to
  617 bits because a radius of 2 has six distinct earlier predecessors there.
- The 4x4 scale-up maps a 4-bit adder onto 16 tiles with `CONFIG_W=617`
  (`SEL_W=5`, 32-slot pool) and leaves 8 tiles spare.
- The 8-bit scale point maps a two-LUT-per-bit ripple-carry adder onto 16
  carry-chain-ordered tiles of a larger sparse fabric: 8x4 (`CONFIG_W=1238`,
  `SEL_W=6`, 32 tiles, 16 spare) and 8x8 (`CONFIG_W=2431`, `SEL_W=7`, 64 tiles,
  48 spare). Both serial-load and pass all `131072/131072` `(a,b,cin)` vectors
  (1,179,648 output checks) at latency 0 in `iverilog`/`vvp`. The unit suite
  exhausts the 8x4 image in Python and checks the 8x8 image over a structured
  subset (strided sweep plus edge/alternating operand patterns).
- The combined sparse+pipeline mode keeps the sparse packed image and adds one
  routing register per tile output. The bench passes 2x2 32/32 (224 checks,
  max-latency 2, 58 pre-latency proofs), 4x4 512/512 (8192 checks, max-latency 4,
  1446 proofs), and 8x4 131072/131072 (6,029,312 checks, max-latency 8, 430750
  proofs) at the per-output route latency `s0=1..s7=8, cout=8`. A combinational
  bypass around the routing registers would fail the pre-latency requirement.
- Geometric local routing composes with the routing pipeline: `GEOMETRIC=1` +
  `PIPELINE=1` keeps the geometric packed image byte-for-byte and adds one
  routing register per tile output. The bench passes 2x2 32/32 (224 checks,
  max-latency 2, 58 proofs), 4x4 512/512 (8192 checks, max-latency 4, 1446
  proofs), and 8x4 131072/131072 (6,029,312 checks, max-latency 8, 430750
  proofs) at the same per-output depths.
- Registered-feedback mode maps two sequential designs onto the 4x4 fabric and
  passes cycle-accurate self-checks: the 4-bit counter (612-bit image) runs 20
  updates including the wrap through zero, and the 2-bit mod-3 FSM (602-bit
  image) runs nine updates over three full cycles, one state per clock after
  synchronous reset from the all-zero tap state. Both images start from the
  same dense-pool layout, are bit-identical to the dense mode for the same
  spec, and pack to 612/602 bits. nextpnr reports no combinational loops on
  both the folded and config-blind rows.
- The cyclic counter/FSM netlists are accepted only under `reg_feedback`
  (`--reg-feedback` or `"reg_feedback": true`); the same netlists are rejected
  by the combinational and sparse modes. `--reg-feedback` rejects `--sparse`,
  supersedes `--pipeline`, and reports `FABRIC_IMG_LATENCY=-1`,
  `FABRIC_REG_FEEDBACK=1`, `FABRIC_SEQ_PERIOD=1`. The non-cyclic dense images
  remain byte-identical with and without the mode.
- The default runtime fabric is PnR-clean by construction: `FEEDFORWARD=1`
  masks same/higher-index tile outputs, so nextpnr completes timing analysis
  with no combinational loops and reports 26.66 MHz (routed estimate, target
  50 MHz) at 366/7680 LC (4%). The fixed adder routes at 12/7680 LC with no
  interior timing paths, so it has no Fmax.
- Measured iCE40 resource proxies (Yosys 0.51 `synth_ice40 -noabc -noabc9`,
  `PNM_SYNTH_MEM_GB=8`, no place-and-route in the mapping number):
  - configured adder (`STATIC_CONFIG=1`): 10 `SB_LUT4`, 0 DFF, 0 CARRY,
    0 BRAM (15 cells incl. 5 `$scopeinfo`);
  - configured pipelined adder 2x2 (`STATIC_CONFIG=1`, latency 2): 10
    `SB_LUT4`, 4 DFF, 0 CARRY, 0 BRAM (19 cells incl. 5 `$scopeinfo`);
  - configured pipelined adder 4x4 (`STATIC_CONFIG=1`, latency 4): 20
    `SB_LUT4`, 8 DFF, 0 CARRY, 0 BRAM (45 cells incl. 17 `$scopeinfo`);
  - 2x2 runtime fabric (`STATIC_CONFIG=0`, `FEEDFORWARD=1`): 216 `SB_LUT4`,
    148 DFF, 0 CARRY, 0 BRAM (369 cells incl. 5 `$scopeinfo`);
  - 2x2 experimental full crossbar (`STATIC_CONFIG=0`, `FEEDFORWARD=0`): 236
    `SB_LUT4`, 148 DFF, 0 CARRY, 0 BRAM (389 cells incl. 5 `$scopeinfo`);
  - 2x2 serial runtime: 217 `SB_LUT4`, 292 DFF, 0 CARRY, 0 BRAM (514 cells
    incl. 5 `$scopeinfo`);
  - 4x4 serial runtime: 1519 `SB_LUT4`, 1250 DFF, 0 CARRY, 0 BRAM (2786 cells
    incl. 17 `$scopeinfo`);
  - 2x2 routing-pipelined serial runtime (`PIPELINE=1`): 217 `SB_LUT4`,
    296 DFF, 0 CARRY, 0 BRAM (518 cells incl. 5 `$scopeinfo`);
  - 4x4 routing-pipelined serial runtime (`PIPELINE=1`): 1519 `SB_LUT4`,
    1266 DFF, 0 CARRY, 0 BRAM (2802 cells incl. 17 `$scopeinfo`);
  - 2x2 sparse/local serial runtime (`SPARSE=1`, `WINDOW=4`): 217 `SB_LUT4`,
    292 DFF, 0 CARRY, 0 BRAM (514 cells incl. 5 `$scopeinfo`), cell-for-cell
    equal to the plain 2x2 serial row;
  - 4x4 sparse/local serial runtime (`SPARSE=1`, `WINDOW=4`): 1175 `SB_LUT4`,
    1122 DFF, 0 CARRY, 0 BRAM (2314 cells incl. 17 `$scopeinfo`), versus
    1519/1250/2786 for the plain 4x4 row;
  - 8x4 8-bit sparse/local serial runtime (`SPARSE=1`, `WINDOW=4`): 3604
    `SB_LUT4`, 2508 DFF, 0 CARRY, 0 BRAM (6145 cells incl. 33 `$scopeinfo`);
  - 8x8 8-bit sparse/local serial runtime (`SPARSE=1`, `WINDOW=4`): 7091
    `SB_LUT4`, 4926 DFF, 0 CARRY, 0 BRAM (12082 cells incl. 65 `$scopeinfo`);
  - 2x2 sparse+pipeline serial runtime (`SPARSE=1`, `PIPELINE=1`): 217 `SB_LUT4`,
    296 DFF, 0 CARRY, 0 BRAM (518 cells incl. 5 `$scopeinfo`), +4 DFF over the
    sparse row for the routing registers;
  - 4x4 sparse+pipeline serial runtime (`SPARSE=1`, `PIPELINE=1`): 1175 `SB_LUT4`,
    1138 DFF, 0 CARRY, 0 BRAM (2330 cells incl. 17 `$scopeinfo`), +16 DFF;
  - 8x4 sparse+pipeline serial runtime (`SPARSE=1`, `PIPELINE=1`): 3603 `SB_LUT4`,
    2540 DFF, 0 CARRY, 0 BRAM (6176 cells incl. 33 `$scopeinfo`), +32 DFF.
  - 2x2 geometric serial runtime (`SPARSE=1`, `GEOMETRIC=1`, `W=2`): 217
    `SB_LUT4`, 292 DFF, 0 CARRY, 0 BRAM (514 cells incl. 5 `$scopeinfo`),
    cell-for-cell equal to the linear-sparse 2x2 row;
  - 4x4 geometric serial runtime (`SPARSE=1`, `GEOMETRIC=1`, `W=2`): 1267
    `SB_LUT4`, 1250 DFF, 0 CARRY, 0 BRAM (2534 cells incl. 17 `$scopeinfo`),
    versus 1175/1122/2314 for linear sparse;
  - 8x4 geometric serial runtime (`SPARSE=1`, `GEOMETRIC=1`, `W=2`): 3807
    `SB_LUT4`, 2508 DFF, 0 CARRY, 0 BRAM (6348 cells incl. 33 `$scopeinfo`),
    versus 3604/2508/6145 for linear sparse.
  - 2x2 geometric+pipeline serial runtime (`GEOMETRIC=1`, `PIPELINE=1`): 217
    `SB_LUT4`, 296 DFF, 0 CARRY, 0 BRAM (518 cells incl. 5 `$scopeinfo`), +4 DFF
    over the geometric row;
  - 4x4 geometric+pipeline serial runtime (`GEOMETRIC=1`, `PIPELINE=1`): 1267
    `SB_LUT4`, 1266 DFF, 0 CARRY, 0 BRAM (2550 cells incl. 17 `$scopeinfo`),
    +16 DFF;
  - 8x4 geometric+pipeline serial runtime (`GEOMETRIC=1`, `PIPELINE=1`): 3807
    `SB_LUT4`, 2540 DFF, 0 CARRY, 0 BRAM (6380 cells incl. 33 `$scopeinfo`),
    +32 DFF.
  - configured regfb 4x4 counter (`STATIC_CONFIG=1`, `REG_FEEDBACK=1`): 6
    `SB_LUT4`, 4 DFF, 0 CARRY, 0 BRAM (27 cells incl. 17 `$scopeinfo`);
  - configured regfb 4x4 mod-3 FSM (`STATIC_CONFIG=1`, `REG_FEEDBACK=1`): 2
    `SB_LUT4`, 2 DFF, 0 CARRY, 0 BRAM (21 cells incl. 17 `$scopeinfo`);
  - 4x4 regfb dense-shape serial runtime (`REG_FEEDBACK=1`, 617-bit): 1983
    `SB_LUT4`, 1266 DFF, 0 CARRY, 0 BRAM (3266 cells incl. 17 `$scopeinfo`);
  - 4x4 regfb counter serial runtime (`REG_FEEDBACK=1`, 612-bit): 1414
    `SB_LUT4`, 1256 DFF, 0 CARRY, 0 BRAM (2687 cells incl. 17 `$scopeinfo`);
  - 4x4 regfb mod-3 FSM serial runtime (`REG_FEEDBACK=1`, 602-bit): 1380
    `SB_LUT4`, 1236 DFF, 0 CARRY, 0 BRAM (2633 cells incl. 17 `$scopeinfo`).
- Optional routed point for the fixed mapped adder on iCE40 HX8K (nextpnr
  0.11.1, icepack): 12/7680 `ICESTORM_LC` (0%), 14/206 `SB_IO` (6%), 0/32 RAM,
  0/8 `SB_GB`, `No Fmax available` because the design is combinational.
- Routed runtime fabric (`STATIC_CONFIG=0`, `FEEDFORWARD=1`): 366/7680
  `ICESTORM_LC` (4%), 159/206 `SB_IO` (77%), 3/8 `SB_GB` (37%), 0/32 RAM,
  **26.66 MHz** nextpnr routed Fmax, no combinational loops. With
  `FEEDFORWARD=0`, nextpnr still reports combinational loops and fails timing
  analysis at 386/7680 LC (5%), as expected for the experimental crossbar.
- Routed serial wrappers: 2x2 at 511/7680 LC (6%), 13/206 `SB_IO`, 4/8
  `SB_GB`, **27.91 MHz**, no loops; 4x4 at 2771/7680 LC (36%), 19/206 `SB_IO`,
  4/8 `SB_GB`, **6.36 MHz**, no loops. A parallel 4x4 config bus would need 617
  config pins plus 19 signal pins, beyond HX8K's 206 I/O.
- Routed fixed pipelined image (`STATIC_CONFIG=1`, all tile `cfg[16]=1`): 2x2 at
  12/7680 LC, 14/206 `SB_IO`, 1/8 `SB_GB`, **655.31 MHz**, no loops; 4x4 at
  22/7680 LC, 32/206 `SB_IO`, 1/8 `SB_GB`, **345.07 MHz**, no loops.
- Routed routing-pipelined serial wrappers (`PIPELINE=1`, same plain image): 2x2
  at 511/7680 LC (6%), 13/206 `SB_IO`, 4/8 `SB_GB`, **95.62 MHz**, no loops;
  4x4 at 2771/7680 LC (36%), 19/206 `SB_IO`, 4/8 `SB_GB`, **78.06 MHz**, no
  loops. These keep the same LC/IO/GB footprint as the plain serial rows and
  add only 4/16 DFF routing registers.
- Routed sparse/local serial wrappers (`SPARSE=1`, `WINDOW=4`): 2x2 at
  511/7680 LC (6%), 13/206 `SB_IO`, 4/8 `SB_GB`, 26.89 MHz, no loops (same LC
  as plain 2x2 serial); 4x4 at **2299/7680 LC (29%)**, 19/206 `SB_IO`, 4/8
  `SB_GB`, 6.32 MHz, no loops, versus 2771 LC (36%) and 6.36 MHz for the plain
  4x4 serial row. The 4x4 sparse result is an area reduction; the small Fmax
  difference is placement variation, not a speedup claim.
- Routed 8-bit 8x4 scale fabric (`SPARSE=1`, `WINDOW=4`): **6113/7680 LC (79%)**,
  31/206 `SB_IO`, 4/8 `SB_GB`, 0/32 RAM, **3.11 MHz** routed Fmax, no loops,
  135100-byte packed `.bin`. This is the largest new fabric that fits HX8K.
- The 8x8 8-bit image does not fit HX8K: nextpnr reports
  `ICESTORM_LC: 12019/7680 (156%)`, i.e. 4339 LC over, and fails placement with
  no BELs remaining. It is a measured fit failure and an optional row
  (`PNM_PNR_SCALE_8X8=1`), retained as a mapping/simulation scale point. HX8K is
  the largest iCE40 nextpnr target and no larger device is claimed.
- Routed sparse+pipeline serial wrappers (`SPARSE=1`, `PIPELINE=1`, same sparse
  image): 2x2 at 511/7680 LC (6%), 13/206 `SB_IO`, 4/8 `SB_GB`, **96.14 MHz**,
  no loops; 4x4 at **2299/7680 LC (29%)**, 19/206 `SB_IO`, 4/8 `SB_GB`,
  **84.13 MHz**, no loops; 8x4 at **6113/7680 LC (79%)**, 31/206 `SB_IO`, 4/8
  `SB_GB`, **81.99 MHz**, no loops, 135100-byte packed `.bin`. These keep the
  sparse LC/IO/GB footprint (and the sparse image) and add one routing register
  per tile output, at adder latency 2/4/8. Compared with sparse combinational
  (26.89/6.32/3.11 MHz), the routing pipeline raises the routed estimate to
  96.14/84.13/81.99 MHz on the same footprint.
- Routed geometric serial wrappers (`SPARSE=1`, `GEOMETRIC=1`, `W=2`): 2x2 at
  511/7680 LC (6%), 13/206 `SB_IO`, 4/8 `SB_GB`, **27.70 MHz**, no loops; 4x4 at
  **2519/7680 LC (32%)**, 19/206 `SB_IO`, 4/8 `SB_GB`, **6.39 MHz**, no loops;
  8x4 at **6317/7680 LC (82%)**, 31/206 `SB_IO`, 4/8 `SB_GB`, **3.16 MHz**, no
  loops, 135100-byte packed `.bin`. All three route clean (no combinational
  loops), so the earlier-tile filter preserves the feed-forward DAG. Versus
  linear sparse (511/2299/6114 LC at 27.44/6.36/3.12 MHz in the same run), the
  geometric rule is cell-for-cell equal on 2x2, +220 LC on 4x4, and +203 LC on
  8x4, with Fmax within nextpnr's placement spread. No speedup is claimed.
- Routed geometric+pipeline serial wrappers (`GEOMETRIC=1`, `PIPELINE=1`, same
  geometric image): 2x2 at 511/7680 LC (6%), 13/206 `SB_IO`, 4/8 `SB_GB`,
  **96.14 MHz**, no loops; 4x4 at **2519/7680 LC (32%)**, 19/206 `SB_IO`, 4/8
  `SB_GB`, **76.27 MHz**, no loops; 8x4 at **6317/7680 LC (82%)**, 31/206
  `SB_IO`, 4/8 `SB_GB`, **73.02 MHz**, no loops, 135100-byte packed `.bin`.
  These keep the geometric LC/IO/GB footprint and add one routing register per
  tile output, at adder latency 2/4/8. Compared with geometric combinational
  (27.70/6.39/3.16 MHz), the routing pipeline raises the routed estimate to
  96.14/76.27/73.02 MHz; the 4x4/8x4 figures are below the linear sparse+
  pipeline rows (84.13/81.99 MHz), and nextpnr placement spread applies.
- Routed registered-feedback rows (nextpnr, no combinational loops): the folded
  counter is 12/7680 LC, 23/206 `SB_IO`, 1/8 `SB_GB`, **217.11 MHz**; the folded
  mod-3 FSM is 6/7680 LC, 21/206 `SB_IO`, 1/8 `SB_GB`, **379.94 MHz**. These are
  register-to-register numbers on the constant-folded design, not fabric
  estimates. The config-blind runtime rows are 3235/7680 LC / 70.44 MHz
  (617-bit dense shape), 2656/7680 LC / 72.95 MHz (612-bit counter), and
  2602/7680 LC / 69.98 MHz (602-bit FSM), each 4/8 `SB_GB` and no loops. For
  reference the plain combinational 4x4 serial row routes at 6.36 MHz and the
  routing-pipeline row at 74.29 MHz.
- The `cfg[16]` pipelined images do **not** raise the runtime fabric's routed
  Fmax: the config-blind serial wrapper routes the pipelined image at exactly the
  plain numbers, 511/7680 LC / 27.91 MHz (2x2) and 2771/7680 LC / 6.36 MHz
  (4x4). `cfg[16]` selects the always-present tile register only at runtime, so
  nextpnr still sees both tile paths (`lut4_ff` keeps `cfg[16] ? ff_q : lut_o`).
  The 655.31/345.07 MHz points are the constant-folded fixed image (14/28
  hardware cells versus 509/2769), and the non-pipelined fixed adder has no
  clocked timing path, so they are a different design point, not a like-for-like
  speedup. The true like-for-like runtime improvement is the `PIPELINE=1`
  routing pipeline: 27.91 -> 95.62 MHz (2x2) and 6.36 -> 78.06 MHz (4x4) at
  adder latency 2/4 (one cycle per tile hop).

**Claims allowed:**
- "A small, hand-mapped LUT4+FF soft-FPGA fabric in Verilog, with feed-forward
  input routing that is place-and-route clean, a generated parallel
  configuration vector and LSB-first serial bitstream, and mapped 2-bit/4-bit/
  8-bit adders that pass exhaustive self-checks."
- The measured scaling point: the 8-bit adder maps on 8x4 (1238-bit image,
  3604 `SB_LUT4`/2508 DFF, 6113/7680 routed LC at 3.11 MHz, no loops) and 8x8
  (2431-bit image, 7091 `SB_LUT4`/4926 DFF, 12019/7680 LC = 156%, does not fit
  HX8K); both simulations pass 131072/131072 vectors. The 8x4 route is a
  nextpnr estimate for one clock domain, not a board or throughput measurement.
- The specific measured cell counts, routed runtime/serial Fmax, and
  fixed-design resource points above, with their stated caveats, including the
  4x4 serial route at 2771/7680 LC and 6.36 MHz.
- The registered-output pipeline: latency 2 (2x2) / 4 (4x4), exhaustive checks
  at those latencies, unchanged runtime mapping/Fmax, and the separate
  constant-folded 655.31/345.07 MHz points, stated as a different design point
  rather than a runtime speedup.
- The true routing pipeline (`PIPELINE=1`): same packed image and same
  LC/IO/GB footprint as the plain serial runtime, +4/+16 DFF, no combinational
  tile-output-to-tile-input bypass, routed 95.62/78.06 MHz versus 27.91/6.36
  MHz, at adder latency 2/4 (one cycle per tile hop). This is a nextpnr routed
  estimate, not a board or throughput claim.
- The sparse/local mode (`SPARSE=1`, `WINDOW=4`): a documented simplified
  connection-block/switchbox that keeps the checked-in adder maps, passes
  32/32 and 512/512 exhaustive checks on the sparse images, and reduces the 4x4
  serial image from 617 to 553 bits and from 2771 to 2299 routed LC at
  essentially unchanged Fmax (6.32 versus 6.36 MHz). The 2x2 sparse image stays
  144 bits / 511 LC. This is an area result, not a speedup or a commercial
  switchbox.
- The geometric sparse/local mode (`SPARSE=1`, `GEOMETRIC=1`, `WINDOW=2`): a
  second, documented locality rule on the same fabric that replaces the linear
  window with strictly earlier tiles inside a Manhattan radius on a snake-mapped
  grid. It keeps all three checked-in adder maps (32/32, 512/512, 131072/131072),
  routes loop-free on all three grids, and matches linear-sparse width on 2x2
  (144 bits) and 8x4 (1238 bits) while growing 4x4 from 553 to 617 bits. It is a
  routing-locality rule, not real placement or a channel router; its area/Fmax
  deltas (0/+220/+203 LC, within placement spread) are not a speedup claim.
- The combined sparse+pipeline mode (`SPARSE=1`, `PIPELINE=1`): same sparse
  packed image and same LC/IO/GB footprint, +4/+16/+32 routing DFF, and route
  latency 2/4/8; the routed estimate rises from 26.89/6.32/3.11 MHz (sparse
  combinational) to 96.14/84.13/81.99 MHz at 2x2/4x4/8x4, with exhaustive
  self-checks at those latencies. The 8x4 combined design still fits HX8K at
  6113/7680 LC (79%) with no loops. This is a nextpnr routed estimate, not a
  board or throughput claim.
- The combined geometric+pipeline mode (`GEOMETRIC=1`, `PIPELINE=1`): same
  geometric packed image and same LC/IO/GB footprint, +4/+16/+32 routing DFF,
  route latency 2/4/8, and exhaustive self-checks 32/32, 512/512, 131072/131072
  at those latencies. The routed estimate is 96.14/76.27/73.02 MHz on
  2x2/4x4/8x4, all fitting HX8K with no loops. This is a nextpnr routed
  estimate, not a board or throughput claim.
- Registered-feedback sequential mode (`REG_FEEDBACK=1`): a dense-pool
  routing tap per tile output that permits cyclic tile graphs while keeping the
  combinational route acyclic, with a 4-bit counter (612-bit image, 20 checked
  updates including the wrap) and a 2-bit mod-3 FSM (602-bit image, nine checked
  updates) mapped and cycle-accurately self-checked, and nextpnr reporting no
  loops on the folded and config-blind rows. The single sequential claim is one
  state update per clock at the routed estimate (70.44/72.95/69.98 MHz for the
  config-blind runtime rows), not a board, power, or throughput result.

**Not claimed:** A general Verilog-to-bitstream toolchain, a
synthesis/map/place-and-route/bitgen flow for arbitrary designs, a
commercial-style sparse switchbox/connection-block architecture, carry
chains/BRAM/IO blocks, a vendor-compatible serial bitstream, or any performance,
power, or silicon claim. The feed-forward fabric is not a fully-connected
crossbar: it requires tiles to be ordered by dependency, and even a registered
higher-index tile output is masked. The legacy `FEEDFORWARD=0` crossbar remains
not PnR-timing-clean. The runtime 26.66 MHz and serial 27.91/6.36 MHz are
nextpnr routed estimates that miss the 50 MHz target, not board measurements.
The configured adder's 10 `SB_LUT4` (versus an ideal four) is a no-ABC
pre-optimization proxy, not an optimal result. The serial loader is a plain
shift register over the parallel config bus, not a vendor bitstream engine.
Setting every tile's `cfg[16]` does not speed up the runtime fabric; it adds
latency and only becomes a real timing endpoint in the constant-folded fixed
image, whose 655.31/345.07 MHz Fmax has no like-for-like non-pipelined clocked
reference and is not a runtime-fabric claim. The `PIPELINE=1` routing pipeline
raises routed Fmax (95.62/78.06 MHz, nextpnr estimate) but trades one cycle per
tile hop (adder latency 2/4); it is not a throughput, board, power, or
zero-latency claim. The `SPARSE=1` window is linear in tile index (`t-1`,
`t-2`, ...) and the `GEOMETRIC=1` window is a Manhattan radius on snake-mapped
tile indices; neither is a real placement, switchbox, or channel router, and
neither has geometric placement, directional channels, segmented routing,
global routing, or per-tile I/O. The linear-sparse 4x4 area reduction comes with
no measured Fmax gain (6.32 versus 6.36 MHz), and the geometric rule is not a
speedup: it matches linear-sparse area on 2x2, adds 220 LC on 4x4 (617 versus
553 config bits), and adds 203 LC on 8x4, with routed Fmax inside nextpnr's
placement spread. The geometric window also composes with the routing pipeline
(`GEOMETRIC=1` + `PIPELINE=1`): it keeps the geometric image byte-for-byte, adds
one routing register per tile output (+4/+16/+32 DFF), and routes at
96.14/76.27/73.02 MHz on 2x2/4x4/8x4 at adder latency 2/4/8, all fitting HX8K
with no loops. The 8-bit
8x4 scale fabric is a mapping/routing proxy, not a benchmark: it misses the
50 MHz target (3.11 MHz estimate), and the 8x8 fabric does not fit HX8K at all
(156% LC). The 8-bit adder is still a hand-mapped two-LUT-per-bit ripple-carry
design on a linear local window, not a general mapping flow. The combined
sparse+pipeline Fmax (96.14/84.13/81.99 MHz) is a nextpnr routed estimate paid
for with 2/4/8 clock edges of latency; it is not a throughput, board, power, or
zero-latency claim, and no fitting 8x8 device is claimed. nextpnr placement is
not deterministic: the 8x4 sparse+pipeline point has also routed at 80.21 MHz
with the same LC and no loops, so that figure carries an 80.2–82.0 MHz spread
rather than a stable single-run value. The registered-feedback
mode is not a general FSM compiler: it is a fixed 4x4 tap-registered fabric with
two hand-mapped designs, starting from the all-zero tap state with no seed/load
port, and its Fmax is a nextpnr estimate for one clock domain. It does not
place, route, pipeline arbitrary designs, or claim any board, power, or
throughput result beyond one state update per clock.

- OpenTile ternary matvec example config exists and is measured
  (sim + iCE40 map + routed Fmax/derived latency; see README and
  `implementations/profiles/pnr_ice40.md`).
- P1: the same synthesized tile now runs two ops selected at runtime by
  `cfg_op` (ternary default, binary-presence mode 1), with a combined
  runtime-reconfiguration self-check and a measured mapping delta; see the P1
  status block above.
- P2: the op is also reprogrammable through a reserved memory-mapped config
  word written on the host write port, so a config image loads without reset or
  resynthesis. A self-checking memory-image reconfiguration run passes, and the
  routed numbers are refreshed for the current configurable RTL; see the P2
  status block above.
- P3: `open_tile_array.v` composes `TILES` (default 2) tiles column-parallel
  under a documented broadcast start/hidden + per-tile host write/read
  contract, with a self-checking exact-oracle bench (4x2 and 16x8) and
  per-tile `cfg_op`/`CFG_ADDR` independence. Measured mapping scales from
  `TILES=1` to `2` (16x8) and to `4` (8x4); the 2-tile 16x8 HX8K route fits at
  3881/7680 LC and 71.55 MHz routed Fmax (1491 cycles = 20.838 us derived).
  See the P3 status block above.
- P4: `gen_tile_config.py` turns a JSON spec into a `$readmemh`-loadable
  weight/hidden/config image plus an exact `expected.vh`; a self-checking bench
  loads two generated images (ternary and binary presence) at 8x4 and passes
  both in 387 cycles. The generator is convenience tooling, not a
  Verilog→bitstream compiler; see the P4 status block above.
- The larger PNM chassis remains background/motivation material with projected
  system numbers in `paper/` and `docs/pnm.md`.

## Current status (P0 complete; P1-P5 runtime-config/scale/programming/evidence added)

- A separate LUT-level fabric MVP lives in [`fabric/`](../fabric/README.md): a
  2x2 (default), 4x4, 8x4, and 8x8 LUT4+FF fabric with feed-forward input
  routing, parallel and serial configuration, and mapped 2-bit/4-bit/8-bit
  adders checked over all 32, 512, and 131072 input vectors. The default 2x2
  runtime fabric routes on HX8K at 366/7680 LC with a 26.66 MHz nextpnr estimate
  and no combinational loops; the 4x4 serial fabric routes at 2771/7680 LC with
  a 6.36 MHz estimate; the 8-bit 8x4 sparse scale fabric routes at 6113/7680 LC
  (79%) with a 3.11 MHz estimate while the 8x8 sparse image maps to 156% LC and
  does not fit. Combining `SPARSE=1` with the `PIPELINE=1` routing pipeline on
  the same sparse image keeps the LC/IO/GB footprint and raises the 2x2/4x4/8x4
  routed estimate to 96.14/84.13/81.99 MHz at adder latency 2/4/8; the legacy
  fully-connected crossbar is an experimental, non-PnR-clean mode. A geometric
  `GEOMETRIC=1` sparse variant replaces the linear window with a Manhattan
  radius on the snake-mapped grid: it keeps all three adder maps and routes
  loop-free at 511/2519/6317 LC (27.70/6.39/3.16 MHz) on 2x2/4x4/8x4, within
  linear-sparse Fmax spread and at equal width on 2x2/8x4 (4x4 grows to 617
  bits). It is an
  architecture demo, not the OpenTile overlay and not a general FPGA toolchain;
  see the LUT-level fabric milestone above for measured numbers and caveats.
- `make verify` regenerates `reports/report.{json,md}` from the fast matrix and
  `make verify-full` adds Yosys mapping plus nextpnr/icepack routes under an
  8 GiB cap. CI runs the fast matrix through `nix build .#verify-fabric`; see
  the P5 status block above for coverage and explicit gaps.
