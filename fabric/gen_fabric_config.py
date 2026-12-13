#!/usr/bin/env python3
"""Generate a LUT-level soft-FPGA configuration from a tiny netlist spec.

This is a *mapper for one hand-written fabric shape*, not a Verilog synthesis
flow.  It takes a JSON description of a LUT4 fabric, packs the LUT truth tables
and input/output mux selects into the fabric's configuration bits, and writes:

  <name>.vh   a Verilog localparam header (the primary "program in Verilog"
             mechanism used by the testbench and synthesis wrapper)
  <name>.hex  the same configuration as one hex word (for $readmemh or a
             parallel loader)
  <name>.map.txt  a human-readable comment map of every tile and select
  bitstream.hex   the same configuration as one 0/1 bit per line, LSB-first;
              line i is config bit i, matching fpga_fabric_serial.v's shift
              register order (send line 0 first)

Fabric contract implemented by fabric/fpga_fabric.v (Verilog-2005):

  Default routing (SPARSE=0) uses one shared source pool; feed-forward masks
  restrict what each tile input can observe:
    [0 .. N_IN-1]              external inputs
    [N_IN .. N_IN+NTILES-1]    tile outputs (tile t -> N_IN+t)
    [N_IN+NTILES]              constant 0
    [N_IN+NTILES+1]            constant 1
    [POOL_N .. 2**SEL_W-1]     reserved, reads 0

  Per-tile configuration slice (TILE_CFG_W = 17 + 4*SEL_W bits):
    [15:0]                     LUT truth table; bit k = f({i3,i2,i1,i0}=k)
    [16]                       1 = registered LUT output, 0 = combinational
    [16 + 1 + k*SEL_W +: SEL_W]  input k source select, k = 0..3

  Output-mux configuration (N_OUT*SEL_W bits, after every tile):
    [o*SEL_W +: SEL_W]         external output o source select

  Sparse/local routing (SPARSE=1) is a small connection-block stand-in, not a
  commercial FPGA switchbox.  Each tile input selects from its own local pool:
    local[0 .. N_IN-1]             external inputs
    local[N_IN + w]                tile output t-1-w for w = 0..WINDOW-1
                                   (slot reads 0 when t-1-w < 0)
    local[N_IN + WINDOW]           constant 0
    local[N_IN + WINDOW + 1]       constant 1
    [N_IN+WINDOW+2 .. 2**IN_SEL_W-1] reserved, reads 0
  The window is linear in feed-forward tile index, not a geometric placement
  rule.  The external output mux still reads the full shared pool with SEL_W,
  so outputs may observe any tile.  Sparse mode uses
  IN_SEL_W = max(1, clog2(N_IN + WINDOW + 2)) for the tile input selects and
  TILE_CFG_W = 17 + 4*IN_SEL_W; CONFIG_W = NTILES*TILE_CFG_W + N_OUT*SEL_W.
  SPARSE=1 implies feed-forward ordering and is incompatible with
  --no-feedforward.

The generator rejects unknown source names, wrong field counts, out-of-range
LUT values, and duplicate names.  By default it also enforces feed-forward
routing: tile t may select only external inputs, constants, and tile outputs
with index < t, which matches ``fpga_fabric.v`` FEEDFORWARD=1 and guarantees a
DAG for every image.  ``--no-feedforward`` selects the experimental
fully-connected crossbar (FEEDFORWARD=0); in that mode a combinational-cycle
check still rejects loops through unregistered tiles, and registering a tile
output breaks a feedback path as in a real FPGA.

Pipeline support reuses the existing per-tile ``cfg[16]`` registered-output
select.  A spec may set ``"register_tiles": true`` (register every tile) or a
list of tile names (register only those tiles); per-tile ``ff`` still applies.
The default is false, so existing images stay bit-identical.  The generator
also computes ``FABRIC_IMG_LATENCY``: the number of clock edges from applying
external inputs to valid external outputs, i.e. the maximum count of registered
tiles on any input-to-output path through the feed-forward tile DAG.  A
combinational image has latency 0; the 2x2 pipelined adder has latency 2, and
the 4x4 pipelined adder has latency 4.  Each output's own latency is emitted
too.  A registered feedback cycle has no fixed latency and is reported as -1.

Routing pipeline (``--pipeline`` or ``"pipeline": true``) selects the
``PIPELINE=1`` elaboration of ``fpga_fabric.v`` for latency accounting: every
tile output enters the routing pool through a register, so each tile hop adds
one edge in addition to any ``cfg[16]`` tile FF.  This is not a configuration
bit; the packed image, ``CONFIG_W``, and bitstream are identical to the
non-routed-pipelined build.  The header emits ``FABRIC_PIPELINE_ROUTING``,
``FABRIC_IMG_PIPE_LATENCY``, ``FABRIC_PIPE_OUTPUT_LATENCY``, and
``FABRIC_OUT_PIPE_LAT_<o>``.  For the 2x2/4x4 adder specs the routing-pipeline
latency is 2/4 with per-output 1,2,2 / 1,2,3,4,4.

Registered feedback (``--reg-feedback`` or ``"reg_feedback": true``) selects
the ``REG_FEEDBACK=1`` elaboration: every tile output is captured by a routing
tap (``tap_q[t] <= tile_out[t]``, synchronous reset) and the pool's tile slots
are driven by those taps.  A tile input may then select any tap, including its
own and higher-index taps, so the netlist may contain cycles.  One clock
advances one tap update and the state lives in the taps, not in ``cfg[16]``.
This mode reuses the dense pool layout, so ``CONFIG_W`` and the packed image
match the dense (``SPARSE=0``) layout; it ignores ``SPARSE`` and supersedes
``PIPELINE`` (the routing is already registered).  The generator rejects a
sparse request in this mode and accepts cyclic netlists, which are rejected
otherwise.  The header emits ``FABRIC_REG_FEEDBACK=1`` and
``FABRIC_SEQ_PERIOD=1``; cyclic images report ``FABRIC_IMG_LATENCY=-1`` because
there is no fixed input-to-output latency.
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import deque
from pathlib import Path

LUT_W = 16
FF_BIT = 16
LUT_CFG_W = 17
INPUTS_PER_TILE = 4
POOL_EXTRA_NAMES = ("zero", "one")


class ConfigError(ValueError):
    """Raised when a fabric spec is inconsistent with the fabric contract."""


def clog2(n: int) -> int:
    """Ceiling log2 for positive n (0 for n <= 1)."""
    if n <= 1:
        return 0
    return (n - 1).bit_length()


def _positive_int(value, field: str) -> int:
    if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
        raise ConfigError(f"{field} must be a positive integer, got {value!r}")
    return value


def _string_list(value, field: str, expected_len: int | None = None, unique: bool = True) -> list[str]:
    if not isinstance(value, list) or not value:
        raise ConfigError(f"{field} must be a non-empty list")
    if expected_len is not None and len(value) != expected_len:
        raise ConfigError(
            f"{field} must contain {expected_len} entries, got {len(value)}"
        )
    for item in value:
        if not isinstance(item, str) or not item:
            raise ConfigError(f"{field} entries must be non-empty strings")
    if unique and len(set(value)) != len(value):
        raise ConfigError(f"{field} contains duplicate names")
    return list(value)


def _validate_grid(index: int, rows: int, cols: int) -> None:
    if not 0 <= index < rows * cols:
        raise ConfigError(
            f"tile index {index} is outside the {rows}x{cols} grid"
        )


def snake_coord(index: int, rows: int, cols: int) -> tuple[int, int]:
    """Map a linear tile index to (row, col) by snake row-major order.

    Row 0 runs left-to-right, row 1 right-to-left, row 2 left-to-right, and so
    on.  This is the coordinate convention used by fabric_geometry.vh; the two
    must agree or the generator would accept a tile the hardware forces to 0.
    """
    rows = _positive_int(rows, "rows")
    cols = _positive_int(cols, "cols")
    _validate_grid(index, rows, cols)
    row, col = divmod(index, cols)
    if row % 2 == 1:
        col = cols - 1 - col
    return row, col


def manhattan(a: tuple[int, int], b: tuple[int, int]) -> int:
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def geometric_candidates(
    tile_index: int, rows: int, cols: int, window: int
) -> list[int]:
    """Strictly earlier tiles within Manhattan distance ``window``.

    ``fpga_fabric.v`` with SPARSE=1/GEOMETRIC=1 exposes exactly these tiles, in
    increasing index order.  The ``u < tile_index`` filter is the feed-forward
    rule: the Manhattan neighbourhood alone can contain later tiles, which
    would break the routing DAG.
    """
    window = _positive_int(window, "window")
    coord = snake_coord(tile_index, rows, cols)
    return [
        u
        for u in range(tile_index)
        if manhattan(coord, snake_coord(u, rows, cols)) <= window
    ]


def geometric_max_taps(rows: int, cols: int, window: int) -> int:
    """Largest candidate count over all tiles (at least 1)."""
    rows = _positive_int(rows, "rows")
    cols = _positive_int(cols, "cols")
    counts = [
        len(geometric_candidates(t, rows, cols, window))
        for t in range(rows * cols)
    ]
    return max(1, max(counts, default=0))


def fabric_layout(
    n_in: int,
    rows: int,
    cols: int,
    n_out: int,
    sparse: bool = False,
    window: int = 4,
    geometric: bool = False,
) -> dict:
    """Return derived widths for a fabric shape.

    These must match the localparams in ``fpga_fabric.v``.  ``sparse=False``
    keeps the original shared-pool layout exactly.  ``sparse=True`` switches
    the per-tile input selects to the local window described in the module
    docstring while the external output mux keeps the full pool and ``SEL_W``.
    ``geometric=True`` (only with ``sparse=True``) reserves the maximum number
    of earlier in-window tiles rather than exactly ``window`` slots.
    """
    n_in = _positive_int(n_in, "N_IN")
    rows = _positive_int(rows, "ROWS")
    cols = _positive_int(cols, "COLS")
    n_out = _positive_int(n_out, "N_OUT")
    window = _positive_int(window, "WINDOW")
    if not isinstance(sparse, bool):
        raise ConfigError(f"sparse must be a boolean, got {sparse!r}")
    if not isinstance(geometric, bool):
        raise ConfigError(f"geometric must be a boolean, got {geometric!r}")
    if geometric and not sparse:
        raise ConfigError("geometric routing requires sparse/local routing")

    ntiles = rows * cols
    pool_n = n_in + ntiles + len(POOL_EXTRA_NAMES)
    sel_w = max(1, clog2(pool_n))
    pool_slots = 1 << sel_w

    max_geo_taps = 0
    if sparse:
        if geometric:
            max_geo_taps = geometric_max_taps(rows, cols, window)
            in_pool_n = n_in + max_geo_taps + len(POOL_EXTRA_NAMES)
        else:
            in_pool_n = n_in + window + len(POOL_EXTRA_NAMES)
        in_sel_w = max(1, clog2(in_pool_n))
        in_slots = 1 << in_sel_w
        in_pad = in_slots - in_pool_n
    else:
        in_pool_n = pool_n
        in_sel_w = sel_w
        in_slots = pool_slots
        in_pad = pool_slots - pool_n

    tile_cfg_w = LUT_CFG_W + INPUTS_PER_TILE * in_sel_w
    out_cfg_w = n_out * sel_w
    config_w = ntiles * tile_cfg_w + out_cfg_w
    hex_digits = (config_w + 3) // 4

    return {
        "rows": rows,
        "cols": cols,
        "n_in": n_in,
        "n_out": n_out,
        "ntiles": ntiles,
        "pool_n": pool_n,
        "sel_w": sel_w,
        "pool_slots": pool_slots,
        "pool_pad": pool_slots - pool_n,
        # Sparse/local input-routing fields.  In the default mode these mirror
        # the shared-pool values so every existing image stays bit-identical.
        "sparse": sparse,
        "geometric": geometric,
        "window": window,
        "max_geo_taps": max_geo_taps,
        "in_pool_n": in_pool_n,
        "in_sel_w": in_sel_w,
        "in_slots": in_slots,
        "in_pad": in_pad,
        "tile_cfg_w": tile_cfg_w,
        "out_cfg_w": out_cfg_w,
        "config_w": config_w,
        "hex_digits": hex_digits,
    }


def pool_names(inputs: list[str], tile_names: list[str]) -> list[str]:
    """Source order in fpga_fabric.v's pool concatenation."""
    return list(inputs) + list(tile_names) + list(POOL_EXTRA_NAMES)


