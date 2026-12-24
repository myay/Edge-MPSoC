// ============================================================================
// Class: npu_bnn_base_test
// Common base of the BNN tests: the NPU checking path of npu_base_test with
// the BNN classes selected by factory overrides:
//   npu_ref_model  -> bnn_ref_model   (expected result from W, X, T)
//   npu_observer   -> bnn_observer    (BNN start register, generator reads)
//   npu_scoreboard -> bnn_scoreboard  (read side of the descriptor generator)
//   npu_coverage   -> bnn_coverage    (layer size, result, placement)
// The hardware configuration comes from the testbench (bnn_cfg); the tests
// need a BNN build: ./run_soc_tb.sh uvm bnn +UVM_TESTNAME=npu_bnn_..._test
// ============================================================================
class npu_bnn_base_test extends npu_base_test;
   `uvm_component_utils(npu_bnn_base_test)

   bnn_cfg cfg;

   function new(string name = "npu_bnn_base_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      cfg = bnn_cfg::type_id::create("cfg");
      if (!cfg.load(this))
        `uvm_fatal(get_type_name(), "this test needs the BNN core in the NPU wrapper: build with ./run_soc_tb.sh uvm bnn ...")
      if (!cfg.WS || cfg.N < 64)
        `uvm_warning(get_type_name(), "only WS configurations with N >= 64 have been verified with this environment so far")
      `uvm_info(get_type_name(), {"BNN core: ", cfg.convert2string()}, UVM_LOW)
      uvm_config_db#(bnn_cfg)::set(null, "*", "bnn_cfg", cfg);

      set_type_override_by_type(npu_ref_model::get_type(),  bnn_ref_model::get_type());
      set_type_override_by_type(npu_observer::get_type(),   bnn_observer::get_type());
      set_type_override_by_type(npu_scoreboard::get_type(), bnn_scoreboard::get_type());
      set_type_override_by_type(npu_coverage::get_type(),   bnn_coverage::get_type());
      super.build_phase(phase);
   endfunction

   // one job: random (wl == null) or the given workload
   task run_job(string name, bnn_workload wl = null);
      bnn_job_seq seq = bnn_job_seq::type_id::create(name);
      seq.cfg = cfg;
      seq.bwl = wl;
      seq.start(env.axi_agent.sequencer);
   endtask

   // a directed workload: size, placement, data kinds; data generated here
   function bnn_workload make_job(int unsigned C, int unsigned G, int unsigned D,
                                  bit [31:0] waddr, bit [31:0] xaddr, bit [31:0] dst,
                                  bnn_pattern_e wpat = BPAT_RANDOM, bnn_pattern_e xpat = BPAT_RANDOM,
                                  bnn_thr_e thr = THR_MEAN);
      bnn_workload wl = bnn_workload::type_id::create("wl");
      wl.set_cfg(cfg);
      wl.C = C;  wl.G = G;  wl.D = D;
      wl.waddr = waddr;  wl.xaddr = xaddr;  wl.dst = dst;
      wl.wpat = wpat;  wl.xpat = xpat;  wl.thr_mode = thr;
      wl.post_randomize();
      return wl;
   endfunction
endclass
