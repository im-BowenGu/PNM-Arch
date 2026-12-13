# LUT-level soft-FPGA fabric MVP

This directory is a small, self-contained **LUT-level soft-FPGA fabric** in
plain Verilog-2005, separate from the OpenTile compute overlay in
`implementations/profiles/`. It exists to make the literal "FPGA architecture in
Verilog" part of VeriFabric concrete: a parameterized array of LUT4+FF tiles
(default `2x2`; a `4x4` scale-up), a feed-forward input crossbar, a parallel
configuration bus plus a serial shift-register wrapper, a hand-written mapper
for tiny netlists, an optional registered-output (pipelined) image, a true
routing-pipelined variant that registers every inter-tile route, and
self-checking mapped demos.

It is deliberately **not** a general FPGA toolchain. There is no
synthesis/map/place-and-route/bitgen flow for arbitrary Verilog, no
commercial-style sparse switchbox/connection-block architecture, and no claim
of FPGA parity. The mapper only handles the fabric shape and JSON netlist
format described below. The serial loader is a plain shift register over the
same parallel config bus, not a vendor-compatible bitstream format. Numbers are
mapping/timing proxies, not board or power measurements.

## What is in here

| File | Purpose |
| --- | --- |
| `lut4_ff.v` | 4-input LUT with 16 truth-table bits and an optional registered output |
| `fabric_layout.vh` | Shared width formulas (`NTILES`, `POOL_N`, `SEL_W`, `TILE_CFG_W`, `CONFIG_W`) included by both fabric modules, so their config widths cannot drift; also the sparse and geometric local-pool width macros |
| `fabric_geometry.vh` | Constant snake-grid functions (`row`, `col`, Manhattan `dist`, in-window `count`/`max_count`, `tap`) included inside `fpga_fabric.v`/`fpga_fabric_serial.v` for `GEOMETRIC=1`; no state, no config bits |
| `fpga_fabric.v` | `ROWS x COLS` LUT4 fabric (default 2x2; 4x4, 8x4, and 8x8 demos): feed-forward tile inputs (`FEEDFORWARD=1`, default) over one source pool; `SPARSE=1` selects a local window of the previous `WINDOW` tiles per input instead of the full pool; `GEOMETRIC=1` (only with `SPARSE=1`) replaces that linear window with the strictly earlier tiles inside a Manhattan radius on the snake-mapped grid; parallel config bus + `cfg_load`; `STATIC_CONFIG` fixed-image mode; `PIPELINE=1` registers every tile output in the inter-tile route; `REG_FEEDBACK=1` registers every tile output in a routing tap and permits cyclic tile graphs |
| `fpga_fabric_serial.v` | Serial-config wrapper: a `CONFIG_W`-bit LSB-first shift register drives `fpga_fabric`'s parallel bus from `cfg_sdata`/`cfg_shift`/`cfg_load`; `PIPELINE`, `SPARSE`, `WINDOW`, `GEOMETRIC`, and `REG_FEEDBACK` pass through to the fabric |
| `fpga_fabric_adder_top.v` | Fixed-config synthesis wrapper for the mapped 2-bit adder (`STATIC_CONFIG=1`); `PIPELINE` parameter passed through |
| `fpga_fabric_adder_rt_top.v` | Runtime-loadable wrapper for the same image (`STATIC_CONFIG=0`); parameter `FEEDFORWARD` selects the clean or experimental routing, `PIPELINE` selects the routing pipeline |
| `fpga_fabric_pipe_top.v` | Fixed-config synthesis wrapper for a registered-output image (`STATIC_CONFIG=1`, every tile `cfg[16]=1`); default 2x2, `-DFABRIC_PIPE_4X4` for 4x4 |
| `fpga_fabric_regfb_top.v` | Fixed-config synthesis wrapper for the registered-feedback sequential images (`STATIC_CONFIG=1`, `REG_FEEDBACK=1`); 4-bit counter by default, `-DFABRIC_REGFB_FSM` for the mod-3 FSM |
| `specs/adder_2x2.json` | Hand-written netlist spec for the 2-bit ripple-carry adder |
| `specs/adder4_4x4.json` | Hand-written netlist spec for the 4-bit ripple-carry adder on a 4x4 fabric (8 LUTs used, 8 spare tiles) |
| `specs/adder_2x2_pipe.json`, `specs/adder4_4x4_pipe.json` | The same netlists with `"register_tiles": true`, so every tile output is registered (latency 2 and 4) |
| `specs/adder_2x2_pipe_route.json`, `specs/adder4_4x4_pipe_route.json` | The same netlists with `"pipeline": true` for the `PIPELINE=1` routing-pipeline variant; the packed image is bit-identical to the plain specs (route latency 2 and 4) |
| `specs/adder_2x2_sparse.json`, `specs/adder4_4x4_sparse.json` | The same adder netlists with `"routing": "sparse"` and `"window": 4`; the 2x2 image stays 144 bits, the 4x4 image shrinks to 553 bits |
| `specs/adder8_8x4_sparse.json` | Hand-written netlist for an 8-bit ripple-carry adder on an 8x4 (32-tile) fabric with sparse/local routing (`window 4`); 16 tiles used, 16 spare, 1238-bit image |
| `specs/adder8_8x8_sparse.json` | The same 8-bit netlist on an 8x8 (64-tile) fabric; 16 tiles used, 48 spare, 2431-bit image (mapping scale point; does not fit HX8K) |
| `specs/adder_2x2_geometric.json`, `specs/adder4_4x4_geometric.json`, `specs/adder8_8x4_geometric.json` | The same adder netlists with `"routing": "geometric"` (Manhattan radius 2 on the snake-mapped grid); 144/617/1238-bit images |
| `specs/adder_2x2_sparse_pipe.json`, `specs/adder4_4x4_sparse_pipe.json`, `specs/adder8_8x4_sparse_pipe.json` | The same sparse netlists with `"pipeline": true`: `SPARSE=1` + `PIPELINE=1`, route latency 2/4/8. The packed image is bit-identical to the plain sparse specs (route registers are elaboration, not config) |
| `specs/counter4_4x4_regfb.json` | Four-bit free-running binary counter on a 4x4 fabric with `"reg_feedback": true`; the tile taps are the state, 612-bit dense image |
| `specs/fsm3_4x4_regfb.json` | Two-bit mod-3 FSM (state 00 -> 10 -> 01 -> 00) on a 4x4 fabric with `"reg_feedback": true`; 602-bit dense image |
| `gen_fabric_config.py` | Packs a spec into a `.vh` localparam header, `.hex` image, `.map.txt` comment map, and a LSB-first `bitstream.hex`; validates fields, feed-forward/cycle constraints, sparse/geometric local-pool sources, and grid/window bounds; computes image and per-output latency for both the `cfg[16]` and routing-pipeline variants (`--pipeline`); supports `--sparse`/`--window`, `--geometric`/`"geometric"`/`"routing": "geometric"` (snake-grid Manhattan window, requires sparse), and `--reg-feedback`/`"reg_feedback"` (dense registered-feedback mode, accepts cyclic netlists) |
| `test_gen_fabric_config.py` | Generator unit tests: widths, pool order, hand fields, exhaustive equivalence (32-vector 2x2 and 512-vector 4x4), 8-bit scale layouts/equivalence, bitstream order, feed-forward rejection, experimental-cycle handling, registered-tile/pipeline/latency cases, routing-pipeline/image-identity/latency cases, sparse layout/local-pool/equivalence/rejection cases, combined sparse+pipeline image-identity/latency/header cases, geometric snake-mapping/accept-reject/width/equivalence cases, and registered-feedback width/truth-table/cycle-by-cycle-oracle/header cases |
| `tb_fpga_fabric.v` | Self-checking bench: loads the generated config, exhaustively checks all 32 adder inputs against an integer oracle, checks the fixed-config instance, and checks the LUT4+FF combinational/registered/reset modes |
| `tb_fpga_fabric_serial.v` | Self-checking serial bench: shifts `bitstream.hex` in LSB-first, pulses `cfg_load`, and checks 32/32 vectors (2x2) or 512/512 vectors (4x4, compile-time `ADDER4`) |
| `tb_fpga_fabric_sparse_serial.v` | Self-checking sparse-routing serial bench: instantiates `SPARSE=1` with the generated window, shifts the sparse bitstream, and checks 32/32 vectors (2x2) or 512/512 vectors (4x4) |
| `tb_fpga_fabric_geometric_serial.v` | Self-checking geometric-routing serial bench: instantiates `SPARSE=1`, `GEOMETRIC=1` with the header's window, shifts the geometric bitstream, and checks 32/32 (2x2), 512/512 (4x4), or 131072/131072 (8x4) vectors with distinct PASS lines |
| `tb_fpga_fabric_adder8_serial.v` | Self-checking 8-bit scale bench: shifts the 8x4 (1238-bit) or 8x8 (2431-bit) sparse bitstream, pulses `cfg_load`, and checks all 2^17 = 131072 `(a,b,cin)` vectors against an exact integer oracle; combinational, latency 0 |
| `tb_fpga_fabric_sparse_pipe_serial.v` | Self-checking combined bench: `SPARSE=1` + `PIPELINE=1`, checks 32/32 (2x2, latency 2), 512/512 (4x4, latency 4), and 131072/131072 (8x4, latency 8) vectors, and requires a pre-latency observation for every nonzero-latency output |
| `tb_fpga_fabric_pipe.v` | Self-checking bench for a registered-output image: shifts the pipe bitstream in, checks every vector at each output's generated latency, and counts the cases where the latency is actually required |
| `tb_fpga_fabric_pipe_route.v` | Self-checking bench for the `PIPELINE=1` routing pipeline: shifts the same plain image in, waits the computed route latency, checks the pre-edge state and post-latency hold, and requires pre-latency observations for every output (no combinational bypass) |
| `tb_fpga_fabric_regfb_serial.v` | Self-checking bench for the registered-feedback mode: shifts the counter/FSM bitstream into `REG_FEEDBACK=1`, checks the post-reset all-zero state and then one update per clock (20 counter updates with the wrap, nine FSM updates), and fails on mismatch, stall, or timeout |
| `synth_fabric.sh` | Yosys iCE40 mapping rows for the configured designs (combinational and registered-output), the feed-forward runtime fabric, the experimental full crossbar, the 2x2/4x4 serial wrappers (both images), the 2x2/4x4 routing-pipelined serial wrappers, the 2x2/4x4/8x4/8x8 sparse/local serial wrappers, the 2x2/4x4/8x4 sparse+pipeline wrappers, the 2x2/4x4/8x4 geometric wrappers, and the configured/serial registered-feedback counter/FSM rows |
| `pnr_fabric.sh` | nextpnr-ice40 + icepack route on HX8K for the runtime feed-forward fabric, the fixed adder, the registered-output configured images, the 2x2/4x4 serial wrappers (both images), the 2x2/4x4 routing-pipelined serial wrappers, the 2x2/4x4/8x4 sparse/local serial wrappers, the 2x2/4x4/8x4 sparse+pipeline wrappers, the 2x2/4x4/8x4 geometric wrappers, the configured/serial registered-feedback counter/FSM rows, and an optional measured 8x8 fit probe (`PNM_PNR_SCALE_8X8=1`); optional experimental full-crossbar row |
| `pnr_fabric.pcf` | HX8K clock constraint for the nextpnr run; board pins intentionally unconstrained |

Run everything from the repository root.

## Architecture

### LUT4+FF tile

`lut4_ff.v` has inputs `clk`, `rst`, `i[3:0]`, a 17-bit `cfg`, and output `o`.

```text
cfg[15:0]  truth table: cfg[k] is the output for i = {i3,i2,i1,i0} = k
cfg[16]    0 = combinational output, 1 = registered output
```

`i[3]` is the truth-table MSB. The register is synchronous-reset to 0. When
`cfg[16]=0`, the register is unused and a fixed mapping removes it. There is no
carry chain, distributed RAM, or per-LUT initialization beyond these 17 bits.

### Fabric and feed-forward input routing

`fpga_fabric.v` instantiates `ROWS*COLS` LUT4+FF tiles (default 2x2 = 4 tiles).
Each tile has four data inputs, and each input is a `SEL_W`-bit mux over one
shared source pool:

```text
pool[0 .. N_IN-1]              external inputs
pool[N_IN .. N_IN+NTILES-1]    tile outputs (tile t at N_IN+t)
pool[N_IN+NTILES]              constant 0
pool[N_IN+NTILES+1]            constant 1
pool[POOL_N .. 2**SEL_W-1]     reserved; reads 0
```

The default runtime fabric uses **feed-forward routing** (`FEEDFORWARD = 1`).
Tile `t` may select external inputs, constants, and tile outputs with index
`u < t` (pool index `N_IN+u`). Its mux masks the pool bits for tile `t` and
every higher-index tile output to zero. Because every combinational edge goes
from a lower tile index to a higher one, the routing graph is a DAG for **every
runtime configuration**, including images that a loader might write by mistake.
That is what lets nextpnr complete timing analysis and report an Fmax for the
`STATIC_CONFIG=0` top; the mask is a wiring change, not a configuration field.

For the default shape, `N_IN=5`, `NTILES=4`, `POOL_N=11`, `SEL_W=4`, so each of
the 16 tile inputs is a 16:1 mux (with the upper tile-output codes zeroed per
tile). The three external outputs are source-selected muxes over the full pool;
they are sinks, so they cannot close a routing cycle back into a tile. In the
`PIPELINE=1` variant these pool slots carry the routing registers (`pipe_q`)
instead of the raw tile outputs; see "Routing pipeline" below.

`FEEDFORWARD = 0` keeps the legacy **fully-connected crossbar** as an explicit
experimental mode. It is not PnR-clean: an arbitrary runtime image can select a
tile output that feeds back into the same tile or form a larger combinational
cycle. The generator's experimental path still rejects cycles through
*unregistered* tiles, and a registered tile output breaks the combinational
path, but the unrestricted hardware itself can loop. In the default
feed-forward mode the contract is stricter than a cycle check: even a
registered higher-index tile output is masked, so a spec must order its tiles
by dependency.

### Sparse/local input routing (`SPARSE=1`)

`fpga_fabric.v` has a second routing mode, selected by `SPARSE` (default `0`).
It is a small connection-block/switchbox stand-in, not a commercial FPGA
switchbox: there are no directional channels, no segmented routing, no
geometric placement assumption, and no per-tile I/O. The default `SPARSE=0`
path above is unchanged.

With `SPARSE=1` and `WINDOW` (default `4`), tile `t`'s four input muxes select
from a per-tile local pool instead of the full shared pool:

