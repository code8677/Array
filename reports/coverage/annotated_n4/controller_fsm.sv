//      // verilator_coverage annotation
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
 261542     input  logic               clk,
 000002     input  logic               rst_n,
        
 001015     input  logic               start_cmd,
 000002     input  logic               clear_cmd,
        
 001015     output logic               pe_clr,
 001015     output logic               pe_en,
 001015     output logic               skew_en,
 001014     output logic               capture_en,
 005071     output logic [CNT_W-1:0]   compute_t,
        
 001015     output logic               busy,
 001014     output logic               done,
~005071     output logic [CYCLE_W-1:0] cycle_count,
 002029     output logic [2:0]         state_out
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
        
 002029     state_t state, next_state;
        
            // Next-state logic.
 261543     always_comb begin
 261543         next_state = state;
 261543         case (state)
 000272             ST_IDLE: begin
 000269                 if (start_cmd) begin
 000003                     next_state = ST_LOAD;
                        end
                    end
 001015             ST_LOAD: begin
 001015                 next_state = ST_COMPUTE;
                    end
 010142             ST_COMPUTE: begin
 009128                 if (compute_t == LAST_T[CNT_W-1:0]) begin
 001014                     next_state = ST_CAPTURE;
                        end
                    end
 001014             ST_CAPTURE: begin
 001014                 next_state = ST_COMPLETE;
                    end
 249100             ST_COMPLETE: begin
 001012                 if (start_cmd) begin
 001012                     next_state = ST_LOAD;
 248087                 end else if (clear_cmd) begin
 000001                     next_state = ST_IDLE;
                        end
                    end
%000000             default: begin
%000000                 next_state = ST_IDLE;
                    end
                endcase
            end
        
            // Sequential state and counters.
 261542     always_ff @(posedge clk) begin
 261537         if (!rst_n) begin
 000005             state       <= ST_IDLE;
 000005             compute_t   <= '0;
 000005             cycle_count <= '0;
 261537         end else begin
 261537             state <= next_state;
        
 261537             case (state)
 000268                 ST_IDLE: begin
 000268                     compute_t <= '0;
 000003                     if (start_cmd) begin
 000003                         cycle_count <= '0;
 000264                     end else if (clear_cmd) begin
 000001                         cycle_count <= '0;
                            end
                        end
        
 001015                 ST_LOAD: begin
 001015                     compute_t   <= '0;
 001015                     cycle_count <= '0;
                        end
        
 010141                 ST_COMPUTE: begin
 010141                     cycle_count <= cycle_count + CYCLE_W'(1);
 009127                     if (compute_t == LAST_T[CNT_W-1:0]) begin
 001014                         compute_t <= '0;
 009127                     end else begin
 009127                         compute_t <= compute_t + CNT_W'(1);
                            end
                        end
        
 001014                 ST_CAPTURE: begin
 001014                     compute_t <= '0;
                        end
        
 249099                 ST_COMPLETE: begin
 249099                     compute_t <= '0;
 248086                     if (start_cmd || clear_cmd) begin
 001013                         cycle_count <= '0;
                            end
                        end
        
%000000                 default: begin
%000000                     compute_t   <= '0;
%000000                     cycle_count <= '0;
                        end
                    endcase
                end
            end
        
            // Moore output decoding (no combinational glitches from command inputs).
 000001     always_comb begin
 000001         pe_clr     = (state == ST_LOAD);
 000001         pe_en      = (state == ST_COMPUTE);
 000001         skew_en    = (state == ST_COMPUTE);
 000001         capture_en = (state == ST_CAPTURE);
 000001         busy       = (state == ST_LOAD) || (state == ST_COMPUTE) || (state == ST_CAPTURE);
 000001         done       = (state == ST_COMPLETE);
 000001         state_out  = state;
            end
        
            // Sanity check unused localparam only referenced for documentation/debug.
            /* verilator lint_off UNUSEDPARAM */
            localparam int _CHECK_ACTIVE = ACTIVE_CYC;
            /* verilator lint_on UNUSEDPARAM */
        
        endmodule
        
