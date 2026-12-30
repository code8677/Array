// Formal verification harness for axi4lite_slave.sv (Yosys/SymbiYosys)
`timescale 1ns/1ps

module axi4lite_slave_formal;
    parameter int N = 2;
    localparam int IDX_W = $clog2(N*N);
    localparam logic [31:0] A_BASE = 32'h0000_0100;
    localparam logic [31:0] C_BASE = A_BASE + 8 * N * N;
    localparam logic [31:0] C_END  = C_BASE + 4 * N * N - 4;

    (* gclk *) logic clk;
    logic        rst_n;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wvalid, wready, bvalid, bready;
    logic [1:0]  bresp, rresp;
    logic        arvalid, arready, rvalid, rready;

    logic             start_cmd, clear_cmd, busy, done;
    logic [31:0]      cycle_count;
    logic             a_wr_en, a_wr_strb0, b_wr_en, b_wr_strb0;
    logic [IDX_W-1:0] a_wr_idx, b_wr_idx, a_rd_idx, b_rd_idx, c_rd_idx;
    logic [7:0]       a_wr_data, b_wr_data, a_rd_data, b_rd_data;
    logic [31:0]      c_rd_data;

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

    reg f_past_valid = 1'b0;
    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (!f_past_valid) assume(!rst_n);
    end

    // Keep reset asserted cleanly in cycle 0, and constrain master per AXI4-Lite rules.
    always @(posedge clk) begin
        if (f_past_valid && $past(rst_n) && rst_n) begin
            // AXI master assumptions: hold VALID & payload while !READY.
            if ($past(awvalid) && !$past(awready)) begin
                assume(awvalid);
                assume(awaddr == $past(awaddr));
            end
            if ($past(wvalid) && !$past(wready)) begin
                assume(wvalid);
                assume(wdata == $past(wdata));
                assume(wstrb == $past(wstrb));
            end
            if ($past(arvalid) && !$past(arready)) begin
                assume(arvalid);
                assume(araddr == $past(araddr));
            end
            // Mutual exclusion of busy and done from FSM contract.
            assume(!(busy && done));

            // A3: B channel stability under BREADY back-pressure.
            if ($past(bvalid) && !$past(bready)) begin
                assert(bvalid);
                assert(bresp == $past(bresp));
            end
            // A5 & A6: R channel stability under RREADY back-pressure.
            if ($past(rvalid) && !$past(rready)) begin
                assert(rvalid);
                assert(rdata == $past(rdata));
                assert(rresp == $past(rresp));
            end
            // Read C while busy || !done must return SLVERR and 0 data.
            if ($past(arvalid && arready && (araddr[1:0] == 2'b00) &&
                      (araddr >= C_BASE) && (araddr <= C_END) && (busy || !done))) begin
                assert(rvalid);
                assert(rresp == 2'b10);
                assert(rdata == 32'd0);
            end
            // Misaligned read address must return DECERR.
            if ($past(arvalid && arready && (araddr[1:0] != 2'b00))) begin
                assert(rvalid);
                assert(rresp == 2'b11);
            end
        end

        if (f_past_valid && !$past(rst_n)) begin
            assert(!bvalid && !rvalid);
        end

        if (rst_n) begin
            // A7: Never issue buffer writes or FSM commands while busy.
            if (busy) begin
                assert(!a_wr_en);
                assert(!b_wr_en);
                assert(!start_cmd);
                assert(!clear_cmd);
            end
            // Mutual exclusion of START and CLEAR pulses.
            assert(!(start_cmd && clear_cmd));
            // Never accept duplicate requests while response is pending.
            if (bvalid) assert(!awready && !wready);
            if (rvalid) assert(!arready);

            // Reachability cover checks across all AXI responses and concurrency.
            cover(bvalid && bready && bresp == 2'b00);
            cover(bvalid && bready && bresp == 2'b10);
            cover(bvalid && bready && bresp == 2'b11);
            cover(rvalid && rready && rresp == 2'b00);
            cover(rvalid && rready && rresp == 2'b10);
            cover(rvalid && rready && rresp == 2'b11);
            cover(bvalid && rvalid);
            cover(awvalid && awready && !wvalid);
            cover(wvalid && wready && !awvalid);
            cover(awvalid && awready && wvalid && wready);
        end
    end
endmodule
