`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric_geometric_pipe_serial — self-checking bench for the combined
// geometric sparse/local routing and routing-pipeline fabric.
//
// This is the missing measurement point between the two existing variants:
//
//   tb_fpga_fabric_geometric_serial.v  GEOMETRIC=1, PIPELINE=0 (combinational)
//   tb_fpga_fabric_sparse_pipe_serial.v SPARSE=1, PIPELINE=1 (linear window)
//   this bench                          GEOMETRIC=1, PIPELINE=1 (Manhattan + route regs)
//
// The same source drives three configurations, selected at compile time:
//
//   default        adder_2x2_geometric_pipe.vh   BITS=2   2x2,  32 vectors,     latency 2
//   -DADDER4       adder4_4x4_geometric_pipe.vh  BITS=4   4x4,  512 vectors,    latency 4
//   -DADDER8       adder8_8x4_geometric_pipe.vh  BITS=8   8x4,  131072 vectors, latency 8
//
// BITS is derived from the included header (N_IN = 2*BITS + 1), so there is no
// separate -P to keep in sync.  The header also carries the per-output routing
// latency (FABRIC_OUT_PIPE_LAT_<o>), which for the ripple-carry adders follows
// the carry-chain depth: s0=1, s1=2, ..., s7=8, cout=8 on the 8x4 image.
//
// For every vector the bench switches inputs on a falling edge, checks the
// pre-edge state, then steps one posedge at a time.  An output with route
// latency L_o must equal the new integer-adder result once e >= L_o and must
// keep it on the next edge.  Before L_o it is not required to be valid; the
// bench counts observations where it is still different and requires at least
// one such observation for every output with L_o > 0.  That is the direct check
// that the geometric local window did not create a combinational bypass around
// the routing registers.
//
// $fatal on any mismatch, on a header/parameter mismatch, and on a simulation
// watchdog timeout.
//
// GEOMETRIC=1 is a Manhattan-distance window on the snake-mapped grid, not a
// commercial FPGA switchbox and not a placement/route model.  PIPELINE=1 is
// RTL elaboration, not configuration bits: the packed image is byte-identical
// to the plain geometric image.  This is a simulation of the combined
// elaboration, not a vendor bitstream engine or an FPGA place-and-route run.
//
// Bitstream path: +bitstream=/path/to/bitstream.hex (default: bitstream.hex in
// the simulation working directory).
//
// Compile (from the repository root; GEN is the generator output directory):
//   iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_geo_pipe.vvp \
//     fabric/tb_fpga_fabric_geometric_pipe_serial.v fabric/fpga_fabric_serial.v \
//     fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_geo_pipe.vvp +bitstream="$GEN/bitstream.hex"
//
// For the 4x4 image add -DADDER4, and for the 8x4 image add -DADDER8; compile
// against the matching generated header and point +bitstream at its output.
// =============================================================================
module tb_fpga_fabric_geometric_pipe_serial;

`ifdef ADDER8
`include "adder8_8x4_geometric_pipe.vh"
`elsif ADDER4
`include "adder4_4x4_geometric_pipe.vh"
`else
`include "adder_2x2_geometric_pipe.vh"
`endif

    localparam BITS = (FABRIC_N_IN - 1) / 2;

    // The spec input order is a0,b0,a1,b1,...,cin; the output order is
    // s0,s1,...,cout.  Check that the included header has that shape and that
    // the geometric and pipeline variant markers are both set.
    initial begin
        if (FABRIC_ROUTING_SPARSE !== 1)
            $fatal(1, "header is not a sparse-routing image: FABRIC_ROUTING_SPARSE=%0d",
                   FABRIC_ROUTING_SPARSE);
        if (FABRIC_GEOMETRIC !== 1)
            $fatal(1, "header is not a geometric image: FABRIC_GEOMETRIC=%0d",
                   FABRIC_GEOMETRIC);
        if (FABRIC_PIPELINE_ROUTING !== 1)
            $fatal(1, "header is not a routing-pipelined image: FABRIC_PIPELINE_ROUTING=%0d",
                   FABRIC_PIPELINE_ROUTING);
        if (FABRIC_IMG_PIPE_LATENCY < 1)
            $fatal(1, "combined geometric+pipeline bench needs FABRIC_IMG_PIPE_LATENCY >= 1, got %0d",
                   FABRIC_IMG_PIPE_LATENCY);
        if (FABRIC_GEO_MAX_TAPS < 1)
            $fatal(1, "header has no geometric candidate taps: FABRIC_GEO_MAX_TAPS=%0d",
                   FABRIC_GEO_MAX_TAPS);
        if (FABRIC_N_IN !== 2 * BITS + 1)
            $fatal(1, "header shape mismatch: FABRIC_N_IN=%0d, BITS=%0d", FABRIC_N_IN, BITS);
        if (FABRIC_N_OUT !== BITS + 1)
            $fatal(1, "header shape mismatch: FABRIC_N_OUT=%0d, BITS=%0d", FABRIC_N_OUT, BITS);
        if (BITS != 2 && BITS != 4 && BITS != 8)
            $fatal(1, "unexpected BITS=%0d", BITS);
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
        .PIPELINE(1),
        .SPARSE(1),
        .WINDOW(FABRIC_ROUTING_WINDOW),
        .GEOMETRIC(1)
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
    integer sim_cycles;
    integer proof_count [0:FABRIC_N_OUT-1];

    reg [BITS-1:0] a;
    reg [BITS-1:0] b;
    reg cin;
    reg [BITS:0] total;
    reg [3:0] out_lat [0:FABRIC_N_OUT-1];

    // Count simulated clock edges for the report (not adder latency).
    always @(posedge clk) sim_cycles = sim_cycles + 1;

    // Watchdog: 1 s of simulated time is far beyond any exhaustive run here
    // and guarantees the bench cannot hang if the loader or pipeline stalls.
    initial begin
        #1_000_000_000;
        $fatal(1, "GEOMETRIC+PIPELINE bench timeout after %0d clock edges", sim_cycles);
    end

    task check_bit;
        input [255:0] label;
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
                    check_bit("valid at geometric route latency", ext_out[o], new_total[o]);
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
        sim_cycles = 0;

        if (!$value$plusargs("bitstream=%s", bitfile))
            bitfile = "bitstream.hex";
        // The header packs each output's route latency into a 4-bit nibble:
        // {out[N-1], ..., out[0]}.  Slice it in a loop so the bench works for
        // any output count instead of naming FABRIC_OUT_PIPE_LAT_<o> per size.
        for (i = 0; i < FABRIC_N_OUT; i = i + 1) begin
            out_lat[i] = (FABRIC_PIPE_OUTPUT_LATENCY >> (4 * i)) & 4'hf;
            proof_count[i] = 0;
        end
        $display("Geometric routing-pipelined serial bitstream: %0s (%0d config bits, window=%0d, max-taps=%0d, max-latency=%0d)",
                 bitfile, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS,
                 FABRIC_IMG_PIPE_LATENCY);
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
            $fatal(1, "no output was ever different before its geometric route-latency edge; latency not exercised (possible combinational bypass)");
        for (i = 0; i < FABRIC_N_OUT; i = i + 1) begin
            if (out_lat[i] > 0 && proof_count[i] == 0)
                $fatal(1, "output %0d geometric route latency %0d never observed invalid before edge %0d",
                       i, out_lat[i], out_lat[i]);
        end

        if (errors != 0) begin
            $display("*** GEOMETRIC ROUTING-PIPELINED SERIAL ADDER TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end

        if (FABRIC_ROWS == 8 && FABRIC_COLS == 4)
            $display("*** GEOMETRIC ROUTING-PIPELINED SERIAL 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, max-latency=%0d, proofs=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS,
                     FABRIC_IMG_PIPE_LATENCY, latency_proofs);
        else if (FABRIC_ROWS == 4 && FABRIC_COLS == 4)
            $display("*** GEOMETRIC ROUTING-PIPELINED SERIAL 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, max-latency=%0d, proofs=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS,
                     FABRIC_IMG_PIPE_LATENCY, latency_proofs);
        else
            $display("*** GEOMETRIC ROUTING-PIPELINED SERIAL 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, max-latency=%0d, proofs=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS,
                     FABRIC_IMG_PIPE_LATENCY, latency_proofs);
        $finish;
    end

endmodule