```text
local[0 .. N_IN-1]              external inputs
local[N_IN + w]                 route_tile_out[t-1-w], w = 0..WINDOW-1
                                (reads 0 when t-1-w < 0)
local[N_IN + WINDOW]            constant 0
local[N_IN + WINDOW + 1]        constant 1
local[N_IN+WINDOW+2 .. 2**IN_SEL_W-1]  reserved, reads 0
```

The window is **linear in feed-forward tile index** (`t-1`, `t-2`, ...), not a
Manhattan or same-row/previous-column rule; the separate `GEOMETRIC=1` mode
below is the Manhattan-radius variant. It is the simplest local pool that
maps the checked-in ripple-carry adders: the 2x2 and 4x4 carry chains use
sources one and two tiles back, and `WINDOW=4` covers both. External inputs and
constants are always selectable; only tile outputs are windowed. The external
output mux still reads the full shared pool with `SEL_W`, so an output may
observe any tile.

Widths for this mode:

```text
IN_POOL_N = N_IN + WINDOW + 2
IN_SEL_W  = max(1, ceil(log2(IN_POOL_N)))
IN_SLOTS  = 2**IN_SEL_W
TILE_CFG_W = 17 + 4*IN_SEL_W
CONFIG_W   = NTILES*TILE_CFG_W + N_OUT*SEL_W
```

`SPARSE=1` is only meaningful with feed-forward ordering: the local pool
contains lower-index tiles only, so it implies the DAG property and the
`FEEDFORWARD` parameter is ignored. `SPARSE=1` with `FEEDFORWARD=0` is not a
supported combination; the generator rejects it. `PIPELINE` and
`STATIC_CONFIG` compose normally (the local pool taps `route_tile_out`, which is
`pipe_q` when `PIPELINE=1`).

| Shape | `SEL_W` | `IN_SEL_W` | `TILE_CFG_W` | `CONFIG_W` |
| --- | ---: | ---: | ---: | ---: |
| 2x2, `WINDOW=4` | 4 | 4 | 33 | **144** (same as default) |
| 4x4, `WINDOW=4` | 5 | 4 | 33 | **553** (139 hex digits; default 617) |

The 2x2 sparse image has the same *width* as the default image because its
local pool (11 sources) still needs 4 select bits. The sparse 2x2 mapping is
therefore also the same size; the difference is which sources are legal, not the
mux count. The 4x4 local pool is 15 sources (4 bits) versus the default 27-source
pool (5 bits), so its image and input muxes shrink.

### Geometric sparse/local routing (`SPARSE=1`, `GEOMETRIC=1`)

`GEOMETRIC=1` (default `0`, only meaningful with `SPARSE=1`) is a second local
routing rule on the same fabric and the same connection-block stand-in. It
replaces the linear "previous `WINDOW` tile indices" window with a
**Manhattan-distance window on a snake-mapped grid**:

```text
tile index t -> (row, col)        row = t / COLS
                                  base = t % COLS
                                  col = base            if row is even  (L->R)
                                        COLS-1-base     if row is odd   (R->L)
distance(a, b) = |row_a - row_b| + |col_a - col_b|
candidates(t)  = { u : u < t and distance(t, u) <= WINDOW }
```

Row 0 runs left-to-right, row 1 right-to-left, row 2 left-to-right, and so on,
so consecutive tile indices are always Manhattan-adjacent, including at the row
turns. Tile `t`'s four input muxes select from a per-tile local pool:

```text
local[0 .. N_IN-1]                 external inputs
local[N_IN + j]                    the j-th strictly earlier tile inside the
                                   Manhattan window, in increasing tile-index
                                   order; unused slots read 0
local[N_IN + MAXCAND]              constant 0
local[N_IN + MAXCAND + 1]          constant 1
[N_IN+MAXCAND+2 .. 2**IN_SEL_W-1]  reserved, reads 0
```

`MAXCAND` is the largest in-window candidate count over all tiles, so zero/one
sit at the same index for every tile even though the per-tile candidate count
varies. The `u < t` filter is essential: the Manhattan neighbourhood alone can
contain later tiles, and keeping only strictly earlier tiles preserves the
feed-forward DAG for every image. `GEOMETRIC` is an elaboration mode, not a
config bit; `REG_FEEDBACK=1` supersedes it and uses the dense pool. The external
output mux still reads the full shared pool with `SEL_W`.

This is a **routing-locality rule**, not a real FPGA placement, switchbox, or
channel router: there is no geometric placement, no directional/segmented
channels, and no per-tile I/O. The coordinates only rank tile indices for the
connection block.

Widths for this mode (`MAXCAND` from the constant functions in
`fabric_geometry.vh` / `geometric_max_taps()` in the generator):

```text
IN_POOL_N = N_IN + MAXCAND + 2
IN_SEL_W  = max(1, ceil(log2(IN_POOL_N)))
TILE_CFG_W = 17 + 4*IN_SEL_W
CONFIG_W   = NTILES*TILE_CFG_W + N_OUT*SEL_W
```

| Shape, `WINDOW=2` | `MAXCAND` | `IN_POOL_N` / `IN_SEL_W` | `TILE_CFG_W` | `CONFIG_W` |
| --- | ---: | --- | ---: | ---: |
| 2x2 | 3 | 10 / 4 | 33 | **144** (same as linear sparse) |
| 4x4 | 6 | 17 / 5 | 37 | **617** (linear sparse 553) |
| 8x4 | 6 | 25 / 5 | 37 | **1238** (same as linear sparse) |

`WINDOW=2` is the smallest window that accepts the checked-in adders: each carry
tile reads the previous carry at linear index `t-2`, which is Manhattan distance
2 on the snake grid. `WINDOW=1` rejects that hop, and the generator fails with
the two tiles' coordinates and their distance. The 2x2 and 8x4 geometric images
keep the linear-sparse width; the 4x4 image grows to 617 bits because a
Manhattan radius of 2 has six distinct earlier predecessors there (linear
sparse reserves only four slots), so its 5-bit selects make it the same width as
the dense 4x4 image.

### Configuration bit layout

The primitive `fpga_fabric` configuration is a parallel bus, latched atomically
when `cfg_load` is high (synchronous reset clears it). `fpga_fabric_serial.v`
wraps that bus with a `CONFIG_W`-bit shift register, described below. Both
modules derive `CONFIG_W` and the pool geometry from the shared
`fabric_layout.vh` macros, and the generator derives the same values in Python;
the unit tests check that the Verilog and Python layouts agree.

```text
SPARSE=0: CONFIG_W = NTILES*(17 + 4*SEL_W)    + N_OUT*SEL_W
SPARSE=1: CONFIG_W = NTILES*(17 + 4*IN_SEL_W) + N_OUT*SEL_W
```

| Bits | Field |
| --- | --- |
| `t*TILE_CFG_W + 0` .. `+15` | tile `t` LUT truth table |
| `t*TILE_CFG_W + 16` | tile `t` registered-output select |
| `t*TILE_CFG_W + 17 + k*IN_SEL_W` .. `+IN_SEL_W-1` | tile `t` input `k` source select (`k=0..3`); `IN_SEL_W=SEL_W` when `SPARSE=0`, and a local-pool index when `SPARSE=1` |
| `NTILES*TILE_CFG_W + o*SEL_W` .. `+SEL_W-1` | external output `o` source select (always the full pool) |

For the default adder image: `NTILES=4`, `SEL_W=4`, `TILE_CFG_W=33`,
`CONFIG_W = 4*33 + 3*4 = 144` bits (36 hex digits). The sparse 2x2 image is
also 144 bits; its 4-bit input fields index the local pool instead of the
shared pool. The 4x4 sparse image is 553 bits, not 617.

For the 4x4 4-bit adder image: `N_IN=9`, `N_OUT=5`, `NTILES=16`, `POOL_N=27`,
`SEL_W=5`, `POOL_SLOTS=32` (5 reserved select codes), `TILE_CFG_W=37`,
`CONFIG_W = 16*37 + 5*5 = 617` bits (155 hex digits). With `SPARSE=1` and
`WINDOW=4`: `IN_POOL_N=15`, `IN_SEL_W=4`, `TILE_CFG_W=33`,
`CONFIG_W = 16*33 + 5*5 = 553` bits (139 hex digits).

`STATIC_CONFIG = 1` ignores `cfg_in`/`cfg_load` and uses the `CFG_INIT`
parameter as a fixed image. `STATIC_CONFIG = 0` uses the `CONFIG_W`-bit config
register and the live crossbar. The fixed mode is the "programmable using
Verilog" path used by the synthesis wrapper; the runtime mode is the
`cfg_load` path exercised by the testbench. The `FEEDFORWARD` parameter and the
per-tile masks do not change the `CONFIG_W`-bit field layout, the generated
adder image, or `STATIC_CONFIG`; they only determine which pool entries each
tile mux can observe. `PIPELINE` is also elaboration-only: it adds routing
registers without adding a config bit, so the same `.hex`/`bitstream.hex` image
drives both variants.

### Serial configuration wrapper

`fpga_fabric_serial.v` adds the configuration path a real FPGA has (a clock and
a few config pins) to the same fabric. It is a **simple shift register**, not a
vendor-compatible bitstream engine:

```text
while cfg_shift:  shift_q <= {cfg_sdata, shift_q[CONFIG_W-1:1]}
cfg_load:         fpga_fabric latches shift_q into its config register
```

The stream is **LSB-first**: the first bit shifted in ends at `shift_q[0]`
(config bit 0) after `CONFIG_W` clocks, so line 0 of the generated
`bitstream.hex` is sent first. Pulse `cfg_load` for exactly one clock after
deasserting `cfg_shift`; the fabric samples the old shift value if both are
high on the same edge. `rst` is synchronous and clears the shift register and
the fabric configuration. There is no frame counter, checksum, or automatic
load: after reset the fabric is unprogrammed until a complete stream is shifted
and loaded, and an incomplete or over-long stream loads whatever bits are in
the register.

The wrapper exposes only the external fabric outputs; the `tile_out` debug bus
stays internal.

### Registered-output pipeline

Every tile already has an optional output register, selected at runtime by its
`cfg[16]` bit. A spec can turn all of them on with a new field:

| `register_tiles` value | Effect |
| --- | --- |
| absent / `false` | No tile is registered by this field (default; the packed image is bit-identical to before) |
| `true` | Set `cfg[16]=1` for every tile |
| list of tile names | Set `cfg[16]=1` for those tiles only; unknown or duplicate names are rejected |

A per-tile `"ff": true` still registers that tile as before; `register_tiles`
ORs with it. The field changes only the `cfg[16]` bits, so pipes and non-pipes
have the same `CONFIG_W`, pool geometry, and routing.

Latency is defined per output. Each registered tile adds one clock edge:

```text
level(t)   = ff(t) + max(level(source tile), default 0)
latency(o) = level(source tile selected by output o)
image      = max over selected outputs
```

A purely combinational image has latency 0. `adder_2x2_pipe.json` has per-output
latency `s0=1, s1=2, cout=2` (image 2); `adder4_4x4_pipe.json` has
`s0=1, s1=2, s2=3, s3=4, cout=4` (image 4). The `.vh` header emits
`FABRIC_IMG_LATENCY`, `FABRIC_REGISTERED_TILES`, the packed 4-bit-per-output
`FABRIC_OUTPUT_LATENCY`, and one `FABRIC_OUT_LAT_<o>` constant per output. If the
full tile graph has a feedback cycle the generator reports no fixed latency,
emits `FABRIC_IMG_LATENCY = -1`, and the pipe bench rejects it.

The pipeline does not change the runtime hardware. `fpga_fabric_serial.v` is
config-blind: it always instantiates the tile registers, and `cfg[16]` only
selects them after `cfg_load`. So the runtime wrapper's mapping and routed Fmax
are identical for the plain and pipelined images (measured below). The registers
become real timing endpoints only when the image is constant-folded
(`STATIC_CONFIG=1`), which is what `fpga_fabric_pipe_top.v` measures.
`lut4_ff` still exposes the combinational bypass `cfg[16] ? ff_q : lut_o`; in a
runtime image nextpnr sees both paths, so setting `cfg[16]` cannot remove the
LUT-to-LUT route. That is why the `cfg[16]` image did not raise routed Fmax.

### Routing pipeline (`PIPELINE=1`)

`fpga_fabric.v` has a `PIPELINE` parameter (default `0`, preserving the
combinational routing above). With `PIPELINE=1`:

- every tile output is registered on `posedge clk` into `pipe_q[t]`;
- the routing pool's tile-output slots are driven by `pipe_q`, not by
  `tile_out`, so a downstream tile never sees another tile's LUT/FF output
  combinationally;
- external inputs and the `zero`/`one` constants remain direct, unregistered
  pool sources;
- external outputs remain muxes over the same pool, so an output that selects a
  tile is registered (`pipe_q[t]`) while an output that selects an external
  input or constant is combinational;
- `rst` synchronously clears `pipe_q`; and
- the feed-forward mask and `CONFIG_W` are unchanged.

The raw `tile_out` debug port still exposes each tile's LUT or optional `cfg[16]`
FF; it is an observation port, not an inter-tile route. There is no
combinational bypass from a tile output to another tile's input in this variant.
`fpga_fabric_serial.v` and the wrappers pass `PIPELINE` through; the packed
image is unchanged because the routing registers are elaboration, not config
bits.

Latency is computed from the same feed-forward DAG, with one routing register
per tile hop plus any `cfg[16]` tile FF:

```text
level(t)   = ff(t) + 1 + max(level(source tile), default 0)   # PIPELINE=1
latency(o) = level(source tile selected by output o)
image      = max over selected outputs
```

For the adder specs (all `cfg[16]=0`), `adder_2x2_pipe_route.json` has
per-output latency `s0=1, s1=2, cout=2` (image 2) and
`adder4_4x4_pipe_route.json` has `s0=1, s1=2, s2=3, s3=4, cout=4` (image 4).
The `.vh` header emits `FABRIC_PIPELINE_ROUTING`, `FABRIC_IMG_PIPE_LATENCY`,
the packed `FABRIC_PIPE_OUTPUT_LATENCY`, and one `FABRIC_OUT_PIPE_LAT_<o>`
constant per output. The non-routed build emits `FABRIC_PIPELINE_ROUTING=0` and
`FABRIC_IMG_PIPE_LATENCY=-1`.

The tradeoff is explicit: a routing register per tile output costs
`NTILES` extra flops (4 for 2x2, 16 for 4x4) and turns an N-tile combinational
chain into N pipeline stages. It raises the routed estimate substantially, at
the cost of one cycle per tile hop. It is not free latency, and it is not a
throughput or board claim.

### Registered-feedback sequential mode (`REG_FEEDBACK=1`)

