// verification/uvm/agents/cpu_axi_agent/sequences/npu_stub_smoke_seq.sv
// generates a sequence of transactions
class npu_stub_smoke_seq extends uvm_sequence#(axi_transaction);
   `uvm_object_utils(npu_stub_smoke_seq)

   function new(string name = "npu_stub_smoke_seq");
      super.new(name);
   endfunction

   // one register or memory write through the CPU BFM
   task write(logic [31:0] addr, logic [63:0] data);
      axi_transaction req = axi_transaction::type_id::create("req");
      start_item(req);
      req.cmd  = AXI_WRITE;
      req.addr = addr;
      req.data = data;
      finish_item(req);
   endtask

   virtual task body();
      // read DMA: source address, length, start (as in soc_tb.sv)
      write(32'h4000_0000, 64'h1000_00B8);
      write(32'h4000_0004, 64'h0000_003F);
      write(32'h4000_0008, 64'h0000_0001);
      // write DMA: destination address, length, start
      write(32'h4000_000C, 64'h1000_0200);
      write(32'h4000_0010, 64'h0000_003F);
      write(32'h4000_0014, 64'h0000_0001);
   endtask
endclass
