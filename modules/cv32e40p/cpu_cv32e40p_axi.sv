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
// The core's own accesses to the ITCM and the DTCM are decoded here and
// never go to the crossbar.
//
// TCM slave port (tcm_req_i): the rest of the SoC (PicoRV32, SPI, BFM)
// reaches both TCMs at the same addresses through the crossbar, e.g. to load
// a program before the core starts, or to pass data while it runs. The port
// (axi_to_mem, pulp-platform/axi) splits each 64-bit beat into two 32-bit
// accesses and does them one after the other (lower half first). It has the
// highest priority at both TCMs: a core access to the same TCM waits a cycle.
//
// Control port (ctrl_req_i): CV32E40P control and status registers
// (regs/cv32e40p_ctrl_regs.rdl, PeakRDL): start the core (fetch_en), hold it
// in reset (core_reset), its state (in_reset, sleep), and two doorbells
// (to the core: fast interrupt 16; to the host CPU: db_host_irq_o). The core starts
// when fetch_en_i (e.g. a parameter of the SoC) or REG_CTRL.fetch_en is 1.
// Only the core is reset by core_reset: the TCMs, both slave ports and the
// AXI master port keep running, so an AXI access that was open at the reset
// still completes (its answer is dropped).
//
// Core options: RV32IMC, COREV_PULP = 1 (PULP extensions: cv.cnt popcount,
// post-increment loads, hardware loops), FPU = 1 with ZFINX = 1 (single
// precision in the integer registers).
// Interrupts (level): irq 11 machine external (ext_irq_i), irq 16 (first
// fast interrupt) the doorbell REG_DB_CV32. There is no timer: the timer
// interrupt (irq 7) is 0.
// Memory layout of the ITCM: 0x3000_0000 vector table (mtvec, vectored:
// exceptions at +0x00, interrupt i at +4*i, 32 entries), 0x3000_0080 boot
// address (first instruction after the reset).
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
   parameter type         tcm_req_t       = logic,   // TCM and control slave ports (AXI4)
   parameter type         tcm_resp_t      = logic,
   parameter type         axi_lite_req_t  = logic,   // inside: control registers
   parameter type         axi_lite_resp_t = logic,
   parameter int unsigned AxiDataWidth    = 64,
   parameter int unsigned AxiUserWidth    = 1,
   parameter int unsigned TcmIdWidth      = 8,       // AXI ID width of the slave port
   // TCM bases and sizes (bytes, powers of two, base aligned to the size);
   // the SoC address map uses the same values
   parameter logic [31:0] ITCM_BASE       = 32'h3000_0000,
   parameter logic [31:0] DTCM_BASE       = 32'h3010_0000,
   parameter int unsigned ITCM_BYTES      = 65536,
   parameter int unsigned DTCM_BYTES      = 65536,
   parameter string       ItcmInit        = ""
) (
   input  logic        clk_i,
   input  logic        rst_ni,
   input  logic        fetch_en_i,    // start after the reset (or REG_CTRL.fetch_en)
   input  logic        ext_irq_i,     // machine external interrupt (level)
   output axi_req_t    axi_req_o,     // master port: core -> crossbar
   input  axi_resp_t   axi_resp_i,
   input  tcm_req_t    tcm_req_i,     // slave port: crossbar -> ITCM/DTCM
   output tcm_resp_t   tcm_resp_o,
   input  tcm_req_t    ctrl_req_i,    // slave port: crossbar -> control registers
   output tcm_resp_t   ctrl_resp_o,
   output logic        db_host_irq_o  // doorbell to the host CPU (REG_DB_PICO.pending)
);

   localparam logic [31:0] BOOT_ADDR = ITCM_BASE + 32'h80;   // after the vector table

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

   logic db_cv32;       // doorbell to the core (REG_DB_CV32.pending)

   assign irq = (32'(ext_irq_i) << 11) | (32'(db_cv32) << 16);

   logic core_rst_n;    // the core's own reset (control register, see below)
   logic core_fetch_en;
   logic core_sleep;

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
      .rst_ni              ( core_rst_n   ),
      .pulp_clock_en_i     ( 1'b0         ),   // unused with COREV_CLUSTER = 0: tie to 0
      .scan_cg_en_i        ( 1'b0         ),
      .boot_addr_i         ( BOOT_ADDR    ),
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
      .fetch_enable_i      ( core_fetch_en ),
      .core_sleep_o        ( core_sleep    )
   );

   // ------------------------------------------------------------------------
   // Data port decode
   // ------------------------------------------------------------------------
   logic d_itcm, d_dtcm, d_axi;
   assign d_itcm = (data_addr[31:IAW+2] == ITCM_BASE[31:IAW+2]);
   assign d_dtcm = (data_addr[31:DAW+2] == DTCM_BASE[31:DAW+2]);
   assign d_axi  = !d_itcm && !d_dtcm;

   // ------------------------------------------------------------------------
   // TCM slave port: AXI4 -> 32-bit memory accesses (axi_to_mem)
   //
   // axi_to_mem cuts every 64-bit beat into NB = 2 halves ("banks", 32 bit
   // each) and expects one answer (rvalid) per half, also for writes. Here
   // both halves go to the same single-port TCM, so they are done one after
   // the other: half 0, half 1, half 0, ... (pointer s_ptr_q). The slave
   // port has the highest priority at the TCMs, so a granted half is always
   // answered exactly one cycle later.
   // Order of the answers: with OutFifoDepth = 1 (default) axi_to_mem takes
   // the next beat only when all halves of the previous one are granted. The
   // fixed order keeps it correct also with deeper FIFOs: every beat fills
   // all halves at once (HideStrb = 0), so the half in turn always belongs
   // to the oldest beat (serving "the lowest half first" would not).
   // ------------------------------------------------------------------------
   localparam int unsigned NB = AxiDataWidth / 32;           // halves per beat
   localparam int unsigned PW = (NB > 1) ? $clog2(NB) : 1;

   logic [NB-1:0]       s_req, s_gnt, s_we, s_rvalid;
   logic [NB-1:0][31:0] s_addr, s_wdata, s_rdata;
   logic [NB-1:0][3:0]  s_be;

   axi_to_mem #(
      .axi_req_t  ( tcm_req_t    ),
      .axi_resp_t ( tcm_resp_t   ),
      .AddrWidth  ( 32           ),
      .DataWidth  ( AxiDataWidth ),
      .IdWidth    ( TcmIdWidth   ),
      .NumBanks   ( NB           ),
      .BufDepth   ( 1            ),   // answer latency: 1 cycle
      .HideStrb   ( 1'b0         )    // every beat uses all halves (see above)
   ) i_tcm_slave (
      .clk_i        ( clk_i      ),
      .rst_ni       ( rst_ni     ),
      .busy_o       (            ),
      .axi_req_i    ( tcm_req_i  ),
      .axi_resp_o   ( tcm_resp_o ),
      .mem_req_o    ( s_req      ),
      .mem_gnt_i    ( s_gnt      ),
      .mem_addr_o   ( s_addr     ),
      .mem_wdata_o  ( s_wdata    ),
      .mem_strb_o   ( s_be       ),
      .mem_atop_o   (            ),   // no atomics: the crossbar has no ATOP filter,
      .mem_we_o     ( s_we       ),   // the masters of this SoC send none
      .mem_rvalid_i ( s_rvalid   ),
      .mem_rdata_i  ( s_rdata    )
   );

   logic [PW-1:0] s_ptr_q, s_ptr_d;   // the half whose turn it is
   logic          s_go;               // slave access this cycle
   logic          s_itcm;             // ... to the ITCM (else the DTCM)
   logic [31:0]   s_a;                // its byte address

   assign s_go   = s_req[s_ptr_q];
   assign s_a    = s_addr[s_ptr_q];
   assign s_itcm = (s_a[31:IAW+2] == ITCM_BASE[31:IAW+2]);   // crossbar sends only TCM addresses
   assign s_ptr_d = (s_ptr_q == PW'(NB-1)) ? '0 : s_ptr_q + 1'b1;

   always_comb begin
      s_gnt          = '0;
      s_gnt[s_ptr_q] = s_go;
   end

   logic          s_rv_q, s_itcm_q;
   logic [PW-1:0] s_ptr_rv_q;         // the half answered in this cycle

   always_ff @(posedge clk_i or negedge rst_ni)
     if (!rst_ni) begin
        s_ptr_q    <= '0;
        s_rv_q     <= 1'b0;
        s_itcm_q   <= 1'b0;
        s_ptr_rv_q <= '0;
     end else begin
        s_rv_q <= s_go;
        if (s_go) begin
           s_ptr_q    <= s_ptr_d;
           s_itcm_q   <= s_itcm;
           s_ptr_rv_q <= s_ptr_q;
        end
     end

   logic s_go_itcm, s_go_dtcm;
   assign s_go_itcm = s_go &&  s_itcm;
   assign s_go_dtcm = s_go && !s_itcm;

   // ------------------------------------------------------------------------
   // Local memories: two single-port SRAMs (sram_behavioral, the same model
   // as the SoC SRAMs; the ASIC or FPGA flow can swap in a memory macro)
   //
   // Who may use a TCM in this cycle (one access per cycle and TCM):
   //   ITCM  1. slave port  2. core data port (constants)  3. instruction fetch
   //   DTCM  1. slave port  2. core data port
   // Whoever loses waits (gnt = 0) and tries again in the next cycle.
   //
   // A local access is granted at once and answered one cycle later. The
   // answers must come back in order: a local access waits while AXI
   // accesses are open (an AXI answer always comes later than one cycle).
   // ------------------------------------------------------------------------
   logic        loc_go, loc_rv_q, loc_itcm_q;
   logic        ax_busy;              // AXI accesses still open
   logic        itcm_d_go, dtcm_go;   // data port to the ITCM / the DTCM
   logic        i_rv_q;

   assign loc_go    = data_req && !d_axi && !ax_busy &&
                      !(d_itcm ? s_go_itcm : s_go_dtcm);   // TCM taken by the slave port
   assign itcm_d_go = loc_go && d_itcm;
   assign dtcm_go   = loc_go && d_dtcm;

   // ITCM arbiter: the slave port first, then the data port, the fetch last
   assign instr_gnt = instr_req && !s_go_itcm && !itcm_d_go;

   logic           itcm_req, itcm_we;
   logic [IAW-1:0] itcm_addr;
   logic [31:0]    itcm_wdata, itcm_rdata;
   logic [3:0]     itcm_be;

   always_comb begin
      itcm_req = s_go_itcm || itcm_d_go || instr_gnt;
      if (s_go_itcm) begin
         itcm_we    = s_we[s_ptr_q];
         itcm_addr  = s_a[IAW+1:2];
         itcm_wdata = s_wdata[s_ptr_q];
         itcm_be    = s_be[s_ptr_q];
      end else begin
         itcm_we    = itcm_d_go && data_we;
         itcm_addr  = itcm_d_go ? data_addr[IAW+1:2] : instr_addr[IAW+1:2];
         itcm_wdata = data_wdata;
         itcm_be    = data_be;
      end
   end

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

   logic           dtcm_req, dtcm_we;
   logic [DAW-1:0] dtcm_addr;
   logic [31:0]    dtcm_wdata, dtcm_rdata;
   logic [3:0]     dtcm_be;

   assign dtcm_req   = s_go_dtcm || dtcm_go;
   assign dtcm_we    = s_go_dtcm ? s_we[s_ptr_q]      : data_we;
   assign dtcm_addr  = s_go_dtcm ? s_a[DAW+1:2]       : data_addr[DAW+1:2];
   assign dtcm_wdata = s_go_dtcm ? s_wdata[s_ptr_q]   : data_wdata;
   assign dtcm_be    = s_go_dtcm ? s_be[s_ptr_q]      : data_be;

   sram_behavioral #(
      .DataWidth ( 32             ),
      .MemDepth  ( DTCM_BYTES / 4 )
   ) i_dtcm (
      .clk_i    ( clk_i      ),
      .rst_ni   ( rst_ni     ),
      .req_i    ( dtcm_req   ),
      .we_i     ( dtcm_we    ),
      .addr_i   ( dtcm_addr  ),
      .wdata_i  ( dtcm_wdata ),
      .be_i     ( dtcm_be    ),
      .rvalid_o (            ),
      .rdata_o  ( dtcm_rdata )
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

   // slave port answer: the same TCM read data for every half, rvalid for
   // the half that was served
   always_comb begin
      s_rvalid             = '0;
      s_rvalid[s_ptr_rv_q] = s_rv_q;
      for (int b = 0; b < NB; b++)
        s_rdata[b] = s_itcm_q ? itcm_rdata : dtcm_rdata;
   end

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

   // ------------------------------------------------------------------------
   // Control registers: AXI4 -> AXI4-Lite -> PeakRDL register block (as in
   // the data sampler)
   // ------------------------------------------------------------------------
   axi_lite_req_t  ctrl_axil_req;
   axi_lite_resp_t ctrl_axil_resp;

   axi_to_axi_lite #(
      .AxiAddrWidth    ( 32              ),
      .AxiDataWidth    ( AxiDataWidth    ),
      .AxiIdWidth      ( TcmIdWidth      ),   // ID width behind the crossbar
      .AxiUserWidth    ( AxiUserWidth    ),
      .AxiMaxWriteTxns ( 2               ),
      .AxiMaxReadTxns  ( 2               ),
      .FullBW          ( 1'b0            ),
      .FallThrough     ( 1'b1            ),
      .full_req_t      ( tcm_req_t       ),
      .full_resp_t     ( tcm_resp_t      ),
      .lite_req_t      ( axi_lite_req_t  ),
      .lite_resp_t     ( axi_lite_resp_t )
   ) i_ctrl_axi_to_lite (
      .clk_i      ( clk_i          ),
      .rst_ni     ( rst_ni         ),
      .test_i     ( 1'b0           ),
      .slv_req_i  ( ctrl_req_i     ),
      .slv_resp_o ( ctrl_resp_o    ),
      .mst_req_o  ( ctrl_axil_req  ),
      .mst_resp_i ( ctrl_axil_resp )
   );

   localparam int unsigned CAW = cv32e40p_ctrl_regs_pkg::CV32E40P_CTRL_REGS_MIN_ADDR_WIDTH;

   cv32e40p_ctrl_regs_pkg::cv32e40p_ctrl_regs__in_t  ctrl_hwif_in;
   cv32e40p_ctrl_regs_pkg::cv32e40p_ctrl_regs__out_t ctrl_hwif_out;
   logic [31:0] ctrl_rdata;

   cv32e40p_ctrl_regs i_ctrl_regs (
      .clk            ( clk_i                              ),
      .rst            ( !rst_ni                            ),
      .s_axil_awready ( ctrl_axil_resp.aw_ready            ),
      .s_axil_awvalid ( ctrl_axil_req.aw_valid             ),
      .s_axil_awaddr  ( ctrl_axil_req.aw.addr[CAW-1:0]     ),
      .s_axil_awprot  ( ctrl_axil_req.aw.prot              ),
      .s_axil_wready  ( ctrl_axil_resp.w_ready             ),
      .s_axil_wvalid  ( ctrl_axil_req.w_valid              ),
      // 32-bit registers on the 64-bit bus: take the half whose strobes are
      // set (a CPU writes a word at an address with bit 2 set into the upper
      // half), as in the data sampler
      .s_axil_wdata   ( (ctrl_axil_req.w.strb[3:0] != 4'h0) ? ctrl_axil_req.w.data[31:0]
                                                            : ctrl_axil_req.w.data[63:32] ),
      .s_axil_wstrb   ( ctrl_axil_req.w.strb[3:0] | ctrl_axil_req.w.strb[7:4] ),
      .s_axil_bready  ( ctrl_axil_req.b_ready              ),
      .s_axil_bvalid  ( ctrl_axil_resp.b_valid             ),
      .s_axil_bresp   ( ctrl_axil_resp.b.resp              ),
      .s_axil_arready ( ctrl_axil_resp.ar_ready            ),
      .s_axil_arvalid ( ctrl_axil_req.ar_valid             ),
      .s_axil_araddr  ( ctrl_axil_req.ar.addr[CAW-1:0]     ),
      .s_axil_arprot  ( ctrl_axil_req.ar.prot              ),
      .s_axil_rready  ( ctrl_axil_req.r_ready              ),
      .s_axil_rvalid  ( ctrl_axil_resp.r_valid             ),
      .s_axil_rdata   ( ctrl_rdata                         ),
      .s_axil_rresp   ( ctrl_axil_resp.r.resp              ),
      .hwif_in        ( ctrl_hwif_in                       ),
      .hwif_out       ( ctrl_hwif_out                      )
   );

   // the 32-bit register in both halves of the 64-bit bus
   assign ctrl_axil_resp.r.data = {(AxiDataWidth/32){ctrl_rdata}};

   // ------------------------------------------------------------------------
   // Core reset and start
   //   in_reset_q  1 from REG_CTRL.core_reset = 1 on; back to 0 only when
   //               core_reset = 0 and no AXI access of the core is open:
   //               an answer from before the reset goes to the core while it
   //               is still in reset (dropped), never to the restarted core
   //   core_rst_n  SoC reset or in_reset_q (from a flip-flop: no glitches,
   //               released synchronously to clk_i)
   // ------------------------------------------------------------------------
   logic in_reset_q;
   logic core_reset_req;   // REG_CTRL.core_reset

   assign core_reset_req = ctrl_hwif_out.REG_CTRL.core_reset.value;

   always_ff @(posedge clk_i or negedge rst_ni)
     if (!rst_ni)             in_reset_q <= 1'b0;
     else if (core_reset_req) in_reset_q <= 1'b1;
     else if (!ax_busy)       in_reset_q <= 1'b0;

   assign core_rst_n    = rst_ni && !in_reset_q;
   assign core_fetch_en = fetch_en_i || ctrl_hwif_out.REG_CTRL.fetch_en.value;

   assign ctrl_hwif_in.REG_STATUS.in_reset.next = in_reset_q;
   assign ctrl_hwif_in.REG_STATUS.sleep.next    = core_sleep;

   // ------------------------------------------------------------------------
   // Doorbells: a write of 1 to REG_DB_*_SET gives a one-cycle pulse, which
   // sets REG_DB_*.pending (set wins over a clear in the same cycle, so no
   // ring is lost); pending is the interrupt until the receiver clears it
   // ------------------------------------------------------------------------
   assign ctrl_hwif_in.REG_DB_CV32.pending.hwset = ctrl_hwif_out.REG_DB_CV32_SET.set.value;
   assign ctrl_hwif_in.REG_DB_PICO.pending.hwset = ctrl_hwif_out.REG_DB_PICO_SET.set.value;
   assign db_cv32       = ctrl_hwif_out.REG_DB_CV32.pending.value;
   assign db_host_irq_o = ctrl_hwif_out.REG_DB_PICO.pending.value;

`ifndef SYNTHESIS
   // ------------------------------------------------------------------------
   // Simulation console (as cpu_picorv32_axi, lines marked [CV32])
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
               $display("[CV32] %s", sim_line);
               sim_line = "";
            end else if (data_wdata[7:0] != 8'h0D) begin
               sim_line = $sformatf("%s%c", sim_line, data_wdata[7:0]);
            end
         end else if (data_addr == SimExitAddr) begin
            sim_exit      <= 1'b1;
            sim_exit_code <= data_wdata;
            $display("[CV32] exit code %0d at %0t", data_wdata, $time);
         end
      end
   end

   // a fetch outside the ITCM is an error of the program
   always @(posedge clk_i)
     if (rst_ni && instr_req && instr_addr[31:IAW+2] != ITCM_BASE[31:IAW+2])
       $error("cpu_cv32e40p_axi: instruction fetch outside the ITCM at %h", instr_addr);
`endif

endmodule
