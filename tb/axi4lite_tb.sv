// -----------------------------------------------------------------------------
// Testbench: axi4lite_tb
// Description: Standalone unit testbench for axi4lite_slave.sv coupled with
//   matrix_buffers.sv (stubbed busy/done/cycle_count) verifying:
//     - Simultaneous AW+W, AW-before-W, W-before-AW
//     - BREADY and RREADY back-pressure stability
//     - Simultaneous independent read & write channels
//     - WSTRB[0] masking and WSTRB=4'b0000 behavior
//     - OKAY / SLVERR / DECERR for all register & memory cases
//     - Misaligned and unmapped addresses
//     - Mutual exclusion of START and CLEAR in CTRL
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module axi4lite_tb;

    localparam int N      = 4;
    localparam int IDX_W  = $clog2(N*N);

    logic        clk, rst_n;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wvalid, wready, bvalid, bready;
    logic [1:0]  bresp, rresp;
    logic        arvalid, arready, rvalid, rready;

    logic             start_cmd, clear_cmd;
    logic             busy, done;
    logic [31:0]      cycle_count;

    logic             a_wr_en, a_wr_strb0, b_wr_en, b_wr_strb0;
    logic [IDX_W-1:0] a_wr_idx, b_wr_idx, a_rd_idx, b_rd_idx, c_rd_idx;
    logic [7:0]       a_wr_data, b_wr_data, a_rd_data, b_rd_data;
    logic [31:0]      c_rd_data;
    logic             capture_en;
    logic [16*32-1:0] c_pe_flat;
    logic [16*8-1:0]  a_mat_flat, b_mat_flat;

    axi4lite_slave #(.N(N)) dut (
        .s_axi_aclk(clk), .s_axi_aresetn(rst_n),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .start_cmd(start_cmd), .clear_cmd(clear_cmd),
        .busy(busy), .done(done), .cycle_count(cycle_count),
        .a_wr_en(a_wr_en), .a_wr_idx(a_wr_idx), .a_wr_data(a_wr_data), .a_wr_strb0(a_wr_strb0),
        .b_wr_en(b_wr_en), .b_wr_idx(b_wr_idx), .b_wr_data(b_wr_data), .b_wr_strb0(b_wr_strb0),
        .a_rd_idx(a_rd_idx), .a_rd_data(a_rd_data),
        .b_rd_idx(b_rd_idx), .b_rd_data(b_rd_data),
        .c_rd_idx(c_rd_idx), .c_rd_data(c_rd_data)
    );

    matrix_buffers #(.N(N)) u_buf (
        .clk(clk), .rst_n(rst_n), .busy(busy),
        .a_wr_en(a_wr_en), .a_wr_idx(a_wr_idx), .a_wr_data(a_wr_data), .a_wr_strb0(a_wr_strb0),
        .b_wr_en(b_wr_en), .b_wr_idx(b_wr_idx), .b_wr_data(b_wr_data), .b_wr_strb0(b_wr_strb0),
        .capture_en(capture_en), .c_pe_flat(c_pe_flat),
        .a_rd_idx(a_rd_idx), .a_rd_data(a_rd_data),
        .b_rd_idx(b_rd_idx), .b_rd_data(b_rd_data),
        .c_rd_idx(c_rd_idx), .c_rd_data(c_rd_data),
        .a_mat_flat(a_mat_flat), .b_mat_flat(b_mat_flat)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    int pass_cnt = 0;
    int fail_cnt = 0;
    int start_pulses = 0;
    int clear_pulses = 0;

    always @(posedge clk) begin
        if (rst_n && start_cmd) start_pulses++;
        if (rst_n && clear_cmd) clear_pulses++;
    end

    task automatic chk(input string name, input logic cond);
        if (cond) pass_cnt++;
        else begin
            $display("FAIL [%s] at t=%0t", name, $time);
            fail_cnt++;
        end
    endtask

    task automatic axi_wr(
        input  logic [31:0] addr,
        input  logic [31:0] data,
        input  logic [3:0]  strb,
        input  int          aw_delay,
        input  int          w_delay,
        input  int          b_bp,
        output logic [1:0]  resp
    );
        logic aw_done, w_done;
        logic [1:0] held_bresp;
        aw_done = 1'b0; w_done = 1'b0;
        fork
            begin
                repeat (aw_delay) @(negedge clk);
                @(negedge clk);
                awaddr  = addr;
                awvalid = 1'b1;
                while (!aw_done) begin
                    @(posedge clk);
                    if (awvalid && awready) aw_done = 1'b1;
                end
                @(negedge clk);
                awvalid = 1'b0;
            end
            begin
                repeat (w_delay) @(negedge clk);
                @(negedge clk);
                wdata  = data;
                wstrb  = strb;
                wvalid = 1'b1;
                while (!w_done) begin
                    @(posedge clk);
                    if (wvalid && wready) w_done = 1'b1;
                end
                @(negedge clk);
                wvalid = 1'b0;
            end
        join

        // Wait for BVALID, apply BREADY back-pressure, verify stability.
        @(negedge clk);
        bready = 1'b0;
        while (!bvalid) @(posedge clk);
        held_bresp = bresp;
        repeat (b_bp) begin
            @(posedge clk);
            chk("bvalid_held", bvalid === 1'b1);
            chk("bresp_held", bresp === held_bresp);
        end
        @(negedge clk);
        bready = 1'b1;
        @(posedge clk);
        resp = bresp;
        @(negedge clk);
        bready = 1'b0;
    endtask

    task automatic axi_rd(
        input  logic [31:0] addr,
        input  int          r_bp,
        output logic [31:0] data,
        output logic [1:0]  resp
    );
        logic [31:0] held_rdata;
        logic [1:0]  held_rresp;
        @(negedge clk);
        araddr  = addr;
        arvalid = 1'b1;
        rready  = 1'b0;
        do @(posedge clk); while (!(arvalid && arready));
        @(negedge clk);
        arvalid = 1'b0;

        while (!rvalid) @(posedge clk);
        held_rdata = rdata;
        held_rresp = rresp;
        repeat (r_bp) begin
            @(posedge clk);
            chk("rvalid_held", rvalid === 1'b1);
            chk("rdata_held", rdata === held_rdata);
            chk("rresp_held", rresp === held_rresp);
        end
        @(negedge clk);
        rready = 1'b1;
        @(posedge clk);
        data = rdata;
        resp = rresp;
        @(negedge clk);
        rready = 1'b0;
    endtask

    logic [1:0]  rsp, rsp2;
    logic [31:0] rd, rd2;

    initial begin
        rst_n = 1'b0; busy = 1'b0; done = 1'b0; cycle_count = 32'd10;
        capture_en = 1'b0; c_pe_flat = '0;
        awaddr = '0; awvalid = 1'b0;
        wdata = '0; wstrb = '0; wvalid = 1'b0; bready = 1'b0;
        araddr = '0; arvalid = 1'b0; rready = 1'b0;

        repeat (2) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;

        // CONFIG & STATUS & CYCLE_COUNT reads
        axi_rd(32'h00C, 0, rd, rsp);
        chk("cfg_read", rsp == 2'b00 && rd == 32'd4);
        axi_rd(32'h004, 2, rd, rsp);
        chk("status_idle", rsp == 2'b00 && rd == 32'd0);
        axi_rd(32'h008, 1, rd, rsp);
        chk("cyc_read", rsp == 2'b00 && rd == 32'd10);
        axi_rd(32'h000, 0, rd, rsp);
        chk("ctrl_read_zero", rsp == 2'b00 && rd == 32'd0);

        // Simultaneous AW+W write to A[0], AW-before-W to A[1], W-before-AW to B[0]
        axi_wr(32'h100, 32'hDEAD_BE85, 4'b0001, 0, 0, 2, rsp);
        chk("wr_sim_A0", rsp == 2'b00);
        axi_wr(32'h104, 32'h0000_007F, 4'b1111, 0, 3, 1, rsp);
        chk("wr_aw_first_A1", rsp == 2'b00);
        axi_wr(32'h140, 32'h0000_0080, 4'b0001, 3, 0, 2, rsp);
        chk("wr_w_first_B0", rsp == 2'b00);

        // Partial strobe WSTRB[0]==0 does NOT overwrite A[0]
        axi_wr(32'h100, 32'h0000_00FF, 4'b1110, 0, 0, 0, rsp);
        chk("wr_strb_mask_resp", rsp == 2'b00);
        axi_wr(32'h100, 32'h0000_0033, 4'b0000, 0, 0, 0, rsp);
        chk("wr_strb_zero_resp", rsp == 2'b00);
        axi_rd(32'h100, 0, rd, rsp);
        chk("rd_A0_preserved", rsp == 2'b00 && rd == 32'h0000_0085);
        axi_rd(32'h104, 0, rd, rsp);
        chk("rd_A1", rsp == 2'b00 && rd == 32'h0000_007F);
        axi_rd(32'h140, 0, rd, rsp);
        chk("rd_B0", rsp == 2'b00 && rd == 32'h0000_0080);

        // Read C before DONE -> SLVERR
        axi_rd(32'h180, 0, rd, rsp);
        chk("rd_C_before_done_slverr", rsp == 2'b10 && rd == 32'd0);

        // Write RO regs & C -> SLVERR
        axi_wr(32'h004, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_status_slverr", rsp == 2'b10);
        axi_wr(32'h008, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_cyc_slverr", rsp == 2'b10);
        axi_wr(32'h00C, 32'h2, 4'b1111, 0, 0, 0, rsp);
        chk("wr_cfg_slverr", rsp == 2'b10);
        axi_wr(32'h180, 32'h5, 4'b1111, 0, 0, 0, rsp);
        chk("wr_C_slverr", rsp == 2'b10);

        // Unmapped & misaligned -> DECERR
        axi_wr(32'h010, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_unmapped_decerr", rsp == 2'b11);
        axi_wr(32'h102, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_misaligned_decerr", rsp == 2'b11);
        axi_rd(32'h200, 0, rd, rsp);
        chk("rd_unmapped_decerr", rsp == 2'b11);
        axi_rd(32'h101, 0, rd, rsp);
        chk("rd_misaligned_decerr", rsp == 2'b11);

        // CTRL START+CLEAR together -> SLVERR, no pulses
        axi_wr(32'h000, 32'h3, 4'b0001, 0, 0, 0, rsp);
        chk("ctrl_both_slverr", rsp == 2'b10 && start_pulses == 0 && clear_pulses == 0);
        // CTRL START masked by WSTRB[0]=0 -> OKAY, no pulse
        axi_wr(32'h000, 32'h1, 4'b1110, 0, 0, 0, rsp);
        chk("ctrl_masked_no_pulse", rsp == 2'b00 && start_pulses == 0);
        // Valid START & CLEAR while idle -> 1 pulse each
        axi_wr(32'h000, 32'h1, 4'b0001, 0, 0, 0, rsp);
        chk("ctrl_start_ok", rsp == 2'b00 && start_pulses == 1);
        axi_wr(32'h000, 32'h2, 4'b0001, 0, 0, 0, rsp);
        chk("ctrl_clear_ok", rsp == 2'b00 && clear_pulses == 1);

        // BUSY=1 guards
        busy = 1'b1; done = 1'b0;
        axi_wr(32'h100, 32'h11, 4'b0001, 0, 0, 0, rsp);
        chk("busy_wr_A_slverr", rsp == 2'b10);
        axi_wr(32'h140, 32'h22, 4'b0001, 0, 0, 0, rsp);
        chk("busy_wr_B_slverr", rsp == 2'b10);
        axi_wr(32'h000, 32'h1, 4'b0001, 0, 0, 0, rsp);
        chk("busy_start_slverr", rsp == 2'b10 && start_pulses == 1);
        axi_wr(32'h000, 32'h2, 4'b0001, 0, 0, 0, rsp);
        chk("busy_clear_slverr", rsp == 2'b10 && clear_pulses == 1);
        axi_rd(32'h180, 0, rd, rsp);
        chk("busy_rd_C_slverr", rsp == 2'b10);
        axi_rd(32'h100, 0, rd, rsp);
        chk("busy_rd_A_slverr", rsp == 2'b10);
        axi_rd(32'h004, 0, rd, rsp);
        chk("busy_rd_status_ok", rsp == 2'b00 && rd == 32'd1);

        // Capture C, set DONE=1, test simultaneous read and write!
        busy = 1'b0;
        for (int idx = 0; idx < 16; idx++)
            c_pe_flat[idx*32 +: 32] = 32'(32'sh1000_0000 + idx);
        @(negedge clk); capture_en = 1'b1;
        @(posedge clk);
        @(negedge clk); capture_en = 1'b0; done = 1'b1;

        fork
            axi_wr(32'h108, 32'h0000_005A, 4'b0001, 0, 1, 2, rsp2);
            axi_rd(32'h180 + 4*15, 2, rd2, rsp);
        join
        chk("simul_rw_wr_ok", rsp2 == 2'b00);
        chk("simul_rw_rd_ok", rsp == 2'b00 && rd2 == 32'h1000_000F);

        axi_rd(32'h108, 0, rd, rsp);
        chk("simul_rw_wr_persisted", rsp == 2'b00 && rd == 32'h0000_005A);

        $display("=============================================");
        $display("axi4lite_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "axi4lite_tb FAILED");
        $finish;
    end

endmodule