def sparse_local_pool(
    tile_index: int,
    inputs: list[str],
    tile_names: list[str],
    window: int,
) -> tuple[list[str | None], dict[str, int]]:
    """Return one tile's local-pool slot order and name -> slot map.

    Slot order matches ``fpga_fabric.v`` with SPARSE=1:

      [0 .. N_IN-1]              external inputs
      [N_IN + w]                 tile t-1-w for w = 0..WINDOW-1
      [N_IN + WINDOW]            zero
      [N_IN + WINDOW + 1]        one

    A window slot whose source index is negative is ``None`` (reads 0 and is
    not selectable by name).  The generator only resolves names that exist.
    """
    local: list[str | None] = list(inputs)
    for w in range(window):
        src = tile_index - 1 - w
        local.append(tile_names[src] if src >= 0 else None)
    local.extend(POOL_EXTRA_NAMES)
    index = {name: i for i, name in enumerate(local) if name is not None}
    return local, index


def geometric_local_pool(
    tile_index: int,
    inputs: list[str],
    tile_names: list[str],
    rows: int,
    cols: int,
    window: int,
    max_taps: int,
) -> tuple[list[str | None], dict[str, int]]:
    """Return one tile's geometric local-pool slot order and name -> slot map.

    Slot order matches ``fpga_fabric.v`` with SPARSE=1/GEOMETRIC=1:

      [0 .. N_IN-1]              external inputs
      [N_IN + j]                 j-th strictly earlier tile within Manhattan
                                 distance <= window, in increasing tile index;
                                 unused slots are None and read 0
      [N_IN + max_taps]          zero
      [N_IN + max_taps + 1]      one

    The pool is padded to ``max_taps`` candidate slots even for tiles that have
    fewer in-window predecessors, so zero/one stay at the same index for every
    tile.
    """
    candidates = geometric_candidates(tile_index, rows, cols, window)
    local: list[str | None] = list(inputs)
    for j in range(max_taps):
        local.append(tile_names[candidates[j]] if j < len(candidates) else None)
    local.extend(POOL_EXTRA_NAMES)
    index = {name: i for i, name in enumerate(local) if name is not None}
    return local, index


