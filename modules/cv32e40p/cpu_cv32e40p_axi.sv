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
//                registers; obi_to_axi (pulp-platform/axi_obi), up to 2
//                accesses in flight (32-bit data on the 64-bit bus, lane
//                from address bit 2)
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
`include "obi/typedef.svh"

module cpu_cv32e40p_axi #(
   parameter type         axi_req_t       = logic,
   parameter type         axi_resp_t      = logic,
   parameter int unsigned AxiDataWidth    = 64,
   parameter int unsigned AxiUserWidth    = 1,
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
   // A local access is granted at once and answered one cycle later. The
   // answers must come back in order: a local access waits while AXI
   // accesses are open (an AXI answer always comes later than one cycle).
   // ------------------------------------------------------------------------
   logic        loc_go, loc_rv_q, loc_itcm_q;
   logic        ax_busy;              // AXI accesses still open
   logic        itcm_d_go, dtcm_go;   // data port to the ITCM / the DTCM
   logic        i_rv_q;

   assign loc_go    = data_req && !d_axi && !ax_busy;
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
   // AXI accesses: OBI -> AXI4 with obi_to_axi (pulp-platform/axi_obi)
   //   - the 32-bit word goes to the right half of the 64-bit bus
   //   - up to MaxAxiReq accesses in flight, answers in order (AXI ID 0)
   //   - bus errors (DECERR, SLVERR) are ignored: the CV32E40P has no
   //     error input on its data port
   // ------------------------------------------------------------------------
   localparam obi_pkg::obi_cfg_t ObiCfg =
     obi_pkg::obi_default_cfg(32, 32, 1, obi_pkg::ObiMinimalOptionalConfig);
   `OBI_TYPEDEF_DEFAULT_ALL(cv32_obi, ObiCfg)

   localparam int unsigned MaxAxiReq = 2;   // the core has at most 2 loads/stores open

   cv32_obi_req_t obi_req;
   cv32_obi_rsp_t obi_rsp;
   logic          ax_go;
   logic [$clog2(MaxAxiReq+1)-1:0] ax_open_q;   // accesses in flight

   always_comb begin
      obi_req         = '0;
      obi_req.req     = data_req && d_axi;
      obi_req.a.addr  = data_addr;
      obi_req.a.we    = data_we;
      obi_req.a.be    = data_be;
      obi_req.a.wdata = data_wdata;
   end

   assign ax_go     = obi_req.req && obi_rsp.gnt;
   assign ax_busy = (ax_open_q != '0);

   always_ff @(posedge clk_i or negedge rst_ni)
     if (!rst_ni) ax_open_q <= '0;
     else         ax_open_q <= ax_open_q + ax_go - obi_rsp.rvalid;

   obi_to_axi #(
      .ObiCfg       ( ObiCfg         ),
      .obi_req_t    ( cv32_obi_req_t ),
      .obi_rsp_t    ( cv32_obi_rsp_t ),
      .AxiLite      ( 1'b0           ),
      .AxiAddrWidth ( 32             ),
      .AxiDataWidth ( AxiDataWidth   ),
      .AxiUserWidth ( AxiUserWidth   ),
      .axi_req_t    ( axi_req_t      ),
      .axi_rsp_t    ( axi_resp_t     ),
      .MaxRequests  ( MaxAxiReq      )
   ) i_obi_to_axi (
      .clk_i               ( clk_i      ),
      .rst_ni              ( rst_ni     ),
      .obi_req_i           ( obi_req    ),
      .obi_rsp_o           ( obi_rsp    ),
      .user_i              ( '0         ),
      .axi_req_o           ( axi_req_o  ),
      .axi_rsp_i           ( axi_resp_i ),
      .axi_rsp_channel_sel (            ),
      .axi_rsp_b_user_o    (            ),
      .axi_rsp_r_user_o    (            ),
      .obi_rsp_user_i      ( '0         )
   );

   // ------------------------------------------------------------------------
   // OBI response to the core: local (one cycle) or AXI (in order)
   // ------------------------------------------------------------------------
   assign data_gnt    = loc_go || ax_go;
   assign data_rvalid = loc_rv_q || obi_rsp.rvalid;
   assign data_rdata  = !loc_rv_q ? obi_rsp.r.rdata : loc_itcm_q ? itcm_rdata : dtcm_rdata;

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
      if (rst_ni && ax_go && data_we) begin   // console: on the AXI grant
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
