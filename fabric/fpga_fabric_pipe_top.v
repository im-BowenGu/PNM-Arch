`timescale 1ns/1ps

// =============================================================================
// fpga_fabric_pipe_top — fixed-configuration wrapper for a pipelined image.
//
// The image is generated from a spec with "register_tiles": true, so every
// tile's cfg[16] bit is 1 and the tile outputs are registered.  STATIC_CONFIG
// = 1 lets Yosys constant-fold the crossbars and the register selects, so an
// iCE40 mapping/route sees the actual pipeline instead of the runtime
// config-blind fabric.  This is the fixed "programmable using Verilog" path,
// not a runtime bitstream loader.
//
// Default header: adder_2x2_pipe.vh (2x2, latency 2).
// Compile with -DFABRIC_PIPE_4X4 for adder4_4x4_pipe.vh (4x4, latency 4).
//
// The header declares localparams, so it is included inside the module body.
// =============================================================================
module fpga_fabric_pipe_top #(
    parameter PIPELINE = 0
) (
    clk, rst, ext_in, ext_out, tile_out
);

`ifdef FABRIC_PIPE_4X4
`include "adder4_4x4_pipe.vh"
`else
`include "adder_2x2_pipe.vh"
`endif

    input  wire                     clk;
    input  wire                     rst;
    input  wire [FABRIC_N_IN-1:0]   ext_in;
    output wire [FABRIC_N_OUT-1:0]  ext_out;
    output wire [FABRIC_NTILES-1:0] tile_out;

    fpga_fabric #(
        .ROWS(FABRIC_ROWS),
        .COLS(FABRIC_COLS),
        .N_IN(FABRIC_N_IN),
        .N_OUT(FABRIC_N_OUT),
        .CFG_INIT(FABRIC_CONFIG),
        .STATIC_CONFIG(1),
        .PIPELINE(PIPELINE)
    ) u_fabric (
        .clk(clk),
        .rst(rst),
        .ext_in(ext_in),
        .cfg_in({FABRIC_CONFIG_W{1'b0}}),
        .cfg_load(1'b0),
        .ext_out(ext_out),
        .tile_out(tile_out)
    );

endmodule
