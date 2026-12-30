// Formal verification harness for controller_fsm.sv (Yosys/SymbiYosys)
`timescale 1ns/1ps

module controller_fsm_formal;
    parameter int N = 4;
    localparam int ACTIVE_CYC = 3 * N - 2;
    localparam int LAST_T     = 3 * N - 3;
    localparam int CNT_W      = $clog2(ACTIVE_CYC);

    localparam logic [2:0] ST_IDLE     = 3'd0;
    localparam logic [2:0] ST_LOAD     = 3'd1;
    localparam logic [2:0] ST_COMPUTE  = 3'd2;
    localparam logic [2:0] ST_CAPTURE  = 3'd3;
    localparam logic [2:0] ST_COMPLETE = 3'd4;

    (* gclk *) logic clk;
    logic             rst_n;
    logic             start_cmd, clear_cmd;
    logic             pe_clr, pe_en, skew_en, capture_en;
    logic [CNT_W-1:0] compute_t;
    logic             busy, done;
    logic [31:0]      cycle_count;
    logic [2:0]       state_out;

    controller_fsm #(.N(N)) dut (
        .clk(clk), .rst_n(rst_n),
        .start_cmd(start_cmd), .clear_cmd(clear_cmd),
        .pe_clr(pe_clr), .pe_en(pe_en), .skew_en(skew_en), .capture_en(capture_en),
        .compute_t(compute_t), .busy(busy), .done(done),
        .cycle_count(cycle_count), .state_out(state_out)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (!f_past_valid) assume(!rst_n);
    end

    always @(posedge clk) begin
        if (f_past_valid) begin
            // Invariants after synchronous reset.
            if (!$past(rst_n)) begin
                assert(state_out == ST_IDLE);
                assert(!busy && !done);
                assert(cycle_count == 32'd0);
                assert(compute_t == '0);
            end else begin
                // A8: Entering COMPUTE must always follow pe_clr / ST_LOAD.
                if ((state_out == ST_COMPUTE) && ($past(state_out) != ST_COMPUTE)) begin
                    assert($past(pe_clr) && ($past(state_out) == ST_LOAD));
                end
                // A9: DONE rising edge only after CAPTURE with cycle_count == 3N - 2.
                if (done && !$past(done)) begin
                    assert(($past(state_out) == ST_CAPTURE) && ($past(cycle_count) == ACTIVE_CYC[31:0]));
                end
                // Start while busy must NOT restart LOAD.
                if ($past(busy) && $past(state_out) != ST_LOAD && state_out == ST_LOAD) begin
                    assert(0);
                end
                // Back-to-back & clear cover properties.
                cover(done);
                cover(($past(state_out) == ST_COMPLETE) && (state_out == ST_LOAD));
                cover(($past(state_out) == ST_COMPLETE) && (state_out == ST_IDLE));
            end
        end

        // Combinational safety invariants.
        if (rst_n) begin
            assert(!(busy && done));                                // A10
            assert(state_out <= ST_COMPLETE);
            assert(pe_clr == (state_out == ST_LOAD));
            assert(pe_en  == (state_out == ST_COMPUTE));
            assert(skew_en == (state_out == ST_COMPUTE));
            assert(capture_en == (state_out == ST_CAPTURE));
            assert(cycle_count <= ACTIVE_CYC[31:0]);
            assert(compute_t <= LAST_T[CNT_W-1:0]);
        end
    end
endmodule
