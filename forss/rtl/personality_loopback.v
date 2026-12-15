`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// personality_loopback - minimal FORSS personality example (v0 skeleton)
//
// A tiny personality that:
// - asserts pers_ready after reset release,
// - exposes a fixed ident word,
// - loopbacks fabric ingress to egress when pers_enable is high,
// - asserts pers_fault only when an explicit fault_strobe input is seen.
//
// This is not a compute personality; it exists to exercise the node-shell slot
// boundary and lifecycle.
// -----------------------------------------------------------------------------

module personality_loopback #(
    parameter [31:0] PERSONALITY_IDENT = 32'h4C4F_4F50  // "LOOP"
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,

    output reg         ready,
    output wire [31:0] ident,
    output reg         fault,

    // Fabric ingress (from shell)
    input  wire [7:0]  fab_in_data,
    input  wire        fab_in_valid,
    input  wire        fab_in_sop,
    input  wire        fab_in_eop,
    output wire        fab_in_ready,
    input  wire [1:0]  fab_in_vc,

    // Fabric egress (to shell)
    output wire [7:0]  fab_out_data,
    output wire        fab_out_valid,
    output wire        fab_out_sop,
    output wire        fab_out_eop,
    input  wire        fab_out_ready,
    output wire [1:0]  fab_out_vc,

    // Test hook: force a fault pulse.
    input  wire        fault_strobe
);

    assign ident = PERSONALITY_IDENT;

    // Loopback is purely combinational when enabled; when disabled it holds off.
    assign fab_out_data  = fab_in_data;
    assign fab_out_valid = fab_in_valid && enable;
    assign fab_out_sop   = fab_in_sop;
    assign fab_out_eop   = fab_in_eop;
    assign fab_out_vc    = fab_in_vc;
    assign fab_in_ready  = fab_out_ready && enable;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ready <= 1'b0;
            fault <= 1'b0;
        end else begin
            ready <= 1'b1;
            if (fault_strobe)
                fault <= 1'b1;
            else
                fault <= 1'b0;
        end
    end

endmodule
