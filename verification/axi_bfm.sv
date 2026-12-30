// -----------------------------------------------------------------------------
// File: verification/axi_bfm.sv
// Description:
//   Reusable AXI4-Lite Bus Functional Model (BFM) tasks included by top_tb.sv.
//   Supports independent AW/W arrival delays, BREADY/RREADY back-pressure,
//   register & matrix read/write helpers, and strict protocol checking.
// -----------------------------------------------------------------------------

task automatic bfm_axi_write(
    input  logic [31:0] addr,
    input  logic [31:0] data,
    input  logic [3:0]  strb,
    input  int          aw_delay,
    input  int          w_delay,
    input  int          b_bp,
    output logic [1:0]  resp
);
    logic aw_done;
    logic w_done;
    logic [1:0] saved_bresp;

    aw_done = 1'b0;
    w_done  = 1'b0;

    fork
        begin
            repeat (aw_delay) @(negedge clk);
            @(negedge clk);
            awaddr  = addr;
            awvalid = 1'b1;
            while (!aw_done) begin
                @(posedge clk);
                if (awvalid && awready) aw_done = 1'b1;
            end
            @(negedge clk);
            awvalid = 1'b0;
        end
        begin
            repeat (w_delay) @(negedge clk);
            @(negedge clk);
            wdata  = data;
            wstrb  = strb;
            wvalid = 1'b1;
            while (!w_done) begin
                @(posedge clk);
                if (wvalid && wready) w_done = 1'b1;
            end
            @(negedge clk);
            wvalid = 1'b0;
        end
    join

    // Wait for BVALID, hold BREADY low for b_bp cycles to stress back-pressure.
    @(negedge clk);
    bready = 1'b0;
    while (!bvalid) @(posedge clk);
    saved_bresp = bresp;
    repeat (b_bp) begin
        @(posedge clk);
        if (!bvalid || bresp !== saved_bresp) begin
            $display("BFM ERROR: B channel instability at t=%0t (bvalid=%b bresp=%b exp=%b)",
                     $time, bvalid, bresp, saved_bresp);
            fail_cnt++;
        end
    end
    @(negedge clk);
    bready = 1'b1;
    @(posedge clk);
    resp = bresp;
    @(negedge clk);
    bready = 1'b0;
endtask

task automatic bfm_axi_read(
    input  logic [31:0] addr,
    input  int          ar_delay,
    input  int          r_bp,
    output logic [31:0] data,
    output logic [1:0]  resp
);
    logic [31:0] saved_rdata;
    logic [1:0]  saved_rresp;

    repeat (ar_delay) @(negedge clk);
    @(negedge clk);
    araddr  = addr;
    arvalid = 1'b1;
    rready  = 1'b0;
    do @(posedge clk); while (!(arvalid && arready));
    @(negedge clk);
    arvalid = 1'b0;

    while (!rvalid) @(posedge clk);
    saved_rdata = rdata;
    saved_rresp = rresp;
    repeat (r_bp) begin
        @(posedge clk);
        if (!rvalid || rdata !== saved_rdata || rresp !== saved_rresp) begin
            $display("BFM ERROR: R channel instability at t=%0t", $time);
            fail_cnt++;
        end
    end
    @(negedge clk);
    rready = 1'b1;
    @(posedge clk);
    data = rdata;
    resp = rresp;
    @(negedge clk);
    rready = 1'b0;
endtask

task automatic bfm_reg_write(
    input  logic [31:0] addr,
    input  logic [31:0] data,
    input  logic [3:0]  strb,
    input  int          aw_d,
    input  int          w_d,
    input  int          b_bp,
    output logic [1:0]  resp
);
    bfm_axi_write(addr, data, strb, aw_d, w_d, b_bp, resp);
endtask

task automatic bfm_reg_read(
    input  logic [31:0] addr,
    input  int          ar_d,
    input  int          r_bp,
    output logic [31:0] data,
    output logic [1:0]  resp
);
    bfm_axi_read(addr, ar_d, r_bp, data, resp);
endtask

task automatic bfm_write_matrix_a(
    input int row,
    input int col,
    input logic signed [7:0] val,
    input int aw_d,
    input int w_d,
    input int b_bp,
    output logic [1:0] resp
);
    logic [31:0] addr;
    addr = 32'h0000_0100 + 32'(4 * (row * N + col));
    bfm_axi_write(addr, {24'hA5A5A5, val}, 4'b0001, aw_d, w_d, b_bp, resp);
endtask

task automatic bfm_write_matrix_b(
    input int row,
    input int col,
    input logic signed [7:0] val,
    input int aw_d,
    input int w_d,
    input int b_bp,
    output logic [1:0] resp
);
    logic [31:0] addr;
    addr = 32'h0000_0100 + 32'(4 * N * N) + 32'(4 * (row * N + col));
    bfm_axi_write(addr, {24'h5A5A5A, val}, 4'b0001, aw_d, w_d, b_bp, resp);
endtask

task automatic bfm_read_matrix_c(
    input  int row,
    input  int col,
    input  int ar_d,
    input  int r_bp,
    output logic signed [31:0] val,
    output logic [1:0]         resp
);
    logic [31:0] addr, rd;
    addr = 32'h0000_0100 + 32'(8 * N * N) + 32'(4 * (row * N + col));
    bfm_axi_read(addr, ar_d, r_bp, rd, resp);
    val = $signed(rd);
endtask
