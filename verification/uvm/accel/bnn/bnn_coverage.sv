// ============================================================================
// Class: bnn_coverage
// Functional coverage of the BNN jobs, sampled from what the DUT did (the
// registers and bursts of the jobs of bnn_observer):
//   layer size C, G, D; input buffer fill C*D; result: all 0, all 1 or mixed;
//   partial last result word; SRAM of the result; weight block across 4 KiB.
// Replaces npu_coverage in the BNN tests (factory override); the DMA-level
// covergroup of the base class is not sampled (cov_report.py skips it).
// ============================================================================
class bnn_coverage extends npu_coverage;
   `uvm_component_utils(bnn_coverage)

   localparam bit [15:0] REG_C = 16'h18, REG_G = 16'h1C, REG_D = 16'h20, REG_WADDR = 16'h28;

   bnn_cfg      cfg;
   int unsigned	C, G, D, xfill, out_kind, out_partial, dst_sram, w_4k;

   covergroup bnn_job_cg;
      cp_C: coverpoint C {
         bins one_chunk = {1};                 // beta = N
         bins few       = {[2:8]};
         bins many      = {[9:30]};
         bins max       = {31};                // largest weight block of the tests
      }
      cp_G: coverpoint G {
         bins one_group = {1};
         bins few       = {[2:4]};
         bins many      = {[5:8]};
      }
      cp_D: coverpoint D {
         bins one_col   = {1};
         bins few       = {[2:16]};
         bins many      = {[17:63]};
         bins all_acc   = {64};                // D = R: all accumulators used
      }
      cp_xfill: coverpoint xfill {             // input buffer: C*D of XB_DEPTH chunks
         bins low       = {[1:64]};
         bins high      = {[65:255]};
         bins full      = {256};
      }
      cp_out: coverpoint out_kind {
         bins all_zero  = {0};
         bins all_one   = {1};
         bins mixed     = {2};
      }
      cp_partial: coverpoint out_partial {
         bins full_last_word    = {0};
         bins partial_last_word = {1};
      }
      cp_dst: coverpoint dst_sram {
         bins data_sram  = {0};
         bins input_sram = {1};
      }
      cp_w_4k: coverpoint w_4k {
         bins no_cross = {0};
         bins cross_4k = {1};
      }
   endgroup

   function new(string name = "bnn_coverage", uvm_component parent = null);
      super.new(name, parent);
      bnn_job_cg = new();
   endfunction

   virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(bnn_cfg)::get(this, "", "bnn_cfg", cfg))
        `uvm_fatal(get_name(), "bnn_cfg not found in uvm_config_db")
   endfunction

   virtual function void write(npu_job t);
      int unsigned nbits, ones = 0, k = 0;
      bit [31:0]   waddr;
      C = t.regs[REG_C][15:0];  G = t.regs[REG_G][15:0];  D = t.regs[REG_D][15:0];
      xfill       = C * D;
      nbits       = cfg.obits(G, D);
      out_partial = (nbits % 64 != 0);
      dst_sram    = (t.wdma_addr >= cfg.INPUT_SRAM);
      waddr       = t.regs[REG_WADDR];
      w_4k        = crosses_4k(waddr, cfg.wchunks(C, G) * cfg.wpc() * 8);
      // result bits as written (only the nbits valid bits)
      foreach (t.wr[b])
        foreach (t.wr[b].data[i]) begin
           k = (t.wr[b].addr + 8*i - t.wdma_addr) / 8;   // result word index
           for (int j = 0; j < 64; j++)
             if (64 * k + j < nbits && t.wr[b].data[i][j]) ones++;
        end
      out_kind = (ones == 0) ? 0 : (ones == nbits) ? 1 : 2;
      bnn_job_cg.sample();
      n_jobs++;
   endfunction

   virtual function void report_phase(uvm_phase phase);
      `uvm_info(get_name(), $sformatf("BNN functional coverage: %0.1f %% of all bins hit (%0d jobs sampled); per bin: python3 verification/uvm/scripts/cov_report.py",
                                      bnn_job_cg.get_inst_coverage(), n_jobs), UVM_LOW)
   endfunction
endclass
