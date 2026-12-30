//      // verilator_coverage annotation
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
 022332     input  logic                 s_axi_rready,
        
            // Controller FSM interface
 001015     output logic                 start_cmd,
 000002     output logic                 clear_cmd,
 001015     input  logic                 busy,
 001014     input  logic                 done,
~005071     input  logic [31:0]          cycle_count,
        
            // Matrix buffer interface
 016180     output logic                 a_wr_en,
 016179     output logic [IDX_W-1:0]     a_wr_idx,
 008403     output logic [DATA_W-1:0]    a_wr_data,
 000004     output logic                 a_wr_strb0,
        
 016177     output logic                 b_wr_en,
 016179     output logic [IDX_W-1:0]     b_wr_idx,
 008403     output logic [DATA_W-1:0]    b_wr_data,
 000004     output logic                 b_wr_strb0,
        
 008092     output logic [IDX_W-1:0]     a_rd_idx,
 004838     input  logic [DATA_W-1:0]    a_rd_data,
 008092     output logic [IDX_W-1:0]     b_rd_idx,
 004845     input  logic [DATA_W-1:0]    b_rd_data,
 008092     output logic [IDX_W-1:0]     c_rd_idx,
 004833     input  logic [ACC_W-1:0]     c_rd_data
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
 033388     logic                 aw_seen;
~016179     logic [ADDR_W-1:0]    aw_addr_reg;
 033388     logic                 w_seen;
 008403     logic [AXID_W-1:0]    w_data_reg;
 000004     logic [AXID_W/8-1:0]  w_strb_reg;
 033388     logic                 bvalid_r;
 000003     logic [1:0]           bresp_r;
        
            // Ready depends strictly on registered state: no combinational loop and
            // no duplicate accepts while a write response is pending.
            assign s_axi_awready = !aw_seen && !bvalid_r;
            assign s_axi_wready  = !w_seen  && !bvalid_r;
            assign s_axi_bvalid  = bvalid_r;
            assign s_axi_bresp   = bresp_r;
        
 033388     logic                 wr_fire;
 033386     logic [1:0]           wr_resp_comb;
