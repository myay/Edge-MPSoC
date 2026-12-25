// ============================================================================
// Sequence: npu_status_seq
// Directed checks of the NPU status registers REG_RDMA_STATUS and
// REG_WDMA_STATUS (each step reads and checks both):
//   1. reset value 0
//   2. busy = 1 in the RDMA register only while the RDMA runs and the WDMA
//      is not started yet
//   3. done = 1, busy = 0 in both at the end of a job; write 1 clears done,
//      and clearing one register leaves the other unchanged
//   4. RDMA error: the source is in the Exec SRAM, which the NPU port of the
//      crossbar cannot reach (connectivity matrix in soc.sv) -> DECERR,
//      error = 1, err_code = 5 in the RDMA register only
//   5. error is sticky: a good job keeps error = 1, but err_code = 0 again;
//      write 1 clears done and error
//   6. WDMA error: the destination is in the Exec SRAM -> DECERR,
//      error = 1, err_code = 7 in the WDMA register only
//   7. done left set by software is cleared by the next start of each DMA
// The error jobs also show that the NPU DMAs cannot read or write the
// Exec SRAM (the crossbar answers with DECERR instead of forwarding).
// ============================================================================
class npu_status_seq extends npu_reg_seq;
   `uvm_object_utils(npu_status_seq)

   localparam bit [31:0] MEM  = 32'h1000_0000;   // data SRAM (reachable)
   localparam bit [31:0] EXEC = 32'h0000_0100;   // Exec SRAM (not reachable for the NPU)
   localparam bit [31:0] MASK = 32'h0000_00F7;   // defined bits of a status register
   localparam bit [31:0] CLR  = (1 << ST_DONE) | (1 << ST_ERROR);   // write 1 to clear

   int unsigned n_checks, n_errors;

   function new(string name = "npu_status_seq");
      super.new(name);
   endfunction

   function logic [31:0] exp_status(bit busy, bit done, bit error, bit [3:0] err_code);
      return {24'h0, err_code, 1'b0, error, done, busy};
   endfunction

   // compare the status read in 'st' with the expected value
   function void check(string step, string dma, logic [31:0] st, logic [31:0] exp);
      n_checks++;
      if ((st & MASK) !== exp) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: %s status %s, expected %s",
                                               step, dma, status2string(st), status2string(exp)))
      end else
        `uvm_info(get_type_name(), $sformatf("%s: %s %s (ok)", step, dma, status2string(st)), UVM_LOW)
   endfunction

   // read both status registers now and compare
   task expect_status(string step, logic [31:0] exp_rd, logic [31:0] exp_wr);
      logic [31:0] st;
      status(RDMA_STATUS, st);
      check(step, "RDMA", st, exp_rd);
      status(WDMA_STATUS, st);
      check(step, "WDMA", st, exp_wr);
   endtask

   // write 1 to clear in both status registers
   task clear(logic [31:0] bits);
      write(RDMA_STATUS, bits);
      write(WDMA_STATUS, bits);
   endtask

   // program and start both DMAs
   task start_job(bit [31:0] src, bit [31:0] dst, bit [31:0] len);
      write(RDMA_ADDR, src);
      write(RDMA_LEN,  len);
      write(RDMA_CTRL, 1);
      write(WDMA_ADDR, dst);
      write(WDMA_LEN,  len);
      write(WDMA_CTRL, 1);
   endtask

   // wait for done (WDMA) and compare both status registers
   task finish_job(string step, logic [31:0] exp_rd, logic [31:0] exp_wr);
      logic [31:0] st;
      bit	   ok;
      wait_done(st, ok);
      if (!ok) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: no done within %0t (WDMA %s)", step, timeout, status2string(st)))
      end
      expect_status(step, exp_rd, exp_wr);
   endtask

   // one job: start, wait for done, compare both status registers
   task job(string step, bit [31:0] src, bit [31:0] dst, bit [31:0] len,
            logic [31:0] exp_rd, logic [31:0] exp_wr);
      start_job(src, dst, len);
      finish_job(step, exp_rd, exp_wr);
   endtask

   virtual task body();
      logic [31:0] idle_st = exp_status(0, 0, 0, ERR_NONE);
      logic [31:0] done_st = exp_status(0, 1, 0, ERR_NONE);

      // 1. reset value
      expect_status("1 reset", idle_st, idle_st);

      // 2. RDMA started, WDMA not yet: the read stream waits for the WDMA,
      //    so the read is still running
      write(RDMA_ADDR, MEM);
      write(RDMA_LEN,  256);
      write(RDMA_CTRL, 1);
      expect_status("2 RDMA started", exp_status(1, 0, 0, ERR_NONE), idle_st);

      // 3. start the WDMA: the job completes; clear RDMA, then WDMA
      write(WDMA_ADDR, MEM + 'h1000);
      write(WDMA_LEN,  256);
      write(WDMA_CTRL, 1);
      finish_job("3 job done", done_st, done_st);
      write(RDMA_STATUS, 1 << ST_DONE);
      expect_status("3 RDMA done cleared", idle_st, done_st);
      write(WDMA_STATUS, 1 << ST_DONE);
      expect_status("3 WDMA done cleared", idle_st, idle_st);

      // 4. RDMA error (source not reachable): only the RDMA register
      job("4 RDMA DECERR", EXEC, MEM + 'h1000, 64,
          exp_status(0, 1, 1, ERR_RD_DECERR), done_st);

      // 5. error is sticky, err_code shows the last transfer
      job("5 good job after error", MEM, MEM + 'h1000, 64,
          exp_status(0, 1, 1, ERR_NONE), done_st);
      clear(CLR);
      expect_status("5 done and error cleared", idle_st, idle_st);

      // 6. WDMA error (destination not reachable): only the WDMA register
      job("6 WDMA DECERR", MEM, EXEC, 64,
          done_st, exp_status(0, 1, 1, ERR_WR_DECERR));
      clear(CLR);
      expect_status("6 done and error cleared", idle_st, exp_status(0, 0, 0, ERR_WR_DECERR));

      // 7. done is not cleared by software, the next start of each DMA
      //    clears it (the long job is still running when the status is read)
      job("7 job, done left set", MEM, MEM + 'h1000, 64, done_st, done_st);
      start_job(MEM, MEM + 'h1000, 2048);
      expect_status("7 next start clears done", exp_status(1, 0, 0, ERR_NONE), exp_status(1, 0, 0, ERR_NONE));
      finish_job("7 long job done", done_st, done_st);
      clear(1 << ST_DONE);
   endtask
endclass
