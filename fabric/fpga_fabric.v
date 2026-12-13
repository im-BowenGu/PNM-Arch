`timescale 1ns/1ps

// =============================================================================
// fpga_fabric — small hand-mapped LUT-level soft FPGA fabric.
//
// This is a deliberately small LUT4+FF fabric: ROWS*COLS tiles, each with
// four inputs selected from one shared pool of sources.  It is *not* a
// commercial-style FPGA with sparse switchboxes/connection blocks, and it is
// *not* a general Verilog-to-bitstream flow.
//
// FEEDFORWARD = 1 (default) makes the routing graph a DAG by construction:
// tile t's input muxes may select external inputs, constants, and tile outputs
// with index u < t only (pool index N_IN+u).  Higher-index tile outputs are
// forced to 0 for that tile's mux, so no runtime configuration can create a
// combinational loop.  This is what makes the runtime fabric place-and-route
// clean.  FEEDFORWARD = 0 keeps the legacy fully-connected crossbar as an
// explicit experimental mode; the mapper must then keep the selected graph
// acyclic, and the unrestricted hardware is not PnR-clean.
//
// Pool (index order; see gen_fabric_config.py and fabric/README.md):
//
//   [0 .. N_IN-1]              ext_in
//   [N_IN .. N_IN+NTILES-1]    tile_out (tile t at N_IN+t)
//   [N_IN+NTILES]              constant 0
//   [N_IN+NTILES+1]            constant 1
//   [POOL_N .. 2**SEL_W-1]     reserved, reads 0
//
// SPARSE = 0 (default) keeps that one shared pool and the feed-forward mask.
// SPARSE = 1 replaces each tile's input mux source with a small local pool
// (a simplified connection block / switchbox stand-in, not a commercial
// FPGA switchbox):
//
//   local[0 .. N_IN-1]              ext_in
//   local[N_IN + w]                 tile_out[t-1-w], w = 0..WINDOW-1
//                                   (the WINDOW previous tiles; a slot whose
//                                   index is negative reads 0)
//   local[N_IN + WINDOW]            constant 0
//   local[N_IN + WINDOW + 1]        constant 1
//   [N_IN+WINDOW+2 .. 2**IN_SEL_W-1] reserved, reads 0
//
// The default window is linear in feed-forward tile index, not a Manhattan or
// geometric placement rule.  The external output mux still reads the full
// shared pool with SEL_W bits, so outputs may observe any tile.
//
// GEOMETRIC = 1 (only meaningful with SPARSE = 1) replaces the linear window
// with a Manhattan-distance window on the snake-mapped ROWS x COLS grid.  Tile
// index t maps to (t/COLS, col) where col runs left-to-right on even rows and
// right-to-left on odd rows (see fabric_geometry.vh).  A tile's local pool now
// contains every strictly earlier tile u < t with Manhattan distance <= WINDOW,
// in increasing-u order, followed by zero and one.  The earlier-tile filter is
// deliberate: the Manhattan neighbourhood can include later tiles, so keeping
// only u < t preserves the feed-forward DAG property.  The number of earlier
// in-window tiles varies per tile; the pool reserves the maximum (MAXCAND)
// slots and unused slots read 0.  GEOMETRIC is an elaboration mode, not a
// configuration bit.  REG_FEEDBACK=1 supersedes both SPARSE and GEOMETRIC and
// uses the dense pool.  The external output mux still reads the full shared
// pool with SEL_W bits.
//
// Configuration (parallel bus, latched when cfg_load is high; synchronous
// reset clears it):
//
//   IN_SEL_W = SPARSE ? clog2(N_IN + WINDOW + 2) : SEL_W
//   CONFIG_W = NTILES*(17 + 4*IN_SEL_W) + N_OUT*SEL_W
//
//   tile t slice cfg[t*TILE_CFG_W +: TILE_CFG_W]:
//     [15:0]                       LUT truth table
//     [16]                         1 = registered LUT output, 0 = combinational
//     [16 + 1 + k*IN_SEL_W +: IN_SEL_W]  source select for tile input k
//                                        (SPARSE=1: local-pool index)
//
//   output mux after the tile slices:
//     [o*SEL_W +: SEL_W]           source select for ext_out[o]
//
// SPARSE is only combinationally meaningful with feed-forward ordering: the
// local pool contains only lower-index tiles, so SPARSE=1 implies the DAG
// property and the FEEDFORWARD parameter is ignored.  SPARSE=1 with
// FEEDFORWARD=0 is not a supported combination (the generator rejects it);
// PIPELINE and STATIC_CONFIG compose normally.
//
// REG_FEEDBACK = 1 (default 0) is the sequential/state mode.  Every tile output
// is registered into a routing tap (tap_q[t] <= tile_out[t], synchronous
// reset), and the pool's tile slots are driven by tap_q.  A tile input may then
// select any tap, including its own and higher-index taps, plus external inputs
// and constants: there is no feed-forward mask, sparse window, or geometric
// window.  Because
// every tile-to-tile path passes through tap_q, the combinational routing graph
// stays acyclic for every configuration image, even though the tile dependency
// graph may contain cycles.  One clock advances one tap update.  REG_FEEDBACK
// implies registered routing and supersedes PIPELINE; SPARSE is ignored in this
// mode.  It reuses the dense pool layout, so CONFIG_W and packed images match
// the dense (SPARSE=0) specs.  REG_FEEDBACK is an elaboration mode, not a
// configuration bit.
//
// STATIC_CONFIG = 1 ignores cfg_in/cfg_load and uses CFG_INIT as the fixed
// configuration.  That is the mode used by the synthesis wrapper: Yosys can
// constant-fold the crossbar and LUTs, so the reported cells are the mapped
// design, not the cost of a runtime-programmable fabric.  STATIC_CONFIG = 0 is
// the runtime-loadable fabric exercised by the testbench.
//
// Honest limits: single clock, no carry chain, no block RAM, no I/O blocks, no
// per-tile reset, and no vendor bitstream format.  The primitive config port is
// parallel; fpga_fabric_serial.v wraps this module with a simple shift-register
// serial loader over the same parallel bus.
// =============================================================================
`include "fabric_layout.vh"

