`timescale 1ns/1ps

// =============================================================================
// ternary_matvec_tile — BitNet b1.58 near-memory inference tile profile
//
// A small, synthesizable integration profile around the compute node:
//
//   host write port ──> node_mem (CHANNELS=1) ──> wreq_* ──> node (CU_TYPE 8)
//   hidden ingest ──────────────────────────────────────────> node
//
// The node runs a ternary (1.58-bit) weight x INT8 activation matvec.  Each
// MAC operand is fetched from the node's local memory over the node's
// `wreq_*` near-memory path (STREAM_WEIGHTS=1).  The tile is deliberately
// small: it is an FPGA-friendly RTL/profile artifact, not a claim about the
// full 512-node fabric.
//
// Numerical contract (CU_TYPE 8, node.v / arith_unit CU 11):
//   weight byte b: low two bits 01 -> +1, 10 -> -1, otherwise 0
//   activation a: signed INT8
//   accumulate:   INT32
//   gate[row] = sum_j tern(wu[row,j]) * s8(hidden[j])
//   act[row]  = gate[row]                         (identity activation)
//   out[r]    = sum_j tern(wd[r,j]) * s8(act[j])  (low byte of each act)
//
// GU_ROWS = EFF for CU_TYPE 8: the gate/up fusion is only used by BF16, so
// this profile stores and streams EFF gate rows and N down rows.  The node's
// internal weight arrays are unused because STREAM_WEIGHTS=1; the weights
// live in node_mem and are loaded through the host write port.
//
// Weight address map in node_mem (CHANNELS=1):
//   [0, EFF*N)                  gate rows: wu[row*N + j]
//   [EFF*N, EFF*N + N*EFF)      down rows: wd[row*EFF + j]
// node.wreq_sel selects the region: 0 = gate (wu), 1 = down (wd).  The tile
// adds EFF*N to the node's down-region offset before issuing the memory read.
//
// Memory handshake: the node requests one word at a time and holds
// wreq_valid until wreq_ready.  A small read-ahead FIFO hides the node_mem
// CAS latency: on a cache miss the tile starts a PREFETCH-word burst at the
// requested address and serves subsequent sequential words from the FIFO, so
// the steady-state cost is the node's own three-cycle MAC cadence rather than
// one memory round trip per weight.  The absolute weight stream is contiguous
// across the gate and down regions (0 .. 2*EFF*N-1), so the FIFO only restarts
// on the first request.  The memory backing store must hold at least
// EFF*N + N*EFF words; this is checked by the testbench, not by elaboration.
//
// Runtime op select: `cfg_op` is an input register sampled at `start`, so the
// same synthesized tile runs more than one operation without resynthesis.
//   cfg_op = 2'b00 (default): the ternary {-1,0,+1} select-add matvec above.
//   cfg_op = 2'b01:           binary-presence accumulate.  A weight byte is
//                             decoded to +1 when it is nonzero and 0 otherwise
//                             before the same select-add engine, i.e.
//                             gate[row] = sum_j present(wu[row,j]) * s8(hidden[j])
//                             with present(w) = (w != 0).  This is a real
//                             second op (binary weight x INT8 activation), not
//                             a tagged-ternary result: bytes such as 0x04 or
//                             0xFC are ternary 0 but binary-present +1.
// The op is latched per pass; changing `cfg_op` mid-pass has no effect and the
// input must be stable before the accepted `start` pulse.  Any other code
// falls back to the ternary op.
//
// Memory-mapped config image: a host write to CFG_ADDR (ADDRW all-ones, outside
// the weight region) latches a config word instead of writing node_mem.  The
// word is written through the existing host write port, so a config image can
// be loaded exactly like a weight image:
//   cfg word bit 0: op select, 0 = ternary, 1 = binary presence
//   cfg word bit 1: valid/enable; when 0 the word is ignored
//   cfg word bits [WIDTH-1:2]: reserved, write 0
// Reset leaves the word at 0 (invalid), so the default behavior is unchanged.
// Effective op precedence, sampled at the accepted `start` edge:
//   memory-mapped config when bit 1 is set, else the `cfg_op` input, else
//   ternary.  Writing the config does not rewind or reset the tile; the next
//   accepted start uses the new word.
//
// MEM_STYLE=0 (default) keeps the behavioural node_mem used by simulation.
// MEM_STYLE=1 replaces it with node_mem_bram, a synchronous-read banked memory
// that infers FPGA block RAM.  The port contract and (for the same CAS) the
// external cycle timing are identical, so the profile testbench can switch
// styles with -P tb_ternary_matvec_tile.MEM_STYLE=1 and still check the same
// result and cycle count.
//
// The `cycles` counter counts cycles from the accepted start pulse through
// the cycle in which the node's one-cycle done pulse is observed.  It is a
// deterministic software-side metric, not a silicon measurement.
// =============================================================================

module ternary_matvec_tile #(
    parameter N         = 16,     // hidden width
    parameter EFF       = 8,      // intermediate width (GU_ROWS = EFF)
    parameter MEM_DEPTH = 256,    // words per channel in node_mem (>= 2*N*EFF)
    parameter CAS       = 1,      // node_mem read latency (cycles)
    parameter ADDRW     = 16,     // node_mem address width
    parameter WIDTH     = 8,      // must be 8 for CU_TYPE 8
    parameter PREFETCH  = 8,      // words per read-ahead burst
    parameter MEM_STYLE = 0       // 0: behavioural node_mem, 1: BRAM node_mem_bram
)(
    input  wire                 clk,
    input  wire                 rst_n,

    // -- control ------------------------------------------------------------
    input  wire                 start,      // one-cycle pulse while busy=0
    output wire                 busy,
    output wire                 done,
    output wire [31:0]          cycles,

    // -- host-side weight load into node_mem --------------------------------
    input  wire                 wr_en,
    input  wire [ADDRW-1:0]     wr_addr,
    input  wire [WIDTH-1:0]     wr_data,

    // -- hidden activation ingest (one INT8 beat per cycle) -----------------
    input  wire                 hidden_valid,
    input  wire [WIDTH-1:0]     hidden_data,

    // -- runtime op select (latched at start; additive, default 0) ----------
    input  wire [1:0]           cfg_op,

    // -- result peek window -------------------------------------------------
    input  wire [7:0]           out_addr,
    output wire [WIDTH-1:0]     out_val,

    // -- validation-only debug peek -----------------------------------------
    input  wire [7:0]           dbg_addr,
    output wire [WIDTH-1:0]     gate_val,
    output wire [WIDTH-1:0]     up_val,
    output wire [WIDTH-1:0]     act_val
);

    // CU_TYPE 8 computes only the gate projection; the activation is the
    // identity, so the up projection is not used.
    localparam GU_ROWS = EFF;
    localparam WU_WORDS = GU_ROWS * N;
    localparam WD_BASE  = WU_WORDS;

    localparam [ADDRW-1:0] WD_BASE_A   = WD_BASE;
    localparam [ADDRW-1:0] TOTAL_WORDS = 2 * GU_ROWS * N;
    localparam [ADDRW-1:0] PF_WORDS    = PREFETCH;

    // Host-write address reserved for the memory-mapped config word.  It is
    // outside the weight region and outside MEM_DEPTH, and is never forwarded
    // to node_mem.
    localparam [ADDRW-1:0] CFG_ADDR    = {ADDRW{1'b1}};
    localparam integer     CFG_OP_BIT  = 0;  // 0 = ternary, 1 = binary presence
    localparam integer     CFG_VAL_BIT = 1;  // 1 = config word is valid
    localparam [1:0]       CFG_OP_BINPRES = 2'b01;

    reg [WIDTH-1:0] cfg_word_r;
    wire            cfg_valid   = cfg_word_r[CFG_VAL_BIT];
    wire            cfg_binpres = cfg_word_r[CFG_OP_BIT];
    wire            op_binpres  = cfg_valid ? cfg_binpres
                                            : (cfg_op == CFG_OP_BINPRES);
    wire            mem_wr_en   = wr_en && (wr_addr != CFG_ADDR);

    // -- node <-> prefetch FIFO ---------------------------------------------
    wire                 wreq_valid;
    wire                 wreq_sel;
    wire [31:0]          wreq_addr;
    wire                 wreq_ready;
    wire [WIDTH-1:0]     wreq_data;

    wire                 mem_req_valid;
    wire                 mem_req_ready;
    wire                 mem_rd_valid;
    wire [WIDTH-1:0]     mem_rd_data;
    wire                 mem_rd_last;
    wire [ADDRW-1:0]     wreq_mem_addr;

    // Select the gate or down region of the single node_mem linear space.
    assign wreq_mem_addr = wreq_addr[ADDRW-1:0] +
                           (wreq_sel ? WD_BASE_A : {ADDRW{1'b0}});

    // The weight stream is strictly sequential, so a tiny FIFO is enough.
    // QDEPTH is a power of two above PREFETCH; no circular wrap is needed
    // because q_pos and q_len stay within one prefetch window.
    localparam QIDXW = 4;
    reg [WIDTH-1:0] q [0:(1<<QIDXW)-1];
    reg [ADDRW-1:0] q_base;   // absolute address of q[0]
    reg [7:0]       q_len;    // valid words in q
    reg [7:0]       q_pos;    // next word to serve

    reg             fill_busy;
    reg             fill_issue;
    reg [ADDRW-1:0] fill_addr;
    reg [ADDRW-1:0] fill_len;
    reg [ADDRW-1:0] fill_idx;

    wire [ADDRW-1:0] stream_remain = TOTAL_WORDS - wreq_mem_addr;
    wire [ADDRW-1:0] want_len      = (stream_remain > PF_WORDS)
                                     ? PF_WORDS : stream_remain;
    wire             fifo_hit      = (q_pos < q_len) &&
                                     ((q_base + q_pos) == wreq_mem_addr);

    assign wreq_ready = wreq_valid && fifo_hit;
    assign wreq_data  = q[q_pos[QIDXW-1:0]];
    assign mem_req_valid = fill_issue;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_base     <= {ADDRW{1'b0}};
            q_len      <= 8'd0;
            q_pos      <= 8'd0;
            fill_busy  <= 1'b0;
            fill_issue <= 1'b0;
            fill_addr  <= {ADDRW{1'b0}};
            fill_len   <= {ADDRW{1'b0}};
            fill_idx   <= {ADDRW{1'b0}};
        end else begin
            // Consume a hit.
            if (wreq_valid && fifo_hit)
                q_pos <= q_pos + 8'd1;

            // node_mem accepts one request in IDLE.
            if (fill_issue && mem_req_ready)
                fill_issue <= 1'b0;

            // Capture the burst into the FIFO.
            if (fill_busy && mem_rd_valid) begin
                q[fill_idx[QIDXW-1:0]] <= mem_rd_data;
                fill_idx <= fill_idx + 1'b1;
                q_len    <= fill_idx + 8'd1;
                if (mem_rd_last)
                    fill_busy <= 1'b0;
            end

            // Restart the window on a miss while the engine is idle.
            if (wreq_valid && !fifo_hit && !fill_busy) begin
                q_base     <= wreq_mem_addr;
                q_len      <= 8'd0;
                q_pos      <= 8'd0;
                fill_addr  <= wreq_mem_addr;
                fill_len   <= want_len;
                fill_idx   <= {ADDRW{1'b0}};
                fill_issue <= 1'b1;
                fill_busy  <= 1'b1;
            end
        end
    end

    // -- deterministic cycle counter ----------------------------------------
    reg [31:0] cycles_r;
    reg        busy_r;

    assign busy   = busy_r;
    assign cycles = cycles_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cycles_r <= 32'd0;
            busy_r   <= 1'b0;
        end else begin
            if (start && !busy_r) begin
                cycles_r <= 32'd0;
                busy_r   <= 1'b1;
            end else if (busy_r) begin
                cycles_r <= cycles_r + 32'd1;
                if (done)
                    busy_r <= 1'b0;
            end
        end
    end

    // -- runtime op select --------------------------------------------------
    // Sample the effective op only on the accepted start edge so a pass runs one
    // op from first to last weight.  Precedence: valid memory-mapped config
    // word, else the cfg_op input (only 2'b01 enables binary presence), else
    // ternary.  cfg_binpres_r is the only per-pass op state: mode 0 passes the
    // raw weight byte, mode 1 decodes presence to +1.
    reg cfg_binpres_r;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cfg_binpres_r <= 1'b0;
        else if (start && !busy_r)
            cfg_binpres_r <= op_binpres;
    end

    // Memory-mapped config word.  A host write to CFG_ADDR latches the word and
    // is not forwarded to node_mem; all other writes keep the previous word.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cfg_word_r <= {WIDTH{1'b0}};
        else if (wr_en && (wr_addr == CFG_ADDR))
            cfg_word_r <= wr_data;
    end

    // Binary-presence pre-decode: any nonzero weight byte becomes +1 (8'h01)
    // and zero becomes 0 before the ternary select-add engine.  Ternary mode
    // keeps the raw byte, so the default path is bit-identical.
    wire             wreq_present = (wreq_data != {WIDTH{1'b0}});
    wire [WIDTH-1:0] presence_word = {{(WIDTH-1){1'b0}}, wreq_present};
    wire [WIDTH-1:0] node_wreq_data = cfg_binpres_r
        ? presence_word
        : wreq_data;

    // -- compute node -------------------------------------------------------
    // ASIC_CLK_GATE=0 keeps the FPGA profile free of the ASIC latch-based
    // clock gate; the engine is still idle between passes.
    node #(
        .N(N), .EFF(EFF), .CU_TYPE(8), .WIDTH(WIDTH),
        .STREAM_WEIGHTS(1), .MEM_CHAN(1), .ASIC_CLK_GATE(0)
    ) u_node (
        .clk(clk), .rst_n(rst_n),
        .start(start), .done(done),
        .hidden_valid(hidden_valid), .hidden_data(hidden_data),
        .weight_load(1'b0), .weight_sel(1'b0),
        .weight_addr(16'h0000), .weight_data({WIDTH{1'b0}}),
        .out_addr(out_addr), .out_val(out_val),
        .dbg_addr(dbg_addr), .gate_val(gate_val),
        .up_val(up_val), .act_val(act_val),
        .wreq_valid(wreq_valid), .wreq_sel(wreq_sel),
        .wreq_addr(wreq_addr), .wreq_ready(wreq_ready),
        .wreq_data(node_wreq_data)
    );

    // -- local near-memory ---------------------------------------------------
    // MEM_STYLE selects the behavioural model (default, unchanged simulation
    // path) or the block-RAM-inference variant.  Both share the same port
    // contract and, for a given CAS, the same external cycle timing.
    generate
        if (MEM_STYLE == 0) begin : g_mem_behavioural
            node_mem #(
                .CHANNELS(1), .DEPTH(MEM_DEPTH), .WIDTH(WIDTH),
                .CAS(CAS), .ADDRW(ADDRW)
            ) u_mem (
                .clk(clk), .rst_n(rst_n),
                .wr_en(mem_wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
                .req_valid(mem_req_valid), .req_addr(fill_addr),
                .req_words(fill_len), .req_ready(mem_req_ready),
                .busy(),
                .rd_data(mem_rd_data), .rd_valid(mem_rd_valid),
                .rd_last(mem_rd_last), .rd_beat(), .rd_beats()
            );
        end else begin : g_mem_bram
            node_mem_bram #(
                .CHANNELS(1), .DEPTH(MEM_DEPTH), .WIDTH(WIDTH),
                .CAS(CAS), .ADDRW(ADDRW)
            ) u_mem (
                .clk(clk), .rst_n(rst_n),
                .wr_en(mem_wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
                .req_valid(mem_req_valid), .req_addr(fill_addr),
                .req_words(fill_len), .req_ready(mem_req_ready),
                .busy(),
                .rd_data(mem_rd_data), .rd_valid(mem_rd_valid),
                .rd_last(mem_rd_last), .rd_beat(), .rd_beats()
            );
        end
    endgenerate

endmodule
