//      // verilator_coverage annotation
        // -----------------------------------------------------------------------------
        // Module: top
        // Description:
        //   Top-level integration wrapper for the parameterized N x N output-stationary
        //   systolic array matrix multiplication accelerator with a 32-bit AXI4-Lite
        //   slave interface.
        //
        // Integrated Submodules:
        //   - u_axi  : axi4lite_slave  (independent R/W channels, reg/mem decode)
        //   - u_fsm  : controller_fsm  (IDLE -> LOAD -> COMPUTE -> CAPTURE -> COMPLETE)
        //   - u_buf  : matrix_buffers  (row-major A/B INT8 + captured C INT32 snapshot)
        //   - u_skew : input_skew      (staggered row/col feeder, T(i,j,k) = i+j+k)
        //   - u_sa   : systolic_array  (N x N grid of pe.sv MAC units)
        //
        // Default configuration: N = 4 (supports N = 2, 4, 8, ...).
        // Reset: Active-low, synchronous (s_axi_aresetn).
        // -----------------------------------------------------------------------------
        `timescale 1ns/1ps
        
        module top #(
            parameter int N      = 4,
            parameter int DATA_W = 8,
            parameter int ACC_W  = 32,
            parameter int ADDR_W = 32,
            parameter int AXID_W = 32
        ) (
 261542     input  logic                 s_axi_aclk,
 000002     input  logic                 s_axi_aresetn,
        
            // Write Address Channel
~016179     input  logic [ADDR_W-1:0]    s_axi_awaddr,
 033388     input  logic                 s_axi_awvalid,
 033389     output logic                 s_axi_awready,
        
            // Write Data Channel
 008403     input  logic [AXID_W-1:0]    s_axi_wdata,
 000004     input  logic [AXID_W/8-1:0]  s_axi_wstrb,
 033388     input  logic                 s_axi_wvalid,
 033389     output logic                 s_axi_wready,
        
            // Write Response Channel
 000003     output logic [1:0]           s_axi_bresp,
 033388     output logic                 s_axi_bvalid,
 033388     input  logic                 s_axi_bready,
        
            // Read Address Channel
~008092     input  logic [ADDR_W-1:0]    s_axi_araddr,
 022333     input  logic                 s_axi_arvalid,
 022334     output logic                 s_axi_arready,
        
            // Read Data Channel
 004782     output logic [AXID_W-1:0]    s_axi_rdata,
 000002     output logic [1:0]           s_axi_rresp,
 022333     output logic                 s_axi_rvalid,
 022332     input  logic                 s_axi_rready
        );
        
            localparam int IDX_W = ((N*N) <= 1) ? 1 : $clog2(N*N);
            localparam int CNT_W = ((3*N - 2) <= 1) ? 1 : $clog2(3*N - 2);
        
            // Control & status signals
 001015     logic                start_cmd, clear_cmd;
 001015     logic                pe_clr, pe_en, skew_en, capture_en;
 005071     logic [CNT_W-1:0]    compute_t;
 001015     logic                busy, done;
~005071     logic [31:0]         cycle_count;
        
            // Buffer <-> AXI signals
 016180     logic                a_wr_en, a_wr_strb0;
 016179     logic [IDX_W-1:0]    a_wr_idx, a_rd_idx;
 008403     logic [DATA_W-1:0]   a_wr_data, a_rd_data;
        
 016177     logic                b_wr_en, b_wr_strb0;
 016179     logic [IDX_W-1:0]    b_wr_idx, b_rd_idx;
 008403     logic [DATA_W-1:0]   b_wr_data, b_rd_data;
        
 008092     logic [IDX_W-1:0]    c_rd_idx;
 004833     logic [ACC_W-1:0]    c_rd_data;
        
            // Datapath buses
 000278     logic [N*N*DATA_W-1:0] a_mat_flat, b_mat_flat;
 001307     logic [N*DATA_W-1:0]   a_edge_flat, b_edge_flat;
 001015     logic [N-1:0]          a_valid_edge, b_valid_edge;
            logic [N*N*ACC_W-1:0]  c_pe_flat;
        
            /* verilator lint_off UNUSEDSIGNAL */
 002029     logic [2:0] fsm_state_dbg;
            /* verilator lint_on UNUSEDSIGNAL */
        
            axi4lite_slave #(
                .N     (N),
                .DATA_W(DATA_W),
                .ACC_W (ACC_W),
                .ADDR_W(ADDR_W),
                .AXID_W(AXID_W),
                .IDX_W (IDX_W)
            ) u_axi (
                .s_axi_aclk   (s_axi_aclk),
                .s_axi_aresetn(s_axi_aresetn),
                .s_axi_awaddr (s_axi_awaddr),
                .s_axi_awvalid(s_axi_awvalid),
                .s_axi_awready(s_axi_awready),
                .s_axi_wdata  (s_axi_wdata),
                .s_axi_wstrb  (s_axi_wstrb),
                .s_axi_wvalid (s_axi_wvalid),
                .s_axi_wready (s_axi_wready),
                .s_axi_bresp  (s_axi_bresp),
                .s_axi_bvalid (s_axi_bvalid),
                .s_axi_bready (s_axi_bready),
                .s_axi_araddr (s_axi_araddr),
                .s_axi_arvalid(s_axi_arvalid),
                .s_axi_arready(s_axi_arready),
                .s_axi_rdata  (s_axi_rdata),
                .s_axi_rresp  (s_axi_rresp),
                .s_axi_rvalid (s_axi_rvalid),
                .s_axi_rready (s_axi_rready),
                .start_cmd    (start_cmd),
                .clear_cmd    (clear_cmd),
                .busy         (busy),
                .done         (done),
                .cycle_count  (cycle_count),
                .a_wr_en      (a_wr_en),
                .a_wr_idx     (a_wr_idx),
                .a_wr_data    (a_wr_data),
                .a_wr_strb0   (a_wr_strb0),
                .b_wr_en      (b_wr_en),
                .b_wr_idx     (b_wr_idx),
                .b_wr_data    (b_wr_data),
                .b_wr_strb0   (b_wr_strb0),
                .a_rd_idx     (a_rd_idx),
                .a_rd_data    (a_rd_data),
                .b_rd_idx     (b_rd_idx),
                .b_rd_data    (b_rd_data),
                .c_rd_idx     (c_rd_idx),
                .c_rd_data    (c_rd_data)
            );
        
            controller_fsm #(
                .N      (N),
                .CYCLE_W(32),
                .CNT_W  (CNT_W)
            ) u_fsm (
                .clk        (s_axi_aclk),
                .rst_n      (s_axi_aresetn),
                .start_cmd  (start_cmd),
                .clear_cmd  (clear_cmd),
                .pe_clr     (pe_clr),
                .pe_en      (pe_en),
                .skew_en    (skew_en),
                .capture_en (capture_en),
                .compute_t  (compute_t),
                .busy       (busy),
                .done       (done),
                .cycle_count(cycle_count),
                .state_out  (fsm_state_dbg)
            );
        
            matrix_buffers #(
                .N     (N),
                .DATA_W(DATA_W),
                .ACC_W (ACC_W),
                .IDX_W (IDX_W)
            ) u_buf (
                .clk       (s_axi_aclk),
                .rst_n     (s_axi_aresetn),
                .busy      (busy),
                .a_wr_en   (a_wr_en),
                .a_wr_idx  (a_wr_idx),
                .a_wr_data (a_wr_data),
                .a_wr_strb0(a_wr_strb0),
                .b_wr_en   (b_wr_en),
                .b_wr_idx  (b_wr_idx),
                .b_wr_data (b_wr_data),
                .b_wr_strb0(b_wr_strb0),
                .capture_en(capture_en),
                .c_pe_flat (c_pe_flat),
                .a_rd_idx  (a_rd_idx),
                .a_rd_data (a_rd_data),
                .b_rd_idx  (b_rd_idx),
                .b_rd_data (b_rd_data),
                .c_rd_idx  (c_rd_idx),
                .c_rd_data (c_rd_data),
                .a_mat_flat(a_mat_flat),
                .b_mat_flat(b_mat_flat)
            );
        
            input_skew #(
                .N     (N),
                .DATA_W(DATA_W),
                .CNT_W (CNT_W)
            ) u_skew (
                .en         (skew_en),
                .compute_t  (compute_t),
                .a_mat_flat (a_mat_flat),
                .b_mat_flat (b_mat_flat),
                .a_edge_flat(a_edge_flat),
                .a_valid_out(a_valid_edge),
                .b_edge_flat(b_edge_flat),
                .b_valid_out(b_valid_edge)
            );
        
            systolic_array #(
                .N     (N),
                .DATA_W(DATA_W),
                .ACC_W (ACC_W)
            ) u_sa (
                .clk       (s_axi_aclk),
                .rst_n     (s_axi_aresetn),
                .clr       (pe_clr),
                .en        (pe_en),
                .a_in_flat (a_edge_flat),
                .a_valid_in(a_valid_edge),
                .b_in_flat (b_edge_flat),
                .b_valid_in(b_valid_edge),
                .c_out_flat(c_pe_flat)
            );
        
        endmodule
        