module fpga_fabric (clk, rst, ext_in, cfg_in, cfg_load, ext_out, tile_out);

    parameter ROWS = 2;
    parameter COLS = 2;
    parameter N_IN = 5;
    parameter N_OUT = 3;

    // CFG_INIT is deliberately untyped: callers pass a sized localparam from
    // the generated .vh, or leave the default 0.
    parameter CFG_INIT = 0;

    // 0 = runtime cfg_in/cfg_load, 1 = fixed CFG_INIT (synthesis mapping).
    parameter STATIC_CONFIG = 0;

    // 1 = feed-forward routing (tile t sees only lower-index tile outputs),
    //     so the combinational routing graph is a DAG for every config image.
    //     0 = legacy fully-connected crossbar (experimental, not PnR-clean).
    parameter FEEDFORWARD = 1;

    // 1 = routing pipeline: register every tile output in the inter-tile
    //     routing path (pipe_q[t] <= tile_out[t]) and drive the routing pool's
    //     tile-output slots from pipe_q instead of tile_out.  A downstream
    //     tile therefore never sees another tile's LUT/FF output
    //     combinationally.  External inputs and constants stay selectable and
    //     unregistered; external outputs remain muxes over the same pool, so an
    //     output that selects a tile is registered (pipe_q) while one that
    //     selects an external input/constant is combinational.
    //     0 = the original combinational routing path (default).
    //
    // PIPELINE is an elaboration choice, not a configuration bit: the packed
    // image and CONFIG_W are identical for both variants.
    parameter PIPELINE = 0;

    // 1 = sparse/local input routing: each tile input mux observes only
    //     external inputs, the previous WINDOW tile outputs, and constants.
    //     0 = the original shared-pool crossbar (default; bit-identical image
    //     layout).  SPARSE=1 implies feed-forward ordering and ignores
    //     FEEDFORWARD.
    parameter SPARSE = 0;

    // Number of previous tile outputs visible to each tile input mux when
    // SPARSE=1.  Ignored when SPARSE=0.  Must be >= 1.  With GEOMETRIC=1 this
    // is the Manhattan-distance radius instead of a linear tile count.
    parameter WINDOW = 4;

    // 1 = geometric local window: with SPARSE=1, each tile input may select
    //     strictly earlier tiles within Manhattan distance WINDOW on the
    //     snake-mapped ROWS x COLS grid, plus external inputs and constants.
    //     The earlier-tile filter keeps the routing DAG.  Ignored unless
    //     SPARSE=1, and superseded by REG_FEEDBACK=1.  This is an elaboration
    //     choice, not a configuration bit; the generator emits matching images.
    //     0 = the linear previous-WINDOW-tiles rule (default).
    parameter GEOMETRIC = 0;

    // 1 = registered-feedback sequential mode: register every tile output into
    //     a routing tap and drive the pool's tile slots from that tap, with no
    //     feed-forward mask and no sparse window.  Any tile may select any tap,
    //     so a configuration may contain a tile-graph cycle; the tap registers
    //     make it a one-clock-per-update sequential circuit.  This mode implies
    //     registered routing (it supersedes PIPELINE) and ignores SPARSE.  It
    //     reuses the dense pool layout, so CONFIG_W is unchanged.
    //     0 = the combinational feed-forward / sparse / crossbar modes (default).
    parameter REG_FEEDBACK = 0;

    // Widths come from the shared fabric_layout.vh macros, not a local copy.
    localparam NTILES = `FABRIC_NTILES(ROWS, COLS);
    localparam POOL_N = `FABRIC_POOL_N(N_IN, ROWS, COLS);
    localparam SEL_W = `FABRIC_SEL_W(N_IN, ROWS, COLS);
    localparam POOL_SLOTS = `FABRIC_POOL_SLOTS(N_IN, ROWS, COLS);
    localparam POOL_PAD = POOL_SLOTS - POOL_N;
    localparam LUT_CFG_W = 17;
    // REG_FEEDBACK reuses the dense pool and ignores the sparse/geometric window.
    localparam EFF_SPARSE = (SPARSE && !REG_FEEDBACK);
    localparam GEO_ACTIVE = (SPARSE && GEOMETRIC && !REG_FEEDBACK);

    // Constant snake-grid helpers (rows, columns, Manhattan window).
    `include "fabric_geometry.vh"

    localparam GEO_MAX_CAND = GEO_ACTIVE ? fabric_geo_max_count(0) : 0;
    localparam GEO_IN_POOL_N = `FABRIC_GEO_IN_POOL_N(N_IN, GEO_MAX_CAND);
    localparam GEO_IN_SEL_W = `FABRIC_GEO_IN_SEL_W(N_IN, GEO_MAX_CAND);
    localparam GEO_IN_SLOTS = `FABRIC_GEO_IN_SLOTS(N_IN, GEO_MAX_CAND);
    localparam IN_POOL_N = GEO_ACTIVE
        ? GEO_IN_POOL_N : `FABRIC_SPARSE_IN_POOL_N(N_IN, WINDOW);
    localparam IN_SEL_W = !EFF_SPARSE
        ? `FABRIC_SEL_W(N_IN, ROWS, COLS)
        : (GEO_ACTIVE ? GEO_IN_SEL_W : `FABRIC_SPARSE_IN_SEL_W(N_IN, WINDOW));
    localparam IN_SLOTS = !EFF_SPARSE
        ? `FABRIC_POOL_SLOTS(N_IN, ROWS, COLS)
        : (GEO_ACTIVE ? GEO_IN_SLOTS : `FABRIC_SPARSE_IN_SLOTS(N_IN, WINDOW));
    localparam SPARSE_POOL_N = GEO_ACTIVE
        ? IN_POOL_N : `FABRIC_SPARSE_IN_POOL_N(N_IN, WINDOW);
    localparam SPARSE_PAD = IN_SLOTS - SPARSE_POOL_N;
    localparam TILE_CFG_W = LUT_CFG_W + 4 * IN_SEL_W;
    localparam OUT_CFG_W = `FABRIC_OUT_CFG_W(N_IN, ROWS, COLS, N_OUT);
    localparam CONFIG_W = NTILES * TILE_CFG_W + OUT_CFG_W;

    localparam [CONFIG_W-1:0] CFG_INIT_V = CFG_INIT;

    // Per-tile feed-forward mask: clear the pool bits for this tile and every
    // higher-index tile output.  External inputs, constants, and lower-index
    // tile outputs remain selectable.  With FEEDFORWARD = 0 the mask is unused
    // and the full crossbar is preserved.
    function [POOL_SLOTS-1:0] feedforward_mask;
        input integer owner;
        integer u;
        begin
            feedforward_mask = {POOL_SLOTS{1'b1}};
            for (u = owner; u < NTILES; u = u + 1)
                feedforward_mask[N_IN + u] = 1'b0;
        end
    endfunction

    input  wire                 clk;
    input  wire                 rst;
    input  wire [N_IN-1:0]      ext_in;
    input  wire [CONFIG_W-1:0]  cfg_in;
    input  wire                 cfg_load;
    output wire [N_OUT-1:0]     ext_out;
    output wire [NTILES-1:0]    tile_out;

    // ------------------------------------------------------------------
    // Configuration register.  Reset clears the fabric to a safe state;
    // a cfg_load edge replaces the whole image atomically.
    // ------------------------------------------------------------------
    reg [CONFIG_W-1:0] cfg_q;
    always @(posedge clk) begin
        if (rst)
            cfg_q <= {CONFIG_W{1'b0}};
        else if (cfg_load)
            cfg_q <= cfg_in;
    end

    wire [CONFIG_W-1:0] cfg = STATIC_CONFIG ? CFG_INIT_V : cfg_q;

    // ------------------------------------------------------------------
    // Routing registers.  In REG_FEEDBACK=1 every tile output is captured by
    // tap_q and the pool's tile-output slots are driven by tap_q; a tile may
    // select any tap (including its own), so state lives in the taps and the
    // tile graph may be cyclic.  In PIPELINE=1 the same slots are driven by
    // pipe_q, but the tile input routing keeps the feed-forward mask.  With
    // neither, tile outputs reach the pool combinationally.  The tile_out debug
    // port always exposes the raw tile outputs (LUT or that tile's own FF); it
    // is not part of the inter-tile route.  Reset clears all route registers.
    // ------------------------------------------------------------------
    wire [NTILES-1:0] route_tile_out;

    generate
        if (REG_FEEDBACK) begin : g_route_regfb
            reg [NTILES-1:0] tap_q;
            always @(posedge clk) begin
                if (rst)
                    tap_q <= {NTILES{1'b0}};
                else
                    tap_q <= tile_out;
            end
            assign route_tile_out = tap_q;
        end else if (PIPELINE) begin : g_route_pipe
            reg [NTILES-1:0] pipe_q;
            always @(posedge clk) begin
                if (rst)
                    pipe_q <= {NTILES{1'b0}};
                else
                    pipe_q <= tile_out;
            end
            assign route_tile_out = pipe_q;
        end else begin : g_route_comb
            assign route_tile_out = tile_out;
        end
    endgenerate

    // ------------------------------------------------------------------
    // The shared source pool.  Reserved selector codes read 0 because the
    // pool vector is padded up to 2**SEL_W entries.  Each tile applies its
    // feed-forward mask to this pool before muxing.
    // ------------------------------------------------------------------
    wire [POOL_SLOTS-1:0] pool;
    assign pool = { {POOL_PAD{1'b0}}, 1'b1, 1'b0, route_tile_out, ext_in };

    genvar t, k, o, w, j;
    generate
        for (t = 0; t < NTILES; t = t + 1) begin : g_tile
            wire [TILE_CFG_W-1:0] tcfg;
            assign tcfg = cfg[t*TILE_CFG_W +: TILE_CFG_W];

            wire [3:0] tin;

            if (EFF_SPARSE) begin : g_sparse
                if (GEO_ACTIVE) begin : g_geo
                    // Geometric local window: the strictly earlier tiles inside
                    // Manhattan distance WINDOW, in increasing tile-index order.
                    // Slot j is unused (reads 0) when the tile has fewer than
                    // j+1 in-window predecessors.  The u < t filter keeps the
                    // routing graph a DAG.
                    wire [GEO_MAX_CAND-1:0] geo_window;
                    for (j = 0; j < GEO_MAX_CAND; j = j + 1) begin : g_geo_slot
                        localparam integer SRC = fabric_geo_tap(t, j);
                        if (SRC >= 0)
                            assign geo_window[j] = route_tile_out[SRC];
                        else
                            assign geo_window[j] = 1'b0;
                    end

                    wire [IN_SLOTS-1:0] geo_pool;
                    assign geo_pool = {
                        {SPARSE_PAD{1'b0}}, 1'b1, 1'b0, geo_window, ext_in
                    };

                    for (k = 0; k < 4; k = k + 1) begin : g_in
                        wire [IN_SEL_W-1:0] sel;
                        assign sel = tcfg[LUT_CFG_W + k*IN_SEL_W +: IN_SEL_W];
                        assign tin[k] = geo_pool[sel];
                    end
                end else begin : g_linear
                    // Linear local window: previous WINDOW tiles in feed-forward
                    // order.  Negative source indices read 0.  The slot order is
                    // ext_in, t-1, t-2, ..., zero, one, then reserved pad.
                    wire [WINDOW-1:0] sparse_window;
                    for (w = 0; w < WINDOW; w = w + 1) begin : g_win
                        if (t - 1 - w >= 0)
                            assign sparse_window[w] = route_tile_out[t - 1 - w];
                        else
                            assign sparse_window[w] = 1'b0;
                    end

                    wire [IN_SLOTS-1:0] sparse_pool;
                    assign sparse_pool = {
                        {SPARSE_PAD{1'b0}}, 1'b1, 1'b0, sparse_window, ext_in
                    };

                    for (k = 0; k < 4; k = k + 1) begin : g_in
                        wire [IN_SEL_W-1:0] sel;
                        assign sel = tcfg[LUT_CFG_W + k*IN_SEL_W +: IN_SEL_W];
                        assign tin[k] = sparse_pool[sel];
                    end
                end
            end else begin : g_dense
                wire [POOL_SLOTS-1:0] tile_pool;
                localparam [POOL_SLOTS-1:0] FF_MASK = feedforward_mask(t);
                // REG_FEEDBACK removes the mask: the pool's tile slots are the
                // registered taps, so even a self or higher-index tap is a
                // legal sequential input.
                assign tile_pool = (FEEDFORWARD && !REG_FEEDBACK)
                    ? (pool & FF_MASK) : pool;

                for (k = 0; k < 4; k = k + 1) begin : g_in
                    wire [SEL_W-1:0] sel;
                    assign sel = tcfg[LUT_CFG_W + k*SEL_W +: SEL_W];
                    assign tin[k] = tile_pool[sel];
                end
            end

            lut4_ff u_lut (
                .clk(clk),
                .rst(rst),
                .i(tin),
                .cfg(tcfg[LUT_CFG_W-1:0]),
                .o(tile_out[t])
            );
        end

        for (o = 0; o < N_OUT; o = o + 1) begin : g_out
            wire [SEL_W-1:0] sel;
            assign sel = cfg[NTILES*TILE_CFG_W + o*SEL_W +: SEL_W];
            assign ext_out[o] = pool[sel];
        end
    endgenerate

endmodule
