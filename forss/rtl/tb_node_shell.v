`timescale 1ns/1ps

module tb_node_shell;

    reg         clk;
    reg         rst_n;

    // MMIO
    reg  [15:0] mgmt_addr;
    reg  [31:0] mgmt_wdata;
    wire [31:0] mgmt_rdata;
    reg         mgmt_we;
    reg         mgmt_valid;
    wire        mgmt_ready;

    // Telemetry inputs
    reg  [15:0] temp_raw;
    reg  [15:0] power_raw;
    reg         link_up;
    reg         fault_in;

    // Personality slot
    wire        pers_clk_en;
    wire        pers_rst_n;
    wire        pers_enable;
    wire        pers_ready;
    wire [31:0] pers_ident;
    wire        pers_fault;

    // Fabric (unused in this tb, tied off)
    reg  [7:0]  fab_in_data;
    reg         fab_in_valid;
    reg         fab_in_sop;
    reg         fab_in_eop;
    wire        fab_in_ready;
    reg  [1:0]  fab_in_vc;

    wire [7:0]  fab_out_data;
    wire        fab_out_valid;
    wire        fab_out_sop;
    wire        fab_out_eop;
    reg         fab_out_ready;
    wire [1:0]  fab_out_vc;

    wire [7:0]  pers_fab_out_data;
    wire        pers_fab_out_valid;
    wire        pers_fab_out_sop;
    wire        pers_fab_out_eop;
    wire        pers_fab_out_ready;
    wire [1:0]  pers_fab_out_vc;

    wire [7:0]  pers_fab_in_data;
    wire        pers_fab_in_valid;
    wire        pers_fab_in_sop;
    wire        pers_fab_in_eop;
    wire        pers_fab_in_ready;
    wire [1:0]  pers_fab_in_vc;

    wire [3:0]  lifecycle_state;
    wire [31:0] last_error;

    reg         fault_strobe;

    node_shell #(
        .NODE_CLASS(8'h53),      // 'S'
        .DEVICE_ID(24'h00C0DE),
        .NODE_SERIAL(64'h0000_0000_0000_0042),
        .SHELL_VERSION(32'h0000_0001),
        .CAP_LO(32'h0000_0007),
        .CAP_HI(32'h0000_0000)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .mgmt_addr(mgmt_addr),
        .mgmt_wdata(mgmt_wdata),
        .mgmt_rdata(mgmt_rdata),
        .mgmt_we(mgmt_we),
        .mgmt_valid(mgmt_valid),
        .mgmt_ready(mgmt_ready),
        .temp_raw(temp_raw),
        .power_raw(power_raw),
        .link_up(link_up),
        .fault_in(fault_in),
        .pers_clk_en(pers_clk_en),
        .pers_rst_n(pers_rst_n),
        .pers_enable(pers_enable),
        .pers_ready(pers_ready),
        .pers_ident(pers_ident),
        .pers_fault(pers_fault),
        .fab_in_data(fab_in_data),
        .fab_in_valid(fab_in_valid),
        .fab_in_sop(fab_in_sop),
        .fab_in_eop(fab_in_eop),
        .fab_in_ready(fab_in_ready),
        .fab_in_vc(fab_in_vc),
        .fab_out_data(fab_out_data),
        .fab_out_valid(fab_out_valid),
        .fab_out_sop(fab_out_sop),
        .fab_out_eop(fab_out_eop),
        .fab_out_ready(fab_out_ready),
        .fab_out_vc(fab_out_vc),
        .pers_fab_out_data(pers_fab_out_data),
        .pers_fab_out_valid(pers_fab_out_valid),
        .pers_fab_out_sop(pers_fab_out_sop),
        .pers_fab_out_eop(pers_fab_out_eop),
        .pers_fab_out_ready(pers_fab_out_ready),
        .pers_fab_out_vc(pers_fab_out_vc),
        .pers_fab_in_data(pers_fab_in_data),
        .pers_fab_in_valid(pers_fab_in_valid),
        .pers_fab_in_sop(pers_fab_in_sop),
        .pers_fab_in_eop(pers_fab_in_eop),
        .pers_fab_in_ready(pers_fab_in_ready),
        .pers_fab_in_vc(pers_fab_in_vc),
        .lifecycle_state(lifecycle_state),
        .last_error(last_error)
    );

    personality_loopback #(
        .PERSONALITY_IDENT(32'h4C4F_4F50)
    ) pers (
        .clk(clk),
        .rst_n(pers_rst_n),
        .enable(pers_enable),
        .ready(pers_ready),
        .ident(pers_ident),
        .fault(pers_fault),
        .fab_in_data(pers_fab_in_data),
        .fab_in_valid(pers_fab_in_valid),
        .fab_in_sop(pers_fab_in_sop),
        .fab_in_eop(pers_fab_in_eop),
        .fab_in_ready(pers_fab_in_ready),
        .fab_in_vc(pers_fab_in_vc),
        .fab_out_data(pers_fab_out_data),
        .fab_out_valid(pers_fab_out_valid),
        .fab_out_sop(pers_fab_out_sop),
        .fab_out_eop(pers_fab_out_eop),
        .fab_out_ready(pers_fab_out_ready),
        .fab_out_vc(pers_fab_out_vc),
        .fault_strobe(fault_strobe)
    );

    always #5 clk = ~clk;

    task mmio_write;
        input [15:0] addr;
        input [31:0] data;
        begin
            @(posedge clk);
            mgmt_addr  <= addr;
            mgmt_wdata <= data;
            mgmt_we    <= 1'b1;
            mgmt_valid <= 1'b1;
            @(posedge clk);
            // mgmt_ready is asserted in response to valid; wait one cycle.
            mgmt_valid <= 1'b0;
            mgmt_we    <= 1'b0;
            @(posedge clk);
        end
    endtask

    task mmio_read;
        input  [15:0] addr;
        output [31:0] data;
        begin
            @(posedge clk);
            mgmt_addr  <= addr;
            mgmt_we    <= 1'b0;
            mgmt_valid <= 1'b1;
            @(posedge clk);
            mgmt_valid <= 1'b0;
            @(posedge clk); // data available after ready cycle
            data = mgmt_rdata;
        end
    endtask

    task expect_eq;
        input [31:0] got;
        input [31:0] want;
        begin
            if (got !== want) begin
                $display("FAIL: got=0x%08x want=0x%08x", got, want);
                $fatal(1);
            end else begin
                $display("PASS: 0x%08x", got);
            end
        end
    endtask

    reg [31:0] r;

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        mgmt_addr = 16'h0;
        mgmt_wdata = 32'h0;
        mgmt_we = 1'b0;
        mgmt_valid = 1'b0;
        temp_raw = 16'h00AA;
        power_raw = 16'h01BB;
        link_up = 1'b1;
        fault_in = 1'b0;
        fab_in_data = 8'h00;
        fab_in_valid = 1'b0;
        fab_in_sop = 1'b0;
        fab_in_eop = 1'b0;
        fab_in_vc = 2'b00;
        fab_out_ready = 1'b1;
        fault_strobe = 1'b0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 1) Identity / reset state
        $display("== identity/reset ==");
        mmio_read(16'h0000, r); expect_eq(r, 32'h4653_534E);
        mmio_read(16'h0001, r); expect_eq(r, 32'h0000_0001);
        mmio_read(16'h0002, r); expect_eq(r, 32'h5300_C0DE);
        mmio_read(16'h0003, r); expect_eq(r, 32'h0000_0042);
        mmio_read(16'h0004, r); expect_eq(r, 32'h0000_0000);
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0000);
        mmio_read(16'h0050, r); expect_eq(r, 32'h0000_0000);
        mmio_read(16'h0052, r); expect_eq(r, 32'h0000_0000);

        // 2) HELLO_ACK -> MANAGED
        $display("== hello/capabilities ==");
        mmio_read(16'h0005, r); expect_eq(r, 32'h0000_0007);
        mmio_write(16'h0011, 32'h0000_0001); // HELLO_ACK
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0001);

        // 3) Load/verify/activate
        $display("== bitstream load/verify/activate ==");
        mmio_write(16'h0020, 32'h0000_0100); // len
        mmio_write(16'h0021, 32'hDEAD_BEEF); // expected hash lo
        mmio_write(16'h0022, 32'h0123_4567); // expected hash hi

        mmio_write(16'h0011, 32'h0000_0002); // QUIESCE
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0003);
        mmio_write(16'h0011, 32'h0000_0003); // DRAIN
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0004);

        mmio_write(16'h0023, 32'h0000_0001); // LOAD_ACCEPT
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0005);
        mmio_read(16'h0024, r); expect_eq(r, 32'h0000_0001);

        mmio_write(16'h0023, 32'h0000_0002); // VERIFY
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0009);
        mmio_read(16'h0024, r); expect_eq(r, 32'h0000_0002);
        mmio_read(16'h0012, r); expect_eq(r, 32'h0000_0000);

        // 4) Activate
        $display("== activate ==");
        mmio_write(16'h0023, 32'h0000_0004); // ACTIVATE
        @(posedge clk); // ACTIVATE settles to PROGRAMMED
        @(posedge clk);
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0009);
        mmio_read(16'h0050, r); expect_eq(r, 32'hDEAD_BEEF);
        mmio_read(16'h0051, r); expect_eq(r, 32'h0123_4567);
        mmio_read(16'h0052, r); expect_eq(r[4], 1'b1);
        mmio_read(16'h0042, r); expect_eq(r, 32'h0000_0001);

        // 5) Route install
        $display("== route program ==");
        mmio_write(16'h0030, 32'h0000_00C5); // route bitmap lo
        mmio_write(16'h0032, 32'h0000_0001); // installed
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_000A);
        mmio_read(16'h0032, r); expect_eq(r, 32'h0000_0001);

        // 6) Resume/ready
        $display("== resume/ready ==");
        mmio_write(16'h0011, 32'h0000_0004); // RESUME
        @(posedge clk);
        @(posedge clk);
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0002);
        if (pers_enable !== 1'b1) begin
            $display("FAIL: pers_enable not asserted in READY");
            $fatal(1);
        end else begin
            $display("PASS: pers_enable asserted");
        end
        if (pers_ready !== 1'b1) begin
            $display("FAIL: personality not ready");
            $fatal(1);
        end else begin
            $display("PASS: personality ready");
        end

        // 7) Negative verify path (hash mismatch -> FAULT -> ROLLBACK)
        $display("== verify mismatch / rollback ==");
        mmio_write(16'h0011, 32'h0000_0002); // QUIESCE
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0003);
        mmio_write(16'h0011, 32'h0000_0003); // DRAIN
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0004);

        mmio_write(16'h0020, 32'h0000_0040);
        mmio_write(16'h0021, 32'hAAAA_1111); // expected/loaded pending
        mmio_write(16'h0022, 32'hBBBB_2222);
        mmio_write(16'h0023, 32'h0000_0001); // LOAD_ACCEPT
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0005);

        // Change expected hash so VERIFY sees mismatch.
        mmio_write(16'h0021, 32'hAAAA_1112);
        mmio_write(16'h0023, 32'h0000_0002); // VERIFY
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_000F);
        mmio_read(16'h0012, r); expect_eq(r, 32'h0000_0005);

        // Rollback to previous known-good manifest.
        mmio_write(16'h0011, 32'h0000_0007); // FAULT_CLEAR -> ROLLBACK
        @(posedge clk);
        @(posedge clk);
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0009);
        mmio_read(16'h0050, r); expect_eq(r, 32'hDEAD_BEEF);
        mmio_read(16'h0051, r); expect_eq(r, 32'h0123_4567);

        // 8) Soft reset
        $display("== soft reset ==");
        mmio_write(16'h0011, 32'h0000_00FF); // RESET_SOFT
        mmio_read(16'h0010, r); expect_eq(r, 32'h0000_0001);
        if (pers_enable !== 1'b0) begin
            $display("FAIL: pers_enable should be low after soft reset");
            $fatal(1);
        end else begin
            $display("PASS: pers_enable deasserted on soft reset");
        end

        // 8) Telemetry counter sanity
        $display("== telemetry ==");
        mmio_read(16'h0040, r);
        if (r == 32'h0000_0000) begin
            $display("FAIL: cycle counter did not advance");
            $fatal(1);
        end else begin
            $display("PASS: cycle counter nonzero (0x%08x)", r);
        end
        mmio_read(16'h0046, r); expect_eq(r, 32'h0000_0001);

        $display("ALL TESTS PASSED");
        $finish;
    end

endmodule
