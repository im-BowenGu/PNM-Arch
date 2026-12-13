`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric_pipe_route — self-checking bench for the routing-pipelined
// fabric (fpga_fabric.v parameter PIPELINE=1).
//
// Unlike tb_fpga_fabric_pipe.v, this bench does not rely on cfg[16]: the
// routing registers are elaboration, so the same packed image is loaded and
// the serial wrapper is instantiated with PIPELINE=1.  Every tile output enters
// the routing pool through a register, so no tile output reaches another tile's
// input combinationally.
//
// The same source drives two configurations, selected at compile time:
//
//   default        adder_2x2_pipe_route.vh   BITS=2   2x2, route latency 2
//   -DADDER4       adder4_4x4_pipe_route.vh  BITS=4   4x4, route latency 4
//
// The generated header carries FABRIC_IMG_PIPE_LATENCY and
// FABRIC_OUT_PIPE_LAT_<o>.  For every vector the bench switches inputs on a
// falling edge, checks the pre-edge state, then steps one posedge at a time.
// An output with route latency L_o must equal the new result once e >= L_o and
// must keep it on the next edge.  Before L_o it is not required to be valid;
// the bench counts the observations where it is still different, and requires
// at least one such observation for every output with L_o > 0.  That is the
// direct check that there is no combinational bypass: a bypassing output would
// already be correct at edge 0 for every vector, leaving zero proofs.
//
// Compile (from the repository root; GEN is the generator output dir):
//   iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_pipe_route.vvp \
//     fabric/tb_fpga_fabric_pipe_route.v fabric/fpga_fabric_serial.v \
//     fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_pipe_route.vvp +bitstream="$GEN/bitstream.hex"
//
// For the 4x4 image, add -DADDER4 -P tb_fpga_fabric_pipe_route.BITS=4.
// =============================================================================
module tb_fpga_fabric_pipe_route;

    parameter BITS = 2;

`ifdef ADDER4
`include "adder4_4x4_pipe_route.vh"
`else
`include "adder_2x2_pipe_route.vh"
`endif

    initial begin
        if (FABRIC_PIPELINE_ROUTING !== 1)
            $fatal(1, "header is not a routing-pipelined image: FABRIC_PIPELINE_ROUTING=%0d",
                   FABRIC_PIPELINE_ROUTING);
        if (FABRIC_IMG_PIPE_LATENCY < 1)
            $fatal(1, "routing-pipelined bench needs FABRIC_IMG_PIPE_LATENCY >= 1, got %0d",
                   FABRIC_IMG_PIPE_LATENCY);
        if (FABRIC_N_IN !== 2 * BITS + 1)
            $fatal(1, "header/parameter mismatch: FABRIC_N_IN=%0d, BITS=%0d", FABRIC_N_IN, BITS);
        if (FABRIC_N_OUT !== BITS + 1)
            $fatal(1, "header/parameter mismatch: FABRIC_N_OUT=%0d, BITS=%0d", FABRIC_N_OUT, BITS);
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
        .FEEDFORWARD(1),
        .PIPELINE(1)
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
    integer vec;
    integer i;
    integer shift_i;
    integer edge_i;
    integer latency_proofs;
    integer proof_count [0:FABRIC_N_OUT-1];

    reg [BITS-1:0] a;
    reg [BITS-1:0] b;
    reg cin;
    reg [BITS:0] total;
    reg [3:0] out_lat [0:FABRIC_N_OUT-1];

    task check_bit;
        input [127:0] label;
        input got;
        input exp;
        begin
            checks = checks + 1;
            if (got !== exp) begin
                $display("FAIL: %0s got=%b expected=%b (vec=%0d)", label, got, exp, vec);
                errors = errors + 1;
            end
        end
    endtask

    task check_outputs_at_edge;
        input integer edge_no;
        input [BITS:0] new_total;
        integer o;
        reg [3:0] ol;
        begin
            for (o = 0; o < FABRIC_N_OUT; o = o + 1) begin
                ol = out_lat[o];
                if (edge_no >= ol) begin
                    // Valid from the output's latency edge onward.
                    check_bit("valid at route latency", ext_out[o], new_total[o]);
                end else if (ext_out[o] !== new_total[o]) begin
                    // Still the old pipeline state: proof the latency is real.
                    latency_proofs = latency_proofs + 1;
                    proof_count[o] = proof_count[o] + 1;
                end
            end
        end
    endtask

    initial begin
        errors = 0;
        checks = 0;
        latency_proofs = 0;

        if (!$value$plusargs("bitstream=%s", bitfile))
            bitfile = "bitstream.hex";
        out_lat[0] = FABRIC_OUT_PIPE_LAT_0[3:0];
        if (FABRIC_N_OUT > 1) out_lat[1] = FABRIC_OUT_PIPE_LAT_1[3:0];
        if (FABRIC_N_OUT > 2) out_lat[2] = FABRIC_OUT_PIPE_LAT_2[3:0];
        if (FABRIC_N_OUT > 3) out_lat[3] = FABRIC_OUT_PIPE_LAT_3[3:0];
        if (FABRIC_N_OUT > 4) out_lat[4] = FABRIC_OUT_PIPE_LAT_4[3:0];
        for (i = 0; i < FABRIC_N_OUT; i = i + 1)
            proof_count[i] = 0;
        $display("Routing-pipelined serial bitstream: %0s (%0d config bits, max-latency=%0d)",
                 bitfile, FABRIC_CONFIG_W, FABRIC_IMG_PIPE_LATENCY);
        $readmemh(bitfile, bitstream);

        rst = 1'b1;
        ext_in = {FABRIC_N_IN{1'b0}};
        cfg_sdata = 1'b0;
        cfg_shift = 1'b0;
        cfg_load = 1'b0;

        repeat (3) @(posedge clk);
        #1 rst = 1'b0;

        // Shift the file in: line 0 first, into config bit 0.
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

        // Exhaustive vectors.  ext_in = {cin, b[M-1], a[M-1], ..., b0, a0}.
        for (vec = 0; vec < (1 << FABRIC_N_IN); vec = vec + 1) begin
            @(negedge clk);
            ext_in = vec[FABRIC_N_IN-1:0];

            for (i = 0; i < BITS; i = i + 1) begin
                a[i] = ext_in[2*i];
                b[i] = ext_in[2*i + 1];
            end
            cin = ext_in[2*BITS];
            total = a + b + cin;

            #1;
            check_outputs_at_edge(0, total);

            for (edge_i = 1; edge_i <= FABRIC_IMG_PIPE_LATENCY; edge_i = edge_i + 1) begin
                @(posedge clk);
                #1;
                check_outputs_at_edge(edge_i, total);
            end

            // One extra edge with stable inputs: outputs must hold.
            @(posedge clk);
            #1;
            check_outputs_at_edge(FABRIC_IMG_PIPE_LATENCY + 1, total);
        end

        if (latency_proofs == 0)
            $fatal(1, "no output was ever different before its route-latency edge; latency not exercised (possible combinational bypass)");
        for (i = 0; i < FABRIC_N_OUT; i = i + 1) begin
            if (out_lat[i] > 0 && proof_count[i] == 0)
                $fatal(1, "output %0d route latency %0d never observed invalid before edge %0d",
                       i, out_lat[i], out_lat[i]);
        end

        if (errors != 0) begin
            $display("*** SERIAL BITSTREAM ROUTING-PIPELINED ADDER TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end

        if (BITS == 4)
            $display("*** SERIAL BITSTREAM 4x4 ROUTING-PIPELINED ADDER TEST PASSED (512/512 vectors, max-latency=%0d, proofs=%0d, %0d checks, config=%0d bits, LSB-first) ***",
                     FABRIC_IMG_PIPE_LATENCY, latency_proofs, checks, FABRIC_CONFIG_W);
        else
            $display("*** SERIAL BITSTREAM 2x2 ROUTING-PIPELINED ADDER TEST PASSED (32/32 vectors, max-latency=%0d, proofs=%0d, %0d checks, config=%0d bits, LSB-first) ***",
                     FABRIC_IMG_PIPE_LATENCY, latency_proofs, checks, FABRIC_CONFIG_W);
        $finish;
    end

endmodule
