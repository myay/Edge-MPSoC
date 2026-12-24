// ============================================================================
// Sequence: npu_status_seq
// Directed checks of the NPU status register REG_STATUS:
//   1. reset value 0
//   2. busy = 1 while a job runs (RDMA started, WDMA not yet)
//   3. done = 1, busy = 0 at the end of a job; write 1 clears done
//   4. RDMA error: the source is in the Exec SRAM, which the NPU port of the
//      crossbar cannot reach (connectivity matrix in soc.sv) -> DECERR,
//      error = 1, rdma_err = 5
//   5. error is sticky: a good job keeps error = 1, but rdma_err = 0 again;
//      write 1 clears done and error
//   6. WDMA error: the destination is in the Exec SRAM -> DECERR,
//      error = 1, wdma_err = 7
//   7. done left set by software is cleared by the next WDMA start
// The error jobs also show that the NPU DMAs cannot read or write the
// Exec SRAM (the crossbar answers with DECERR instead of forwarding).
// ============================================================================
class npu_status_seq extends npu_reg_seq;
   `uvm_object_utils(npu_status_seq)

   localparam bit [31:0] MEM  = 32'h1000_0000;   // data SRAM (reachable)
   localparam bit [31:0] EXEC = 32'h0000_0100;   // Exec SRAM (not reachable for the NPU)
   localparam bit [31:0] MASK = 32'h0000_FF07;   // defined bits of REG_STATUS

   int unsigned n_checks, n_errors;

   function new(string name = "npu_status_seq");
      super.new(name);
   endfunction

   function logic [31:0] exp_status(bit busy, bit done, bit error,
                                    bit [3:0] rdma_err, bit [3:0] wdma_err);
      return {16'h0, wdma_err, rdma_err, 5'b0, error, done, busy};
   endfunction

   // compare the status read in 'st' with the expected value
   function void check(string step, logic [31:0] st, logic [31:0] exp);
      n_checks++;
      if ((st & MASK) !== exp) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: status %s, expected %s",
                                               step, status2string(st), status2string(exp)))
      end else
        `uvm_info(get_type_name(), $sformatf("%s: %s (ok)", step, status2string(st)), UVM_LOW)
   endfunction

   // read the status now and compare
   task expect_status(string step, logic [31:0] exp);
      logic [31:0] st;
      status(st);
      check(step, st, exp);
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

   // wait for done and compare the status
   task finish_job(string step, logic [31:0] exp);
      logic [31:0] st;
      bit	   ok;
      wait_done(st, ok);
      if (!ok) begin
         n_errors++;
         `uvm_error(get_type_name(), $sformatf("%s: no done within %0t (%s)", step, timeout, status2string(st)))
      end
      check(step, st, exp);
   endtask

   // one job: start, wait for done, compare the status
   task job(string step, bit [31:0] src, bit [31:0] dst, bit [31:0] len, logic [31:0] exp);
      start_job(src, dst, len);
      finish_job(step, exp);
   endtask

   virtual task body();
      logic [31:0] st;
      bit	   ok;

      // 1. reset value
      expect_status("1 reset", exp_status(0, 0, 0, 0, 0));

      // 2. RDMA started, WDMA not yet: the read stream waits for the WDMA,
      //    so the job is still running
      write(RDMA_ADDR, MEM);
      write(RDMA_LEN,  256);
      write(RDMA_CTRL, 1);
      expect_status("2 RDMA started", exp_status(1, 0, 0, 0, 0));

      // 3. start the WDMA: the job completes
      write(WDMA_ADDR, MEM + 'h1000);
      write(WDMA_LEN,  256);
      write(WDMA_CTRL, 1);
      wait_done(st, ok);
      check("3 job done", st, exp_status(0, 1, 0, 0, 0));
      write(STATUS, 1 << ST_DONE);
      expect_status("3 done cleared", exp_status(0, 0, 0, 0, 0));

      // 4. RDMA error (source not reachable)
      job("4 RDMA DECERR", EXEC, MEM + 'h1000, 64, exp_status(0, 1, 1, ERR_RD_DECERR, ERR_NONE));

      // 5. error is sticky, error codes show the last transfer
      job("5 good job after error", MEM, MEM + 'h1000, 64, exp_status(0, 1, 1, ERR_NONE, ERR_NONE));
      write(STATUS, (1 << ST_DONE) | (1 << ST_ERROR));
      expect_status("5 done and error cleared", exp_status(0, 0, 0, 0, 0));

      // 6. WDMA error (destination not reachable)
      job("6 WDMA DECERR", MEM, EXEC, 64, exp_status(0, 1, 1, ERR_NONE, ERR_WR_DECERR));
      write(STATUS, (1 << ST_DONE) | (1 << ST_ERROR));
      expect_status("6 done and error cleared", exp_status(0, 0, 0, ERR_NONE, ERR_WR_DECERR));

      // 7. done is not cleared by software, the next WDMA start clears it
      //    (the long job is still running when the status is read)
      job("7 job, done left set", MEM, MEM + 'h1000, 64, exp_status(0, 1, 0, 0, 0));
      start_job(MEM, MEM + 'h1000, 2048);
      expect_status("7 next start clears done", exp_status(1, 0, 0, 0, 0));
      finish_job("7 long job done", exp_status(0, 1, 0, 0, 0));
      write(STATUS, 1 << ST_DONE);
   endtask
endclass
