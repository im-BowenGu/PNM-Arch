`timescale 1ns/1ps

// =============================================================================
// fpga_fabric_regfb_top — fixed-configuration wrapper for a REG_FEEDBACK=1
// (registered-feedback sequential) image.
//
// The image comes from the generated counter4_4x4_regfb.vh or
// fsm3_4x4_regfb.vh header.  STATIC_CONFIG = 1 lets Yosys constant-fold the
// crossbars, LUTs, and tap registers, so an iCE40 mapping/route sees the mapped
// sequential design instead of the runtime config-blind fabric.  REG_FEEDBACK =
// 1 makes every tile output enter the routing pool through a register (tap_q),
// which is where the counter/FSM state lives (tile cfg[16]=0).  This is the
// fixed "programmable using Verilog" path, not a runtime bitstream loader.
//
// Default header: counter4_4x4_regfb.vh (4-bit binary counter, 4 outputs).
// Compile with -DFABRIC_REGFB_FSM for fsm3_4x4_regfb.vh (2-bit mod-3 FSM,
// 2 outputs).
//
// The header declares localparams, so it is included inside the module body.
// =============================================================================
module fpga_fabric_regfb_top (
    clk, rst, ext_in, ext_out, tile_out
);

`ifdef FABRIC_REGFB_FSM
`include "fsm3_4x4_regfb.vh"
`else
`include "counter4_4x4_regfb.vh"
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
        .FEEDFORWARD(0),
        .PIPELINE(0),
        .SPARSE(0),
        .WINDOW(4),
        .REG_FEEDBACK(1)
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