`fpga_fabric.v` has a third mode, selected by `REG_FEEDBACK` (default `0`), for
sequential designs whose tile dependency graph contains cycles. With
`REG_FEEDBACK=1`:

- every tile output is registered on `posedge clk` into `tap_q[t]`
  (synchronous reset);
- the pool's tile-output slots are driven by `tap_q`, not by `tile_out`;
- a tile input may select any pool source, including its own tap and
  higher-index taps: the feed-forward mask is disabled and the sparse window is
  ignored;
- external inputs and the `zero`/`one` constants remain direct, unregistered
  pool sources;
- external outputs are muxes over the same pool, so an output that selects a
  tile reads the current tap;
- the **combinational routing graph stays acyclic for every image**, because
  every tile-to-tile path crosses `tap_q`, even when the tile dependency graph
  is cyclic;
- one clock advances one tap update; the state lives in the taps, not in
  `cfg[16]`.

`REG_FEEDBACK=1` implies registered routing and supersedes `PIPELINE`; `SPARSE`
is ignored in this mode. It reuses the dense pool layout, so `CONFIG_W`, the
packed image, and the bitstream match the dense (`SPARSE=0`) spec.
`REG_FEEDBACK` is an elaboration parameter, not a configuration bit, and the
default (`0`) keeps every existing image bit-identical.

Reset is the only state initialization: after synchronous reset all taps are
`0`, and there is no seed or load port. A design must therefore be safe to start
from the all-zero tap state. The generator accepts cyclic netlists only in this
mode (`"reg_feedback": true` or `--reg-feedback`); a cyclic netlist is still
rejected for the combinational and sparse modes. `--reg-feedback` uses the dense
pool and rejects `--sparse`.

The generated header carries `FABRIC_REG_FEEDBACK=1` and
`FABRIC_SEQ_PERIOD=1` (one state update per clock). Cyclic images report
`FABRIC_IMG_LATENCY=-1`, because there is no fixed input-to-output latency.

The checked-in sequential demos are a free-running 4-bit binary counter
(`counter4_4x4_regfb.json`, 612 config bits) and a two-bit mod-3 FSM
(`fsm3_4x4_regfb.json`, 602 config bits). They map onto the fixed 4x4 fabric
with `tile cfg[16]=0`: the taps are the state. The self-checking bench
`tb_fpga_fabric_regfb_serial.v` checks 20 counter updates (including the wrap
through zero) and nine FSM updates (three full cycles), and
`fpga_fabric_regfb_demo.sh` runs both. The measured rows in
`synth_fabric.sh`/`pnr_fabric.sh` are the fixed folded design and the
config-blind serial runtime fabric.

This is not a general FSM compiler, placement, or routing flow, and there is no
board, power, or throughput measurement. The only sequential claim is one state
update per clock at the routed estimate.

## Mapped demo: 2-bit ripple-carry adder

Inputs `a0,b0,a1,b1,cin`; outputs `s0,s1,cout`. The four LUTs are:

```text
c1   = majority(a0, b0, cin)
s0   = a0 ^ b0 ^ cin
s1   = a1 ^ b1 ^ c1
cout = majority(a1, b1, c1)
```

The majority and XOR3 functions are 3-input functions placed in 4-input LUTs
with the fourth input tied to the `zero` pool source (pool index 9). With the
index convention `k = {i3,i2,i1,i0}` and `cfg[k] = f(k)`:

| Function | Truth table | Value |
| --- | --- | --- |
| `XOR3` (fourth input 0) | duplicated every 8 entries | `0x9696` |
| `majority3` (fourth input 0) | duplicated every 8 entries | `0xE8E8` |

Mapping (`t0..t3` are tile order; pool indices are in parentheses):

| Tile | Name | Inputs (pool) | LUT | Output |
| --- | --- | --- | --- | --- |
| T0 | `t0_s0` | `a0`(0), `b0`(1), `cin`(4), `zero`(9) | `0x9696` | `s0` |
| T1 | `t1_c1` | `a0`(0), `b0`(1), `cin`(4), `zero`(9) | `0xE8E8` | `c1` (internal) |
| T2 | `t2_s1` | `a1`(2), `b1`(3), `t1_c1`(6), `zero`(9) | `0x9696` | `s1` |
| T3 | `t3_cout` | `a1`(2), `b1`(3), `t1_c1`(6), `zero`(9) | `0xE8E8` | `cout` |

External output mux: `s0 = t0_s0` (pool 5), `s1 = t2_s1` (pool 7),
`cout = t3_cout` (pool 8). The carry into bit 1 is routed through the
crossbar, not through a dedicated carry wire; that is the point of the demo.

The packed image is:

```text
144'h875963274744b1925a5a5041d1d128209696
```

and the generator's comment map starts:

```text
Fabric map: adder_2x2
  shape:      2x2 = 4 LUT4+FF tiles
  inputs:     a0, b0, a1, b1, cin
  outputs:    s0, s1, cout
  pool:       11 sources, SEL_W=4, 16 slots (5 reserved)
  config:     144 bits (33 per tile + 12 output mux)
  ...
    T1 t1_c1: lut=0xe8e8 ff=0 field=0x12820e8e8 bits[33 +: 33]
      in0 = a0       pool[0]
      in1 = b0       pool[1]
      in2 = cin      pool[4]
      in3 = zero     pool[9]
  ...
```

## Mapped scale-up: 4-bit ripple-carry adder on 4x4

`specs/adder4_4x4.json` maps a 4-bit ripple-carry adder onto the same fabric
parameterized as 4x4 (`ROWS=4`, `COLS=4`, `N_IN=9`, `N_OUT=5`, 16 tiles). It
uses 8 tiles for the adder and leaves 8 spare, and it is the first non-2x2
mapping in this MVP. Inputs `a0,b0,a1,b1,a2,b2,a3,b3,cin`; outputs
`s0,s1,s2,s3,cout`. The ripple carry is again routed through the crossbar:

```text
c1   = majority(a0, b0, cin)
s0   = a0 ^ b0 ^ cin
c2   = majority(a1, b1, c1)
s1   = a1 ^ b1 ^ c1
c3   = majority(a2, b2, c2)
s2   = a2 ^ b2 ^ c2
cout = majority(a3, b3, c3)
s3   = a3 ^ b3 ^ c3
```

Pool indices: external `0..8` (`a0,b0,a1,b1,a2,b2,a3,b3,cin`), tile `t` at
`9+t`, `zero` at 25, `one` at 26. Mapping:

| Tile | Name | Inputs (pool) | LUT | Output |
| --- | --- | --- | --- | --- |
| T0 | `t0_s0` | `a0`(0), `b0`(1), `cin`(8), `zero`(25) | `0x9696` | `s0` |
| T1 | `t1_c1` | `a0`(0), `b0`(1), `cin`(8), `zero`(25) | `0xE8E8` | `c1` (internal) |
| T2 | `t2_s1` | `a1`(2), `b1`(3), `t1_c1`(10), `zero`(25) | `0x9696` | `s1` |
| T3 | `t3_c2` | `a1`(2), `b1`(3), `t1_c1`(10), `zero`(25) | `0xE8E8` | `c2` (internal) |
| T4 | `t4_s2` | `a2`(4), `b2`(5), `t3_c2`(12), `zero`(25) | `0x9696` | `s2` |
| T5 | `t5_c3` | `a2`(4), `b2`(5), `t3_c2`(12), `zero`(25) | `0xE8E8` | `c3` (internal) |
| T6 | `t6_s3` | `a3`(6), `b3`(7), `t5_c3`(14), `zero`(25) | `0x9696` | `s3` |
| T7 | `t7_cout` | `a3`(6), `b3`(7), `t5_c3`(14), `zero`(25) | `0xE8E8` | `cout` |

Tiles `t8..t15` are spare (all inputs `zero`, LUT `0x0000`). External output
mux: `s0=t0` (pool 9), `s1=t2` (11), `s2=t4` (13), `s3=t6` (15), `cout=t7`
(16). The packed image is:

```text
617'h107b569ce73900006739c8000339ce400019ce720000ce73900006739c8000339ce400019ce720000cb8e6747465c7325a5b2c291d1d1961489696ca86274746543125a5b28081d1d1940409696
```

The generator emits `bitstream.hex` with 617 lines for this image; the 2x2
image emits 144 lines. Both are LSB-first.

## Mapped scaling: 8-bit ripple-carry adder on 8x4 and 8x8

The 8-bit scale point keeps the same hand-mapped two-LUT-per-bit ripple-carry
adder as the 2x2/4x4 demos and widens the fabric. Inputs are
`a0,b0,...,a7,b7,cin`; outputs are `s0,...,s7,cout`. The 16 used tiles are laid
out along the carry chain in feed-forward order:

```text
t0=s0, t1=c1, t2=s1, t3=c2, ..., t14=s7, t15=cout
sum_i   = XOR3(a_i, b_i, c_i)
c_{i+1} = majority3(a_i, b_i, c_i)
```

With `SPARSE=1` and `WINDOW=4`, the sum tile sees the previous carry at `t-1`
and the carry tile sees it at `t-2`, so the local window routes the whole
chain. The remaining tiles on the larger fabric are spare (`zero` inputs, LUT
`0x0000`). That is the same mapping rule as the 4-bit design, applied to eight
bits; it does not use a carry chain (`SB_CARRY` stays 0).

Shape and image sizes (sparse/local routing, `WINDOW=4`):

| Fabric | Tiles | Tiles used | `POOL_N` / `SEL_W` | `IN_POOL_N` / `IN_SEL_W` | `TILE_CFG_W` | `CONFIG_W` | `bitstream.hex` lines |
| --- | ---: | ---: | --- | --- | ---: | ---: | ---: |
| 2x2 | 4 | 4 (2-bit adder) | 11 / 4 | 11 / 4 | 33 | **144** | 144 |
| 4x4 | 16 | 8 (4-bit adder) | 27 / 5 | 15 / 4 | 33 | **553** | 553 |
| 8x4 | 32 | 16 (8-bit adder) | 51 / 6 | 23 / 5 | 37 | **1238** | 1238 |
| 8x8 | 64 | 16 (8-bit adder) | 83 / 7 | 23 / 5 | 37 | **2431** | 2431 |

The 8x4 packed image is:

```text
1238'h207dd6d95d54d1ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ad6b5000056b5a80002b5ad400015ad6a0000ac9ee7474562f725a5ab26b1d1d158b589696ac96a7474562b525a5ab24a1d1d158a509696ac8e674745627325a5ab2291d1d1589489696ac86274745623125a5ab0081d1d1580409696
```

The 8x8 image is the same 16 used-tile fields on the larger shape, with a
7-bit output mux and 48 spare tiles; its exact 608-hex-digit image is pinned by
the generator unit tests and in `bitstream.hex`. Both spares-heavy images are
combinational (`FABRIC_IMG_LATENCY = 0`, no `cfg[16]` bits).

### Exhaustive self-check

`tb_fpga_fabric_adder8_serial.v` serial-loads the sparse image (LSB-first,
then one `cfg_load` pulse) and applies all `2^17 = 131072` `(a,b,cin)` vectors.
For each vector it checks all nine outputs (`s0..s7,cout`) against an integer
adder oracle, so each image runs **1,179,648 checks**. `$fatal` on the first
mismatch; the PASS line reports the vector count, config width, window,
latency 0, and simulated clock edges. Measured in this checkout with
`iverilog -g2005` + `vvp`:

```text
*** SPARSE SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, 1179648 checks, config=1238 bits, window=4, latency=0, sim-cycles=27456, LSB-first) ***
*** SPARSE SERIAL BITSTREAM 8x8 8-BIT ADDER TEST PASSED (131072/131072 vectors, 1179648 checks, config=2431 bits, window=4, latency=0, sim-cycles=28649, LSB-first) ***
```

Those vvp runs took about **2.7 s** (8x4) and **3.3 s** (8x8) wall time here;
`bash fpga_fabric_scale_demo.sh` regenerates both images and reruns both.

### Measured mapping across fabric sizes

Yosys 0.51 `synth_ice40 -noabc -noabc9`, `PNM_SYNTH_MEM_GB=8`, serial runtime
wrapper (`fpga_fabric_serial`) with `SPARSE=1`, `WINDOW=4`. The sparse+pipeline
rows add `PIPELINE=1`. These are pre-place-and-route mapping proxies, not timing
or power.

| Fabric | Config bits | Hardware cells (Yosys total) | `SB_LUT4` | `SB_DFF*` | `SB_CARRY` | `SB_RAM40_4K` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2x2 sparse | 144 | **509** (514 incl. 5 `$scopeinfo`) | **217** | **292** | 0 | 0 |
| 4x4 sparse | 553 | **2297** (2314 incl. 17 `$scopeinfo`) | **1175** | **1122** | 0 | 0 |
| 8x4 sparse | 1238 | **6112** (6145 incl. 33 `$scopeinfo`) | **3604** | **2508** | 0 | 0 |
| 8x8 sparse | 2431 | **12017** (12082 incl. 65 `$scopeinfo`) | **7091** | **4926** | 0 | 0 |
| 2x2 sparse + route pipeline | 144 | **513** (518 incl. 5 `$scopeinfo`) | **217** | **296** | 0 | 0 |
| 4x4 sparse + route pipeline | 553 | **2313** (2330 incl. 17 `$scopeinfo`) | **1175** | **1138** | 0 | 0 |
| 8x4 sparse + route pipeline | 1238 | **6143** (6176 incl. 33 `$scopeinfo`) | **3603** | **2540** | 0 | 0 |

The sparse+pipeline rows have the same `SB_LUT4`, `SB_CARRY`, and
`SB_RAM40_4K` counts as their sparse rows; the only mapping delta is the
`NTILES` routing registers (+4 DFF at 2x2, +16 at 4x4, +32 at 8x4). Because the
routing pipeline does not change `CONFIG_W`, the serial shift/config registers
are unchanged too. The geometric (`GEOMETRIC=1`) mapping rows and their linear
comparison are in "Geometric versus linear sparse (measured)" below.

The DFF count is dominated by the serial configuration path: each image stores
`CONFIG_W` shift-register bits plus `CONFIG_W` config-register bits, then adds
one tile output register per tile (`NTILES`). The 8x4 row is therefore
`2*1238 + 32 = 2508` DFFs; the 8x8 row is `2*2431 + 64 = 4926`. LUT4 growth
is the wider mux decode plus the larger output mux. `SB_CARRY` and
`SB_RAM40_4K` stay 0 at every size.

### iCE40 HX8K place-and-route and fit

nextpnr-ice40 0.11.1 + icepack on HX8K (`--package ct256`, target 50 MHz,
auto-placed I/O, `--timing-allow-fail`), same serial/sparse netlists:

