// ============================================================================
// Class: npu_base_test
// Builds and wires the NPU checking path: the two monitors, the observer and the scoreboard. 
// It generates no stimulus itself; the tests derived from it add that.
//
// Common base of all NPU tests: builds the NPU checking path on top of the
// SoC environment of base_test:
//   cfg_mon, dat_mon, dx_mon -> observer -> npu_sb (with the reference model)
//                                -> npu_cov (functional coverage)
// The reference model is selected by the derived test with a factory
// override before super.build_phase(), e.g.
//   set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
// ============================================================================
class npu_base_test extends base_test;
   `uvm_component_utils(npu_base_test)

   axi_port_monitor cfg_mon;   // configuration port (register writes)
   axi_port_monitor dat_mon;   // data port (DMA reads and writes)
   axi_port_monitor dx_mon;    // second read port (BNN split: inputs); idle otherwise
   npu_observer     observer;  // combines both into NPU jobs
   npu_scoreboard   npu_sb;    // checks every job against the reference model
   npu_coverage     npu_cov;   // functional coverage of the observed jobs

   function new(string name = "npu_base_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      virtual axi_mon_if cfg_vif, dat_vif, dx_vif;
      // runs base_test's build_phase, which creates env with the CPU AXI agent (sequencer, driver, monitor) and the SoC scoreboard
      super.build_phase(phase);   // builds env (base_test)

      // fetch the vif from the testbench, now under name cfg_vif / dat_vif
      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "npu_cfg_vif", cfg_vif))
        `uvm_fatal(get_type_name(), "npu_cfg_vif not found")
      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "npu_dat_vif", dat_vif))
        `uvm_fatal(get_type_name(), "npu_dat_vif not found")
      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "npu_dx_vif", dx_vif))
        `uvm_fatal(get_type_name(), "npu_dx_vif not found")

      // Each monitor fetched vif and gets the interface addressed to it
      uvm_config_db#(virtual axi_mon_if)::set(this, "cfg_mon", "vif", cfg_vif);
      uvm_config_db#(virtual axi_mon_if)::set(this, "dat_mon", "vif", dat_vif);
      uvm_config_db#(virtual axi_mon_if)::set(this, "dx_mon",  "vif", dx_vif);

      // Why the calls for vif? You can picture it like this:
      // - the testbench puts the interface in a box labelled "npu_cfg_vif";
      // - the test takes it out and puts it in a new box labelled "vif", addressed to cfg_mon;
      // - cfg_mon opens the box addressed to it.
      cfg_mon  = axi_port_monitor::type_id::create("cfg_mon", this);
      dat_mon  = axi_port_monitor::type_id::create("dat_mon", this);
      dx_mon   = axi_port_monitor::type_id::create("dx_mon", this);
      observer = npu_observer::type_id::create("observer", this);
      npu_sb   = npu_scoreboard::type_id::create("npu_sb", this);
      npu_cov  = npu_coverage::type_id::create("npu_cov", this);
   endfunction

   virtual function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      cfg_mon.ap.connect(observer.cfg_export);
      dat_mon.ap.connect(observer.dat_export);
      dx_mon.ap.connect(observer.dat_export);         // both data ports feed one job
      observer.ap.connect(npu_sb.job_export);
      observer.ap.connect(npu_cov.analysis_export);   // one port, two subscribers
   endfunction

   // no stimulus here: run_phase comes from the derived tests
   virtual task run_phase(uvm_phase phase);
   endtask
endclass