def parse_lut(value) -> int:
    """Parse a 16-bit LUT truth table.

    Accepted forms:
      * integer 0..0xFFFF (bit k is the output for input index k)
      * "0x...." hex string (same bit order)
      * a 16-entry list of 0/1 values in index order 0..15

    The ``{i3,i2,i1,i0}`` index has i3 as the MSB; ``bit k`` therefore means
    the LUT output when ``i3..i0`` spells k.
    """
    if isinstance(value, bool):
        raise ConfigError("lut must not be a boolean")
    if isinstance(value, int):
        lut = value
    elif isinstance(value, str):
        text = value.strip().lower()
        if text.startswith("0x"):
            try:
                lut = int(text, 16)
            except ValueError as exc:
                raise ConfigError(f"invalid hex lut {value!r}") from exc
        else:
            raise ConfigError(
                f"lut string must be hex (0x....), got {value!r}; "
                "use a 16-entry 0/1 list for an index-ordered truth table"
            )
    elif isinstance(value, list):
        if len(value) != 16:
            raise ConfigError(f"lut bit list must have 16 entries, got {len(value)}")
        lut = 0
        for k, bit in enumerate(value):
            if bit not in (0, 1) or isinstance(bit, bool):
                raise ConfigError(f"lut bit {k} must be 0 or 1, got {bit!r}")
            lut |= int(bit) << k
    else:
        raise ConfigError(f"unsupported lut value {value!r}")

    if not (0 <= lut <= 0xFFFF):
        raise ConfigError(f"lut must fit in 16 bits, got {lut:#x}")
    return lut


def _check_feedforward(tiles: list[dict], name_to_index: dict[str, int]) -> None:
    """Reject tile inputs that reference the same or a higher-index tile.

    ``fpga_fabric.v`` with FEEDFORWARD=1 masks those pool entries to zero, so
    an image that selects them would not behave as written.  This check mirrors
    the hardware contract and makes the routing graph a DAG by construction.
    """
    for dst, tile in enumerate(tiles):
        for src_name in tile["inputs"]:
            src = name_to_index.get(src_name)
            if src is not None and src >= dst:
                raise ConfigError(
                    f"tiles[{dst}] ({tile['name']}) selects tile "
                    f"{tiles[src]['name']} at index {src}; feed-forward routing "
                    f"requires a lower-index tile (index < {dst}). "
                    "Use --no-feedforward for the experimental full crossbar."
                )


def _check_acyclic(tiles: list[dict], name_to_index: dict[str, int]) -> None:
    """Reject combinational loops through tiles whose output is not registered.

    A registered tile output is a sequential boundary, so a path that passes
    through it is not a combinational loop.  This mirrors what the fabric can
    actually evaluate without oscillating in zero time.
    """
    ntiles = len(tiles)
    adj = [[] for _ in range(ntiles)]
    for dst, tile in enumerate(tiles):
        for src_name in tile["inputs"]:
            src = name_to_index.get(src_name)
            if src is None:
                continue
            if tiles[src]["ff"] == 0:
                adj[src].append(dst)

    color = [0] * ntiles  # 0 = unvisited, 1 = on stack, 2 = done

    def visit(node: int, stack: list[int]) -> None:
        color[node] = 1
        stack.append(node)
        for nxt in adj[node]:
            if color[nxt] == 1:
                cycle = stack[stack.index(nxt) :] + [nxt]
                names = " -> ".join(tiles[i]["name"] for i in cycle)
                raise ConfigError(
                    "combinational cycle through unregistered tiles: " + names
                )
            if color[nxt] == 0:
                visit(nxt, stack)
        stack.pop()
        color[node] = 2

    for t in range(ntiles):
        if color[t] == 0:
            visit(t, [])


def _compute_latency(
    tiles: list[dict],
    name_to_tile: dict[str, int],
    output_select: list[str],
    pipeline: bool = False,
) -> tuple[int | None, list[int] | None]:
    """Return (image latency, per-output latency) for the mapped netlist.

    Each registered tile (``ff = 1``, i.e. config bit ``cfg[16]``) adds one
    clock edge.  With ``pipeline=True`` each tile also adds one clock edge for
    the routing register that ``fpga_fabric.v`` inserts on its output, so a
    tile hop costs ``ff + 1`` edges.  A combinational tile in the non-pipeline
    fabric costs 0.  The external output mux is combinational, so an output's
    latency is the level of its selected source:

        level(t) = ff(t) + route_reg + max(level(source tile), default 0)

    where ``route_reg`` is 1 when the fabric is elaborated with PIPELINE=1.
    The image latency is the maximum output latency.  With no register on any
    output path this is 0 (outputs valid in the same cycle as the inputs).  A
    feedback cycle in the full tile graph has no fixed latency; the generator
    returns ``(None, None)`` and the header emits ``-1``.
    """
    ntiles = len(tiles)
    route_reg = 1 if pipeline else 0
    deps: list[list[int]] = [[] for _ in range(ntiles)]
    dependents: list[list[int]] = [[] for _ in range(ntiles)]
    for dst, tile in enumerate(tiles):
        for src_name in tile["inputs"]:
            src = name_to_tile.get(src_name)
            if src is not None:
                deps[dst].append(src)
                dependents[src].append(dst)

    indeg = [len(d) for d in deps]
    ready = deque(t for t in range(ntiles) if indeg[t] == 0)
    order: list[int] = []
    while ready:
        t = ready.popleft()
        order.append(t)
        for nxt in dependents[t]:
            indeg[nxt] -= 1
            if indeg[nxt] == 0:
                ready.append(nxt)
    if len(order) != ntiles:
        return None, None  # registered feedback: no fixed input-to-output latency

    level = [0] * ntiles
    for t in order:
        base = max((level[src] for src in deps[t]), default=0)
        level[t] = (1 if tiles[t]["ff"] else 0) + route_reg + base

    output_latency = [
        level[name_to_tile[src_name]] if src_name in name_to_tile else 0
        for src_name in output_select
    ]
    return max(output_latency, default=0), output_latency


