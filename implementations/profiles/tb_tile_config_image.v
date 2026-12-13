`timescale 1ns/1ps

// =============================================================================
// tb_tile_config_image — load a generated OpenTile image and self-check it.
//
// This bench consumes the files produced by `gen_tile_config.py`:
//
//   weights.hex  2*N*EFF weight words loaded through the host write port
//   hidden.hex   N INT8 activation beats streamed after `start`
//   config.hex   one memory-mapped config word written to CFG_ADDR
//   expected.vh  generated localparams + exact expected gate/act/out bytes
//
// The expected header is included by the compiler, so the generator's oracle
// and the bench's DUT check are the same checked-in image.  File paths are
// plusargs so two generated images can run without recompiling the bench into
// a second copy:
//
//   +WEIGHTS=<path> +HIDDEN=<path> +CONFIG=<path>
//
// The bench drives `cfg_op` with the *opposite* op of the image on purpose: a
// pass only succeeds if the valid memory-mapped config word wins, matching the
// tile's documented precedence.  It calls $fatal on a shape/header mismatch,
// an output mismatch, or a timeout, and prints a distinct PASS line.
//
// Compile (from the repository root; IMG is the generator output directory):
//   iverilog -g2005 -I HDL/core -I "$IMG" -o /tmp/tb_tile_config_image.out \
//     -P tb_tile_config_image.N=8 -P tb_tile_config_image.EFF=4 \
//     implementations/profiles/tb_tile_config_image.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v \
//     HDL/clk_gate.v
//   vvp /tmp/tb_tile_config_image.out \
//     +WEIGHTS="$IMG/weights.hex" +HIDDEN="$IMG/hidden.hex" \
//     +CONFIG="$IMG/config.hex"
//
// `tile_program_demo.sh` generates the ternary and binary-presence demo images
// and runs both.  EXPECTED_CYCLES is optional (0 = only print the measured
// count; a nonzero value is enforced).
// =============================================================================

module tb_tile_config_image #(
    parameter N              = 8,
    parameter EFF            = 4,
    parameter CAS            = 1,
    parameter PREFETCH       = 8,
    parameter MEM_STYLE      = 0,
    parameter EXPECTED_CYCLES = 0
);

    localparam GU_ROWS   = EFF;
    localparam WU_WORDS  = GU_ROWS * N;
    localparam WD_WORDS  = N * EFF;
    localparam WD_BASE   = WU_WORDS;
    localparam ADDRW     = 16;
    localparam [ADDRW-1:0] WD_BASE_A = WD_BASE;
    localparam [ADDRW-1:0] CFG_ADDR  = {ADDRW{1'b1}};

    // Generated metadata and exact expected bytes (localparams + functions).
    `include "expected.vh"

    localparam MEM_DEPTH = IMG_MEM_DEPTH;

    reg clk = 0;
    reg rst_n = 0;
    reg start = 0;

    wire        busy;
    wire        done;
    wire [31:0] cycles;

    reg                wr_en = 0;
    reg [ADDRW-1:0]    wr_addr = 0;
    reg [7:0]          wr_data = 0;

    reg                hidden_valid = 0;
    reg [7:0]          hidden_data = 0;

    reg [1:0]          cfg_op = 2'b00;

    reg [7:0]          out_addr = 0;
    wire [7:0]         out_val;

    reg [7:0]          dbg_addr = 0;
    wire [7:0]         gate_val;
    wire [7:0]         up_val;
    wire [7:0]         act_val;

    reg [8*512-1:0] weights_path;
    reg [8*512-1:0] hidden_path;
    reg [8*512-1:0] config_path;

    reg [7:0] weights [0:WU_WORDS+WD_WORDS-1];
    reg [7:0] xv      [0:N-1];
    reg [7:0] cfg_img [0:0];
    reg [7:0] cfg_word;

    integer i, k;
    integer errors = 0;
    integer guard;
    reg     done_seen = 0;

    ternary_matvec_tile #(
        .N(N), .EFF(EFF), .MEM_DEPTH(MEM_DEPTH),
        .CAS(CAS), .ADDRW(ADDRW), .WIDTH(8),
        .PREFETCH(PREFETCH), .MEM_STYLE(MEM_STYLE)
    ) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .busy(busy), .done(done), .cycles(cycles),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
        .hidden_valid(hidden_valid), .hidden_data(hidden_data),
        .cfg_op(cfg_op),
        .out_addr(out_addr), .out_val(out_val),
        .dbg_addr(dbg_addr), .gate_val(gate_val),
        .up_val(up_val), .act_val(act_val)
    );

    always #1 clk = ~clk;

    always @(posedge clk) begin
        if (done) done_seen <= 1'b1;
    end

    task mem_write;
        input [ADDRW-1:0] addr;
        input [7:0]       data;
        begin
            wr_en   <= 1'b1;
            wr_addr <= addr;
            wr_data <= data;
            @(posedge clk);
        end
    endtask

    task write_cfg;
        input [7:0] word;
        begin
            mem_write(CFG_ADDR, word);
            wr_en   <= 1'b0;
            wr_addr <= {ADDRW{1'b0}};
            wr_data <= 8'h00;
            @(posedge clk);
        end
    endtask

    task run_pass;
        begin
            done_seen = 1'b0;
            start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;

            for (i = 0; i < N; i = i + 1) begin
                @(posedge clk);
                hidden_valid <= 1'b1;
                hidden_data  <= xv[i];
            end
            @(posedge clk);
            hidden_valid <= 1'b0;
            hidden_data  <= 8'h00;

            guard = 0;
            while (!done_seen && guard < 2000000) begin
                @(posedge clk);
                guard = guard + 1;
            end

            if (!done_seen) begin
                $display("FAIL: timeout waiting for done (busy=%b cycles=%0d)",
                         busy, cycles);
                $fatal(1, "config-image tile timeout");
            end

            if (busy !== 1'b0) begin
                errors = errors + 1;
                $display("FAIL: busy should be low after done");
            end
            while (busy) @(posedge clk);
        end
    endtask

    task check_pass;
        begin
            for (k = 0; k < EFF; k = k + 1) begin
                dbg_addr = k[7:0];
                #1;
                if (gate_val !== img_expected_gate(k)) begin
                    errors = errors + 1;
                    $display("FAIL: gate[%0d] got %02h expected %02h",
                             k, gate_val, img_expected_gate(k));
                end
                if (act_val !== img_expected_act(k)) begin
                    errors = errors + 1;
                    $display("FAIL: act[%0d] got %02h expected %02h",
                             k, act_val, img_expected_act(k));
                end
                if (up_val !== 8'h00) begin
                    errors = errors + 1;
                    $display("FAIL: up[%0d] got %02h expected 00 (CU_TYPE 8)",
                             k, up_val);
                end
            end

            for (k = 0; k < N; k = k + 1) begin
                out_addr = k[7:0];
                #1;
                if (out_val !== img_expected_out(k)) begin
                    errors = errors + 1;
                    $display("FAIL: out[%0d] got %02h expected %02h",
                             k, out_val, img_expected_out(k));
                end else begin
                    $display("out[%0d] = %02h (expected %02h)",
                             k, out_val, img_expected_out(k));
                end
            end
        end
    endtask

    initial begin
        if (IMG_N != N || IMG_EFF != EFF) begin
            $fatal(1, "image shape N=%0d EFF=%0d does not match bench N=%0d EFF=%0d",
                   IMG_N, IMG_EFF, N, EFF);
        end
        if (IMG_CAS != CAS || IMG_PREFETCH != PREFETCH) begin
            $fatal(1, "image CAS/PREFETCH %0d/%0d does not match bench %0d/%0d",
                   IMG_CAS, IMG_PREFETCH, CAS, PREFETCH);
        end
        if (IMG_MEM_DEPTH < WU_WORDS + WD_WORDS) begin
            $fatal(1, "image MEM_DEPTH %0d is below 2*N*EFF=%0d",
                   IMG_MEM_DEPTH, WU_WORDS + WD_WORDS);
        end
        if (IMG_CFG_WORD[1] !== 1'b1 ||
            IMG_CFG_WORD[0] !== IMG_OP_BINPRES[0]) begin
            $fatal(1, "image config word %02h does not encode op_binpres=%0d",
                   IMG_CFG_WORD, IMG_OP_BINPRES);
        end

        if (!$value$plusargs("WEIGHTS=%s", weights_path))
            $fatal(1, "missing +WEIGHTS=<weights.hex>");
        if (!$value$plusargs("HIDDEN=%s", hidden_path))
            $fatal(1, "missing +HIDDEN=<hidden.hex>");
        if (!$value$plusargs("CONFIG=%s", config_path))
            $fatal(1, "missing +CONFIG=<config.hex>");

        $readmemh(weights_path, weights);
        $readmemh(hidden_path, xv);
        $readmemh(config_path, cfg_img);
        if ((^weights[0]) === 1'bx)
            $fatal(1, "cannot load weights image: %0s", weights_path);
        if ((^xv[0]) === 1'bx)
            $fatal(1, "cannot load hidden image: %0s", hidden_path);
        if ((^cfg_img[0]) === 1'bx)
            $fatal(1, "cannot load config image: %0s", config_path);

        cfg_word = cfg_img[0];
        $display("config-image test: op=%s N=%0d EFF=%0d CAS=%0d PREFETCH=%0d cfg=%02h",
                 (IMG_OP_BINPRES ? "binpres" : "ternary"), N, EFF, CAS,
                 PREFETCH, cfg_word);

        // -- reset -----------------------------------------------------------
        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // -- load the generated weight image through the host write port -----
        for (i = 0; i < WU_WORDS; i = i + 1)
            mem_write(i[ADDRW-1:0], weights[i]);
        for (i = 0; i < WD_WORDS; i = i + 1)
            mem_write(WD_BASE_A + i[ADDRW-1:0], weights[WU_WORDS + i]);
        wr_en   <= 1'b0;
        wr_addr <= {ADDRW{1'b0}};
        wr_data <= 8'h00;
        @(posedge clk);

        // -- write the generated config word; cfg_op is deliberately opposite
        write_cfg(cfg_word);
        cfg_op = IMG_OP_BINPRES ? 2'b00 : 2'b01;
        @(posedge clk);

        // -- one pass, then check every gate/act/output byte -----------------
        run_pass;
        check_pass;

        if (EXPECTED_CYCLES != 0 && cycles !== EXPECTED_CYCLES) begin
            errors = errors + 1;
            $display("FAIL: cycles=%0d expected %0d", cycles, EXPECTED_CYCLES);
        end

        if (errors == 0) begin
            if (IMG_OP_BINPRES)
                $display("*** TILE CONFIG-IMAGE TEST PASSED (op=binpres, N=%0d, EFF=%0d, cfg=%02h, cycles=%0d) ***",
                         N, EFF, cfg_word, cycles);
            else
                $display("*** TILE CONFIG-IMAGE TEST PASSED (op=ternary, N=%0d, EFF=%0d, cfg=%02h, cycles=%0d) ***",
                         N, EFF, cfg_word, cycles);
            $finish;
        end else begin
            $display("*** TILE CONFIG-IMAGE TEST FAILED (op=%s, %0d errors) ***",
                     (IMG_OP_BINPRES ? "binpres" : "ternary"), errors);
            $fatal(1, "config-image tile mismatch");
        end
    end

endmodule
