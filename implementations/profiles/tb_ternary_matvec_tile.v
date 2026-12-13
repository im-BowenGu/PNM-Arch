`timescale 1ns/1ps

// =============================================================================
// tb_ternary_matvec_tile — self-checking testbench for the VeriFabric/OpenTile
// near-memory matvec tile.
//
// MODE selects which behaviour the bench checks (this is a *testbench*
// parameter; the RTL is the same in every mode and the op is selected at
// runtime by the tile's cfg_op input):
//
//   MODE = 0 (default): ternary {-1,0,+1} x INT8 select-add matvec, exactly
//                       the original run and cycle count.  Prints
//                       "TERNARY MATVEC TILE TEST PASSED".
//   MODE = 1:           binary-presence accumulate: a nonzero weight byte is
//                       +1, zero is 0, against the same INT8 activations and
//                       the same select-add engine.  Prints
//                       "BINARY-PRESENCE MATVEC TILE TEST PASSED".
//   MODE = 2:           combined proof: load one weight image, run cfg_op=0
//                       (ternary), then reconfigure cfg_op=1 at runtime and
//                       run the binary-presence op on the *same* synthesized
//                       tile and memory image; both oracles are checked and
//                       the two result vectors must differ.  Prints
//                       "MULTI-MODE TILE TEST PASSED".
//   MODE = 3:           memory-image reconfiguration: load one weight image,
//                       then reprogram the op by writing a config word through
//                       the host write port to the reserved CFG_ADDR (not the
//                       cfg_op input).  Run ternary, overwrite the config word
//                       with the binary-presence select, run binary presence on
//                       the same synthesized tile and memory image; both exact
//                       oracles are checked and the results must differ.
//                       cfg_op is held at 2'b01 for both passes, so a pass that
//                       ignored the valid config word would use the wrong op
//                       and fail.  Prints "MEMORY-IMAGE RECONFIG TILE TEST
//                       PASSED".
//
// The default N=4, EFF=2 keeps the run short; override the parameters to
// measure the shipped 16x8 tile (see the -P lines below).  The bench:
//   1. builds deterministic weight codes and INT8 activations,
//   2. computes the exact integer oracle for the selected op(s),
//   3. loads the gate/down weights into node_mem through the host write port,
//   4. pulses start and streams the hidden vector,
//   5. waits for done, checks the debug gate/act values and every output row,
//   6. prints PASS/FAIL and the deterministic cycle count.
//
// Compile (from the repository root):
//   iverilog -g2005 -I HDL/core -o /tmp/tb_ternary_matvec_tile.out \
//     implementations/profiles/tb_ternary_matvec_tile.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v \
//     HDL/clk_gate.v
//   vvp /tmp/tb_ternary_matvec_tile.out
//
// 16x8 tile:
//   iverilog -g2005 -I HDL/core -o /tmp/tb_tile_16x8.out \
//     -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
//     implementations/profiles/tb_ternary_matvec_tile.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v \
//     HDL/clk_gate.v
//   vvp /tmp/tb_tile_16x8.out
//
// Block-RAM variant (same cycle count for the same CAS):
//   iverilog -g2005 -I HDL/core -o /tmp/tb_tile_bram.out \
//     -P tb_ternary_matvec_tile.N=16 -P tb_ternary_matvec_tile.EFF=8 \
//     -P tb_ternary_matvec_tile.MEM_STYLE=1 \
//     implementations/profiles/tb_ternary_matvec_tile.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/node_mem_bram.v \
//     HDL/core/arith_unit.v HDL/clk_gate.v
//   vvp /tmp/tb_tile_bram.out
// =============================================================================

module tb_ternary_matvec_tile #(
    parameter N         = 4,
    parameter EFF       = 2,
    parameter CAS       = 1,
    parameter MEM_STYLE = 0,  // 0: behavioural node_mem, 1: BRAM node_mem_bram
    parameter MODE      = 0   // 0: ternary, 1: binary-presence, 2: both
);

    localparam GU_ROWS   = EFF;
    localparam WU_WORDS  = GU_ROWS * N;
    localparam WD_WORDS  = N * EFF;
    localparam WD_BASE   = WU_WORDS;
    localparam MEM_DEPTH = WU_WORDS + WD_WORDS;
    localparam ADDRW     = 16;
    localparam [ADDRW-1:0] WD_BASE_A = WD_BASE;

    // Memory-mapped config word (see ternary_matvec_tile.v):
    //   bit 0 = op select (0 ternary, 1 binary presence)
    //   bit 1 = valid/enable
    localparam [ADDRW-1:0] CFG_ADDR          = {ADDRW{1'b1}};
    localparam [7:0]       CFG_SEL_TERNARY   = 8'h02; // valid, op select 0
    localparam [7:0]       CFG_SEL_BINPRES   = 8'h03; // valid, op select 1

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

    // Runtime op select driven into the tile.  cfg_op is not an elaboration
    // parameter of the DUT: mode changes here reconfigure the same RTL.
    reg [1:0]          cfg_op = 2'b00;

    reg [7:0]          out_addr = 0;
    wire [7:0]         out_val;

    reg [7:0]          dbg_addr = 0;
    wire [7:0]         gate_val;
    wire [7:0]         up_val;
    wire [7:0]         act_val;

    // Known inputs.  Weight bytes carry the 2-bit ternary code in the low
    // bits: 01 = +1, 10 = -1, 00/11 = 0.  INT8 activations use two's
    // complement (0x05 = 5, 0xFD = -3, 0x7F = 127, 0x80 = -128).
    reg [7:0] wu [0:WU_WORDS-1];
    reg [7:0] wd [0:WD_WORDS-1];
    reg [7:0] xv [0:N-1];

    // Ternary oracle results.
    reg [7:0] gate_expected [0:EFF-1];
    reg [7:0] act8           [0:EFF-1];
    reg [7:0] expected       [0:N-1];

    // Binary-presence oracle results (present(w) = w != 0).
    reg [7:0] gate_expected_b [0:EFF-1];
    reg [7:0] act8_b          [0:EFF-1];
    reg [7:0] expected_b      [0:N-1];

    integer i, r, j, k;
    integer acc, acc_b;
    integer errors = 0;
    integer guard;
    integer differ;
    reg [31:0] cycles0, cycles1;
    reg     done_seen = 0;

    ternary_matvec_tile #(
        .N(N), .EFF(EFF), .MEM_DEPTH(MEM_DEPTH),
        .CAS(CAS), .ADDRW(ADDRW), .WIDTH(8), .MEM_STYLE(MEM_STYLE)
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

    // Exact ternary semantics matching arith_unit CU 11.
    function integer tern;
        input [7:0] code;
        begin
            case (code[1:0])
                2'b01:   tern = 1;
                2'b10:   tern = -1;
                default: tern = 0;
            endcase
        end
    endfunction

    // Binary-presence weight: any nonzero byte is +1, zero is 0.
    function integer present;
        input [7:0] code;
        begin
            present = (code != 8'h00) ? 1 : 0;
        end
    endfunction

    function integer s8;
        input [7:0] v;
        reg signed [7:0] sv;
        begin
            sv = v;
            s8 = {{24{sv[7]}}, sv};
        end
    endfunction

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

    task load_weights;
        begin
            @(posedge clk);
            for (i = 0; i < WU_WORDS; i = i + 1)
                mem_write(i[ADDRW-1:0], wu[i]);
            for (i = 0; i < WD_WORDS; i = i + 1)
                mem_write(WD_BASE_A + i[ADDRW-1:0], wd[i]);
            wr_en   <= 1'b0;
            wr_addr <= {ADDRW{1'b0}};
            wr_data <= 8'h00;
            @(posedge clk);
        end
    endtask

    // Write the memory-mapped config word through the host write port, then
    // park the port.  The tile latches the word on the write edge and does not
    // forward it to node_mem.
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

    // One full pass: pulse start, stream N INT8 beats, wait for done, then
    // wait for busy to fall so the next pass (MODE 2) can start.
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
                $display("FAIL: timeout waiting for done (busy=%b cycles=%0d)", busy, cycles);
                $fatal(1, "ternary matvec tile timeout");
            end

            if (busy !== 1'b0) begin
                errors = errors + 1;
                $display("FAIL: busy should be low after done");
            end
            while (busy) @(posedge clk);
        end
    endtask

    // Check the result windows against mode 0 (ternary) or mode 1
    // (binary-presence) oracle.
    task check_pass;
        input integer mode;
        reg [7:0] expv;
        begin
            for (k = 0; k < EFF; k = k + 1) begin
                dbg_addr = k[7:0];
                #1;
                if (mode == 0) begin
                    if (gate_val !== gate_expected[k]) begin
                        errors = errors + 1;
                        $display("FAIL: gate[%0d] got %02h expected %02h",
                                 k, gate_val, gate_expected[k]);
                    end
                    if (act_val !== act8[k]) begin
                        errors = errors + 1;
                        $display("FAIL: act[%0d] got %02h expected %02h",
                                 k, act_val, act8[k]);
                    end
                end else begin
                    if (gate_val !== gate_expected_b[k]) begin
                        errors = errors + 1;
                        $display("FAIL: gate[%0d] got %02h expected %02h",
                                 k, gate_val, gate_expected_b[k]);
                    end
                    if (act_val !== act8_b[k]) begin
                        errors = errors + 1;
                        $display("FAIL: act[%0d] got %02h expected %02h",
                                 k, act_val, act8_b[k]);
                    end
                end
                if (up_val !== 8'h00) begin
                    errors = errors + 1;
                    $display("FAIL: up[%0d] got %02h expected 00 (CU_TYPE 8)", k, up_val);
                end
            end

            for (k = 0; k < N; k = k + 1) begin
                out_addr = k[7:0];
                #1;
                expv = (mode == 0) ? expected[k] : expected_b[k];
                if (out_val !== expv) begin
                    errors = errors + 1;
                    $display("FAIL: out[%0d] got %02h expected %02h",
                             k, out_val, expv);
                end else begin
                    $display("out[%0d] = %02h (expected %02h)", k, out_val, expv);
                end
            end
        end
    endtask

    initial begin
        // -- known weights ---------------------------------------------------
        // MODE 0 keeps the original deterministic ternary pattern so the
        // default run and cycle count are unchanged.  The multi-mode weights
        // include bytes that are ternary 0 (0x04, 0xFC) but binary-present,
        // and bytes that are ternary -1 (0x02) but binary-present, so the two
        // ops produce different results on the same memory image.
        for (i = 0; i < WU_WORDS; i = i + 1) begin
            if (MODE == 0) begin
                case (i % 3)
                    0:       wu[i] = 8'h01; // +1
                    1:       wu[i] = 8'h02; // -1
                    default: wu[i] = 8'h00; //  0
                endcase
            end else begin
                case (i % 5)
                    0:       wu[i] = 8'h01; // ternary +1, present +1
                    1:       wu[i] = 8'h02; // ternary -1, present +1
                    2:       wu[i] = 8'h00; // ternary  0, present  0
                    3:       wu[i] = 8'h04; // ternary  0, present +1
                    default: wu[i] = 8'hFC; // ternary  0, present +1
                endcase
            end
        end
        for (i = 0; i < WD_WORDS; i = i + 1) begin
            if (MODE == 0) begin
                case (i % 3)
                    0:       wd[i] = 8'h01; // +1
                    1:       wd[i] = 8'h02; // -1
                    default: wd[i] = 8'h01; // +1
                endcase
            end else begin
                case (i % 5)
                    0:       wd[i] = 8'h01; // ternary +1, present +1
                    1:       wd[i] = 8'h02; // ternary -1, present +1
                    2:       wd[i] = 8'h00; // ternary  0, present  0
                    3:       wd[i] = 8'h04; // ternary  0, present +1
                    default: wd[i] = 8'hFC; // ternary  0, present +1
                endcase
            end
        end

        // Signed INT8 extremes plus small values.
        for (i = 0; i < N; i = i + 1) begin
            case (i % 4)
                0:       xv[i] = 8'h05; //    5
                1:       xv[i] = 8'hFD; //   -3
                2:       xv[i] = 8'h7F; //  127
                default: xv[i] = 8'h80; // -128
            endcase
        end
        $display("tile test: N=%0d EFF=%0d weights=%0d", N, EFF, MEM_DEPTH);
        if (MODE == 1 || MODE == 2)
            $display("tile test: mode=%0d (runtime cfg_op select)", MODE);
        else if (MODE == 3)
            $display("tile test: mode=3 (host write port config word @ %04h)", CFG_ADDR);

        // -- exact oracles ---------------------------------------------------
        // Ternary.
        for (r = 0; r < EFF; r = r + 1) begin
            acc = 0;
            for (j = 0; j < N; j = j + 1)
                acc = acc + tern(wu[r*N + j]) * s8(xv[j]);
            gate_expected[r] = acc[7:0];
            act8[r]          = acc[7:0];
        end
        for (r = 0; r < N; r = r + 1) begin
            acc = 0;
            for (j = 0; j < EFF; j = j + 1)
                acc = acc + tern(wd[r*EFF + j]) * s8(act8[j]);
            expected[r] = acc[7:0];
        end

        // Binary presence.
        for (r = 0; r < EFF; r = r + 1) begin
            acc_b = 0;
            for (j = 0; j < N; j = j + 1)
                acc_b = acc_b + present(wu[r*N + j]) * s8(xv[j]);
            gate_expected_b[r] = acc_b[7:0];
            act8_b[r]          = acc_b[7:0];
        end
        for (r = 0; r < N; r = r + 1) begin
            acc_b = 0;
            for (j = 0; j < EFF; j = j + 1)
                acc_b = acc_b + present(wd[r*EFF + j]) * s8(act8_b[j]);
            expected_b[r] = acc_b[7:0];
        end

        // MODE 2/3 only prove something if the two ops actually differ on this
        // weight image.  Fail loudly if the vectors are identical.
        differ = 0;
        for (i = 0; i < N; i = i + 1)
            if (expected[i] != expected_b[i]) differ = 1;
        if ((MODE == 2 || MODE == 3) && differ == 0) begin
            errors = errors + 1;
            $display("FAIL: ternary and binary-presence oracles are identical; test is not distinguishing modes");
        end

        // -- reset -----------------------------------------------------------
        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // -- load weights through the host write port (once, for MODE 2) -----
        load_weights;

        if (MODE == 0) begin
            cfg_op = 2'b00;
            run_pass;
            check_pass(0);
            cycles0 = cycles;
            if (errors == 0) begin
                $display("*** TERNARY MATVEC TILE TEST PASSED (cycles=%0d) ***", cycles0);
                $finish;
            end else begin
                $display("*** TERNARY MATVEC TILE TEST FAILED (%0d errors) ***", errors);
                $fatal(1, "ternary matvec tile mismatch");
            end
        end else if (MODE == 1) begin
            cfg_op = 2'b01;
            run_pass;
            check_pass(1);
            cycles1 = cycles;
            if (errors == 0) begin
                $display("*** BINARY-PRESENCE MATVEC TILE TEST PASSED (cycles=%0d) ***", cycles1);
                $finish;
            end else begin
                $display("*** BINARY-PRESENCE MATVEC TILE TEST FAILED (%0d errors) ***", errors);
                $fatal(1, "binary-presence matvec tile mismatch");
            end
        end else if (MODE == 2) begin
            // Same synthesized RTL, same weight image: run ternary, then
            // reconfigure cfg_op at runtime and run binary presence.
            cfg_op = 2'b00;
            run_pass;
            check_pass(0);
            cycles0 = cycles;

            cfg_op = 2'b01;
            @(posedge clk);
            run_pass;
            check_pass(1);
            cycles1 = cycles;

            if (errors == 0) begin
                $display("*** MULTI-MODE TILE TEST PASSED (ternary cycles=%0d, binpres cycles=%0d) ***",
                         cycles0, cycles1);
                $finish;
            end else begin
                $display("*** MULTI-MODE TILE TEST FAILED (%0d errors) ***", errors);
                $fatal(1, "multi-mode tile mismatch");
            end
        end else begin
            // MODE 3: reprogram the op through the host write port instead of
            // cfg_op.  Hold cfg_op at binary presence for both passes so the
            // valid ternary config word must win the first pass; then overwrite
            // the word to select binary presence for the second pass.
            cfg_op = 2'b01;
            write_cfg(CFG_SEL_TERNARY);
            run_pass;
            check_pass(0);
            cycles0 = cycles;

            write_cfg(CFG_SEL_BINPRES);
            run_pass;
            check_pass(1);
            cycles1 = cycles;

            if (errors == 0) begin
                $display("*** MEMORY-IMAGE RECONFIG TILE TEST PASSED (ternary cycles=%0d, binpres cycles=%0d) ***",
                         cycles0, cycles1);
                $finish;
            end else begin
                $display("*** MEMORY-IMAGE RECONFIG TILE TEST FAILED (%0d errors) ***", errors);
                $fatal(1, "memory-image reconfig tile mismatch");
            end
        end
    end

endmodule
