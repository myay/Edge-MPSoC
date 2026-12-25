// ============================================================================
// Test: npu_status_test
// Directed test of the NPU status registers REG_RDMA_STATUS and REG_WDMA_STATUS
// (npu_status_seq): reset value, busy, done, write-1-to-clear, and the error
// flag and code of each DMA.
// Based on base_test, without the NPU scoreboard: the error jobs get DECERR
// responses on purpose, which npu_sb would report as failures.
//   ./run_soc_tb.sh uvm +UVM_TESTNAME=npu_status_test
// ============================================================================
class npu_status_test extends base_test;
   `uvm_component_utils(npu_status_test)

   function new(string name = "npu_status_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual task run_phase(uvm_phase phase);
      npu_status_seq seq;

      phase.raise_objection(this);
      `uvm_info(get_type_name(), "[TEST] NPU status registers", UVM_LOW)
      seq = npu_status_seq::type_id::create("status_seq");
      seq.start(env.axi_agent.sequencer);
      `uvm_info(get_type_name(), $sformatf("%0d status check(s), %0d failed",
                                           seq.n_checks, seq.n_errors), UVM_LOW)
      phase.drop_objection(this);
   endtask
endclass
