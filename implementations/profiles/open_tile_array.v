`timescale 1ns/1ps

// =============================================================================
// open_tile_array — column-parallel composition of TILES OpenTile matvec tiles
//
// This is the P3 "fabric scaling" example: TILES independent
// `ternary_matvec_tile` instances driven by one broadcast start/hidden stream,
// with a host-selectable write port and a host-selectable result window. It is
// deliberately a *column-parallel array*, not a general network-on-chip: there
// is no inter-tile data movement, arbitration, or routing. Each tile owns its
// own node_mem and computes its own down-projection slice.
//
// -----------------------------------------------------------------------------
// Streaming / interconnect contract
// -----------------------------------------------------------------------------
// Control
//   * `start` is a one-cycle pulse while `busy = 0`; it is broadcast to every
//     tile at the same edge, so all tiles begin the same pass together.
//   * `done` is a one-cycle pulse asserted when every tile has finished. The
//     array keeps a per-tile done mask and pulses `done` on the cycle the last
//     masked tile reports completion. With equal tiles this is the same cycle
//     for all tiles; the mask also makes a skewed (still homogeneous-shape)
//     completion report correct instead of dropping an early pulse.
//   * `cycles` is a 32-bit counter from the accepted `start` to the last tile's
//     done. It is the maximum of the tiles' own counters (they are equal for
//     equal tiles, so it also equals tile 0's counter), not a sum. The counter
//     stops on the same edge `done` is asserted and is stable until the next
//     start. It is a deterministic simulation metric, not silicon.
//
// Hidden activation stream
//   * `hidden_valid` / `hidden_data` are broadcast to every tile. Each tile
//     consumes the same N INT8 activation beats (one beat per cycle), so the
//     array streams one hidden vector per pass, not one per tile.
//
// Host write port (per-tile local memory)
//   * `wr_tile` selects one tile. `wr_en`, `wr_addr`, and `wr_data` are local
//     to that tile: only the selected tile sees `wr_en`, and its own address
//     space (including its reserved `CFG_ADDR` = {ADDRW{1'b1}}) is written.
//     Other tiles' memories and config words are untouched. A `wr_tile` value
//     >= TILES is a no-op (no tile selected).
//   * Consequently the memory-mapped config word described in
//     `ternary_matvec_tile.v` is per tile: `wr_tile = t, wr_addr = CFG_ADDR`
//     reprograms tile t only.
//
// Result read port
//   * `out_tile` selects one tile and `out_addr` selects one 8-bit result word
//     in that tile's `out` window (rows 0 .. N-1). `out_val` is zero for an
//     `out_tile` value >= TILES. Reads are combinational peeks, as in the tile.
//
// Per-tile runtime op select
//   * `cfg_op` is a packed vector, two bits per tile: tile t uses
//     `cfg_op[2*t +: 2]`. This keeps the tile's existing 2-bit `cfg_op`
//     semantics (00 ternary, 01 binary presence) without a separate port per
//     tile. A valid memory-mapped config word written through the per-tile
//     write port still takes precedence, exactly as in the single tile.
//
// -----------------------------------------------------------------------------
// Work decomposition (what each tile computes)
// -----------------------------------------------------------------------------
//   tile t: gate/act = tern(wu) x hidden              (same wu in every tile)
//           out[t, r] = tern(wd_t) x act              (distinct wd slice per tile)
//
// The array therefore produces TILES*N output rows. The gate projection (and
// its EFF*N weight words) is duplicated in every tile: every tile loads the
// same `wu`, so gate weights cost TILES*EFF*N words of local memory. That
// duplication is the price of keeping this MVP free of inter-tile activation
// exchange; a real NoC/fabric would broadcast or route `act` instead. The down
// projection is partitioned: tile t stores a distinct N*EFF `wd` slice. Total
// local weight words are TILES*2*N*EFF.
//
// Only the column-parallel composition is claimed. There is no cross-tile
// reduction, no router, no shared memory, and no bandwidth/latency claim
// beyond the measured parallel cycle count.
//
// Parameters mirror `ternary_matvec_tile` and are passed through unchanged.
// `TILES` must be >= 1. The selector width is `$clog2(TILES)`, or 1 bit for
// TILES = 1 (where the select inputs are ignored and only tile 0 exists).
// =============================================================================

module open_tile_array #(
    parameter TILES     = 2,     // number of column-parallel tiles (>= 1)
    parameter N         = 16,    // hidden width (per tile)
    parameter EFF       = 8,     // intermediate width (per tile)
    parameter MEM_DEPTH = 256,   // words per tile node_mem (>= 2*N*EFF)
    parameter CAS       = 1,     // node_mem read latency
    parameter ADDRW     = 16,    // node_mem address width
    parameter WIDTH     = 8,     // must be 8 for CU_TYPE 8
    parameter PREFETCH  = 8,     // read-ahead burst length
    parameter MEM_STYLE = 0      // 0: behavioural node_mem, 1: BRAM node_mem_bram
)(
    input  wire                                               clk,
    input  wire                                               rst_n,

    // -- control (broadcast start, all-done completion) --------------------
    input  wire                                               start,
    output wire                                               busy,
    output wire                                               done,
    output wire [31:0]                                        cycles,

    // -- host write port, routed to one tile -------------------------------
    input  wire [((TILES > 1) ? $clog2(TILES) : 1)-1:0]        wr_tile,
    input  wire                                               wr_en,
    input  wire [ADDRW-1:0]                                   wr_addr,
    input  wire [WIDTH-1:0]                                   wr_data,

    // -- hidden activation stream (broadcast to every tile) ----------------
    input  wire                                               hidden_valid,
    input  wire [WIDTH-1:0]                                   hidden_data,

    // -- per-tile runtime op select: tile t uses cfg_op[2*t +: 2] ----------
    input  wire [TILES*2-1:0]                                 cfg_op,

    // -- result window: select one tile, then one row ----------------------
    input  wire [((TILES > 1) ? $clog2(TILES) : 1)-1:0]        out_tile,
    input  wire [7:0]                                         out_addr,
    output wire [WIDTH-1:0]                                   out_val
);

    localparam TILE_SEL_W = (TILES > 1) ? $clog2(TILES) : 1;

    wire [TILES-1:0]        tile_busy;
    wire [TILES-1:0]        tile_done;
    wire [31:0]             tile_cycles [0:TILES-1];
    wire [WIDTH-1:0]        tile_out    [0:TILES-1];

    // Per-tile completion mask. A tile's `done` is a one-cycle pulse; OR-ing
    // it into a sticky mask means the array does not rely on all pulses
    // arriving on the same edge (equal tiles do finish together, but the mask
    // keeps the all-done report honest if a future variant skews).
    reg  [TILES-1:0]        done_seen_r;
    wire [TILES-1:0]        done_next = done_seen_r | tile_done;
    wire                    all_done  = &done_next;
    wire                    all_done_event = all_done && !(&done_seen_r);

    genvar t;
    generate
        for (t = 0; t < TILES; t = t + 1) begin : g_tile
            localparam [TILE_SEL_W-1:0] T_SEL = t;

            // Only the selected tile receives the host write strobe. Its own
            // address space (including CFG_ADDR) is otherwise unchanged.
            wire wr_en_t = wr_en && (wr_tile == T_SEL);

            ternary_matvec_tile #(
                .N(N), .EFF(EFF), .MEM_DEPTH(MEM_DEPTH),
                .CAS(CAS), .ADDRW(ADDRW), .WIDTH(WIDTH),
                .PREFETCH(PREFETCH), .MEM_STYLE(MEM_STYLE)
            ) u_tile (
                .clk(clk), .rst_n(rst_n),
                .start(start), .busy(tile_busy[t]),
                .done(tile_done[t]), .cycles(tile_cycles[t]),
                .wr_en(wr_en_t), .wr_addr(wr_addr), .wr_data(wr_data),
                .hidden_valid(hidden_valid), .hidden_data(hidden_data),
                .cfg_op(cfg_op[2*t +: 2]),
                .out_addr(out_addr), .out_val(tile_out[t]),
                // The array does not expose the per-tile validation peek
                // windows; the self-checking bench reads results through the
                // selected out_tile/out_addr port.
                .dbg_addr(8'h00), .gate_val(), .up_val(), .act_val()
            );
        end
    endgenerate

    // -- all-done / cycle counter -------------------------------------------
    // `done` is asserted on the same cycle the last tile pulses done, matching
    // the tile's own "done while busy still reads high" convention: this edge
    // also stops the counter and drops `busy` in the same clock edge.
    reg        busy_r;
    reg [31:0] cycles_r;

    assign busy = busy_r;
    assign done = all_done_event;
    assign cycles = cycles_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_r      <= 1'b0;
            cycles_r    <= 32'd0;
            done_seen_r <= {TILES{1'b0}};
        end else if (start && !busy_r) begin
            busy_r      <= 1'b1;
            cycles_r    <= 32'd0;
            done_seen_r <= {TILES{1'b0}};
        end else if (busy_r) begin
            cycles_r    <= cycles_r + 32'd1;
            done_seen_r <= done_next;
            if (all_done_event)
                busy_r <= 1'b0;
        end
    end

    // -- result read mux ----------------------------------------------------
    // Combinational peek, one tile selected by out_tile; out_tile values at or
    // above TILES return zero.
    reg [WIDTH-1:0] out_mux;
    integer         oi;
    always @* begin
        out_mux = {WIDTH{1'b0}};
        for (oi = 0; oi < TILES; oi = oi + 1)
            if (out_tile == oi[TILE_SEL_W-1:0])
                out_mux = tile_out[oi];
    end

    assign out_val = out_mux;

endmodule