def normalize_spec(
    spec: dict,
    feedforward: bool = True,
    pipeline: bool = False,
    sparse: bool = False,
    window: int = 4,
    reg_feedback: bool = False,
    geometric: bool = False,
) -> dict:
    """Validate and normalize a JSON fabric spec.

    ``feedforward=True`` enforces the default FEEDFORWARD=1 contract: a tile
    input may reference only a lower-index tile.  ``feedforward=False`` allows
    the experimental fully-connected crossbar and falls back to the older
    combinational-cycle check.

    ``sparse=True`` (or ``"sparse": true`` / ``"routing": "sparse"`` in the
    spec) selects the local-window routing.  A tile input may then reference
    only external inputs, constants, and the previous ``window`` tile outputs;
    ``feedforward`` must remain true.  The packed input-select fields index the
    per-tile local pool rather than the global pool.

    ``pipeline=True`` (or ``"pipeline": true`` in the spec) selects the
    routing-pipelined fabric variant for latency accounting.  It does not
    change the packed image: the routing registers are an elaboration choice
    (``fpga_fabric.v`` parameter ``PIPELINE``), not configuration bits.

    ``geometric=True`` (or ``"geometric": true`` / ``"routing": "geometric"``)
    replaces the linear sparse window with a Manhattan-distance window on the
    snake-mapped grid.  It requires ``sparse`` and rejects any tile source that
    is not a strictly earlier tile within ``window`` Manhattan steps.

    ``reg_feedback=True`` (or ``"reg_feedback": true`` in the spec) selects the
    registered-feedback sequential elaboration: every tile output enters the
    pool through a tap register, so tile-graph cycles are legal, any tap is
    selectable, and the sparse/geometric window and feed-forward mask do not
    apply.  It reuses the dense pool layout and supersedes ``pipeline``.  It
    cannot be combined with ``sparse`` or ``geometric``.
    """
    if not isinstance(spec, dict):
        raise ConfigError("spec must be a JSON object")

    name = spec.get("name", "fabric")
    if not isinstance(name, str) or not name:
        raise ConfigError("name must be a non-empty string")
    if any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-" for c in name):
        raise ConfigError("name may only contain letters, digits, '_' and '-'")

    routing_field = spec.get("routing")
    if routing_field is not None and routing_field not in (
        "crossbar",
        "feedforward",
        "sparse",
        "geometric",
    ):
        raise ConfigError(
            "routing must be 'crossbar', 'feedforward', 'sparse', or "
            f"'geometric', got {routing_field!r}"
        )
    sparse_field = spec.get("sparse", False)
    if not isinstance(sparse_field, bool):
        raise ConfigError(f"sparse must be a boolean, got {sparse_field!r}")
    sparse_mode = (
        bool(sparse)
        or sparse_field
        or routing_field in ("sparse", "geometric")
    )
    geometric_field = spec.get("geometric", False)
    if not isinstance(geometric_field, bool):
        raise ConfigError(f"geometric must be a boolean, got {geometric_field!r}")
    geometric_mode = (
        bool(geometric)
        or geometric_field
        or routing_field == "geometric"
    )
    if geometric_mode and not sparse_mode:
        raise ConfigError(
            "geometric routing requires sparse/local routing; combine "
            "--geometric with --sparse or set \"sparse\": true"
        )
    if not isinstance(window, int) or isinstance(window, bool) or window < 1:
        raise ConfigError(f"window must be a positive integer, got {window!r}")
    spec_window = spec.get("window", window)
    if not isinstance(spec_window, int) or isinstance(spec_window, bool) or spec_window < 1:
        raise ConfigError(f"window must be a positive integer, got {spec_window!r}")
    window = spec_window

    reg_feedback_field = spec.get("reg_feedback", False)
    if not isinstance(reg_feedback_field, bool):
        raise ConfigError(f"reg_feedback must be a boolean, got {reg_feedback_field!r}")
    reg_feedback_mode = bool(reg_feedback) or reg_feedback_field
    if reg_feedback_mode and sparse_mode:
        raise ConfigError(
            "registered-feedback routing uses the dense pool; "
            "do not combine --reg-feedback with --sparse"
        )
    if reg_feedback_mode and geometric_mode:
        raise ConfigError(
            "registered-feedback routing supersedes the sparse/geometric "
            "window; do not combine --reg-feedback with --geometric"
        )

    if sparse_mode and not feedforward:
        raise ConfigError(
            "sparse/local routing requires feed-forward ordering; "
            "do not combine --sparse with --no-feedforward"
        )
    if reg_feedback_mode:
        # The taps are the sequential boundary, so the feed-forward mask and
        # the local window are both bypassed and the dense pool is used.
        sparse_mode = False
        geometric_mode = False
        feedforward = False
        routing = "reg_feedback"
    elif geometric_mode:
        routing = "geometric"
    elif sparse_mode:
        routing = "sparse"
    elif routing_field == "crossbar":
        feedforward = False
        routing = "crossbar"
    elif routing_field == "feedforward":
        feedforward = True
        routing = "feedforward"
    elif feedforward:
        routing = "feedforward"
    else:
        routing = "crossbar"

    pipeline_field = spec.get("pipeline", False)
    if not isinstance(pipeline_field, bool):
        raise ConfigError(f"pipeline must be a boolean, got {pipeline_field!r}")
    # REG_FEEDBACK already registers every tile-to-tile route, so it supersedes
    # the routing-pipeline elaboration instead of composing with it.
    pipeline_mode = (bool(pipeline) or pipeline_field) and not reg_feedback_mode

    rows = _positive_int(spec.get("rows"), "rows")
    cols = _positive_int(spec.get("cols"), "cols")
    inputs = _string_list(spec.get("inputs"), "inputs")
    outputs = _string_list(spec.get("outputs"), "outputs")
    raw_tiles = spec.get("tiles")
    if not isinstance(raw_tiles, list):
        raise ConfigError("tiles must be a list")
    ntiles = rows * cols
    if len(raw_tiles) != ntiles:
        raise ConfigError(f"tiles must contain ROWS*COLS = {ntiles} entries, got {len(raw_tiles)}")

    tile_names = []
    for i, tile in enumerate(raw_tiles):
        if not isinstance(tile, dict):
            raise ConfigError(f"tiles[{i}] must be an object")
        tname = tile.get("name")
        if not isinstance(tname, str) or not tname:
            raise ConfigError(f"tiles[{i}].name must be a non-empty string")
        tile_names.append(tname)
    if len(set(tile_names)) != len(tile_names):
        raise ConfigError("tile names must be unique")

    forbidden = set(inputs) | set(POOL_EXTRA_NAMES)
    clash = forbidden.intersection(tile_names)
    if clash:
        raise ConfigError(f"tile names collide with pool constants/inputs: {sorted(clash)}")

    pool = pool_names(inputs, tile_names)
    if len(set(pool)) != len(pool):
        raise ConfigError("input/tile/constant names must be unique")
    pool_index = {name_: i for i, name_ in enumerate(pool)}
    name_to_tile = {tname: i for i, tname in enumerate(tile_names)}

    # ``register_tiles`` is an additive pipeline control over the per-tile ff
    # field: true registers every tile, a list registers the named tiles, and
    # false (the default) leaves the per-tile ff fields alone.  This keeps
    # existing images bit-identical.
    register_field = spec.get("register_tiles", False)
    if isinstance(register_field, bool):
        register_all = register_field
        registered_names = set(tile_names) if register_all else set()
    elif isinstance(register_field, list):
        for entry in register_field:
            if not isinstance(entry, str) or not entry:
                raise ConfigError("register_tiles entries must be non-empty strings")
        if len(set(register_field)) != len(register_field):
            raise ConfigError("register_tiles contains duplicate tile names")
        unknown = sorted(set(register_field) - set(tile_names))
        if unknown:
            raise ConfigError(f"register_tiles references unknown tiles: {unknown}")
        register_all = False
        registered_names = set(register_field)
    else:
        raise ConfigError(
            "register_tiles must be a boolean or a list of tile names, "
            f"got {register_field!r}"
        )

    geo_max_taps = geometric_max_taps(rows, cols, window) if geometric_mode else 0
    tiles = []
    for i, raw in enumerate(raw_tiles):
        inputs4 = _string_list(raw.get("inputs"), f"tiles[{i}].inputs", INPUTS_PER_TILE, unique=False)
        local_pool = None
        local_index = None
        if geometric_mode:
            local_pool, local_index = geometric_local_pool(
                i, inputs, tile_names, rows, cols, window, geo_max_taps
            )
            for src in inputs4:
                if src in local_index:
                    continue
                src_index = name_to_tile.get(src)
                where = f"tile {i} at {snake_coord(i, rows, cols)}"
                if src_index is None:
                    raise ConfigError(
                        f"tiles[{i}] ({tile_names[i]}) selects {src!r}, which is "
                        f"not an external input, a constant, or an earlier tile "
                        f"in its geometric local pool ({where}, Manhattan "
                        f"radius {window} on the {rows}x{cols} snake grid)"
                    )
                dist = manhattan(
                    snake_coord(i, rows, cols),
                    snake_coord(src_index, rows, cols),
                )
                raise ConfigError(
                    f"tiles[{i}] ({tile_names[i]}) selects {src!r} "
                    f"(tile {src_index} at {snake_coord(src_index, rows, cols)}) "
                    f"at Manhattan distance {dist} from {where}; the geometric "
                    f"window is radius {window} on the {rows}x{cols} snake grid "
                    f"and admits only strictly earlier tiles"
                )
        elif sparse_mode:
            local_pool, local_index = sparse_local_pool(i, inputs, tile_names, window)
            for src in inputs4:
                if src not in local_index:
                    raise ConfigError(
                        f"tiles[{i}] ({tile_names[i]}) selects {src!r}, which is "
                        f"not in its sparse local pool (external inputs, the "
                        f"previous {window} tiles, zero, one)"
                    )
        else:
            for src in inputs4:
                if src not in pool_index:
                    raise ConfigError(
                        f"tiles[{i}] ({tile_names[i]}) references unknown source {src!r}; "
                        f"pool is {pool}"
                    )
        lut = parse_lut(raw.get("lut"))
        ff = raw.get("ff", 0)
        if ff not in (0, 1) or isinstance(ff, bool):
            raise ConfigError(f"tiles[{i}].ff must be 0 or 1, got {ff!r}")
        ff = int(ff) | (1 if tile_names[i] in registered_names else 0)
        tiles.append(
            {
                "name": tile_names[i],
                "inputs": inputs4,
                "lut": lut,
                "ff": ff,
                "local_pool": local_pool,
                "local_index": local_index,
            }
        )

    output_select = _string_list(spec.get("output_select"), "output_select", len(outputs), unique=False)
    for src in output_select:
        if src not in pool_index:
            raise ConfigError(f"output_select references unknown source {src!r}; pool is {pool}")

    if reg_feedback_mode:
        # Every tile-to-tile path crosses a tap register, so tile-graph cycles
        # are legal and there is no fixed input-to-output latency.
        latency, output_latency = None, None
        pipe_latency, pipe_output_latency = None, None
    else:
        if feedforward:
            _check_feedforward(tiles, name_to_tile)
        else:
            _check_acyclic(tiles, name_to_tile)

        latency, output_latency = _compute_latency(tiles, name_to_tile, output_select)
        pipe_latency, pipe_output_latency = (
            _compute_latency(tiles, name_to_tile, output_select, pipeline=True)
            if pipeline_mode
            else (None, None)
        )

    layout = fabric_layout(
        len(inputs),
        rows,
        cols,
        len(outputs),
        sparse=sparse_mode,
        window=window,
        geometric=geometric_mode,
    )
    if layout["pool_n"] != len(pool):
        raise ConfigError("internal pool-size mismatch")
    max_index = max(pool_index.values())
    if max_index >= layout["pool_slots"]:
        raise ConfigError("pool index does not fit SEL_W")
    if sparse_mode:
        if layout["in_pool_n"] != len(tiles[0]["local_pool"]):
            raise ConfigError("internal sparse/geometric pool-size mismatch")
        for tile in tiles:
            if max(tile["local_index"].values()) >= layout["in_slots"]:
                raise ConfigError("sparse/geometric local index does not fit IN_SEL_W")

    return {
        "name": name,
        "description": spec.get("description", ""),
        "rows": rows,
        "cols": cols,
        "inputs": inputs,
        "outputs": outputs,
        "tiles": tiles,
        "output_select": output_select,
        "pool": pool,
        "pool_index": pool_index,
        "layout": layout,
        "routing": routing,
        "sparse": sparse_mode,
        "geometric": geometric_mode,
        "window": window,
        "feedforward": bool(feedforward),
        "reg_feedback": reg_feedback_mode,
        "pipeline": pipeline_mode,
        "register_tiles": register_field,
        "register_all": register_all,
        "registered_tiles": [tile_names[t] for t in range(ntiles) if tiles[t]["ff"]],
        "latency": latency,
        "output_latency": output_latency,
        "pipe_latency": pipe_latency,
        "pipe_output_latency": pipe_output_latency,
    }


