// ============================================================================
// Test: sampler_status_test
// Directed test of the data sampler status register REG_WDMA_STATUS and of
// REG_WDMA_ERR (sampler_status_seq): reset value, busy for the whole
// transfer, done as a flag (write 1 to clear, cleared by the next launch),
// the samples in memory at done, and the error code (DMA write to the Exec
// SRAM, which the crossbar answers with DECERR).
//   ./run_soc_tb.sh uvm +UVM_TESTNAME=sampler_status_test
// ============================================================================
class sampler_status_test extends base_test;
   `uvm_component_utils(sampler_status_test)

   function new(string name = "sampler_status_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual task run_phase(uvm_phase phase);
      sampler_status_seq seq;

      phase.raise_objection(this);
      `uvm_info(get_type_name(), "[TEST] data sampler status register", UVM_LOW)
      seq = sampler_status_seq::type_id::create("status_seq");
      seq.sb = env.scoreboard;
      seq.start(env.axi_agent.sequencer);
      `uvm_info(get_type_name(), $sformatf("%0d status check(s), %0d failed",
                                           seq.n_checks, seq.n_errors), UVM_LOW)
      phase.drop_objection(this);
   endtask
endclass
