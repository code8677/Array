// -----------------------------------------------------------------------------
// Testbench: controller_tb
// Description: Verifies controller_fsm.sv state sequence, exact cycle counts
//   (3N-2 active compute, 3N total latency), pe_clr/capture_en pulses,
//   start-while-busy ignore, clear behavior, reset mid-compute, and
//   back-to-back runs for N=2 and N=4.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module controller_tb;

    logic clk;
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // N = 4 DUT
    localparam int N4 = 4;
    localparam int CNT_W4 = $clog2(3*N4 - 2);
    logic               rst_n, start_cmd, clear_cmd;
    logic               pe_clr, pe_en, skew_en, capture_en, busy, done;
    logic [CNT_W4-1:0]  compute_t;
    logic [31:0]        cycle_count;
    logic [2:0]         state_out;

    controller_fsm #(.N(N4)) dut4 (
        .clk(clk), .rst_n(rst_n),
        .start_cmd(start_cmd), .clear_cmd(clear_cmd),
        .pe_clr(pe_clr), .pe_en(pe_en), .skew_en(skew_en), .capture_en(capture_en),
        .compute_t(compute_t), .busy(busy), .done(done),
        .cycle_count(cycle_count), .state_out(state_out)
    );

    // N = 2 DUT
    localparam int N2 = 2;
    localparam int CNT_W2 = $clog2(3*N2 - 2);
    logic               rst_n2, start2, clear2;
    logic               pe_clr2, pe_en2, skew_en2, capture_en2, busy2, done2;
    logic [CNT_W2-1:0]  compute_t2;
    logic [31:0]        cycle_count2;
    logic [2:0]         state_out2;

    controller_fsm #(.N(N2)) dut2 (
        .clk(clk), .rst_n(rst_n2),
        .start_cmd(start2), .clear_cmd(clear2),
        .pe_clr(pe_clr2), .pe_en(pe_en2), .skew_en(skew_en2), .capture_en(capture_en2),
        .compute_t(compute_t2), .busy(busy2), .done(done2),
        .cycle_count(cycle_count2), .state_out(state_out2)
    );

    int pass_cnt = 0;
    int fail_cnt = 0;

    task automatic chk(input string name, input logic cond);
        if (cond) pass_cnt++;
        else begin
            $display("FAIL [%s] at t=%0t state=%0d busy=%b done=%b cyc=%0d ct=%0d",
                     name, $time, state_out, busy, done, cycle_count, compute_t);
            fail_cnt++;
        end
    endtask

    initial begin
        rst_n = 1'b0; start_cmd = 1'b0; clear_cmd = 1'b0;
        rst_n2 = 1'b0; start2 = 1'b0; clear2 = 1'b0;
        repeat (2) @(posedge clk);
        #1;
        chk("n4_reset_idle", state_out == 3'd0 && !busy && !done && cycle_count == 0);
        chk("n2_reset_idle", state_out2 == 3'd0 && !busy2 && !done2 && cycle_count2 == 0);

        @(negedge clk); rst_n = 1'b1; rst_n2 = 1'b1;

        // Pulse START for N=4 and verify every cycle of LOAD -> 10x COMPUTE -> CAPTURE -> COMPLETE
        @(negedge clk); start_cmd = 1'b1;
        @(posedge clk); #1;
        start_cmd = 1'b0;
        chk("n4_load_state", state_out == 3'd1 && pe_clr && !pe_en && busy && !done && cycle_count == 0);

        for (int t = 0; t < 10; t++) begin
            @(posedge clk); #1;
            chk($sformatf("n4_compute_t%0d", t),
                state_out == 3'd2 && !pe_clr && pe_en && skew_en && !capture_en && busy && !done &&
                compute_t == t[CNT_W4-1:0] && cycle_count == t);
            // Try asserting spurious start/clear while busy mid-run
            if (t == 4) begin
                @(negedge clk); start_cmd = 1'b1; clear_cmd = 1'b1;
            end else if (t == 5) begin
                @(negedge clk); start_cmd = 1'b0; clear_cmd = 1'b0;
            end
        end

        @(posedge clk); #1;
        chk("n4_capture_state", state_out == 3'd3 && capture_en && !pe_en && busy && !done && cycle_count == 10);

        @(posedge clk); #1;
        chk("n4_complete_state", state_out == 3'd4 && !capture_en && !busy && done && cycle_count == 10);

        // Hold COMPLETE for 2 cycles
        repeat (2) begin
            @(posedge clk); #1;
            chk("n4_done_sticky", done && !busy && cycle_count == 10);
        end

        // Back-to-back run directly from COMPLETE
        @(negedge clk); start_cmd = 1'b1;
        @(posedge clk); #1; start_cmd = 1'b0;
        chk("n4_b2b_load", state_out == 3'd1 && pe_clr && busy && !done && cycle_count == 0);

        // Reset mid-compute
        repeat (4) @(posedge clk);
        @(negedge clk); rst_n = 1'b0;
        @(posedge clk); #1;
        chk("n4_mid_reset", state_out == 3'd0 && !busy && !done && cycle_count == 0 && !pe_en && !pe_clr);
        @(negedge clk); rst_n = 1'b1;

        // Run again and verify CLEAR from COMPLETE returns to IDLE and clears cycle_count
        @(negedge clk); start_cmd = 1'b1;
        @(posedge clk); #1; start_cmd = 1'b0;
        repeat (12) @(posedge clk);
        #1;
        chk("n4_rerun_done", done && cycle_count == 10);
        @(negedge clk); clear_cmd = 1'b1;
        @(posedge clk); #1; clear_cmd = 1'b0;
        chk("n4_after_clear", state_out == 3'd0 && !done && !busy && cycle_count == 0);

        // Check N=2 total latency = 6 cycles, cycle_count = 4
        @(negedge clk); start2 = 1'b1;
        @(posedge clk); #1; start2 = 1'b0;
        chk("n2_load", state_out2 == 3'd1 && pe_clr2 && busy2);
        repeat (4) begin
            @(posedge clk); #1;
            chk("n2_compute", state_out2 == 3'd2 && pe_en2 && busy2);
        end
        @(posedge clk); #1;
        chk("n2_capture", state_out2 == 3'd3 && capture_en2 && busy2 && cycle_count2 == 4);
        @(posedge clk); #1;
        chk("n2_complete", state_out2 == 3'd4 && done2 && !busy2 && cycle_count2 == 4);

        $display("=============================================");
        $display("controller_tb: PASS=%0d FAIL=%0d", pass_cnt, fail_cnt);
        $display("=============================================");
        if (fail_cnt != 0) $fatal(1, "controller_tb FAILED");
        $finish;
    end

endmodule
