// -----------------------------------------------------------------------------
// Testbench: matrix_buffers_tb
// Description: Verifies row-major A/B storage, WSTRB[0] gating, busy write
//   blocking, flattened views, and atomic C capture from PE outputs.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module matrix_buffers_tb;

    localparam int N      = 4;
    localparam int DATA_W = 8;
    localparam int ACC_W  = 32;
    localparam int IDX_W  = $clog2(N*N);

    logic                 clk, rst_n, busy;
    logic                 a_wr_en, a_wr_strb0, b_wr_en, b_wr_strb0;
    logic [IDX_W-1:0]     a_wr_idx, b_wr_idx, a_rd_idx, b_rd_idx, c_rd_idx;
    logic [DATA_W-1:0]    a_wr_data, b_wr_data, a_rd_data, b_rd_data;
    logic                 capture_en;
    logic [N*N*ACC_W-1:0] c_pe_flat;
    logic [ACC_W-1:0]     c_rd_data;
    logic [N*N*DATA_W-1:0] a_mat_flat, b_mat_flat;

    matrix_buffers #(.N(N), .DATA_W(DATA_W), .ACC_W(ACC_W)) dut (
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

    task automatic chk(input string name, input logic cond);
        if (cond) pass_cnt++;
        else begin
            $display("FAIL [%s]", name);
            fail_cnt++;
        end
    endtask

    initial begin
        rst_n = 1'b0; busy = 1'b0;
        a_wr_en = 1'b0; a_wr_idx = '0; a_wr_data = '0; a_wr_strb0 = 1'b0;
        b_wr_en = 1'b0; b_wr_idx = '0; b_wr_data = '0; b_wr_strb0 = 1'b0;
        capture_en = 1'b0; c_pe_flat = '0;
        a_rd_idx = '0; b_rd_idx = '0; c_rd_idx = '0;

        repeat (2) @(posedge clk);
        #1;
        chk("reset_zero_a", a_rd_data == 8'h00);
        chk("reset_zero_b", b_rd_data == 8'h00);
        chk("reset_zero_c", c_rd_data == 32'h0);

        @(negedge clk); rst_n = 1'b1;

        // Write all A and B elements
        for (int idx = 0; idx < 16; idx++) begin
            @(negedge clk);
            a_wr_en = 1'b1; a_wr_idx = idx[IDX_W-1:0]; a_wr_data = 8'(idx + 8'h10); a_wr_strb0 = 1'b1;
            b_wr_en = 1'b1; b_wr_idx = idx[IDX_W-1:0]; b_wr_data = 8'(8'hF0 - idx); b_wr_strb0 = 1'b1;
            @(posedge clk);
        end
        @(negedge clk); a_wr_en = 1'b0; b_wr_en = 1'b0;

        // Verify readback & flattened view
        for (int idx = 0; idx < 16; idx++) begin
            a_rd_idx = idx[IDX_W-1:0]; b_rd_idx = idx[IDX_W-1:0]; #1;
            chk($sformatf("a_rd_%0d", idx), a_rd_data == 8'(idx + 8'h10));
            chk($sformatf("b_rd_%0d", idx), b_rd_data == 8'(8'hF0 - idx));
            chk($sformatf("a_flat_%0d", idx), a_mat_flat[idx*8 +: 8] == 8'(idx + 8'h10));
            chk($sformatf("b_flat_%0d", idx), b_mat_flat[idx*8 +: 8] == 8'(8'hF0 - idx));
        end

        // WSTRB[0] = 0 must NOT modify A or B
        @(negedge clk);
        a_wr_en = 1'b1; a_wr_idx = 4'd3; a_wr_data = 8'hAA; a_wr_strb0 = 1'b0;
        b_wr_en = 1'b1; b_wr_idx = 4'd5; b_wr_data = 8'h55; b_wr_strb0 = 1'b0;
        @(posedge clk); #1;
        a_wr_en = 1'b0; b_wr_en = 1'b0;
        a_rd_idx = 4'd3; b_rd_idx = 4'd5; #1;
        chk("strb0_blocks_a", a_rd_data == 8'h13);
        chk("strb0_blocks_b", b_rd_data == 8'hEB);

        // busy = 1 must block writes even when WSTRB[0] = 1
        @(negedge clk);
        busy = 1'b1;
        a_wr_en = 1'b1; a_wr_idx = 4'd3; a_wr_data = 8'h77; a_wr_strb0 = 1'b1;
        b_wr_en = 1'b1; b_wr_idx = 4'd5; b_wr_data = 8'h88; b_wr_strb0 = 1'b1;
        @(posedge clk); #1;
        a_wr_en = 1'b0; b_wr_en = 1'b0; busy = 1'b0;
        a_rd_idx = 4'd3; b_rd_idx = 4'd5; #1;
        chk("busy_blocks_a", a_rd_data == 8'h13);
        chk("busy_blocks_b", b_rd_data == 8'hEB);

        // Changing c_pe_flat while capture_en = 0 must NOT alter C buffer
        for (int idx = 0; idx < 16; idx++)
            c_pe_flat[idx*32 +: 32] = 32'(32'shCAFE_0000 + idx);
        @(posedge clk); #1;
        c_rd_idx = 4'd7; #1;
        chk("c_no_capture_without_en", c_rd_data == 32'h0);

        // Atomic capture when capture_en = 1
        @(negedge clk); capture_en = 1'b1;
        @(posedge clk); #1;
        capture_en = 1'b0;
        // Corrupt PE bus immediately after capture to verify snapshot isolation
        c_pe_flat = '0;
        for (int idx = 0; idx < 16; idx++) begin
            c_rd_idx = idx[IDX_W-1:0]; #1;
            chk($sformatf("c_snapshot_%0d", idx), c_rd_data == 32'(32'shCAFE_0000 + idx));
        end

        $display("=============================================");
        $display("matrix_buffers_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "matrix_buffers_tb FAILED");
        $finish;
    end

endmodule