def build_config(
    spec: dict,
    feedforward: bool = True,
    pipeline: bool = False,
    sparse: bool = False,
    window: int = 4,
    reg_feedback: bool = False,
    geometric: bool = False,
) -> dict:
    """Return a normalized, laid-out plan including the packed config word."""
    plan = normalize_spec(
        spec,
        feedforward=feedforward,
        pipeline=pipeline,
        sparse=sparse,
        window=window,
        reg_feedback=reg_feedback,
        geometric=geometric,
    )
    layout = plan["layout"]
    sel_w = layout["sel_w"]
    in_sel_w = layout["in_sel_w"]
    tile_cfg_w = layout["tile_cfg_w"]

    config = 0
    decoded_tiles = []
    for t, tile in enumerate(plan["tiles"]):
        tcfg = (tile["ff"] << FF_BIT) | tile["lut"]
        sels = []
        global_sels = []
        for k, src in enumerate(tile["inputs"]):
            idx = tile["local_index"][src] if plan["sparse"] else plan["pool_index"][src]
            sels.append(idx)
            global_sels.append(plan["pool_index"][src])
            tcfg |= idx << (LUT_CFG_W + k * in_sel_w)
        config |= tcfg << (t * tile_cfg_w)
        decoded_tiles.append(
            {
                "name": tile["name"],
                "lut": tile["lut"],
                "ff": tile["ff"],
                "inputs": list(tile["inputs"]),
                "selects": sels,
                "global_selects": global_sels,
                "field": tcfg,
                "base": t * tile_cfg_w,
            }
        )

    out_base = layout["ntiles"] * tile_cfg_w
    out_sels = []
    for o, src in enumerate(plan["output_select"]):
        idx = plan["pool_index"][src]
        out_sels.append(idx)
        config |= idx << (out_base + o * sel_w)

    if config.bit_length() > layout["config_w"]:
        raise ConfigError("packed config exceeds CONFIG_W")

    plan["tiles"] = decoded_tiles
    plan["output_select_indices"] = out_sels
    plan["out_base"] = out_base
    plan["config"] = config
    return plan


