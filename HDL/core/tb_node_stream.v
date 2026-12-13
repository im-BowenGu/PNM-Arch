`timescale 1ns/1ps

// tb_node_stream — equivalence test for the node's external weight path.
//
// node.v's STREAM_WEIGHTS=1 mode reads every MAC operand from the external
// wreq_* port instead of the on-chip weight registers. That is the near-memory
// path: the expert's weights live in the node's LPDDR6, and only the hidden
// state arrives over the fabric.
//
// This bench instantiates the same node twice — once with the registers, once
// with the external port — feeds both the same hidden vector, and requires
// every output word to match. The register path is separately checked against
// a software oracle by node_reference_test.py, so matching it closes the chain.
//
// Compile: iverilog -g2005 -I HDL/core -o tb_node_stream.out \
//            HDL/core/tb_node_stream.v HDL/core/node.v HDL/core/arith_unit.v \
//            HDL/core/bf16_fma.v HDL/core/fma_core.v HDL/clk_gate.v

module tb_node_stream #(
    parameter N       = 4,
    parameter EFF     = 2,
    parameter CU_TYPE = 0,
    parameter WIDTH   = 16
)();

    localparam GU_ROWS = (CU_TYPE == 0) ? (2 * EFF) : EFF;
    localparam WU_WORDS = GU_ROWS * N;
    localparam WD_WORDS = N * EFF;

    reg clk = 0, rst_n = 0;
    reg start = 0;
    reg hidden_valid = 0;
    reg [WIDTH-1:0] hidden_data = 0;
    reg weight_load = 0, weight_sel = 0;
    reg [15:0] weight_addr = 0;
    reg [WIDTH-1:0] weight_data = 0;
    reg [7:0] out_addr = 0, dbg_addr = 0;

    // -- node A: registers --------------------------------------------------
    wire        a_done;
    wire [WIDTH-1:0] a_out, a_gate, a_up, a_act;

    node #(.N(N), .EFF(EFF), .CU_TYPE(CU_TYPE), .WIDTH(WIDTH),
           .STREAM_WEIGHTS(0)) u_reg (
        .clk(clk), .rst_n(rst_n),
        .start(start), .done(a_done),
        .hidden_valid(hidden_valid), .hidden_data(hidden_data),
        .weight_load(weight_load), .weight_sel(weight_sel),
        .weight_addr(weight_addr), .weight_data(weight_data),
        .out_addr(out_addr), .out_val(a_out),
        .dbg_addr(dbg_addr), .gate_val(a_gate), .up_val(a_up), .act_val(a_act)
    );

    // -- node B: external weight port ---------------------------------------
    wire        b_done;
    wire [WIDTH-1:0] b_out, b_gate, b_up, b_act;
    wire        b_wreq_valid, b_wreq_sel;
    wire [31:0] b_wreq_addr;
    wire [WIDTH-1:0] b_wreq_data;

    node #(.N(N), .EFF(EFF), .CU_TYPE(CU_TYPE), .WIDTH(WIDTH),
           .STREAM_WEIGHTS(1)) u_str (
        .clk(clk), .rst_n(rst_n),
        .start(start), .done(b_done),
        .hidden_valid(hidden_valid), .hidden_data(hidden_data),
        .weight_load(weight_load), .weight_sel(weight_sel),
        .weight_addr(weight_addr), .weight_data(weight_data),
        .out_addr(out_addr), .out_val(b_out),
        .dbg_addr(dbg_addr), .gate_val(b_gate), .up_val(b_up), .act_val(b_act),
        .wreq_valid(b_wreq_valid), .wreq_sel(b_wreq_sel),
        .wreq_addr(b_wreq_addr), .wreq_ready(1'b1),
        .wreq_data(b_wreq_data)
    );

    // -- external weight store, as a memory would present it -----------------
    reg [WIDTH-1:0] wu [0:WU_WORDS-1];
    reg [WIDTH-1:0] wd [0:WD_WORDS-1];
    reg [WIDTH-1:0] xv [0:N-1];
    reg  [WIDTH-1:0] b_wdata_r;
    integer m;

    always @* begin
        if (b_wreq_sel)
            b_wdata_r = wd[b_wreq_addr[15:0]];
        else
            b_wdata_r = wu[b_wreq_addr[15:0]];
    end

    assign b_wreq_data = b_wdata_r;

    always #1 clk = ~clk;

    // `done` is a one-cycle pulse; latch it so the wait cannot race it.
    reg a_seen = 0, b_seen = 0;
    always @(posedge clk) begin
        if (a_done) a_seen <= 1'b1;
        if (b_done) b_seen <= 1'b1;
    end

    // The engine clock must be stopped while the node sits idle. This is the
    // power optimization: the MAC array behind it is the node's power-dominant
    // term once it is widened, and it is idle between expert passes.
    integer eng_edges = 0;
    reg     eng_idle_window = 0;
    always @(posedge u_str.eng_clk) begin
        if (eng_idle_window) eng_edges = eng_edges + 1;
    end

    integer i;
    integer errors = 0;
    integer guard;

    task chk;
        input cond;
        input [255:0] tag;
        begin
            if (cond !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL [%0s] @%0t", tag, $time);
            end
        end
    endtask

    initial begin
        for (i = 0; i < WU_WORDS; i = i + 1) wu[i] = 16'h3C00 + i[15:0]; // 1.0 + i
        for (i = 0; i < WD_WORDS; i = i + 1) wd[i] = 16'h3800 + i[15:0]; // 0.5 + i
        for (i = 0; i < N; i = i + 1) xv[i] = 16'h4000 + i[15:0];         // 2.0 + i

        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // ---- preload node A's registers -----------------------------------
        for (i = 0; i < WU_WORDS; i = i + 1) begin
            @(posedge clk);
            weight_addr <= i; weight_data <= wu[i]; weight_sel <= 0; weight_load <= 1;
        end
        for (i = 0; i < WD_WORDS; i = i + 1) begin
            @(posedge clk);
            weight_addr <= i; weight_data <= wd[i]; weight_sel <= 1; weight_load <= 1;
        end
        @(posedge clk);
        weight_load <= 0;
        @(posedge clk);

        // ---- run both nodes ------------------------------------------------
        start <= 1;
        @(posedge clk);
        start <= 0;

        for (i = 0; i < N; i = i + 1) begin
            @(posedge clk);
            hidden_valid <= 1;
            hidden_data  <= xv[i];
        end
        @(posedge clk);
        hidden_valid <= 0;
        hidden_data  <= 0;

        guard = 0;
        while ((!a_seen || !b_seen) && guard < 20000) begin
            @(posedge clk);
            guard = guard + 1;
        end
        chk(a_seen === 1'b1, "node A done");
        chk(b_seen === 1'b1, "node B done");
        if (guard >= 20000)
            $display("FAIL [timeout] A st=%0d row=%0d col=%0d | B st=%0d row=%0d col=%0d",
                     u_reg.x_state, u_reg.row_ptr, u_reg.col_ptr,
                     u_str.x_state, u_str.row_ptr, u_str.col_ptr);

        // ---- compare every output word -------------------------------------
        for (i = 0; i < N; i = i + 1) begin
            out_addr = i[7:0];
            #1;
            if (a_out !== b_out) begin
                errors = errors + 1;
                $display("FAIL [out %0d] reg=%h stream=%h", i, a_out, b_out);
            end
        end

        // ---- compare the activation intermediates too -----------------------
        for (i = 0; i < EFF; i = i + 1) begin
            dbg_addr = i[7:0];
            #1;
            chk(a_gate === b_gate, "gate match");
            chk(a_up   === b_up,   "up match");
            chk(a_act  === b_act,  "act match");
        end

        // ---- the engine clock must be stopped now that the node is idle ---
        eng_idle_window = 1'b1;
        repeat (40) @(posedge clk);
        eng_idle_window = 1'b0;
        chk(eng_edges === 0, "engine clock gated while idle");
        if (eng_edges !== 0)
            $display("FAIL [clock gate] %0d engine clock edges while idle", eng_edges);

        if (errors == 0)
            $display("*** NODE STREAM TEST PASSED ***");
        else
            $display("*** NODE STREAM TEST FAILED (%0d errors) ***", errors);
        $finish;
    end

endmodule
