// ============================================================================
// Sequence: npu_job_seq
// Runs one NPU job through the CPU AXI agent, as firmware would:
//   1. write the input data into the data SRAM
//   2. program the read DMA and the write DMA (6 register writes)
//   3. wait until the job is complete
// The workload is randomized here unless the test sets 'wl' before start().
// Completion: the NPU has no status register (TRM erratum E1), so the
// sequence waits for the global event "npu_job_done", which npu_observer
// triggers when it has seen all DMA beats of the job.
//
// body() calls four virtual steps, so that an accelerator with other data or
// registers extends this class and overrides only what differs:
//   prepare() -> write_data() -> program_job() -> wait_done()
// ============================================================================
class npu_job_seq extends uvm_sequence #(axi_transaction);
   `uvm_object_utils(npu_job_seq)

   localparam bit [31:0] NPU_BASE = 32'h4000_0000;

   npu_workload wl;              // the job to run (null: randomize a new one)
   time			 timeout = 200us; // error if the job does not complete in time

   function new(string name = "npu_job_seq");
      super.new(name);
   endfunction

   // one 64-bit write through the CPU BFM
   task write(logic [31:0] addr, logic [63:0] data);
      axi_transaction req = axi_transaction::type_id::create("req");
      start_item(req);
      req.cmd  = AXI_WRITE;
      req.addr = addr;
      req.data = data;
      finish_item(req);
   endtask

   // a short description of the job for messages
   virtual function string describe();
      return wl.convert2string();
   endfunction

   // 0. the workload: random unless the test set 'wl'
   virtual function void prepare();
      if (wl == null) begin
         wl = npu_workload::type_id::create("wl");
         if (!wl.randomize())
           `uvm_fatal(get_type_name(), {get_name(), ": randomization of the workload failed"})
      end
   endfunction

   // 1. input data into the data SRAM
   virtual task write_data();
      foreach (wl.data[i])
        write(wl.src_addr + 8*i, wl.data[i]);
   endtask

   // 2. registers: read DMA, then write DMA (as in the smoke test)
   virtual task program_job();
      write(NPU_BASE + 'h00, wl.src_addr);
      write(NPU_BASE + 'h04, wl.len);
      write(NPU_BASE + 'h08, 1);
      write(NPU_BASE + 'h0C, wl.dst_addr);
      write(NPU_BASE + 'h10, wl.len);
      write(NPU_BASE + 'h14, 1);
   endtask

   // 3. wait for completion or timeout
   virtual task wait_done(uvm_event done_ev);
      fork
         done_ev.wait_on();
         #(timeout);
      join_any
      disable fork;
      if (!done_ev.is_on())
        `uvm_error(get_type_name(), $sformatf("%s: job did not complete within %0t: %s", get_name(), timeout, describe()))
   endtask

   virtual task body();
      uvm_event done_ev = uvm_event_pool::get_global("npu_job_done");

      prepare();
      `uvm_info(get_type_name(), {get_name(), ": ", describe()}, UVM_LOW)
      write_data();
      // clear the event before the job can complete, so that a completion
      // during the register writes is not missed (wait_on() returns at once
      // if the event was triggered in the meantime)
      done_ev.reset();
      program_job();
      wait_done(done_ev);
   endtask
endclass
