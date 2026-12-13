# OpenTile: ternary matvec (VeriFabric example config)

`ternary_matvec_tile.v` is an **OpenTile** integration profile — a small,
reusable tile IP in the VeriFabric soft reconfigurable compute fabric
(overlay). It instantiates the ternary select-add node (`CU_TYPE = 8`) and one
`node_mem` channel, and streams every MAC operand from local memory over the
node's `wreq_*` port (`STREAM_WEIGHTS = 1`).

The tile has a runtime op-select input, `cfg_op`, so one synthesized image runs
two operations. `cfg_op = 2'b00` (default) is the ternary matvec documented
below; `cfg_op = 2'b01` is a binary-presence accumulate over the same weight
bytes and INT8 activations. The op is sampled at `start`, so it is a runtime
configuration, not an elaboration parameter. The op can also be reprogrammed by
writing a config word through the host write port to a reserved address, which
is how a memory/config image is loaded without reset or resynthesis.

This is the measured **ternary matvec** example configuration (BitNet
b1.58-style: ternary `{-1,0,+1}` weights × INT8 activations, INT32
accumulate). It is an RTL simulation/profile artifact, not a full 512-node
fabric. The iCE40 HX8K implementation in `pnr_ice40.md` is a
resource/timing artifact, not a board-ready design or a silicon measurement.

