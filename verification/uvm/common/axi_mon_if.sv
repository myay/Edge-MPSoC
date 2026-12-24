// ============================================================================
// Interface: axi_mon_if
// axi_mon_if is a passive "window" onto one AXI port: 
// the testbench copies the port's signals into it with assign,
// and the monitor reads them through its clocking block without driving anything.
// Fixed widths: narrower IDs are zero-extended,
// so every port uses the same interface type (one virtual interface type
// in uvm_config_db).
// ============================================================================
interface axi_mon_if (input logic clk, input logic rst_n);

   // write address channel (AW)
   logic        aw_valid, aw_ready;
   logic [7:0]	aw_id;
   logic [31:0]	aw_addr;
   logic [7:0]	aw_len;      // beats - 1
   logic [2:0]	aw_size;     // bytes per beat = 2^size
   logic [1:0]	aw_burst;

   // write data channel (W): no ID in AXI4, beats follow the AW order
   logic	w_valid, w_ready, w_last;
   logic [63:0]	w_data;
   logic [7:0]	w_strb;

   // write response channel (B)
   logic	b_valid, b_ready;
   logic [7:0]	b_id;
   logic [1:0]	b_resp;

   // read address channel (AR)
   logic	ar_valid, ar_ready;
   logic [7:0]	ar_id;
   logic [31:0]	ar_addr;
   logic [7:0]	ar_len;
   logic [2:0]	ar_size;
   logic [1:0]	ar_burst;

   // read data channel (R)
   logic	r_valid, r_ready, r_last;
   logic [7:0]	r_id;
   logic [63:0]	r_data;
   logic [1:0]	r_resp;

   // the monitor samples at every clock edge (-> #1 step before it)
   // these values are assigned in soc_uvm_tb
   // they are read by the monitor class
   clocking mon_cb @(posedge clk);
      default input #1step;
      input	aw_valid, aw_ready, aw_id, aw_addr, aw_len, aw_size, aw_burst;
      input	w_valid, w_ready, w_last, w_data, w_strb;
      input	b_valid, b_ready, b_id, b_resp;
      input	ar_valid, ar_ready, ar_id, ar_addr, ar_len, ar_size, ar_burst;
      input	r_valid, r_ready, r_last, r_id, r_data, r_resp;
   endclocking

endinterface
