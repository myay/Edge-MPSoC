// ============================================================================
// Test: npu_stub_rand_test
// Runs NUM_JOBS random NPU jobs (default 20) on the stub accelerator, one
// after another; every job is checked by npu_sb.
//   ./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=50
// Another random seed: +verilator+seed+<n> (the seed decides all jobs).
// ============================================================================
class npu_stub_rand_test extends npu_base_test;
   `uvm_component_utils(npu_stub_rand_test)

   int unsigned num_jobs = 20;

   function new(string name = "npu_stub_rand_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      // stub accelerator: use its reference model (before the scoreboard is built)
      set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
      super.build_phase(phase);
      void'($value$plusargs("NUM_JOBS=%d", num_jobs));
   endfunction

   virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      `uvm_info(get_type_name(), $sformatf("[TEST] %0d random NPU jobs", num_jobs), UVM_LOW)
      for (int unsigned j = 0; j < num_jobs; j++) begin
	 // make new sequence object
         npu_job_seq seq = npu_job_seq::type_id::create($sformatf("job_seq%0d", j));
	 // run the sequence object, but wait until previous job fishes with "start"
	 // seq.start calls seq's body, where wl is randomized, input data written to SRAM,
	 // the six npu registers are programed,
	 // and a wait time until the job is done
	 // At the same time: the monitors observe, the observer builds the npu_job, and the scoreboard reports job N PASS
         seq.start(env.axi_agent.sequencer);
      end
      `uvm_info(get_type_name(), "[TEST] all jobs done", UVM_LOW)
      phase.drop_objection(this);
   endtask
endclass