def decode_config(plan: dict, config: int) -> dict:
    """Decode a packed configuration back into fields (for tests and maps)."""
    layout = plan["layout"]
    sel_w = layout["sel_w"]
    in_sel_w = layout["in_sel_w"]
    tile_cfg_w = layout["tile_cfg_w"]
    tiles = []
    for t in range(layout["ntiles"]):
        field = (config >> (t * tile_cfg_w)) & ((1 << tile_cfg_w) - 1)
        tiles.append(
            {
                "lut": field & 0xFFFF,
                "ff": (field >> FF_BIT) & 1,
                "selects": [
                    (field >> (LUT_CFG_W + k * in_sel_w)) & ((1 << in_sel_w) - 1)
                    for k in range(INPUTS_PER_TILE)
                ],
            }
        )
    out_base = layout["ntiles"] * tile_cfg_w
    outs = [
        (config >> (out_base + o * sel_w)) & ((1 << sel_w) - 1)
        for o in range(layout["n_out"])
    ]
    return {"tiles": tiles, "output_selects": outs}


def _config_hex(plan: dict) -> str:
    layout = plan["layout"]
    return f"{plan['config']:0{layout['hex_digits']}x}"


def _output_latency_localparam(plan: dict, key: str = "output_latency") -> str:
    """Encode per-output latency as {out[N-1], ..., out[0]} in 4-bit nibbles.

    Each output gets a 4-bit latency value (supports up to 15 clock edges),
    which is enough for the small demo fabrics.  If latency is unknown
    (registered feedback), every output gets 4'hF.
    """
    layout = plan["layout"]
    width = layout["n_out"] * 4
    out_lat = plan.get(key)
    if out_lat is None:
        return f"{width}'h" + ("f" * layout["n_out"])
    value = 0
    for o, lat in enumerate(out_lat):
        if lat < 0 or lat > 15:
            raise ConfigError(f"output {o} latency {lat} does not fit in 4 bits")
        value |= (lat & 0xF) << (4 * o)
    return f"{width}'h{value:0{layout['n_out']}x}"


def format_bitstream(plan: dict) -> str:
    """One 0/1 bit per line, LSB-first, for the serial shift-register loader.

    ``fpga_fabric_serial.v`` shifts the first received bit into config bit 0,
    so line i of this file is bit i of the packed configuration and line 0 is
    sent first.  The length is always ``CONFIG_W``; leading zero bits above the
    packed value are included explicitly.
    """
    layout = plan["layout"]
    return "".join(
        f"{(plan['config'] >> bit) & 1}\n" for bit in range(layout["config_w"])
    )


def _pool_desc(plan: dict) -> list[str]:
    layout = plan["layout"]
    lines = []
    for name, idx in plan["pool_index"].items():
        lines.append(f"    pool[{idx:2d}] = {name}")
    for idx in range(len(plan["pool"]), layout["pool_slots"]):
        lines.append(f"    pool[{idx:2d}] = <reserved: reads 0>")
    return lines


def _routing_desc(plan: dict) -> str:
    if plan.get("reg_feedback"):
        return (
            "registered feedback (REG_FEEDBACK=1; every tile output enters the "
            "pool through a tap register, any tap selectable, dense pool)"
        )
    if plan.get("geometric"):
        layout = plan["layout"]
        return (
            f"geometric sparse/local window (Manhattan radius {plan['window']} "
            f"on a snake row-major {layout['rows']}x{layout['cols']} grid, "
            f"increasing-index earlier tiles, up to {layout['max_geo_taps']} "
            f"taps, IN_SEL_W={layout['in_sel_w']}; simplified connection block, "
            "not a commercial switchbox or placement rule)"
        )
    if plan.get("sparse"):
        layout = plan["layout"]
        return (
            f"sparse/local window (previous {plan['window']} tiles, "
            f"IN_SEL_W={layout['in_sel_w']}; simplified connection block, "
            "not a commercial switchbox)"
        )
    if plan["feedforward"]:
        return "feed-forward (tile inputs see lower-index tiles only)"
    return "fully-connected crossbar (experimental, not PnR-clean)"


def _pipeline_desc(plan: dict) -> str:
    registered = plan["registered_tiles"]
    ntiles = plan["layout"]["ntiles"]
    if not registered:
        return "none (all tiles combinational, cfg[16]=0)"
    if len(registered) == ntiles:
        return "all tiles registered (cfg[16]=1 for every tile)"
    return "registered tiles: " + ", ".join(registered)


def _latency_desc(plan: dict) -> str:
    latency = plan["latency"]
    out_lat = plan.get("output_latency")
    if plan.get("reg_feedback"):
        return (
            "stateful (REG_FEEDBACK=1; one state update per clock, state held "
            "in the routing taps; no fixed input-to-output latency)"
        )
    if latency is None:
        return "unbounded (registered feedback; no fixed input-to-output latency)"
    if latency == 0:
        return "0 clock edges (combinational outputs)"
    detail = f"{latency} clock edges (max registered-tile depth, inputs -> valid outputs)"
    if out_lat is not None:
        detail += "; per-output: " + ", ".join(
            f"{name}={lat}" for name, lat in zip(plan["outputs"], out_lat)
        )
    return detail


def _pipeline_route_desc(plan: dict) -> str:
    if plan.get("reg_feedback"):
        return (
            "registered (REG_FEEDBACK=1; one tap register per tile output, "
            "supersedes PIPELINE)"
        )
    if not plan.get("pipeline"):
        return "combinational (PIPELINE=0; no routing registers)"
    return (
        "registered (PIPELINE=1; one routing register per tile output, "
        "no combinational inter-tile tile-output path)"
    )


