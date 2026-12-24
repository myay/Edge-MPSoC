// ============================================================================
// Class: npu_coverage
// Functional coverage of the NPU jobs, sampled from what the DUT actually
// did (the jobs of npu_observer), not from what the test intended.
// Answers: which kinds of jobs has the regression exercised so far?
//
//   observer.ap -> analysis_export (uvm_subscriber) -> write(job) -> sample
//
// Generic DMA-level coverage; an accelerator can extend this class with its
// own covergroup (configuration registers, data features).
//
// Note (tool support): get_inst_coverage() of the whole covergroup works; the
// per-bin hit counts are written to coverage.dat (--coverage-user) and
// printed by verification/uvm/scripts/cov_report.py.
// ============================================================================
class npu_coverage extends uvm_subscriber #(npu_job);
   `uvm_component_utils(npu_coverage)

   // values of the current job, set in write() right before sample()
   int unsigned len;         // bytes (WDMA_LEN; the stub uses the same for both DMAs)
   int unsigned	len_rem;     // len % 8: bytes in a partial last beat (0: none)
   int unsigned	rd_bursts;   // AXI read bursts of the read DMA
   int unsigned	wr_bursts;   // AXI write bursts of the write DMA
   bit		rd_4k;       // read buffer crosses a 4 KiB boundary
   bit		wr_4k;       // write buffer crosses a 4 KiB boundary
   int unsigned	data_kind;   // 0: all zero, 1: a 32-bit half is 0xFFFF_FFFF, 2: other

   int unsigned	n_jobs;

   covergroup npu_job_cg;
      cp_len: coverpoint len {
         bins below_beat  = {[1:7]};        // less than one 8-byte beat
         bins one_beat    = {8};
         bins one_burst   = {[9:128]};      // up to one 16-beat burst
         bins multi_burst = {[129:1024]};
         bins long_job    = {[1025:2048]};
      }
      cp_partial: coverpoint len_rem {
         bins full_last_beat    = {0};
         bins partial_last_beat = {[1:7]};
      }
      cp_rd_4k: coverpoint rd_4k {
         bins no_cross = {0};
         bins cross_4k = {1};
      }
      cp_wr_4k: coverpoint wr_4k {
         bins no_cross = {0};
         bins cross_4k = {1};
      }
      cp_rd_bursts: coverpoint rd_bursts {
         bins one  = {1};
         bins few  = {[2:4]};
         bins many = {[5:1000]};
      }
      cp_data: coverpoint data_kind {
         bins all_zero = {0};
         bins overflow = {1};               // stub: +1 wraps to 0
         bins other    = {2};
      }
   endgroup

   function new(string name = "npu_coverage", uvm_component parent = null);
      super.new(name, parent);
      npu_job_cg = new();
   endfunction

   // does [addr, addr + len) cross a 4 KiB boundary?
   function bit crosses_4k(logic [31:0] addr, logic [31:0] len);
      return (len != 0) && ((addr >> 12) != ((addr + len - 1) >> 12));
   endfunction

   // classify the data the read DMA delivered to the accelerator
   function int unsigned classify(npu_job job);
      bit	all_zero = 1'b1;
      foreach (job.rd[k])
        foreach (job.rd[k].data[i]) begin
           logic [63:0] w = job.rd[k].data[i];
           if (w[63:32] == 32'hFFFF_FFFF || w[31:0] == 32'hFFFF_FFFF) return 1;
           if (w != 64'h0) all_zero = 1'b0;
        end
      return all_zero ? 0 : 2;
   endfunction

   // called by the analysis port of the observer for every completed job
   virtual function void write(npu_job t);
      len       = t.wdma_len[19:0];
      len_rem   = len % 8;
      rd_bursts = t.rd.size();
      wr_bursts = t.wr.size();
      rd_4k     = crosses_4k(t.rdma_addr, t.rdma_len[19:0]);
      wr_4k     = crosses_4k(t.wdma_addr, t.wdma_len[19:0]);
      data_kind = classify(t);
      npu_job_cg.sample();
      n_jobs++;
   endfunction

   virtual function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info(get_name(), $sformatf("functional coverage: %0.1f %% of all bins hit (%0d jobs sampled); per bin: python3 verification/uvm/scripts/cov_report.py",
                                      npu_job_cg.get_inst_coverage(), n_jobs), UVM_LOW)
   endfunction
endclass
