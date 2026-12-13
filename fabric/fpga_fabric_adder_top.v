`timescale 1ns/1ps

// =============================================================================
// fpga_fabric_adder_top — fixed-configuration synthesis wrapper for the
// 2x2 LUT fabric mapped to the 2-bit ripple-carry adder.
//
// The configuration comes from the generated adder_2x2.vh localparam vector.
// STATIC_CONFIG = 1 makes Yosys constant-fold the input/output crossbars and
// the LUT truth tables, so an iCE40 mapping reports the configured design.
// This is the "programmable using Verilog" path: change the .vh/image and
// rebuild.  It is not a runtime bitstream loader.
//
// The header declares localparams, so it is included inside the module body.
// Compile/read with an include path that contains the generated header:
//   iverilog -g2005 -I <generated> ...
//   yosys 'read_verilog -I <generated> fabric/lut4_ff.v
//          fabric/fpga_fabric.v fabric/fpga_fabric_adder_top.v'
// =============================================================================
module fpga_fabric_adder_top #(
    parameter PIPELINE = 0
) (
    clk, rst, ext_in, ext_out, tile_out
);

`include "adder_2x2.vh"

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
