// -----------------------------------------------------------------------------
// Testbench: pe_tb
// Description: Self-checking unit testbench for pe.sv covering reset, clear,
//   signed arithmetic extremes, invalid operand gating, operand forwarding,
//   enable hold, and 32-bit two's-complement wraparound.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module pe_tb;

    localparam int DATA_W = 8;
    localparam int ACC_W  = 32;

    logic                     clk;
    logic                     rst_n;
    logic                     clr;
    logic                     en;
    logic signed [DATA_W-1:0] a_in, b_in;
    logic                     a_valid_in, b_valid_in;
    logic signed [DATA_W-1:0] a_out, b_out;
    logic                     a_valid_out, b_valid_out;
    logic signed [ACC_W-1:0]  acc_out;

    int pass_cnt = 0;
    int fail_cnt = 0;

    pe #(
        .DATA_W(DATA_W),
        .ACC_W (ACC_W)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .clr        (clr),
        .en         (en),
        .a_in       (a_in),
        .a_valid_in (a_valid_in),
        .b_in       (b_in),
        .b_valid_in (b_valid_in),
        .a_out      (a_out),
        .a_valid_out(a_valid_out),
        .b_out      (b_out),
        .b_valid_out(b_valid_out),
        .acc_out    (acc_out)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic check_eq(
        input string             name,
        input logic signed [31:0] got,
        input logic signed [31:0] exp
    );
        if (got === exp) begin
            pass_cnt++;
        end else begin
            $display("FAIL [%s]: got=%0d (0x%08h), exp=%0d (0x%08h)", name, got, got, exp, exp);
            fail_cnt++;
        end
    endtask

    task automatic check_bit(
        input string name,
        input logic  got,
        input logic  exp
    );
        if (got === exp) begin
            pass_cnt++;
        end else begin
            $display("FAIL [%s]: got=%b, exp=%b", name, got, exp);
            fail_cnt++;
        end
    endtask

    task automatic step_cycle(
        input logic signed [7:0] a,
        input logic              av,
        input logic signed [7:0] b,
        input logic              bv,
        input logic              enable,
        input logic              clear
    );
        @(negedge clk);
        a_in       = a;
        a_valid_in = av;
        b_in       = b;
        b_valid_in = bv;
        en         = enable;
        clr        = clear;
        @(posedge clk);
        #1;
    endtask

    initial begin
        rst_n = 1'b0; clr = 1'b0; en = 1'b0;
        a_in = '0; a_valid_in = 1'b0; b_in = '0; b_valid_in = 1'b0;
        repeat (2) @(posedge clk);
        #1;
        check_eq("reset_acc", acc_out, 32'sd0);
        check_eq("reset_a_out", 32'($signed(a_out)), 32'sd0);
        check_eq("reset_b_out", 32'($signed(b_out)), 32'sd0);
        check_bit("reset_a_val", a_valid_out, 1'b0);
        check_bit("reset_b_val", b_valid_out, 1'b0);

        // Release reset and test positive MAC + forwarding.
        @(negedge clk); rst_n = 1'b1;
        step_cycle(8'sd3, 1'b1, 8'sd5, 1'b1, 1'b1, 1'b0);
        check_eq("pos_mac", acc_out, 32'sd15);
        check_eq("fwd_a_3", 32'($signed(a_out)), 32'sd3);
        check_eq("fwd_b_5", 32'($signed(b_out)), 32'sd5);
        check_bit("fwd_av_1", a_valid_out, 1'b1);
        check_bit("fwd_bv_1", b_valid_out, 1'b1);

        // Signed negative x negative: (-4) * (-128) = +512 -> 527.
        step_cycle(-8'sd4, 1'b1, -8'sd128, 1'b1, 1'b1, 1'b0);
        check_eq("neg_neg_mac", acc_out, 32'sd527);
        check_eq("fwd_a_m4", 32'($signed(a_out)), -32'sd4);
        check_eq("fwd_b_m128", 32'($signed(b_out)), -32'sd128);

        // Invalid A blocks accumulation, still forwards flags/data.
        step_cycle(8'sd100, 1'b0, 8'sd100, 1'b1, 1'b1, 1'b0);
        check_eq("invalid_a_hold", acc_out, 32'sd527);
        check_bit("fwd_av_0", a_valid_out, 1'b0);
        check_bit("fwd_bv_1_again", b_valid_out, 1'b1);

        // Invalid B blocks accumulation.
        step_cycle(8'sd100, 1'b1, 8'sd100, 1'b0, 1'b1, 1'b0);
        check_eq("invalid_b_hold", acc_out, 32'sd527);

        // en=0 freezes acc and forwarding regs.
        step_cycle(8'sd127, 1'b1, 8'sd127, 1'b1, 1'b0, 1'b0);
        check_eq("en0_hold_acc", acc_out, 32'sd527);
        check_eq("en0_hold_a_out", 32'($signed(a_out)), 32'sd100);

        // Synchronous clear resets acc and pipe outputs.
        step_cycle(8'sd127, 1'b1, 8'sd127, 1'b1, 1'b0, 1'b1);
        check_eq("clr_acc", acc_out, 32'sd0);
        check_eq("clr_a_out", 32'($signed(a_out)), 32'sd0);
        check_bit("clr_av", a_valid_out, 1'b0);

        // Extreme INT8 cases: (-128)*(-128) = +16384; (-128)*(127) = -16256; (127)*(127) = +16129.
        step_cycle(-8'sd128, 1'b1, -8'sd128, 1'b1, 1'b1, 1'b0);
        check_eq("min_x_min", acc_out, 32'sd16384);

        step_cycle(-8'sd128, 1'b1, 8'sd127, 1'b1, 1'b1, 1'b0);
        check_eq("min_x_max", acc_out, 32'sd16384 - 32'sd16256);

        step_cycle(8'sd127, 1'b1, 8'sd127, 1'b1, 1'b1, 1'b0);
        check_eq("max_x_max", acc_out, 32'sd128 + 32'sd16129);

        // 32-bit signed modulo wraparound check (force acc near +INT32_MAX then add 1).
        step_cycle(8'sd0, 1'b0, 8'sd0, 1'b0, 1'b0, 1'b1);
        // Set internal acc directly to 32'sh7FFF_FFFF? Test via legal additions:
        // Wait: 131072 * 16384 = 2^31 takes only 131072 cycles! Let's run it to prove real wraparound.
        for (int k = 0; k < 131072; k++) begin
            step_cycle(-8'sd128, 1'b1, -8'sd128, 1'b1, 1'b1, 1'b0);
        end
        check_eq("int32_wraparound", acc_out, 32'sh8000_0000);

        $display("=============================================");
        $display("pe_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "pe_tb FAILED");
        $finish;
    end

endmodule