def _pipe_latency_desc(plan: dict) -> str:
    if plan.get("reg_feedback"):
        return "not applicable (REG_FEEDBACK=1 already registers every route)"
    if not plan.get("pipeline"):
        return "not requested (generate with --pipeline or \"pipeline\": true)"
    latency = plan.get("pipe_latency")
    out_lat = plan.get("pipe_output_latency")
    if latency is None:
        return "unbounded (feedback cycle; no fixed routing-pipeline latency)"
    detail = (
        f"{latency} clock edges (routing-pipeline latency; each tile hop adds "
        "one routing register, plus any cfg[16] tile FF)"
    )
    if out_lat is not None:
        detail += "; per-output: " + ", ".join(
            f"{name}={lat}" for name, lat in zip(plan["outputs"], out_lat)
        )
    return detail


def format_map(plan: dict) -> str:
    layout = plan["layout"]
    lines = [
        f"Fabric map: {plan['name']}",
        f"  shape:      {layout['rows']}x{layout['cols']} = {layout['ntiles']} LUT4+FF tiles",
        f"  inputs:     {', '.join(plan['inputs'])}",
        f"  outputs:    {', '.join(plan['outputs'])}",
        f"  pool:       {layout['pool_n']} sources, SEL_W={layout['sel_w']}, "
        f"{layout['pool_slots']} slots ({layout['pool_pad']} reserved)",
        f"  config:     {layout['config_w']} bits "
        f"({layout['tile_cfg_w']} per tile + {layout['out_cfg_w']} output mux)",
        "  routing:    " + _routing_desc(plan),
        *(
            [
                "  geometry:   snake row-major (row 0 L->R, row 1 R->L, ...); "
                f"Manhattan radius {plan['window']}, "
                f"max {layout['max_geo_taps']} earlier taps per tile"
            ]
            if plan.get("geometric")
            else []
        ),
        *(
            [
                f"  local pool: {layout['in_pool_n']} sources, "
                f"IN_SEL_W={layout['in_sel_w']}, {layout['in_slots']} slots "
                f"({layout['in_pad']} reserved)"
            ]
            if plan.get("sparse")
            else []
        ),
        "  pipeline:   " + _pipeline_desc(plan),
        "  latency:    " + _latency_desc(plan),
        "  route pipe: " + _pipeline_route_desc(plan),
        "  pipe lat:   " + _pipe_latency_desc(plan),
        "  pool order:",
    ]
    lines.extend(_pool_desc(plan))
    lines.append("  tiles:")
    for t, tile in enumerate(plan["tiles"]):
        lines.append(
            f"    T{t} {tile['name']}: lut=0x{tile['lut']:04x} ff={tile['ff']} "
            f"field=0x{tile['field']:09x} bits[{tile['base']} +: {layout['tile_cfg_w']}]"
        )
        for k, (src, idx) in enumerate(zip(tile["inputs"], tile["selects"])):
            if plan.get("sparse"):
                gidx = tile["global_selects"][k]
                lines.append(f"      in{k} = {src:<8s} local[{idx}] (pool[{gidx}])")
            else:
                lines.append(f"      in{k} = {src:<8s} pool[{idx}]")
    lines.append("  external outputs:")
    for o, (src, idx) in enumerate(zip(plan["output_select"], plan["output_select_indices"])):
        lines.append(
            f"    {plan['outputs'][o]:<6s} = {src:<8s} pool[{idx}] "
            f"bits[{plan['out_base'] + o * layout['sel_w']} +: {layout['sel_w']}]"
        )
    lines.append(f"  packed config: {_config_hex(plan)}")
    return "\n".join(lines) + "\n"


def format_header(plan: dict, source: str) -> str:
    layout = plan["layout"]
    if plan.get("pipeline"):
        pipe_lat_nibbles = _output_latency_localparam(plan, "pipe_output_latency")
    else:
        pipe_lat_nibbles = (
            f"{layout['n_out'] * 4}'h" + ("0" * layout["n_out"])
        )
    lines = [
        f"// Generated by fabric/gen_fabric_config.py from {source}",
        f"// {plan['description']}".rstrip(),
        "// Do not edit by hand; regenerate with the generator.",
        "//",
        f"// Fabric: {layout['rows']}x{layout['cols']} LUT4+FF tiles, "
        f"{layout['n_in']} external inputs, {layout['n_out']} external outputs.",
        f"// Config: {layout['config_w']} bits; pool: {layout['pool_n']} sources, "
        f"SEL_W={layout['sel_w']}; routing: {plan['routing']}.",
        *(
            [
                f"// Geometric window: Manhattan distance <= {plan['window']} on a",
                f"// snake row-major {layout['rows']}x{layout['cols']} grid "
                "(row 0 L->R, row 1 R->L, ...);",
                "// strictly earlier tiles only, in increasing tile-index order, "
                f"up to {layout['max_geo_taps']} taps.",
            ]
            if plan.get("geometric")
            else []
        ),
        "// Per-tile slice: [15:0] LUT truth table, [16] FF select,",
        "//   [17 + k*IN_SEL_W +: IN_SEL_W] input-k source select (k=0..3).",
        "// Output mux follows the tiles: [o*SEL_W +: SEL_W] per external output.",
        f"// Pipeline: {_pipeline_desc(plan)}.",
        f"// Latency:  {_latency_desc(plan)}.",
        f"// Route pipe: {_pipeline_route_desc(plan)}.",
        f"// Pipe latency: {_pipe_latency_desc(plan)}.",
        "//",
        "// Include this file inside a module body (it declares localparams).",
        "// Include it once per module that needs the constants.",
        "",
        f"localparam integer FABRIC_ROWS = {layout['rows']};",
        f"localparam integer FABRIC_COLS = {layout['cols']};",
        f"localparam integer FABRIC_N_IN = {layout['n_in']};",
        f"localparam integer FABRIC_N_OUT = {layout['n_out']};",
        f"localparam integer FABRIC_NTILES = {layout['ntiles']};",
        f"localparam integer FABRIC_SEL_W = {layout['sel_w']};",
        f"localparam integer FABRIC_POOL_N = {layout['pool_n']};",
        f"localparam integer FABRIC_ROUTING_SPARSE = "
        f"{1 if plan.get('sparse') else 0};",
        f"localparam integer FABRIC_ROUTING_WINDOW = {plan.get('window', 4)};",
        *(
            [
                "localparam integer FABRIC_GEOMETRIC = 1;",
                "localparam integer FABRIC_GEO_SNAKE_ROW_MAJOR = 1;",
                f"localparam integer FABRIC_GEO_MAX_TAPS = "
                f"{layout['max_geo_taps']};",
            ]
            if plan.get("geometric")
            else []
        ),
        f"localparam integer FABRIC_REG_FEEDBACK = "
        f"{1 if plan.get('reg_feedback') else 0};",
        f"localparam integer FABRIC_SEQ_PERIOD = "
        f"{1 if plan.get('reg_feedback') else 0};",
        f"localparam integer FABRIC_IN_SEL_W = {layout['in_sel_w']};",
        f"localparam integer FABRIC_IN_POOL_N = {layout['in_pool_n']};",
        f"localparam integer FABRIC_IN_SLOTS = {layout['in_slots']};",
        f"localparam integer FABRIC_TILE_CFG_W = {layout['tile_cfg_w']};",
        f"localparam integer FABRIC_CONFIG_W = {layout['config_w']};",
        f"localparam integer FABRIC_IMG_LATENCY = "
        f"{plan['latency'] if plan['latency'] is not None else -1};",
        f"localparam integer FABRIC_REGISTERED_TILES = "
        f"{sum(tile['ff'] for tile in plan['tiles'])};",
        f"localparam integer FABRIC_PIPELINE_ROUTING = "
        f"{1 if plan.get('pipeline') else 0};",
        f"localparam integer FABRIC_IMG_PIPE_LATENCY = "
        f"{plan['pipe_latency'] if plan.get('pipe_latency') is not None else -1};",
        f"localparam [FABRIC_N_OUT*4-1:0] FABRIC_OUTPUT_LATENCY = "
        f"{_output_latency_localparam(plan)};",
        f"localparam [FABRIC_N_OUT*4-1:0] FABRIC_PIPE_OUTPUT_LATENCY = "
        f"{pipe_lat_nibbles};",
        *[
            f"localparam integer FABRIC_OUT_LAT_{o} = {lat};"
            for o, lat in enumerate(
                (plan.get("output_latency") or [0] * plan["layout"]["n_out"])
                + [0] * max(0, 5 - plan["layout"]["n_out"])
            )
        ],
        *[
            f"localparam integer FABRIC_OUT_PIPE_LAT_{o} = {lat};"
            for o, lat in enumerate(
                (plan.get("pipe_output_latency") or [0] * plan["layout"]["n_out"])
                + [0] * max(0, 5 - plan["layout"]["n_out"])
            )
        ],
        f"localparam [FABRIC_CONFIG_W-1:0] FABRIC_CONFIG = "
        f"{layout['config_w']}'h{_config_hex(plan)};",
        "",
    ]
    lines.extend("// " + line if line else "//" for line in format_map(plan).splitlines())
    lines.append("")
    return "\n".join(lines)


