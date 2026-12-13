`timescale 1ns/1ps

// =============================================================================
// fpga_fabric_adder_rt_top — runtime-loadable 2x2 LUT fabric wrapper.
//
// Same mapped adder image as fpga_fabric_adder_top.v, but STATIC_CONFIG = 0:
// cfg_in[CONFIG_W-1:0] is a parallel configuration bus latched on cfg_load.
// This wrapper is for measuring/using the fabric's config registers and
// crossbar muxes; the fixed wrapper is the constant-folded mapped design.
//
// FEEDFORWARD defaults to 1 (the PnR-clean runtime fabric).  Set it to 0 to
// synthesize the experimental fully-connected crossbar.
//
// The generated header declares localparams, so it is included inside the
// module body.
// =============================================================================
module fpga_fabric_adder_rt_top #(
    parameter FEEDFORWARD = 1,
    parameter PIPELINE = 0
) (
    clk, rst, ext_in, cfg_in, cfg_load, ext_out, tile_out
);

`include "adder_2x2.vh"

    input  wire                       clk;
    input  wire                       rst;
    input  wire [FABRIC_N_IN-1:0]     ext_in;
    input  wire [FABRIC_CONFIG_W-1:0] cfg_in;
    input  wire                       cfg_load;
    output wire [FABRIC_N_OUT-1:0]    ext_out;
    output wire [FABRIC_NTILES-1:0]   tile_out;

    fpga_fabric #(
        .ROWS(FABRIC_ROWS),
        .COLS(FABRIC_COLS),
        .N_IN(FABRIC_N_IN),
        .N_OUT(FABRIC_N_OUT),
        .CFG_INIT(FABRIC_CONFIG),
        .STATIC_CONFIG(0),
        .FEEDFORWARD(FEEDFORWARD),
        .PIPELINE(PIPELINE)
    ) u_fabric (
        .clk(clk),
        .rst(rst),
        .ext_in(ext_in),
        .cfg_in(cfg_in),
        .cfg_load(cfg_load),
        .ext_out(ext_out),
        .tile_out(tile_out)
    );

endmodule
