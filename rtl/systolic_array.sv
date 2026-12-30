// -----------------------------------------------------------------------------
// Module: systolic_array
// Description:
//   Parameterized N x N 2D output-stationary systolic array instantiating
//   N * N Processing Elements (pe.sv).
//
// Dataflow & Packing Convention (chosen for cross-tool compatibility across
// Icarus Verilog, Verilator, Yosys, and Vivado):
//   - a_in_flat[i*DATA_W +: DATA_W] -> left boundary of row i (PE(i, 0))
//   - a_valid_in[i]                 -> valid flag for row i
//   - b_in_flat[j*DATA_W +: DATA_W] -> top boundary of col j (PE(0, j))
//   - b_valid_in[j]                 -> valid flag for col j
//   - c_out_flat[(i*N+j)*ACC_W +: ACC_W] -> row-major output of PE(i, j)
//
// With 1-cycle registered hops between PEs, operands injected with row-i/col-j
// skew meet at PE(i, j) at active cycle T(i, j, k) = i + j + k.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module systolic_array #(
    parameter int N      = 4,
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32
) (
    input  logic                 clk,
    input  logic                 rst_n,
    input  logic                 clr,
    input  logic                 en,

    input  logic [N*DATA_W-1:0]  a_in_flat,
    input  logic [N-1:0]         a_valid_in,
    input  logic [N*DATA_W-1:0]  b_in_flat,
    input  logic [N-1:0]         b_valid_in,

    output logic [N*N*ACC_W-1:0] c_out_flat
);

    // Inter-PE operand and valid buses.
    // Right edge a_wire[i][N] and bottom edge b_wire[N][j] are discarded.
    logic signed [DATA_W-1:0] a_wire     [0:N-1][0:N];
    logic                     a_val_wire [0:N-1][0:N];
    logic signed [DATA_W-1:0] b_wire     [0:N][0:N-1];
    logic                     b_val_wire [0:N][0:N-1];

    genvar gi, gj;
    generate
        // Connect left-edge A inputs (row i).
        for (gi = 0; gi < N; gi++) begin : gen_a_boundary
            assign a_wire[gi][0]     = $signed(a_in_flat[gi*DATA_W +: DATA_W]);
            assign a_val_wire[gi][0] = a_valid_in[gi];
        end

        // Connect top-edge B inputs (col j).
        for (gj = 0; gj < N; gj++) begin : gen_b_boundary
            assign b_wire[0][gj]     = $signed(b_in_flat[gj*DATA_W +: DATA_W]);
            assign b_val_wire[0][gj] = b_valid_in[gj];
        end

        // Instantiate N x N PE grid.
        for (gi = 0; gi < N; gi++) begin : gen_row
            for (gj = 0; gj < N; gj++) begin : gen_col
                logic signed [ACC_W-1:0] pe_acc;

                pe #(
                    .DATA_W(DATA_W),
                    .ACC_W (ACC_W)
                ) u_pe (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .clr        (clr),
                    .en         (en),
                    .a_in       (a_wire[gi][gj]),
                    .a_valid_in (a_val_wire[gi][gj]),
                    .b_in       (b_wire[gi][gj]),
                    .b_valid_in (b_val_wire[gi][gj]),
                    .a_out      (a_wire[gi][gj+1]),
                    .a_valid_out(a_val_wire[gi][gj+1]),
                    .b_out      (b_wire[gi+1][gj]),
                    .b_valid_out(b_val_wire[gi+1][gj]),
                    .acc_out    (pe_acc)
                );

                assign c_out_flat[(gi*N + gj)*ACC_W +: ACC_W] = pe_acc;
            end
        end
    endgenerate

    // Explicitly consume discarded right/bottom edge outputs to stay lint-clean.
    /* verilator lint_off UNUSEDSIGNAL */
    logic _unused_edges;
    always_comb begin
        _unused_edges = 1'b0;
        for (int r = 0; r < N; r++) begin
            _unused_edges ^= (^a_wire[r][N]) ^ a_val_wire[r][N];
        end
        for (int c = 0; c < N; c++) begin
            _unused_edges ^= (^b_wire[N][c]) ^ b_val_wire[N][c];
        end
    end
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