~016179     logic [ADDR_W-1:0]    a_wr_off, b_wr_off;
        
            assign wr_fire   = aw_seen && w_seen && !bvalid_r;
            assign a_wr_off  = (aw_addr_reg - A_BASE) >> 2;
            assign b_wr_off  = (aw_addr_reg - B_BASE) >> 2;
            assign a_wr_idx  = a_wr_off[IDX_W-1:0];
            assign b_wr_idx  = b_wr_off[IDX_W-1:0];
            assign a_wr_data = w_data_reg[DATA_W-1:0];
            assign b_wr_data = w_data_reg[DATA_W-1:0];
            assign a_wr_strb0 = w_strb_reg[0];
            assign b_wr_strb0 = w_strb_reg[0];
        
 261543     always_comb begin
 261543         start_cmd    = 1'b0;
 261543         clear_cmd    = 1'b0;
 261543         a_wr_en      = 1'b0;
 261543         b_wr_en      = 1'b0;
 261543         wr_resp_comb = RESP_DECERR;
        
 228155         if (wr_fire) begin
 000001             if (aw_addr_reg[1:0] != 2'b00) begin
 000001                 wr_resp_comb = RESP_DECERR;
 001022             end else if (aw_addr_reg == ADDR_CTRL) begin
 000001                 if (!w_strb_reg[0]) begin
                            // Byte 0 masked off: no command bit targeted.
 000001                     wr_resp_comb = RESP_OKAY;
 000001                 end else if (w_data_reg[0] && w_data_reg[1]) begin
                            // START and CLEAR are mutually exclusive.
 000001                     wr_resp_comb = RESP_SLVERR;
 001016                 end else if (w_data_reg[0]) begin
 001015                     if (busy) begin
 000001                         wr_resp_comb = RESP_SLVERR;
 001015                     end else begin
 001015                         start_cmd    = 1'b1;
 001015                         wr_resp_comb = RESP_OKAY;
                            end
 000003                 end else if (w_data_reg[1]) begin
 000002                     if (busy) begin
 000001                         wr_resp_comb = RESP_SLVERR;
 000002                     end else begin
 000002                         clear_cmd    = 1'b1;
 000002                         wr_resp_comb = RESP_OKAY;
                            end
 000001                 end else begin
 000001                     wr_resp_comb = RESP_OKAY;
                        end
 000003             end else if ((aw_addr_reg == ADDR_STATUS) ||
                                 (aw_addr_reg == ADDR_CYCLE_COUNT) ||
 000003                          (aw_addr_reg == ADDR_CONFIG)) begin
                        // Read-only control registers.
 000003                 wr_resp_comb = RESP_SLVERR;
 016181             end else if ((aw_addr_reg >= A_BASE) && (aw_addr_reg <= A_END)) begin
 016180                 if (busy) begin
 000001                     wr_resp_comb = RESP_SLVERR;
 016180                 end else begin
 016180                     a_wr_en      = 1'b1;
 016180                     wr_resp_comb = RESP_OKAY;
                        end
 016178             end else if ((aw_addr_reg >= B_BASE) && (aw_addr_reg <= B_END)) begin
 016177                 if (busy) begin
 000001                     wr_resp_comb = RESP_SLVERR;
 016177                 end else begin
 016177                     b_wr_en      = 1'b1;
 016177                     wr_resp_comb = RESP_OKAY;
                        end
 000002             end else if ((aw_addr_reg >= C_BASE) && (aw_addr_reg <= C_END)) begin
                        // Matrix C is read-only.
 000001                 wr_resp_comb = RESP_SLVERR;
 000002             end else begin
 000002                 wr_resp_comb = RESP_DECERR;
                    end
                end
            end
        
 261542     always_ff @(posedge s_axi_aclk) begin
 261537         if (!s_axi_aresetn) begin
 000005             aw_seen     <= 1'b0;
 000005             aw_addr_reg <= '0;
 000005             w_seen      <= 1'b0;
 000005             w_data_reg  <= '0;
 000005             w_strb_reg  <= '0;
 000005             bvalid_r    <= 1'b0;
 000005             bresp_r     <= RESP_OKAY;
 261537         end else begin
                    // Capture AW independently when handshake occurs.
 228149             if (s_axi_awvalid && s_axi_awready) begin
 033388                 aw_seen     <= 1'b1;
 033388                 aw_addr_reg <= s_axi_awaddr;
                    end
        
                    // Capture W independently when handshake occurs.
 228149             if (s_axi_wvalid && s_axi_wready) begin
 033388                 w_seen     <= 1'b1;
 033388                 w_data_reg <= s_axi_wdata;
 033388                 w_strb_reg <= s_axi_wstrb;
                    end
        
                    // Commit write once both AW and W are latched.
 033388             if (wr_fire) begin
 033388                 bvalid_r <= 1'b1;
 033388                 bresp_r  <= wr_resp_comb;
 033388                 aw_seen  <= 1'b0;
 033388                 w_seen   <= 1'b0;
 194761             end else if (bvalid_r && s_axi_bready) begin
 033388                 bvalid_r <= 1'b0;
                    end
                end
            end
        
            // -------------------------------------------------------------------------
            // Read Channel (fully independent of write channel, registered ARREADY/R)
            // -------------------------------------------------------------------------
 022333     logic                 rvalid_r;
 004782     logic [AXID_W-1:0]    rdata_r;
 000002     logic [1:0]           rresp_r;
        
            assign s_axi_arready = !rvalid_r;
            assign s_axi_rvalid  = rvalid_r;
            assign s_axi_rdata   = rdata_r;
            assign s_axi_rresp   = rresp_r;
        
~008092     logic [ADDR_W-1:0] a_rd_off, b_rd_off, c_rd_off;
 005073     logic [AXID_W-1:0] rd_data_comb;
 001013     logic [1:0]        rd_resp_comb;
        
            assign a_rd_off = (s_axi_araddr - A_BASE) >> 2;
            assign b_rd_off = (s_axi_araddr - B_BASE) >> 2;
            assign c_rd_off = (s_axi_araddr - C_BASE) >> 2;
            assign a_rd_idx = a_rd_off[IDX_W-1:0];
            assign b_rd_idx = b_rd_off[IDX_W-1:0];
            assign c_rd_idx = c_rd_off[IDX_W-1:0];
        
 279757     always_comb begin
 279757         rd_data_comb = '0;
 279757         rd_resp_comb = RESP_DECERR;
        
 000004         if (s_axi_araddr[1:0] != 2'b00) begin
 000004             rd_resp_comb = RESP_DECERR;
 000004             rd_data_comb = '0;
 000012         end else if (s_axi_araddr == ADDR_CTRL) begin
 000012             rd_resp_comb = RESP_OKAY;
 000012             rd_data_comb = '0;
 016335         end else if (s_axi_araddr == ADDR_STATUS) begin
 016335             rd_resp_comb = RESP_OKAY;
 016335             rd_data_comb = {30'd0, done, busy};
 004019         end else if (s_axi_araddr == ADDR_CYCLE_COUNT) begin
 004019             rd_resp_comb = RESP_OKAY;
 004019             rd_data_comb = cycle_count;
 000195         end else if (s_axi_araddr == ADDR_CONFIG) begin
 000195             rd_resp_comb = RESP_OKAY;
 000195             rd_data_comb = N[AXID_W-1:0];
 000009         end else if ((s_axi_araddr >= A_BASE) && (s_axi_araddr <= A_END)) begin
 000006             if (busy) begin
 000003                 rd_resp_comb = RESP_SLVERR;
 000003                 rd_data_comb = '0;
 000006             end else begin
 000006                 rd_resp_comb = RESP_OKAY;
 000006                 rd_data_comb = {{(AXID_W - DATA_W){1'b0}}, a_rd_data};
                    end
 000015         end else if ((s_axi_araddr >= B_BASE) && (s_axi_araddr <= B_END)) begin
 000011             if (busy) begin
 000011                 rd_resp_comb = RESP_SLVERR;
 000011                 rd_data_comb = '0;
 000004             end else begin
 000004                 rd_resp_comb = RESP_OKAY;
 000004                 rd_data_comb = {{(AXID_W - DATA_W){1'b0}}, b_rd_data};
                    end
 259128         end else if ((s_axi_araddr >= C_BASE) && (s_axi_araddr <= C_END)) begin
 257089             if (busy || !done) begin
 002039                 rd_resp_comb = RESP_SLVERR;
 002039                 rd_data_comb = '0;
 257089             end else begin
 257089                 rd_resp_comb = RESP_OKAY;
 257089                 rd_data_comb = c_rd_data;
                    end
 000040         end else begin
 000040             rd_resp_comb = RESP_DECERR;
 000040             rd_data_comb = '0;
                end
            end
        
 261542     always_ff @(posedge s_axi_aclk) begin
 261537         if (!s_axi_aresetn) begin
 000005             rvalid_r <= 1'b0;
 000005             rdata_r  <= '0;
 000005             rresp_r  <= RESP_OKAY;
 261537         end else begin
 022333             if (s_axi_arvalid && s_axi_arready) begin
 022333                 rvalid_r <= 1'b1;
 022333                 rdata_r  <= rd_data_comb;
 022333                 rresp_r  <= rd_resp_comb;
 216871             end else if (rvalid_r && s_axi_rready) begin
 022333                 rvalid_r <= 1'b0;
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
        
