`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// node_shell - fixed FORSS node management shell (v0 skeleton)
//
// The shell owns node identity, BMS-visible lifecycle, bitstream control,
// telemetry counters, and the personality slot boundary. A personality is a
// full-device bitstream behind the slot; it does not redefine the management
// contract.
//
// This is a minimal, synthesizable skeleton for bring-up and simulation. It
// models bitstream load/verify as management-controlled metadata transitions;
// board-specific transport, fabric PHY, and memory controller are external.
// -----------------------------------------------------------------------------

module node_shell #(
    parameter [7:0]  NODE_CLASS      = 8'h53,          // 'S' default
    parameter [23:0] DEVICE_ID       = 24'h000001,
    parameter [63:0] NODE_SERIAL     = 64'h0000_0000_0000_0001,
    parameter [31:0] SHELL_VERSION   = 32'h0000_0000,   // v0
    parameter [31:0] CAP_LO          = 32'h0000_0007,   // identify/reset/load+verify
    parameter [31:0] CAP_HI          = 32'h0000_0000
)(
    input  wire        clk,
    input  wire        rst_n,

    // BMS management MMIO (local endpoint)
    input  wire [15:0] mgmt_addr,
    input  wire [31:0] mgmt_wdata,
    output reg  [31:0] mgmt_rdata,
    input  wire        mgmt_we,
    input  wire        mgmt_valid,
    output reg         mgmt_ready,

    // Telemetry inputs (board-defined raw values)
    input  wire [15:0] temp_raw,
    input  wire [15:0] power_raw,
    input  wire        link_up,
    input  wire        fault_in,

    // Personality slot boundary
    output wire        pers_clk_en,
    output wire        pers_rst_n,
    output wire        pers_enable,
    input  wire        pers_ready,
    input  wire [31:0] pers_ident,
    input  wire        pers_fault,

    // Fabric port pass-through (byte stream, PNM wire-format compatible)
    input  wire [7:0]  fab_in_data,
    input  wire        fab_in_valid,
    input  wire        fab_in_sop,
    input  wire        fab_in_eop,
    output wire        fab_in_ready,
    input  wire [1:0]  fab_in_vc,

    output wire [7:0]  fab_out_data,
    output wire        fab_out_valid,
    output wire        fab_out_sop,
    output wire        fab_out_eop,
    input  wire        fab_out_ready,
    output wire [1:0]  fab_out_vc,

    input  wire [7:0]  pers_fab_out_data,
    input  wire        pers_fab_out_valid,
    input  wire        pers_fab_out_sop,
    input  wire        pers_fab_out_eop,
    output wire        pers_fab_out_ready,
    input  wire [1:0]  pers_fab_out_vc,

    output wire [7:0]  pers_fab_in_data,
    output wire        pers_fab_in_valid,
    output wire        pers_fab_in_sop,
    output wire        pers_fab_in_eop,
    input  wire        pers_fab_in_ready,
    output wire [1:0]  pers_fab_in_vc,

    // Observability
    output wire [3:0]  lifecycle_state,
    output wire [31:0] last_error
);

    // Lifecycle encoding (0004/0003)
    localparam [3:0] ST_DISCOVERED = 4'h0;
    localparam [3:0] ST_MANAGED    = 4'h1;
    localparam [3:0] ST_READY      = 4'h2;
    localparam [3:0] ST_QUIESCE    = 4'h3;
    localparam [3:0] ST_DRAIN      = 4'h4;
    localparam [3:0] ST_LOAD       = 4'h5;
    localparam [3:0] ST_VERIFY     = 4'h6;
    localparam [3:0] ST_ACTIVATE   = 4'h7;
    localparam [3:0] ST_RESUME     = 4'h8;
    localparam [3:0] ST_PROGRAMMED = 4'h9;
    localparam [3:0] ST_ROUTED     = 4'hA;
    localparam [3:0] ST_ROLLBACK   = 4'hB;
    localparam [3:0] ST_FAULT      = 4'hF;

    // Error codes (0005)
    localparam [31:0] ERR_OK          = 32'h0000_0000;
    localparam [31:0] ERR_BAD_REQUEST = 32'h0000_0001;
    localparam [31:0] ERR_UNSUPPORTED = 32'h0000_0002;
    localparam [31:0] ERR_BAD_STATE   = 32'h0000_0003;
    localparam [31:0] ERR_CRC_MISMATCH = 32'h0000_0004;
    localparam [31:0] ERR_HASH_MISMATCH = 32'h0000_0005;
    localparam [31:0] ERR_TIMEOUT     = 32'h0000_0006;
    localparam [31:0] ERR_BUSY        = 32'h0000_0007;

    reg [3:0]  state;
    reg [31:0] err;
    reg [31:0] request_id;

    reg [31:0] bitstream_len;
    reg [31:0] expected_hash_lo;
    reg [31:0] expected_hash_hi;
    reg [31:0] loaded_hash_lo;
    reg [31:0] loaded_hash_hi;
    reg [31:0] loaded_len;
    reg [31:0] bitstream_status;

    reg [31:0] route_bitmap_lo;
    reg [31:0] route_bitmap_hi;
    reg [31:0] route_status;

    reg [63:0] cycle_cnt;
    reg [31:0] swap_cnt;
    reg [31:0] err_cnt;

    reg [31:0] attest_lo;
    reg [31:0] attest_hi;
    reg        attest_valid;
    reg [31:0] last_good_lo;
    reg [31:0] last_good_hi;
    reg        last_good_valid;

    reg        pers_reset_req;
    reg        pers_clk_enable;
    reg        fault_in_d;
    reg        pers_fault_d;

    assign lifecycle_state = state;
    assign last_error      = err;

    // Personality control: shell gates clock/enable; reset is asserted on hard
    // reset, soft reset request, or activate/rollback.
    assign pers_clk_en = pers_clk_enable;
    assign pers_rst_n  = rst_n & ~pers_reset_req;
    assign pers_enable = (state == ST_READY) || (state == ST_RESUME);

    // Fabric pass-through: shell does not inspect flits.
    assign pers_fab_in_data  = fab_in_data;
    assign pers_fab_in_valid = fab_in_valid;
    assign pers_fab_in_sop   = fab_in_sop;
    assign pers_fab_in_eop   = fab_in_eop;
    assign pers_fab_in_vc    = fab_in_vc;
    assign fab_in_ready      = pers_fab_in_ready;

    assign fab_out_data      = pers_fab_out_data;
    assign fab_out_valid     = pers_fab_out_valid;
    assign fab_out_sop       = pers_fab_out_sop;
    assign fab_out_eop       = pers_fab_out_eop;
    assign fab_out_vc        = pers_fab_out_vc;
    assign pers_fab_out_ready = fab_out_ready;

    wire [31:0] id_magic      = 32'h4653_534E; // "FSSN"
    wire [31:0] id_version    = SHELL_VERSION;
    wire [31:0] id_class_dev  = {NODE_CLASS, DEVICE_ID};
    wire [31:0] id_serial_lo  = NODE_SERIAL[31:0];
    wire [31:0] id_serial_hi  = NODE_SERIAL[63:32];

    wire [31:0] telemetry_link_status = {30'b0, fault_in, link_up};
    wire [31:0] attest_state = {28'b0, attest_valid, state};

    // MMIO read path
    always @(*) begin
        mgmt_rdata = 32'h0000_0000;
        case (mgmt_addr)
            16'h0000: mgmt_rdata = id_magic;
            16'h0001: mgmt_rdata = id_version;
            16'h0002: mgmt_rdata = id_class_dev;
            16'h0003: mgmt_rdata = id_serial_lo;
            16'h0004: mgmt_rdata = id_serial_hi;
            16'h0005: mgmt_rdata = CAP_LO;
            16'h0006: mgmt_rdata = CAP_HI;
            16'h0010: mgmt_rdata = {28'b0, state};
            16'h0012: mgmt_rdata = err;
            16'h0013: mgmt_rdata = request_id;
            16'h0020: mgmt_rdata = bitstream_len;
            16'h0021: mgmt_rdata = expected_hash_lo;
            16'h0022: mgmt_rdata = expected_hash_hi;
            16'h0024: mgmt_rdata = bitstream_status;
            16'h0025: mgmt_rdata = loaded_hash_lo;
            16'h0026: mgmt_rdata = loaded_hash_hi;
            16'h0027: mgmt_rdata = loaded_len;
            16'h0030: mgmt_rdata = route_bitmap_lo;
            16'h0031: mgmt_rdata = route_bitmap_hi;
            16'h0032: mgmt_rdata = route_status;
            16'h0040: mgmt_rdata = cycle_cnt[31:0];
            16'h0041: mgmt_rdata = cycle_cnt[63:32];
            16'h0042: mgmt_rdata = swap_cnt;
            16'h0043: mgmt_rdata = err_cnt;
            16'h0044: mgmt_rdata = {16'h0000, temp_raw};
            16'h0045: mgmt_rdata = {16'h0000, power_raw};
            16'h0046: mgmt_rdata = telemetry_link_status;
            16'h0050: mgmt_rdata = attest_lo;
            16'h0051: mgmt_rdata = attest_hi;
            16'h0052: mgmt_rdata = attest_state;
            16'h0060: mgmt_rdata = pers_ident;
            16'h0061: mgmt_rdata = {31'b0, pers_ready};
            default:  mgmt_rdata = 32'h0000_0000;
        endcase
    end

    function [3:0] next_state_on_ctrl;
        input [3:0]  cur;
        input [31:0] ctrl;
        begin
            next_state_on_ctrl = cur;
            case (ctrl)
                32'h0000_0001: if (cur == ST_DISCOVERED) next_state_on_ctrl = ST_MANAGED;
                32'h0000_0002: if (cur == ST_MANAGED || cur == ST_READY || cur == ST_ROUTED || cur == ST_PROGRAMMED)
                                   next_state_on_ctrl = ST_QUIESCE;
                32'h0000_0003: if (cur == ST_QUIESCE) next_state_on_ctrl = ST_DRAIN;
                32'h0000_0004: if (cur == ST_ACTIVATE || cur == ST_PROGRAMMED || cur == ST_ROUTED || cur == ST_RESUME)
                                   next_state_on_ctrl = ST_RESUME;
                32'h0000_0005: if (cur == ST_PROGRAMMED) next_state_on_ctrl = ST_ROUTED;
                32'h0000_0006: if (cur == ST_ROUTED || cur == ST_RESUME) next_state_on_ctrl = ST_READY;
                32'h0000_0007: if (cur == ST_FAULT) next_state_on_ctrl = ST_ROLLBACK;
                default: next_state_on_ctrl = cur;
            endcase
        end
    endfunction

    function ctrl_valid;
        input [3:0]  cur;
        input [31:0] ctrl;
        reg [3:0] ns;
        begin
            ns = next_state_on_ctrl(cur, ctrl);
            ctrl_valid = (ns != cur) || (ctrl == 32'h0000_0000);
        end
    endfunction

    wire do_write = mgmt_valid && mgmt_we;
    wire do_read  = mgmt_valid && !mgmt_we;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mgmt_ready        <= 1'b0;
            state             <= ST_DISCOVERED;
            err               <= ERR_OK;
            request_id        <= 32'h0;
            bitstream_len     <= 32'h0;
            expected_hash_lo  <= 32'h0;
            expected_hash_hi  <= 32'h0;
            loaded_hash_lo    <= 32'h0;
            loaded_hash_hi    <= 32'h0;
            loaded_len        <= 32'h0;
            bitstream_status  <= 32'h0;
            route_bitmap_lo   <= 32'h0;
            route_bitmap_hi   <= 32'h0;
            route_status      <= 32'h0;
            cycle_cnt         <= 64'h0;
            swap_cnt          <= 32'h0;
            err_cnt           <= 32'h0;
            attest_lo         <= 32'h0;
            attest_hi         <= 32'h0;
            attest_valid      <= 1'b0;
            last_good_lo      <= 32'h0;
            last_good_hi      <= 32'h0;
            last_good_valid   <= 1'b0;
            pers_reset_req    <= 1'b0;
            pers_clk_enable   <= 1'b0;
            fault_in_d        <= 1'b0;
            pers_fault_d      <= 1'b0;
        end else begin
            cycle_cnt  <= cycle_cnt + 64'd1;
            mgmt_ready <= mgmt_valid; // 1-cycle response

            fault_in_d  <= fault_in;
            pers_fault_d <= pers_fault;

            // Fault inputs latch the node into FAULT on a rising edge.
            if (((fault_in && !fault_in_d) || (pers_fault && !pers_fault_d)) &&
                state != ST_FAULT && state != ST_ROLLBACK) begin
                state           <= ST_FAULT;
                err             <= ERR_BUSY;
                err_cnt         <= err_cnt + 32'd1;
                pers_clk_enable <= 1'b0;
                pers_reset_req  <= 1'b1;
                bitstream_status[31] <= 1'b1; // fault sticky in status
            end

            // Self-clearing transient reset pulse for activate/rollback.
            if (state == ST_ACTIVATE) begin
                // Release reset and move to PROGRAMMED once personality is ready
                // or unconditionally after the control cycle (skeleton).
                pers_reset_req  <= 1'b0;
                pers_clk_enable <= 1'b1;
                state           <= ST_PROGRAMMED;
                swap_cnt        <= swap_cnt + 32'd1;
                attest_lo       <= loaded_hash_lo;
                attest_hi       <= loaded_hash_hi;
                attest_valid    <= 1'b1;
                last_good_lo    <= loaded_hash_lo;
                last_good_hi    <= loaded_hash_hi;
                last_good_valid <= 1'b1;
                bitstream_status[3:0] <= 4'h4; // activated
            end else if (state == ST_ROLLBACK) begin
                pers_reset_req  <= 1'b0;
                pers_clk_enable <= 1'b1;
                if (last_good_valid) begin
                    attest_lo    <= last_good_lo;
                    attest_hi    <= last_good_hi;
                    attest_valid <= 1'b1;
                    state        <= ST_PROGRAMMED;
                    err          <= ERR_OK;
                end else begin
                    state        <= ST_FAULT;
                    err          <= ERR_HASH_MISMATCH;
                end
            end else if (state == ST_RESUME) begin
                pers_clk_enable <= 1'b1;
                pers_reset_req  <= 1'b0;
                // RESUME settles to READY when route is installed, else PROGRAMMED.
                if (route_status[0])
                    state <= ST_READY;
                else
                    state <= ST_PROGRAMMED;
            end else if (state == ST_READY) begin
                pers_clk_enable <= 1'b1;
                pers_reset_req  <= 1'b0;
            end

            if (do_write) begin
                case (mgmt_addr)
                    16'h0011: begin // LIFECYCLE_CTRL
                        if (mgmt_wdata == 32'h0000_00FF) begin
                            // RESET_SOFT
                            pers_reset_req   <= 1'b1;
                            pers_clk_enable  <= 1'b0;
                            state            <= ST_MANAGED;
                            err              <= ERR_OK;
                            bitstream_status <= 32'h0;
                        end else if (ctrl_valid(state, mgmt_wdata)) begin
                            state <= next_state_on_ctrl(state, mgmt_wdata);
                            err   <= ERR_OK;
                            if (next_state_on_ctrl(state, mgmt_wdata) == ST_QUIESCE ||
                                next_state_on_ctrl(state, mgmt_wdata) == ST_DRAIN ||
                                next_state_on_ctrl(state, mgmt_wdata) == ST_LOAD) begin
                                pers_clk_enable <= 1'b0;
                            end
                        end else begin
                            err     <= ERR_BAD_STATE;
                            err_cnt <= err_cnt + 32'd1;
                        end
                    end
                    16'h0012: begin // LAST_ERROR W1C
                        err <= err & ~mgmt_wdata;
                    end
                    16'h0013: request_id <= mgmt_wdata;
                    16'h0020: bitstream_len <= mgmt_wdata;
                    16'h0021: expected_hash_lo <= mgmt_wdata;
                    16'h0022: expected_hash_hi <= mgmt_wdata;
                    16'h0023: begin // BITSTREAM_CTRL
                        if (mgmt_wdata[0]) begin
                            // LOAD_ACCEPT: DRAIN -> LOAD, latch pending metadata.
                            if (state == ST_DRAIN) begin
                                loaded_len       <= bitstream_len;
                                loaded_hash_lo   <= expected_hash_lo;
                                loaded_hash_hi   <= expected_hash_hi;
                                bitstream_status <= 32'h0000_0001; // loading
                                state            <= ST_LOAD;
                                err              <= ERR_OK;
                                pers_clk_enable  <= 1'b0;
                            end else begin
                                err     <= ERR_BAD_STATE;
                                err_cnt <= err_cnt + 32'd1;
                            end
                        end
                        if (mgmt_wdata[1]) begin
                            // VERIFY
                            if (state == ST_LOAD) begin
                                state <= ST_VERIFY;
                                if ((loaded_len != 32'h0) &&
                                    (loaded_hash_lo == expected_hash_lo) &&
                                    (loaded_hash_hi == expected_hash_hi)) begin
                                    bitstream_status <= 32'h0000_0002; // verified
                                    state            <= ST_PROGRAMMED;
                                    err              <= ERR_OK;
                                end else begin
                                    bitstream_status <= 32'h0000_8005; // hash mismatch
                                    err              <= ERR_HASH_MISMATCH;
                                    err_cnt          <= err_cnt + 32'd1;
                                    state            <= ST_FAULT;
                                    pers_reset_req   <= 1'b1;
                                    pers_clk_enable  <= 1'b0;
                                end
                            end else begin
                                err     <= ERR_BAD_STATE;
                                err_cnt <= err_cnt + 32'd1;
                            end
                        end
                        if (mgmt_wdata[2]) begin
                            // ACTIVATE
                            if (state == ST_PROGRAMMED || state == ST_VERIFY) begin
                                // Enter ACTIVATE; the next cycle completes it.
                                state           <= ST_ACTIVATE;
                                pers_reset_req  <= 1'b1;
                                pers_clk_enable <= 1'b0;
                                err             <= ERR_OK;
                                bitstream_status <= 32'h0000_0003; // activating
                            end else begin
                                err     <= ERR_BAD_STATE;
                                err_cnt <= err_cnt + 32'd1;
                            end
                        end
                        if (mgmt_wdata[3]) begin
                            // ROLLBACK
                            state            <= ST_ROLLBACK;
                            err_cnt          <= err_cnt + 32'd1;
                            pers_reset_req   <= 1'b1;
                            pers_clk_enable  <= 1'b0;
                            bitstream_status <= 32'h0000_0008; // rollback
                        end
                    end
                    16'h0025: loaded_hash_lo <= mgmt_wdata; // test/loader hook
                    16'h0026: loaded_hash_hi <= mgmt_wdata; // test/loader hook
                    16'h0027: loaded_len     <= mgmt_wdata; // test/loader hook
                    16'h0030: route_bitmap_lo <= mgmt_wdata;
                    16'h0031: route_bitmap_hi <= mgmt_wdata;
                    16'h0032: begin
                        // ROUTE_PROGRAM status/commit: bit0=installed
                        route_status <= mgmt_wdata;
                        if (mgmt_wdata[0] && state == ST_PROGRAMMED) begin
                            state <= ST_ROUTED;
                            err   <= ERR_OK;
                        end else if (mgmt_wdata[0] && state != ST_PROGRAMMED && state != ST_ROUTED && state != ST_READY) begin
                            err     <= ERR_BAD_STATE;
                            err_cnt <= err_cnt + 32'd1;
                        end
                    end
                    default: begin
                        // No write side effects for unknown/RO addresses.
                    end
                endcase
            end
        end
    end

endmodule
