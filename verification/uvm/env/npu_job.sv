// ============================================================================
// Class: npu_job
// Data container for one complete NPU job
// One job of the NPU wrapper, as assembled by npu_observer:
// the register values at the DMA starts, and all DMA bursts of the job.
// Accelerator-independent: accelerator registers are in 'regs'.
// Created by observer when first DMA is started, fills the register values and descriptors
// lifts the view: Now we can work with accelerator jobs
// ============================================================================
class npu_job extends uvm_sequence_item;
   `uvm_object_utils(npu_job)

   int unsigned  num;                 // job number: 0, 1, 2, ...

   // register values (offset -> value) at the last DMA start of the job
   // generic register 
   logic [31:0]	 regs[bit [15:0]];

   // DMA descriptors, taken from the registers at the start
   bit		 rd_started, wr_started;
   logic [31:0]	 rdma_addr, rdma_len;
   logic [31:0]	 wdma_addr, wdma_len;

   // observed bursts on the data port (in completion order)
   axi_mon_item  rd[$];
   axi_mon_item  wr[$];

   time		 start_time, end_time;

   function new(string name = "npu_job");
      super.new(name);
   endfunction

   // beats a DMA needs for 'len' bytes (aligned start address, 8-byte beats)
   function int unsigned exp_beats(logic [31:0] len);
      return (len[19:0] + 7) / 8;
   endfunction

   function int unsigned rd_beats();
      int unsigned n = 0;
      foreach (rd[i]) n += rd[i].data.size();
      return n;
   endfunction

   function int unsigned wr_beats();
      int unsigned n = 0;
      foreach (wr[i]) n += wr[i].data.size();
      return n;
   endfunction

   // both DMAs started and all beats seen
   function bit complete();
      return rd_started && wr_started &&
        rd_beats() == exp_beats(rdma_len) &&
		    wr_beats() == exp_beats(wdma_len);
   endfunction

   virtual function string convert2string();
      string s;
      s = $sformatf("job %0d (%0t..%0t)", num, start_time, end_time);
      s = {s, $sformatf("\n      RDMA addr=0x%08h len=%0d: %0d/%0d beats in %0d burst(s)",
                        rdma_addr, rdma_len, rd_beats(), exp_beats(rdma_len), rd.size())};
      s = {s, $sformatf("\n      WDMA addr=0x%08h len=%0d: %0d/%0d beats in %0d burst(s)",
                        wdma_addr, wdma_len, wr_beats(), exp_beats(wdma_len), wr.size())};
      foreach (regs[off])
        s = {s, $sformatf("\n      reg 0x%02h = 0x%08h", off, regs[off])};
      return s;
   endfunction
endclass
