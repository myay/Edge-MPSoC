// ============================================================================
// Test: cv32_ctrl_test
// Directed test of the CV32E40P control registers and its TCM slave port
// (cv32_ctrl_seq): reset values, TCM access through the crossbar, doorbell
// set / clear, start of a program, stop and restart.
// Needs a SoC with a CV32E40P:
//   ./run_soc_tb.sh uvm BOTH +UVM_TESTNAME=cv32_ctrl_test
// ============================================================================
class cv32_ctrl_test extends base_test;
   `uvm_component_utils(cv32_ctrl_test)

   function new(string name = "cv32_ctrl_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual task run_phase(uvm_phase phase);
      cv32_ctrl_seq seq;

      phase.raise_objection(this);
      `uvm_info(get_type_name(), "[TEST] CV32E40P control registers and TCM slave port", UVM_LOW)
      seq = cv32_ctrl_seq::type_id::create("cv32_seq");
      seq.start(env.axi_agent.sequencer);
      `uvm_info(get_type_name(), $sformatf("%0d CV32E40P check(s), %0d failed",
                                           seq.n_checks, seq.n_errors), UVM_LOW)
      phase.drop_objection(this);
   endtask
endclass
