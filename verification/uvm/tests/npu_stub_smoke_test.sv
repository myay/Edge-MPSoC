// ============================================================================
// Test: npu_stub_smoke_test
// One fixed NPU job on the stub accelerator (six register writes, data from
// the SRAM init file), checked by npu_sb.
// ============================================================================
class npu_stub_smoke_test extends npu_base_test;
   `uvm_component_utils(npu_stub_smoke_test)

   function new(string name = "npu_stub_smoke_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      // stub accelerator: use its reference model (before the scoreboard is built)
      set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
      super.build_phase(phase);
   endfunction

   virtual task run_phase(uvm_phase phase);
      npu_stub_smoke_seq seq;

      phase.raise_objection(this);
      `uvm_info(get_type_name(), "[TEST] Programming the NPU stub (RDMA and WDMA)...", UVM_LOW)
      // Runs the sequence on the sequencer of the CPU AXI agent. The sequence's body() sends its six register writes one after another to the driver, which executes them through the CPU BFM on the bus.
      seq = npu_stub_smoke_seq::type_id::create("seq");
      seq.start(env.axi_agent.sequencer);

      // the DMAs work on their own after the register writes; give them time
      #20us;
      `uvm_info(get_type_name(), "[TEST] NPU stub smoke test done.", UVM_LOW)
      phase.drop_objection(this);
   endtask

endclass