| Fabric | Config bits | nextpnr LC | RAM | `SB_IO` | `SB_GB` | Routed Fmax | Loops | `.bin` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| 2x2 sparse | 144 | 511/7680 (6%) | 0/32 | 13/206 | 4/8 | 26.89 MHz | none | 135100 B |
| 4x4 sparse | 553 | 2299/7680 (29%) | 0/32 | 19/206 | 4/8 | 6.32 MHz | none | 135100 B |
| 8x4 sparse | 1238 | **6113/7680 (79%)** | 0/32 | **31/206** | 4/8 | **3.11 MHz** | **none** | 135100 B |
| 8x8 sparse | 2431 | **12019/7680 (156%)** | 0/32 | 31/206 | 4/8 | none | **PnR failed** | not packed |
| 2x2 sparse + route pipeline | 144 | 511/7680 (6%) | 0/32 | 13/206 | 4/8 | **96.14 MHz** | none | 135100 B |
| 4x4 sparse + route pipeline | 553 | 2299/7680 (29%) | 0/32 | 19/206 | 4/8 | **84.13 MHz** | none | 135100 B |
| 8x4 sparse + route pipeline | 1238 | **6113/7680 (79%)** | 0/32 | **31/206** | 4/8 | **81.99 MHz** | none | 135100 B |

The 8x4 design is the largest new fabric that fits HX8K: 6113/7680 LC (79%),
31 I/O (clk, rst, three config pins, 17 inputs, 9 outputs), no combinational
loops, routed estimate **3.11 MHz**. It misses the 50 MHz target and is far
slower than the 4x4 sparse row (6.32 MHz) and the 2x2 row (26.89 MHz); these
are nextpnr routed estimates for one clock domain, not board measurements.

The 8x8 design does **not** fit HX8K. Yosys maps it to 12017 hardware cells and
nextpnr reports `ICESTORM_LC: 12019/7680 (156%)`, i.e. **4339 LC over** the
device, then fails placement with `Unable to place cell ... no BELs remaining`.
The script treats that as a measured, expected fit failure (the optional
`PNM_PNR_SCALE_8X8=1` row does not fail the run). HX8K is the largest iCE40
nextpnr target; no larger device is invented here. The 8x8 image is still
useful as a mapping/simulation scale point: it serial-loads and passes the same
exhaustive check.

The sparse+pipeline rows keep the sparse LC/IO/GB footprint and the same packed
image, and add only the routing registers. That lifts the routed estimate from
26.89 to **96.14 MHz** (2x2), from 6.32 to **84.13 MHz** (4x4), and from 3.11
to **81.99 MHz** (8x4), at route latency 2/4/8. The 8x4 design still fits HX8K:
6113/7680 LC (79%), 31/206 `SB_IO`, no loops. The comparison table:

| Fabric / adder | Sparse LC | Sparse Fmax | Sparse latency | Sparse+pipeline LC | Sparse+pipeline Fmax | Sparse+pipeline latency |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2x2, 2-bit | 511/7680 | 26.89 MHz | 0 | 511/7680 | **96.14 MHz** | 2 |
| 4x4, 4-bit | 2299/7680 | 6.32 MHz | 0 | 2299/7680 | **84.13 MHz** | 4 |
| 8x4, 8-bit | 6113/7680 | 3.11 MHz | 0 | 6113/7680 | **81.99 MHz** | 8 |

This is the measured Fmax-vs-latency scaling point for the combined mode. It is
still a nextpnr routed estimate for one clock domain, not a board measurement,
and the frequency gain is paid for in clock edges: an 8-bit 8x4 add now takes
eight cycles instead of settling combinationally in the same cycle.

nextpnr placement is not deterministic across runs. The 8x4 sparse+pipeline row
has been observed at 80.2–82.0 MHz (80.21 and 81.99 MHz) with the same
6113/7680 LC and no loops; treat the figure as an estimate with that spread,
not a stable single-run result.

The growth is monotone but not linear in tile count: config bits grow with
`NTILES`, and the serial shift/config registers dominate the DFF count. The
routed Fmax falls as the input pool/output mux widen and the config-register
fanout grows. The fixed 2x2 adder's mapping is unchanged, and the default
`2x2`/`4x4` images and demos are byte-for-byte unchanged.

### Geometric versus linear sparse (measured)

The geometric mode is also measured on the same Yosys/nextpnr flow. Both columns
use the same hand-mapped ripple-carry adder and the serial runtime wrapper; the
only change is the local routing rule (linear `W=4` versus Manhattan `W=2` on
the snake grid). Mapping (`synth_ice40 -noabc -noabc9`, `PNM_SYNTH_MEM_GB=8`):

| Fabric / adder | Config bits (linear / geo) | Cells (linear / geo) | `SB_LUT4` (linear / geo) | `SB_DFF*` (linear / geo) |
| --- | --- | --- | --- | --- |
| 2x2, 2-bit | 144 / **144** | 509 / **509** | 217 / **217** | 292 / **292** |
| 4x4, 4-bit | 553 / **617** | 2297 / **2517** | 1175 / **1267** | 1122 / **1250** |
| 8x4, 8-bit | 1238 / **1238** | 6112 / **6315** | 3604 / **3807** | 2508 / **2508** |

Route on HX8K (`nextpnr-ice40` 0.11.1 + icepack, target 50 MHz, auto-placed I/O,
`--timing-allow-fail`), linear and geometric from the same run so the comparison
is not across runs:

| Fabric / adder | Linear sparse LC | Linear Fmax | Geometric LC | Geometric Fmax | Loops | Fit |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| 2x2, 2-bit | 511/7680 (6%) | 27.44 MHz | 511/7680 (6%) | 27.70 MHz | none | fits |
| 4x4, 4-bit | 2299/7680 (29%) | 6.36 MHz | **2519/7680 (32%)** | 6.39 MHz | none | fits |
| 8x4, 8-bit | 6114/7680 (79%) | 3.12 MHz | **6317/7680 (82%)** | 3.16 MHz | none | fits |

The geometric rule fits every checked grid and keeps the routing graph a DAG
(nextpnr reports **no combinational loops** on all three). It does not raise the
routed estimate: the Fmax differences are within nextpnr's placement spread. The
cost is area on the windows that need more distinct predecessors: the 4x4 local
pool grows from 15 to 17 sources (4 to 5 select bits), so its image goes from 553
to 617 bits and the serial route from 2299 to 2519 LC (+220, +10%); the 8x4 pool
stays 5-bit but the wider decode costs +203 LC (6114 to 6317, 79% to 82%, still
inside HX8K). The 2x2 window needs only 3 candidate slots, so it is cell-for-cell
identical to linear sparse. These are nextpnr routed estimates for one clock
domain, not board measurements, and nextpnr placement is not deterministic: the
linear-sparse 8x4 row in the earlier table was recorded at 6113 LC / 3.11 MHz,
so treat the last digit as run-to-run noise. The geometric images also compose
with the routing pipeline (`GEOMETRIC=1` + `PIPELINE=1`); that measured
composition is in "Geometric plus routing pipeline (measured)" below.

### Geometric plus routing pipeline (measured)

`GEOMETRIC=1` also composes with the routing pipeline: `SPARSE=1` +
`GEOMETRIC=1` + `PIPELINE=1` keeps the Manhattan-window muxes and adds one
routing register per tile output. The packed image is byte-identical to the
plain geometric image (the `cmp` steps in `fpga_fabric_geometric_pipe_demo.sh`);
the pipeline is RTL elaboration, not configuration bits. Mapping
(`synth_ice40 -noabc -noabc9`, `PNM_SYNTH_MEM_GB=8`):

| Fabric / adder | Config bits | Cells (Yosys total) | `SB_LUT4` | `SB_DFF*` |
| --- | ---: | ---: | ---: | ---: |
| 2x2, 2-bit | 144 | **513** (518 incl. 5 `$scopeinfo`) | **217** | **296** |
| 4x4, 4-bit | 617 | **2533** (2550 incl. 17 `$scopeinfo`) | **1267** | **1266** |
| 8x4, 8-bit | 1238 | **6347** (6380 incl. 33 `$scopeinfo`) | **3807** | **2540** |

Versus the geometric mapping rows, the LUT and carry counts are unchanged and
the only delta is the `NTILES` routing registers (+4/+16/+32 DFF). Route on HX8K
(`nextpnr-ice40` 0.11.1 + icepack, target 50 MHz, auto-placed I/O,
`--timing-allow-fail`):

| Fabric / adder | LC | RAM | `SB_IO` | `SB_GB` | Routed Fmax | Loops | `.bin` |
| --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| 2x2, 2-bit | 511/7680 (6%) | 0/32 | 13/206 | 4/8 | **96.14 MHz** | none | 135100 B |
| 4x4, 4-bit | **2519/7680 (32%)** | 0/32 | 19/206 | 4/8 | **76.27 MHz** | none | 135100 B |
| 8x4, 8-bit | **6317/7680 (82%)** | 0/32 | 31/206 | 4/8 | **73.02 MHz** | none | 135100 B |

All three place and route loop-free and fit HX8K. The combined mode raises the
geometric combinational estimate (27.70/6.39/3.16 MHz) to 96.14/76.27/73.02 MHz
on the same LC/IO/GB footprint, at route latency 2/4/8 with per-output depth
`s0=1..`, matching the carry chain (`s0=1, s1=2, ..., s7=8, cout=8` on 8x4).
The 2x2 figure matches the linear sparse+pipeline row (96.14 MHz); the 4x4/8x4
figures are below the sparse+pipeline rows (84.13/81.99 MHz), consistent with
the wider geometric decode, and nextpnr placement is not deterministic, so read
them as routed estimates with a run-to-run spread rather than stable values.
These are nextpnr estimates for one clock domain, not board or throughput
measurements.

### Registered-feedback sequential place-and-route

The same HX8K flow on the `REG_FEEDBACK=1` counter/FSM rows. `regfb4counter`
and `regfb4fsm` are the folded configured designs (`STATIC_CONFIG=1`); the
serial rows are the config-blind runtime fabric with the tap registers and the
serial loader. Every row is checked for zero combinational loops.

| Row | Config bits | nextpnr LC | RAM | `SB_IO` | `SB_GB` | Routed Fmax | Loops |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| configured counter (`regfb4counter`) | 612 | 12/7680 (0%) | 0/32 | 23/206 | 1/8 | **217.11 MHz** | none |
| configured mod-3 FSM (`regfb4fsm`) | 602 | 6/7680 (0%) | 0/32 | 21/206 | 1/8 | **379.94 MHz** | none |
| regfb dense shape runtime (`serial4rfb`) | 617 | 3235/7680 (42%) | 0/32 | 19/206 | 4/8 | 70.44 MHz | none |
| regfb counter runtime (`serial4rc`) | 612 | 2656/7680 (34%) | 0/32 | 10/206 | 4/8 | 72.95 MHz | none |
| regfb mod-3 FSM runtime (`serial4rf`) | 602 | 2602/7680 (33%) | 0/32 | 8/206 | 4/8 | 69.98 MHz | none |

The folded rows are tiny because the constant image collapses; the 16 tap
registers are the only live state, so their Fmax is a register-to-register
number, not a fabric estimate. The serial runtime rows are the meaningful
fabric numbers: **70.44/72.95/69.98 MHz** with 16 tap registers, versus
**6.36 MHz** for the plain combinational 4x4 serial row and **74.29 MHz** for the
routing-pipeline row. The Fmax deltas between the counter, FSM, and dense shapes
are elaboration-shape and IO-placement effects, not a property of the state
encoding.

This is the quantitative form of the mode's single sequential claim: one state
update per clock at the nextpnr routed estimate. It is not a board, power, or
throughput measurement, and the folded/configured rows are mapping proxies for
one design, not a general FSM synthesis result.

## Generator / spec

`gen_fabric_config.py` is a hand-written mapper for this fabric shape, not a
Verilog compiler. A JSON spec has:

| Field | Meaning |
| --- | --- |
| `name` | Output basename and header prefix |
| `description` | Comment text |
| `rows`, `cols` | Tile array shape; must equal the number of tiles |
| `inputs` | External input names, in pool order |
| `outputs` | External output names, in output-mux order |
| `tiles` | `ROWS*COLS` objects: `name`, four `inputs`, `lut`, optional `ff` |
| `output_select` | One source name per external output |
| `register_tiles` | Optional: `true` for every tile, a list of tile names, or `false`/absent (default) |
| `pipeline` | Optional boolean: `true` selects the `PIPELINE=1` routing-pipeline latency accounting; the packed image is unchanged |
| `routing` | Optional: `"feedforward"` (default), `"crossbar"` (experimental), or `"sparse"` (`SPARSE=1`) |
| `sparse` | Optional boolean alternative to `"routing": "sparse"` |
| `window` | Optional positive integer (default 4): number of previous tiles visible per tile input in sparse mode |
| `reg_feedback` | Optional boolean (default false): `true` selects the `REG_FEEDBACK=1` registered-feedback mode. Reuses the dense pool, permits cyclic tile graphs, ignores `SPARSE`, and supersedes `pipeline`. |

`lut` may be an integer `0..0xffff`, a hex string such as `"0x9696"`, or a
16-entry list of 0/1 values in index order 0..15. Source names may be an
external input, a tile name, `zero`, or `one`. By default the generator
enforces the fabric's feed-forward contract: tile `t` may reference only tiles
with index `< t`, so a spec must list tiles in dependency order. It rejects
unknown sources, wrong tile/output counts, duplicate names, out-of-range LUTs,
and same-or-higher-index tile references.

`--pipeline` (equivalently `"pipeline": true` in the spec) selects the
routing-pipeline latency computation. It does not add config bits: the same
`<name>.hex` and `bitstream.hex` bytes drive either `PIPELINE=0` or
`PIPELINE=1`. The header and map report both latency models, so a plain image
carries `FABRIC_PIPELINE_ROUTING=0` / `FABRIC_IMG_PIPE_LATENCY=-1` and a route
image carries the computed route latency.

`--sparse` (equivalently `"routing": "sparse"` or `"sparse": true`) selects the
local-window input routing. The generator resolves every tile input against
that tile's local pool and rejects a source outside the previous `WINDOW`
tiles. `--window N` sets the window (default 4). Sparse mode requires the
feed-forward contract; combining it with `--no-feedforward` is an error.

`--no-feedforward` selects the experimental full crossbar. In that mode the
generator instead rejects combinational cycles through unregistered tiles (a
registered output breaks the path), matching `FEEDFORWARD=0`; that mode is not
P&R-clean.

