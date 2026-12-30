// -----------------------------------------------------------------------------
// Testbench: top_tb
// Description:
//   Complete self-checking top-level verification environment for top.sv.
//   Parameterizable for N=2 and N=4 via -Ptop_tb.N=... (Icarus Verilog) or
//   simulator override. Loads directed + 1000 randomized test vectors generated
//   by python/generate_vectors.py, drives randomized AXI4-Lite timing via
//   axi_bfm.sv, checks all 10 properties in accel_assertions, and collects
//   functional coverage in accel_coverage.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module top_tb;

    parameter int N           = 4;
    parameter int DIR_COUNT   = (N == 2) ? 12 : 11;
    parameter int RAND_COUNT  = 1000;
    parameter int TOTAL_CASES = DIR_COUNT + RAND_COUNT;
    parameter int ELEMS       = N * N;

    localparam logic [31:0] ADDR_CTRL        = 32'h0000_0000;
    localparam logic [31:0] ADDR_STATUS      = 32'h0000_0004;
    localparam logic [31:0] ADDR_CYCLE_COUNT = 32'h0000_0008;
    localparam logic [31:0] ADDR_CONFIG      = 32'h0000_000C;
    localparam logic [31:0] A_BASE           = 32'h0000_0100;
    localparam logic [31:0] B_BASE           = A_BASE + 32'(4 * ELEMS);
    localparam logic [31:0] C_BASE           = A_BASE + 32'(8 * ELEMS);
    localparam int EXP_COMPUTE_CYC           = 3 * N - 2;
    localparam int EXP_FSM_CYC               = 3 * N;

    logic        clk, rst_n;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wvalid, wready, bvalid, bready;
    logic [1:0]  bresp, rresp;
    logic        arvalid, arready, rvalid, rready;

    int pass_cnt   = 0;
    int fail_cnt   = 0;
    int mat_pass   = 0;
    int mat_fail   = 0;
    int seed       = (N == 2) ? 32'h2222_1111 : 32'h4444_3333;

    // Measured timing counters (run 0).
    int cyc_counter = 0;
    int load_ab_cyc_meas, start_to_done_cyc_meas, read_c_cyc_meas;
    int start_cmd_edge_cyc = 0;
    int done_edge_cyc      = 0;
    always @(posedge clk) begin
        cyc_counter <= cyc_counter + 1;
        if (rst_n && dut.start_cmd) begin
            start_cmd_edge_cyc <= cyc_counter;
        end
        // capture_en is high on the exact rising edge that transitions CAPTURE -> COMPLETE (DONE=1).
        if (rst_n && dut.capture_en) begin
            done_edge_cyc <= cyc_counter;
        end
    end

    initial clk = 1'b0;
    always #5 clk = ~clk;

    top #(.N(N)) dut (
        .s_axi_aclk   (clk),
        .s_axi_aresetn(rst_n),
        .s_axi_awaddr (awaddr),
        .s_axi_awvalid(awvalid),
        .s_axi_awready(awready),
        .s_axi_wdata  (wdata),
        .s_axi_wstrb  (wstrb),
        .s_axi_wvalid (wvalid),
        .s_axi_wready (wready),
        .s_axi_bresp  (bresp),
        .s_axi_bvalid (bvalid),
        .s_axi_bready (bready),
        .s_axi_araddr (araddr),
        .s_axi_arvalid(arvalid),
        .s_axi_arready(arready),
        .s_axi_rdata  (rdata),
        .s_axi_rresp  (rresp),
        .s_axi_rvalid (rvalid),
        .s_axi_rready (rready)
    );

    accel_assertions #(.N(N)) u_assert (
        .clk        (clk),
        .rst_n      (rst_n),
        .awaddr     (awaddr),
        .awvalid    (awvalid),
        .awready    (awready),
        .wdata      (wdata),
        .wstrb      (wstrb),
        .wvalid     (wvalid),
        .wready     (wready),
        .bresp      (bresp),
        .bvalid     (bvalid),
        .bready     (bready),
        .araddr     (araddr),
        .arvalid    (arvalid),
        .arready    (arready),
        .rdata      (rdata),
        .rresp      (rresp),
        .rvalid     (rvalid),
        .rready     (rready),
        .busy       (dut.busy),
        .done       (dut.done),
        .pe_clr     (dut.pe_clr),
        .a_wr_en    (dut.a_wr_en),
        .a_wr_strb0 (dut.a_wr_strb0),
        .b_wr_en    (dut.b_wr_en),
        .b_wr_strb0 (dut.b_wr_strb0),
        .fsm_state  (dut.fsm_state_dbg),
        .cycle_count(dut.cycle_count)
    );

    accel_coverage #(.N(N)) u_cov (
        .clk      (clk),
        .rst_n    (rst_n),
        .awvalid  (awvalid),
        .awready  (awready),
        .wvalid   (wvalid),
        .wready   (wready),
        .bvalid   (bvalid),
        .bready   (bready),
        .bresp    (bresp),
        .arvalid  (arvalid),
        .arready  (arready),
        .rvalid   (rvalid),
        .rready   (rready),
        .rresp    (rresp),
        .busy     (dut.busy),
        .done     (dut.done),
        .fsm_state(dut.fsm_state_dbg)
    );

    `include "axi_bfm.sv"

    // Vector storage loaded from Python golden model outputs.
    logic [7:0]  vec_a [0:TOTAL_CASES*ELEMS-1];
    logic [7:0]  vec_b [0:TOTAL_CASES*ELEMS-1];
    logic [31:0] vec_c [0:TOTAL_CASES*ELEMS-1];

    task automatic chk(input string name, input logic cond);
        if (cond) pass_cnt++;
        else begin
            $display("FAIL [N=%0d %s] at t=%0t", N, name, $time);
            fail_cnt++;
        end
    endtask

    function automatic int rand_range(input int lo, input int hi);
        int r;
        r = $random(seed);
        if (r < 0) r = -r;
        return lo + (r % (hi - lo + 1));
    endfunction

    task automatic run_matrix_case(
        input int   tc,
        input logic use_rand_timing,
        input logic poll_status_during_run
    );
        logic [1:0]         rsp;
        logic [31:0]        rd;
        logic signed [7:0]  a_val, b_val;
        logic signed [31:0] got_c, exp_c;
        int aw_d, w_d, b_bp, ar_d, r_bp;
        int base_idx;
        int local_err;
        int t0, t1, t2, t3;

        base_idx  = tc * ELEMS;
        local_err = 0;

        t0 = cyc_counter;
        for (int r = 0; r < N; r++) begin
            for (int c = 0; c < N; c++) begin
                a_val = $signed(vec_a[base_idx + r*N + c]);
                u_cov.sample_operand(a_val);
                if (use_rand_timing) begin
                    aw_d = rand_range(0, 2);
                    w_d  = rand_range(0, 2);
                    b_bp = rand_range(0, 2);
                end else begin
                    aw_d = 0; w_d = 0; b_bp = 0;
                end
                bfm_write_matrix_a(r, c, a_val, aw_d, w_d, b_bp, rsp);
                if (rsp !== 2'b00) begin
                    $display("FAIL [tc=%0d wr_A(%0d,%0d)] resp=%b", tc, r, c, rsp);
                    local_err++;
                end
            end
        end

        for (int r = 0; r < N; r++) begin
            for (int c = 0; c < N; c++) begin
                b_val = $signed(vec_b[base_idx + r*N + c]);
                u_cov.sample_operand(b_val);
                // Track extreme -128 * -128 occurrence across corresponding dot pairs.
                for (int k = 0; k < N; k++) begin
                    u_cov.sample_matrix_pair($signed(vec_a[base_idx + k*N + r]), b_val);
                end
                if (use_rand_timing) begin
                    aw_d = rand_range(0, 2);
                    w_d  = rand_range(0, 2);
                    b_bp = rand_range(0, 2);
                end else begin
                    aw_d = 0; w_d = 0; b_bp = 0;
                end
                bfm_write_matrix_b(r, c, b_val, aw_d, w_d, b_bp, rsp);
                if (rsp !== 2'b00) begin
                    $display("FAIL [tc=%0d wr_B(%0d,%0d)] resp=%b", tc, r, c, rsp);
                    local_err++;
                end
            end
        end
        t1 = cyc_counter;

        // Start accelerator.
        bfm_reg_write(ADDR_CTRL, 32'h0000_0001, 4'b0001, 0, 0, 0, rsp);
        if (rsp !== 2'b00) begin
            $display("FAIL [tc=%0d START] resp=%b", tc, rsp);
            local_err++;
        end

        // Wait for DONE (either polling STATUS over AXI or checking exact FSM latency on tc==0).
        if (tc == 0) begin
            // For tc==0 measure exact start_cmd edge -> done rising edge FSM latency.
            while (!dut.done) @(posedge clk);
            #1;
            load_ab_cyc_meas       = t1 - t0;
            start_to_done_cyc_meas = done_edge_cyc - start_cmd_edge_cyc;
        end else if (poll_status_during_run) begin
            rd = 32'd0;
            while (rd[1] == 1'b0) begin
                ar_d = use_rand_timing ? rand_range(0, 1) : 0;
                r_bp = use_rand_timing ? rand_range(0, 1) : 0;
                bfm_reg_read(ADDR_STATUS, ar_d, r_bp, rd, rsp);
                if (rsp !== 2'b00) local_err++;
            end
        end else begin
            while (!dut.done) @(posedge clk);
        end

        // Verify CYCLE_COUNT == 3N - 2.
        bfm_reg_read(ADDR_CYCLE_COUNT, 0, 0, rd, rsp);
        if (rsp !== 2'b00 || rd !== EXP_COMPUTE_CYC[31:0]) begin
            $display("FAIL [tc=%0d CYCLE_COUNT] got=%0d exp=%0d resp=%b", tc, rd, EXP_COMPUTE_CYC, rsp);
            local_err++;
        end

        // Read and compare all C elements.
        t2 = cyc_counter;
        for (int r = 0; r < N; r++) begin
            for (int c = 0; c < N; c++) begin
                ar_d = use_rand_timing ? rand_range(0, 2) : 0;
                r_bp = use_rand_timing ? rand_range(0, 2) : 0;
                bfm_read_matrix_c(r, c, ar_d, r_bp, got_c, rsp);
                exp_c = $signed(vec_c[base_idx + r*N + c]);
                if (rsp !== 2'b00 || got_c !== exp_c) begin
                    $display("FAIL [tc=%0d C(%0d,%0d)] got=%0d (0x%08h) exp=%0d (0x%08h) resp=%b",
                             tc, r, c, got_c, got_c, exp_c, exp_c, rsp);
                    local_err++;
                end
            end
        end
        t3 = cyc_counter;
        if (tc == 0) read_c_cyc_meas = t3 - t2;

        if (local_err == 0) begin
            mat_pass++;
            pass_cnt++;
        end else begin
            mat_fail++;
            fail_cnt += local_err;
        end
    endtask

    // Protocol & corner-case verification suite.
    task automatic run_protocol_tests();
        logic [1:0]         rsp, rsp2;
        logic [31:0]        rd, rd2;
        logic signed [31:0] got_c, exp_c;

        // 1. CONFIG register reports N
        bfm_reg_read(ADDR_CONFIG, 0, 0, rd, rsp);
        chk("cfg_reports_N", rsp == 2'b00 && rd == N[31:0]);

        // 2. Read C before first run -> SLVERR
        bfm_read_matrix_c(0, 0, 0, 0, got_c, rsp);
        chk("rd_C_before_first_done", rsp == 2'b10 && got_c == 32'sd0);

        // 3. Invalid & misaligned AXI addresses -> DECERR
        bfm_reg_write(32'h0000_0010, 32'h1, 4'b1111, 0, 1, 1, rsp);
        chk("wr_unmapped_decerr", rsp == 2'b11);
        bfm_reg_write(32'h0000_0102, 32'h1, 4'b1111, 1, 0, 1, rsp);
        chk("wr_misaligned_decerr", rsp == 2'b11);
        bfm_reg_read(32'h0000_0FF0, 0, 1, rd, rsp);
        chk("rd_unmapped_decerr", rsp == 2'b11);
        bfm_reg_read(32'h0000_0103, 0, 1, rd, rsp);
        chk("rd_misaligned_decerr", rsp == 2'b11);

        // 4. Write RO regs & C -> SLVERR
        bfm_reg_write(ADDR_STATUS, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_status_slverr", rsp == 2'b10);
        bfm_reg_write(ADDR_CYCLE_COUNT, 32'h1, 4'b1111, 0, 0, 0, rsp);
        chk("wr_cyc_slverr", rsp == 2'b10);
        bfm_reg_write(ADDR_CONFIG, 32'h9, 4'b1111, 0, 0, 0, rsp);
        chk("wr_cfg_slverr", rsp == 2'b10);
        bfm_reg_write(C_BASE, 32'h55, 4'b1111, 0, 0, 0, rsp);
        chk("wr_C_slverr", rsp == 2'b10);

        // 5. CTRL START+CLEAR simultaneously -> SLVERR, and masked START -> no run
        bfm_reg_write(ADDR_CTRL, 32'h3, 4'b0001, 0, 0, 0, rsp);
        chk("ctrl_both_slverr", rsp == 2'b10 && !dut.busy);
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b1110, 0, 0, 0, rsp);
        chk("ctrl_masked_noop", rsp == 2'b00 && !dut.busy);

        // 6. Partial WSTRB preserves A[0][0]
        bfm_write_matrix_a(0, 0, -8'sd42, 0, 0, 0, rsp);
        bfm_reg_write(A_BASE, 32'h0000_0011, 4'b1110, 0, 0, 0, rsp);
        chk("partial_wstrb_ok", rsp == 2'b00);
        bfm_reg_write(A_BASE, 32'h0000_0022, 4'b0000, 0, 0, 0, rsp);
        chk("zero_wstrb_ok", rsp == 2'b00);
        bfm_reg_read(A_BASE, 0, 0, rd, rsp);
        chk("partial_wstrb_preserved", rsp == 2'b00 && rd[7:0] == 8'(-8'sd42));

        // 7. Reset while idle
        @(negedge clk); rst_n = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        bfm_reg_read(ADDR_STATUS, 0, 0, rd, rsp);
        chk("reset_while_idle", rsp == 2'b00 && rd == 32'd0);

        // 8. Load a known directed case (tc=1, identity_left), start, and hammer BUSY guards!
        for (int r = 0; r < N; r++)
            for (int c = 0; c < N; c++) begin
                bfm_write_matrix_a(r, c, $signed(vec_a[ELEMS + r*N + c]), 0, 0, 0, rsp);
                bfm_write_matrix_b(r, c, $signed(vec_b[ELEMS + r*N + c]), 0, 0, 0, rsp);
            end
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        chk("start_for_busy_test", rsp == 2'b00 && dut.busy);

        // Concurrent START while BUSY, CLEAR while BUSY, wr A while BUSY, rd C while BUSY, STATUS poll!
        fork
            begin
                bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
                u_cov.start_while_busy++;
                chk("start_while_busy_slverr", rsp == 2'b10);
            end
            begin
                bfm_reg_read(ADDR_STATUS, 0, 1, rd, rsp2);
                chk("poll_status_during_rw_overlap", rsp2 == 2'b00);
            end
        join

        // Also CLEAR while BUSY & wr A/B & rd C while BUSY (while N==4 has enough cycles; handle N==2 cleanly too).
        if (dut.busy) begin
            bfm_reg_write(ADDR_CTRL, 32'h2, 4'b0001, 0, 0, 0, rsp);
            if (dut.busy) chk("clear_while_busy_slverr", rsp == 2'b10);
        end
        // Restart cleanly to guarantee busy for A/B/C guards on both N=2 and N=4.
        while (!dut.done) @(posedge clk);
        // Back-to-back run directly from DONE (without CLEAR)!
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        chk("b2b_start_from_done", rsp == 2'b00 && dut.busy);
        bfm_write_matrix_a(0, 0, 8'sd99, 0, 0, 0, rsp);
        if (dut.busy) chk("wr_A_while_busy_slverr", rsp == 2'b10);

        while (!dut.done) @(posedge clk);
        // Verify tc=1 result was completely uncorrupted despite rejected busy writes/commands!
        for (int r = 0; r < N; r++)
            for (int c = 0; c < N; c++) begin
                bfm_read_matrix_c(r, c, 0, 0, got_c, rsp);
                exp_c = $signed(vec_c[ELEMS + r*N + c]);
                chk("busy_guard_preserved_result", rsp == 2'b00 && got_c === exp_c);
            end

        // 9. CLEAR while DONE clears DONE and CYCLE_COUNT; reading C afterwards -> SLVERR
        bfm_reg_write(ADDR_CTRL, 32'h2, 4'b0001, 0, 0, 0, rsp);
        chk("clear_after_done_ok", rsp == 2'b00);
        bfm_reg_read(ADDR_STATUS, 0, 0, rd, rsp);
        chk("status_after_clear", rsp == 2'b00 && rd == 32'd0);
        bfm_reg_read(ADDR_CYCLE_COUNT, 0, 0, rd, rsp);
        chk("cyc_after_clear", rsp == 2'b00 && rd == 32'd0);
        bfm_read_matrix_c(0, 0, 0, 0, got_c, rsp);
        chk("rd_C_after_clear_slverr", rsp == 2'b10);

        // 10. Reset during computation (mid-busy) aborts cleanly!
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        repeat (2) @(posedge clk);
        chk("is_busy_before_mid_reset", dut.busy === 1'b1);
        @(negedge clk); rst_n = 1'b0;
        @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        bfm_reg_read(ADDR_STATUS, 0, 0, rd, rsp);
        chk("status_after_mid_reset", rsp == 2'b00 && rd == 32'd0);

        // 11. Simultaneous write to B and read of STATUS while idle (R/W overlap)
        fork
            bfm_write_matrix_b(0, 0, 8'sd7, 0, 0, 2, rsp);
            bfm_reg_read(ADDR_CONFIG, 0, 2, rd2, rsp2);
        join
        chk("idle_simul_rw", rsp == 2'b00 && rsp2 == 2'b00 && rd2 == N[31:0]);
    endtask

    // Separate deterministic check for rd_C_while_busy & wr_B_while_busy & clear_while_busy
    // triggered right after START so even N=2 catches busy window cleanly.
    task automatic run_busy_access_checks();
        logic [1:0]  rsp;
        logic [31:0] rd;
        logic signed [31:0] got_c;

        // wr_B while busy
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        chk("busy_chk1_start", rsp == 2'b00);
        // Directly issue single-cycle simultaneous AW+W write to B[0] on the very next cycle
        bfm_write_matrix_b(0, 0, 8'sd77, 0, 0, 0, rsp);
        chk("busy_wr_B_slverr", rsp == 2'b10);
        while (!dut.done) @(posedge clk);

        // rd_C while busy
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        bfm_read_matrix_c(0, 0, 0, 0, got_c, rsp);
        chk("busy_rd_C_slverr", rsp == 2'b10);
        while (!dut.done) @(posedge clk);

        // clear while busy
        bfm_reg_write(ADDR_CTRL, 32'h1, 4'b0001, 0, 0, 0, rsp);
        bfm_reg_write(ADDR_CTRL, 32'h2, 4'b0001, 0, 0, 0, rsp);
        chk("busy_clear_slverr_exact", rsp == 2'b10);
        while (!dut.done) @(posedge clk);

        // Check status reports DONE=1, BUSY=0
        bfm_reg_read(ADDR_STATUS, 0, 0, rd, rsp);
        chk("busy_chk_done_after", rsp == 2'b00 && rd == 32'd2);
    endtask

    initial begin
        if ($test$plusargs("DUMP_VCD")) begin
            $dumpfile($sformatf("reports/simulation/top_n%0d.vcd", N));
            $dumpvars(0, top_tb);
        end

        // Load Python-generated vectors.
        if (N == 2) begin
            $readmemh("verification/test_vectors/a_n2.hex", vec_a);
            $readmemh("verification/test_vectors/b_n2.hex", vec_b);
            $readmemh("verification/test_vectors/c_n2.hex", vec_c);
        end else begin
            $readmemh("verification/test_vectors/a_n4.hex", vec_a);
            $readmemh("verification/test_vectors/b_n4.hex", vec_b);
            $readmemh("verification/test_vectors/c_n4.hex", vec_c);
        end

        rst_n = 1'b0;
        awaddr = '0; awvalid = 1'b0;
        wdata = '0; wstrb = '0; wvalid = 1'b0; bready = 1'b0;
        araddr = '0; arvalid = 1'b0; rready = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;

        // Protocol & corner suite first.
        run_protocol_tests();
        run_busy_access_checks();

        // Directed tests (tc = 0 .. DIR_COUNT - 1).
        for (int tc = 0; tc < DIR_COUNT; tc++) begin
            run_matrix_case(tc, (tc > 0), (tc > 0));
        end

        // 1000 randomized matrix multiplications with randomized AXI timing!
        for (int tc = DIR_COUNT; tc < TOTAL_CASES; tc++) begin
            run_matrix_case(tc, 1'b1, (tc % 5 == 0));
        end

        $display("============================================================");
        $display("top_tb (N=%0d): MATRIX_PASS=%0d MATRIX_FAIL=%0d", N, mat_pass, mat_fail);
        $display("top_tb (N=%0d): CHECK_PASS=%0d  CHECK_FAIL=%0d", N, pass_cnt, fail_cnt);
        $display("top_tb (N=%0d): ASSERT_CHECKS=%0d ASSERT_FAILS=%0d",
                 N, u_assert.assert_checks, u_assert.assert_fails);
        $display("top_tb (N=%0d): MEASURED CYCLES (BFM) -> load_AB=%0d start_to_done=%0d (exp %0d) compute=%0d read_C=%0d",
                 N, load_ab_cyc_meas, start_to_done_cyc_meas, EXP_FSM_CYC, EXP_COMPUTE_CYC, read_c_cyc_meas);
        $display("============================================================");
        u_cov.report("TOP_REGRESSION");

        if (fail_cnt != 0 || mat_fail != 0 || u_assert.assert_fails != 0) begin
            $fatal(1, "top_tb (N=%0d) FAILED", N);
        end
        $finish;
    end

endmodule
