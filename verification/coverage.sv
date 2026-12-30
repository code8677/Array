// -----------------------------------------------------------------------------
// Module: accel_coverage
// Description:
//   Functional coverage monitor (explicit counters compatible with Icarus
//   Verilog 14.0 & Verilator). Reports exact bin hit counts and percentage.
//   A matching IEEE 1800 covergroup template is provided behind
//   `ifdef HAS_COVERGROUP for commercial simulators (Questa/VCS/Xcelium).
//
//   NOTE: Functional coverage measures whether intended scenarios were tested;
//   it is distinct from RTL code coverage (line/toggle/branch/FSM).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module accel_coverage #(
    parameter int N = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        awvalid,
    input  logic        awready,
    input  logic        wvalid,
    input  logic        wready,
    input  logic        bvalid,
    input  logic        bready,
    input  logic [1:0]  bresp,

    input  logic        arvalid,
    input  logic        arready,
    input  logic        rvalid,
    input  logic        rready,
    input  logic [1:0]  rresp,

    input  logic        busy,
    input  logic        done,
    input  logic [2:0]  fsm_state
);

    localparam logic [2:0] ST_LOAD     = 3'd1;
    localparam logic [2:0] ST_COMPLETE = 3'd4;

    // Operand range bins (called explicitly by testbench when loading matrices).
    int op_zero        = 0;
    int op_pos         = 0;
    int op_neg         = 0;
    int op_max_127     = 0;
    int op_min_128     = 0;
    int prod_min_x_min = 0;

    // Event bins (called by testbench for directed scenarios + observed on bus).
    int bresp_okay     = 0;
    int bresp_slverr   = 0;
    int bresp_decerr   = 0;
    int rresp_okay     = 0;
    int rresp_slverr   = 0;
    int rresp_decerr   = 0;

    int aw_w_simul     = 0;
    int aw_before_w    = 0;
    int w_before_aw    = 0;
    int rw_overlap     = 0;
    int b_backpressure = 0;
    int r_backpressure = 0;
    int rst_mid_busy   = 0;
    int start_while_busy = 0;
    int back_to_back   = 0;
    int dim_n2_seen    = 0;
    int dim_n4_seen    = 0;

    logic [2:0] prev_state;
    logic       aw_pend, w_pend;

    initial begin
        if (N == 2) dim_n2_seen = 1;
        if (N == 4) dim_n4_seen = 1;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            if (busy) rst_mid_busy++;
            prev_state <= 3'd0;
            aw_pend    <= 1'b0;
            w_pend     <= 1'b0;
        end else begin
            // Track AW/W arrival skew.
            if (awvalid && awready && wvalid && wready && !aw_pend && !w_pend) begin
                aw_w_simul++;
            end else begin
                if (awvalid && awready && !w_pend) aw_pend <= 1'b1;
                if (wvalid  && wready  && !aw_pend) w_pend  <= 1'b1;
                if (aw_pend && wvalid && wready) begin
                    aw_before_w++;
                    aw_pend <= 1'b0;
                end
                if (w_pend && awvalid && awready) begin
                    w_before_aw++;
                    w_pend <= 1'b0;
                end
            end
            if (bvalid && bready) begin
                case (bresp)
                    2'b00: bresp_okay++;
                    2'b10: bresp_slverr++;
                    2'b11: bresp_decerr++;
                    default: ;
                endcase
            end
            if (rvalid && rready) begin
                case (rresp)
                    2'b00: rresp_okay++;
                    2'b10: rresp_slverr++;
                    2'b11: rresp_decerr++;
                    default: ;
                endcase
            end

            if (bvalid && !bready) b_backpressure++;
            if (rvalid && !rready) r_backpressure++;
            if ((awvalid || wvalid || bvalid) && (arvalid || rvalid)) rw_overlap++;
            if ((prev_state == ST_COMPLETE) && (fsm_state == ST_LOAD)) back_to_back++;
            prev_state <= fsm_state;
        end
    end

    task automatic sample_operand(input logic signed [7:0] val);
        if (val == 8'sd0)         op_zero++;
        else if (val == 8'sd127)  begin op_pos++; op_max_127++; end
        else if (val == -8'sd128) begin op_neg++; op_min_128++; end
        else if (val > 8'sd0)     op_pos++;
        else                      op_neg++;
    endtask

    task automatic sample_matrix_pair(
        input logic signed [7:0] a_val,
        input logic signed [7:0] b_val
    );
        if ((a_val == -8'sd128) && (b_val == -8'sd128)) prod_min_x_min++;
    endtask

    task automatic report(input string label);
        int bins_total = 21; // Excludes the other dimension bin when run per-N.
        int bins_hit   = 0;
        if (op_zero > 0)          bins_hit++;
        if (op_pos > 0)           bins_hit++;
        if (op_neg > 0)           bins_hit++;
        if (op_max_127 > 0)       bins_hit++;
        if (op_min_128 > 0)       bins_hit++;
        if (prod_min_x_min > 0)   bins_hit++;
        if (bresp_okay > 0)       bins_hit++;
        if (bresp_slverr > 0)     bins_hit++;
        if (bresp_decerr > 0)     bins_hit++;
        if (rresp_okay > 0)       bins_hit++;
        if (rresp_slverr > 0)     bins_hit++;
        if (rresp_decerr > 0)     bins_hit++;
        if (aw_w_simul > 0)       bins_hit++;
        if (aw_before_w > 0)      bins_hit++;
        if (w_before_aw > 0)      bins_hit++;
        if (rw_overlap > 0)       bins_hit++;
        if (b_backpressure > 0)   bins_hit++;
        if (r_backpressure > 0)   bins_hit++;
        if (rst_mid_busy > 0)     bins_hit++;
        if (start_while_busy > 0) bins_hit++;
        if (back_to_back > 0)     bins_hit++;

        $display("---- Functional Coverage [%s] (N=%0d) ----", label, N);
        $display("  op_zero=%0d op_pos=%0d op_neg=%0d +127=%0d -128=%0d (-128*-128)=%0d",
                 op_zero, op_pos, op_neg, op_max_127, op_min_128, prod_min_x_min);
        $display("  BRESP: OKAY=%0d SLVERR=%0d DECERR=%0d | RRESP: OKAY=%0d SLVERR=%0d DECERR=%0d",
                 bresp_okay, bresp_slverr, bresp_decerr, rresp_okay, rresp_slverr, rresp_decerr);
        $display("  AW/W: simul=%0d aw_first=%0d w_first=%0d | rw_overlap=%0d",
                 aw_w_simul, aw_before_w, w_before_aw, rw_overlap);
        $display("  BP: b_bp=%0d r_bp=%0d | rst_busy=%0d start_busy=%0d b2b=%0d",
                 b_backpressure, r_backpressure, rst_mid_busy, start_while_busy, back_to_back);
        $display("  dim_n2=%0d dim_n4=%0d | Per-run bins hit: %0d/%0d (%.1f%%)",
                 dim_n2_seen, dim_n4_seen, bins_hit, bins_total,
                 (100.0 * bins_hit) / bins_total);
    endtask

`ifdef HAS_COVERGROUP
    covergroup cg_axi_resp @(posedge clk);
        cp_bresp: coverpoint bresp iff (rst_n && bvalid && bready) {
            bins okay   = {2'b00};
            bins slverr = {2'b10};
            bins decerr = {2'b11};
        }
        cp_rresp: coverpoint rresp iff (rst_n && rvalid && rready) {
            bins okay   = {2'b00};
            bins slverr = {2'b10};
            bins decerr = {2'b11};
        }
    endgroup
    cg_axi_resp u_cg_axi_resp = new();
`endif

endmodule
