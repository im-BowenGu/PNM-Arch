`timescale 1ns/1ps

// =============================================================================
// tb_fpga_fabric_geometric_serial — self-checking geometric-window bench.
//
// The same source drives three configurations, selected at compile time:
//
//   default        adder_2x2_geometric.vh   BITS=2  2x2, 32 vectors
//   -DADDER4       adder4_4x4_geometric.vh  BITS=4  4x4, 512 vectors
//   -DADDER8       adder8_8x4_geometric.vh  BITS=8  8x4, 131072 vectors
//
// The bench shifts the generated LSB-first bitstream into fpga_fabric_serial
// with SPARSE=1 and GEOMETRIC=1, using the Manhattan radius from the header,
// pulses cfg_load, and checks every input vector against an exact integer adder
// oracle.  $fatal on any mismatch or on a header/parameter mismatch.
//
// GEOMETRIC=1 is a Manhattan-distance window on the snake-mapped grid, not a
// commercial FPGA switchbox and not a placement/route model.
//
// Bitstream path: +bitstream=/path/to/bitstream.hex (default: bitstream.hex in
// the simulation working directory).
//
// Compile (from the repository root; GEN is the generator output directory):
//   iverilog -g2005 -I "$GEN" -I fabric -o /tmp/tb_geo.vvp \
//     fabric/tb_fpga_fabric_geometric_serial.v fabric/fpga_fabric_serial.v \
//     fabric/fpga_fabric.v fabric/lut4_ff.v
//   vvp /tmp/tb_geo.vvp +bitstream="$GEN/bitstream.hex"
//
// For the 4x4 image add -DADDER4 -P tb_fpga_fabric_geometric_serial.BITS=4;
// for 8x4 add -DADDER8 -P tb_fpga_fabric_geometric_serial.BITS=8.
// =============================================================================
module tb_fpga_fabric_geometric_serial;

    parameter BITS = 2;

`ifdef ADDER8
`include "adder8_8x4_geometric.vh"
`elsif ADDER4
`include "adder4_4x4_geometric.vh"
`else
`include "adder_2x2_geometric.vh"
`endif

    // The spec input order is a0,b0,a1,b1,...,cin; the output order is
    // s0,s1,...,cout.  Check that the included header has that shape and is
    // actually a geometric image.
    initial begin
        if (FABRIC_ROUTING_SPARSE !== 1)
            $fatal(1, "header is not a sparse-routing image: FABRIC_ROUTING_SPARSE=%0d",
                   FABRIC_ROUTING_SPARSE);
        if (FABRIC_GEOMETRIC !== 1)
            $fatal(1, "header is not a geometric image: FABRIC_GEOMETRIC=%0d",
                   FABRIC_GEOMETRIC);
        if (FABRIC_GEO_SNAKE_ROW_MAJOR !== 1)
            $fatal(1, "header does not name the snake coordinate convention");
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

    reg [BITS-1:0] a;
    reg [BITS-1:0] b;
    reg cin;
    reg [BITS:0] total;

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

        if (!$value$plusargs("bitstream=%s", bitfile))
            bitfile = "bitstream.hex";
        $display("Geometric serial bitstream: %0s (%0d config bits, LSB-first, Manhattan radius=%0d, max-taps=%0d)",
                 bitfile, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS);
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
        // rising edge.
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

        // Exhaustive input vectors: ext_in = {cin, b[BITS-1], a[BITS-1], ..., b0, a0}.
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
            $display("*** GEOMETRIC SERIAL BITSTREAM ADDER TEST FAILED (%0d errors, %0d checks) ***",
                     errors, checks);
            $fatal(1);
        end

        if (BITS == 8)
            $display("*** GEOMETRIC SERIAL BITSTREAM 8x4 8-BIT ADDER TEST PASSED (131072/131072 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS);
        else if (BITS == 4)
            $display("*** GEOMETRIC SERIAL BITSTREAM 4x4 4-BIT ADDER TEST PASSED (512/512 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS);
        else
            $display("*** GEOMETRIC SERIAL BITSTREAM 2x2 2-BIT ADDER TEST PASSED (32/32 vectors, %0d checks, config=%0d bits, window=%0d, max-taps=%0d, LSB-first) ***",
                     checks, FABRIC_CONFIG_W, FABRIC_ROUTING_WINDOW, FABRIC_GEO_MAX_TAPS);
        $finish;
    end

endmodule
