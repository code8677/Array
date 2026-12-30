// Formal verification harness for pe.sv (Yosys/SymbiYosys)
`timescale 1ns/1ps

module pe_formal;
    (* gclk *) logic clk;
    logic                     rst_n;
    logic                     clr;
    logic                     en;
    logic signed [7:0]        a_in, b_in;
    logic                     a_valid_in, b_valid_in;
    logic signed [7:0]        a_out, b_out;
    logic                     a_valid_out, b_valid_out;
    logic signed [31:0]       acc_out;

    pe #(.DATA_W(8), .ACC_W(32)) dut (
        .clk(clk), .rst_n(rst_n), .clr(clr), .en(en),
        .a_in(a_in), .a_valid_in(a_valid_in),
        .b_in(b_in), .b_valid_in(b_valid_in),
        .a_out(a_out), .a_valid_out(a_valid_out),
        .b_out(b_out), .b_valid_out(b_valid_out),
        .acc_out(acc_out)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (!f_past_valid) assume(!rst_n);
    end

    // Reference 16-bit signed multiply & 32-bit sign-extension for all 65,536 input pairs.
    wire signed [15:0] ref_prod = $signed(a_in) * $signed(b_in);
    wire signed [31:0] ref_ext  = {{16{ref_prod[15]}}, ref_prod};

    always @(posedge clk) begin
        if (f_past_valid) begin
            if (!$past(rst_n) || $past(clr)) begin
                assert(acc_out == 32'sd0);
                assert(a_out == 8'sd0);
                assert(b_out == 8'sd0);
                assert(a_valid_out == 1'b0);
                assert(b_valid_out == 1'b0);
            end else if ($past(en)) begin
                // Exact 1-cycle forwarding hop.
                assert(a_out == $past(a_in));
                assert(b_out == $past(b_in));
                assert(a_valid_out == $past(a_valid_in));
                assert(b_valid_out == $past(b_valid_in));

                if ($past(a_valid_in) && $past(b_valid_in)) begin
                    // Exact signed MAC with modulo-2^32 wraparound.
                    assert(acc_out == ($past(acc_out) + $past(ref_ext)));
                end else begin
                    // Zero-padding / invalid operands must never modify accumulator.
                    assert(acc_out == $past(acc_out));
                end
            end else begin
                // en == 0 holds all registers.
                assert(acc_out == $past(acc_out));
                assert(a_out == $past(a_out));
                assert(b_out == $past(b_out));
                assert(a_valid_out == $past(a_valid_out));
                assert(b_valid_out == $past(b_valid_out));
            end

            // Reachability cover points.
            cover($past(rst_n && !clr && en && a_valid_in && b_valid_in && a_in == -8'sd128 && b_in == -8'sd128) && acc_out == 32'sd16384);
            cover($past(rst_n && !clr && en && a_valid_in && b_valid_in && a_in == -8'sd128 && b_in == 8'sd127) && acc_out == -32'sd16256);
        end
    end
endmodule
