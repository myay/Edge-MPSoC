// ============================================================================
// Class: axi_port_monitor
// Passive monitor for one AXI4 port (axi_mon_if). It never drives a signal.
// It assembles handshakes into complete bursts (axi_mon_item) and publishes
// each one on the analysis port 'ap':
//   read : at the last R beat
//   write: at the B response
// The virtual interface is taken from uvm_config_db under the key "vif",
// so the same class can watch any port (set per instance path).
// ============================================================================
class axi_port_monitor extends uvm_monitor;
   `uvm_component_utils(axi_port_monitor)

   virtual axi_mon_if vif;
   // define analysis port to send axi_mon_item objects
   uvm_analysis_port #(axi_mon_item) ap;

   // ---- open transactions ----
   // Responses with different IDs may come in any order, with the same ID
   // in request order -> one queue per ID.
   // assiciative array, entries can be accessed by IDs
   axi_mon_item rd_q[bit [7:0]][$];  // reads: AR seen, waiting for R beats
   axi_mon_item b_q [bit [7:0]][$];  // writes: AW + all W beats, waiting for B
   // AXI4 W beats have no ID; they come in the order of the AW requests.
   // W may even come before its AW, so both are queued and paired in order.
   axi_mon_item aw_q[$];             // AW seen, waiting for its W burst
   axi_mon_item w_q[$];              // complete W bursts, waiting for their AW
   axi_mon_item w_cur;               // W burst being collected (null: none)

   function new(string name = "axi_port_monitor", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      ap = new("ap", this);
      // fetch the axi_mon_if
      if (!uvm_config_db#(virtual axi_mon_if)::get(this, "", "vif", vif))
        `uvm_fatal(get_name(), "no virtual interface 'vif' in uvm_config_db")
   endfunction

   // One loop, one iteration per clock edge. The channels are checked in a
   // fixed order, so handshakes in the same cycle are always handled alike.
   virtual task run_phase(uvm_phase phase);
      forever begin
         @(vif.mon_cb);
         if (vif.rst_n !== 1'b1) begin   // in reset: drop everything open
            reset_state();
            continue;
         end
         if (vif.mon_cb.aw_valid && vif.mon_cb.aw_ready) sample_aw();
         if (vif.mon_cb.w_valid  && vif.mon_cb.w_ready)  sample_w();
         pair_writes();
         if (vif.mon_cb.b_valid  && vif.mon_cb.b_ready)  sample_b();
         if (vif.mon_cb.ar_valid && vif.mon_cb.ar_ready) sample_ar();
         if (vif.mon_cb.r_valid  && vif.mon_cb.r_ready)  sample_r();
      end
   endtask

   // ---- write path ----
   function void sample_aw();
      axi_mon_item t = axi_mon_item::type_id::create("wr");
      t.is_write   = 1'b1;
      t.id         = vif.mon_cb.aw_id;
      t.addr       = vif.mon_cb.aw_addr;
      t.len        = vif.mon_cb.aw_len;
      t.size       = vif.mon_cb.aw_size;
      t.burst      = vif.mon_cb.aw_burst;
      t.resp       = 2'b00;
      t.start_time = $time;
      aw_q.push_back(t);
   endfunction

   function void sample_w();
      if (w_cur == null) w_cur = axi_mon_item::type_id::create("w");
      w_cur.data.push_back(vif.mon_cb.w_data);
      w_cur.strb.push_back(vif.mon_cb.w_strb);
      if (vif.mon_cb.w_last) begin
         w_q.push_back(w_cur);
         w_cur = null;
      end
   endfunction

   // combine the oldest AW with the oldest complete W burst
   function void pair_writes();
      while (aw_q.size() > 0 && w_q.size() > 0) begin
         axi_mon_item t = aw_q.pop_front();
         axi_mon_item w = w_q.pop_front();
         t.data = w.data;
         t.strb = w.strb;
         if (t.data.size() != t.len + 1)
           `uvm_error(get_name(), $sformatf("write addr=0x%08h: %0d W beats, AW len=%0d expects %0d",
                                            t.addr, t.data.size(), t.len, t.len + 1))
         b_q[t.id].push_back(t);
      end
   endfunction

   function void sample_b();
      bit [7:0] id = vif.mon_cb.b_id;
      axi_mon_item t;
      if (!b_q.exists(id) || b_q[id].size() == 0) begin
         `uvm_error(get_name(), $sformatf("B response id=%0d without an open write", id))
         return;
      end
      t          = b_q[id].pop_front();
      t.resp     = vif.mon_cb.b_resp;
      t.end_time = $time;
      publish(t);
   endfunction

   // ---- read path ----
   function void sample_ar();
      axi_mon_item t = axi_mon_item::type_id::create("rd");
      t.is_write   = 1'b0;
      t.id         = vif.mon_cb.ar_id;
      t.addr       = vif.mon_cb.ar_addr;
      t.len        = vif.mon_cb.ar_len;
      t.size       = vif.mon_cb.ar_size;
      t.burst      = vif.mon_cb.ar_burst;
      t.resp       = 2'b00;
      t.start_time = $time;
      rd_q[t.id].push_back(t);
   endfunction

   function void sample_r();
      bit [7:0] id = vif.mon_cb.r_id;
      axi_mon_item t;
      if (!rd_q.exists(id) || rd_q[id].size() == 0) begin
         `uvm_error(get_name(), $sformatf("R beat id=%0d without an open read", id))
         return;
      end
      t = rd_q[id][0];                       // oldest read with this ID
      t.data.push_back(vif.mon_cb.r_data);
      if (vif.mon_cb.r_resp > t.resp) t.resp = vif.mon_cb.r_resp;  // keep the worst
      if (vif.mon_cb.r_last) begin
         void'(rd_q[id].pop_front());
         if (t.data.size() != t.len + 1)
           `uvm_error(get_name(), $sformatf("read addr=0x%08h: %0d R beats, AR len=%0d expects %0d",
                                            t.addr, t.data.size(), t.len, t.len + 1))
         t.end_time = $time;
         publish(t);
      end
   endfunction

   // ---- helpers ----
   function void publish(axi_mon_item t);
      `uvm_info(get_name(), t.convert2string(), UVM_MEDIUM)
      ap.write(t);
   endfunction

   function void reset_state();
      rd_q.delete();
      b_q.delete();
      aw_q.delete();
      w_q.delete();
      w_cur = null;
   endfunction

   // end of test: every observed transaction must have finished
   virtual function void check_phase(uvm_phase phase);
      int  n = aw_q.size() + w_q.size() + (w_cur != null);
      super.check_phase(phase);
      foreach (rd_q[id]) n += rd_q[id].size();
      foreach (b_q[id])  n += b_q[id].size();
      if (n != 0)
        `uvm_error(get_name(), $sformatf("%0d transaction(s) still open at the end of the test", n))
   endfunction
endclass
