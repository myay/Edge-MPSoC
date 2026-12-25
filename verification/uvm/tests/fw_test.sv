// ============================================================================
// Test: fw_test
// PicoRV32 runs a firmware program (firmware/, loaded with +FIRMWARE by
// soc_uvm_tb). The test waits for the exit of the firmware: exit code 0 is
// a pass; another code, a CPU trap or no exit within +FW_TIMEOUT_US
// (default 50 000 us) is an error. The firmware prints its own checks
// ("[FW] PASS ...") through the simulation console.
//   ./run_soc_tb.sh uvm +UVM_TESTNAME=fw_test +FIRMWARE=firmware/build/boot_test.hex
// ============================================================================
class fw_test extends base_test;
   `uvm_component_utils(fw_test)

   function new(string name = "fw_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual task run_phase(uvm_phase phase);
      uvm_event    ev = uvm_event_pool::get_global("fw_exit");
      string       fw;
      int unsigned timeout_us = 50_000;
      int unsigned code;
      bit          trap;

      phase.raise_objection(this);
      if (!$value$plusargs("FIRMWARE=%s", fw))
        `uvm_fatal(get_type_name(), "no program: use +FIRMWARE=<file.hex> (firmware/Makefile)")
      void'($value$plusargs("FW_TIMEOUT_US=%d", timeout_us));
      `uvm_info(get_type_name(), {"[TEST] firmware ", fw}, UVM_LOW)

      fork
         ev.wait_trigger();
         #(timeout_us * 1us);
      join_any
      disable fork;

      if (!ev.is_on())
        `uvm_error(get_type_name(), $sformatf("firmware did not exit within %0d us", timeout_us))
      else begin
         void'(uvm_config_db#(int unsigned)::get(null, "", "fw_exit_code", code));
         void'(uvm_config_db#(bit)::get(null, "", "fw_trap", trap));
         if (trap)
           `uvm_error(get_type_name(), "PicoRV32 trap (stopped) before the firmware exit")
         else if (code != 0)
           `uvm_error(get_type_name(), $sformatf("firmware exit code %0d (number of failed checks)", code))
         `uvm_info(get_type_name(), $sformatf("firmware exit code %0d at %0t", code, $time), UVM_LOW)
      end
      phase.drop_objection(this);
   endtask
endclass
