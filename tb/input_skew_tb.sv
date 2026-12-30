// -----------------------------------------------------------------------------
// Testbench: input_skew_tb
// Description: Verifies staggered boundary injection schedule and valid flags
//   for both N=2 (cycles 0..3) and N=4 (cycles 0..9), plus en=0 gating.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module input_skew_tb;

    localparam int DATA_W = 8;

    // --- N = 2 ---
    localparam int CNT_W2 = $clog2(3*2 - 2);
    logic                en2;
    logic [CNT_W2-1:0]   t2;
    logic [4*8-1:0]      a2_mat, b2_mat;
    logic [2*8-1:0]      a2_edge, b2_edge;
    logic [1:0]          a2_val, b2_val;

    input_skew #(.N(2), .DATA_W(DATA_W)) dut2 (
        .en(en2), .compute_t(t2),
        .a_mat_flat(a2_mat), .b_mat_flat(b2_mat),
        .a_edge_flat(a2_edge), .a_valid_out(a2_val),
        .b_edge_flat(b2_edge), .b_valid_out(b2_val)
    );

    // --- N = 4 ---
    localparam int CNT_W4 = $clog2(3*4 - 2);
    logic                en4;
    logic [CNT_W4-1:0]   t4;
    logic [16*8-1:0]     a4_mat, b4_mat;
    logic [4*8-1:0]      a4_edge, b4_edge;
    logic [3:0]          a4_val, b4_val;

    input_skew #(.N(4), .DATA_W(DATA_W)) dut4 (
        .en(en4), .compute_t(t4),
        .a_mat_flat(a4_mat), .b_mat_flat(b4_mat),
        .a_edge_flat(a4_edge), .a_valid_out(a4_val),
        .b_edge_flat(b4_edge), .b_valid_out(b4_val)
    );

    int pass_cnt = 0;
    int fail_cnt = 0;

    task automatic check_byte(input string tag, input logic [7:0] got, input logic [7:0] exp);
        if (got === exp) pass_cnt++;
        else begin
            $display("FAIL [%s]: got=%0h exp=%0h", tag, got, exp);
            fail_cnt++;
        end
    endtask

    task automatic check_bit(input string tag, input logic got, input logic exp);
        if (got === exp) pass_cnt++;
        else begin
            $display("FAIL [%s]: got=%b exp=%b", tag, got, exp);
            fail_cnt++;
        end
    endtask

    initial begin
        // Distinct recognizable values: A[i][k] = 16*(i+1)+k, B[k][j] = 16*(k+5)+j
        for (int i = 0; i < 2; i++)
            for (int k = 0; k < 2; k++)
                a2_mat[(i*2+k)*8 +: 8] = 8'(16*(i+1) + k);
        for (int k = 0; k < 2; k++)
            for (int j = 0; j < 2; j++)
                b2_mat[(k*2+j)*8 +: 8] = 8'(16*(k+5) + j);

        // Disabled check
        en2 = 1'b0; t2 = '0; #1;
        check_bit("n2_en0_av0", a2_val[0], 1'b0);
        check_bit("n2_en0_bv0", b2_val[0], 1'b0);
        check_byte("n2_en0_ae0", a2_edge[7:0], 8'h00);

        // Active N=2 schedule: t = 0..3
        en2 = 1'b1;
        for (int t = 0; t <= 3; t++) begin
            t2 = t[CNT_W2-1:0]; #1;
            for (int i = 0; i < 2; i++) begin
                if (t >= i && t < i + 2) begin
                    check_bit($sformatf("n2_t%0d_av%0d", t, i), a2_val[i], 1'b1);
                    check_byte($sformatf("n2_t%0d_ae%0d", t, i), a2_edge[i*8 +: 8], a2_mat[(i*2+(t-i))*8 +: 8]);
                end else begin
                    check_bit($sformatf("n2_t%0d_av%0d", t, i), a2_val[i], 1'b0);
                    check_byte($sformatf("n2_t%0d_ae%0d", t, i), a2_edge[i*8 +: 8], 8'h00);
                end
            end
            for (int j = 0; j < 2; j++) begin
                if (t >= j && t < j + 2) begin
                    check_bit($sformatf("n2_t%0d_bv%0d", t, j), b2_val[j], 1'b1);
                    check_byte($sformatf("n2_t%0d_be%0d", t, j), b2_edge[j*8 +: 8], b2_mat[((t-j)*2+j)*8 +: 8]);
                end else begin
                    check_bit($sformatf("n2_t%0d_bv%0d", t, j), b2_val[j], 1'b0);
                    check_byte($sformatf("n2_t%0d_be%0d", t, j), b2_edge[j*8 +: 8], 8'h00);
                end
            end
        end

        // Active N=4 schedule: t = 0..9
        for (int i = 0; i < 4; i++)
            for (int k = 0; k < 4; k++)
                a4_mat[(i*4+k)*8 +: 8] = 8'(16*(i+1) + k);
        for (int k = 0; k < 4; k++)
            for (int j = 0; j < 4; j++)
                b4_mat[(k*4+j)*8 +: 8] = 8'(16*(k+8) + j);

        en4 = 1'b1;
        for (int t = 0; t <= 9; t++) begin
            t4 = t[CNT_W4-1:0]; #1;
            for (int i = 0; i < 4; i++) begin
                if (t >= i && t < i + 4) begin
                    check_bit($sformatf("n4_t%0d_av%0d", t, i), a4_val[i], 1'b1);
                    check_byte($sformatf("n4_t%0d_ae%0d", t, i), a4_edge[i*8 +: 8], a4_mat[(i*4+(t-i))*8 +: 8]);
                end else begin
                    check_bit($sformatf("n4_t%0d_av%0d", t, i), a4_val[i], 1'b0);
                    check_byte($sformatf("n4_t%0d_ae%0d", t, i), a4_edge[i*8 +: 8], 8'h00);
                end
            end
            for (int j = 0; j < 4; j++) begin
                if (t >= j && t < j + 4) begin
                    check_bit($sformatf("n4_t%0d_bv%0d", t, j), b4_val[j], 1'b1);
                    check_byte($sformatf("n4_t%0d_be%0d", t, j), b4_edge[j*8 +: 8], b4_mat[((t-j)*4+j)*8 +: 8]);
                end else begin
                    check_bit($sformatf("n4_t%0d_bv%0d", t, j), b4_val[j], 1'b0);
                    check_byte($sformatf("n4_t%0d_be%0d", t, j), b4_edge[j*8 +: 8], 8'h00);
                end
            end
        end

        $display("=============================================");
        $display("input_skew_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "input_skew_tb FAILED");
        $finish;
    end

endmodule
