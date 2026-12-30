// Compact single-run N=4 waveform capture testbench for GTKWave & VCD inspection.
`timescale 1ns/1ps

module waveform_demo_tb;
    localparam int N = 4;
    logic        clk, rst_n;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wvalid, wready, bvalid, bready;
    logic [1:0]  bresp, rresp;
    logic        arvalid, arready, rvalid, rready;

    top #(.N(N)) dut (
        .s_axi_aclk(clk), .s_axi_aresetn(rst_n),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic axi_wr(input [31:0] a, input [31:0] d, input [3:0] s);
        @(negedge clk);
        awaddr = a; awvalid = 1'b1; wdata = d; wstrb = s; wvalid = 1'b1; bready = 1'b1;
        @(posedge clk);
        while (!(awvalid && awready && wvalid && wready)) @(posedge clk);
        @(negedge clk); awvalid = 1'b0; wvalid = 1'b0;
        while (!bvalid) @(posedge clk);
        @(posedge clk);
        @(negedge clk); bready = 1'b0;
    endtask

    task automatic axi_rd(input [31:0] a, output [31:0] d);
        @(negedge clk);
        araddr = a; arvalid = 1'b1; rready = 1'b1;
        do @(posedge clk); while (!(arvalid && arready));
        @(negedge clk); arvalid = 1'b0;
        while (!rvalid) @(posedge clk);
        d = rdata;
        @(negedge clk); rready = 1'b0;
    endtask

    logic [31:0] rd;
    initial begin
        $dumpfile("reports/simulation/demo_n4.vcd");
        $dumpvars(0, waveform_demo_tb);

        rst_n = 1'b0; awaddr = '0; awvalid = 1'b0; wdata = '0; wstrb = '0; wvalid = 1'b0;
        bready = 1'b0; araddr = '0; arvalid = 1'b0; rready = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;

        // Load small signed 4x4 matrices A and B.
        for (int i = 0; i < 4; i++) begin
            for (int j = 0; j < 4; j++) begin
                axi_wr(32'h100 + 32'(4*(i*4+j)), {24'd0, 8'($signed(i*2 - j + 1))}, 4'b0001);
                axi_wr(32'h140 + 32'(4*(i*4+j)), {24'd0, 8'($signed((i == j) ? 2 : -1))}, 4'b0001);
            end
        end
        // Start accelerator and wait for DONE.
        axi_wr(32'h000, 32'h1, 4'b0001);
        while (!dut.done) @(posedge clk);
        repeat (2) @(posedge clk);
        axi_rd(32'h008, rd);
        $display("DEMO CYCLE_COUNT=%0d", rd);
        for (int i = 0; i < 16; i++) begin
            axi_rd(32'h180 + 32'(4*i), rd);
        end
        repeat (2) @(posedge clk);
        $finish;
    end
endmodule
