// ============================================================================
// Module: cpu_cv32e40p_axi
// CV32E40P (OpenHW Group, deps/cv32e40p) with its own local memories and an
// AXI master port to the SoC crossbar (from bnn-accelerator, without the
// timer):
//
//   0x3000_0000  ITCM (ITCM_BYTES): code and constants; the instruction port
//                fetches only from here (single cycle), the data port reads
//                and writes it too (constants; then the fetch waits a cycle)
//   0x3010_0000  DTCM (DTCM_BYTES): data, stacks (single cycle)
//   other        AXI master (SoC crossbar): SRAMs, NPU and peripheral
//                registers; one access at a time (32-bit data on the 64-bit
//                bus, lane from address bit 2)
//
// Only this core reaches the ITCM and the DTCM: the addresses are decoded
// here and never go to the crossbar.
//
// Core options: RV32IMC, COREV_PULP = 1 (PULP extensions: cv.cnt popcount,
// post-increment loads, hardware loops), FPU = 1 with ZFINX = 1 (single
// precision in the integer registers).
// Interrupts: irq_i[11] machine external (level). There is no timer: the
// timer interrupt (irq 7) is 0. Boot at the ITCM; the core starts when
// fetch_en_i is 1.
//
// ITCM and DTCM are sram_behavioral instances (i_itcm, i_dtcm), single port.
// The ITCM has an arbiter in front (fetch and data port; the data port goes
// first). ITCM contents: ItcmInit ($readmemh, one 32-bit word per line;
// "" = none), or a testbench writes i_itcm.mem / i_dtcm.mem (backdoor).
//
// Simulation only: writes to 0x2000_0000 (one character) and 0x2000_0004
// (exit code, 0 = pass) form a console (as for the PicoRV32); they also go
// to the crossbar, which answers DECERR (ignored).
// ============================================================================
module cpu_cv32e40p_axi #(
   parameter type         axi_lite_req_t  = logic,
   parameter type         axi_lite_resp_t = logic,
   parameter type         axi_req_t       = logic,
   parameter type         axi_resp_t      = logic,
   parameter int unsigned AxiDataWidth    = 64,
   parameter int unsigned ITCM_BYTES      = 65536,
   parameter int unsigned DTCM_BYTES      = 65536,
   parameter string       ItcmInit        = ""
) (
   input  logic        clk_i,
   input  logic        rst_ni,
   input  logic        fetch_en_i,
   input  logic        ext_irq_i,     // machine external interrupt (level)
   output axi_req_t    axi_req_o,
   input  axi_resp_t   axi_resp_i
);

   localparam logic [31:0] ITCM_BASE  = 32'h3000_0000;
   localparam logic [31:0] DTCM_BASE  = 32'h3010_0000;
   localparam int unsigned IAW = $clog2(ITCM_BYTES / 4);
   localparam int unsigned DAW = $clog2(DTCM_BYTES / 4);

   // ------------------------------------------------------------------------
   // Core
   // ------------------------------------------------------------------------
   logic        instr_req, instr_gnt, instr_rvalid;
   logic [31:0] instr_addr, instr_rdata;
   logic        data_req, data_gnt, data_rvalid, data_we;
   logic [3:0]  data_be;
   logic [31:0] data_addr, data_wdata, data_rdata;
   logic [31:0] irq;

   assign irq = 32'(ext_irq_i) << 11;

   cv32e40p_top #(
      .COREV_PULP       ( 1 ),
      .COREV_CLUSTER    ( 0 ),
      .FPU              ( 1 ),
      .FPU_ADDMUL_LAT   ( 0 ),
      .FPU_OTHERS_LAT   ( 0 ),
      .ZFINX            ( 1 ),
      .NUM_MHPMCOUNTERS ( 1 )
   ) i_core (
      .clk_i               ( clk_i        ),
      .rst_ni              ( rst_ni       ),
      .pulp_clock_en_i     ( 1'b1         ),
      .scan_cg_en_i        ( 1'b0         ),
      .boot_addr_i         ( ITCM_BASE    ),
      .mtvec_addr_i        ( ITCM_BASE    ),
      .dm_halt_addr_i      ( ITCM_BASE    ),
      .hart_id_i           ( 32'd0        ),
      .dm_exception_addr_i ( ITCM_BASE    ),
      .instr_req_o         ( instr_req    ),
      .instr_gnt_i         ( instr_gnt    ),
      .instr_rvalid_i      ( instr_rvalid ),
      .instr_addr_o        ( instr_addr   ),
      .instr_rdata_i       ( instr_rdata  ),
      .data_req_o          ( data_req     ),
      .data_gnt_i          ( data_gnt     ),
      .data_rvalid_i       ( data_rvalid  ),
      .data_we_o           ( data_we      ),
      .data_be_o           ( data_be      ),
      .data_addr_o         ( data_addr    ),
      .data_wdata_o        ( data_wdata   ),
      .data_rdata_i        ( data_rdata   ),
      .irq_i               ( irq          ),
      .irq_ack_o           (              ),
      .irq_id_o            (              ),
      .debug_req_i         ( 1'b0         ),
      .debug_havereset_o   (              ),
      .debug_running_o     (              ),
      .debug_halted_o      (              ),
      .fetch_enable_i      ( fetch_en_i   ),
      .core_sleep_o        (              )
   );

   // ------------------------------------------------------------------------
   // Data port decode
   // ------------------------------------------------------------------------
   logic d_itcm, d_dtcm, d_axi;
   assign d_itcm = (data_addr[31:IAW+2] == ITCM_BASE[31:IAW+2]);
   assign d_dtcm = (data_addr[31:DAW+2] == DTCM_BASE[31:DAW+2]);
   assign d_axi  = !d_itcm && !d_dtcm;

   // ------------------------------------------------------------------------
   // Local memories: two single-port SRAMs (sram_behavioral, the same model
   // as the SoC SRAMs; the ASIC or FPGA flow can swap in a memory macro)
   //
   //   ITCM  two users: instruction fetch and data port (constants). A small
   //         arbiter decides per cycle: the data port goes first, the fetch
   //         waits one cycle (instr_gnt = 0). Later a third input (program
   //         loading over a slave port) can be added here.
   //   DTCM  one user: the data port.
   //
   // A data access is granted at once and answered one cycle later; it waits
   // while an AXI access is open, so that the answers stay in order.
   // ------------------------------------------------------------------------
   logic        loc_go, loc_rv_q, loc_itcm_q;
   logic        ax_busy_q, ax_rv_q;
   logic [31:0] ax_rd_q;
   logic        itcm_d_go, dtcm_go;   // data port to the ITCM / the DTCM
   logic        i_rv_q;

   assign loc_go    = data_req && !d_axi && !ax_busy_q;
   assign itcm_d_go = loc_go && d_itcm;
   assign dtcm_go   = loc_go && d_dtcm;

   // ITCM arbiter: the data port first, the fetch otherwise
   assign instr_gnt = instr_req && !itcm_d_go;

   logic           itcm_req, itcm_we;
   logic [IAW-1:0] itcm_addr;
   logic [31:0]    itcm_wdata, itcm_rdata;
   logic [3:0]     itcm_be;

   assign itcm_req   = itcm_d_go || instr_gnt;
   assign itcm_we    = itcm_d_go && data_we;
   assign itcm_addr  = itcm_d_go ? data_addr[IAW+1:2] : instr_addr[IAW+1:2];
   assign itcm_wdata = data_wdata;
   assign itcm_be    = data_be;

   sram_behavioral #(
      .DataWidth ( 32             ),
      .MemDepth  ( ITCM_BYTES / 4 ),
      .InitFile  ( ItcmInit       )
   ) i_itcm (
      .clk_i    ( clk_i      ),
      .rst_ni   ( rst_ni     ),
      .req_i    ( itcm_req   ),
      .we_i     ( itcm_we    ),
      .addr_i   ( itcm_addr  ),
      .wdata_i  ( itcm_wdata ),
      .be_i     ( itcm_be    ),
      .rvalid_o (            ),   // own valid flags below (fetch or data)
      .rdata_o  ( itcm_rdata )
   );

   logic [31:0] dtcm_rdata;

   sram_behavioral #(
      .DataWidth ( 32             ),
      .MemDepth  ( DTCM_BYTES / 4 )
   ) i_dtcm (
      .clk_i    ( clk_i              ),
      .rst_ni   ( rst_ni             ),
      .req_i    ( dtcm_go            ),
      .we_i     ( data_we            ),
      .addr_i   ( data_addr[DAW+1:2] ),
      .wdata_i  ( data_wdata         ),
      .be_i     ( data_be            ),
      .rvalid_o (                    ),
      .rdata_o  ( dtcm_rdata         )
   );

   // answers one cycle later: whose request was it?
   always_ff @(posedge clk_i or negedge rst_ni)
     if (!rst_ni) begin
        i_rv_q     <= 1'b0;
        loc_rv_q   <= 1'b0;
        loc_itcm_q <= 1'b0;
     end else begin
        i_rv_q     <= instr_gnt;
        loc_rv_q   <= loc_go;
        if (loc_go) loc_itcm_q <= d_itcm;
     end

   assign instr_rvalid = i_rv_q;
   assign instr_rdata  = itcm_rdata;

   // ------------------------------------------------------------------------
   // AXI accesses: OBI -> AXI4-Lite (one at a time) -> AXI4
   // ------------------------------------------------------------------------
   axi_lite_req_t  lite_req;
   axi_lite_resp_t lite_resp;
   logic        ax_we_q, ax_aw_q, ax_w_q, ax_ar_q;
   logic [31:0] ax_addr_q, ax_wdata_q;
   logic [3:0]  ax_be_q;
   logic        ax_go;

   assign ax_go = data_req && d_axi && !ax_busy_q;

   always_comb begin
      lite_req = '0;
      lite_req.aw_valid = ax_busy_q && ax_we_q && !ax_aw_q;
      lite_req.aw.addr  = ax_addr_q;
      lite_req.w_valid  = ax_busy_q && ax_we_q && !ax_w_q;
      if (AxiDataWidth == 64) begin
         lite_req.w.data = ax_addr_q[2] ? {ax_wdata_q, 32'b0} : {32'b0, ax_wdata_q};
         lite_req.w.strb = ax_addr_q[2] ? {ax_be_q, 4'b0}     : {4'b0, ax_be_q};
      end else begin
         lite_req.w.data = ax_wdata_q;
         lite_req.w.strb = ax_be_q;
      end
      lite_req.b_ready  = 1'b1;
      lite_req.ar_valid = ax_busy_q && !ax_we_q && !ax_ar_q;
      lite_req.ar.addr  = ax_addr_q;
      lite_req.r_ready  = 1'b1;
   end

   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         ax_busy_q <= 1'b0;  ax_we_q <= 1'b0;  ax_aw_q <= 1'b0;  ax_w_q <= 1'b0;  ax_ar_q <= 1'b0;
         ax_addr_q <= '0;  ax_wdata_q <= '0;  ax_be_q <= '0;  ax_rv_q <= 1'b0;  ax_rd_q <= '0;
      end else begin
         ax_rv_q <= 1'b0;
         if (ax_go) begin
            ax_busy_q  <= 1'b1;
            ax_we_q    <= data_we;
            ax_addr_q  <= data_addr;
            ax_wdata_q <= data_wdata;
            ax_be_q    <= data_be;
            ax_aw_q    <= 1'b0;
            ax_w_q     <= 1'b0;
            ax_ar_q    <= 1'b0;
         end
         if (lite_req.aw_valid && lite_resp.aw_ready) ax_aw_q <= 1'b1;
         if (lite_req.w_valid  && lite_resp.w_ready)  ax_w_q  <= 1'b1;
         if (lite_req.ar_valid && lite_resp.ar_ready) ax_ar_q <= 1'b1;
         if (ax_busy_q && ax_we_q && lite_resp.b_valid) begin
            ax_busy_q <= 1'b0;
            ax_rv_q   <= 1'b1;
         end
         if (ax_busy_q && !ax_we_q && lite_resp.r_valid) begin
            ax_busy_q <= 1'b0;
            ax_rv_q   <= 1'b1;
            ax_rd_q   <= (AxiDataWidth == 64) ? (ax_addr_q[2] ? lite_resp.r.data[63:32] : lite_resp.r.data[31:0])
                                              : lite_resp.r.data[31:0];
         end
      end
   end

   axi_lite_to_axi #(
      .AxiDataWidth ( AxiDataWidth    ),
      .req_lite_t   ( axi_lite_req_t  ),
      .resp_lite_t  ( axi_lite_resp_t ),
      .axi_req_t    ( axi_req_t       ),
      .axi_resp_t   ( axi_resp_t      )
   ) i_lite_to_axi (
      .slv_req_lite_i  ( lite_req   ),
      .slv_resp_lite_o ( lite_resp  ),
      .slv_aw_cache_i  ( 4'b0000    ),
      .slv_ar_cache_i  ( 4'b0000    ),
      .mst_req_o       ( axi_req_o  ),
      .mst_resp_i      ( axi_resp_i )
   );

   // ------------------------------------------------------------------------
   // OBI response: one transfer in flight per path; local or AXI
   // ------------------------------------------------------------------------
   assign data_gnt    = loc_go || ax_go;
   assign data_rvalid = loc_rv_q || ax_rv_q;
   assign data_rdata  = !loc_rv_q ? ax_rd_q : loc_itcm_q ? itcm_rdata : dtcm_rdata;

`ifndef SYNTHESIS
   // ------------------------------------------------------------------------
   // Simulation console (as cpu_picorv32_axi)
   // ------------------------------------------------------------------------
   localparam logic [31:0] SimConsoleAddr = 32'h2000_0000;
   localparam logic [31:0] SimExitAddr    = 32'h2000_0004;
   logic        sim_exit = 1'b0;
   logic [31:0] sim_exit_code = '0;
   string       sim_line = "";

   always @(posedge clk_i) begin
      if (rst_ni && ax_go && data_we) begin
         if (data_addr == SimConsoleAddr) begin
            if (data_wdata[7:0] == 8'h0A) begin
               $display("[FW] %s", sim_line);
               sim_line = "";
            end else if (data_wdata[7:0] != 8'h0D) begin
               sim_line = $sformatf("%s%c", sim_line, data_wdata[7:0]);
            end
         end else if (data_addr == SimExitAddr) begin
            sim_exit      <= 1'b1;
            sim_exit_code <= data_wdata;
            $display("[FW] exit code %0d at %0t (CV32E40P)", data_wdata, $time);
         end
      end
   end

   // a fetch outside the ITCM is an error of the program
   always @(posedge clk_i)
     if (rst_ni && instr_req && instr_addr[31:IAW+2] != ITCM_BASE[31:IAW+2])
       $error("cpu_cv32e40p_axi: instruction fetch outside the ITCM at %h", instr_addr);
`endif

endmodule