`--reg-feedback` (equivalently `"reg_feedback": true`) selects the registered
feedback sequential mode. Every tile output is a routing tap, so a tile may
reference its own or a higher-index tile and the generator accepts a cyclic
netlist in this mode. It uses the dense pool layout, rejects `--sparse`, ignores
`--window`, and supersedes `--pipeline`. Existing non-cyclic consumers are
unaffected: the same dense spec packs to the same bits whether the mode is
selected by the flag or the spec field.

Outputs for `--out DIR`:

| File | Contents |
| --- | --- |
| `<name>.vh` | Verilog `localparam` vector and the comment map. Include it **inside a module body** (it declares localparams) once per module that needs the constants. |
| `<name>.hex` | One hex word of `CONFIG_W` bits (36 hex digits for 2x2, 155 for 4x4; 139 for sparse 4x4), suitable for `$readmemh` or a parallel loader |
| `<name>.map.txt` | The comment map by itself |
| `bitstream.hex` | The same configuration as one 0/1 bit per line, LSB-first: line `i` is config bit `i`, so line 0 is shifted in first by `fpga_fabric_serial.v` |

Generate the checked-in adder images:

```sh
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder_2x2.json --out /tmp/fabric_cfg
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder4_4x4.json --out /tmp/fabric_cfg4
```

Generate the routing-pipelined headers (same packed images, additional
`FABRIC_IMG_PIPE_LATENCY` / per-output route-latency constants):

```sh
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder_2x2_pipe_route.json --out /tmp/fabric_cfg_route2
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder4_4x4_pipe_route.json --out /tmp/fabric_cfg_route4
# equivalently, on the plain specs:
#   python3 fabric/gen_fabric_config.py --pipeline \
#     --spec fabric/specs/adder_2x2.json --out /tmp/fabric_cfg_route2
```

Generate the sparse/local images (the 2x2 header is still 144 bits; the 4x4
header is 553 bits):

```sh
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder_2x2_sparse.json --out /tmp/fabric_cfg_sparse2
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder4_4x4_sparse.json --out /tmp/fabric_cfg_sparse4
# equivalently, on the plain specs:
#   python3 fabric/gen_fabric_config.py --sparse --window 4 \
#     --spec fabric/specs/adder_2x2.json --out /tmp/fabric_cfg_sparse2
```

Generate the registered-feedback sequential images (dense 4x4 pool; the counter
is 612 bits, the FSM 602 bits):

```sh
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/counter4_4x4_regfb.json --out /tmp/fabric_cfg_regfb_counter
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/fsm3_4x4_regfb.json --out /tmp/fabric_cfg_regfb_fsm
# equivalently, on a dense spec with no "reg_feedback" field:
#   python3 fabric/gen_fabric_config.py --reg-feedback \
#     --spec fabric/specs/adder4_4x4.json --out /tmp/fabric_cfg_regfb_dense
```

The checked-in adder spec is already feed-forward clean (`T0,T1` feed `T2,T3`,
all index-increasing). Its packed image is unchanged by the contract:
`144'h875963274744b1925a5a5041d1d128209696`, also under
`--no-feedforward`. The mask is wiring only, so no configuration bit moved.

## Run and verify

### Unit tests

```sh
python3 -m unittest discover -s fabric -p 'test_gen_fabric_config.py' -v
```

