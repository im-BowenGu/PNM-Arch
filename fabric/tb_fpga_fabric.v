`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric — self-checking testbench for the LUT-level 2x2 fabric.
//
// Two fabric instances use the same generated adder image:
//   * dut_load  : STATIC_CONFIG = 0; the bench drives cfg_in with the generated
//                 localparam vector and pulses cfg_load.  This is the
//                 runtime-loadable config path.
//   * dut_fixed : STATIC_CONFIG = 1; no load, config is the generated
//                 CFG_INIT.  This is the path the synthesis wrapper uses.
//
// The bench then applies all 32 combinations of a0,b0,a1,b1,cin and checks
//   ext_out = {cout,s1,s0} and the four tile outputs (T0=s0, T1=c1, T2=s1,
//   T3=cout) against an exact integer adder oracle.  $fatal on any mismatch.
//
// A second, independent check exercises the lut4_ff primitive directly:
//   * all 16 truth-table addresses in combinational mode,
//   * the registered-output select, including hold-before-clock behaviour,
//   * synchronous reset.
//
// Compile (from the repository root; GEN is the generator output directory):
//   python3 fabric/gen_fabric_config.py \
//     --spec fabric/specs/adder_2x2.json --out /tmp/fabric_cfg
//   iverilog -g2005 -I /tmp/fabric_cfg -o /tmp/tb_fpga_fabric.out \
//     fabric/tb_fpga_fabric.v fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_fpga_fabric.out
// =============================================================================

module tb_fpga_fabric;

`include "adder_2x2.vh"

    reg clk = 1'b0;
    reg rst = 1'b1;

    reg [FABRIC_N_IN-1:0] ext_in = {FABRIC_N_IN{1'b0}};

    reg [FABRIC_CONFIG_W-1:0] cfg_in = {FABRIC_CONFIG_W{1'b0}};
    reg cfg_load = 1'b0;

    wire [FABRIC_N_OUT-1:0] ext_out_load;
    wire [FABRIC_NTILES-1:0] tile_out_load;
    wire [FABRIC_N_OUT-1:0] ext_out_fixed;
    wire [FABRIC_NTILES-1:0] tile_out_fixed;

    fpga_fabric #(
        .ROWS(FABRIC_ROWS),
        .COLS(FABRIC_COLS),
        .N_IN(FABRIC_N_IN),
        .N_OUT(FABRIC_N_OUT),
        .CFG_INIT(FABRIC_CONFIG),
        .STATIC_CONFIG(0)
    ) dut_load (
        .clk(clk),
        .rst(rst),
        .ext_in(ext_in),
        .cfg_in(cfg_in),
        .cfg_load(cfg_load),
        .ext_out(ext_out_load),
        .tile_out(tile_out_load)
    );

    fpga_fabric #(
        .ROWS(FABRIC_ROWS),
        .COLS(FABRIC_COLS),
        .N_IN(FABRIC_N_IN),
        .N_OUT(FABRIC_N_OUT),
        .CFG_INIT(FABRIC_CONFIG),
        .STATIC_CONFIG(1)
    ) dut_fixed (
        .clk(clk),
        .rst(rst),
        .ext_in(ext_in),
        .cfg_in({FABRIC_CONFIG_W{1'b0}}),
        .cfg_load(1'b0),
        .ext_out(ext_out_fixed),
        .tile_out(tile_out_fixed)
    );

    always #5 clk = ~clk;

    integer errors;
    integer checks;
    reg [5:0] vec;
    reg fabric_done = 1'b0;
    reg lut_done = 1'b0;

    reg a0, b0, a1, b1, cin;
    reg [2:0] total;
    reg e_s0, e_s1, e_cout, e_c1;

    // ------------------------------------------------------------------
    // Helper: compare one observed bit with its expected value.
    // ------------------------------------------------------------------
    task check_bit;
        input [127:0] label;
        input got;
        input exp;
        begin
            checks = checks + 1;
            if (got !== exp) begin
                $display("FAIL: %0s got=%b expected=%b (vec=%0d a0=%b b0=%b a1=%b b1=%b cin=%b)",
                         label, got, exp, vec, a0, b0, a1, b1, cin);
                errors = errors + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Runtime-load + exhaustive 32-vector adder check.
    // ------------------------------------------------------------------
    initial begin
        errors = 0;
        checks = 0;
        rst = 1'b1;
        cfg_load = 1'b0;
        cfg_in = {FABRIC_CONFIG_W{1'b0}};
        ext_in = {FABRIC_N_IN{1'b0}};

        repeat (3) @(posedge clk);
        #1 rst = 1'b0;

        // Load the generated image into the runtime-configurable fabric.
        @(negedge clk);
        cfg_in = FABRIC_CONFIG;
        cfg_load = 1'b1;
        @(posedge clk);
        #1 cfg_load = 1'b0;
        @(negedge clk);

        for (vec = 6'd0; vec < 6'd32; vec = vec + 1) begin
            a0 = vec[0];
            b0 = vec[1];
            a1 = vec[2];
            b1 = vec[3];
            cin = vec[4];
            // ext_in[0]=a0, [1]=b0, [2]=a1, [3]=b1, [4]=cin
            ext_in = {cin, b1, a1, b0, a0};
            #2;

            total = a0 + b0 + (a1 * 2) + (b1 * 2) + cin;
            e_s0 = total[0];
            e_s1 = total[1];
            e_cout = total[2];
            e_c1 = (a0 & b0) | (cin & (a0 ^ b0));

            check_bit("load ext_out s0", ext_out_load[0], e_s0);
            check_bit("load ext_out s1", ext_out_load[1], e_s1);
            check_bit("load ext_out cout", ext_out_load[2], e_cout);
            check_bit("load tile T0 s0", tile_out_load[0], e_s0);
            check_bit("load tile T1 c1", tile_out_load[1], e_c1);
            check_bit("load tile T2 s1", tile_out_load[2], e_s1);
            check_bit("load tile T3 cout", tile_out_load[3], e_cout);

            check_bit("fixed ext_out s0", ext_out_fixed[0], e_s0);
            check_bit("fixed ext_out s1", ext_out_fixed[1], e_s1);
            check_bit("fixed ext_out cout", ext_out_fixed[2], e_cout);
            check_bit("fixed tile T0 s0", tile_out_fixed[0], e_s0);
            check_bit("fixed tile T1 c1", tile_out_fixed[1], e_c1);
            check_bit("fixed tile T2 s1", tile_out_fixed[2], e_s1);
            check_bit("fixed tile T3 cout", tile_out_fixed[3], e_cout);
        end

        if (errors != 0) begin
            $display("*** LUT-LEVEL FPGA FABRIC ADDER TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end
        $display("*** LUT-LEVEL FPGA FABRIC ADDER TEST PASSED (2x2, 32/32 vectors, %0d checks, config=%0d bits) ***",
                 checks, FABRIC_CONFIG_W);
        fabric_done = 1'b1;
    end

    // ------------------------------------------------------------------
    // Direct lut4_ff primitive check (combinational, registered, reset).
    // Separate initial block so its counters are independent of the fabric
    // loop above; it uses its own reset.
    // ------------------------------------------------------------------
    reg lut_rst = 1'b1;
    reg [3:0] lut_i = 4'h0;
    reg [16:0] lut_cfg = {1'b0, 16'h6996};
    wire lut_o;

    lut4_ff u_lut4 (
        .clk(clk),
        .rst(lut_rst),
        .i(lut_i),
        .cfg(lut_cfg),
        .o(lut_o)
    );

    integer lut_errors;
    integer lut_checks;
    integer lut_k;
    reg lut_exp;

    initial begin
        lut_errors = 0;
        lut_checks = 0;

        // Combinational mode: all 16 addresses.
        lut_cfg = {1'b0, 16'h6996};
        lut_rst = 1'b1;
        @(posedge clk);
        #1 lut_rst = 1'b0;
        for (lut_k = 0; lut_k < 16; lut_k = lut_k + 1) begin
            lut_i = lut_k[3:0];
            #1;
            lut_checks = lut_checks + 1;
            if (lut_o !== lut_cfg[lut_i]) begin
                $display("FAIL: lut4_ff comb address %0d got=%b expected=%b",
                         lut_k, lut_o, lut_cfg[lut_i]);
                lut_errors = lut_errors + 1;
            end
        end

        // Registered mode: reset to 0, then q follows the previous input
        // until the next clock edge.
        lut_cfg = {1'b1, 16'h6996};
        lut_i = 4'h0;
        lut_rst = 1'b1;
        @(posedge clk);
        #1 lut_rst = 1'b0;
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b0) begin
            $display("FAIL: lut4_ff registered reset got=%b expected=0", lut_o);
            lut_errors = lut_errors + 1;
        end

        // parity(1) = 1 after a clock; parity(3) = 0 after the next clock.
        lut_i = 4'h1;
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b0) begin
            $display("FAIL: lut4_ff registered holds old value got=%b expected=0", lut_o);
            lut_errors = lut_errors + 1;
        end
        @(posedge clk);
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b1) begin
            $display("FAIL: lut4_ff registered parity(1) got=%b expected=1", lut_o);
            lut_errors = lut_errors + 1;
        end

        lut_i = 4'h3;
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b1) begin
            $display("FAIL: lut4_ff registered holds before clock got=%b expected=1", lut_o);
            lut_errors = lut_errors + 1;
        end
        @(posedge clk);
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b0) begin
            $display("FAIL: lut4_ff registered parity(3) got=%b expected=0", lut_o);
            lut_errors = lut_errors + 1;
        end

        // Synchronous reset clears the register.
        lut_rst = 1'b1;
        @(posedge clk);
        #1;
        lut_checks = lut_checks + 1;
        if (lut_o !== 1'b0) begin
            $display("FAIL: lut4_ff reset got=%b expected=0", lut_o);
            lut_errors = lut_errors + 1;
        end
        lut_rst = 1'b0;

        if (lut_errors != 0) begin
            $display("*** LUT4 + FF TILE TEST FAILED (%0d errors, %0d checks) ***",
                     lut_errors, lut_checks);
            $fatal(1);
        end
        $display("*** LUT4 + FF TILE TEST PASSED (16/16 addresses, FF select, reset, %0d checks) ***",
                 lut_checks);
        lut_done = 1'b1;
    end

    // Let both independent checks finish before ending the simulation.
    initial begin
        wait (fabric_done);
        wait (lut_done);
        #10;
        $finish;
    end

endmodule
