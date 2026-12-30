// -----------------------------------------------------------------------------
// Module: axi4lite_slave
// Description:
//   32-bit AXI4-Lite slave interface with parameterized register/memory map,
//   independent read and write channels, independent AW/W buffering, byte-strobe
//   (WSTRB) handling, response stability under back-pressure, and zero
//   combinational VALID->READY loops.
//
// Parameterized Memory Map:
//   0x000          : CTRL        (W1P: [0]=START, [1]=CLEAR; reads 0)
//   0x004          : STATUS      (RO:  [0]=BUSY,  [1]=DONE)
//   0x008          : CYCLE_COUNT (RO:  active COMPUTE cycles = 3N-2)
//   0x00C          : CONFIG      (RO:  matrix dimension N)
//   0x100 .. A_END : Matrix A    (N*N words, low byte INT8, R/W when idle)
//   B_BASE.. B_END : Matrix B    (N*N words, low byte INT8, R/W when idle)
//   C_BASE.. C_END : Matrix C    (N*N words, INT32, RO when DONE==1)
//     A_BASE = 0x100, B_BASE = 0x100 + 4*N*N, C_BASE = 0x100 + 8*N*N
//
// Response Codes:
//   OKAY   (2'b00) : valid aligned access obeying permissions
//   SLVERR (2'b10) : valid address with prohibited operation
//   DECERR (2'b11) : unmapped or misaligned address (addr[1:0] != 2'b00)
//
// Reset: Active-low, synchronous (s_axi_aresetn).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module axi4lite_slave #(
    parameter int N      = 4,
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32,
    parameter int ADDR_W = 32,
    parameter int AXID_W = 32,
    parameter int IDX_W  = ((N*N) <= 1) ? 1 : $clog2(N*N)
) (
    input  logic                 s_axi_aclk,
    input  logic                 s_axi_aresetn,

    // Write Address Channel
    input  logic [ADDR_W-1:0]    s_axi_awaddr,
    input  logic                 s_axi_awvalid,
    output logic                 s_axi_awready,

    // Write Data Channel
    input  logic [AXID_W-1:0]    s_axi_wdata,
    input  logic [AXID_W/8-1:0]  s_axi_wstrb,
    input  logic                 s_axi_wvalid,
    output logic                 s_axi_wready,

    // Write Response Channel
    output logic [1:0]           s_axi_bresp,
    output logic                 s_axi_bvalid,
    input  logic                 s_axi_bready,

    // Read Address Channel
    input  logic [ADDR_W-1:0]    s_axi_araddr,
    input  logic                 s_axi_arvalid,
    output logic                 s_axi_arready,

    // Read Data Channel
    output logic [AXID_W-1:0]    s_axi_rdata,
    output logic [1:0]           s_axi_rresp,
    output logic                 s_axi_rvalid,
    input  logic                 s_axi_rready,

    // Controller FSM interface
    output logic                 start_cmd,
    output logic                 clear_cmd,
    input  logic                 busy,
    input  logic                 done,
    input  logic [31:0]          cycle_count,

    // Matrix buffer interface
    output logic                 a_wr_en,
    output logic [IDX_W-1:0]     a_wr_idx,
    output logic [DATA_W-1:0]    a_wr_data,
    output logic                 a_wr_strb0,

    output logic                 b_wr_en,
    output logic [IDX_W-1:0]     b_wr_idx,
    output logic [DATA_W-1:0]    b_wr_data,
    output logic                 b_wr_strb0,

    output logic [IDX_W-1:0]     a_rd_idx,
    input  logic [DATA_W-1:0]    a_rd_data,
    output logic [IDX_W-1:0]     b_rd_idx,
    input  logic [DATA_W-1:0]    b_rd_data,
    output logic [IDX_W-1:0]     c_rd_idx,
    input  logic [ACC_W-1:0]     c_rd_data
);

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;
    localparam logic [1:0] RESP_DECERR = 2'b11;

    localparam logic [ADDR_W-1:0] ADDR_CTRL        = 32'h0000_0000;
    localparam logic [ADDR_W-1:0] ADDR_STATUS      = 32'h0000_0004;
    localparam logic [ADDR_W-1:0] ADDR_CYCLE_COUNT = 32'h0000_0008;
    localparam logic [ADDR_W-1:0] ADDR_CONFIG      = 32'h0000_000C;

    localparam int MAT_BYTES = 4 * N * N;
    localparam logic [ADDR_W-1:0] A_BASE = 32'h0000_0100;
    localparam logic [ADDR_W-1:0] A_END  = A_BASE + MAT_BYTES - 4;
    localparam logic [ADDR_W-1:0] B_BASE = A_BASE + MAT_BYTES;
    localparam logic [ADDR_W-1:0] B_END  = B_BASE + MAT_BYTES - 4;
    localparam logic [ADDR_W-1:0] C_BASE = A_BASE + 2 * MAT_BYTES;
    localparam logic [ADDR_W-1:0] C_END  = C_BASE + MAT_BYTES - 4;

    // -------------------------------------------------------------------------
    // Write Channel (independent AW and W capture, registered READY/BVALID)
    // -------------------------------------------------------------------------
    logic                 aw_seen;
    logic [ADDR_W-1:0]    aw_addr_reg;
    logic                 w_seen;
    logic [AXID_W-1:0]    w_data_reg;
    logic [AXID_W/8-1:0]  w_strb_reg;
    logic                 bvalid_r;
    logic [1:0]           bresp_r;

    // Ready depends strictly on registered state: no combinational loop and
    // no duplicate accepts while a write response is pending.
    assign s_axi_awready = !aw_seen && !bvalid_r;
    assign s_axi_wready  = !w_seen  && !bvalid_r;
    assign s_axi_bvalid  = bvalid_r;
    assign s_axi_bresp   = bresp_r;

    logic                 wr_fire;
    logic [1:0]           wr_resp_comb;
    logic [ADDR_W-1:0]    a_wr_off, b_wr_off;

    assign wr_fire   = aw_seen && w_seen && !bvalid_r;
    assign a_wr_off  = (aw_addr_reg - A_BASE) >> 2;
    assign b_wr_off  = (aw_addr_reg - B_BASE) >> 2;
    assign a_wr_idx  = a_wr_off[IDX_W-1:0];
    assign b_wr_idx  = b_wr_off[IDX_W-1:0];
    assign a_wr_data = w_data_reg[DATA_W-1:0];
    assign b_wr_data = w_data_reg[DATA_W-1:0];
    assign a_wr_strb0 = w_strb_reg[0];
    assign b_wr_strb0 = w_strb_reg[0];

    always_comb begin
        start_cmd    = 1'b0;
        clear_cmd    = 1'b0;
        a_wr_en      = 1'b0;
        b_wr_en      = 1'b0;
        wr_resp_comb = RESP_DECERR;

        if (wr_fire) begin
            if (aw_addr_reg[1:0] != 2'b00) begin
                wr_resp_comb = RESP_DECERR;
            end else if (aw_addr_reg == ADDR_CTRL) begin
                if (!w_strb_reg[0]) begin
                    // Byte 0 masked off: no command bit targeted.
                    wr_resp_comb = RESP_OKAY;
                end else if (w_data_reg[0] && w_data_reg[1]) begin
                    // START and CLEAR are mutually exclusive.
                    wr_resp_comb = RESP_SLVERR;
                end else if (w_data_reg[0]) begin
                    if (busy) begin
                        wr_resp_comb = RESP_SLVERR;
                    end else begin
                        start_cmd    = 1'b1;
                        wr_resp_comb = RESP_OKAY;
                    end
                end else if (w_data_reg[1]) begin
                    if (busy) begin
                        wr_resp_comb = RESP_SLVERR;
                    end else begin
                        clear_cmd    = 1'b1;
                        wr_resp_comb = RESP_OKAY;
                    end
                end else begin
                    wr_resp_comb = RESP_OKAY;
                end
            end else if ((aw_addr_reg == ADDR_STATUS) ||
                         (aw_addr_reg == ADDR_CYCLE_COUNT) ||
                         (aw_addr_reg == ADDR_CONFIG)) begin
                // Read-only control registers.
                wr_resp_comb = RESP_SLVERR;
            end else if ((aw_addr_reg >= A_BASE) && (aw_addr_reg <= A_END)) begin
                if (busy) begin
                    wr_resp_comb = RESP_SLVERR;
                end else begin
                    a_wr_en      = 1'b1;
                    wr_resp_comb = RESP_OKAY;
                end
            end else if ((aw_addr_reg >= B_BASE) && (aw_addr_reg <= B_END)) begin
                if (busy) begin
                    wr_resp_comb = RESP_SLVERR;
                end else begin
                    b_wr_en      = 1'b1;
                    wr_resp_comb = RESP_OKAY;
                end
            end else if ((aw_addr_reg >= C_BASE) && (aw_addr_reg <= C_END)) begin
                // Matrix C is read-only.
                wr_resp_comb = RESP_SLVERR;
            end else begin
                wr_resp_comb = RESP_DECERR;
            end
        end
    end

    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            aw_seen     <= 1'b0;
            aw_addr_reg <= '0;
            w_seen      <= 1'b0;
            w_data_reg  <= '0;
            w_strb_reg  <= '0;
            bvalid_r    <= 1'b0;
            bresp_r     <= RESP_OKAY;
        end else begin
            // Capture AW independently when handshake occurs.
            if (s_axi_awvalid && s_axi_awready) begin
                aw_seen     <= 1'b1;
                aw_addr_reg <= s_axi_awaddr;
            end

            // Capture W independently when handshake occurs.
            if (s_axi_wvalid && s_axi_wready) begin
                w_seen     <= 1'b1;
                w_data_reg <= s_axi_wdata;
                w_strb_reg <= s_axi_wstrb;
            end

            // Commit write once both AW and W are latched.
            if (wr_fire) begin
                bvalid_r <= 1'b1;
                bresp_r  <= wr_resp_comb;
                aw_seen  <= 1'b0;
                w_seen   <= 1'b0;
            end else if (bvalid_r && s_axi_bready) begin
                bvalid_r <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Read Channel (fully independent of write channel, registered ARREADY/R)
    // -------------------------------------------------------------------------
    logic                 rvalid_r;
    logic [AXID_W-1:0]    rdata_r;
    logic [1:0]           rresp_r;

    assign s_axi_arready = !rvalid_r;
    assign s_axi_rvalid  = rvalid_r;
    assign s_axi_rdata   = rdata_r;
    assign s_axi_rresp   = rresp_r;

    logic [ADDR_W-1:0] a_rd_off, b_rd_off, c_rd_off;
    logic [AXID_W-1:0] rd_data_comb;
    logic [1:0]        rd_resp_comb;

    assign a_rd_off = (s_axi_araddr - A_BASE) >> 2;
    assign b_rd_off = (s_axi_araddr - B_BASE) >> 2;
    assign c_rd_off = (s_axi_araddr - C_BASE) >> 2;
    assign a_rd_idx = a_rd_off[IDX_W-1:0];
    assign b_rd_idx = b_rd_off[IDX_W-1:0];
    assign c_rd_idx = c_rd_off[IDX_W-1:0];

    always_comb begin
        rd_data_comb = '0;
        rd_resp_comb = RESP_DECERR;

        if (s_axi_araddr[1:0] != 2'b00) begin
            rd_resp_comb = RESP_DECERR;
            rd_data_comb = '0;
        end else if (s_axi_araddr == ADDR_CTRL) begin
            rd_resp_comb = RESP_OKAY;
            rd_data_comb = '0;
        end else if (s_axi_araddr == ADDR_STATUS) begin
            rd_resp_comb = RESP_OKAY;
            rd_data_comb = {30'd0, done, busy};
        end else if (s_axi_araddr == ADDR_CYCLE_COUNT) begin
            rd_resp_comb = RESP_OKAY;
            rd_data_comb = cycle_count;
        end else if (s_axi_araddr == ADDR_CONFIG) begin
            rd_resp_comb = RESP_OKAY;
            rd_data_comb = N[AXID_W-1:0];
        end else if ((s_axi_araddr >= A_BASE) && (s_axi_araddr <= A_END)) begin
            if (busy) begin
                rd_resp_comb = RESP_SLVERR;
                rd_data_comb = '0;
            end else begin
                rd_resp_comb = RESP_OKAY;
                rd_data_comb = {{(AXID_W - DATA_W){1'b0}}, a_rd_data};
            end
        end else if ((s_axi_araddr >= B_BASE) && (s_axi_araddr <= B_END)) begin
            if (busy) begin
                rd_resp_comb = RESP_SLVERR;
                rd_data_comb = '0;
            end else begin
                rd_resp_comb = RESP_OKAY;
                rd_data_comb = {{(AXID_W - DATA_W){1'b0}}, b_rd_data};
            end
        end else if ((s_axi_araddr >= C_BASE) && (s_axi_araddr <= C_END)) begin
            if (busy || !done) begin
                rd_resp_comb = RESP_SLVERR;
                rd_data_comb = '0;
            end else begin
                rd_resp_comb = RESP_OKAY;
                rd_data_comb = c_rd_data;
            end
        end else begin
            rd_resp_comb = RESP_DECERR;
            rd_data_comb = '0;
        end
    end

    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            rvalid_r <= 1'b0;
            rdata_r  <= '0;
            rresp_r  <= RESP_OKAY;
        end else begin
            if (s_axi_arvalid && s_axi_arready) begin
                rvalid_r <= 1'b1;
                rdata_r  <= rd_data_comb;
                rresp_r  <= rd_resp_comb;
            end else if (rvalid_r && s_axi_rready) begin
                rvalid_r <= 1'b0;
            end
        end
    end

    // Explicitly tie off unused upper WDATA/WSTRB and offset bits to stay lint-clean.
    /* verilator lint_off UNUSEDSIGNAL */
    logic _unused_w;
    assign _unused_w = ^{
        w_data_reg[AXID_W-1:DATA_W],
        w_strb_reg[AXID_W/8-1:1],
        a_wr_off[ADDR_W-1:IDX_W],
        b_wr_off[ADDR_W-1:IDX_W],
        a_rd_off[ADDR_W-1:IDX_W],
        b_rd_off[ADDR_W-1:IDX_W],
        c_rd_off[ADDR_W-1:IDX_W]
    };
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
