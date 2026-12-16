// =============================================================================
// Equivalence test: original DMA vs. ASIC copy (FIFO data in SRAM macros)
//
// Instantiates side by side
//   axi_dma_rd (modules/dma)      and axi_dma_rd_asic (asic/ihp130/dma, renamed)
//   axi_dma_wr (modules/dma)      and axi_dma_wr_asic (asic/ihp130/dma, renamed)
// drives each pair with the same random inputs and compares all outputs in
// every cycle. The data outputs are only compared while their valid is set:
// the FIFO macro output is undefined before the first read, the original
// register starts at 0 (the DMA never uses it without valid).
//
// The inputs are random, not protocol-correct transactions: that is enough,
// both versions must react identically to any input sequence. The ready and
// valid probabilities change every 500 cycles, so the FIFOs run empty, fill up
// and see back-pressure.
//
// Run: asic/ihp130/sim/run_dma_equiv.sh [cycles]   (plusarg +CYCLES=<n>)
// =============================================================================

`timescale 1ns / 1ps

module tb_dma_equiv;

   // Same parameters as the instances in the SoC (npu_wrapper, data_sampler_wrapper)
   localparam int AXI_DATA_WIDTH = 64;
   localparam int AXI_ADDR_WIDTH = 32;
   localparam int AXI_STRB_WIDTH = AXI_DATA_WIDTH / 8;
   localparam int AXI_ID_WIDTH   = 4;
   localparam int KEEP_WIDTH     = AXI_DATA_WIDTH / 8;
   localparam int LEN_WIDTH      = 20;
   localparam int TAG_WIDTH      = 8;
   localparam int ID_WIDTH       = 8;    // AXIS id/dest/user: module defaults
   localparam int DEST_WIDTH     = 8;
   localparam int USER_WIDTH     = 1;

   // ---------------------------------------------------------------------------
   // Clock, reset, test length
   // ---------------------------------------------------------------------------
   logic clk = 0;
   logic rst = 1;
   always #5 clk = ~clk;

   int cycles = 20000;
   int cyc    = 0;
   int errors = 0;
   int rd_beats = 0, wr_beats = 0;
   int p_ready = 50, p_valid = 90;   // percent, changed every 500 cycles

   // ---------------------------------------------------------------------------
   // Read DMA: inputs (shared) and outputs (a = original, b = ASIC copy)
   // ---------------------------------------------------------------------------
   logic [AXI_ADDR_WIDTH-1:0] rd_desc_addr;
   logic [LEN_WIDTH-1:0]      rd_desc_len;
   logic [TAG_WIDTH-1:0]      rd_desc_tag;
   logic [ID_WIDTH-1:0]       rd_desc_id;
   logic [DEST_WIDTH-1:0]     rd_desc_dest;
   logic [USER_WIDTH-1:0]     rd_desc_user;
   logic                      rd_desc_valid;
   logic                      rd_tready;
   logic                      rd_arready;
   logic [AXI_ID_WIDTH-1:0]   rd_rid;
   logic [AXI_DATA_WIDTH-1:0] rd_rdata;
   logic [1:0]                rd_rresp;
   logic                      rd_rlast, rd_rvalid;
   logic                      rd_enable;

   typedef struct packed {
      logic                      desc_ready;
      logic [TAG_WIDTH-1:0]      status_tag;
      logic [3:0]                status_error;
      logic                      status_valid;
      logic [AXI_DATA_WIDTH-1:0] tdata;
      logic [KEEP_WIDTH-1:0]     tkeep;
      logic                      tvalid;
      logic                      tlast;
      logic [ID_WIDTH-1:0]       tid;
      logic [DEST_WIDTH-1:0]     tdest;
      logic [USER_WIDTH-1:0]     tuser;
      logic [AXI_ID_WIDTH-1:0]   arid;
      logic [AXI_ADDR_WIDTH-1:0] araddr;
      logic [7:0]                arlen;
      logic [2:0]                arsize;
      logic [1:0]                arburst;
      logic                      arlock;
      logic [3:0]                arcache;
      logic [2:0]                arprot;
      logic                      arvalid;
      logic                      rready;
   } rd_out_t;
   rd_out_t rd_a, rd_b;

   // ---------------------------------------------------------------------------
   // Write DMA: inputs (shared) and outputs
   // ---------------------------------------------------------------------------
   logic [AXI_ADDR_WIDTH-1:0] wr_desc_addr;
   logic [LEN_WIDTH-1:0]      wr_desc_len;
   logic [TAG_WIDTH-1:0]      wr_desc_tag;
   logic                      wr_desc_valid;
   logic [AXI_DATA_WIDTH-1:0] wr_tdata;
   logic [KEEP_WIDTH-1:0]     wr_tkeep;
   logic                      wr_tvalid, wr_tlast;
   logic [ID_WIDTH-1:0]       wr_tid;
   logic [DEST_WIDTH-1:0]     wr_tdest;
   logic [USER_WIDTH-1:0]     wr_tuser;
   logic                      wr_awready, wr_wready;
   logic [AXI_ID_WIDTH-1:0]   wr_bid;
   logic [1:0]                wr_bresp;
   logic                      wr_bvalid;
   logic                      wr_enable, wr_abort;

   typedef struct packed {
      logic                      desc_ready;
      logic [LEN_WIDTH-1:0]      status_len;
      logic [TAG_WIDTH-1:0]      status_tag;
      logic [ID_WIDTH-1:0]       status_id;
      logic [DEST_WIDTH-1:0]     status_dest;
      logic [USER_WIDTH-1:0]     status_user;
      logic [3:0]                status_error;
      logic                      status_valid;
      logic                      tready;
      logic [AXI_ID_WIDTH-1:0]   awid;
      logic [AXI_ADDR_WIDTH-1:0] awaddr;
      logic [7:0]                awlen;
      logic [2:0]                awsize;
      logic [1:0]                awburst;
      logic                      awlock;
      logic [3:0]                awcache;
      logic [2:0]                awprot;
      logic                      awvalid;
      logic [AXI_DATA_WIDTH-1:0] wdata;
      logic [AXI_STRB_WIDTH-1:0] wstrb;
      logic                      wlast;
      logic                      wvalid;
      logic                      bready;
   } wr_out_t;
   wr_out_t wr_a, wr_b;

   // ---------------------------------------------------------------------------
   // The four DMAs
   // ---------------------------------------------------------------------------
`define RD_PORTS(o) \
      .clk(clk), .rst(rst), \
      .s_axis_read_desc_addr(rd_desc_addr), .s_axis_read_desc_len(rd_desc_len), \
      .s_axis_read_desc_tag(rd_desc_tag), .s_axis_read_desc_id(rd_desc_id), \
      .s_axis_read_desc_dest(rd_desc_dest), .s_axis_read_desc_user(rd_desc_user), \
      .s_axis_read_desc_valid(rd_desc_valid), .s_axis_read_desc_ready(o.desc_ready), \
      .m_axis_read_desc_status_tag(o.status_tag), .m_axis_read_desc_status_error(o.status_error), \
      .m_axis_read_desc_status_valid(o.status_valid), \
      .m_axis_read_data_tdata(o.tdata), .m_axis_read_data_tkeep(o.tkeep), \
      .m_axis_read_data_tvalid(o.tvalid), .m_axis_read_data_tready(rd_tready), \
      .m_axis_read_data_tlast(o.tlast), .m_axis_read_data_tid(o.tid), \
      .m_axis_read_data_tdest(o.tdest), .m_axis_read_data_tuser(o.tuser), \
      .m_axi_arid(o.arid), .m_axi_araddr(o.araddr), .m_axi_arlen(o.arlen), \
      .m_axi_arsize(o.arsize), .m_axi_arburst(o.arburst), .m_axi_arlock(o.arlock), \
      .m_axi_arcache(o.arcache), .m_axi_arprot(o.arprot), .m_axi_arvalid(o.arvalid), \
      .m_axi_arready(rd_arready), .m_axi_rid(rd_rid), .m_axi_rdata(rd_rdata), \
      .m_axi_rresp(rd_rresp), .m_axi_rlast(rd_rlast), .m_axi_rvalid(rd_rvalid), \
      .m_axi_rready(o.rready), .enable(rd_enable)

