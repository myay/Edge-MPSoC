// ============================================================================
// Sequence: cv32_ctrl_seq
// Directed checks of the CV32E40P block through the CPU BFM (soc.sv Cpu =
// "CV32E40P" or "BOTH"): control registers (cv32e40p_ctrl_regs.rdl) and the
// TCM slave port
//   1. reset values: REG_CTRL, REG_STATUS, both doorbells 0; the *_SET
//      registers read 0
//   2. TCM slave port: first and last 64-bit word of the ITCM and of the
//      DTCM, written and read back
//   3. doorbells (core stopped): SET gives pending = 1; writing 0 to pending
//      changes nothing, writing 1 clears it (W1C), for both doorbells
//   4. start: a small program into the ITCM, REG_CTRL.fetch_en = 1; the
//      program writes a marker into the DTCM, rings REG_DB_PICO and sleeps
//      (REG_STATUS.sleep = 1)
//   5. stop: core_reset = 1 -> in_reset = 1, sleep = 0; release: the program
//      runs again from the boot address (marker and doorbell again)
// ============================================================================
class cv32_ctrl_seq extends cpu_reg_seq;
   `uvm_object_utils(cv32_ctrl_seq)

   localparam bit [31:0] ITCM = 32'h3000_0000;
   localparam bit [31:0] DTCM = 32'h3010_0000;
   localparam bit [31:0] TCM_BYTES = 32'h1_0000;   // 64 KiB each
   localparam bit [31:0] CTRL_BASE   = 32'h4002_0000;
   localparam bit [31:0] CTRL        = CTRL_BASE + 'h00;
   localparam bit [31:0] STATUS      = CTRL_BASE + 'h04;
   localparam bit [31:0] DB_CV32     = CTRL_BASE + 'h08;
   localparam bit [31:0] DB_CV32_SET = CTRL_BASE + 'h0C;
   localparam bit [31:0] DB_PICO     = CTRL_BASE + 'h10;
   localparam bit [31:0] DB_PICO_SET = CTRL_BASE + 'h14;

   localparam bit [31:0] MARKER      = 32'hC0FF_E0EE;
   localparam bit [31:0] MARKER_ADDR = DTCM + 'h400;

   // CV32E40P program (GNU assembler, .option norvc): vector table of
   // "j ." (no interrupt or trap expected), at the boot address 0x80:
   //   write MARKER to DTCM + 0x400, ring REG_DB_PICO_SET, then wfi loop
   localparam logic [31:0] PROG [42] = '{
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,   // 0x00 vectors: j .
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h0000006f, 32'h0000006f, 32'h0000006f, 32'h0000006f,
      32'h301002b7,  // 0x80  lui  t0, 0x30100       DTCM
      32'hc0ffe337,  // 0x84  lui  t1, 0xc0ffe
      32'h0ee30313,  // 0x88  addi t1, t1, 0x0ee     t1 = MARKER
      32'h4062a023,  // 0x8c  sw   t1, 0x400(t0)
      32'h400203b7,  // 0x90  lui  t2, 0x40020       control registers
      32'h00100e13,  // 0x94  addi t3, x0, 1
      32'h01c3aa23,  // 0x98  sw   t3, 0x14(t2)      REG_DB_PICO_SET
      32'h10500073,  // 0x9c  wfi
      32'hffdff06f,  // 0xa0  j    0x9c
      32'h00000013   // 0xa4  nop (even number of words)
   };

   int unsigned n_checks, n_errors;

   function new(string name = "cv32_ctrl_seq");
      super.new(name);
   endfunction

   function void check(string step, string what, logic [31:0] act, logic [31:0] exp);
      n_checks++;
      if (act !== exp) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: %s = %0h, expected %0h", step, what, act, exp))
      end else
        `uvm_info(get_type_name(), $sformatf("%s: %s = %0h (ok)", step, what, act), UVM_LOW)
   endfunction

   task rd32(logic [31:0] addr, output logic [31:0] v);
      logic [63:0] d;
      read(addr, d);
      v = (addr[2]) ? d[63:32] : d[31:0];
   endtask

   task expect_reg(string step, string what, logic [31:0] addr, logic [31:0] exp);
      logic [31:0] v;
      rd32(addr, v);
      check(step, what, v, exp);
   endtask

   // poll REG_DB_PICO until it is 1 (the program rang)
   task wait_db_pico(string step);
      logic [31:0] v = '0;
      for (int i = 0; i < 200 && v[0] !== 1'b1; i++)
        rd32(DB_PICO, v);
      check(step, "REG_DB_PICO (program rang)", v, 32'h1);
   endtask

   virtual task body();
      logic [63:0] d;
      bit   [31:0] tcm_words [4] = '{ITCM, ITCM + TCM_BYTES - 8, DTCM, DTCM + TCM_BYTES - 8};

      // ---- 1. reset values ----
      expect_reg("1 reset", "REG_CTRL",        CTRL,        32'h0);
      expect_reg("1 reset", "REG_STATUS",      STATUS,      32'h0);
      expect_reg("1 reset", "REG_DB_CV32",     DB_CV32,     32'h0);
      expect_reg("1 reset", "REG_DB_CV32_SET", DB_CV32_SET, 32'h0);
      expect_reg("1 reset", "REG_DB_PICO",     DB_PICO,     32'h0);
      expect_reg("1 reset", "REG_DB_PICO_SET", DB_PICO_SET, 32'h0);

      // ---- 2. TCM slave port: first and last word of each TCM ----
      foreach (tcm_words[i])
        write(tcm_words[i], {32'hA5A5_0000 | i, 32'h5A5A_0000 | i});
      foreach (tcm_words[i]) begin
         read(tcm_words[i], d);
         check("2 TCM", $sformatf("%h low", tcm_words[i]),  d[31:0],  32'h5A5A_0000 | i);
         check("2 TCM", $sformatf("%h high", tcm_words[i]), d[63:32], 32'hA5A5_0000 | i);
      end

      // ---- 3. doorbells ----
      write(DB_CV32_SET, 1);
      expect_reg("3 doorbell", "REG_DB_CV32 after SET",     DB_CV32, 32'h1);
      write(DB_CV32, 0);
      expect_reg("3 doorbell", "REG_DB_CV32 after write 0", DB_CV32, 32'h1);
      write(DB_CV32, 1);
      expect_reg("3 doorbell", "REG_DB_CV32 after write 1", DB_CV32, 32'h0);
      write(DB_PICO_SET, 1);
      expect_reg("3 doorbell", "REG_DB_PICO after SET",     DB_PICO, 32'h1);
      write(DB_PICO, 0);
      expect_reg("3 doorbell", "REG_DB_PICO after write 0", DB_PICO, 32'h1);
      write(DB_PICO, 1);
      expect_reg("3 doorbell", "REG_DB_PICO after write 1", DB_PICO, 32'h0);

      // ---- 4. start a program ----
      for (int i = 0; i < $size(PROG); i += 2)
        write(ITCM + 4 * i, {PROG[i+1], PROG[i]});
      write(MARKER_ADDR, 64'h0);
      write(CTRL, 1);                                   // fetch_en
      wait_db_pico("4 start");
      expect_reg("4 start", "marker in the DTCM", MARKER_ADDR, MARKER);
      expect_reg("4 start", "REG_STATUS (sleep)", STATUS, 32'h2);

      // ---- 5. stop, restart ----
      write(CTRL, 3);                                   // core_reset, fetch_en
      expect_reg("5 stop", "REG_STATUS (in reset)", STATUS, 32'h1);
      write(DB_PICO, 1);
      write(MARKER_ADDR, 64'h0);
      expect_reg("5 stop", "marker cleared", MARKER_ADDR, 32'h0);
      write(CTRL, 1);                                   // release
      wait_db_pico("5 restart");
      expect_reg("5 restart", "marker in the DTCM", MARKER_ADDR, MARKER);
      expect_reg("5 restart", "REG_STATUS (sleep)", STATUS, 32'h2);
   endtask
endclass
