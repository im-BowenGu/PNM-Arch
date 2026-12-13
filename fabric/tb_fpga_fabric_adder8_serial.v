`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric_adder8_serial — self-checking 8-bit adder scale bench.
//
// This is the wider-design scale point for the LUT-level fabric:
//
//   default        adder8_8x4_sparse.vh   8x4 = 32 tiles, BITS=8, 2^17 vectors
//   -DADDER8_8X8   adder8_8x8_sparse.vh   8x8 = 64 tiles, BITS=8, 2^17 vectors
//
// The mapping uses the same two-LUT-per-bit ripple-carry adder as the 2x2/4x4
// demos (sum = XOR3, carry = majority3), but lays the 16 used tiles along the
// carry chain in feed-forward order: t0=s0, t1=c1, t2=s1, t3=c2, ..., t14=s7,
// t15=cout.  With SPARSE=1/WINDOW=4 the sum tile sees the previous carry at
// t-1 and the carry tile sees it at t-2, so the local window routes the chain.
// Every remaining tile on the larger fabric is a spare tile with LUT 0.
//
// The bench shifts the generated LSB-first bitstream into fpga_fabric_serial
// with SPARSE=1 and the window from the header, pulses cfg_load, and applies
// all 2^17 = 131072 (a,b,cin) vectors.  It compares all 9 external outputs
// against an exact integer adder oracle and $fatal on any mismatch or on a
// header/parameter mismatch.  The mapped adder is combinational, so the
// input-to-output latency is 0 clock edges; the bench also reports the number
// of simulated clock edges.
//
// Bitstream path: +bitstream=/path/to/bitstream.hex (default: bitstream.hex in
// the simulation working directory).
//
// Compile (from the repository root; GEN is the generator output directory):
//   iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_adder8.vvp \
//     fabric/tb_fpga_fabric_adder8_serial.v fabric/fpga_fabric_serial.v \
//     fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_adder8.vvp +bitstream="$GEN/bitstream.hex"
//
// For the 8x8 image add -DADDER8_8X8 and point -I/+bitstream at its output.
// =============================================================================
module tb_fpga_fabric_adder8_serial;

    parameter BITS = 8;

`ifdef ADDER8_8X8
`include "adder8_8x8_sparse.vh"
`else
`include "adder8_8x4_sparse.vh"
`endif

    // The spec input order is a0,b0,a1,b1,...,a7,b7,cin; the output order is
    // s0,s1,...,s7,cout.  Check that the included header has that shape.
    initial begin
        if (FABRIC_ROUTING_SPARSE !== 1)
            $fatal(1, "header is not a sparse-routing image: FABRIC_ROUTING_SPARSE=%0d",
                   FABRIC_ROUTING_SPARSE);
        if (FABRIC_ROUTING_WINDOW !== 4)
            $fatal(1, "scale bench expects window=4, header has %0d",
                   FABRIC_ROUTING_WINDOW);
        if (FABRIC_N_IN !== 2 * BITS + 1)
            $fatal(1, "header/parameter mismatch: FABRIC_N_IN=%0d, BITS=%0d", FABRIC_N_IN, BITS);
        if (FABRIC_N_OUT !== BITS + 1)
            $fatal(1, "header/parameter mismatch: FABRIC_N_OUT=%0d, BITS=%0d", FABRIC_N_OUT, BITS);
        if (FABRIC_IMG_LATENCY !== 0)
            $fatal(1, "scale bench expects a combinational image, latency=%0d",
                   FABRIC_IMG_LATENCY);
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
        .SPARSE(1),
        .WINDOW(FABRIC_ROUTING_WINDOW)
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
    integer sim_cycles;

    reg [BITS-1:0] a;
    reg [BITS-1:0] b;
    reg cin;
    reg [BITS:0] total;

    // Count simulated clock edges for the report (not adder latency).
    always @(posedge clk) sim_cycles = sim_cycles + 1;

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

    initial begin
        errors = 0;
        checks = 0;
        sim_cycles = 0;

        if (!$value$plusargs("bitstream=%s", bitfile))
            bitfile = "bitstream.hex";
        $display("Serial bitstream: %0s (%0d config bits, LSB-first)",
                 bitfile, FABRIC_CONFIG_W);
        $readmemh(bitfile, bitstream);

        rst = 1'b1;
        ext_in = {FABRIC_N_IN{1'b0}};
        cfg_sdata = 1'b0;
        cfg_shift = 1'b0;
        cfg_load = 1'b0;

        repeat (3) @(posedge clk);
        #1 rst = 1'b0;

        // Shift the file in: line 0 first, into config bit 0.  Drive
        // cfg_sdata on the falling edge so it is stable well before the next
        // rising edge (driving it in the same time step as a posedge would
        // race the fabric's nonblocking shift update).
        @(negedge clk);
        cfg_shift = 1'b1;
        for (shift_i = 0; shift_i < FABRIC_CONFIG_W; shift_i = shift_i + 1) begin
            cfg_sdata = bitstream[shift_i];
            @(posedge clk);
            @(negedge clk);
        end

        // Stop shifting, then load the complete register for one clk edge.
        cfg_shift = 1'b0;
        cfg_sdata = 1'b0;
        cfg_load = 1'b1;
        @(posedge clk);
        #1 cfg_load = 1'b0;
        @(negedge clk);

        // Exhaustive 2^17 input vectors: ext_in = {cin, b[7], a[7], ..., b0, a0}.
        for (vec = 0; vec < (1 << FABRIC_N_IN); vec = vec + 1) begin
            ext_in = vec[FABRIC_N_IN-1:0];
            #2;

            for (i = 0; i < BITS; i = i + 1) begin
                a[i] = ext_in[2*i];
                b[i] = ext_in[2*i + 1];
            end
            cin = ext_in[2*BITS];
            total = a + b + cin;

            for (i = 0; i < BITS; i = i + 1)
                check_bit("ext_out sum bit", ext_out[i], total[i]);
            check_bit("ext_out cout", ext_out[BITS], total[BITS]);
        end

        if (errors != 0) begin
            $display("*** SPARSE SERIAL BITSTREAM 8-BIT ADDER TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end

        if (FABRIC_ROWS == 8 && FABRIC_COLS == 8)
            $display("*** SPARSE SERIAL BITSTREAM 8x8 8-BIT ADDER TEST PASSED (131072/131072 vectors, %0d checks, config=%0d bits, window=%0d, latency=0, sim-cycles=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, sim_cycles);
        else
            $display("*** SPARSE SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, %0d checks, config=%0d bits, window=%0d, latency=0, sim-cycles=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, sim_cycles);
        $finish;
    end

endmodule