112 tests cover the default 2x2 widths (`CONFIG_W=144`), the 4x4 widths
(`CONFIG_W=617`), the 8x4/8x8 sparse scale widths (`CONFIG_W=1238`/`2431`),
pool order, LUT parsing, the hand-mapped tile fields, an
exhaustive Python evaluation of the packed image over all 32 input vectors (2x2)
and all 512 input vectors (4x4), bit-identical hex output, header/hex/map/
bitstream output and bitstream bit order, and validation errors (unknown source,
wrong counts, duplicate names, bad LUT). Geometric tests cover the snake
mapping for 2x2/4x4/8x4, strictly-earlier and in-window candidate sets, the
144/617/1238-bit widths and local-pool order, `--geometric` flag/spec-field
agreement, rejection of an out-of-window source and of a `WINDOW=1` carry hop
(with both tiles' coordinates), rejection without sparse routing, rejection with
registered feedback, geometric header/map fields, and exhaustive 2x2/4x4/8x4
image equivalence. Feed-forward tests cover lower-index
acceptance, same-tile and higher-index rejection, rejection even when the higher
tile is registered, and the experimental full-crossbar cycle/registered-feedback
behavior. Sparse tests cover the 144/553-bit widths, the local-pool slot order,
mapping both checked-in adder specs under `--sparse`, exhaustive equivalence for
both sparse images, the `--sparse` flag/spec-field agreement, rejection of a
source outside the window, rejection of `--no-feedforward --sparse`, sparse
header/map metadata, and sparse pipeline latency. The combined sparse+pipeline
tests check that the three `*_sparse_pipe.json` specs keep the sparse packed
image byte-for-byte, report route latency 2/4/8 with per-output
`1/2/2`, `1/2/3/4/4`, and `1..8/8`, agree with `--sparse --pipeline` on the
plain sparse specs, and emit both routing and pipe-latency header/map fields.
The combined geometric+pipeline tests check that the three
`*_geometric_pipe.json` specs keep the geometric packed image byte-for-byte,
report route latency 2/4/8 with the same per-output depths, agree with
`pipeline=True` on the plain geometric specs, and emit the geometric, sparse,
and pipe-latency header fields.

The 8-bit scale tests check the 8x4 (`CONFIG_W=1238`) and 8x8 (`CONFIG_W=2431`)
layouts, the 16 used carry-chain tiles and spare tiles, the t-1/t-2 carry
selects, zero latency, exact packed hex for both images, an exhaustive 2^17
equivalence check of the 8x4 image, a structured equivalence check of the 8x8
image (strided sweep plus all-zeros/all-ones/alternating/edge operand
patterns), the one-tile-window rejection of the two-tile carry hop, and the
scale header localparams.

The registered-output pipeline tests check that absent/`false`
`register_tiles` is bit-identical to the base image, that `true` differs from
the base image only in the `cfg[16]` bits and sets every one of them, the image
and per-output latency values for both adder sizes, the header localparams,
bitstream length, selection by tile name, rejection of unknown/duplicate/
badly-typed entries, and the registered feedback case that emits
`FABRIC_IMG_LATENCY = -1`.

The routing-pipeline tests check that the route specs produce bit-identical
`.hex`/`bitstream.hex` images to the plain specs, route latency 2 with
per-output `1/2/2` (2x2) and latency 4 with `1/2/3/4/4` (4x4), the
`pipeline` spec field and `--pipeline` flag agree, route latency adds to a
`cfg[16]` tile FF, the header/map localparams, the non-routed `-1` marker, and
rejection of a non-boolean `pipeline` field.

The registered-feedback tests check the counter/FSM widths (`CONFIG_W=612`/`602`),
the dense layout and pool indices, the four counter and two FSM truth tables,
a cycle-by-cycle Python oracle for both images (20 counter updates including
the wrap, nine FSM updates over three cycles), acceptance of a cyclic netlist
only under `reg_feedback`, rejection of `--sparse`, rejection of a non-boolean
field, `pipeline` being superseded, the `FABRIC_REG_FEEDBACK=1` /
`FABRIC_SEQ_PERIOD=1` / `FABRIC_IMG_LATENCY=-1` header fields, the 612/602-bit
bitstreams, and bit-identical dense config with and without the mode.

### Self-checking simulation

```sh
bash fpga_fabric_demo.sh
bash fpga_fabric_serial_demo.sh
bash fpga_fabric_pipe_demo.sh
bash fpga_fabric_pipe_route_demo.sh
bash fpga_fabric_sparse_demo.sh
bash fpga_fabric_sparse_pipe_demo.sh
bash fpga_fabric_scale_demo.sh
bash fpga_fabric_geometric_demo.sh
bash fpga_fabric_geometric_pipe_demo.sh
bash fpga_fabric_regfb_demo.sh
```

The first script generates the 2x2 image, compiles with `iverilog -g2005`, runs
`vvp`, and fails unless both PASS lines appear. It checks the generated image in
both a `STATIC_CONFIG=0` instance (with `cfg_load`) and a `STATIC_CONFIG=1`
instance (no load), then applies all 32 input combinations and checks
`s0,s1,cout` plus the internal `c1` tile output against an integer oracle. A
separate check exercises `lut4_ff` directly: all 16 truth-table addresses, the
registered output select and hold-before-clock behavior, and synchronous reset.

The second script generates the 2x2 and 4x4 images and their `bitstream.hex`
files, shifts each bitstream into `fpga_fabric_serial` (LSB-first, one bit per
clock), pulses `cfg_load`, and runs the exhaustive adder check: 32/32 vectors
for 2x2 and 512/512 for 4x4.

The third script generates the two `register_tiles` images, shifts each pipe
bitstream into `fpga_fabric_serial`, and runs `tb_fpga_fabric_pipe.v` over every
vector. The bench steps the clock edge by edge and checks each external output
at its generated latency; it also counts the vectors where an output is still
different before its latency edge, so a nonzero count proves the latency is
actually required rather than incidental.

The fourth script generates the two `"pipeline": true` specs, verifies their
`.hex`/`bitstream.hex` are byte-identical to the plain images, shifts each
bitstream into `fpga_fabric_serial` with `PIPELINE=1`, and runs
`tb_fpga_fabric_pipe_route.v`. The bench checks the pre-edge state, the
computed route latency, and one further edge of hold. It requires a pre-latency
difference for every output with a nonzero route latency, which fails if a
combinational bypass makes an output correct too early.

The fifth script generates the two sparse/local images, compiles
`tb_fpga_fabric_sparse_serial.v` with `SPARSE=1`, shifts each sparse bitstream
in, and runs the same exhaustive adder check: 32/32 vectors for 2x2 and 512/512
for 4x4. Its PASS lines are distinct from the default serial bench.

The sixth script is the combined measurement. It generates the three
`*_sparse_pipe.json` images, checks their `.hex`/`bitstream.hex` are
byte-identical to the sparse images, shifts each bitstream into
`fpga_fabric_serial` with `SPARSE=1` and `PIPELINE=1`, and runs
`tb_fpga_fabric_sparse_pipe_serial.v`: 32/32 (2x2, latency 2), 512/512 (4x4,
latency 4), and 131072/131072 (8x4, latency 8) vectors. Each vector is checked
at the generated per-output latency plus one hold edge, with a pre-latency
observation required for every nonzero-latency output. The 8x4 run takes about
17 s in `vvp` here.

The seventh script loads the 8-bit adder scale images and runs
`tb_fpga_fabric_adder8_serial.v`: all 131072 `(a,b,cin)` vectors for the 8x4
(1238-bit, fits HX8K) and 8x8 (2431-bit, does not fit) sparse fabric. Both are
combinational (latency 0); the 8x8 run is a simulation/mapping scale point.

The eighth script generates the three geometric images, checks each header's
`FABRIC_GEOMETRIC=1` / max-taps fields, compiles
`tb_fpga_fabric_geometric_serial.v` with `SPARSE=1`, `GEOMETRIC=1` and the
header's `WINDOW=2`, and runs the same exhaustive check: 32/32 (2x2), 512/512
(4x4), and 131072/131072 (8x4) vectors. The 8x4 geometric run takes about 10 s
in `vvp` here.

The geometric+pipeline script generates the three `*_geometric_pipe.json` images,
checks their `.hex`/`bitstream.hex` are byte-identical to the geometric images,
shifts each bitstream into `fpga_fabric_serial` with `SPARSE=1`, `GEOMETRIC=1`
and `PIPELINE=1`, and runs `tb_fpga_fabric_geometric_pipe_serial.v`: 32/32 (2x2,
latency 2), 512/512 (4x4, latency 4), and 131072/131072 (8x4, latency 8) vectors,
with a pre-latency observation required for every nonzero-latency output. The
8x4 run takes about 16 s in `vvp` here.

The ninth script generates the registered-feedback counter/FSM images, shifts
each bitstream into `fpga_fabric_serial` with `REG_FEEDBACK=1`, and runs
`tb_fpga_fabric_regfb_serial.v`. It checks the post-reset all-zero state and then
one state per clock: 20 counter updates (including the wrap through zero) and
nine FSM updates (three full cycles). The bench fails on a mismatch, a
stall/lockup (two equal consecutive states), or a timeout. The PASS lines are
distinct from every combinational/pipeline bench.

Measured PASS lines in this checkout:

```text
*** LUT4 + FF TILE TEST PASSED (16/16 addresses, FF select, reset, 22 checks) ***
*** LUT-LEVEL FPGA FABRIC ADDER TEST PASSED (2x2, 32/32 vectors, 448 checks, config=144 bits) ***
*** SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, 96 checks, config=144 bits, LSB-first) ***
*** SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, 2560 checks, config=617 bits, LSB-first) ***
*** SERIAL BITSTREAM 2x2 PIPELINED ADDER TEST PASSED (32/32 vectors, max-latency=2, proofs=23, 128 checks, config=144 bits, LSB-first) ***
*** SERIAL BITSTREAM 4x4 PIPELINED ADDER TEST PASSED (512/512 vectors, max-latency=4, proofs=797, 5632 checks, config=617 bits, LSB-first) ***
*** SERIAL BITSTREAM 2x2 ROUTING-PIPELINED ADDER TEST PASSED (32/32 vectors, max-latency=2, proofs=58, 224 checks, config=144 bits, LSB-first) ***
*** SERIAL BITSTREAM 4x4 ROUTING-PIPELINED ADDER TEST PASSED (512/512 vectors, max-latency=4, proofs=1446, 8192 checks, config=617 bits, LSB-first) ***
*** SPARSE SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, 96 checks, config=144 bits, window=4, LSB-first) ***
*** SPARSE SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, 2560 checks, config=553 bits, window=4, LSB-first) ***
*** SPARSE ROUTING-PIPELINED SERIAL 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, max-latency=2, proofs=58, 224 checks, config=144 bits, window=4, LSB-first) ***
*** SPARSE ROUTING-PIPELINED SERIAL 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, max-latency=4, proofs=1446, 8192 checks, config=553 bits, window=4, LSB-first) ***
*** SPARSE ROUTING-PIPELINED SERIAL 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, max-latency=8, proofs=430750, 6029312 checks, config=1238 bits, window=4, LSB-first) ***
*** SPARSE SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, 1179648 checks, config=1238 bits, window=4, latency=0, sim-cycles=27456, LSB-first) ***
*** SPARSE SERIAL BITSTREAM 8x8 8-BIT ADDER TEST PASSED (131072/131072 vectors, 1179648 checks, config=2431 bits, window=4, latency=0, sim-cycles=28649, LSB-first) ***
*** GEOMETRIC SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, 96 checks, config=144 bits, window=2, max-taps=3, LSB-first) ***
*** GEOMETRIC SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, 2560 checks, config=617 bits, window=2, max-taps=6, LSB-first) ***
*** GEOMETRIC SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, 1179648 checks, config=1238 bits, window=2, max-taps=6, LSB-first) ***
*** GEOMETRIC ROUTING-PIPELINED SERIAL 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, 224 checks, config=144 bits, window=2, max-taps=3, max-latency=2, proofs=58, LSB-first) ***
*** GEOMETRIC ROUTING-PIPELINED SERIAL 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, 8192 checks, config=617 bits, window=2, max-taps=6, max-latency=4, proofs=1446, LSB-first) ***
*** GEOMETRIC ROUTING-PIPELINED SERIAL 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, 6029312 checks, config=1238 bits, window=2, max-taps=6, max-latency=8, proofs=430750, LSB-first) ***
*** REGISTERED-FEEDBACK 4x4 4-BIT COUNTER TEST PASSED (20 updates, 21 checks, config=612 bits, LSB-first) ***
*** REGISTERED-FEEDBACK 4x4 MOD-3 FSM TEST PASSED (9 updates, 10 checks, config=602 bits, LSB-first) ***
```

`448` = 32 vectors × 7 checked bits × 2 fabric instances (runtime-load and
fixed config). The `22` LUT checks are 16 combinational addresses plus six
registered/reset checks. The serial `96` = 32 × 3 output bits, and `2560` =
512 × 5 output bits; each serial run checks only the external outputs. The
registered-output pipelined `128` = 32 × 4 (2 checks for `s0` plus one for `s1`
and `cout`), and `5632` = 512 × 11 (4+3+2+1+1 output-edge checks). For the
routing pipeline, `224` = 32 × 7 checks-per-vector and `8192` = 512 × 16,
where an output with latency `L` is checked at edges `L..L+1` (plus the
pre-edge proof at earlier edges). The combined sparse+pipeline counts are the
same for 2x2/4x4 because the sparse window routes the same carry edges; for the
8x4 image, `6029312` = 131072 × 46, the sum of `L+2-L_o` validation edges over
`L_o = 1..8,8` with `L = 8`.

The exact compile command for the serial bench:

```sh
GEN=/tmp/fabric_cfg
python3 fabric/gen_fabric_config.py \
  --spec fabric/specs/adder_2x2.json --out "$GEN"
iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_fpga_fabric_serial.out \
  fabric/tb_fpga_fabric_serial.v fabric/fpga_fabric_serial.v \
  fabric/fpga_fabric.v fabric/lut4_ff.v
vvp /tmp/tb_fpga_fabric_serial.out +bitstream="$GEN/bitstream.hex"
```

For the 4x4 image add `-DADDER4 -P tb_fpga_fabric_serial.BITS=4` and point
`--out`/`+bitstream` at the `adder4_4x4` output.

### iCE40 mapping (resource proxy)

```sh
PNM_SYNTH_MEM_GB=8 bash fabric/synth_fabric.sh
```

The script generates the image, then runs Yosys 0.51
`synth_ice40 -noabc -noabc9` on the wrappers and prints the final statistics.
In this environment Yosys is not on `PATH`; the exact invocation used for the
numbers below was:

```sh
YOSYS=/nix/store/59yj1qzai8ks4kl9xc79g5rwg0bdsl3z-yosys-0.51/bin/yosys
env -u LD_LIBRARY_PATH PNM_SYNTH_MEM_GB=8 YOSYS="$YOSYS" \
  bash fabric/synth_fabric.sh
```

The script caps address space with `prlimit` when available, else `ulimit -v`
(the `prlimit` binary is absent in this checkout, so the measured runs used
`ulimit -v 8388608`). The table below covers the configured/runtime/serial rows;
the 8x4/8x8 sparse scale rows and the sparse+pipeline rows are listed in the two
tables above.

| Variant | Hardware cells (Yosys total) | `SB_LUT4` | `SB_DFF*` | `SB_CARRY` | `SB_RAM40_4K` |
| --- | ---: | ---: | ---: | ---: | ---: |
| configured adder, `STATIC_CONFIG=1` | **10** (15 incl. 5 `$scopeinfo`) | **10** | 0 | 0 | 0 |
| configured pipelined adder 2x2, latency 2 | **14** (19 incl. 5 `$scopeinfo`) | **10** | **4** | 0 | 0 |
| configured pipelined adder 4x4, latency 4 | **28** (45 incl. 17 `$scopeinfo`) | **20** | **8** | 0 | 0 |
| 2x2 runtime fabric, `STATIC_CONFIG=0`, `FEEDFORWARD=1` | **364** (369 incl. 5 `$scopeinfo`) | **216** | **148** | 0 | 0 |
| 2x2 experimental full crossbar, `FEEDFORWARD=0` | **384** (389 incl. 5 `$scopeinfo`) | **236** | **148** | 0 | 0 |
| 2x2 serial runtime, 144-bit shift register | **509** (514 incl. 5 `$scopeinfo`) | **217** | **292** | 0 | 0 |
| 4x4 serial runtime, 617-bit shift register | **2769** (2786 incl. 17 `$scopeinfo`) | **1519** | **1250** | 0 | 0 |
| 2x2 serial runtime, pipelined image | **509** (514 incl. 5 `$scopeinfo`) | **217** | **292** | 0 | 0 |
| 4x4 serial runtime, pipelined image | **2769** (2786 incl. 17 `$scopeinfo`) | **1519** | **1250** | 0 | 0 |
| 2x2 serial runtime, routing-pipelined (`PIPELINE=1`) | **513** (518 incl. 5 `$scopeinfo`) | **217** | **296** | 0 | 0 |
| 4x4 serial runtime, routing-pipelined (`PIPELINE=1`) | **2785** (2802 incl. 17 `$scopeinfo`) | **1519** | **1266** | 0 | 0 |
| 2x2 serial runtime, sparse/local (`SPARSE=1`, `WINDOW=4`) | **509** (514 incl. 5 `$scopeinfo`) | **217** | **292** | 0 | 0 |
| 4x4 serial runtime, sparse/local (`SPARSE=1`, `WINDOW=4`) | **2297** (2314 incl. 17 `$scopeinfo`) | **1175** | **1122** | 0 | 0 |
| configured regfb 4x4 counter, `STATIC_CONFIG=1`, `REG_FEEDBACK=1` | **10** (27 incl. 17 `$scopeinfo`) | **6** | **4** | 0 | 0 |
| configured regfb 4x4 mod-3 FSM, `STATIC_CONFIG=1`, `REG_FEEDBACK=1` | **4** (21 incl. 17 `$scopeinfo`) | **2** | **2** | 0 | 0 |
| 4x4 serial runtime, regfb dense shape, 617-bit | **3249** (3266 incl. 17 `$scopeinfo`) | **1983** | **1266** | 0 | 0 |
| 4x4 serial runtime, regfb counter, 612-bit | **2670** (2687 incl. 17 `$scopeinfo`) | **1414** | **1256** | 0 | 0 |
| 4x4 serial runtime, regfb mod-3 FSM, 602-bit | **2616** (2633 incl. 17 `$scopeinfo`) | **1380** | **1236** | 0 | 0 |

The configured pipelined rows are the constant-folded images with `cfg[16]=1`:
the 2x2 image keeps 4 `SB_DFFSR` tile registers (10 `SB_LUT4`), and the 4x4 image
keeps 8 tile registers for the 8 used tiles (20 `SB_LUT4`; the 8 spare tiles and
their registers fold away). The two "pipelined image" serial rows are the same
`fpga_fabric_serial` RTL as the plain serial rows, so they are cell-for-cell
identical: the wrapper is config-blind and always instantiates the tile
registers. That is the mapping half of the measured result below.

The routing-pipelined serial rows keep the same configuration image and add one
routing register per tile output: 513 vs 509 cells (+4 `SB_DFFSR`) for 2x2, and
2785 vs 2769 cells (+16 `SB_DFFSR`) for 4x4. `SB_LUT4`, `SB_CARRY`, and
`SB_RAM40_4K` are unchanged; the entire mapping delta is the pipeline flops.

The sparse/local rows expose the width effect. The 2x2 sparse row is
cell-for-cell identical to the 2x2 plain serial row (509 cells, 217 `SB_LUT4`,
292 DFF): both input-select fields are 4 bits, so the mux count does not shrink.
The 4x4 sparse row is **2297 cells / 1175 `SB_LUT4` / 1122 DFF** versus
**2769 / 1519 / 1250** for the plain 4x4 serial row: the 4-bit local input
selects replace the 5-bit full-pool selects, and the shift register shrinks from
617 to 553 bits. `SB_CARRY` and `SB_RAM40_4K` stay 0. This is a pre-place-and-
route mapping proxy, not a timing or power result.

The registered-feedback rows split into the folded sequential design and the
config-blind runtime fabric. The configured counter folds to **10 cells / 6
`SB_LUT4` / 4 `SB_DFFSR`**: the four state bits (the tap registers) survive and
the 612-bit config constant-folds away. The configured FSM folds to **4 cells /
2 `SB_LUT4` / 2 `SB_DFFSR`** for the same reason. The serial runtime rows keep
the whole programmable fabric plus the loader: the 617-bit dense shape is
**3249 cells / 1983 `SB_LUT4` / 1266 DFF** versus **2769 / 1519 / 1250** for the
plain 4x4 serial row (the extra LUTs are the tap-registered tile-output pool
slots; there are 16 tap `SB_DFFSR` on top of the config registers). The 612-bit
counter and 602-bit FSM shapes are smaller only because they have fewer external
inputs and outputs: **2670 / 1414 / 1256** and **2616 / 1380 / 1236**.

The runtime fabric row's 148 DFFs are 144 `SB_DFFESR` config-register bits plus
4 `SB_DFFSR` LUT output registers. The 216 LUT4s are the live feed-forward
muxes, config decode, LUT truth-table logic, and output muxes. Clearing the
same/higher-index tile-output inputs removes 20 `SB_LUT4` (and 20 cells) versus
the experimental full crossbar. The configured row is the constant-folded
mapped design, not the cost of a programmable fabric.

The serial rows add the shift register to the same fabric. The 2x2 serial row
is +145 cells / +144 DFF over the parallel 2x2 runtime row: the wrapper adds a
144-bit shift register in front of the existing 144-bit config register, and
the 4 LUT output registers are unchanged. The 4x4 serial row is 2769 hardware
cells, 1519 `SB_LUT4`, and 1250 DFF: 1234 `SB_DFFESR` (a 617-bit shift register
plus the fabric's 617-bit config register) plus 16 `SB_DFFSR` LUT output
registers, and the 4x4 feed-forward mux decode for 16 tiles. Both serial rows
have 0 `SB_CARRY` and 0 `SB_RAM40_4K`.

The configured row is 10 `SB_LUT4` rather than the ideal four because the
no-ABC flow lowers the LUT truth tables to gates before LUT mapping: each of the
two XOR3 tiles is implemented as four `SB_LUT4`, and each majority tile as one.
That is a pre-ABC proxy and an upper-bound-style count, not an optimal result.
ABC/ABC9 is unavailable in this environment, matching the repository's other
mapping numbers.

### iCE40 place-and-route

`pnr_fabric.sh` routes the default runtime fabric (`STATIC_CONFIG=0`,
`FEEDFORWARD=1`), the fixed mapped adder (`STATIC_CONFIG=1`), the two fixed
pipelined images (`fpga_fabric_pipe_top`), and the serial-config wrappers
(`fpga_fabric_serial`, 2x2 and 4x4, with the plain, pipelined, routing-pipelined,
sparse/local, and sparse+pipeline images) on HX8K with nextpnr-ice40 0.11.1 +
icepack, under an 8 GiB address-space cap. The 8x4/8x8 scale rows and the combined
8x4 row are in the fit table above:

```sh
PNM_SYNTH_MEM_GB=8 bash fabric/pnr_fabric.sh
```

In this checkout Yosys/nextpnr/icepack are not on `PATH`; the measured run used
the store paths explicitly:

```sh
YOSYS=/nix/store/59yj1qzai8ks4kl9xc79g5rwg0bdsl3z-yosys-0.51/bin/yosys
NEXTPNR=/nix/store/c7lj5z0xzdqysp080dw7476rxfsp6gbw-nextpnr-0.11.1/bin/nextpnr-ice40
ICEPACK=/nix/store/c0pvp4vfw2bf8np1dhawxmn7zvhdyqm7-icestorm-0-unstable-2025-06-03/bin/icepack
PNM_SYNTH_MEM_GB=8 YOSYS="$YOSYS" NEXTPNR="$NEXTPNR" ICEPACK="$ICEPACK" \
  bash fabric/pnr_fabric.sh
```

The same script reproduces the experimental full-crossbar failure:

```sh
PNM_SYNTH_MEM_GB=8 PNM_PNR_FULL_CROSSBAR=1 \
  YOSYS="$YOSYS" NEXTPNR="$NEXTPNR" ICEPACK="$ICEPACK" \
  bash fabric/pnr_fabric.sh
```

Measured HX8K results (target 50 MHz, auto-placed I/O, `--timing-allow-fail`):

| Variant | nextpnr LC | RAM | `SB_IO` | `SB_GB` | Routed Fmax | Combinational loops | `.bin` |
| --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |
| configured adder, `STATIC_CONFIG=1` | 12/7680 (0%) | 0/32 | 14/206 (6%) | 0/8 (0%) | none (no interior timing paths) | none | 135100 B |
| configured pipelined adder 2x2, latency 2 | 12/7680 (0%) | 0/32 | 14/206 (6%) | 1/8 (12%) | **655.31 MHz** | none | 135100 B |
| configured pipelined adder 4x4, latency 4 | 22/7680 (0%) | 0/32 | 32/206 (15%) | 1/8 (12%) | **345.07 MHz** | none | 135100 B |
| runtime, `STATIC_CONFIG=0`, `FEEDFORWARD=1` | **366/7680 (4%)** | 0/32 | 159/206 (77%) | 3/8 (37%) | **26.66 MHz** | **none** | 135100 B |
| experimental, `FEEDFORWARD=0` | 386/7680 (5%) | 0/32 | 159/206 (77%) | 3/8 (37%) | none | **yes; PnR failed** | not packed |
| serial 2x2, 144-bit shift register | 511/7680 (6%) | 0/32 | 13/206 (6%) | 4/8 (50%) | **27.91 MHz** | none | 135100 B |
| **serial 4x4, 617-bit shift register** | **2771/7680 (36%)** | 0/32 | 19/206 (9%) | 4/8 (50%) | **6.36 MHz** | **none** | 135100 B |
| serial 2x2, pipelined image | 511/7680 (6%) | 0/32 | 13/206 (6%) | 4/8 (50%) | **27.91 MHz** | none | 135100 B |
| serial 4x4, pipelined image | 2771/7680 (36%) | 0/32 | 19/206 (9%) | 4/8 (50%) | **6.36 MHz** | none | 135100 B |
| **serial 2x2, routing-pipelined (`PIPELINE=1`)** | 511/7680 (6%) | 0/32 | 13/206 (6%) | 4/8 (50%) | **95.62 MHz** | none | 135100 B |
| **serial 4x4, routing-pipelined (`PIPELINE=1`)** | 2771/7680 (36%) | 0/32 | 19/206 (9%) | 4/8 (50%) | **78.06 MHz** | none | 135100 B |
| serial 2x2, sparse/local (`SPARSE=1`, `WINDOW=4`) | 511/7680 (6%) | 0/32 | 13/206 (6%) | 4/8 (50%) | 26.89 MHz | none | 135100 B |
| **serial 4x4, sparse/local (`SPARSE=1`, `WINDOW=4`)** | **2299/7680 (29%)** | 0/32 | 19/206 (9%) | 4/8 (50%) | 6.32 MHz | **none** | 135100 B |
| serial 2x2, sparse+pipeline (`SPARSE=1`, `PIPELINE=1`) | 511/7680 (6%) | 0/32 | 13/206 (6%) | 4/8 (50%) | **96.14 MHz** | none | 135100 B |
| **serial 4x4, sparse+pipeline (`SPARSE=1`, `PIPELINE=1`)** | **2299/7680 (29%)** | 0/32 | 19/206 (9%) | 4/8 (50%) | **84.13 MHz** | **none** | 135100 B |

The runtime fabric now completes nextpnr timing analysis and reports an Fmax
instead of `ERROR: Timing analysis failed due to combinational loops.` The
26.66 MHz is nextpnr's routed estimate for one clock domain; it misses the
50 MHz target and is not a board measurement. The fixed adder remains
combinational with no interior timing paths, so it still has no Fmax. The
experimental full crossbar still fails timing analysis with loops, which is
the expected consequence of removing the feed-forward mask. The 135100-byte
`.bin` is the fixed packed HX8K image size, not a design-size metric.

The serial 4x4 row is the scale-up point. It routes without combinational loops
at 2771/7680 LC (36%) using only 19 `SB_IO` pins (clk, rst, three config pins,
9 inputs, 5 outputs), but its routed Fmax is 6.36 MHz, well below the 50 MHz
target. The 2x2 serial row reaches 27.91 MHz. These are nextpnr routed
estimates, not board measurements. A parallel 4x4 configuration bus would need
617 `cfg_in` pins plus the 19 signal pins, far beyond HX8K's 206 I/O; that is
why the 4x4 runtime point uses the serial shift-register wrapper. The design is
combinational (0 `SB_CARRY`, 0 `SB_RAM40_4K`, no block RAM), so the route only
exercises the LUT/config path.

The routing-pipelined serial rows use the same LC/IO/GB footprint and the same
packed image as their plain counterparts, but elaborate `PIPELINE=1` (one
register per tile output). The routed estimate rises from **27.91 to
95.62 MHz** for 2x2 and from **6.36 to 78.06 MHz** for 4x4. The 2x2 path is
limited by a pipe register → pool mux → tile LUT → next register stage
(`4.42 ns` logic, `6.03 ns` routing in the nextpnr report); the 4x4 path is the
same single-tile stage with a wider 32-slot pool (`12.81 ns`). This is the
intended trade: one cycle per tile hop, not a free speedup. Both are nextpnr
routed estimates for one clock domain, not board measurements.

The sparse/local 4x4 row drops from **2771 to 2299 LC** (36% to 29%) and from
2786 to 2314 mapped cells, but it does not raise the routed estimate: **6.32
MHz** versus 6.36 MHz for the plain 4x4 serial row, essentially unchanged. The
2x2 sparse row is the same 511/7680 LC as the plain 2x2 serial row (both use
4-bit input selects) and routes at 26.89 MHz versus 27.91 MHz. The small Fmax
differences are nextpnr placement/routing variation, not a claim that sparse is
faster. The measured sparse result is area reduction at 4x4, not a frequency
gain.

The sparse+pipeline rows keep the sparse LC/IO/GB footprint and the same packed
image, and add only one routing register per tile output. That lifts the routed
estimate from 26.89 to **96.14 MHz** (2x2) and from 6.32 to **84.13 MHz** (4x4);
the 8x4 row goes from 3.11 to **81.99 MHz** and is in the fit table above. The
price is route latency 2/4/8 clock edges, one per tile hop. These are nextpnr
routed estimates for one clock domain, not board or throughput measurements.

### Pipelined-image tradeoff (measured)

Setting `cfg[16]=1` costs two clock edges (2x2) or four (4x4) of
input-to-output latency and costs nothing in the runtime wrapper: the serial
pipelined-image routes are identical to the plain ones, 511/7680 LC and
27.91 MHz for 2x2, 2771/7680 LC and 6.36 MHz for 4x4. **The routed Fmax of the
runtime fabric does not improve.** The wrapper always instantiates the tile
registers, `cfg[16]` only selects them at runtime, and nextpnr therefore still
sees both the combinational and the registered tile path. Changing the image
cannot change that netlist. Concretely, `lut4_ff` keeps the combinational bypass
`cfg[16] ? ff_q : lut_o`; because `cfg[16]` is runtime configuration in the
serial wrapper, the LUT-output path remains a static timing path even when the
image sets every `cfg[16]=1`. That is why the previous `cfg[16]` attempt did not
raise routed Fmax.

The registers become real timing endpoints only when the image is constant
folded. `fpga_fabric_pipe_top` (`STATIC_CONFIG=1`) routes the folded pipeline at
12/7680 LC and **655.31 MHz** for 2x2, and 22/7680 LC and **345.07 MHz** for 4x4.
Those are much smaller designs than the runtime serial fabric (14 and 28
hardware cells versus 509 and 2769), and the non-pipelined fixed adder is purely
combinational, so nextpnr reports no clocked Fmax for it at all. The folded
pipeline is therefore a different design point, not a like-for-like speedup of
the runtime fabric. All Fmax values are nextpnr routed estimates for one clock
domain; no board, oscillator, power, or throughput was measured.

The true routing pipeline is the like-for-like comparison. It keeps the same
runtime serial wrapper, same LC/IO/GB utilization, and same packed image, and
adds only the 4/16 routing flops. The routed estimate improves from 27.91 to
95.62 MHz (2x2) and from 6.36 to 78.06 MHz (4x4). The price is latency: 2 and 4
clock edges for the adders, with one cycle per tile hop. This is still a
nextpnr estimate; it does not claim a board frequency or a throughput gain.

### Sparse + routing pipeline (`SPARSE=1`, `PIPELINE=1`)

The two modes compose directly. The sparse local pool taps `route_tile_out`,
which is `pipe_q` when `PIPELINE=1`, so a downstream tile sees the previous
`WINDOW` tile outputs only through the routing registers. The per-tile input
muxes stay local, `CONFIG_W` stays the sparse width, and the packed image is
unchanged: the three `*_sparse_pipe.json` specs produce `.hex` and
`bitstream.hex` files byte-identical to their `*_sparse.json` counterparts.

Latency is still one clock edge per tile hop, measured from applying external
inputs to a valid external output:

```text
level(t)   = ff(t) + 1 + max(level(source tile), default 0)   # SPARSE=1, PIPELINE=1
latency(o) = level(source tile selected by output o)
image      = max over selected outputs
```

| Fabric / adder | Sparse combinational latency | Sparse+pipeline latency | Per-output route latency |
| --- | ---: | ---: | --- |
| 2x2, 2-bit | 0 | **2** | `s0=1, s1=2, cout=2` |
| 4x4, 4-bit | 0 | **4** | `s0=1, s1=2, s2=3, s3=4, cout=4` |
| 8x4, 8-bit | 0 | **8** | `s0=1, ..., s7=8, cout=8` |

The 8x4 latency is the carry-chain depth: the two-LUT-per-bit adder places 16
used tiles along the carry chain, so the deepest sum/cout path crosses eight
tile hops. Spare tiles are still registered in the routing pipeline but do not
feed any output, so they do not extend the input-to-output latency.

`tb_fpga_fabric_sparse_pipe_serial.v` loads each sparse image into
`fpga_fabric_serial` with `SPARSE=1` and `PIPELINE=1`, then for every vector
checks the pre-edge state, steps to the generated per-output latency, and checks
one further hold edge. It requires at least one pre-latency difference for every
output with nonzero latency, so a sparse local window that bypassed the routing
registers would fail the run. The PASS lines are in "Measured PASS lines" above,
and the per-run check/proof counts are in the measured summary below.

## Measured summary

The committed, machine-generated snapshot of these rows is in
[`../docs/results.md`](../docs/results.md).

| Check | Result |
| --- | --- |
| Generator unit tests | 112/112 `unittest` pass |
| Adder self-check (2x2, parallel) | 32/32 vectors, 448 checks, PASS (runtime-load + fixed-config) |
| LUT4+FF self-check | 16/16 addresses + FF select + reset, 22 checks, PASS |
| Serial 2x2 self-check | 32/32 vectors, 96 checks, PASS (144-bit LSB-first bitstream + `cfg_load`) |
| Serial 4x4 self-check | 512/512 vectors, 2560 checks, PASS (617-bit LSB-first bitstream + `cfg_load`) |
| Pipelined 2x2 self-check | 32/32 vectors, 128 checks, latency 2 (per-output 1/2/2), 23 latency proofs, PASS |
| Pipelined 4x4 self-check | 512/512 vectors, 5632 checks, latency 4 (per-output 1/2/3/4/4), 797 latency proofs, PASS |
| Routing-pipelined 2x2 self-check | 32/32 vectors, 224 checks, route latency 2 (per-output 1/2/2), 58 pre-latency proofs, PASS |
| Routing-pipelined 4x4 self-check | 512/512 vectors, 8192 checks, route latency 4 (per-output 1/2/3/4/4), 1446 pre-latency proofs, PASS |
| Sparse 2x2 self-check | 32/32 vectors, 96 checks, 144-bit LSB-first sparse bitstream + `cfg_load`, PASS |
| Sparse 4x4 self-check | 512/512 vectors, 2560 checks, 553-bit LSB-first sparse bitstream + `cfg_load`, PASS |
| Sparse 8x4 8-bit self-check | **131072/131072** vectors, 1,179,648 checks, 1238-bit LSB-first sparse bitstream + `cfg_load`, latency 0, PASS |
| Sparse 8x8 8-bit self-check | **131072/131072** vectors, 1,179,648 checks, 2431-bit LSB-first sparse bitstream + `cfg_load`, latency 0, PASS |
| Sparse+pipeline 2x2 self-check | 32/32 vectors, 224 checks, route latency 2 (per-output 1/2/2), 58 pre-latency proofs, PASS |
| Sparse+pipeline 4x4 self-check | 512/512 vectors, 8192 checks, route latency 4 (per-output 1/2/3/4/4), 1446 pre-latency proofs, PASS |
| Sparse+pipeline 8x4 8-bit self-check | **131072/131072** vectors, 6,029,312 checks, route latency 8 (per-output 1..8/8), 430750 pre-latency proofs, PASS |
| Geometric 2x2 self-check | 32/32 vectors, 96 checks, 144-bit LSB-first geometric bitstream (3 candidate slots) + `cfg_load`, PASS |
| Geometric 4x4 self-check | 512/512 vectors, 2560 checks, 617-bit LSB-first geometric bitstream (6 candidate slots) + `cfg_load`, PASS |
| Geometric 8x4 8-bit self-check | **131072/131072** vectors, 1,179,648 checks, 1238-bit LSB-first geometric bitstream (6 candidate slots) + `cfg_load`, latency 0, PASS |
| Geometric+pipeline 2x2 self-check | 32/32 vectors, 224 checks, route latency 2 (per-output 1/2/2), 58 pre-latency proofs, PASS |
| Geometric+pipeline 4x4 self-check | 512/512 vectors, 8192 checks, route latency 4 (per-output 1/2/3/4/4), 1446 pre-latency proofs, PASS |
| Geometric+pipeline 8x4 8-bit self-check | **131072/131072** vectors, 6,029,312 checks, route latency 8 (per-output 1..8/8), 430750 pre-latency proofs, PASS |
| Registered-feedback counter self-check | 20 updates (21 states incl. post-reset), 612-bit LSB-first bitstream, one update per clock, stall/timeout checked, PASS |
| Registered-feedback mod-3 FSM self-check | 9 updates (10 states incl. post-reset), 602-bit LSB-first bitstream, three full cycles, stall/timeout checked, PASS |
| Configuration | 2x2: 144 bits, 4 tiles, 11-source pool, 5 reserved select codes; 4x4: 617 bits, 16 tiles, 27-source pool, 5 reserved select codes; sparse 2x2: 144 bits, 11-source local pool; sparse 4x4: 553 bits, 15-source local pool; sparse 8x4: 1238 bits, 32 tiles, 23-source local pool; sparse 8x8: 2431 bits, 64 tiles; geometric 2x2: 144 bits, 10-source pool (3 candidates); geometric 4x4: 617 bits, 17-source pool (6 candidates); geometric 8x4: 1238 bits, 25-source pool (6 candidates); geometric+pipeline reuses the geometric images (144/617/1238 bits); regfb counter: 612 bits, regfb FSM: 602 bits (dense pool) |
| Configured adder mapping | 10 `SB_LUT4`, 0 DFF, 0 CARRY, 0 BRAM (15 cells incl. scopeinfo) |
| Configured pipelined 2x2 mapping | 10 `SB_LUT4`, 4 DFF, 0 CARRY, 0 BRAM (19 cells incl. 5 scopeinfo) |
| Configured pipelined 4x4 mapping | 20 `SB_LUT4`, 8 DFF, 0 CARRY, 0 BRAM (45 cells incl. 17 scopeinfo) |
| 2x2 runtime fabric mapping (`FEEDFORWARD=1`) | 216 `SB_LUT4`, 148 DFF, 0 CARRY, 0 BRAM (369 cells incl. scopeinfo) |
| 2x2 experimental full crossbar mapping (`FEEDFORWARD=0`) | 236 `SB_LUT4`, 148 DFF, 0 CARRY, 0 BRAM (389 cells incl. scopeinfo) |
| 2x2 serial runtime mapping | 217 `SB_LUT4`, 292 DFF, 0 CARRY, 0 BRAM (514 cells incl. scopeinfo) |
| 4x4 serial runtime mapping | 1519 `SB_LUT4`, 1250 DFF, 0 CARRY, 0 BRAM (2786 cells incl. 17 scopeinfo) |
| Serial pipelined-image mapping (2x2/4x4) | Identical to the plain serial rows (config-blind wrapper) |
| 2x2 routing-pipelined serial mapping | 217 `SB_LUT4`, 296 DFF, 0 CARRY, 0 BRAM (518 cells incl. scopeinfo) |
| 4x4 routing-pipelined serial mapping | 1519 `SB_LUT4`, 1266 DFF, 0 CARRY, 0 BRAM (2802 cells incl. 17 scopeinfo) |
| 2x2 sparse/local serial mapping | 217 `SB_LUT4`, 292 DFF, 0 CARRY, 0 BRAM (514 cells incl. scopeinfo) |
| 4x4 sparse/local serial mapping | 1175 `SB_LUT4`, 1122 DFF, 0 CARRY, 0 BRAM (2314 cells incl. 17 scopeinfo) |
| 8x4 sparse/local serial mapping | 3604 `SB_LUT4`, 2508 DFF, 0 CARRY, 0 BRAM (6145 cells incl. 33 scopeinfo) |
| 8x8 sparse/local serial mapping | 7091 `SB_LUT4`, 4926 DFF, 0 CARRY, 0 BRAM (12082 cells incl. 65 scopeinfo) |
| 2x2 sparse+pipeline serial mapping | 217 `SB_LUT4`, 296 DFF, 0 CARRY, 0 BRAM (518 cells incl. scopeinfo) |
| 4x4 sparse+pipeline serial mapping | 1175 `SB_LUT4`, 1138 DFF, 0 CARRY, 0 BRAM (2330 cells incl. 17 scopeinfo) |
| 8x4 sparse+pipeline serial mapping | 3603 `SB_LUT4`, 2540 DFF, 0 CARRY, 0 BRAM (6176 cells incl. 33 scopeinfo) |
| 2x2 geometric serial mapping | 217 `SB_LUT4`, 292 DFF, 0 CARRY, 0 BRAM (514 cells incl. scopeinfo) |
| 4x4 geometric serial mapping | 1267 `SB_LUT4`, 1250 DFF, 0 CARRY, 0 BRAM (2534 cells incl. 17 scopeinfo) |
| 8x4 geometric serial mapping | 3807 `SB_LUT4`, 2508 DFF, 0 CARRY, 0 BRAM (6348 cells incl. 33 scopeinfo) |
| 2x2 geometric+pipeline serial mapping | 217 `SB_LUT4`, 296 DFF, 0 CARRY, 0 BRAM (518 cells incl. 5 scopeinfo) |
| 4x4 geometric+pipeline serial mapping | 1267 `SB_LUT4`, 1266 DFF, 0 CARRY, 0 BRAM (2550 cells incl. 17 scopeinfo) |
| 8x4 geometric+pipeline serial mapping | 3807 `SB_LUT4`, 2540 DFF, 0 CARRY, 0 BRAM (6380 cells incl. 33 scopeinfo) |
| Configured regfb 4x4 counter mapping | 6 `SB_LUT4`, 4 DFF, 0 CARRY, 0 BRAM (27 cells incl. 17 scopeinfo) |
| Configured regfb 4x4 FSM mapping | 2 `SB_LUT4`, 2 DFF, 0 CARRY, 0 BRAM (21 cells incl. 17 scopeinfo) |
| 4x4 regfb dense-shape serial mapping | 1983 `SB_LUT4`, 1266 DFF, 0 CARRY, 0 BRAM (3266 cells incl. 17 scopeinfo) |
| 4x4 regfb counter serial mapping | 1414 `SB_LUT4`, 1256 DFF, 0 CARRY, 0 BRAM (2687 cells incl. 17 scopeinfo) |
| 4x4 regfb FSM serial mapping | 1380 `SB_LUT4`, 1236 DFF, 0 CARRY, 0 BRAM (2633 cells incl. 17 scopeinfo) |
| Configured adder PnR (HX8K) | 12/7680 LC, 14/206 IO, no Fmax (combinational), no loops |
| Configured pipelined 2x2 PnR (HX8K) | 12/7680 LC, 14/206 IO, 1/8 GB, **655.31 MHz**, no loops |
| Configured pipelined 4x4 PnR (HX8K) | 22/7680 LC, 32/206 IO, 1/8 GB, **345.07 MHz**, no loops |
| 2x2 runtime PnR (`FEEDFORWARD=1`) | 366/7680 LC, 159/206 IO, 3/8 GB, **26.66 MHz routed Fmax**, no combinational loops |
| 2x2 experimental full-crossbar PnR (`FEEDFORWARD=0`) | 386/7680 LC, 159/206 IO, 3/8 GB, no Fmax; combinational loops, PnR failed |
| 2x2 serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, **27.91 MHz routed Fmax**, no loops |
| 4x4 serial PnR | 2771/7680 LC, 19/206 IO, 4/8 GB, **6.36 MHz routed Fmax**, no loops |
| Serial pipelined-image PnR (2x2/4x4) | 511/7680 and 2771/7680 LC, **27.91** and **6.36 MHz**; identical to plain serial (no Fmax gain) |
| 2x2 routing-pipelined serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, **95.62 MHz routed Fmax**, no loops |
| 4x4 routing-pipelined serial PnR | 2771/7680 LC, 19/206 IO, 4/8 GB, **78.06 MHz routed Fmax**, no loops |
| 2x2 sparse/local serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, 26.89 MHz routed Fmax, no loops |
| 4x4 sparse/local serial PnR | **2299/7680 LC**, 19/206 IO, 4/8 GB, 6.32 MHz routed Fmax, no loops |
| 8x4 sparse/local serial PnR (8-bit scale) | **6113/7680 LC (79%)**, 31/206 IO, 4/8 GB, **3.11 MHz routed Fmax**, no loops, 135100 B `.bin` |
| 8x8 sparse/local serial fit (optional) | **12019/7680 LC (156%)**, 31/206 IO, nextpnr placement fails (4339 LC over); measured fit failure, not routed |
| 2x2 sparse+pipeline serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, **96.14 MHz routed Fmax**, no loops |
| 4x4 sparse+pipeline serial PnR | **2299/7680 LC**, 19/206 IO, 4/8 GB, **84.13 MHz routed Fmax**, no loops |
| 8x4 sparse+pipeline serial PnR (8-bit scale) | **6113/7680 LC (79%)**, 31/206 IO, 4/8 GB, **81.99 MHz routed Fmax**, no loops, 135100 B `.bin` |
| 2x2 geometric serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, **27.70 MHz routed Fmax**, no loops |
| 4x4 geometric serial PnR | **2519/7680 LC (32%)**, 19/206 IO, 4/8 GB, **6.39 MHz routed Fmax**, no loops |
| 8x4 geometric serial PnR (8-bit scale) | **6317/7680 LC (82%)**, 31/206 IO, 4/8 GB, **3.16 MHz routed Fmax**, no loops, 135100 B `.bin` |
| 2x2 geometric+pipeline serial PnR | 511/7680 LC, 13/206 IO, 4/8 GB, **96.14 MHz routed Fmax**, no loops |
| 4x4 geometric+pipeline serial PnR | **2519/7680 LC (32%)**, 19/206 IO, 4/8 GB, **76.27 MHz routed Fmax**, no loops |
| 8x4 geometric+pipeline serial PnR (8-bit scale) | **6317/7680 LC (82%)**, 31/206 IO, 4/8 GB, **73.02 MHz routed Fmax**, no loops, 135100 B `.bin` |
| Configured regfb counter PnR | 12/7680 LC, 23/206 IO, 1/8 GB, **217.11 MHz** (register-to-register), no loops |
| Configured regfb FSM PnR | 6/7680 LC, 21/206 IO, 1/8 GB, **379.94 MHz** (register-to-register), no loops |
| 4x4 regfb dense-shape serial PnR | 3235/7680 LC (42%), 19/206 IO, 4/8 GB, **70.44 MHz routed Fmax**, no loops |
| 4x4 regfb counter serial PnR | 2656/7680 LC (34%), 10/206 IO, 4/8 GB, **72.95 MHz routed Fmax**, no loops |
| 4x4 regfb FSM serial PnR | 2602/7680 LC (33%), 8/206 IO, 4/8 GB, **69.98 MHz routed Fmax**, no loops |

## Caveats and non-claims

- **Not a general FPGA toolchain.** No synthesis, technology mapping, place and
  route, or bitstream generation for arbitrary Verilog. `gen_fabric_config.py`
  maps only the small JSON netlist format to this one fabric shape.
- **Sparse is a simplification, not a commercial switchbox.** `SPARSE=1`
  replaces the full per-tile input crossbar with a linear window of the previous
  `WINDOW` tiles plus external inputs and constants. There are no directional
  switchbox channels, no segmented routing, no geometric/same-row placement
  rule, no global routing, and no per-tile I/O. The default `SPARSE=0` path
  remains the feed-forward full crossbar; the default feed-forward mask makes a
  spec order-dependent: tiles must be listed in dependency order, and a
  registered higher-index tile output is also masked so it cannot be used as
  feedback.
- **The default runtime fabric is PnR-clean; the experimental crossbar is not.**
  `FEEDFORWARD=1` zeroes same/higher-index tile output selects, so every image
  is a DAG and nextpnr reports an Fmax. `FEEDFORWARD=0` restores the
  unrestricted crossbar, which can form combinational loops; that mode still
  fails timing analysis and is documented only as an experiment.
- **No ABC.** Mapping uses `synth_ice40 -noabc -noabc9`; LUT counts are
  pre-optimization proxies. The configured adder's 10 `SB_LUT4` is not an
  optimal four-LUT result.
- **No carry chain, BRAM, I/O blocks, multi-clock support, or per-tile reset.**
  The LUT is a plain 17-bit-configured 4-input function. The 4-bit and 8-bit
  adders route their ripple carry through LUTs and the fabric interconnect, not
  an `SB_CARRY`.
- **The serial loader is a plain shift register.** `fpga_fabric_serial.v` is a
  `CONFIG_W`-bit LSB-first shift register feeding the same parallel bus. It is
  not a vendor-compatible bitstream, has no frame counter/checksum/CRC, and does
  not auto-load. The 617-bit 4x4, 1238-bit 8x4, and 2431-bit 8x8 images are
  local configuration images, not iCE40 `.bin` files; the route's `.bin` is the
  packed HX8K image for whatever design nextpnr placed, not this bitstream.
- **The `cfg[16]` bit alone does not speed up the runtime fabric.** `cfg[16]` adds
  a tile output register at runtime. `fpga_fabric_serial.v` is config-blind, so
  the plain and `cfg[16]`-pipelined images map and route identically (measured
  27.91 MHz and 6.36 MHz for both). `lut4_ff` keeps the combinational bypass
  `cfg[16] ? ff_q : lut_o`, so nextpnr still sees the LUT-output path. The
  655.31/345.07 MHz numbers are the constant-folded `STATIC_CONFIG=1` image: a
  much smaller design with no like-for-like non-pipelined clocked reference.
  Read them as the cost/behavior of registering tile outputs in a fixed image,
  not as a speedup of the runtime fabric. The **routing pipeline**
  (`PIPELINE=1`) is the like-for-like variant: same wrapper, same image, same
  511/2771 LC, +4/+16 DFF, and 95.62/78.06 MHz routed estimates at the cost of
  2/4 clock edges of adder latency. The combined sparse+pipeline mode keeps that
  same trade at 96.14/84.13/81.99 MHz (2x2/4x4/8x4) with latency 2/4/8.
- **Pipelining trades latency for frequency.** The routing-pipelined adders
  produce a result after one cycle per tile hop (2 cycles for 2x2, 4 for 4x4,
  8 for 8x4), not in the same cycle. The Fmax numbers are nextpnr routed
  estimates for one clock domain; no sustained throughput, board, or power
  measurement exists.
- **No performance claim.** The 2-bit, 4-bit, and 8-bit adders are mapped
  correctness demos, not benchmarks. The PnR numbers are a resource/timing proxy
  on HX8K with auto-placed I/O. The non-pipelined runtime fabric's 26.66 MHz,
  the plain serial rows' 27.91/6.36 MHz, the sparse rows' 26.89/6.32/3.11 MHz,
  and the 8x4 8-bit row's 3.11 MHz are nextpnr routed estimates that miss the
  50 MHz target; the routing-pipelined rows' 95.62/78.06 MHz and the combined
  sparse+pipeline rows' 96.14/84.13/81.99 MHz are estimates that clear it, at
  latency 2/4/8. The geometric rows (27.70/6.39/3.16 MHz) are within the
  linear-sparse rows' placement spread and are not a speedup claim. The
  geometric+pipeline rows (96.14/76.27/73.02 MHz) are the same composition with
  the Manhattan window and are also nextpnr estimates paid for with latency
  2/4/8, not a board, power, or throughput result. The configured combinational
  design has no interior timing
  paths; no board, oscillator, power, or system throughput was measured.
- **Bitstream size is device-fixed.** 135100 bytes is the packed HX8K image
  size, not the design's resource footprint.
- **Registered feedback is one mode, not an FSM compiler.** `REG_FEEDBACK=1`
  registers every tile output into a routing tap and lets a tile select any tap,
  so the tile graph may be cyclic while the combinational route stays acyclic.
  Reset is the only state initialization (all taps zero, no seed/load port), so
  a design must be safe to start from the all-zero tap state. The checked-in
  4-bit counter and 2-bit mod-3 FSM are hand-mapped fixed images; there is no
  general state-machine synthesis, placement, or routing, and the 70.44/72.95/
  69.98 MHz config-blind numbers are nextpnr estimates, not a board, power, or
  throughput claim. The single sequential claim is one state update per clock
  at the routed estimate.

## Reproduce integration

`reproduce.sh --self-check` includes every path this directory adds, and the
non-self-check run executes the generator unit tests, `fpga_fabric_demo.sh`,
`fpga_fabric_serial_demo.sh`, `fpga_fabric_pipe_demo.sh`,
`fpga_fabric_pipe_route_demo.sh`, `fpga_fabric_sparse_demo.sh`,
`fpga_fabric_sparse_pipe_demo.sh`, `fpga_fabric_scale_demo.sh`,
`fpga_fabric_geometric_demo.sh`, `fpga_fabric_geometric_pipe_demo.sh`, and
`fpga_fabric_regfb_demo.sh`. The existing OpenTile profile suite is unchanged:

```sh
cd sim && go run ./cmd/pnmt hdl-profiles   # 8/8 still pass
```
