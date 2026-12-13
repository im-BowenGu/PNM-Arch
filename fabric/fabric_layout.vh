// =============================================================================
// fabric_layout.vh — shared width formulas for the LUT-level fabric modules.
//
// Both fpga_fabric.v and fpga_fabric_serial.v include this file, so the
// configuration width and pool geometry cannot silently drift between the
// parallel fabric and its serial-config wrapper.  The Python generator derives
// the same values in gen_fabric_config.py:fabric_layout(); the unit tests check
// the two implementations agree.
//
//   NTILES      = ROWS * COLS
//   POOL_N      = N_IN + NTILES + 2          (external, tile, zero, one)
//   SEL_W       = max(1, ceil(log2(POOL_N)))
//   POOL_SLOTS  = 2**SEL_W
//   TILE_CFG_W  = 17 + 4*SEL_W               (LUT/FF + four input selects)
//   OUT_CFG_W   = N_OUT * SEL_W
//   CONFIG_W    = NTILES*TILE_CFG_W + OUT_CFG_W
//
// Sparse/local routing (SPARSE=1) replaces the per-tile input mux source with
// a small local pool: external inputs, the previous WINDOW tile outputs in
// feed-forward order (t-1, t-2, ...), then zero and one.  The external output
// mux still uses the full pool and SEL_W.  The sparse input-select width is
//
//   IN_POOL_N   = N_IN + WINDOW + 2
//   IN_SEL_W    = max(1, ceil(log2(IN_POOL_N)))
//   IN_SLOTS    = 2**IN_SEL_W
//   TILE_CFG_W  = 17 + 4*IN_SEL_W
//   CONFIG_W    = NTILES*TILE_CFG_W + OUT_CFG_W
//
// GEOMETRIC=1 (only with SPARSE=1) replaces the linear WINDOW slots with the
// strictly earlier tiles inside a Manhattan-distance window on the snake-mapped
// ROWS x COLS grid.  The number of such tiles varies per tile, so the shared
// pool reserves MAXCAND slots (the maximum over all tiles) and unused slots
// read 0.  See fabric_geometry.vh for the coordinate convention.
//
// SPARSE=0 keeps the original formulas bit-for-bit.
// =============================================================================
`ifndef FABRIC_LAYOUT_VH
`define FABRIC_LAYOUT_VH

`define FABRIC_NTILES(ROWS, COLS) \
    ((ROWS) * (COLS))

`define FABRIC_POOL_N(N_IN, ROWS, COLS) \
    ((N_IN) + `FABRIC_NTILES(ROWS, COLS) + 2)

`define FABRIC_SEL_W(N_IN, ROWS, COLS) \
    ((`FABRIC_POOL_N(N_IN, ROWS, COLS) <= 2) ? 1 : \
     $clog2(`FABRIC_POOL_N(N_IN, ROWS, COLS)))

`define FABRIC_POOL_SLOTS(N_IN, ROWS, COLS) \
    (1 << `FABRIC_SEL_W(N_IN, ROWS, COLS))

`define FABRIC_TILE_CFG_W(N_IN, ROWS, COLS) \
    (17 + 4 * `FABRIC_SEL_W(N_IN, ROWS, COLS))

`define FABRIC_OUT_CFG_W(N_IN, ROWS, COLS, N_OUT) \
    ((N_OUT) * `FABRIC_SEL_W(N_IN, ROWS, COLS))

`define FABRIC_CONFIG_W(N_IN, ROWS, COLS, N_OUT) \
    (`FABRIC_NTILES(ROWS, COLS) * `FABRIC_TILE_CFG_W(N_IN, ROWS, COLS) + \
     `FABRIC_OUT_CFG_W(N_IN, ROWS, COLS, N_OUT))

// Sparse/local routing widths.  The generator's fabric_layout() mirrors these
// formulas and the unit tests compare the two.
`define FABRIC_SPARSE_IN_POOL_N(N_IN, WINDOW) \
    ((N_IN) + (WINDOW) + 2)

`define FABRIC_SPARSE_IN_SEL_W(N_IN, WINDOW) \
    ((`FABRIC_SPARSE_IN_POOL_N(N_IN, WINDOW) <= 2) ? 1 : \
     $clog2(`FABRIC_SPARSE_IN_POOL_N(N_IN, WINDOW)))

`define FABRIC_SPARSE_IN_SLOTS(N_IN, WINDOW) \
    (1 << `FABRIC_SPARSE_IN_SEL_W(N_IN, WINDOW))

`define FABRIC_INPUT_SEL_W(N_IN, ROWS, COLS, SPARSE, WINDOW) \
    ((SPARSE) ? `FABRIC_SPARSE_IN_SEL_W(N_IN, WINDOW) : \
     `FABRIC_SEL_W(N_IN, ROWS, COLS))

`define FABRIC_INPUT_SLOTS(N_IN, ROWS, COLS, SPARSE, WINDOW) \
    ((SPARSE) ? `FABRIC_SPARSE_IN_SLOTS(N_IN, WINDOW) : \
     `FABRIC_POOL_SLOTS(N_IN, ROWS, COLS))

`define FABRIC_TILE_CFG_W_MODE(N_IN, ROWS, COLS, SPARSE, WINDOW) \
    (17 + 4 * `FABRIC_INPUT_SEL_W(N_IN, ROWS, COLS, SPARSE, WINDOW))

`define FABRIC_CONFIG_W_MODE(N_IN, ROWS, COLS, N_OUT, SPARSE, WINDOW) \
    (`FABRIC_NTILES(ROWS, COLS) * \
     `FABRIC_TILE_CFG_W_MODE(N_IN, ROWS, COLS, SPARSE, WINDOW) + \
     `FABRIC_OUT_CFG_W(N_IN, ROWS, COLS, N_OUT))

// Geometric sparse/local routing (GEOMETRIC=1 with SPARSE=1).  MAXCAND is the
// largest number of strictly earlier tiles inside the Manhattan window, from
// the fabric_geometry.vh functions.  The local pool is
//
//   local[0 .. N_IN-1]              ext_in
//   local[N_IN + j]                 the j-th earlier in-window tile, or 0
//   local[N_IN + MAXCAND]           constant 0
//   local[N_IN + MAXCAND + 1]       constant 1
//   [N_IN+MAXCAND+2 .. 2**IN_SEL_W-1] reserved, reads 0
//
// so the local pool width is N_IN + MAXCAND + 2, matching the generator.
`define FABRIC_GEO_IN_POOL_N(N_IN, MAXCAND) \
    ((N_IN) + (MAXCAND) + 2)

`define FABRIC_GEO_IN_SEL_W(N_IN, MAXCAND) \
    ((`FABRIC_GEO_IN_POOL_N(N_IN, MAXCAND) <= 2) ? 1 : \
     $clog2(`FABRIC_GEO_IN_POOL_N(N_IN, MAXCAND)))

`define FABRIC_GEO_IN_SLOTS(N_IN, MAXCAND) \
    (1 << `FABRIC_GEO_IN_SEL_W(N_IN, MAXCAND))

`endif
