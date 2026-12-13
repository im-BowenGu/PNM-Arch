`timescale 1ns/1ps

// =============================================================================
// node_mem_bram — block-RAM-inference variant of node_mem
//
// Same port contract as HDL/core/node_mem.v (see that file for the multi-channel
// interleave model).  The behavioural node_mem reads `mem[base + beat*CHANNELS
// + c]` combinationally, which is convenient for simulation but does not map to
// an FPGA block RAM.  This variant keeps one true dual-port (one write, one
// synchronous read) bank per channel so that synth_ice40 / nextpnr infer
// SB_RAM40_4K primitives instead of distributed LUT RAM.
//
// Memory layout is unchanged from the linear word space: channel c owns the
// words whose linear address is congruent to c mod CHANNELS.  A request is
// CHANNELS-aligned, so every lane reads the same bank index
// (base/CHANNELS + beat); the lane data are concatenated into the same
// CHANNELS-wide beat.
//
// Timing is kept bit-identical to node_mem for a given CAS: the reads are
// issued as soon as the request is accepted (the address is known), then the
// registered bank outputs are delayed by CAS+1 pipeline stages so that
// rd_valid / rd_last / rd_beat line up with the behavioural model's first
// S_STREAM cycle.  CAS=0,1,2 all produce the same external cycle count as
// node_mem, which is what the tile/profile testbench checks.
//
// The `ram_style` attribute asks Yosys to infer block RAM.  The banks are
// intentionally not reset (BRAM contents are undefined after configuration);
// the host write port preloads every word that is read, as in node_mem.
// =============================================================================

module node_mem_bram #(
    parameter CHANNELS = 4,     // memory channels (interleave factor)
    parameter DEPTH    = 1024,  // words per channel (capacity = CHANNELS*DEPTH)
    parameter WIDTH    = 16,    // word width in bits
    parameter CAS      = 2,     // per-channel read latency (cycles)
    parameter ADDRW    = 16
)(
    input  wire        clk,
    input  wire        rst_n,

    // -- write / preload port ------------------------------------------------
    input  wire                wr_en,
    input  wire [ADDRW-1:0]    wr_addr,
    input  wire [WIDTH-1:0]    wr_data,

    // -- burst read request --------------------------------------------------
    input  wire                req_valid,
    input  wire [ADDRW-1:0]    req_addr,   // CHANNELS-aligned linear word
    input  wire [ADDRW-1:0]    req_words,  // multiple of CHANNELS
    output wire                req_ready,  // accepts in IDLE
    output wire                busy,       // request in flight

    // -- CHANNELS-wide in-order egress --------------------------------------
    output wire [CHANNELS*WIDTH-1:0] rd_data,
    output wire                rd_valid,
    output wire                rd_last,
    output wire [ADDRW-1:0]    rd_beat,
    output wire [ADDRW-1:0]    rd_beats
);

    localparam S_IDLE   = 2'd0;
    localparam S_LAT    = 2'd1;
    localparam S_STREAM = 2'd2;
    localparam S_DONE   = 2'd3;

    localparam integer PIPE = CAS + 1;   // bank read register + CAS latency

    reg [1:0]       st;
    reg [ADDRW-1:0] base;
    reg [ADDRW-1:0] beats;
    reg [ADDRW-1:0] beat;
    reg [7:0]       lat;

    assign req_ready = (st == S_IDLE);
    assign busy      = (st != S_IDLE);
    assign rd_beats  = beats;

    // -- read issue engine ---------------------------------------------------
    // Read beat 0 on the accepting edge, then one beat per cycle.  The burst is
    // prefetched while the state machine is still in S_LAT; the pipeline below
    // re-aligns the data with the S_STREAM-relative egress timing.
    wire                 accept_now = (st == S_IDLE) && req_valid &&
                                      (req_words != {ADDRW{1'b0}});
    wire [ADDRW-1:0]     beats_now  = req_words / CHANNELS;
    wire [ADDRW-1:0]     base_k     = base / CHANNELS;

    reg                  iss_active;
    reg [ADDRW-1:0]      iss_cnt;    // next beat to issue
    reg [ADDRW-1:0]      iss_beats;

    wire [ADDRW-1:0]     rd_idx  = accept_now ? (req_addr / CHANNELS)
                                              : (base_k + iss_cnt);
    wire                 rd_en   = accept_now || iss_active;
    wire [ADDRW-1:0]     rd_bi   = accept_now ? {ADDRW{1'b0}} : iss_cnt;
    wire                 rd_lst  = accept_now ? (beats_now == {{(ADDRW-1){1'b0}}, 1'b1})
                                              : (iss_cnt == iss_beats - 1'b1);

    // -- one synchronous-read bank per channel -------------------------------
    wire [CHANNELS*WIDTH-1:0] bank_q;
    reg                       bank_valid_r;
    reg                       bank_last_r;
    reg [ADDRW-1:0]           bank_beat_r;

    genvar c;
    generate
        for (c = 0; c < CHANNELS; c = c + 1) begin : g_bank
            (* ram_style = "block" *)
            reg [WIDTH-1:0] bank [0:DEPTH-1];
            reg [WIDTH-1:0] q;

            wire               we    = wr_en && ((wr_addr % CHANNELS) == c);
            wire [ADDRW-1:0]   waddr = wr_addr / CHANNELS;

            always @(posedge clk) begin
                if (we)
                    bank[waddr] <= wr_data;
                if (rd_en)
                    q <= bank[rd_idx];
            end

            assign bank_q[c*WIDTH +: WIDTH] = q;
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bank_valid_r <= 1'b0;
            bank_last_r  <= 1'b0;
            bank_beat_r  <= {ADDRW{1'b0}};
        end else begin
            bank_valid_r <= rd_en;
            bank_last_r  <= rd_en && rd_lst;
            bank_beat_r  <= rd_bi;
        end
    end

    // -- egress pipeline: CAS+1 stages, output stage CAS ---------------------
    reg [CHANNELS*WIDTH-1:0] pd_data [0:PIPE-1];
    reg [PIPE-1:0]           pd_valid;
    reg [PIPE-1:0]           pd_last;
    reg [ADDRW-1:0]          pd_beat [0:PIPE-1];

    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pd_valid <= {PIPE{1'b0}};
            pd_last  <= {PIPE{1'b0}};
            for (k = 0; k < PIPE; k = k + 1) begin
                pd_data[k] <= {CHANNELS*WIDTH{1'b0}};
                pd_beat[k] <= {ADDRW{1'b0}};
            end
        end else begin
            pd_data[0]  <= bank_q;
            pd_valid[0] <= bank_valid_r;
            pd_last[0]  <= bank_last_r;
            pd_beat[0]  <= bank_beat_r;
            for (k = 1; k < PIPE; k = k + 1) begin
                pd_data[k]  <= pd_data[k-1];
                pd_valid[k] <= pd_valid[k-1];
                pd_last[k]  <= pd_last[k-1];
                pd_beat[k]  <= pd_beat[k-1];
            end
        end
    end

    assign rd_data = pd_data[CAS];
    assign rd_valid = pd_valid[CAS];
    assign rd_last  = pd_last[CAS];
    assign rd_beat  = pd_beat[CAS];

    // -- request / issue state machine (same timing as node_mem) -------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st        <= S_IDLE;
            base      <= {ADDRW{1'b0}};
            beats     <= {ADDRW{1'b0}};
            beat      <= {ADDRW{1'b0}};
            lat       <= 8'd0;
            iss_active <= 1'b0;
            iss_cnt    <= {ADDRW{1'b0}};
            iss_beats  <= {ADDRW{1'b0}};
        end else begin
            if (accept_now) begin
                iss_cnt   <= {{(ADDRW-1){1'b0}}, 1'b1};
                iss_beats <= beats_now;
                iss_active <= (beats_now > {{(ADDRW-1){1'b0}}, 1'b1});
            end else if (iss_active) begin
                if (iss_cnt == iss_beats - 1'b1)
                    iss_active <= 1'b0;
                iss_cnt <= iss_cnt + 1'b1;
            end

            case (st)
                S_IDLE: if (req_valid) begin
                    base  <= req_addr;
                    beats <= req_words / CHANNELS;
                    beat  <= {ADDRW{1'b0}};
                    lat   <= CAS[7:0];
                    st    <= (req_words == 0) ? S_DONE : S_LAT;
                end

                S_LAT: begin
                    if (lat == 0) st <= S_STREAM;
                    else          lat <= lat - 8'd1;
                end

                S_STREAM: begin
                    if (beat == beats - 1)
                        st <= S_DONE;
                    beat <= beat + 1;
                end

                S_DONE: st <= S_IDLE;

                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
