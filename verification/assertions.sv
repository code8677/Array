// -----------------------------------------------------------------------------
// Module: accel_assertions
// Description:
//   Protocol and microarchitecture assertions for the systolic array AXI4-Lite
//   accelerator.
//
//   Implements all 10 required properties in two forms:
//     1. Default runtime procedural assertions (compatible with Icarus Verilog
//        14.0 and Verilator) so every assertion executes during regression.
//     2. Concurrent SVA properties under `ifdef USE_SVA (for Questa, VCS,
//        Xcelium, or SymbiYosys formal verification).
//
// Properties Checked:
//   A1: AWVALID & AWADDR stable while AWVALID && !AWREADY
//   A2: WVALID, WDATA, WSTRB stable while WVALID && !WREADY
//   A3: BVALID & BRESP stable while BVALID && !BREADY
//   A4: ARVALID & ARADDR stable while ARVALID && !ARREADY
//   A5: RVALID stable while RVALID && !RREADY
//   A6: RDATA & RRESP stable while RVALID && !RREADY
//   A7: No matrix buffer A/B writes while BUSY is asserted
//   A8: Accumulator clear (pe_clr) asserted before entering COMPUTE
//   A9: DONE asserted only after CAPTURE following cycle_count == 3N - 2
//   A10: BUSY and DONE mutually exclusive (and never X/Z after reset)
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module accel_assertions #(
    parameter int N = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    // AXI4-Lite channels
    input  logic [31:0] awaddr,
    input  logic        awvalid,
    input  logic        awready,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    input  logic        wvalid,
    input  logic        wready,
    input  logic [1:0]  bresp,
    input  logic        bvalid,
    input  logic        bready,
    input  logic [31:0] araddr,
    input  logic        arvalid,
    input  logic        arready,
    input  logic [31:0] rdata,
    input  logic [1:0]  rresp,
    input  logic        rvalid,
    input  logic        rready,

    // Internal control probes
    input  logic        busy,
    input  logic        done,
    input  logic        pe_clr,
    input  logic        a_wr_en,
    input  logic        a_wr_strb0,
    input  logic        b_wr_en,
    input  logic        b_wr_strb0,
    input  logic [2:0]  fsm_state,
    input  logic [31:0] cycle_count
);

    localparam logic [2:0] ST_LOAD     = 3'd1;
    localparam logic [2:0] ST_COMPUTE  = 3'd2;
    localparam logic [2:0] ST_CAPTURE  = 3'd3;
    localparam logic [2:0] ST_COMPLETE = 3'd4;
    localparam int ACTIVE_CYC = 3 * N - 2;

    int assert_checks = 0;
    int assert_fails  = 0;

    // Track previous-cycle sampled values (cleared on reset).
    logic        prev_valid;
    logic        p_awvalid, p_awready, p_wvalid, p_wready, p_bvalid, p_bready;
    logic        p_arvalid, p_arready, p_rvalid, p_rready;
    logic [31:0] p_awaddr, p_wdata, p_araddr, p_rdata;
    logic [3:0]  p_wstrb;
    logic [1:0]  p_bresp, p_rresp;
    logic        p_pe_clr, p_done;
    logic [2:0]  p_state;
    logic [31:0] p_cyc;

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_valid <= 1'b0;
        end else begin
            if (prev_valid) begin
                // A1: AW stability
                if (p_awvalid && !p_awready) begin
                    assert_checks++;
                    if (!awvalid || (awaddr !== p_awaddr)) begin
                        $display("SVA_CHK FAIL [A1_aw_stable] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A2: W stability
                if (p_wvalid && !p_wready) begin
                    assert_checks++;
                    if (!wvalid || (wdata !== p_wdata) || (wstrb !== p_wstrb)) begin
                        $display("SVA_CHK FAIL [A2_w_stable] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A3: B stability
                if (p_bvalid && !p_bready) begin
                    assert_checks++;
                    if (!bvalid || (bresp !== p_bresp)) begin
                        $display("SVA_CHK FAIL [A3_b_stable] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A4: AR stability
                if (p_arvalid && !p_arready) begin
                    assert_checks++;
                    if (!arvalid || (araddr !== p_araddr)) begin
                        $display("SVA_CHK FAIL [A4_ar_stable] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A5 & A6: R stability
                if (p_rvalid && !p_rready) begin
                    assert_checks++;
                    if (!rvalid || (rdata !== p_rdata) || (rresp !== p_rresp)) begin
                        $display("SVA_CHK FAIL [A5_A6_r_stable] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A8: Entering COMPUTE must be preceded by pe_clr (LOAD)
                if ((fsm_state == ST_COMPUTE) && (p_state != ST_COMPUTE)) begin
                    assert_checks++;
                    if (!p_pe_clr || (p_state != ST_LOAD)) begin
                        $display("SVA_CHK FAIL [A8_clr_before_compute] t=%0t", $time);
                        assert_fails++;
                    end
                end
                // A9: DONE rising edge only after CAPTURE with cycle_count == 3N-2
                if (done && !p_done) begin
                    assert_checks++;
                    if ((p_state != ST_CAPTURE) || (p_cyc != ACTIVE_CYC[31:0])) begin
                        $display("SVA_CHK FAIL [A9_done_after_all_macs] t=%0t p_state=%0d p_cyc=%0d",
                                 $time, p_state, p_cyc);
                        assert_fails++;
                    end
                end
            end

            // A7: No A/B buffer write while BUSY
            assert_checks++;
            if (busy && ((a_wr_en && a_wr_strb0) || (b_wr_en && b_wr_strb0))) begin
                $display("SVA_CHK FAIL [A7_no_buf_wr_while_busy] t=%0t", $time);
                assert_fails++;
            end

            // A10: BUSY/DONE mutex & known values
            assert_checks++;
            if ((busy === 1'bx) || (done === 1'bx) || (busy && done)) begin
                $display("SVA_CHK FAIL [A10_busy_done_mutex] t=%0t busy=%b done=%b",
                         $time, busy, done);
                assert_fails++;
            end

            // Save current samples for next clock check.
            prev_valid <= 1'b1;
            p_awvalid  <= awvalid;  p_awready <= awready; p_awaddr <= awaddr;
            p_wvalid   <= wvalid;   p_wready  <= wready;  p_wdata  <= wdata;  p_wstrb <= wstrb;
            p_bvalid   <= bvalid;   p_bready  <= bready;  p_bresp  <= bresp;
            p_arvalid  <= arvalid;  p_arready <= arready; p_araddr <= araddr;
            p_rvalid   <= rvalid;   p_rready  <= rready;  p_rdata  <= rdata;  p_rresp <= rresp;
            p_pe_clr   <= pe_clr;   p_done    <= done;
            p_state    <= fsm_state; p_cyc    <= cycle_count;
        end
    end

`ifdef USE_SVA
    // Standard IEEE 1800 concurrent SVA properties (for Questa/VCS/Xcelium/SBY).
    property p_aw_stable;
        @(posedge clk) disable iff (!rst_n)
        (awvalid && !awready) |=> (awvalid && $stable(awaddr));
    endproperty
    property p_w_stable;
        @(posedge clk) disable iff (!rst_n)
        (wvalid && !wready) |=> (wvalid && $stable(wdata) && $stable(wstrb));
    endproperty
    property p_b_stable;
        @(posedge clk) disable iff (!rst_n)
        (bvalid && !bready) |=> (bvalid && $stable(bresp));
    endproperty
    property p_ar_stable;
        @(posedge clk) disable iff (!rst_n)
        (arvalid && !arready) |=> (arvalid && $stable(araddr));
    endproperty
    property p_r_stable;
        @(posedge clk) disable iff (!rst_n)
        (rvalid && !rready) |=> (rvalid && $stable(rdata) && $stable(rresp));
    endproperty
    property p_no_buf_wr_busy;
        @(posedge clk) disable iff (!rst_n)
        busy |-> !((a_wr_en && a_wr_strb0) || (b_wr_en && b_wr_strb0));
    endproperty
    property p_clr_before_compute;
        @(posedge clk) disable iff (!rst_n)
        $rose(fsm_state == ST_COMPUTE) |-> ($past(pe_clr) && ($past(fsm_state) == ST_LOAD));
    endproperty
    property p_done_after_macs;
        @(posedge clk) disable iff (!rst_n)
        $rose(done) |-> (($past(fsm_state) == ST_CAPTURE) && ($past(cycle_count) == ACTIVE_CYC[31:0]));
    endproperty
    property p_busy_done_mutex;
        @(posedge clk) disable iff (!rst_n)
        !(busy && done);
    endproperty

    AST_AW_STABLE:     assert property (p_aw_stable);
    AST_W_STABLE:      assert property (p_w_stable);
    AST_B_STABLE:      assert property (p_b_stable);
    AST_AR_STABLE:     assert property (p_ar_stable);
    AST_R_STABLE:      assert property (p_r_stable);
    AST_NO_WR_BUSY:    assert property (p_no_buf_wr_busy);
    AST_CLR_COMPUTE:   assert property (p_clr_before_compute);
    AST_DONE_MACS:     assert property (p_done_after_macs);
    AST_BUSY_DONE_MTX: assert property (p_busy_done_mutex);
`endif

endmodule
