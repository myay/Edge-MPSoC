class npu_stub_smoke_test extends base_test;
   `uvm_component_utils(npu_stub_smoke_test)

   function new(string name = "npu_stub_smoke_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction // new

   // passive monitors on the two AXI ports of the NPU wrapper
   axi_port_monitor cfg_mon;   // configuration port (register writes)
   axi_port_monitor dat_mon;   // data port (DMA reads and writes)
   npu_observer     observer;  // combines both into NPU jobs
   npu_scoreboard   npu_sb;    // checks every job against the reference model
   
   virtual function void build_phase(uvm_phase phase);
      virtual axi_mon_if cfg_vif, dat_vif;
      super.build_phase(phase);   // builds env (base_test)

      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "npu_cfg_vif", cfg_vif))
        `uvm_fatal(get_type_name(), "npu_cfg_vif not found")
      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "npu_dat_vif", dat_vif))
        `uvm_fatal(get_type_name(), "npu_dat_vif not found")

      // same class, different port: decided only by the config path
      // hand each vif to a mon
      uvm_config_db#(virtual axi_mon_if)::set(this, "cfg_mon", "vif", cfg_vif);
      uvm_config_db#(virtual axi_mon_if)::set(this, "dat_mon", "vif", dat_vif);

      // build the monitor objects
      cfg_mon = axi_port_monitor::type_id::create("cfg_mon", this);
      dat_mon = axi_port_monitor::type_id::create("dat_mon", this);
      // build observer object
      observer = npu_observer::type_id::create("observer", this);

      // this test runs the stub: use its reference model wherever an
      // npu_ref_model is created (factory override)
      set_type_override_by_type(npu_ref_model::get_type(), npu_stub_ref_model::get_type());
      npu_sb = npu_scoreboard::type_id::create("npu_sb", this);
   endfunction

   // wire the monitors to the observer (after all components are built)
   virtual function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      cfg_mon.ap.connect(observer.cfg_export);
      dat_mon.ap.connect(observer.dat_export);
      observer.ap.connect(npu_sb.job_export);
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
