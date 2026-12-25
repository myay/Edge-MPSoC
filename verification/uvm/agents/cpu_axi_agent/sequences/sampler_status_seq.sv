// ============================================================================
// Sequence: sampler_status_seq
// Directed checks of the data sampler status register REG_WDMA_STATUS and
// of the error register REG_WDMA_ERR (data_sampler_wrapper_regs.rdl):
//   1. reset value 0
//   2. busy = 1 while the transfer runs (not only until the DMA has taken
//      the descriptor)
//   3. done = 1, busy = 0 at the end; the samples are in memory then
//   4. done stays set until software clears it (it is not a pulse)
//   5. write 1 clears done
//   6. done left set by software is cleared by the next launch
//   7. error: the destination is in the Exec SRAM, which the sampler port
//      of the crossbar cannot reach (connectivity matrix in soc.sv) ->
//      DECERR, REG_WDMA_ERR = 7; the next good launch clears it
// The sampler writes a counter (2, 3, 4, ... per 64-bit beat). After done,
// the sequence tells the SoC scoreboard which data the DMA must have
// written (dma_write) and reads it back: the scoreboard compares.
// ============================================================================
class sampler_status_seq extends cpu_reg_seq;
   `uvm_object_utils(sampler_status_seq)

   localparam bit [31:0] DS_BASE   = 32'h4001_0000;
   localparam bit [31:0] WDMA_ADDR = DS_BASE + 'h00;
   localparam bit [31:0] WDMA_LEN  = DS_BASE + 'h04;
   localparam bit [31:0] WDMA_CTRL = DS_BASE + 'h08;
   localparam bit [31:0] STATUS    = DS_BASE + 'h0C;
   localparam bit [31:0] ERR       = DS_BASE + 'h10;

   // REG_WDMA_STATUS fields
   localparam int unsigned ST_BUSY = 0;
   localparam int unsigned ST_DONE = 1;

   localparam bit [3:0] ERR_NONE      = 4'd0;
   localparam bit [3:0] ERR_WR_DECERR = 4'd7;

   localparam bit [31:0] MEM  = 32'h1000_2000;   // data SRAM (reachable)
   localparam bit [31:0] EXEC = 32'h0000_0100;   // Exec SRAM (not reachable for the sampler)

   time           timeout = 200us;
   axi_scoreboard sb;                // set by the test: golden model of the SRAMs
   int unsigned   n_checks, n_errors;

   function new(string name = "sampler_status_seq");
      super.new(name);
   endfunction

   function string status2string(logic [31:0] st);
      return $sformatf("busy=%0b done=%0b", st[ST_BUSY], st[ST_DONE]);
   endfunction

   task status(output logic [31:0] st);
      logic [63:0] d;
      read(STATUS, d);
      st = d[31:0];
   endtask

   function void check(string step, string what, logic [31:0] act, logic [31:0] exp);
      n_checks++;
      if (act !== exp) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: %s = %0h, expected %0h", step, what, act, exp))
      end else
        `uvm_info(get_type_name(), $sformatf("%s: %s = %0h (ok)", step, what, act), UVM_LOW)
   endfunction

   // read REG_WDMA_STATUS (bits 1:0) and REG_WDMA_ERR, compare both
   task expect_status(string step, bit busy, bit done, bit [3:0] err);
      logic [31:0] st;
      logic [63:0] d;
      status(st);
      check(step, "status", st & 32'h3, {30'h0, done, busy});
      read(ERR, d);
      check(step, "error", d[31:0] & 32'hF, 32'(err));
   endtask

   task launch(bit [31:0] dst, bit [31:0] len);
      write(WDMA_ADDR, dst);
      write(WDMA_LEN,  len);
      write(WDMA_CTRL, 1);
   endtask

   // poll until done = 1; a launched transfer that is not done must be busy
   task wait_done(string step);
      logic [31:0] st;
      time deadline = $time + timeout;
      do begin
         status(st);
         if (st[ST_DONE] === 1'b1) return;
         if (st[ST_BUSY] !== 1'b1) begin
            n_errors++;
            `uvm_error(get_type_name(), {step, ": launched but neither done nor busy: ", status2string(st)})
            return;
         end
      end while ($time < deadline);
      n_errors++;
      `uvm_error(get_type_name(), $sformatf("%s: no done within %0t (%s)", step, timeout, status2string(st)))
   endtask

   // the samples must be in memory when done is set: beat i holds i + 2
   task check_data(string step, bit [31:0] dst, bit [31:0] len);
      logic [63:0] d;
      int unsigned bad = 0;
      for (int unsigned i = 0; i < len / 8; i++) begin
         if (sb != null) sb.dma_write(dst + 8*i, 64'(i + 2));
         read(dst + 8*i, d);
         if (d !== 64'(i + 2)) bad++;
      end
      check(step, $sformatf("wrong beats of %0d", len / 8), bad, 0);
   endtask

   virtual task body();
      // 1. reset value
      expect_status("1 reset", 0, 0, ERR_NONE);

      // 2. long transfer: busy for the whole transfer
      launch(MEM, 2048);
      expect_status("2 launched", 1, 0, ERR_NONE);

      // 3. end of the transfer: done, the samples are in memory
      wait_done("3 transfer");
      expect_status("3 done", 0, 1, ERR_NONE);
      check_data("3 data", MEM, 2048);

      // 4. done is a flag, not a pulse: still set later
      #2us;
      expect_status("4 done still set", 0, 1, ERR_NONE);

      // 5. write 1 clears done
      write(STATUS, 1 << ST_DONE);
      expect_status("5 done cleared", 0, 0, ERR_NONE);

      // 6. done left set, the next launch clears it
      launch(MEM, 64);
      wait_done("6 short transfer");
      expect_status("6 done left set", 0, 1, ERR_NONE);
      launch(MEM + 'h1000, 2048);
      expect_status("6 next launch clears done", 1, 0, ERR_NONE);
      wait_done("6 long transfer");
      expect_status("6 long transfer done", 0, 1, ERR_NONE);
      check_data("6 data", MEM + 'h1000, 2048);
      write(STATUS, 1 << ST_DONE);

      // 7. error (destination not reachable), cleared by the next launch
      launch(EXEC, 64);
      wait_done("7 DECERR transfer");
      expect_status("7 DECERR", 0, 1, ERR_WR_DECERR);
      write(STATUS, 1 << ST_DONE);
      expect_status("7 done cleared, error kept", 0, 0, ERR_WR_DECERR);
      launch(MEM, 64);
      wait_done("7 good transfer");
      expect_status("7 next launch clears error", 0, 1, ERR_NONE);
      write(STATUS, 1 << ST_DONE);
   endtask
endclass
