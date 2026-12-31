`timescale 1ns/1ps
// ============================================================================
// Connection test of the CV32E40P in the SoC (no firmware: a few instruction
// words, encoded by hand)
//   ./run_soc_tb.sh cv32 CV32E40P   CV32E40P instead of the PicoRV32 (port 3)
//   ./run_soc_tb.sh cv32 BOTH       PicoRV32 (port 3) and CV32E40P (port 5)
//   +WAVES                          waveform dump.fst
//
// CV32E40P program (its ITCM, 0x3000_0000), checks one connection per step:
//   start       first fetch at 0x3000_0000 (clock, reset, fetch_en, ITCM)
//   ITCM data   lw of the constant 2.25 from the ITCM (0x3000_0080)
//   FPU         fadd.s 1.5 + 2.25 = 3.75, fmul.s 3.75 * 2.25 = 8.4375
//   ITCM data   sw / lw of the result at 0x3000_0084 (the ITCM arbiter: data
//               port and fetch want the single-port ITCM at the same time)
//   DTCM        sw / lw of the result at 0x3010_0000
//   AXI         8 x sw / lw at 0x1000_0100 (data SRAM, through the crossbar),
//               each lw followed by an ITCM lw (the answers must come back
//               in order, or a5 / s1 get the wrong value)
//   exit        exit code to 0x2000_0004: 0 if a5 = 8.4375 and s1 = 2.25,
//               then wfi (sleep)
// PicoRV32 program (Exec SRAM, Cpu = "BOTH" only), at the same time:
//   AXI         8 x sw / lw of 0x1234_5678 at 0x1000_0200 (data SRAM)
//
// TCM slave port (crossbar target 4), used by the BFM (crossbar port 0):
//   load        the CV32E40P stays stopped after the reset; the BFM writes
//               its program into the ITCM through the crossbar and reads it
//               back, and writes / reads a 64-bit word in the DTCM
//   while run   the BFM reads the ITCM again and again: the slave port meets
//               the fetch and the data port of the running core
//   after       the BFM reads the results in the ITCM and the DTCM
// Control registers (crossbar target 5, 0x4002_0000), used by the BFM:
//   start       REG_CTRL.fetch_en = 1 (run 1)
//   status      REG_STATUS: 0 before the start, sleep = 1 after the wfi
//   restart     core_reset = 1, then 0: run 2 starts at 0x3000_0000
//   reset       core_reset = 1 in the middle of the AXI loop, 8 times, each
//               at another delay after an AXI access of the core started
//               (runs 2a to 2h; at least one reset must meet an open
//               access), then results cleared, release: run 3 must give the
//               right results again (an AXI answer from before the reset
//               must not reach the restarted core); run 2i: a forced reset
//               of one cycle while an access is open (white box)
// The testbench checks the words in the data SRAM, the ITCM and the DTCM
// (backdoor and through the slave port), the exit code, that the fetch had to
// wait for the data port at the ITCM at least once, that the slave port met
// the core at a TCM at least once, and with "BOTH" that both CPUs requested
// the crossbar in the same cycle at least once.
// ============================================================================
module cv32_smoke_tb #(
   parameter string Cpu = "CV32E40P"   // "CV32E40P" or "BOTH"
);

   logic clk = 1'b0;
   logic rst_n = 1'b1;   // falls after 1 ns, see the initial block
   always #5 clk = ~clk;   // 100 MHz

   logic [1:0] spi_mode;
   logic       spi_sdo0, spi_sdo1, spi_sdo2, spi_sdo3;

   soc #(
	 .Cpu         ( Cpu  ),
	 .Cv32FetchEn ( 1'b0 )   // started by the testbench after loading
	 ) i_soc (
		  .clk_i       ( clk ),
		  .rst_ni      ( rst_n ),
		  .test_mode_i ( 1'b0 ),
		  .spi_sclk_i  ( 1'b0 ),
		  .spi_cs_i    ( 1'b1 ),
		  .spi_mode_o  ( spi_mode ),
		  .spi_sdi0_i  ( 1'b0 ),
		  .spi_sdi1_i  ( 1'b0 ),
		  .spi_sdi2_i  ( 1'b0 ),
		  .spi_sdi3_i  ( 1'b0 ),
		  .spi_sdo0_o  ( spi_sdo0 ),
		  .spi_sdo1_o  ( spi_sdo1 ),
		  .spi_sdo2_o  ( spi_sdo2 ),
		  .spi_sdo3_o  ( spi_sdo3 )
		  );

   // ------------------------------------------------------------------------
   // Programs (checked against the GNU assembler, -march=rv32imc_zfinx)
   // ------------------------------------------------------------------------
   localparam logic [31:0] CV32_PROG [26] = '{
      32'h3fc00537,  // lui    a0, 0x3fc00       a0 = 0x3fc0_0000 = 1.5
      32'h30000437,  // lui    s0, 0x30000       s0 = 0x3000_0000 (ITCM)
      32'h08042583,  // lw     a1, 0x80(s0)      ITCM read: a1 = 2.25 = 0x4010_0000
      32'h00b50653,  // fadd.s a2, a0, a1, rne   a2 = 3.75   = 0x4070_0000
      32'h10b606d3,  // fmul.s a3, a2, a1, rne   a3 = 8.4375 = 0x4107_0000
      32'h08d42223,  // sw     a3, 0x84(s0)      ITCM write
      32'h08442683,  // lw     a3, 0x84(s0)      ITCM read back
      32'h301002b7,  // lui    t0, 0x30100       t0 = 0x3010_0000 (DTCM)
      32'h00d2a023,  // sw     a3, 0(t0)         DTCM write
      32'h0002a703,  // lw     a4, 0(t0)         DTCM read
      32'h10000337,  // lui    t1, 0x10000       t1 = 0x1000_0000 (data SRAM)
      32'h00800393,  // addi   t2, x0, 8         8 rounds
      32'h10e32023,  // loop: sw a4, 0x100(t1)   AXI write
      32'h10032783,  // lw     a5, 0x100(t1)     AXI read
      32'h08042483,  // lw     s1, 0x80(s0)      ITCM read right after: must wait for the AXI answer
      32'hfff38393,  // addi   t2, t2, -1
      32'hfe0398e3,  // bne    t2, x0, loop
      32'h20000e37,  // lui    t3, 0x20000       t3 = 0x2000_0000 (console)
      32'h410708b7,  // lui    a7, 0x41070       a7 = 8.4375 (expected result)
      32'h41178833,  // sub    a6, a5, a7        0 if the whole chain was right
      32'h40b484b3,  // sub    s1, s1, a1        0 if the ITCM read got 2.25
      32'h00986833,  // or     a6, a6, s1
      32'h010e2223,  // sw     a6, 4(t3)         exit code
      32'h10500073,  // wfi                      sleep (REG_STATUS.sleep = 1)
      32'h0000006f,  // j      .
      32'h00000013   // nop                      (even number of words)
   };
   localparam int unsigned CONST_WORD = 32'h80 / 4;    // ITCM word with 2.25
   localparam int unsigned ITCM_WORD  = 32'h84 / 4;    // ITCM word written by sw

   localparam logic [31:0] PICO_PROG [9] = '{
      32'h123452b7,  // lui    t0, 0x12345
      32'h67828293,  // addi   t0, t0, 0x678     t0 = 0x1234_5678
      32'h10000337,  // lui    t1, 0x10000       t1 = 0x1000_0000 (data SRAM)
      32'h00800393,  // addi   t2, x0, 8         8 rounds
      32'h20532023,  // loop: sw t0, 0x200(t1)   AXI write
      32'h20032e03,  // lw     t3, 0x200(t1)     AXI read
      32'hfff38393,  // addi   t2, t2, -1
      32'hfe039ae3,  // bne    t2, x0, loop
      32'h0000006f   // j      .
   };

   localparam logic [31:0] FADD_RES = 32'h4070_0000;   // 3.75
   localparam logic [31:0] FMUL_RES = 32'h4107_0000;   // 8.4375
   localparam logic [31:0] PICO_VAL = 32'h1234_5678;
   localparam int unsigned CV32_WORD = 32'h100 / 8;    // 64-bit word in the data SRAM
   localparam int unsigned PICO_WORD = 32'h200 / 8;
   localparam int unsigned MAX_CYCLES = 20_000;

   int unsigned cycles = 0;
   always @(posedge clk) if (rst_n) cycles <= cycles + 1;

   if (Cpu != "CV32E40P" && Cpu != "BOTH") begin : g_bad
      initial $fatal(1, "cv32_smoke_tb: Cpu must be CV32E40P or BOTH, not %s", Cpu);
   end else begin : g_test

      // first instruction fetch of the CV32E40P
      logic [31:0] first_fetch;
      logic        fetched = 1'b0;
      always @(posedge clk)
	if (rst_n && !fetched && i_soc.g_cv32.i_cpu_cv32e40p.instr_req) begin
	   fetched     <= 1'b1;
	   first_fetch <= i_soc.g_cv32.i_cpu_cv32e40p.instr_addr;
	end

      // cycles in which the fetch and the data port both want the ITCM
      int unsigned itcm_conflict = 0;
      always @(posedge clk)
        if (rst_n && i_soc.g_cv32.i_cpu_cv32e40p.instr_req && i_soc.g_cv32.i_cpu_cv32e40p.itcm_d_go)
          itcm_conflict <= itcm_conflict + 1;

      // cycles in which the TCM slave port and the core want the same TCM
      // (the core waits)
      int unsigned slave_conflict = 0;
      always @(posedge clk)
        if (rst_n && i_soc.g_cv32.i_cpu_cv32e40p.s_go &&
            ((i_soc.g_cv32.i_cpu_cv32e40p.s_itcm && i_soc.g_cv32.i_cpu_cv32e40p.instr_req) ||
             (i_soc.g_cv32.i_cpu_cv32e40p.data_req && !i_soc.g_cv32.i_cpu_cv32e40p.d_axi &&
              (i_soc.g_cv32.i_cpu_cv32e40p.d_itcm == i_soc.g_cv32.i_cpu_cv32e40p.s_itcm))))
          slave_conflict <= slave_conflict + 1;

      // exit codes 0 written by the CV32E40P (one per completed run)
      int unsigned exit_ok = 0;
      always @(posedge clk)
        if (rst_n && i_soc.g_cv32.i_cpu_cv32e40p.ax_go && i_soc.g_cv32.i_cpu_cv32e40p.data_we &&
            i_soc.g_cv32.i_cpu_cv32e40p.data_addr == 32'h2000_0004 &&
            i_soc.g_cv32.i_cpu_cv32e40p.data_wdata == 32'h0)
          exit_ok <= exit_ok + 1;

      // fetches granted at the boot address (one per run)
      int unsigned boot_fetches = 0;
      always @(posedge clk)
        if (rst_n && i_soc.g_cv32.i_cpu_cv32e40p.instr_gnt &&
            i_soc.g_cv32.i_cpu_cv32e40p.instr_addr == 32'h3000_0000)
          boot_fetches <= boot_fetches + 1;

      // cycles in which the core is held in reset while an AXI access of it
      // is still open (its answer is dropped)
      int unsigned reset_open = 0;
      always @(posedge clk)
        if (rst_n && i_soc.g_cv32.i_cpu_cv32e40p.in_reset_q && i_soc.g_cv32.i_cpu_cv32e40p.ax_busy)
          reset_open <= reset_open + 1;

      // with "BOTH": cycles in which both CPUs request the crossbar
      int unsigned both_req = 0;
      if (Cpu == "BOTH") begin : g_both
	 always @(posedge clk)
	   if (rst_n && (i_soc.slv_reqs[3].ar_valid || i_soc.slv_reqs[3].aw_valid) &&
	       (i_soc.slv_reqs[5].ar_valid || i_soc.slv_reqs[5].aw_valid))
	     both_req <= both_req + 1;
      end

      int errors = 0;
      logic [31:0] w;
      logic [63:0] d;
      int unsigned run_reads = 0;   // BFM reads of the ITCM while the core runs
      logic        short_reset_open;   // run 2i: AXI access open at the 1-cycle reset
      localparam logic [31:0] CTRL_CTRL   = 32'h4002_0000;   // REG_CTRL
      localparam logic [31:0] CTRL_STATUS = 32'h4002_0004;   // REG_STATUS

      // clear the result words of the CV32E40P program (slave port, BFM)
      task automatic clear_results();
	 i_soc.i_cpu_bfm.axi_write(32'h3000_0080, {32'h0, 32'h4010_0000});   // 2.25, result word 0
	 i_soc.i_cpu_bfm.axi_write(32'h3010_0000, 64'h0);
	 i_soc.i_cpu_bfm.axi_write(32'h1000_0100, 64'h0);
      endtask

      task automatic check(string what, logic [31:0] got, logic [31:0] exp);
	 if (got === exp) $display(">>>[CV32_TB] ok    %-34s %h", what, got);
	 else begin
	    $display(">>>[CV32_TB] ERROR %-34s %h, expected %h", what, got, exp);
	    errors++;
	 end
      endtask

      initial begin
	 if ($test$plusargs("WAVES")) begin
	    $dumpfile("dump.fst");
	    $dumpvars(0, cv32_smoke_tb);
	 end
	 $display(">>>[CV32_TB] Cpu = %s", Cpu);

	 // reset: start at 1 and fall after 1 ns (as soc_fw_tb.sv: the
	 // asynchronous resets need a falling edge in simulation)
	 #1 rst_n = 1'b0;

	 // PicoRV32 program and the data SRAM during the reset (backdoor);
	 // the CV32E40P program comes through the TCM slave port below
	 foreach (i_soc.i_ram_exec_slave_0.i_sram.mem[i]) i_soc.i_ram_exec_slave_0.i_sram.mem[i] = '0;
	 if (Cpu == "BOTH")
	   for (int i = 0; i < $size(PICO_PROG); i += 2)
	     i_soc.i_ram_exec_slave_0.i_sram.mem[i/2] =
	       {(i + 1 < $size(PICO_PROG)) ? PICO_PROG[i+1] : 32'h0000_0013, PICO_PROG[i]};
	 i_soc.i_ram_data_slave_3.i_sram.mem[CV32_WORD] = '0;
	 i_soc.i_ram_data_slave_3.i_sram.mem[PICO_WORD] = '0;

	 repeat (10) @(posedge clk);
	 rst_n = 1'b1;
	 repeat (5) @(posedge clk);

	 // ---- load: CV32E40P program into the ITCM through the crossbar ----
	 // (64-bit beats: two instruction words each, the lower one first)
	 for (int i = 0; i < $size(CV32_PROG); i += 2)
	   i_soc.i_cpu_bfm.axi_write(32'h3000_0000 + 4*i, {CV32_PROG[i+1], CV32_PROG[i]});
	 i_soc.i_cpu_bfm.axi_write(32'h3000_0080, {32'h0, 32'h4010_0000});   // 2.25, result word 0
	 i_soc.i_cpu_bfm.axi_write(32'h3010_0000, 64'h0);                    // DTCM result word
	 i_soc.i_cpu_bfm.axi_write(32'h3010_0008, 64'hCAFE_F00D_1234_5678);  // DTCM test word

	 // read back through the slave port, and the backdoor view
	 for (int i = 0; i < $size(CV32_PROG); i += 2) begin
	    i_soc.i_cpu_bfm.axi_read(32'h3000_0000 + 4*i, d);
	    if (d !== {CV32_PROG[i+1], CV32_PROG[i]}) begin
	       $display(">>>[CV32_TB] ERROR ITCM read back at %h: %h, expected %h",
			32'h3000_0000 + 4*i, d, {CV32_PROG[i+1], CV32_PROG[i]});
	       errors++;
	    end
	 end
	 $display(">>>[CV32_TB] ok    ITCM program loaded and read back  %0d words", $size(CV32_PROG));
	 check("ITCM word 0x3000_0080 (backdoor)", i_soc.g_cv32.i_cpu_cv32e40p.i_itcm.mem[CONST_WORD], 32'h4010_0000);
	 i_soc.i_cpu_bfm.axi_read(32'h3010_0008, d);
	 check("DTCM 0x3010_0008 low  (slave port)", d[31:0],  32'h1234_5678);
	 check("DTCM 0x3010_0008 high (slave port)", d[63:32], 32'hCAFE_F00D);
	 check("DTCM word 2 (backdoor)", i_soc.g_cv32.i_cpu_cv32e40p.i_dtcm.mem[2], 32'h1234_5678);
	 check("DTCM word 3 (backdoor)", i_soc.g_cv32.i_cpu_cv32e40p.i_dtcm.mem[3], 32'hCAFE_F00D);

	 // ---- start the core: REG_CTRL.fetch_en = 1 ----
	 i_soc.i_cpu_bfm.axi_read(CTRL_STATUS, d);
	 check("REG_STATUS before the start", d[31:0], 32'h0);
	 i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h1);

	 // ---- while it runs: read the ITCM through the slave port ----
	 while (!i_soc.g_cv32.i_cpu_cv32e40p.sim_exit && cycles < MAX_CYCLES) begin
	    i_soc.i_cpu_bfm.axi_read(32'h3000_0000 + 8*(run_reads % 4), d);
	    if (d !== {CV32_PROG[2*(run_reads % 4)+1], CV32_PROG[2*(run_reads % 4)]}) begin
	       $display(">>>[CV32_TB] ERROR ITCM read while running at %h: %h",
			32'h3000_0000 + 8*(run_reads % 4), d);
	       errors++;
	    end
	    run_reads++;
	 end
	 // the PicoRV32 needs longer for its 8 rounds (about 8 cycles per instruction)
	 if (Cpu == "BOTH")
	   wait (i_soc.i_ram_data_slave_3.i_sram.mem[PICO_WORD][31:0] == PICO_VAL &&
		 i_soc.i_cpu_picorv32.u_pico_cpu.picorv32_core.reg_pc == 32'h20 || cycles >= MAX_CYCLES);
	 repeat (5) @(posedge clk);

	 if (!i_soc.g_cv32.i_cpu_cv32e40p.sim_exit) begin
	    $display(">>>[CV32_TB] ERROR no exit code from the CV32E40P within %0d cycles", MAX_CYCLES);
	    errors++;
	 end else
	   check("CV32E40P exit code", i_soc.g_cv32.i_cpu_cv32e40p.sim_exit_code, 32'd0);
	 check("CV32E40P first fetch", first_fetch, 32'h3000_0000);
	 check("CV32E40P register a2 (fadd.s)", i_soc.g_cv32.i_cpu_cv32e40p.i_core.core_i.id_stage_i.register_file_i.mem[12], FADD_RES);
	 check("CV32E40P ITCM 0x3000_0084 (fmul.s)", i_soc.g_cv32.i_cpu_cv32e40p.i_itcm.mem[ITCM_WORD], FMUL_RES);
	 check("CV32E40P DTCM word 0", i_soc.g_cv32.i_cpu_cv32e40p.i_dtcm.mem[0], FMUL_RES);
	 // the results through the slave port
	 i_soc.i_cpu_bfm.axi_read(32'h3000_0080, d);
	 check("ITCM 0x3000_0084 (slave port)", d[63:32], FMUL_RES);
	 i_soc.i_cpu_bfm.axi_read(32'h3010_0000, d);
	 check("DTCM 0x3010_0000 (slave port)", d[31:0], FMUL_RES);
	 $display(">>>[CV32_TB] ok    ITCM reads while the core ran      %0d", run_reads);
	 if (slave_conflict > 0)
	   $display(">>>[CV32_TB] ok    core waited for the slave port     %0d cycles", slave_conflict);
	 else begin
	    $display(">>>[CV32_TB] ERROR the slave port never met the core at a TCM");
	    errors++;
	 end
	 if (itcm_conflict > 0)
	   $display(">>>[CV32_TB] ok    fetch waited for the data port      %0d cycles", itcm_conflict);
	 else begin
	    $display(">>>[CV32_TB] ERROR the fetch never met the data port at the ITCM");
	    errors++;
	 end
	 w = i_soc.i_ram_data_slave_3.i_sram.mem[CV32_WORD][31:0];
	 check("data SRAM 0x1000_0100 (CV32E40P)", w, FMUL_RES);
	 if (Cpu == "BOTH") begin
	    w = i_soc.i_ram_data_slave_3.i_sram.mem[PICO_WORD][31:0];
	    check("data SRAM 0x1000_0200 (PicoRV32)", w, PICO_VAL);
	    if (both_req > 0)
	      $display(">>>[CV32_TB] ok    both CPUs on the crossbar together  %0d cycles", both_req);
	    else begin
	       $display(">>>[CV32_TB] ERROR the two CPUs never requested the crossbar in the same cycle");
	       errors++;
	    end
	 end

	 // ---- REG_STATUS after the run: sleeping in the wfi ----
	 i_soc.i_cpu_bfm.axi_read(CTRL_STATUS, d);
	 check("REG_STATUS after run 1 (sleep)", d[31:0], 32'h2);

	 // ---- run 2: restart (core_reset = 1, then 0) ----
	 i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h3);   // core_reset = 1, fetch_en = 1
	 i_soc.i_cpu_bfm.axi_read(CTRL_STATUS, d);
	 check("REG_STATUS in reset", d[31:0], 32'h1);
	 clear_results();
	 // ... and reset again in the middle of its AXI loop, at 8 delays
	 for (int k = 0; k < 8; k++) begin
	    i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h1);   // release
	    @(posedge clk iff i_soc.g_cv32.i_cpu_cv32e40p.ax_go);
	    repeat (k) @(posedge clk);
	    i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h3);   // reset
	 end
	 // run 2i (white box): a reset of one cycle right after an AXI access
	 // started, so the release comes while the access is still open (the
	 // BFM is too slow for this: a CPU writing core_reset = 1, 0 at once
	 // could do it). The core must stay in reset until the answer is in.
	 i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h1);   // release
	 @(posedge clk iff i_soc.g_cv32.i_cpu_cv32e40p.ax_go);
	 @(negedge clk) force i_soc.g_cv32.i_cpu_cv32e40p.core_reset_req = 1'b1;
	 @(negedge clk) release i_soc.g_cv32.i_cpu_cv32e40p.core_reset_req;
	 short_reset_open = i_soc.g_cv32.i_cpu_cv32e40p.ax_busy;
	 @(negedge clk);
	 check("2i: core still in reset after 1 cycle", i_soc.g_cv32.i_cpu_cv32e40p.in_reset_q, 1'b1);
	 wait (!i_soc.g_cv32.i_cpu_cv32e40p.in_reset_q || cycles >= MAX_CYCLES);
	 check("2i: released with no AXI access open", i_soc.g_cv32.i_cpu_cv32e40p.ax_busy, 1'b0);
	 i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h3);   // reset (run 2i ends)
	 check("exit codes before run 3", exit_ok, 32'd1);   // runs 2a-i did not finish

	 // ---- run 3: from the start again ----
	 clear_results();
	 i_soc.i_cpu_bfm.axi_write(CTRL_CTRL, 64'h1);
	 wait (exit_ok == 2 || cycles >= MAX_CYCLES);
	 repeat (20) @(posedge clk);
	 check("exit codes 0 after run 3", exit_ok, 32'd2);
	 check("boot fetches (runs 1, 2a-h, 2i twice, 3)", boot_fetches, 32'd12);
	 check("2i: AXI access open at the short reset", short_reset_open, 1'b1);
	 check("run 3: ITCM 0x3000_0084", i_soc.g_cv32.i_cpu_cv32e40p.i_itcm.mem[ITCM_WORD], FMUL_RES);
	 check("run 3: DTCM word 0", i_soc.g_cv32.i_cpu_cv32e40p.i_dtcm.mem[0], FMUL_RES);
	 check("run 3: data SRAM 0x1000_0100", i_soc.i_ram_data_slave_3.i_sram.mem[CV32_WORD][31:0], FMUL_RES);
	 i_soc.i_cpu_bfm.axi_read(CTRL_STATUS, d);
	 check("REG_STATUS after run 3 (sleep)", d[31:0], 32'h2);
	 if (reset_open > 0)
	   $display(">>>[CV32_TB] ok    reset with an AXI access open      %0d cycles", reset_open);
	 else begin
	    $display(">>>[CV32_TB] ERROR no reset met an open AXI access of the core");
	    errors++;
	 end

	 if (errors == 0) $display(">>>[CV32_TB] PASS: Cpu = %s (%0d cycles)", Cpu, cycles);
	 else             $display(">>>[CV32_TB] FAIL: Cpu = %s, %0d error(s)", Cpu, errors);
	 $finish;
      end
   end

endmodule
