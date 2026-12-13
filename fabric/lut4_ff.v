`timescale 1ns/1ps

// =============================================================================
// lut4_ff — 4-input look-up table with an optional registered output.
//
// Configuration word (17 bits, supplied by the fabric's config bus):
//
//   cfg[15:0]  LUT truth table.  For input index k = {i[3],i[2],i[1],i[0]},
//              cfg[k] is the combinational result.  i[3] is the MSB.
//   cfg[16]    0 = combinational output (cfg[k] directly),
//              1 = registered output (q <= cfg[k] on posedge clk).
//
// reset is synchronous and clears the register to 0.  When cfg[16] = 0 the
// register is unused; synthesis removes it for a fixed combinational mapping.
//
// This is a LUT primitive for fabric/fpga_fabric.v, not a stand-alone FPGA
// logic cell: there is no carry chain, no distributed RAM mode, and no
// per-LUT initialization beyond the 16 configuration bits.
// =============================================================================
module lut4_ff (
    input  wire        clk,
    input  wire        rst,
    input  wire [3:0]  i,    // i[3] is the truth-table MSB
    input  wire [16:0] cfg,  // {registered_output, lut[15:0]}
    output wire        o
);

    // Variable bit-select of the 16-bit truth table.  In a fixed configuration
    // Yosys constant-folds this to the selected LUT function.
    wire lut_o = cfg[i];

    reg q;
    always @(posedge clk) begin
        if (rst)
            q <= 1'b0;
        else
            q <= lut_o;
    end

    assign o = cfg[16] ? q : lut_o;

endmodule