P3 adds a column-parallel composition wrapper, `open_tile_array.v`, that
instantiates `TILES` copies of this tile. It is an array, not a general
network-on-chip; see [Array composition](#array-composition).

## What it demonstrates

- Ternary weights `{-1, 0, +1}` (2-bit codes) against INT8 activations, with
  INT32 accumulation. No multiplier: the weight selects `+act`, `-act`, or `0`.
- A second runtime op on the same synthesized RTL: binary-presence accumulate
  (any nonzero weight byte contributes `+1`, zero contributes `0`), selected
  by `cfg_op = 2'b01` at `start`.
- A memory-mapped config word written through the host write port: the same
  weight image and one config register select ternary or binary presence on the
  next pass, with no reset and no resynthesis.
- Near-memory weight streaming: weights are loaded into `node_mem` through a
  host write port and read back one word at a time during the matvec.
- The `CU_TYPE = 8` control flow: `GU_ROWS = EFF` (identity activation), so
  only the gate rows and the down rows are stored and streamed.
- A deterministic 32-bit `cycles` counter from the accepted `start` pulse to
  the node's `done` pulse.

## Runtime op select (`cfg_op`)

| `cfg_op` | Op | Weight decode | Result |
| --- | --- | --- | --- |
| `2'b00` (default) | ternary matvec | `b[1:0]`: `01`=+1, `10`=-1, else 0 | `sum tern(w) * s8(a)` |
| `2'b01` | binary-presence accumulate | `present(b) = (b != 0) ? +1 : 0` | `sum present(w) * s8(a)` |
| other | ternary (fallback) | same as `2'b00` | same as `2'b00` |

`cfg_op` is latched on the accepted `start` edge, so a pass runs one op from
first to last weight; hold it stable before `start`. The same behavior applies
to both the gate and down projections. `cfg_op = 2'b01` is a real second op,
not a retagged ternary result: bytes such as `0x04` or `0xFC` are ternary `0`
but binary-present `+1`, and a tagged `0x02` is ternary `-1` but
binary-present `+1`.

The default `cfg_op = 2'b00` path is bit-identical to the pre-P1 tile,
including the 16x8 cycle count (1491). Adding the runtime path does not add
cycles to either op: the multi-mode test reports 1491 cycles for both passes.

## Memory-mapped config image (`CFG_ADDR`)

The tile reserves the host-write address `ADDRW` all-ones (`16'hFFFF` by
default) for a config word. This address is outside the weight region and
outside `MEM_DEPTH`; the tile intercepts it and does **not** forward the write
to `node_mem`. Writing it latches the word, and the next accepted `start` uses
it. The weight store is unchanged by a config write. The word is write-only:
there is no config read-back port.

Config word encoding (bits above 1 are reserved; write 0):

| Bit | Name | Meaning |
| ---: | --- | --- |
| 0 | op select | `0` = ternary matvec, `1` = binary-presence accumulate |
| 1 | valid | `1` = this word selects the op; `0` = ignore the word |

Examples:

| Word | Effect |
| ---: | --- |
| `8'h00` | invalid (reset value): fall back to `cfg_op` |
| `8'h01` | invalid: fall back to `cfg_op` |
| `8'h02` | valid, ternary |
| `8'h03` | valid, binary presence |

Effective op precedence, sampled on the accepted `start` edge:

1. a valid memory-mapped config word (bit 1 set), else
2. the `cfg_op` input (`2'b01` = binary presence; other values = ternary), else
3. ternary.

Reset leaves the config word at `0`, so a design that never writes `CFG_ADDR`
behaves exactly as before: `cfg_op` still selects the op and the default
`cfg_op = 2'b00` is bit-identical with the same cycle count. A write to
`CFG_ADDR` while `busy = 1` does not change the running pass; it takes effect at
the next accepted `start`.

```text
host write port:
  wr_addr = CFG_ADDR, wr_data = 8'h02  -> next pass is ternary
  wr_addr = CFG_ADDR, wr_data = 8'h03  -> next pass is binary presence
  any other wr_addr                    -> node_mem weight write, as before
```

## Files

| File | Purpose |
| --- | --- |
| `ternary_matvec_tile.v` | Synthesizable top: `node` + `node_mem` + address map + cycle counter + runtime `cfg_op` select + memory-mapped config word |
| `tb_ternary_matvec_tile.v` | Self-checking bench with exact integer oracles for ternary, binary presence, combined `cfg_op` reconfiguration, and host-write-port config-image reconfiguration (`MODE` 0/1/2/3) |
| `open_tile_array.v` | Column-parallel array of `TILES` tiles: broadcast start/hidden, per-tile host write/read select, all-done and cycle aggregation |
| `tb_open_tile_array.v` | Self-checking exact-oracle bench for `TILES=2` (4x2 and 16x8) plus per-tile `cfg_op`/`CFG_ADDR` independence |
| `gen_tile_config.py` | JSON spec → `weights.hex`, `hidden.hex`, `config.hex`, and `expected.vh` image generator |
| `test_gen_tile_config.py` | Unit tests for the generator (spec validation, hex layout, hand-computed oracles) |
| `tb_tile_config_image.v` | Loads generated images via `$readmemh` + host write port and checks every generated expected byte |
| `specs/ternary_8x4.json`, `specs/binpres_8x4.json` | Checked-in demo specs for the two generated-image runs |
| `pnr_ice40.pcf` | HX8K clock constraint (board pins intentionally unconstrained) |
| `pnr_ice40.md` | Measured iCE40 HX8K utilization/Fmax and the PnR caveats |

The block-RAM variant lives next to the behavioural model:
`HDL/core/node_mem_bram.v`. Select it in the tile with `MEM_STYLE = 1`; the
default `MEM_STYLE = 0` is the existing behavioural `node_mem`.

The measured runtime-op-select resource delta is produced by
`tile_cfg_report.sh` at the repository root (also appended by
`tile_report.sh` when Yosys is available).

## Numerical contract

For a weight byte `b`, the low two bits are the ternary code:

| `b[1:0]` | value |
| --- | --- |
| `2'b01` | `+1` |
| `2'b10` | `-1` |
| other | `0` |

The activation is a signed INT8. For `N` hidden elements and `EFF` intermediate
elements:

```text
gate[row] = sum_j tern(wu[row, j]) * s8(hidden[j])      row = 0 .. EFF-1
act[row]  = gate[row]                                  (identity activation)
out[r]    = sum_j tern(wd[r, j]) * s8(act[j])          r = 0 .. N-1
```

The down projection consumes the low byte of each gate value, matching the node
FSM's `eng_a[7:0]` slice. Outputs are truncated to the 8-bit external word.

For `cfg_op = 2'b01` (binary presence), the same equations use

```text
present(b) = (b != 8'h00) ? 1 : 0
gate[row]  = sum_j present(wu[row, j]) * s8(hidden[j])
out[r]     = sum_j present(wd[r, j]) * s8(act[j])
```

where `act` is still the low byte of the binary-presence `gate`. The engine is
the same select-add unit: the tile pre-decodes every streamed nonzero weight
byte to `8'h01` before the node, so `apparent +1` is exact and no extra MAC
stage is added.

## Memory map

The top uses `node_mem` with `CHANNELS = 1`, so one read request returns one
8-bit word. The host writes the gate and down regions into the single linear
memory space:

```text
[0, EFF*N)                 gate rows:  wu[row*N + j]
[EFF*N, EFF*N + N*EFF)     down rows:  wd[row*EFF + j]
{ADDRW{1'b1}} = 16'hFFFF   config word (reserved; not forwarded to node_mem)
```

The node's `wreq_sel` selects `wu` (`0`) or `wd` (`1`). For `wd`, the tile adds
`EFF*N` to the node's offset before issuing the memory read. `MEM_DEPTH` must be
at least `EFF*N + N*EFF`; the checked-in testbench uses `N = 4`, `EFF = 2`, and
`MEM_DEPTH = 2*N*EFF` (32 for the 4x2 smoke, 256 for 16x8). The config address
is deliberately outside `MEM_DEPTH`; it consumes no memory word and does not
change the depth requirement.

## Programming model: spec → memory image

`gen_tile_config.py` is a small, deterministic image generator for this tile.
A JSON spec selects the shape, the op, the local-memory depth, and the
weight/activation contents; the generator writes the same memory/config image
the host write port consumes and an exact expected-result header for the
self-checking bench. It is **convenience tooling**, not a custom HDL compiler,
synthesizer, place-and-route tool, or bitstream compiler: the RTL is unchanged,
and changing `N`/`EFF` still means re-elaborating/resynthesizing that
configuration. What changes without resynthesis is the loaded memory/config
image.

Spec fields (JSON object):

| Field | Required | Meaning |
| --- | --- | --- |
| `N`, `EFF` | yes | Positive tile shape; `2*N*EFF` weight words |
| `op` | no | `"ternary"` (default) or `"binpres"` |
| `cas` | no | `node_mem` read latency, default `1`, must be `>= 0` |
| `prefetch` | no | Read-ahead burst length, default `8`, must be `> 0` |
| `mem_depth` | no | Local memory depth; default and minimum `2*N*EFF` |
| `weights` | no | `{"mode":"pattern","pattern":"bench"\|"mixed"}` or `{"mode":"explicit","wu":[...],"wd":[...]}` |
| `hidden` | no | `{"mode":"pattern","pattern":"bench"}` or `{"mode":"explicit","values":[...]}` |

The `bench` weight pattern reproduces the original ternary testbench weight
bytes (`wu = 01,02,00`; `wd = 01,02,01`); `mixed` (`01,02,00,04,FC`) makes
ternary and binary-presence differ on one image. `bench` hidden is the original
`05,FD,7F,80` INT8 cycle. Explicit weight lists must contain exactly `EFF*N`
gate words and `N*EFF` down words; explicit hidden must contain exactly `N`
bytes. The generator rejects a bad op, non-positive `N`/`EFF`, wrong weight
counts, out-of-byte values, and `mem_depth < 2*N*EFF`.

Outputs, all written to `--out DIR`:

| File | Contents |
| --- | --- |
| `weights.hex` | `2*N*EFF` lines, one 2-hex-digit byte each, address order `[wu... wd...]` |
| `hidden.hex` | `N` lines, one INT8 activation byte each |
| `config.hex` | one config word: `02` = valid ternary, `03` = valid binary presence |
| `expected.vh` | `IMG_*` localparams plus case functions for every expected gate/act/out byte |

Generate an image:

```sh
python3 implementations/profiles/gen_tile_config.py \
  --spec implementations/profiles/specs/ternary_8x4.json \
  --out /tmp/tile_ternary
```

Run the generated-image bench for one image (the expected header is included at
compile time, so each image gets its own compile):

```sh
IMG=/tmp/tile_ternary
iverilog -g2005 -I HDL/core -I "$IMG" -o /tmp/tb_tile_config_image.out \
  -P tb_tile_config_image.N=8 -P tb_tile_config_image.EFF=4 \
  -P tb_tile_config_image.CAS=1 -P tb_tile_config_image.PREFETCH=8 \
  implementations/profiles/tb_tile_config_image.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_config_image.out \
  +WEIGHTS="$IMG/weights.hex" +HIDDEN="$IMG/hidden.hex" \
  +CONFIG="$IMG/config.hex"
```

The bench loads the generated weights through the host write port, loads the
config word through `CFG_ADDR`, streams the generated hidden vector, and checks
every generated gate/act/output byte. It deliberately drives `cfg_op` with the
opposite op of the image, so a pass also proves the valid memory-mapped config
word wins.

Run both ops with one command:

```sh
bash tile_program_demo.sh
```

Measured result for the checked-in 8x4 specs (`N=8`, `EFF=4`, `CAS=1`,
`PREFETCH=8`, 64 weight words), this checkout:

```text
*** TILE CONFIG-IMAGE TEST PASSED (op=ternary, N=8, EFF=4, cfg=02, cycles=387) ***
*** TILE CONFIG-IMAGE TEST PASSED (op=binpres, N=8, EFF=4, cfg=03, cycles=387) ***
```

`387` is the simulation cycle count for that shape and matches the existing
`tb_ternary_matvec_tile` run at 8x4; it is deterministic for the parameter set,
not a silicon measurement. Generator unit tests:

```sh
python3 -m unittest discover -s implementations/profiles -p 'test_gen_tile_config.py' -v
```

Caveats: this demonstrates the **runtime image/programming path** on the
existing RTL (weights, hidden vector, and config word). It is not a full
Verilog→bitstream toolchain, does not generate logic, does not change `N`/`EFF`
without resynthesis, and makes no synthesis, timing, power, or accuracy claim
for generated data.

## Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `N` | 16 | Hidden width |
| `EFF` | 8 | Intermediate width; `GU_ROWS = EFF` for CU 8 |
| `MEM_DEPTH` | 256 | Words per `node_mem` channel (>= `2*N*EFF`) |
| `PREFETCH` | 8 | Read-ahead burst length (words) |
| `CAS` | 1 | `node_mem` read latency in cycles |
| `ADDRW` | 16 | `node_mem` address width |
| `WIDTH` | 8 | Must be 8 for the ternary CU |
| `MEM_STYLE` | 0 | `0` = behavioural `node_mem`; `1` = block-RAM `node_mem_bram` |

The profile sets `ASIC_CLK_GATE = 0` on the node, so the FPGA path uses the
clock directly instead of the ASIC latch-based clock gate.

`cfg_op` is a runtime input port, not a parameter: `2'b00` selects ternary,
`2'b01` selects binary presence, and it is latched at `start`. Other values
fall back to ternary. The memory-mapped config address is derived from
`ADDRW` (`{ADDRW{1'b1}}`), so it needs no extra parameter and stays outside
`MEM_DEPTH` for the supported shapes. The config word itself is two used bits
(op select + valid); the rest are reserved.

## Run

From the repository root:

```sh
iverilog -g2005 -I HDL/core -o /tmp/tb_ternary_matvec_tile.out \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v \
  HDL/core/node_mem.v \
  HDL/core/arith_unit.v \
  HDL/clk_gate.v
vvp /tmp/tb_ternary_matvec_tile.out
```

Expected output for the checked-in parameters:

```text
tile test: N=4 EFF=2 weights=16
out[0] = 8e (expected 8e)
out[1] = 82 (expected 82)
out[2] = 72 (expected 72)
out[3] = 8e (expected 8e)
*** TERNARY MATVEC TILE TEST PASSED (cycles=105) ***
```

The bench calls `$fatal` on a mismatch or timeout, so a failing run exits
nonzero. The cycle count is deterministic for a given parameter set and memory
latency; it is not a hardware measurement.

### Runtime multi-mode run

The same testbench takes `MODE`: `0` = ternary (default), `1` = binary
presence, `2` = combined ternary then runtime-reconfigured binary presence with
one weight image, `3` = the same two-op sequence with the op reprogrammed by
writing the `CFG_ADDR` config word through the host write port. `MODE` only
selects the test sequence; the DUT op is selected by the runtime config path.

```sh
# Binary-presence oracle (16x8)
iverilog -g2005 -I HDL/core -o /tmp/tb_tile_binpres.out \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  -P tb_ternary_matvec_tile.MODE=1 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_binpres.out

# Combined proof: load once, run cfg_op=0, then cfg_op=1 at runtime (16x8)
iverilog -g2005 -I HDL/core -o /tmp/tb_tile_multimode.out \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  -P tb_ternary_matvec_tile.MODE=2 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_multimode.out

# Memory-image proof: reprogram the op via CFG_ADDR on the host write port (16x8)
iverilog -g2005 -I HDL/core -o /tmp/tb_tile_memimage.out \
  -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
  -P tb_ternary_matvec_tile.MODE=3 \
  implementations/profiles/tb_ternary_matvec_tile.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_tile_memimage.out
```

Expected PASS lines for the 16x8 shape:

```text
*** BINARY-PRESENCE MATVEC TILE TEST PASSED (cycles=1491) ***
*** MULTI-MODE TILE TEST PASSED (ternary cycles=1491, binpres cycles=1491) ***
*** MEMORY-IMAGE RECONFIG TILE TEST PASSED (ternary cycles=1491, binpres cycles=1491) ***
```

The combined runs also fail if the two ops' exact oracles are identical, so a
green result means the mode change actually changed the result on the same
weight image. `MODE=3` holds `cfg_op = 2'b01` while writing a valid ternary
config word, so its first pass also proves the config word takes precedence over
the input.

## Lint

The synthesizable files can be linted without timing support:

```sh
verilator --lint-only -IHDL/core \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
```

The testbench uses `#` delays and `@(posedge ...)`, so add `--timing` when it is
included:

```sh
verilator --lint-only --timing -IHDL/core \
  implementations/profiles/ternary_matvec_tile.v \
  implementations/profiles/tb_ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
```

## FPGA place and route

The 16x8 tile is synthesized and routed on an iCE40 HX8K (Yosys `synth_ice40`
with `MEM_STYLE = 1`, then nextpnr-ice40 and icepack):

```sh
PNM_SYNTH_MEM_GB=8 ./pnr_ice40.sh
```

Current configurable build: 2653 mapped cells (1433 `SB_LUT4`, 926 `SB_DFF*`,
290 `SB_CARRY`, 1 `SB_RAM40_4K`), 2217/7680 logic cells (28%), 76.86 MHz routed
Fmax, and 1491 cycles / 76.864 MHz = 19.398 us derived latency. Measured
utilization, routed Fmax, the derived latency, and the exact commands/caveats
are in [`pnr_ice40.md`](pnr_ice40.md). The Fmax-derived latency is calculated
from the simulation cycle count, not board-measured.

## Runtime op-select resource delta

Measured with Yosys 0.51, `synth_ice40 -noabc -noabc9` (ABC is unavailable in
this environment), `PNM_SYNTH_MEM_GB=8`:

```sh
PNM_SYNTH_MEM_GB=8 bash tile_cfg_report.sh
```

| Variant | Cells | `SB_LUT4` | `SB_DFF*` | `SB_CARRY` |
| --- | ---: | ---: | ---: | ---: |
| ternary baseline (`cfg_op` tied 0, config address disabled) | 3600 | 2092 | 1258 | 247 |
| binary-only (`cfg_op` tied 1, config address disabled) | 6843 | 3702 | 2891 | 247 |
| runtime configurable (`cfg_op` input + memory-mapped config) | 6852 | 3709 | 2893 | 247 |

- Configurable minus ternary baseline: **+3252 cells, +1617 `SB_LUT4`, +1635
  `SB_DFF*`, +0 `SB_CARRY`**.
- Configurable minus binary-only: **+9 cells, +7 `SB_LUT4`, +2 `SB_DFF*`,
  +0 `SB_CARRY`**: the cost of the memory-mapped config path (op/valid bits and
  the `CFG_ADDR` write compare) on top of the binary datapath.

Caveats: this is a pre-place-and-route mapping proxy, not power or timing. The
ternary baseline needs only the low two tag bits of each weight byte, while
binary presence tests the full byte, so the mapping keeps all eight `node_mem`
bits live. Most of the DFF delta is that retained memory state, not the config
word; the configurable and binary-only elaborations differ by 9 cells / 7
LUT4. The tied baselines also disable the reserved `CFG_ADDR` so the config
register folds to its reset value; the weight region is below `2^15`, so this
does not change the weight store. Pre-ABC LUT counts are upper bounds. The
`cfg_op`-tied baseline with the config address disabled reproduces the pre-P1
mapping exactly (3600 cells / 2092 `SB_LUT4` / 1258 `SB_DFF*` / 247
`SB_CARRY`).

The routed `pnr_ice40.md` numbers are measured on the current configurable
build (runtime `cfg_op` plus the memory-mapped config word). They are not
re-measured for the tied baselines above.

## Array composition

`open_tile_array.v` is the P3 scale-out example: `TILES` copies of
`ternary_matvec_tile` in a **column-parallel** array. It is deliberately not a
network-on-chip: there is no inter-tile data movement, routing, arbitration, or
shared memory. Every tile has its own `node_mem`, its own gate/act projection,
and its own down-projection slice.

### Streaming / interconnect contract

| Signal / parameter | Array behaviour |
| --- | --- |
| `start` | One-cycle pulse while `busy = 0`, broadcast to every tile at the same edge. A start while `busy = 1` is ignored by the array and all tiles. |
| `done` | One-cycle pulse when every tile has finished. The array keeps a per-tile done mask; with equal tiles this is the same cycle all tiles pulse `done`; if a future variant skews, the last tile's pulse is what reports completion. |
| `cycles` | Deterministic count from the accepted `start` to the last tile's `done`. It is the maximum of the per-tile counters; equal tiles have equal counts, so it also equals tile 0's count. It stops on the same edge `done` is asserted and is stable until the next start. It is a simulation metric, not silicon. |
| `hidden_valid`, `hidden_data` | Broadcast to every tile. One shared hidden vector of `N` INT8 beats per pass, not one vector per tile. |
| `wr_tile` | Selects one tile for the host write port. `wr_en`, `wr_addr`, and `wr_data` are local to that tile; other tiles' memories/config words are untouched. A `wr_tile` value `>= TILES` is a no-op. |
| `CFG_ADDR` | Per tile. `wr_tile = t, wr_addr = {ADDRW{1'b1}}` reprograms tile `t`'s memory-mapped config word only; the other tiles keep their words. |
| `out_tile`, `out_addr`, `out_val` | Select one tile and one result row (`0 .. N-1`) in that tile. An `out_tile` value `>= TILES` returns zero. |
| `cfg_op[TILES*2-1:0]` | Two bits per tile: tile `t` uses `cfg_op[2*t +: 2]` with the tile's normal semantics (`00` ternary, `01` binary presence, `10`/`11` fall back to ternary). A valid per-tile `CFG_ADDR` word still takes precedence. |
| `TILES`, `N`, `EFF`, `MEM_DEPTH`, `CAS`, `ADDRW`, `WIDTH`, `PREFETCH`, `MEM_STYLE` | `TILES` defaults to 2 and must be `>= 1`; the rest are passed through unchanged to every tile. The selector width is `$clog2(TILES)`, or one bit for `TILES = 1`. |

Work decomposition: tile `t` computes the same gate/act projection from the
same `wu` (`gate[row] = sum_j tern(wu[row,j]) * s8(hidden[j])`) and its own
down slice (`out[t,r] = sum_j tern(wd_t[r,j]) * s8(act[j])`). The array
therefore produces `TILES*N` output rows. The gate weights are **duplicated**
in every tile: `TILES*EFF*N` gate words are stored, plus `TILES*N*EFF` down
words, for `TILES*2*N*EFF` local weight words. That duplication is the cost of
keeping this MVP free of inter-tile activation exchange; sharing `wu` or
routing `act` would be a different (NoC/fabric) design.

### Self-checking oracle

`tb_open_tile_array.v` computes exact integer oracles for every `(tile, row)`
pair. It loads the same `wu` into every tile and a distinct `wd_t` slice per
tile, streams one hidden vector, and checks all `TILES*N` outputs. Two passes
prove per-tile configuration independence:

- **Pass A:** per-tile `cfg_op` (even tiles ternary, odd tiles binary
  presence), with no `CFG_ADDR` writes (the reset word is invalid). Each tile
  is checked against its own op's oracle.
- **Pass B:** each tile's own `CFG_ADDR` is written with the *opposite* op while
  `cfg_op` stays at the pass-A value. The valid per-tile config word must win,
  so every tile's result flips to the other op; the bench checks the new oracle
  and that each tile's result actually changed. This catches a shared config
  write or a shared read mux.

The bench also fails if the two ops are identical on the test image (it is not
distinguishing modes), if tiles have identical down slices, if the two passes
report different cycle counts, or if `EXPECTED_CYCLES` (when nonzero) does not
match. `TILES=2` is the default; the same bench passes at `TILES=4` on the
small 4x2 shape.

### Commands

```sh
# Default 2-tile 4x2 smoke (105 cycles, same count as one tile).
iverilog -g2005 -I HDL/core -o /tmp/tb_open_tile_array.out \
  -P tb_open_tile_array.EXPECTED_CYCLES=105 \
  implementations/profiles/tb_open_tile_array.v \
  implementations/profiles/open_tile_array.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_open_tile_array.out

# 2-tile 16x8 (1491 cycles, same count as one tile).
iverilog -g2005 -I HDL/core -o /tmp/tb_open_tile_array_16x8.out \
  -P tb_open_tile_array.N=16 -P tb_open_tile_array.EFF=8 \
  -P tb_open_tile_array.EXPECTED_CYCLES=1491 \
  implementations/profiles/tb_open_tile_array.v \
  implementations/profiles/open_tile_array.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_open_tile_array_16x8.out

# Optional 4-tile 4x2 smoke.
iverilog -g2005 -I HDL/core -o /tmp/tb_open_tile_array_4tile.out \
  -P tb_open_tile_array.TILES=4 -P tb_open_tile_array.EXPECTED_CYCLES=105 \
  implementations/profiles/tb_open_tile_array.v \
  implementations/profiles/open_tile_array.v \
  implementations/profiles/ternary_matvec_tile.v \
  HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
vvp /tmp/tb_open_tile_array_4tile.out

# Registry form (runs both array cases with the other profile tests).
(cd sim && go run ./cmd/pnmt hdl-profiles)
```

Expected PASS lines:

```text
*** PER-TILE CONFIG CHECK PASSED (TILES=2, cfg_op + CFG_ADDR) ***
*** OPEN TILE ARRAY TEST PASSED (TILES=2, N=4, EFF=2, cycles=105) ***
*** PER-TILE CONFIG CHECK PASSED (TILES=2, cfg_op + CFG_ADDR) ***
*** OPEN TILE ARRAY TEST PASSED (TILES=2, N=16, EFF=8, cycles=1491) ***
```

### Measured mapping scaling

`tile_array_report.sh` maps `TILES=1` vs `TILES=2` at 16x8 and
`TILES=1/2/4` at the small 8x4 shape with Yosys 0.51
`synth_ice40 -noabc -noabc9`, `MEM_STYLE=1`, and `PNM_SYNTH_MEM_GB=8`. These
are pre-place-and-route mapping proxies (no timing, power, or board data; ABC
is unavailable, so LUT4 counts are upper bounds):

```sh
PNM_SYNTH_MEM_GB=8 bash tile_array_report.sh
```

| Shape | `TILES` | Cells | `SB_LUT4` | `SB_DFF*` | `SB_CARRY` | `SB_RAM40_4K` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 16x8 | 1 | 2438 | 1283 | 864 | 286 | 1 |
| 16x8 | 2 | 4704 | 2476 | 1679 | 539 | 2 |
| 8x4 | 1 | 2008 | 1045 | 668 | 290 | 1 |
| 8x4 | 2 | 3871 | 2026 | 1289 | 546 | 2 |
| 8x4 | 4 | 7609 | 4000 | 2531 | 1058 | 4 |

Deltas: 16x8 `TILES=2` minus `TILES=1` is +2266 cells / +1193 `SB_LUT4` /
+815 `SB_DFF*` / +253 `SB_CARRY` / +1 `SB_RAM40_4K`. 8x4 `TILES=4` minus
`TILES=1` is +5601 cells / +2955 `SB_LUT4` / +1863 `SB_DFF*` / +768
`SB_CARRY` / +3 `SB_RAM40_4K`. The growth is roughly linear with `TILES`
because the gate weights and the whole datapath are replicated per tile; the
`TILES=1` row is the **array top** (no per-tile debug peek ports), so it is the
correct scaling baseline, not the standalone tile's routed 2653-cell build.

### Measured 2-tile 16x8 PnR

`pnr_array_ice40.sh` runs the same Yosys + nextpnr + icepack flow on iCE40
HX8K. The 2-tile 16x8 design fits without downscaling:

```sh
PNM_SYNTH_MEM_GB=8 bash pnr_array_ice40.sh
```

| Quantity | 2-tile 16x8 |
| --- | ---: |
| Mapped cells (Yosys `stat`) | 4704 |
| `SB_LUT4` | 2476 |
| `SB_DFF*` | 1679 |
| `SB_CARRY` | 539 |
| `SB_RAM40_4K` | 2 |
| nextpnr `ICESTORM_LC` | 3881 / 7680 (50%) |
| nextpnr `ICESTORM_RAM` | 2 / 32 (6%) |
| nextpnr `SB_IO` (auto-placed) | 93 / 206 (45%) |
| nextpnr `SB_GB` | 2 / 8 (25%) |
| Routed Fmax, clock `clk` | **71.55123138427734 MHz** |
| Simulation cycles | 1491 (same as one tile; tiles run in parallel) |
| Derived latency at Fmax | **20.838 us** (1491 / 71.55123138427734 MHz) |
| Packed bitstream | 135100 bytes |

The single-tile 16x8 routed baseline in [`pnr_ice40.md`](pnr_ice40.md) is 2217
`ICESTORM_LC` (28%), 76.86 MHz, and 19.398 us derived latency. The second tile
raises that to 3881 LC (50%) and 71.55 MHz, so the derived per-pass latency
rises from 19.398 us to 20.838 us while the array produces `2*N` output rows
instead of `N` per pass. The 135100-byte bitstream is the fixed packed size of
the HX8K image (icepack pads to the device), so it is the same as the
single-tile run and is not a design-size metric.

Caveats:

- **No NoC overclaim.** This is column-parallel composition with one shared
  hidden stream and a serialized single-tile host write/read port. There is no
  inter-tile routing, arbitration, shared memory, or per-tile concurrent host
  bandwidth claim.
- **Gate weights are duplicated.** Every tile stores the same `wu`; the array
  does not share weights or route activations. Area/BRAM growth reflects that
  replication.
- **Homogeneous tiles.** All tiles use the same `N`, `EFF`, `CAS`, and hidden
  vector per pass. Per-tile op selection (`cfg_op`/`CFG_ADDR`) is independent,
  but the shape is not.
- **Measured points are limited.** Only `TILES=1,2,4` mapping and the
  `TILES=2` 16x8 route were measured. `TILES` is a parameter, not a general
  fabric-size claim; selector values `>= TILES` are no-ops/zero.
- **No ABC, board, or power.** The Fmax is a nextpnr routed estimate; the
  latency is calculated from the simulation cycle count and Fmax; no board,
  oscillator, power, or system-level throughput was measured.

## Assumptions and handshake notes

- `start` is a one-cycle pulse while `busy = 0`. Weights are loaded through the
  host write port before `start`; the host should not write while `busy = 1`.
- A host write to `CFG_ADDR` latches the config word and is not forwarded to
  `node_mem`; it takes effect at the next accepted `start`. Reset leaves the
  word invalid, so not writing it preserves the `cfg_op` behavior and cycles.
- `cfg_op` is sampled on the accepted `start` edge and held for the pass. Set
  it at least one cycle before `start`; changing it while `busy = 1` does not
  affect the running pass or its cycle count. A valid config word takes
  precedence over `cfg_op`.
- `hidden_valid` streams exactly `N` INT8 beats after `start`, one per cycle
  (`MEM_CHAN = 1`).
- `node_mem` with `CHANNELS = 1` accepts `req_words = 1`, returns one beat, and
  asserts `rd_valid` for one cycle. The tile holds `wreq_valid` until
  `wreq_ready`, and drives `wreq_ready = rd_valid`, so the CAS latency is
  absorbed without a request queue. The direct connection is safe because
  `req_ready` is low while a request is in flight, preventing duplicate
  requests.
- The default `node_mem` is behavioural; `node_mem_bram` is the
  block-RAM-inference variant and keeps the same port contract and cycle
  timing for a given `CAS`.
