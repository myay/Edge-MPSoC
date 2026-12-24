// ============================================================================
// Test: npu_stub_corner_test
// Directed NPU jobs for corner cases that random tests rarely hit (found as
// coverage holes): exactly one beat, one byte, a write or read buffer across
// a 4 KiB boundary, the longest job, and all-ones data (+1 overflows).
// Same checking as the random test (npu_sb, npu_cov).
// ============================================================================
class npu_stub_corner_test extends npu_base_test;
   `uvm_component_utils(npu_stub_corner_test)

   localparam bit [31:0] MEM = 32'h1000_0000;   // data SRAM base

   function new(string name = "npu_stub_corner_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      // stub accelerator: use its reference model (before the scoreboard is built)
      set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
      super.build_phase(phase);
   endfunction

   // one directed job: fixed workload instead of randomize()
   task run_job(bit [31:0] src, bit [31:0] dst, bit [31:0] len, npu_pattern_e pattern);
      npu_job_seq  seq = npu_job_seq::type_id::create("corner_seq");
      npu_workload wl  = npu_workload::type_id::create("wl");
      wl.src_addr = src;
      wl.dst_addr = dst;
      wl.len      = len;
      wl.pattern  = pattern;
      wl.post_randomize();      // generates the input words for the pattern
      seq.wl = wl;              // the sequence skips randomize() when wl is set
      seq.start(env.axi_agent.sequencer);
   endtask

   virtual task run_phase(uvm_phase phase);
      // Lets UVM know test are starting
      phase.raise_objection(this);
      `uvm_info(get_type_name(), "[TEST] directed corner-case NPU jobs", UVM_LOW)
      run_job(MEM + 'h0100, MEM + 'h0800,    8, PAT_RANDOM);  // exactly one beat
      run_job(MEM + 'h0200, MEM + 'h0900,    1, PAT_RANDOM);  // one byte
      run_job(MEM + 'h0000, MEM + 'h0FC0,  128, PAT_INCR);    // write buffer across 4 KiB
      run_job(MEM + 'h0FC0, MEM + 'h0000,  128, PAT_INCR);    // read buffer across 4 KiB
      run_job(MEM + 'h0000, MEM + 'h1000, 2048, PAT_RANDOM);  // longest job
      run_job(MEM + 'h0400, MEM + 'h0C00,   64, PAT_ONES);    // +1 overflows to 0
      `uvm_info(get_type_name(), "[TEST] all jobs done", UVM_LOW)
      // tests finished
      phase.drop_objection(this);
   endtask
endclass