def write_outputs(plan: dict, out_dir: Path, source: str = "<spec>") -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    name = plan["name"]
    vh_path = out_dir / f"{name}.vh"
    hex_path = out_dir / f"{name}.hex"
    map_path = out_dir / f"{name}.map.txt"
    bits_path = out_dir / "bitstream.hex"

    vh_path.write_text(format_header(plan, source))
    hex_path.write_text(_config_hex(plan) + "\n")
    map_path.write_text(format_map(plan))
    bits_path.write_text(format_bitstream(plan))
    return {"vh": vh_path, "hex": hex_path, "map": map_path, "bits": bits_path}


def summary(plan: dict, paths: dict) -> str:
    layout = plan["layout"]
    return (
        f"gen_fabric_config: {plan['name']}\n"
        f"  fabric:  {layout['rows']}x{layout['cols']} = {layout['ntiles']} LUT4+FF tiles, "
        f"N_IN={layout['n_in']}, N_OUT={layout['n_out']}\n"
        f"  config:  {layout['config_w']} bits ({layout['hex_digits']} hex digits), "
        f"SEL_W={layout['sel_w']}, pool={layout['pool_n']}\n"
        f"  routing: {plan['routing']}"
        + (
            f" (Manhattan radius={plan['window']}, max taps="
            f"{layout['max_geo_taps']}, IN_SEL_W={layout['in_sel_w']}, "
            f"local pool={layout['in_pool_n']})"
            if plan.get("geometric")
            else (
                f" (window={plan['window']}, IN_SEL_W={layout['in_sel_w']}, "
                f"local pool={layout['in_pool_n']})"
                if plan.get("sparse")
                else ""
            )
        )
        + (" (registered feedback, one tap update per clock)"
           if plan.get("reg_feedback")
           else "")
        + "\n"
        f"  pipeline: {_pipeline_desc(plan)}\n"
        f"  latency:  {_latency_desc(plan)}\n"
        f"  route pipe: {_pipeline_route_desc(plan)}\n"
        f"  pipe lat:   {_pipe_latency_desc(plan)}\n"
        f"  packed:  {_config_hex(plan)}\n"
        f"  wrote:   {paths['vh']}\n"
        f"           {paths['hex']}\n"
        f"           {paths['map']}\n"
        f"           {paths['bits']} ({layout['config_w']} bits, LSB-first)"
    )


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate a LUT-level soft-FPGA configuration from a JSON netlist spec."
    )
    parser.add_argument("--spec", required=True, help="JSON fabric/netlist spec")
    parser.add_argument("--out", required=True, help="output directory")
    parser.add_argument(
        "--feedforward",
        dest="feedforward",
        action="store_true",
        default=True,
        help="require lower-index-only tile inputs (default; matches FEEDFORWARD=1)",
    )
    parser.add_argument(
        "--no-feedforward",
        dest="feedforward",
        action="store_false",
        help="allow the experimental fully-connected crossbar (FEEDFORWARD=0)",
    )
    parser.add_argument(
        "--pipeline",
        dest="pipeline",
        action="store_true",
        default=False,
        help=(
            "compute latency for the routing-pipelined fabric (PIPELINE=1: one "
            "register per tile output); the packed image is unchanged"
        ),
    )
    parser.add_argument(
        "--sparse",
        dest="sparse",
        action="store_true",
        default=False,
        help=(
            "use sparse/local input routing (SPARSE=1): each tile input sees "
            "external inputs, constants, and the previous --window tiles"
        ),
    )
    parser.add_argument(
        "--geometric",
        dest="geometric",
        action="store_true",
        default=False,
        help=(
            "use the geometric sparse/local window: strictly earlier tiles "
            "within --window Manhattan distance on the snake-mapped grid; "
            "requires --sparse"
        ),
    )
    parser.add_argument(
        "--window",
        dest="window",
        type=int,
        default=4,
        help=(
            "previous tiles visible in linear sparse mode, or Manhattan "
            "radius in geometric mode (default 4)"
        ),
    )
    parser.add_argument(
        "--reg-feedback",
        dest="reg_feedback",
        action="store_true",
        default=False,
        help=(
            "map onto the registered-feedback sequential fabric (REG_FEEDBACK=1): "
            "every tile output is a routing tap, any tap is selectable, cycles are "
            "legal, and the dense pool is used; incompatible with --sparse"
        ),
    )
    parser.add_argument("--quiet", action="store_true", help="only print errors")
    args = parser.parse_args(argv)

    try:
        spec_path = Path(args.spec)
        spec = json.loads(spec_path.read_text())
        plan = build_config(
            spec,
            feedforward=args.feedforward,
            pipeline=args.pipeline,
            sparse=args.sparse,
            window=args.window,
            reg_feedback=args.reg_feedback,
            geometric=args.geometric,
        )
        paths = write_outputs(plan, Path(args.out), str(spec_path))
    except (ConfigError, OSError, json.JSONDecodeError) as exc:
        print(f"gen_fabric_config: error: {exc}", file=sys.stderr)
        return 1

    if not args.quiet:
        print(summary(plan, paths))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
