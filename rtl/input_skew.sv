// -----------------------------------------------------------------------------
// Module: input_skew
// Description:
//   Generates the staggered (skewed) boundary inputs and valid signals for the
//   N x N output-stationary systolic array.
//
// Schedule (for active compute cycle compute_t in [0, 3N-3]):
//   - Row i of A feeds A[i][k] when compute_t == i + k  (0 <= k < N),
//     else 0 with a_valid_out[i] = 0.
//   - Col j of B feeds B[k][j] when compute_t == j + k  (0 <= k < N),
//     else 0 with b_valid_out[j] = 0.
//
// With 1-cycle registered hops across the array, A[i][k] and B[k][j] arrive
// at PE(i, j) on the exact same cycle: T(i, j, k) = i + j + k.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module input_skew #(
    parameter int N      = 4,
    parameter int DATA_W = 8,
    parameter int CNT_W  = ((3*N - 2) <= 1) ? 1 : $clog2(3*N - 2)
) (
    input  logic                 en,
    input  logic [CNT_W-1:0]     compute_t,

    // Row-major flattened matrices A and B from matrix_buffers.
    input  logic [N*N*DATA_W-1:0] a_mat_flat,
    input  logic [N*N*DATA_W-1:0] b_mat_flat,

    // Skewed boundary streams into systolic_array.
    output logic [N*DATA_W-1:0]   a_edge_flat,
    output logic [N-1:0]          a_valid_out,
    output logic [N*DATA_W-1:0]   b_edge_flat,
    output logic [N-1:0]          b_valid_out
);

    logic [31:0] t_ext;

    always_comb begin
        t_ext       = {{(32 - CNT_W){1'b0}}, compute_t};
        a_edge_flat = '0;
        a_valid_out = '0;
        b_edge_flat = '0;
        b_valid_out = '0;

        if (en) begin
            for (int i = 0; i < N; i++) begin
                for (int k = 0; k < N; k++) begin
                    if (t_ext == (i + k)) begin
                        a_edge_flat[i*DATA_W +: DATA_W] = a_mat_flat[(i*N + k)*DATA_W +: DATA_W];
                        a_valid_out[i]                   = 1'b1;
                    end
                end
            end

            for (int j = 0; j < N; j++) begin
                for (int k = 0; k < N; k++) begin
                    if (t_ext == (j + k)) begin
                        b_edge_flat[j*DATA_W +: DATA_W] = b_mat_flat[(k*N + j)*DATA_W +: DATA_W];
                        b_valid_out[j]                   = 1'b1;
                    end
                end
            end
        end
    end

endmodule
