`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric_regfb_serial — self-checking bench for the REG_FEEDBACK=1
// (registered-feedback sequential) fabric.
//
// Unlike the combinational and routing-pipeline benches, the state here lives
// in the routing taps (tap_q[t] <= tile_out[t]), not in cfg[16] tile FFs.  The
// packed image is a normal dense image; REG_FEEDBACK=1 is an elaboration choice
// of fpga_fabric.v.  Every tile output enters the pool through a tap register,
// so a tile may select its own or a higher-index tap.  After synchronous reset
// all taps are zero and there is no seed/load port.
//
// The same source drives two configurations, selected at compile time:
//
//   default        counter4_4x4_regfb.vh  free-running 4-bit binary counter
//   -DREGFB_FSM    fsm3_4x4_regfb.vh      two-bit mod-3 FSM (00->10->01->00)
//
// The bench shifts the LSB-first bitstream in, pulses cfg_load, then checks one
// state per clock against a cycle-by-cycle oracle.  The counter is checked for
// 20 updates (wrapping through zero) and the FSM for 9 (three full cycles).  A
// stall/lockup check fails if two consecutive states are equal, and a watchdog
// turns a hang into a timeout.  $fatal on any mismatch, stall, or timeout.
//
// Bitstream path: +bitstream=/path/to/bitstream.hex (default: bitstream.hex in
// the simulation working directory).
//
// Compile (from the repository root; GEN is the generator output directory):
//   iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_regfb.vvp \
//     fabric/tb_fpga_fabric_regfb_serial.v fabric/fpga_fabric_serial.v \
//     fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_regfb.vvp +bitstream="$GEN/bitstream.hex"
// =============================================================================
module tb_fpga_fabric_regfb_serial;

`ifdef REGFB_FSM
`include "fsm3_4x4_regfb.vh"
`else
`include "counter4_4x4_regfb.vh"
`endif

    // Number of state updates to check (cycle 0 is the post-load state).  The
    // counter wraps after 16 updates; 20 proves the wrap and no stall.
`ifdef REGFB_FSM
    localparam integer CHECKS = 9;
`else
    localparam integer CHECKS = 20;
`endif

    initial begin
        if (FABRIC_REG_FEEDBACK !== 1)
            $fatal(1, "header is not a registered-feedback image: FABRIC_REG_FEEDBACK=%0d",
                   FABRIC_REG_FEEDBACK);
        if (FABRIC_SEQ_PERIOD !== 1)
            $fatal(1, "registered-feedback bench needs FABRIC_SEQ_PERIOD=1, got %0d",
                   FABRIC_SEQ_PERIOD);
        if (FABRIC_ROWS !== 4 || FABRIC_COLS !== 4)
            $fatal(1, "bench expects a 4x4 header, got %0dx%0d",
                   FABRIC_ROWS, FABRIC_COLS);
`ifdef REGFB_FSM
        if (FABRIC_N_OUT !== 2)
            $fatal(1, "FSM header must have 2 outputs, got %0d", FABRIC_N_OUT);
