// -----------------------------------------------------------------------------
// Module: controller_fsm
// Description:
//   Synchronous FSM sequencing the systolic array matrix multiplication:
//     IDLE     -> waits for start_cmd (or clear_cmd to clear cycle_count)
//     LOAD     -> 1 cycle: asserts pe_clr to clear all PE accumulators/pipes
//     COMPUTE  -> (3N - 2) cycles: compute_t = 0 .. 3N-3, pe_en=1, skew_en=1
//     CAPTURE  -> 1 cycle: asserts capture_en after final MAC has latched into
//                 PE(N-1,N-1).acc so matrix_buffers snapshots settled outputs
//     COMPLETE -> DONE=1, BUSY=0; accepts next start_cmd or clear_cmd
//
// Cycle Accounting:
//   - CYCLE_COUNT counts ONLY active COMPUTE cycles = 3N - 2 (4 for N=2,
//     10 for N=4), excluding LOAD (1), CAPTURE (1), and AXI transfers.
//   - Total latency from accepted start_cmd edge to DONE=1 = 3N cycles
//     (6 for N=2, 12 for N=4).
//
// Reset: Active-low, synchronous (rst_n).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module controller_fsm #(
    parameter int N       = 4,
    parameter int CYCLE_W = 32,
    parameter int CNT_W   = ((3*N - 2) <= 1) ? 1 : $clog2(3*N - 2)
) (
    input  logic               clk,
    input  logic               rst_n,

    input  logic               start_cmd,
    input  logic               clear_cmd,

    output logic               pe_clr,
    output logic               pe_en,
    output logic               skew_en,
    output logic               capture_en,
    output logic [CNT_W-1:0]   compute_t,

    output logic               busy,
    output logic               done,
    output logic [CYCLE_W-1:0] cycle_count,
    output logic [2:0]         state_out
);

    localparam int ACTIVE_CYC = 3 * N - 2;
    localparam int LAST_T     = 3 * N - 3;

    typedef enum logic [2:0] {
        ST_IDLE     = 3'd0,
        ST_LOAD     = 3'd1,
        ST_COMPUTE  = 3'd2,
        ST_CAPTURE  = 3'd3,
        ST_COMPLETE = 3'd4
    } state_t;

    state_t state, next_state;

    // Next-state logic.
    always_comb begin
        next_state = state;
        case (state)
            ST_IDLE: begin
                if (start_cmd) begin
                    next_state = ST_LOAD;
                end
            end
            ST_LOAD: begin
                next_state = ST_COMPUTE;
            end
            ST_COMPUTE: begin
                if (compute_t == LAST_T[CNT_W-1:0]) begin
                    next_state = ST_CAPTURE;
                end
            end
            ST_CAPTURE: begin
                next_state = ST_COMPLETE;
            end
            ST_COMPLETE: begin
                if (start_cmd) begin
                    next_state = ST_LOAD;
                end else if (clear_cmd) begin
                    next_state = ST_IDLE;
                end
            end
            default: begin
                next_state = ST_IDLE;
            end
        endcase
    end

    // Sequential state and counters.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state       <= ST_IDLE;
            compute_t   <= '0;
            cycle_count <= '0;
        end else begin
            state <= next_state;

            case (state)
                ST_IDLE: begin
                    compute_t <= '0;
                    if (start_cmd) begin
                        cycle_count <= '0;
                    end else if (clear_cmd) begin
                        cycle_count <= '0;
                    end
                end

                ST_LOAD: begin
                    compute_t   <= '0;
                    cycle_count <= '0;
                end

                ST_COMPUTE: begin
                    cycle_count <= cycle_count + CYCLE_W'(1);
                    if (compute_t == LAST_T[CNT_W-1:0]) begin
                        compute_t <= '0;
                    end else begin
                        compute_t <= compute_t + CNT_W'(1);
                    end
                end

                ST_CAPTURE: begin
                    compute_t <= '0;
                end

                ST_COMPLETE: begin
                    compute_t <= '0;
                    if (start_cmd || clear_cmd) begin
                        cycle_count <= '0;
                    end
                end

                default: begin
                    compute_t   <= '0;
                    cycle_count <= '0;
                end
            endcase
        end
    end

    // Moore output decoding (no combinational glitches from command inputs).
    always_comb begin
        pe_clr     = (state == ST_LOAD);
        pe_en      = (state == ST_COMPUTE);
        skew_en    = (state == ST_COMPUTE);
        capture_en = (state == ST_CAPTURE);
        busy       = (state == ST_LOAD) || (state == ST_COMPUTE) || (state == ST_CAPTURE);
        done       = (state == ST_COMPLETE);
        state_out  = state;
    end

    // Sanity check unused localparam only referenced for documentation/debug.
    /* verilator lint_off UNUSEDPARAM */
    localparam int _CHECK_ACTIVE = ACTIVE_CYC;
    /* verilator lint_on UNUSEDPARAM */

endmodule
