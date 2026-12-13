`timescale 1ns/1ps

// =============================================================================
// fpga_fabric_serial — serial-configuration wrapper around fpga_fabric.
//
// This is a simple shift-register loader, not a vendor-compatible FPGA
// bitstream engine.  It adds the configuration path an FPGA would have (a clock
// plus a few config pins) to the same LUT4+FF fabric.  The primitive
// fpga_fabric keeps its parallel cfg_in bus; this wrapper drives that bus from
// a CONFIG_W-bit shift register.
//
// Serial contract:
//
//   * CONFIG_W is derived from the same fabric_layout.vh formulas used by
//     fpga_fabric.v, so the shift-register width and the fabric bus cannot
//     silently disagree.
//   * While cfg_shift is high, one bit is sampled on each posedge clk and the
//     register shifts right:
//
//         shift_q <= {cfg_sdata, shift_q[CONFIG_W-1:1]}
//
//     The first bit shifted in therefore ends up in shift_q[0] (the config
//     LSB) after CONFIG_W clocks: the stream is **LSB-first**, matching the
//     bitstream.hex file emitted by gen_fabric_config.py (line i is config bit
//     i, with line 0 sent first).
//   * After all CONFIG_W bits are in, drive cfg_shift low and pulse cfg_load
//     high for exactly one clk edge.  fpga_fabric latches the whole shift
//     register into its config register atomically on that edge.  Do not shift
//     and load on the same clock edge; the load samples the old shift value.
//   * rst is synchronous.  It clears the shift register here and, through the
//     fabric's own synchronous reset, clears the fabric configuration.
//   * Configuration is not loaded automatically: after reset the fabric is
//     unprogrammed (all selectors zero) until a complete bitstream is shifted
//     and loaded.  An incomplete or extra-shifted stream loads whatever the
//     register currently holds; the simple loader has no frame counter or
//     checksum.
//
// Inputs:  clk, rst, cfg_sdata, cfg_shift, cfg_load, ext_in[N_IN-1:0]
// Outputs: ext_out[N_OUT-1:0]
//
// The fabric's tile_out debug port is intentionally not exported here; this
// wrapper exposes only the external fabric outputs.
// =============================================================================
`include "fabric_layout.vh"

module fpga_fabric_serial (
    clk, rst,
    cfg_sdata, cfg_shift, cfg_load,
    ext_in, ext_out
);

    parameter ROWS = 2;
    parameter COLS = 2;
    parameter N_IN = 5;
    parameter N_OUT = 3;

    // Same default as fpga_fabric.v: feed-forward routing is the PnR-clean DAG.
    parameter FEEDFORWARD = 1;

    // Passed through to fpga_fabric.  PIPELINE=1 registers every inter-tile
    // route; the serial configuration image is identical either way.
    parameter PIPELINE = 0;

    // Sparse/local input routing.  SPARSE=1 changes the per-tile input-select
    // width (and therefore CONFIG_W); WINDOW is the number of previous tile
    // outputs each tile input may observe.  SPARSE=0 is the default and keeps
    // the original image width bit-for-bit.
    parameter SPARSE = 0;
    parameter WINDOW = 4;

    // Geometric sparse/local window.  Passed through to fpga_fabric: with
    // SPARSE=1 and GEOMETRIC=1 the per-tile local pool contains the strictly
    // earlier tiles inside Manhattan distance WINDOW on the snake-mapped grid.
    // This is an elaboration choice, not a configuration bit; the shift-register
    // width changes only because the generated image width changes.
    parameter GEOMETRIC = 0;

    // Registered-feedback sequential mode.  Passed through to fpga_fabric:
    // every tile output is registered in a routing tap, any tap is selectable
    // (no feed-forward mask / sparse window), and one clock advances one tap
    // update.  It implies registered routing (supersedes PIPELINE) and reuses
    // the dense pool layout, so the packed image and CONFIG_W are unchanged.
    parameter REG_FEEDBACK = 0;

    localparam NTILES = `FABRIC_NTILES(ROWS, COLS);
    localparam SEL_W = `FABRIC_SEL_W(N_IN, ROWS, COLS);
    localparam EFF_SPARSE = (SPARSE && !REG_FEEDBACK);
    localparam GEO_ACTIVE = (SPARSE && GEOMETRIC && !REG_FEEDBACK);

    // Same constant snake-grid helpers and width formulas as fpga_fabric.v.
    `include "fabric_geometry.vh"

    localparam GEO_MAX_CAND = GEO_ACTIVE ? fabric_geo_max_count(0) : 0;
    localparam GEO_IN_SEL_W = `FABRIC_GEO_IN_SEL_W(N_IN, GEO_MAX_CAND);
    localparam IN_SEL_W = !EFF_SPARSE
        ? `FABRIC_SEL_W(N_IN, ROWS, COLS)
        : (GEO_ACTIVE ? GEO_IN_SEL_W : `FABRIC_SPARSE_IN_SEL_W(N_IN, WINDOW));
    localparam TILE_CFG_W = 17 + 4 * IN_SEL_W;
    localparam CONFIG_W = NTILES * TILE_CFG_W + N_OUT * SEL_W;

    input  wire                 clk;
    input  wire                 rst;
    input  wire                 cfg_sdata;
    input  wire                 cfg_shift;
    input  wire                 cfg_load;
    input  wire [N_IN-1:0]      ext_in;
    output wire [N_OUT-1:0]     ext_out;

    // LSB-first shift register: the first bit received becomes config bit 0.
    reg [CONFIG_W-1:0] shift_q;
    always @(posedge clk) begin
        if (rst)
            shift_q <= {CONFIG_W{1'b0}};
        else if (cfg_shift)
            shift_q <= {cfg_sdata, shift_q[CONFIG_W-1:1]};
    end

    // The load is passed through to the fabric's atomic config register.  The
    // loader must deassert cfg_shift before asserting cfg_load.
    fpga_fabric #(
        .ROWS(ROWS),
        .COLS(COLS),
        .N_IN(N_IN),
        .N_OUT(N_OUT),
        .CFG_INIT(0),
        .STATIC_CONFIG(0),
        .FEEDFORWARD(FEEDFORWARD),
        .PIPELINE(PIPELINE),
        .SPARSE(SPARSE),
        .WINDOW(WINDOW),
        .GEOMETRIC(GEOMETRIC),
        .REG_FEEDBACK(REG_FEEDBACK)
    ) u_fabric (
        .clk(clk),
        .rst(rst),
        .ext_in(ext_in),
        .cfg_in(shift_q),
        .cfg_load(cfg_load),
        .ext_out(ext_out),
        .tile_out()
    );

endmodule
