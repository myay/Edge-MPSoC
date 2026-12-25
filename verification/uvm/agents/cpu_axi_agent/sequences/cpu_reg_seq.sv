// ============================================================================
// Sequence: cpu_reg_seq
// Base class of the register sequences (NPU, data sampler): the accesses
// that firmware would do through the CPU BFM.
//   write()  one 64-bit write
//   read()   one 64-bit read
// The register blocks of the SoC use data[31:0] for every address and
// return the register in both halves of a read (erratum E3 in the TRM).
// ============================================================================
class cpu_reg_seq extends uvm_sequence #(axi_transaction);
   `uvm_object_utils(cpu_reg_seq)

   function new(string name = "cpu_reg_seq");
      super.new(name);
   endfunction

   // one 64-bit write through the CPU BFM
   task write(logic [31:0] addr, logic [63:0] data);
      axi_transaction req = axi_transaction::type_id::create("req");
      start_item(req);
      req.cmd  = AXI_WRITE;
      req.addr = addr;
      req.data = data;
      finish_item(req);
   endtask

   // one 64-bit read through the CPU BFM (the driver fills in req.data)
   task read(logic [31:0] addr, output logic [63:0] data);
      axi_transaction req = axi_transaction::type_id::create("req");
      start_item(req);
      req.cmd  = AXI_READ;
      req.addr = addr;
      finish_item(req);
      data = req.data;
   endtask
endclass
