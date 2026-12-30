// -----------------------------------------------------------------------------
// Module: matrix_buffers
// Description:
//   Parameterized row-major storage for matrices A (INT8), B (INT8), and
//   captured output snapshot C (INT32).
//
// Indexing (row-major):
//   element(row, col) -> index = row * N + col
//
// Protection rules:
//   - Software writes to A and B are blocked while busy == 1.
//   - Byte strobe WSTRB[0] gates updates to A and B elements.
//   - Matrix C is updated atomically from systolic_array outputs ONLY when
//     capture_en == 1 (after all N*N PE accumulators have settled), so partial
//     results are never exposed.
//
// Reset: Active-low, synchronous (rst_n).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module matrix_buffers #(
    parameter int N      = 4,
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32,
    parameter int IDX_W  = ((N*N) <= 1) ? 1 : $clog2(N*N)
) (
    input  logic                  clk,
    input  logic                  rst_n,
    input  logic                  busy,

    // Write interface for A and B (gated by WSTRB[0] and !busy).
    input  logic                  a_wr_en,
    input  logic [IDX_W-1:0]      a_wr_idx,
    input  logic [DATA_W-1:0]     a_wr_data,
    input  logic                  a_wr_strb0,

    input  logic                  b_wr_en,
    input  logic [IDX_W-1:0]      b_wr_idx,
    input  logic [DATA_W-1:0]     b_wr_data,
    input  logic                  b_wr_strb0,

    // Atomic capture interface from systolic_array.
    input  logic                  capture_en,
    input  logic [N*N*ACC_W-1:0]  c_pe_flat,

    // Readback ports for AXI4-Lite slave.
    input  logic [IDX_W-1:0]      a_rd_idx,
    output logic [DATA_W-1:0]     a_rd_data,
    input  logic [IDX_W-1:0]      b_rd_idx,
    output logic [DATA_W-1:0]     b_rd_data,
    input  logic [IDX_W-1:0]      c_rd_idx,
    output logic [ACC_W-1:0]      c_rd_data,

    // Continuous flattened views for input_skew.
    output logic [N*N*DATA_W-1:0] a_mat_flat,
    output logic [N*N*DATA_W-1:0] b_mat_flat
);

    localparam int ELEMS = N * N;

    logic [DATA_W-1:0] a_mem [0:ELEMS-1];
    logic [DATA_W-1:0] b_mem [0:ELEMS-1];
    logic [ACC_W-1:0]  c_mem [0:ELEMS-1];

    // Synchronous reset, guarded writes, and atomic C snapshot capture.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int idx = 0; idx < ELEMS; idx++) begin
                a_mem[idx] <= '0;
                b_mem[idx] <= '0;
                c_mem[idx] <= '0;
            end
        end else begin
            if (a_wr_en && a_wr_strb0 && !busy) begin
                a_mem[a_wr_idx] <= a_wr_data;
            end

            if (b_wr_en && b_wr_strb0 && !busy) begin
                b_mem[b_wr_idx] <= b_wr_data;
            end

            if (capture_en) begin
                for (int idx = 0; idx < ELEMS; idx++) begin
                    c_mem[idx] <= c_pe_flat[idx*ACC_W +: ACC_W];
                end
            end
        end
    end

    // Combinational readback (safe: AXI slave registers RDATA on handshake).
    assign a_rd_data = a_mem[a_rd_idx];
    assign b_rd_data = b_mem[b_rd_idx];
    assign c_rd_data = c_mem[c_rd_idx];

    // Flattened views of A and B for input_skew.
    genvar gi;
    generate
        for (gi = 0; gi < ELEMS; gi++) begin : gen_flat
            assign a_mat_flat[gi*DATA_W +: DATA_W] = a_mem[gi];
            assign b_mat_flat[gi*DATA_W +: DATA_W] = b_mem[gi];
        end
    endgenerate

endmodule
