`include "uvm_macros.svh"
`include "axi_mon_connect.svh"
import uvm_pkg::*;
import test_pkg::*; // Import package containing tests and environment

// Parameters: the accelerator in the NPU wrapper and its configuration
// (Verilator -G..., run_soc_tb.sh 'bnn' sets the WS 16/128 candidate).
// Default: the stub accelerator, as for the npu_stub_* tests.
module soc_uvm_tb #(
   parameter bit          NpuBnn      = 0,     // 0: stub, 1: BNN core
   parameter int unsigned BnnM        = 8,     // computing units
   parameter int unsigned BnnN        = 64,    // XNOR gates per unit
   parameter int unsigned BnnDataflow = 0,     // 0 OS, 1 WS
   parameter int unsigned BnnR        = 64,    // WS: accumulators per unit (max. columns)
   parameter bit          BnnSplit    = 0,     // input SRAM and second read DMA
   parameter bit          BnnXbuf     = 0,     // WS: input buffer in the core
   parameter int unsigned BnnXbDepth  = 256,   // input buffer depth (chunks)
   parameter bit          BnnWpre     = 0      // WS + split: weight prefetch
);
   // ---------------------------
   // Clock & Reset Generation
   // ---------------------------
   logic clk;
   logic rst_n;

   initial clk = 0;
   always #5 clk = ~clk;

   initial begin
      rst_n = 1'b0;
      repeat (10) @(posedge clk);
      rst_n = 1'b1;
   end

   // ---------------------------
   // Waveform Dumping
   // ---------------------------
   // only with the plusarg +WAVES (run_soc_tb.sh 'wf' passes it): dumping
   // every signal slows long runs and regressions down a lot
   initial begin
      if ($test$plusargs("WAVES")) begin
         $dumpfile("dump.fst");
         $dumpvars(0, soc_uvm_tb);
      end
   end

   // ---------------------------
   // SPI Test Signals
   // ---------------------------
   logic test_mode = 1'b0;
   logic spi_sclk  = 1'b0;
   logic spi_cs    = 1'b1;
   logic [1:0] spi_mode;
   logic       spi_sdi0 = 1'b0, spi_sdi1 = 1'b0, spi_sdi2 = 1'b0, spi_sdi3 = 1'b0;
   logic       spi_sdo0, spi_sdo1, spi_sdo2, spi_sdo3;


   // Instantiate the interface, binding it to the BFM's request/response structs
   cpu_bfm_if bfm_vif (
		       .clk          (clk),
		       .rst_n        (rst_n),
		       .ext_mst_req  (i_soc.i_cpu_bfm.ext_mst_req_o),
		       .ext_mst_resp (i_soc.i_cpu_bfm.ext_mst_resp_i)
		       );

   // ---------------------------
   // Passive monitors on the two AXI ports of the NPU wrapper
   // ---------------------------
   axi_mon_if npu_cfg_vif (.clk(clk), .rst_n(rst_n));   // CPU -> NPU registers
   axi_mon_if npu_dat_vif (.clk(clk), .rst_n(rst_n));   // NPU DMAs -> SRAM
   // connect axi signals in soc (dut) with virtual interfaces
   `AXI_MON_CONNECT(npu_cfg_vif, i_soc.i_npu_top.slv_req_i, i_soc.i_npu_top.slv_resp_o)
   `AXI_MON_CONNECT(npu_dat_vif, i_soc.i_npu_top.mst_req_o, i_soc.i_npu_top.mst_resp_i)
   // second read DMA of the wrapper (BnnSplit: inputs from the input SRAM);
   // without BnnSplit its port is tied to 0 and the monitor sees nothing
   axi_mon_if npu_dx_vif (.clk(clk), .rst_n(rst_n));
   `AXI_MON_CONNECT(npu_dx_vif, i_soc.i_npu_top.mst2_req_o, i_soc.i_npu_top.mst2_resp_i)

   // print every handshake
   // temporary check for step 1: print every handshake (removed in step 1b)
   /*
    always @(posedge clk) begin
    if (npu_cfg_vif.aw_valid && npu_cfg_vif.aw_ready)
    $display("[%0t] CFG AW addr=%h", $time, npu_cfg_vif.aw_addr);
    if (npu_cfg_vif.w_valid && npu_cfg_vif.w_ready)
    $display("[%0t] CFG W  data=%h", $time, npu_cfg_vif.w_data);
    if (npu_dat_vif.ar_valid && npu_dat_vif.ar_ready)
    $display("[%0t] DAT AR addr=%h len=%0d id=%0d", $time, npu_dat_vif.ar_addr, npu_dat_vif.ar_len, npu_dat_vif.ar_id);
    if (npu_dat_vif.r_valid && npu_dat_vif.r_ready)
    $display("[%0t] DAT R  data=%h last=%b", $time, npu_dat_vif.r_data, npu_dat_vif.r_last);
    if (npu_dat_vif.aw_valid && npu_dat_vif.aw_ready)
    $display("[%0t] DAT AW addr=%h len=%0d", $time, npu_dat_vif.aw_addr, npu_dat_vif.aw_len);
    if (npu_dat_vif.w_valid && npu_dat_vif.w_ready)
    $display("[%0t] DAT W  data=%h last=%b", $time, npu_dat_vif.w_data, npu_dat_vif.w_last);
    if (npu_dat_vif.b_valid && npu_dat_vif.b_ready)
    $display("[%0t] DAT B  id=%0d resp=%0d", $time, npu_dat_vif.b_id, npu_dat_vif.b_resp);
   end
    */
   
   // ---------------------------
   // DUT Instantiation
   // ---------------------------
   soc #(
	 .SocAddrWidth ( 32 ),
	 .SocDataWidth ( 64 ),
	 .SocIdWidth   ( 4  ),
	 .NpuCore      ( NpuBnn ? "BNN" : "STUB" ),
	 .BnnM         ( BnnM ),
	 .BnnN         ( BnnN ),
	 .BnnDataflow  ( BnnDataflow ),
	 .BnnR         ( BnnR ),
	 .BnnSplit     ( BnnSplit ),
	 .BnnXbuf      ( BnnXbuf ),
	 .BnnXbDepth   ( BnnXbDepth ),
	 .BnnWpre      ( BnnWpre )
	 ) i_soc (
		  .clk_i       ( clk       ),
		  .rst_ni      ( rst_n ),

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

   // ---------------------------
   // UVM Bootstrapper
   // ---------------------------
   initial begin
      // Publish the virtual interface handles to uvm_config_db
      uvm_config_db#(virtual cpu_bfm_if)::set(null, "*", "vif", bfm_vif);
      uvm_config_db#(virtual axi_mon_if)::set(null, "*", "npu_cfg_vif", npu_cfg_vif);
      uvm_config_db#(virtual axi_mon_if)::set(null, "*", "npu_dat_vif", npu_dat_vif);
      uvm_config_db#(virtual axi_mon_if)::set(null, "*", "npu_dx_vif",  npu_dx_vif);
      // hardware configuration for the tests (a BNN test checks that it runs
      // on a BNN build and takes M, N, ... from here)
      uvm_config_db#(int)::set(null, "*", "NpuBnn",      NpuBnn);
      uvm_config_db#(int)::set(null, "*", "BnnM",        BnnM);
      uvm_config_db#(int)::set(null, "*", "BnnN",        BnnN);
      uvm_config_db#(int)::set(null, "*", "BnnDataflow", BnnDataflow);
      uvm_config_db#(int)::set(null, "*", "BnnR",        BnnR);
      uvm_config_db#(int)::set(null, "*", "BnnSplit",    BnnSplit);
      uvm_config_db#(int)::set(null, "*", "BnnXbuf",     BnnXbuf);
      uvm_config_db#(int)::set(null, "*", "BnnXbDepth",  BnnXbDepth);
      uvm_config_db#(int)::set(null, "*", "BnnWpre",     BnnWpre);

      // Kicks off UVM phase manager (test name can be passed via command line +UVM_TESTNAME=soc_dma_test)
      //run_test("base_test");
      run_test("soc_sram_read_write_test");
   end
endmodule