`else
        if (FABRIC_N_OUT !== 4)
            $fatal(1, "counter header must have 4 outputs, got %0d", FABRIC_N_OUT);
`endif
    end

    reg clk = 1'b0;
    reg rst = 1'b1;

    reg cfg_sdata = 1'b0;
    reg cfg_shift = 1'b0;
    reg cfg_load = 1'b0;

    reg [FABRIC_N_IN-1:0] ext_in = {FABRIC_N_IN{1'b0}};
    wire [FABRIC_N_OUT-1:0] ext_out;

    fpga_fabric_serial #(
        .ROWS(FABRIC_ROWS),
        .COLS(FABRIC_COLS),
        .N_IN(FABRIC_N_IN),
        .N_OUT(FABRIC_N_OUT),
        .FEEDFORWARD(0),
        .PIPELINE(0),
        .SPARSE(0),
        .WINDOW(4),
        .REG_FEEDBACK(1)
    ) dut (
        .clk(clk),
        .rst(rst),
        .cfg_sdata(cfg_sdata),
        .cfg_shift(cfg_shift),
        .cfg_load(cfg_load),
        .ext_in(ext_in),
        .ext_out(ext_out)
    );

    always #5 clk = ~clk;

    reg [0:0] bitstream [0:FABRIC_CONFIG_W-1];
    reg [1023:0] bitfile;

    integer errors;
    integer checks;
    integer cycle;
    integer shift_i;
    integer prev_value;
    integer value;
    integer observed [0:CHECKS];

    // Pack the external outputs into one integer, bit 0 = first output.
    function integer pack_outputs;
        input dummy;
        integer b;
        begin
            pack_outputs = 0;
            for (b = 0; b < FABRIC_N_OUT; b = b + 1)
                pack_outputs = pack_outputs | (ext_out[b] << b);
        end
    endfunction

    task check_value;
        input integer got;
        input integer exp;
        begin
            checks = checks + 1;
            if (got !== exp) begin
                $display("FAIL: cycle %0d got=%0d (%b) expected=%0d (%b)",
                         cycle, got, got, exp, exp);
                errors = errors + 1;
            end
        end
    endtask

    // Watchdog: the functional block finishes well before this.  If the clock
    // or the shift/load handshake hangs, fail instead of waiting forever.
    initial begin
        #200000;
        $display("FAIL: timeout in registered-feedback bench");
        $fatal(1);
    end

    initial begin
        errors = 0;
        checks = 0;
        prev_value = -1;
        value = 0;

        if (!$value$plusargs("bitstream=%s", bitfile))
            bitfile = "bitstream.hex";
        $display("Registered-feedback bitstream: %0s (%0d config bits, LSB-first)",
                 bitfile, FABRIC_CONFIG_W);
        $readmemh(bitfile, bitstream);

        rst = 1'b1;
        ext_in = {FABRIC_N_IN{1'b0}};
        cfg_sdata = 1'b0;
        cfg_shift = 1'b0;
        cfg_load = 1'b0;

        repeat (3) @(posedge clk);
        #1 rst = 1'b0;

        // Shift the file in: line 0 first, into config bit 0.  Drive on the
        // falling edge so the data is stable before the next rising edge.
        @(negedge clk);
        cfg_shift = 1'b1;
        for (shift_i = 0; shift_i < FABRIC_CONFIG_W; shift_i = shift_i + 1) begin
            cfg_sdata = bitstream[shift_i];
            @(posedge clk);
            @(negedge clk);
        end

        cfg_shift = 1'b0;
        cfg_sdata = 1'b0;
        cfg_load = 1'b1;
        @(posedge clk);
        #1 cfg_load = 1'b0;
        @(negedge clk);

        // Cycle 0 is the post-reset/post-load state: every tap is zero.
        for (cycle = 0; cycle <= CHECKS; cycle = cycle + 1) begin
            #1;
            value = pack_outputs(1'b0);

`ifdef REGFB_FSM
            // State encoding: 00 = 0, 10 = 1 (state0), 01 = 2 (state1).
            case (cycle % 3)
                0: check_value(value, 0);
                1: check_value(value, 1);
                default: check_value(value, 2);
            endcase
`else
            check_value(value, cycle & 4'hF);
`endif
            if (cycle > 0 && value == prev_value) begin
                $display("FAIL: stall/lockup at cycle %0d (state stayed %0d)",
                         cycle, value);
                errors = errors + 1;
            end
            prev_value = value;
            observed[cycle] = value;

            @(posedge clk);
            @(negedge clk);
        end

        $write("State sequence:");
        for (cycle = 0; cycle <= CHECKS; cycle = cycle + 1)
            $write(" %0d", observed[cycle]);
        $write("\n");

        if (errors != 0) begin
            $display("*** REGISTERED-FEEDBACK TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end

`ifdef REGFB_FSM
        $display("*** REGISTERED-FEEDBACK 4x4 MOD-3 FSM TEST PASSED (%0d updates, %0d checks, config=%0d bits, LSB-first) ***",
                 CHECKS, checks, FABRIC_CONFIG_W);
`else
        $display("*** REGISTERED-FEEDBACK 4x4 4-BIT COUNTER TEST PASSED (%0d updates, %0d checks, config=%0d bits, LSB-first) ***",
                 CHECKS, checks, FABRIC_CONFIG_W);
`endif
        $finish;
    end

endmodule