`define WR_PORTS(o) \
      .clk(clk), .rst(rst), \
      .s_axis_write_desc_addr(wr_desc_addr), .s_axis_write_desc_len(wr_desc_len), \
      .s_axis_write_desc_tag(wr_desc_tag), .s_axis_write_desc_valid(wr_desc_valid), \
      .s_axis_write_desc_ready(o.desc_ready), \
      .m_axis_write_desc_status_len(o.status_len), .m_axis_write_desc_status_tag(o.status_tag), \
      .m_axis_write_desc_status_id(o.status_id), .m_axis_write_desc_status_dest(o.status_dest), \
      .m_axis_write_desc_status_user(o.status_user), .m_axis_write_desc_status_error(o.status_error), \
      .m_axis_write_desc_status_valid(o.status_valid), \
      .s_axis_write_data_tdata(wr_tdata), .s_axis_write_data_tkeep(wr_tkeep), \
      .s_axis_write_data_tvalid(wr_tvalid), .s_axis_write_data_tready(o.tready), \
      .s_axis_write_data_tlast(wr_tlast), .s_axis_write_data_tid(wr_tid), \
      .s_axis_write_data_tdest(wr_tdest), .s_axis_write_data_tuser(wr_tuser), \
      .m_axi_awid(o.awid), .m_axi_awaddr(o.awaddr), .m_axi_awlen(o.awlen), \
      .m_axi_awsize(o.awsize), .m_axi_awburst(o.awburst), .m_axi_awlock(o.awlock), \
      .m_axi_awcache(o.awcache), .m_axi_awprot(o.awprot), .m_axi_awvalid(o.awvalid), \
      .m_axi_awready(wr_awready), .m_axi_wdata(o.wdata), .m_axi_wstrb(o.wstrb), \
      .m_axi_wlast(o.wlast), .m_axi_wvalid(o.wvalid), .m_axi_wready(wr_wready), \
      .m_axi_bid(wr_bid), .m_axi_bresp(wr_bresp), .m_axi_bvalid(wr_bvalid), \
      .m_axi_bready(o.bready), .enable(wr_enable), .abort(wr_abort)

`define DMA_PARAMS \
      .AXI_DATA_WIDTH(AXI_DATA_WIDTH), .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH), \
      .AXI_ID_WIDTH(AXI_ID_WIDTH), .AXIS_DATA_WIDTH(AXI_DATA_WIDTH), \
      .LEN_WIDTH(LEN_WIDTH), .TAG_WIDTH(TAG_WIDTH), \
      .ENABLE_SG(0), .ENABLE_UNALIGNED(0)

   axi_dma_rd      #(`DMA_PARAMS) rd_orig (`RD_PORTS(rd_a));
   axi_dma_rd_asic #(`DMA_PARAMS) rd_asic (`RD_PORTS(rd_b));
   axi_dma_wr      #(`DMA_PARAMS) wr_orig (`WR_PORTS(wr_a));
   axi_dma_wr_asic #(`DMA_PARAMS) wr_asic (`WR_PORTS(wr_b));

   // ---------------------------------------------------------------------------
   // Random inputs (the same for original and copy)
   // ---------------------------------------------------------------------------
   function automatic logic chance(int percent);
      return ($urandom % 100) < percent;
   endfunction

   always @(posedge clk) begin
      cyc <= cyc + 1;
      rst <= (cyc < 5);
      if (cyc % 500 == 0) begin
         p_ready <= $urandom % 101;        // 0 % ... 100 % ready
         p_valid <= 30 + $urandom % 71;    // 30 % ... 100 % valid
      end

      // descriptors: rarely, mostly short transfers, sometimes long ones
      rd_desc_valid <= chance(5);
      rd_desc_addr  <= {$urandom} & ~32'h7;
      rd_desc_len   <= ($urandom % 8 == 0) ? $urandom % 2048 : $urandom % 300;
      rd_desc_tag   <= $urandom;  rd_desc_id <= $urandom;
      rd_desc_dest  <= $urandom;  rd_desc_user <= $urandom;
      wr_desc_valid <= chance(5);
      wr_desc_addr  <= {$urandom} & ~32'h7;
      wr_desc_len   <= ($urandom % 8 == 0) ? $urandom % 2048 : $urandom % 300;
      wr_desc_tag   <= $urandom;

      // read DMA: AXI slave side and AXI stream sink
      rd_arready <= chance(p_ready);
      rd_rvalid  <= chance(p_valid);
      rd_rdata   <= {$urandom, $urandom};
      rd_rid     <= $urandom;
      rd_rresp   <= ($urandom % 50 == 0) ? 2'b10 : 2'b00;
      rd_rlast   <= chance(10);
      rd_tready  <= chance(p_ready);
      rd_enable  <= ($urandom % 200) != 0;

      // write DMA: AXI stream source and AXI slave side
      wr_tvalid  <= chance(p_valid);
      wr_tdata   <= {$urandom, $urandom};
      wr_tkeep   <= $urandom;
      wr_tlast   <= chance(10);
      wr_tid     <= $urandom;  wr_tdest <= $urandom;  wr_tuser <= $urandom;
      wr_awready <= chance(p_ready);
      wr_wready  <= chance(p_ready);
      wr_bvalid  <= chance(p_valid);
      wr_bid     <= $urandom;
      wr_bresp   <= ($urandom % 50 == 0) ? 2'b10 : 2'b00;
      wr_enable  <= ($urandom % 200) != 0;
      wr_abort   <= ($urandom % 2000) == 0;
   end

   // ---------------------------------------------------------------------------
   // Compare all outputs in every cycle (between the clock edges)
   // ---------------------------------------------------------------------------
   rd_out_t rd_a_m, rd_b_m;
   wr_out_t wr_a_m, wr_b_m;
   int max_fill_rd = 0, max_fill_wr = 0, fill, overflows = 0;

   always @(negedge clk) if (!rst) begin
      // data only counts with valid: mask it otherwise
      rd_a_m = rd_a;  rd_b_m = rd_b;
      wr_a_m = wr_a;  wr_b_m = wr_b;
      if (!rd_a.tvalid) begin rd_a_m.tdata = '0; rd_b_m.tdata = '0; end
      if (!wr_a.wvalid) begin wr_a_m.wdata = '0; wr_b_m.wdata = '0; end

      if (rd_a_m !== rd_b_m) begin
         errors++;
         if (errors <= 10) $display("MISMATCH read DMA,  cycle %0d:\n  orig %h\n  asic %h", cyc, rd_a_m, rd_b_m);
      end
      if (wr_a_m !== wr_b_m) begin
         errors++;
         if (errors <= 10) $display("MISMATCH write DMA, cycle %0d:\n  orig %h\n  asic %h", cyc, wr_a_m, wr_b_m);
      end

      // statistics: data beats and how full the FIFOs got
      if (rd_a.tvalid && rd_tready) rd_beats++;
      if (wr_a.wvalid && wr_wready) wr_beats++;
      // (pointers have one bit more than the FIFO address: wrap-around)
      fill = 32'(rd_orig.out_fifo_wr_ptr_reg - rd_orig.out_fifo_rd_ptr_reg) % (2 * 2**rd_orig.OUTPUT_FIFO_ADDR_WIDTH);
      if (fill > max_fill_rd) max_fill_rd = fill;
      fill = 32'(wr_orig.out_fifo_wr_ptr_reg - wr_orig.out_fifo_rd_ptr_reg) % (2 * 2**wr_orig.OUTPUT_FIFO_ADDR_WIDTH);
      if (fill > max_fill_wr) max_fill_wr = fill;

      // data lost: a new entry arrives while the FIFO is full (must never happen)
      if ((rd_orig.out_fifo_full && rd_orig.m_axis_read_data_tvalid_int) ||
          (wr_orig.out_fifo_full && wr_orig.m_axi_wvalid_int)) begin
         overflows++;
         if (overflows <= 10) $display("OVERFLOW: FIFO full and new data, cycle %0d", cyc);
      end
   end

   initial begin
      void'($value$plusargs("CYCLES=%d", cycles));
      wait (cyc == cycles);
      @(negedge clk);
      $display("cycles %0d", cycles);
      $display("read DMA:  %0d data beats, FIFO max. %0d of %0d entries", rd_beats, max_fill_rd, 2**rd_orig.OUTPUT_FIFO_ADDR_WIDTH);
      $display("write DMA: %0d data beats, FIFO max. %0d of %0d entries", wr_beats, max_fill_wr, 2**wr_orig.OUTPUT_FIFO_ADDR_WIDTH);
      if (errors == 0 && overflows == 0) $display("PASS: original and ASIC DMAs behave identically, no FIFO overflow");
      else $display("FAIL: %0d mismatching cycles, %0d FIFO overflows", errors, overflows);
      $finish;
   end

endmodule
