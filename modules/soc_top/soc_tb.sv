`timescale 1ns/1ps // unit of time for delay / time precision (resolution of the smallest step the sim takes)
//`include "../include/axi/typedef.svh"

module soc_tb #(
   // CPU configuration of the SoC (soc.sv), set by ./run_soc_tb.sh tb <Cpu>;
   // the test itself uses the CPU BFM
   parameter string Cpu         = "PICORV32",
   parameter bit    Cv32FetchEn = 1'b0    // as soc.sv: the CV32E40P stays stopped
);

   // ---------------------------
   // Clock / Reset
   // ---------------------------
   logic clk;
   logic rst_n;

   initial clk = 0;
   always #5 clk = ~clk;

   logic [63:0]	read_data; // Variable to store the result

   // Handshakes on the SPI slave's crossbar port, counted by the monitor
   // below; declared here because the test uses them before the monitor
   int spi_aw_count = 0;
   int spi_ar_count = 0;

   initial begin
      $dumpfile("dump.fst");
      $dumpvars(0, soc_tb); // Make sure this matches your TB module name
      // Reset: start at 1 and fall after 1 ns. The flip-flops with an
      // asynchronous reset (always @(posedge clk or negedge rstn)) are only
      // reset on a falling edge of rstn in simulation. Without it, the SPI
      // clock-crossing FIFO (clocked by spi_sclk, which does not toggle here)
      // is never reset, looks non-empty, and the SPI bridge writes garbage
      // into the Exec SRAM. (Real flip-flops reset on the level.)
      rst_n = 1;
      #1 rst_n = 0;
      #49 rst_n = 1;

      // --- Write Phase ---
      //$display(">>>[TB] Starting AXI Write SRAM exec");
      //i_soc.i_cpu_bfm.axi_write(32'h0000_00FF, 64'h1EADBEEFCAFEBABE);
      #100;
      $display(">>>[TB] Starting AXI Write SRAM data");
      i_soc.i_cpu_bfm.axi_write(32'h1000_0010, 64'h2EADBEEFCAFEBABE); 
      
      
      #100; // Small delay between transactions

      // --- Read Phase ---
      $display(">>>[TB] Starting AXI Read SRAM exec...");
      i_soc.i_cpu_bfm.axi_read(32'h0000_00FF, read_data);
      
      // Verification
      //if (read_data === 64'h1EADBEEFCAFEBABE) begin
      //   $display(">>>[TB] SUCCESS: Read data matches written data! (%h)", read_data);
      //end else begin
      //   $display("[TB] ERROR: Data mismatch! Expected 1EADBEEFCAFEBABE, Got %h", read_data);
      //end

      #100;
      // --- Read Phase ---
      $display(">>>[TB] Starting AXI Read SRAM data...");
      i_soc.i_cpu_bfm.axi_read(32'h1000_0010, read_data);
      
      // Verification
      if (read_data === 64'h2EADBEEFCAFEBABE) begin
         $display(">>>[TB] SUCCESS: Read data matches written data! (%h)", read_data);
      end else begin
         $display("[TB] ERROR: Data mismatch! Expected 2EADBEEFCAFEBABE, Got %h", read_data);
      end

      #100;
      // $display(">>>[TB] Start read all...");
      // Read the first 128 words (64-bit each) of the SRAM
      //i_soc.i_cpu_bfm.read_all(32'h0000_0000, 8);

      //////

      #1000;

      $display(">>>[TB] Starting DS wdma via AXI Bus...");
      i_soc.i_cpu_bfm.axi_write(32'h4001_0000, 64'h0000_0000_1000_00B8);
      i_soc.i_cpu_bfm.axi_write(32'h4001_0004, 64'h0000_0000_0000_0020);
      i_soc.i_cpu_bfm.axi_write(32'h4001_0008, 64'h0000_0000_0000_0001);
      $display(">>>[TB] End DS wdma configuration.");

      // Wait for the end of the transfer, as firmware would:
      //   while (!(read_reg(REG_WDMA_STATUS) & 0x2)) { }   // done (bit 1)
      //   uint32_t err = read_reg(REG_WDMA_ERR);           // 0: no error
      //   write_reg(REG_WDMA_STATUS, 0x2);                 // clear done
      // then check the samples: the dummy generator writes 2, 3, 4, ...
      // (one 64-bit word per beat), 32 bytes = 4 words
      begin : wait_ds_done
         logic [63:0] st, err, d;
         int          polls, errors;
         polls = 0;
         do begin
            i_soc.i_cpu_bfm.axi_read(32'h4001_000C, st);
            polls++;
         end while (!st[1] && polls < 1000);
         i_soc.i_cpu_bfm.axi_read(32'h4001_0010, err);
         if (!st[1])
           $display(">>>[TB] FAIL: DS not done after %0d status reads (status=%h)", polls, st[31:0]);
         else if (err[3:0] != 4'h0)
           $display(">>>[TB] FAIL: DS transfer finished with error code %0d", err[3:0]);
         else
           $display(">>>[TB] DS done after %0d status read(s) (status=%h)", polls, st[31:0]);
         i_soc.i_cpu_bfm.axi_write(32'h4001_000C, 64'h0000_0000_0000_0002);

         errors = 0;
         for (int i = 0; i < 4; i++) begin
            i_soc.i_cpu_bfm.axi_read(32'h1000_00B8 + 8*i, d);
            if (d !== 64'(i + 2)) begin
               $display(">>>[TB] ERROR: DS addr=%h data=%h, expected %h",
                        32'h1000_00B8 + 8*i, d, 64'(i + 2));
               errors++;
            end
         end
         if (errors == 0)
           $display(">>>[TB] SUCCESS: DS wrote 32 bytes correctly");
         else
           $display(">>>[TB] FAIL: DS data, %0d error(s)", errors);
      end

      $display(">>>[TB] Starting NPU rdma via AXI Bus...");

      // 1. Write the Source SRAM Base Address to REG_RDMA_ADDR (Offset 0x0)
      // Base (32'h0001_0000) + 0x0 = 32'h0001_0000 | Data = 32'h0000_0010
      i_soc.i_cpu_bfm.axi_write(32'h4000_0000, 64'h0000_0000_1000_00B8);

      // 2. Write the transfer length (63 bytes) to REG_RDMA_LEN (Offset 0x4)
      // Base (32'h0001_0000) + 0x4 = 32'h0001_0004 | Data = 20'd63 (32'h0000_003F)
      i_soc.i_cpu_bfm.axi_write(32'h4000_0004, 64'h0000_0000_0000_003F);

      // 3. Kick off the DMA by writing 1 to the valid field in REG_RDMA_CTRL (Offset 0x8)
      // Base (32'h0001_0000) + 0x8 = 32'h0001_0008 | Data = Bit [0] = 1'b1
      //
      // NOTE: Because this field is defined as 'singlepulse' in your RDL, the 
      // hardware internal register logic handles the 1-cycle handshake automatically.
      // It pulses high for exactly 1 cycle when the AXI write transaction completes, 
      // satisfying the Forencich DMA engine command ingestion perfectly.
      i_soc.i_cpu_bfm.axi_write(32'h4000_0008, 64'h0000_0000_0000_0001);
      //i_soc.i_cpu_bfm.axi_write(32'h0001_0008, 64'h0000_0000_0000_0000);
      /// ***temporary
      // $display("[TB] Bypassing AXI to manually force NPU registers...");

      // // Manually force the internal register logic inside the wrapper
      // i_soc.i_npu_top.rdma_addr = 32'h0000_0010;
      // i_soc.i_npu_top.rdma_len  = 20'd63;
      // $display("[TB] Forcing valid 1 (TODO reg needs fix)...");
      // i_soc.i_npu_top.rdma_valid = 1'b1; 
      //  do begin
      //     @(posedge clk);
      //  end while (!i_soc.i_npu_top.i_axi_dma_rd.s_axis_read_desc_ready);

      // $display("[TB] Force complete. Checking for DMA startup...");
      // /// *** temporary
      $display(">>>[TB] End NPU rdma configuration.");
      
      # 1000;
      
      $display(">>>[TB] Starting NPU wdma via AXI Bus...");
      // WDMA first (destination), then RDMA (source)
      i_soc.i_cpu_bfm.axi_write(32'h4000_000C, 64'h0000_0000_1000_0200); // WDMA_ADDR
      i_soc.i_cpu_bfm.axi_write(32'h4000_0010, 64'h0000_0000_0000_003F); // WDMA_LEN = 32 B
      i_soc.i_cpu_bfm.axi_write(32'h4000_0014, 64'h0000_0000_0000_0001); // WDMA_CTRL start
      $display(">>>[TB] End NPU wdma configuration.");

      // =====================================================================
      // CHECK NPU WDMA RESULT: dst[i] == src[i] + 1 (per 32-bit half)
      // =====================================================================
      // wait for the end of the job: poll REG_WDMA_STATUS (0x1C) until
      // done = 1 (bit 1), as firmware would; then check the error flag
      // (bit 2) of both DMAs in REG_RDMA_STATUS (0x18) and REG_WDMA_STATUS,
      // and clear done in both (write 1)
      begin : wait_npu_done
         logic [63:0] rd_st, wr_st;
         int          polls;
         polls = 0;
         do begin
            i_soc.i_cpu_bfm.axi_read(32'h4000_001C, wr_st);
            polls++;
         end while (!wr_st[1] && polls < 1000);
         i_soc.i_cpu_bfm.axi_read(32'h4000_0018, rd_st);
         if (!wr_st[1])
           $display(">>>[TB] FAIL: NPU not done after %0d status reads (wdma status=%h)", polls, wr_st[31:0]);
         else if (rd_st[2] || wr_st[2])
           $display(">>>[TB] FAIL: NPU job finished with error (rdma err_code=%0d, wdma err_code=%0d)",
                    rd_st[7:4], wr_st[7:4]);
         else
           $display(">>>[TB] NPU done after %0d status read(s) (rdma status=%h, wdma status=%h)",
                    polls, rd_st[31:0], wr_st[31:0]);
         i_soc.i_cpu_bfm.axi_write(32'h4000_0018, 64'h0000_0000_0000_0002);
         i_soc.i_cpu_bfm.axi_write(32'h4000_001C, 64'h0000_0000_0000_0002);
      end

      begin : check_npu_wdma
         logic [31:0] src_addr, dst_addr;
         logic [63:0] src_data, dst_data, exp_data, mask;
         int          len, nbytes, errors;

         src_addr = 32'h1000_00B8;   // RDMA_ADDR
         dst_addr = 32'h1000_0200;   // WDMA_ADDR
         len      = 63;              // RDMA_LEN / WDMA_LEN
         errors   = 0;

         $display(">>>[TB] Checking NPU WDMA result...");

         for (int i = 0; i < (len + 7) / 8; i++) begin
            i_soc.i_cpu_bfm.axi_read(src_addr + 8*i, src_data);
            i_soc.i_cpu_bfm.axi_read(dst_addr + 8*i, dst_data);

            // NPU stub: +1 on each 32-bit half
            exp_data = { src_data[63:32] + 32'd1, src_data[31:0] + 32'd1 };

            // last word may be partial (e.g. 63 B -> only 7 bytes written)
            nbytes = (len - 8*i >= 8) ? 8 : (len - 8*i);
            mask   = (nbytes == 8) ? '1 : ((64'd1 << (8*nbytes)) - 1);

            if ((dst_data & mask) !== (exp_data & mask)) begin
               $display(">>>[TB] ERROR: addr=%h got=%h exp=%h (mask=%h)",
                        dst_addr + 8*i, dst_data, exp_data, mask);
               errors++;
            end
            else begin
               $display(">>>[TB] OK:    addr=%h data=%h",
                        dst_addr + 8*i, dst_data);
            end
         end

         if (errors == 0)
           $display(">>>[TB] SUCCESS: NPU WDMA wrote %0d bytes correctly", len);
         else
           $display(">>>[TB] FAIL: NPU WDMA %0d word(s) wrong", errors);
      end

            // =====================================================================
      // SPI SLAVE INTEGRATION TEST
      // =====================================================================
      begin : spi_integration_test
         logic [63:0] rd64;
         logic [31:0] rd32;
         logic [31:0] wr_words[];
         int          errors;

         errors = 0;
         $display(">>>[TB] SPI test: start");

         // 1. Idle: CS was inactive for the whole test so far -> no SPI traffic
         if (spi_aw_count != 0 || spi_ar_count != 0) begin
            $display(">>>[TB] ERROR: SPI port active while CS idle (AW=%0d AR=%0d)",
                     spi_aw_count, spi_ar_count);
            errors++;
         end

         // 2. SPI write two words -> lower and upper half of one 64-bit SRAM word
         wr_words = '{32'hA5A5_0001, 32'h5A5A_0002};
         spi_write(32'h1000_0100, wr_words);
         #200;   // let the RX FIFO drain into AXI writes
         if (spi_aw_count != 2) begin
            $display(">>>[TB] ERROR: expected 2 SPI AXI writes, got %0d", spi_aw_count);
            errors++;
         end
         i_soc.i_cpu_bfm.axi_read(32'h1000_0100, rd64);
         if (rd64 !== 64'h5A5A_0002_A5A5_0001) begin
            $display(">>>[TB] ERROR: SPI write -> BFM read got %h", rd64);
            errors++;
         end

         // 3. BFM write -> SPI read of both halves
         i_soc.i_cpu_bfm.axi_write(32'h1000_0108, 64'hCAFE_F00D_1234_5678);
         spi_read(32'h1000_0108, rd32);
         if (rd32 !== 32'h1234_5678) begin
            $display(">>>[TB] ERROR: SPI read lower half got %h", rd32);
            errors++;
         end
         spi_read(32'h1000_010C, rd32);
         if (rd32 !== 32'hCAFE_F00D) begin
            $display(">>>[TB] ERROR: SPI read upper half got %h", rd32);
            errors++;
         end

         // 4. Idle again: no further writes after the test
         #1000;
         if (spi_aw_count != 2) begin
            $display(">>>[TB] ERROR: SPI port kept writing while idle (AW=%0d)", spi_aw_count);
            errors++;
         end

         if (errors == 0)
           $display(">>>[TB] SUCCESS: SPI slave integration test passed (AW=%0d AR=%0d)",
                    spi_aw_count, spi_ar_count);
         else
           $display(">>>[TB] FAIL: SPI slave integration test, %0d error(s)", errors);
      end
      
      #10000;
      $display(">>>Simulation limit reached. Ending...");
      $finish;
   end
   // ---------------------------
   // AXI Parameters
   // ---------------------------
   localparam int unsigned AXI_ADDR_WIDTH = 32;
   localparam int unsigned AXI_DATA_WIDTH = 64;
   localparam int unsigned AXI_ID_WIDTH   = 4;
   localparam int unsigned AXI_USER_WIDTH = 4;
   localparam int unsigned NUM_BANKS      = 1;

   // ---------------------------
   // Minimal AXI request/response structs
   // ---------------------------
   // Macro automatically generates a set of packed structs
   `AXI_TYPEDEF_ALL(my_axi, 
                    logic [AXI_ADDR_WIDTH-1:0], 
                    logic [AXI_ID_WIDTH-1:0], 
                    logic [AXI_DATA_WIDTH-1:0], 
                    logic [(AXI_DATA_WIDTH/8)-1:0], 
                    logic [AXI_USER_WIDTH-1:0])

   // 3. Create aliases so your instantiation remains clean
   typedef my_axi_req_t  axi_req_t; // contains master to slave signals
   typedef my_axi_resp_t axi_resp_t; // slace to master signals

   // ---------------------------
   // Signals
   // ---------------------------
   // Define the req/resp arrays using the NEW mst_req_t types
   mst_req_t  [0:0] slv_reqs;  // Output from SoC to Memory
   mst_resp_t [0:0] slv_resps; // Input from Memory to SoC

   // =========================================================================
   // SPI Slave Testbench Signal Declarations
   // =========================================================================
   logic				      test_mode;
   logic				      spi_sclk;
   logic				      spi_cs;
   logic [1:0]				      spi_mode;
   logic				      spi_sdi0;
   logic				      spi_sdi1;
   logic				      spi_sdi2;
   logic				      spi_sdi3;
   logic				      spi_sdo0;
   logic				      spi_sdo1;
   logic				      spi_sdo2;
   logic				      spi_sdo3;
   logic				      rst_n_spi;
				      
   // Default inactive initialization (place inside an initial block or driver)
   initial begin
      test_mode = 1'b0;
      spi_sclk  = 1'b0;
      spi_sdi0  = 1'b0;
      spi_sdi1  = 1'b0;
      spi_sdi2  = 1'b0;
      spi_sdi3  = 1'b0;
      // Async resets only act on an edge (negedge rstn / posedge cs).
      // A 2-state simulator (Verilator) sees no X->0/1 edge at t=0, so create
      // real edges: rstn 1->0 and cs 0->1.
      rst_n_spi = 1'b1;
      spi_cs    = 1'b0;
      #1;
      rst_n_spi = 1'b0; // assert reset
      spi_cs    = 1'b1; // inactive (active-low CS); also resets the SPI-clock domain
      // Hold reset low across multiple clock edges
      repeat (10) @(posedge clk);
      rst_n_spi = 1'b1;
   end // initial begin

      // =========================================================================
   // SPI MASTER MODEL (standard SPI, mode 0: SCLK idles low,
   // slave samples SDI on the rising edge, shifts SDO on the falling edge)
   // =========================================================================
   localparam realtime SPI_HALF   = 10ns; // 50 MHz SCLK, matches constraints.xdc
   // spi_slave_regs reg1 resets to 32; the slave counts 0..32 inclusive -> 33 cycles
   localparam int      SPI_DUMMY  = 33;

   // Shift out nbits of data MSB first on SDI0
   task automatic spi_shift_out(input logic [31:0] data, input int nbits);
      for (int i = nbits - 1; i >= 0; i--) begin
         spi_sdi0 = data[i];
         #(SPI_HALF) spi_sclk = 1'b1;   // slave samples here
         #(SPI_HALF) spi_sclk = 1'b0;
      end
   endtask

   // Clock in nbits from SDO0, MSB first (sampled on the rising edge)
   task automatic spi_shift_in(output logic [31:0] data, input int nbits);
      data = '0;
      for (int i = nbits - 1; i >= 0; i--) begin
         #(SPI_HALF) spi_sclk = 1'b1;
         data[i] = spi_sdo0;
         #(SPI_HALF) spi_sclk = 1'b0;
      end
   endtask

   // Command 0x02: write 32-bit words starting at addr (address auto-increments by 4)
   task automatic spi_write(input logic [31:0] addr, input logic [31:0] words[]);
      spi_cs = 1'b0;
      #(SPI_HALF);
      spi_shift_out(32'h02, 8);
      spi_shift_out(addr, 32);
      foreach (words[i]) spi_shift_out(words[i], 32);
      #(SPI_HALF) spi_cs = 1'b1;
      #(4*SPI_HALF);
   endtask

   // Command 0x0B: read one 32-bit word from addr (after SPI_DUMMY dummy cycles)
   task automatic spi_read(input logic [31:0] addr, output logic [31:0] data);
      spi_cs = 1'b0;
      #(SPI_HALF);
      spi_shift_out(32'h0B, 8);
      spi_shift_out(addr, 32);
      repeat (SPI_DUMMY) spi_shift_out(32'h0, 1); // dummy cycles: slave fetches data over AXI
      spi_shift_in(data, 32);
      #(SPI_HALF) spi_cs = 1'b1;
      #(4*SPI_HALF);
   endtask

   // =========================================================================
   // MONITOR: count handshakes on the SPI slave's crossbar port (slave port 4)
   // =========================================================================
   // (counters spi_aw_count / spi_ar_count are declared at the top)
   always @(posedge clk) begin
      if (i_soc.slv_reqs[4].aw_valid && i_soc.slv_resps[4].aw_ready) spi_aw_count++;
      if (i_soc.slv_reqs[4].ar_valid && i_soc.slv_resps[4].ar_ready) spi_ar_count++;
   end
   
   soc #(
	 .SocAddrWidth ( AXI_ADDR_WIDTH ),
	 .SocDataWidth ( AXI_DATA_WIDTH ),
	 .SocIdWidth   ( AXI_ID_WIDTH   ),
	 .Cpu          ( Cpu ),
	 .Cv32FetchEn  ( Cv32FetchEn )
	 ) i_soc (
		  .clk_i       ( clk       ),
		  .rst_ni      ( rst_n_spi     ),

		  // External SPI Slave Interface
		  .test_mode_i ( test_mode ),
		  .spi_sclk_i  ( spi_sclk  ),
		  .spi_cs_i    ( spi_cs    ),
		  .spi_mode_o  ( spi_mode  ),
		  .spi_sdi0_i  ( spi_sdi0  ),
		  .spi_sdi1_i  ( spi_sdi1  ),
		  .spi_sdi2_i  ( spi_sdi2  ),
		  .spi_sdi3_i  ( spi_sdi3  ),
		  .spi_sdo0_o  ( spi_sdo0  ),
		  .spi_sdo1_o  ( spi_sdo1  ),
		  .spi_sdo2_o  ( spi_sdo2  ),
		  .spi_sdo3_o  ( spi_sdo3  )
		  );

   // debug wires
   // --- AXI Side (Bridge Output to Interconnect) ---
   logic				      bridge_axi_rvalid;
   logic [63:0]				      bridge_axi_rdata;
   assign bridge_axi_rvalid = i_soc.i_ram_exec_slave_0.i_bridge.axi_resp_o.r_valid;
   assign bridge_axi_rdata  = i_soc.i_ram_exec_slave_0.i_bridge.axi_resp_o.r.data;

   // --- SRAM Side (Bridge Input from RAM) ---
   logic				      bridge_mem_req;    // Did the bridge ask the RAM for data?
   logic				      bridge_mem_rvalid; // Did the RAM give data back to the bridge?
   logic [63:0]				      bridge_mem_rdata;
   assign bridge_mem_req    = i_soc.i_ram_exec_slave_0.i_bridge.mem_req_o;
   assign bridge_mem_rvalid = i_soc.i_ram_exec_slave_0.i_bridge.mem_rvalid_i;
   assign bridge_mem_rdata  = i_soc.i_ram_exec_slave_0.i_bridge.mem_rdata_i;

   // data arriving at the cpu
   logic [63:0]				      cpu_view_data;
   assign cpu_view_data = i_soc.i_cpu_bfm.ext_mst_resp_i.r.data;
endmodule
