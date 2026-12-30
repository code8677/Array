// -----------------------------------------------------------------------------
// Module: pe
// Description:
//   Output-stationary Processing Element (PE) for signed INT8 x INT8 -> INT32
//   matrix multiplication. Accumulator stays local; A propagates horizontally
//   (left -> right) and B propagates vertically (top -> bottom) through 1-cycle
//   registered hops.
//
// Arithmetic:
//   - Inputs A, B: signed INT8 (two's complement, [-128, +127])
//   - Product:     signed 16-bit ([-16256, +16384], lossless)
//   - Extension:   explicit sign-extension from 16-bit to 32-bit
//   - Accumulator: signed 32-bit with two's-complement modulo 2^32 wraparound
//
// Reset: Active-low, synchronous (rst_n).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module pe #(
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     clr,
    input  logic                     en,

    input  logic signed [DATA_W-1:0] a_in,
    input  logic                     a_valid_in,
    input  logic signed [DATA_W-1:0] b_in,
    input  logic                     b_valid_in,

    output logic signed [DATA_W-1:0] a_out,
    output logic                     a_valid_out,
    output logic signed [DATA_W-1:0] b_out,
    output logic                     b_valid_out,

    output logic signed [ACC_W-1:0]  acc_out
);

    localparam int PROD_W = 2 * DATA_W;

    logic signed [PROD_W-1:0] prod;
    logic signed [ACC_W-1:0]  prod_ext;

    // Explicit signed multiply and sign-extension to accumulator width.
    always_comb begin
        prod     = $signed(a_in) * $signed(b_in);
        prod_ext = {{(ACC_W - PROD_W){prod[PROD_W-1]}}, prod};
    end

    // On each rising edge during active compute (en=1):
    //   1. Accumulate ONLY when both arriving operands are valid.
    //   2. Forward operands + valid flags to neighboring PEs (1-cycle hop).
    always_ff @(posedge clk) begin
        if (!rst_n || clr) begin
            acc_out     <= '0;
            a_out       <= '0;
            a_valid_out <= 1'b0;
            b_out       <= '0;
            b_valid_out <= 1'b0;
        end else if (en) begin
            if (a_valid_in && b_valid_in) begin
                acc_out <= $signed(acc_out) + $signed(prod_ext);
            end
            a_out       <= a_in;
            a_valid_out <= a_valid_in;
            b_out       <= b_in;
            b_valid_out <= b_valid_in;
        end
    end

endmodule
