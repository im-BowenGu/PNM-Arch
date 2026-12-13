`timescale 1ns/1ps

// =============================================================================
// tb_open_tile_array — self-checking bench for the column-parallel OpenTile
// array (`open_tile_array.v`).
//
// What it proves:
//   1. TILES tiles start from one broadcast `start`, consume one broadcast
//      hidden vector, and produce TILES*N output rows.
//   2. Every (tile, row) result matches an exact integer oracle. Each tile gets
//      the same gate weights (`wu`) and a distinct down-projection slice
//      (`wd_t`), so the per-tile outputs differ and a mis-routed write or read
//      fails the check.
//   3. Per-tile runtime configuration is independent:
//        pass A: per-tile `cfg_op` (tile even ternary, tile odd binary
//                presence) with no memory-mapped config word,
//        pass B: write each tile's reserved CFG_ADDR through the host write
//                port with the *opposite* op while holding `cfg_op` at the
//                pass-A value. The valid config word must win per tile, so
//                each tile's result flips to the other op. Results are checked
//                against the per-tile oracle and must have changed from pass A.
//   4. The reported array cycle count is deterministic and equal to
//      EXPECTED_CYCLES (default 105 for the 4x2 smoke; override to 1491 for
//      16x8). Both passes must report the same count (the op does not change
//      latency).
//
// The bench prints "*** OPEN TILE ARRAY TEST PASSED ... ***" and
// "*** PER-TILE CONFIG CHECK PASSED ... ***", and calls $fatal on any mismatch
// or timeout.
//
// Compile (from the repository root):
//   iverilog -g2005 -I HDL/core -o /tmp/tb_open_tile_array.out \
//     implementations/profiles/tb_open_tile_array.v \
//     implementations/profiles/open_tile_array.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v \
//     HDL/clk_gate.v
//   vvp /tmp/tb_open_tile_array.out
//
// 16x8 (TILES=2) run; EXPECTED_CYCLES is the measured parallel count:
//   iverilog -g2005 -I HDL/core -o /tmp/tb_open_tile_array_16x8.out \
//     -P tb_open_tile_array.N=16 -P tb_open_tile_array.EFF=8 \
//     -P tb_open_tile_array.EXPECTED_CYCLES=1491 \
//     implementations/profiles/tb_open_tile_array.v \
//     implementations/profiles/open_tile_array.v \
//     implementations/profiles/ternary_matvec_tile.v \
//     HDL/core/node.v HDL/core/node_mem.v HDL/core/arith_unit.v HDL/clk_gate.v
//   vvp /tmp/tb_open_tile_array_16x8.out
//
// TILES=4 at the small shape:
//   iverilog ... -P tb_open_tile_array.TILES=4 \
//     -P tb_open_tile_array.N=4 -P tb_open_tile_array.EFF=2 \
//     -P tb_open_tile_array.EXPECTED_CYCLES=105 ...
// =============================================================================

module tb_open_tile_array #(
    parameter TILES          = 2,
    parameter N              = 4,
    parameter EFF            = 2,
    parameter CAS            = 1,
    parameter MEM_STYLE      = 0,
    parameter EXPECTED_CYCLES = 105  // measured 4x2 parallel count; override per shape
);

    localparam GU_ROWS   = EFF;
    localparam WU_WORDS  = GU_ROWS * N;
    localparam WD_WORDS  = N * EFF;
    localparam WD_BASE   = WU_WORDS;
    localparam MEM_DEPTH = WU_WORDS + WD_WORDS;
    localparam ADDRW     = 16;
    localparam [ADDRW-1:0] WD_BASE_A = WD_BASE;
    localparam TW        = (TILES > 1) ? $clog2(TILES) : 1;

    localparam [ADDRW-1:0] CFG_ADDR        = {ADDRW{1'b1}};
    localparam [7:0]       CFG_SEL_TERNARY = 8'h02; // valid, op select 0
    localparam [7:0]       CFG_SEL_BINPRES = 8'h03; // valid, op select 1

    reg clk = 0;
    reg rst_n = 0;
    reg start = 0;

    wire        busy;
    wire        done;
    wire [31:0] cycles;

    reg [TW-1:0]       wr_tile = 0;
    reg                wr_en = 0;
    reg [ADDRW-1:0]    wr_addr = 0;
    reg [7:0]          wr_data = 0;

    reg                hidden_valid = 0;
    reg [7:0]          hidden_data = 0;

    reg [TILES*2-1:0]  cfg_op = 0;

    reg [TW-1:0]       out_tile = 0;
    reg [7:0]          out_addr = 0;
    wire [7:0]         out_val;

    // Common gate weights (duplicated in every tile) and one down slice/tile.
    reg [7:0] wu [0:WU_WORDS-1];
    reg [7:0] wd [0:TILES*WD_WORDS-1];
    reg [7:0] xv [0:N-1];

    // Exact oracles.  Gate/act are common because wu is common.
    reg [7:0] gate_t [0:EFF-1];
    reg [7:0] act_t  [0:EFF-1];
    reg [7:0] gate_b [0:EFF-1];
    reg [7:0] act_b  [0:EFF-1];
    reg [7:0] out_t  [0:TILES*N-1];
    reg [7:0] out_b  [0:TILES*N-1];

    // Pass bookkeeping.
    reg [TILES-1:0] expected_binpres;
    reg [7:0]       pass_a_obs [0:TILES*N-1];
    reg [TILES-1:0] changed;
    reg [31:0]      cycles_a, cycles_b;

    integer i, t, r, j, k;
    integer acc, acc_b;
    integer errors = 0;
    integer guard;
    integer differ;
    reg     done_seen = 0;

    open_tile_array #(
        .TILES(TILES), .N(N), .EFF(EFF), .MEM_DEPTH(MEM_DEPTH),
        .CAS(CAS), .ADDRW(ADDRW), .WIDTH(8),
        .PREFETCH(8), .MEM_STYLE(MEM_STYLE)
    ) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .busy(busy), .done(done), .cycles(cycles),
        .wr_tile(wr_tile), .wr_en(wr_en),
        .wr_addr(wr_addr), .wr_data(wr_data),
        .hidden_valid(hidden_valid), .hidden_data(hidden_data),
        .cfg_op(cfg_op),
        .out_tile(out_tile), .out_addr(out_addr), .out_val(out_val)
    );

    always #1 clk = ~clk;

    always @(posedge clk) begin
        if (done) done_seen <= 1'b1;
    end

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

    // Deterministic weight-code pattern with bytes that are ternary 0 but
    // binary-present (0x04, 0xFC) and ternary -1 but binary-present (0x02), so
    // the two ops differ on the same memory image.
    function [7:0] wcode;
        input integer idx;
        begin
            case (idx % 5)
                0:       wcode = 8'h01; // ternary +1, present +1
                1:       wcode = 8'h02; // ternary -1, present +1
                2:       wcode = 8'h00; // ternary  0, present  0
                3:       wcode = 8'h04; // ternary  0, present +1
                default: wcode = 8'hFC; // ternary  0, present +1
            endcase
        end
    endfunction

    task mem_write;
        input integer     tile;
        input [ADDRW-1:0] addr;
        input [7:0]       data;
        begin
            wr_tile <= tile[TW-1:0];
            wr_en   <= 1'b1;
            wr_addr <= addr;
            wr_data <= data;
            @(posedge clk);
        end
    endtask

    task write_cfg;
        input integer tile;
        input [7:0]   word;
        begin
            mem_write(tile, CFG_ADDR, word);
            wr_en   <= 1'b0;
            wr_addr <= {ADDRW{1'b0}};
            wr_data <= 8'h00;
            @(posedge clk);
        end
    endtask

    // One array pass: pulse start, stream N broadcast INT8 beats, wait for the
    // array done pulse, then wait for busy to fall.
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
                $display("FAIL: timeout waiting for array done (busy=%b cycles=%0d)",
                         busy, cycles);
                $fatal(1, "open tile array timeout");
            end

            if (busy !== 1'b0) begin
                errors = errors + 1;
                $display("FAIL: array busy should be low after done");
            end
            while (busy) @(posedge clk);
        end
    endtask

    // Check every (tile,row) result. pass 0 stores the observed vector; pass 1
    // checks that every tile's result changed from pass 0.
    task check_results;
        input integer pass;
        reg [7:0] expv;
        begin
            for (t = 0; t < TILES; t = t + 1) begin
                out_tile = t[TW-1:0];
                for (r = 0; r < N; r = r + 1) begin
                    out_addr = r[7:0];
                    #1;
                    expv = expected_binpres[t] ? out_b[t*N + r]
                                               : out_t[t*N + r];
                    if (out_val !== expv) begin
                        errors = errors + 1;
                        $display("FAIL: out[tile=%0d,row=%0d] got %02h expected %02h (pass %0d)",
                                 t, r, out_val, expv, pass);
                    end else begin
                        $display("out[tile=%0d,row=%0d] = %02h (expected %02h, pass %0d)",
                                 t, r, out_val, expv, pass);
                    end
                    if (pass == 0)
                        pass_a_obs[t*N + r] = out_val;
                    else if (out_val !== pass_a_obs[t*N + r])
                        changed[t] = 1'b1;
                end
            end
        end
    endtask

    task check_cycles;
        input [31:0] got;
        input integer pass;
        begin
            if (EXPECTED_CYCLES != 0 && got !== EXPECTED_CYCLES) begin
                errors = errors + 1;
                $display("FAIL: pass %0d cycles=%0d expected %0d",
                         pass, got, EXPECTED_CYCLES);
            end
        end
    endtask

    initial begin
        // -- weights and hidden vector --------------------------------------
        for (i = 0; i < WU_WORDS; i = i + 1)
            wu[i] = wcode(i);
        for (t = 0; t < TILES; t = t + 1)
            for (i = 0; i < WD_WORDS; i = i + 1)
                wd[t*WD_WORDS + i] = wcode(i + 2*t);

        for (i = 0; i < N; i = i + 1) begin
            case (i % 4)
                0:       xv[i] = 8'h05; //    5
                1:       xv[i] = 8'hFD; //   -3
                2:       xv[i] = 8'h7F; //  127
                default: xv[i] = 8'h80; // -128
            endcase
        end

        $display("array test: TILES=%0d N=%0d EFF=%0d weights/tile=%0d",
                 TILES, N, EFF, MEM_DEPTH);

        // -- exact integer oracles ------------------------------------------
        for (r = 0; r < EFF; r = r + 1) begin
            acc = 0;
            for (j = 0; j < N; j = j + 1)
                acc = acc + tern(wu[r*N + j]) * s8(xv[j]);
            gate_t[r] = acc[7:0];
            act_t[r]  = acc[7:0];

            acc_b = 0;
            for (j = 0; j < N; j = j + 1)
                acc_b = acc_b + present(wu[r*N + j]) * s8(xv[j]);
            gate_b[r] = acc_b[7:0];
            act_b[r]  = acc_b[7:0];
        end

        for (t = 0; t < TILES; t = t + 1) begin
            for (r = 0; r < N; r = r + 1) begin
                acc = 0;
                for (j = 0; j < EFF; j = j + 1)
                    acc = acc + tern(wd[t*WD_WORDS + r*EFF + j]) * s8(act_t[j]);
                out_t[t*N + r] = acc[7:0];

                acc_b = 0;
                for (j = 0; j < EFF; j = j + 1)
                    acc_b = acc_b + present(wd[t*WD_WORDS + r*EFF + j]) * s8(act_b[j]);
                out_b[t*N + r] = acc_b[7:0];
            end
        end

        // The two ops must differ per tile, or the per-tile config test would
        // pass without changing anything.
        for (t = 0; t < TILES; t = t + 1) begin
            differ = 0;
            for (r = 0; r < N; r = r + 1)
                if (out_t[t*N + r] != out_b[t*N + r]) differ = 1;
            if (differ == 0) begin
                errors = errors + 1;
                $display("FAIL: tile %0d ternary and binary oracles are identical", t);
            end
        end

        // Distinct down slices must produce distinct rows across tiles.
        for (t = 1; t < TILES; t = t + 1) begin
            differ = 0;
            for (r = 0; r < N; r = r + 1)
                if (out_t[t*N + r] != out_t[(t-1)*N + r]) differ = 1;
            if (differ == 0) begin
                errors = errors + 1;
                $display("FAIL: tiles %0d and %0d have identical down slices", t-1, t);
            end
        end

        // -- reset and load the same wu + a distinct wd into every tile -----
        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        for (t = 0; t < TILES; t = t + 1) begin
            for (i = 0; i < WU_WORDS; i = i + 1)
                mem_write(t, i[ADDRW-1:0], wu[i]);
            for (i = 0; i < WD_WORDS; i = i + 1)
                mem_write(t, WD_BASE_A + i[ADDRW-1:0], wd[t*WD_WORDS + i]);
        end
        wr_en   <= 1'b0;
        wr_tile <= {TW{1'b0}};
        wr_addr <= {ADDRW{1'b0}};
        wr_data <= 8'h00;
        @(posedge clk);

        // -- pass A: independent per-tile cfg_op ----------------------------
        // Even tiles: ternary (00). Odd tiles: binary presence (01). No
        // CFG_ADDR write yet, so the reset (invalid) config word falls back to
        // the per-tile cfg_op input.
        for (t = 0; t < TILES; t = t + 1) begin
            cfg_op[2*t +: 2]   = (t % 2 == 0) ? 2'b00 : 2'b01;
            expected_binpres[t] = (t % 2 == 1);
            changed[t]          = 1'b0;
        end
        @(posedge clk);

        run_pass;
        cycles_a = cycles;
        check_cycles(cycles_a, 0);
        check_results(0);

        // -- pass B: per-tile memory-mapped config word ---------------------
        // Write the opposite op into each tile's own CFG_ADDR and keep cfg_op
        // at its pass-A value. The valid config word must win per tile.
        for (t = 0; t < TILES; t = t + 1) begin
            write_cfg(t, (t % 2 == 0) ? CFG_SEL_BINPRES : CFG_SEL_TERNARY);
            cfg_op[2*t +: 2]    = (t % 2 == 0) ? 2'b00 : 2'b01;
            expected_binpres[t] = (t % 2 == 0);
        end
        @(posedge clk);

        run_pass;
        cycles_b = cycles;
        check_cycles(cycles_b, 1);
        check_results(1);

        if (cycles_a !== cycles_b) begin
            errors = errors + 1;
            $display("FAIL: cycle count changed between passes (%0d vs %0d)",
                     cycles_a, cycles_b);
        end

        for (t = 0; t < TILES; t = t + 1)
            if (!changed[t]) begin
                errors = errors + 1;
                $display("FAIL: tile %0d result did not change after its CFG_ADDR write",
                         t);
            end

        if (errors == 0) begin
            $display("*** PER-TILE CONFIG CHECK PASSED (TILES=%0d, cfg_op + CFG_ADDR) ***",
                     TILES);
            $display("*** OPEN TILE ARRAY TEST PASSED (TILES=%0d, N=%0d, EFF=%0d, cycles=%0d) ***",
                     TILES, N, EFF, cycles_b);
            $finish;
        end else begin
            $display("*** OPEN TILE ARRAY TEST FAILED (%0d errors) ***", errors);
            $fatal(1, "open tile array mismatch");
        end
    end

endmodule
