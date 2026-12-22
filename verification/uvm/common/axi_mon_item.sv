// ============================================================================
// Class: axi_mon_item
// It is a data container -> used by axi_port_monitor to represent axi transfers
// Holds one complete AXI burst as observed by axi_port_monitor (read or write).
// A read is complete after its last R beat, a write after its B response.
// ============================================================================
class axi_mon_item extends uvm_sequence_item;
   `uvm_object_utils(axi_mon_item)

   // address phase (AR or AW)
   logic        is_write;    // 1: write (AW/W/B), 0: read (AR/R)
   logic [7:0]	id;
   logic [31:0]	addr;
   logic [7:0]	len;         // beats - 1
   logic [2:0]	size;        // bytes per beat = 2^size
   logic [1:0]	burst;

   // data phase: one entry per beat
   // queues are used to collect the transferred data
   logic [63:0]	data[$];
   logic [7:0]	strb[$];     // writes only

   // response: B response of a write; for a read the worst R response
   logic [1:0]	resp;

   // when the address handshake and the completion were seen
   time		start_time;
   time		end_time;

   function new(string name = "axi_mon_item");
      super.new(name);
   endfunction

   // one header line, then one line per beat
   virtual function string convert2string();
      string s;
      s = $sformatf("%s id=%0d addr=0x%08h len=%0d size=%0d beats=%0d resp=%0d (%0t..%0t)",
                    is_write ? "WR" : "RD", id, addr, len, size, data.size(), resp,
                    start_time, end_time);
      foreach (data[i])
        s = {s, $sformatf("\n      beat %0d: data=%016h", i, data[i])};
      return s;
   endfunction
endclass
