// ============================================================================
// Sequence: npu_reg_seq
// Base class of the NPU sequences: register map of the NPU wrapper
// (npu_wrapper_regs.rdl) and the register accesses that firmware would do
// (write() and read() from cpu_reg_seq):
//   status()     read REG_RDMA_STATUS or REG_WDMA_STATUS
//   wait_done()  poll REG_WDMA_STATUS until done = 1 (or timeout)
// ============================================================================
class npu_reg_seq extends cpu_reg_seq;
   `uvm_object_utils(npu_reg_seq)

   localparam bit [31:0] NPU_BASE   = 32'h4000_0000;
   localparam bit [31:0] RDMA_ADDR  = NPU_BASE + 'h00;
   localparam bit [31:0] RDMA_LEN   = NPU_BASE + 'h04;
   localparam bit [31:0] RDMA_CTRL  = NPU_BASE + 'h08;
   localparam bit [31:0] WDMA_ADDR  = NPU_BASE + 'h0C;
   localparam bit [31:0] WDMA_LEN   = NPU_BASE + 'h10;
   localparam bit [31:0] WDMA_CTRL  = NPU_BASE + 'h14;
   localparam bit [31:0] RDMA_STATUS = NPU_BASE + 'h18;
   localparam bit [31:0] WDMA_STATUS = NPU_BASE + 'h1C;

   // fields of REG_RDMA_STATUS and REG_WDMA_STATUS (same layout)
   localparam int unsigned ST_BUSY  = 0;
   localparam int unsigned ST_DONE  = 1;
   localparam int unsigned ST_ERROR = 2;
   localparam int unsigned ST_CODE  = 4;   // err_code[7:4]

   // error codes of the DMAs (axi_dma_rd / axi_dma_wr)
   localparam bit [3:0] ERR_NONE      = 4'd0;
   localparam bit [3:0] ERR_RD_SLVERR = 4'd4;
   localparam bit [3:0] ERR_RD_DECERR = 4'd5;
   localparam bit [3:0] ERR_WR_SLVERR = 4'd6;
   localparam bit [3:0] ERR_WR_DECERR = 4'd7;

   time timeout = 200us;   // error if a job does not complete in time

   function new(string name = "npu_reg_seq");
      super.new(name);
   endfunction

   // a status register (RDMA_STATUS or WDMA_STATUS, 32 bits)
   task status(logic [31:0] addr, output logic [31:0] st);
      logic [63:0] d;
      read(addr, d);
      st = d[31:0];
   endtask

   // poll REG_WDMA_STATUS until done = 1 (the output is in memory);
   // ok = 0 on timeout
   // Invariant while polling: a started WDMA that is not done yet must be busy.
   task wait_done(output logic [31:0] st, output bit ok);
      time deadline = $time + timeout;
      ok = 1'b0;
      do begin
         status(WDMA_STATUS, st);
         if (st[ST_DONE] === 1'b1) begin
            ok = 1'b1;
            return;
         end
         if (st[ST_BUSY] !== 1'b1) begin
            `uvm_error(get_type_name(), {"WDMA started but neither done nor busy: ", status2string(st)})
            return;     // ok = 0: stop polling (one error, not one per read)
         end
      end while ($time < deadline);
   endtask

   function string status2string(logic [31:0] st);
      return $sformatf("busy=%0b done=%0b error=%0b err_code=%0d",
                       st[ST_BUSY], st[ST_DONE], st[ST_ERROR], st[ST_CODE +: 4]);
   endfunction
endclass
