// -----------------------------------------------------------------------------
// Testbench: systolic_array_tb
// Description: Self-checking unit testbench for systolic_array.sv tested at
//   both N=2 and N=4 with explicit skewed boundary injection matching
//   T(i, j, k) = i + j + k and exact completion at cycle 3N - 3.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module systolic_array_tb;

    localparam int DATA_W = 8;
    localparam int ACC_W  = 32;

    logic clk;
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // --- N = 2 instance ---
    logic             rst_n_2, clr_2, en_2;
    logic [2*8-1:0]   a2_flat, b2_flat;
    logic [1:0]       a2_val, b2_val;
    logic [4*32-1:0]  c2_flat;

    systolic_array #(.N(2), .DATA_W(DATA_W), .ACC_W(ACC_W)) dut2 (
        .clk(clk), .rst_n(rst_n_2), .clr(clr_2), .en(en_2),
        .a_in_flat(a2_flat), .a_valid_in(a2_val),
        .b_in_flat(b2_flat), .b_valid_in(b2_val),
        .c_out_flat(c2_flat)
    );

    // --- N = 4 instance ---
    logic             rst_n_4, clr_4, en_4;
    logic [4*8-1:0]   a4_flat, b4_flat;
    logic [3:0]       a4_val, b4_val;
    logic [16*32-1:0] c4_flat;

    systolic_array #(.N(4), .DATA_W(DATA_W), .ACC_W(ACC_W)) dut4 (
        .clk(clk), .rst_n(rst_n_4), .clr(clr_4), .en(en_4),
        .a_in_flat(a4_flat), .a_valid_in(a4_val),
        .b_in_flat(b4_flat), .b_valid_in(b4_val),
        .c_out_flat(c4_flat)
    );

    int pass_cnt = 0;
    int fail_cnt = 0;

    task automatic run_n2(
        input string            name,
        input logic signed [7:0] A [0:1][0:1],
        input logic signed [7:0] B [0:1][0:1]
    );
        logic signed [31:0] expC [0:1][0:1];
        logic signed [31:0] got;
        int t, i, j, k;

        for (i = 0; i < 2; i++) begin
            for (j = 0; j < 2; j++) begin
                expC[i][j] = 32'sd0;
                for (k = 0; k < 2; k++)
                    expC[i][j] = expC[i][j] + 32'($signed(A[i][k])) * 32'($signed(B[k][j]));
            end
        end

        // Clear phase
        @(negedge clk);
        clr_2 = 1'b1; en_2 = 1'b0;
        a2_flat = '0; b2_flat = '0; a2_val = '0; b2_val = '0;
        @(posedge clk);

        // Compute cycles t = 0 .. 3N-3 (= 3)
        for (t = 0; t <= 3; t++) begin
            @(negedge clk);
            clr_2 = 1'b0; en_2 = 1'b1;
            for (i = 0; i < 2; i++) begin
                if (t >= i && t < i + 2) begin
                    a2_flat[i*8 +: 8] = A[i][t-i];
                    a2_val[i]         = 1'b1;
                end else begin
                    a2_flat[i*8 +: 8] = 8'sd0;
                    a2_val[i]         = 1'b0;
                end
            end
            for (j = 0; j < 2; j++) begin
                if (t >= j && t < j + 2) begin
                    b2_flat[j*8 +: 8] = B[t-j][j];
                    b2_val[j]         = 1'b1;
                end else begin
                    b2_flat[j*8 +: 8] = 8'sd0;
                    b2_val[j]         = 1'b0;
                end
            end
            @(posedge clk);
        end
        #1;
        en_2 = 1'b0;

        for (i = 0; i < 2; i++) begin
            for (j = 0; j < 2; j++) begin
                got = $signed(c2_flat[(i*2+j)*32 +: 32]);
                if (got === expC[i][j]) begin
                    pass_cnt++;
                end else begin
                    $display("FAIL [N=2 %s] C[%0d][%0d]: got=%0d exp=%0d", name, i, j, got, expC[i][j]);
                    fail_cnt++;
                end
            end
        end
    endtask

    task automatic run_n4(
        input string            name,
        input logic signed [7:0] A [0:3][0:3],
        input logic signed [7:0] B [0:3][0:3]
    );
        logic signed [31:0] expC [0:3][0:3];
        logic signed [31:0] got;
        int t, i, j, k;

        for (i = 0; i < 4; i++) begin
            for (j = 0; j < 4; j++) begin
                expC[i][j] = 32'sd0;
                for (k = 0; k < 4; k++)
                    expC[i][j] = expC[i][j] + 32'($signed(A[i][k])) * 32'($signed(B[k][j]));
            end
        end

        @(negedge clk);
        clr_4 = 1'b1; en_4 = 1'b0;
        a4_flat = '0; b4_flat = '0; a4_val = '0; b4_val = '0;
        @(posedge clk);

        // Compute cycles t = 0 .. 3N-3 (= 9)
        for (t = 0; t <= 9; t++) begin
            @(negedge clk);
            clr_4 = 1'b0; en_4 = 1'b1;
            for (i = 0; i < 4; i++) begin
                if (t >= i && t < i + 4) begin
                    a4_flat[i*8 +: 8] = A[i][t-i];
                    a4_val[i]         = 1'b1;
                end else begin
                    a4_flat[i*8 +: 8] = 8'sd0;
                    a4_val[i]         = 1'b0;
                end
            end
            for (j = 0; j < 4; j++) begin
                if (t >= j && t < j + 4) begin
                    b4_flat[j*8 +: 8] = B[t-j][j];
                    b4_val[j]         = 1'b1;
                end else begin
                    b4_flat[j*8 +: 8] = 8'sd0;
                    b4_val[j]         = 1'b0;
                end
            end
            @(posedge clk);
        end
        #1;
        en_4 = 1'b0;

        for (i = 0; i < 4; i++) begin
            for (j = 0; j < 4; j++) begin
                got = $signed(c4_flat[(i*4+j)*32 +: 32]);
                if (got === expC[i][j]) begin
                    pass_cnt++;
                end else begin
                    $display("FAIL [N=4 %s] C[%0d][%0d]: got=%0d exp=%0d", name, i, j, got, expC[i][j]);
                    fail_cnt++;
                end
            end
        end
    endtask

    logic signed [7:0] A2 [0:1][0:1], B2 [0:1][0:1];
    logic signed [7:0] A4 [0:3][0:3], B4 [0:3][0:3];
    int seed = 32'h1234_5678;

    initial begin
        rst_n_2 = 1'b0; clr_2 = 1'b0; en_2 = 1'b0; a2_flat = '0; b2_flat = '0; a2_val = '0; b2_val = '0;
        rst_n_4 = 1'b0; clr_4 = 1'b0; en_4 = 1'b0; a4_flat = '0; b4_flat = '0; a4_val = '0; b4_val = '0;
        repeat (2) @(posedge clk);
        @(negedge clk); rst_n_2 = 1'b1; rst_n_4 = 1'b1;

        // N=2 Phase-1 worked example
        A2[0][0] =  8'sd3;    A2[0][1] = -8'sd4;
        A2[1][0] = -8'sd128;  A2[1][1] =  8'sd2;
        B2[0][0] =  8'sd5;    B2[0][1] = -8'sd1;
        B2[1][0] = -8'sd128;  B2[1][1] =  8'sd7;
        run_n2("phase1_worked", A2, B2);

        // N=2 extreme INT8
        A2[0][0] = -8'sd128; A2[0][1] = -8'sd128;
        A2[1][0] =  8'sd127; A2[1][1] = -8'sd128;
        B2[0][0] = -8'sd128; B2[0][1] =  8'sd127;
        B2[1][0] = -8'sd128; B2[1][1] =  8'sd127;
        run_n2("extreme_int8", A2, B2);

        // N=2 20 random tests
        for (int t = 0; t < 20; t++) begin
            for (int r = 0; r < 2; r++)
                for (int c = 0; c < 2; c++) begin
                    A2[r][c] = $signed($random(seed));
                    B2[r][c] = $signed($random(seed));
                end
            run_n2($sformatf("rand_%0d", t), A2, B2);
        end

        // N=4 identity x ramp
        for (int r = 0; r < 4; r++)
            for (int c = 0; c < 4; c++) begin
                A4[r][c] = (r == c) ? 8'sd1 : 8'sd0;
                B4[r][c] = 8'($signed(r*4 + c - 8));
            end
        run_n4("identity", A4, B4);

        // N=4 extremes
        for (int r = 0; r < 4; r++)
            for (int c = 0; c < 4; c++) begin
                A4[r][c] = -8'sd128;
                B4[r][c] = -8'sd128;
            end
        run_n4("all_min128", A4, B4);

        // N=4 20 random tests
        for (int t = 0; t < 20; t++) begin
            for (int r = 0; r < 4; r++)
                for (int c = 0; c < 4; c++) begin
                    A4[r][c] = $signed($random(seed));
                    B4[r][c] = $signed($random(seed));
                end
            run_n4($sformatf("rand_%0d", t), A4, B4);
        end

        $display("=============================================");
        $display("systolic_array_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "systolic_array_tb FAILED");
        $finish;
    end

endmodule
