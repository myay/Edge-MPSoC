// ============================================================================
// Test: npu_bnn_corner_test
// Directed BNN jobs for the limits of the core and of the memory layout that
// random jobs reach rarely (BnnSplit build: weights in the data SRAM, inputs
// in the input SRAM; sizes for M=16, N=128):
//   smallest job; largest weight block (across 4 KiB, result in the data
//   SRAM); full input buffer with all R accumulators; many groups;
//   thresholds at the decision boundary (popcount == T) and the extremes
//   (all results 1, all 0, popcount 0 with T = 0); partial last result word.
//   ./run_soc_tb.sh uvm bnn +UVM_TESTNAME=npu_bnn_corner_test
// ============================================================================
class npu_bnn_corner_test extends npu_bnn_base_test;
   `uvm_component_utils(npu_bnn_corner_test)

   localparam bit [31:0] DMEM = 32'h1000_0000;   // data SRAM (weight block)
   localparam bit [31:0] XMEM = 32'h1001_0000;   // input SRAM (inputs)

   function new(string name = "npu_bnn_corner_test", uvm_component parent = null);
      super.new(name, parent);
   endfunction

   virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      if (!cfg.SPLIT || cfg.M != 16 || cfg.N != 128 || cfg.R < 64)
        `uvm_fatal(get_type_name(), "the corner jobs are sized for the WS 16/128 split build (M=16, N=128, R=64)")
      `uvm_info(get_type_name(), "[TEST] directed corner-case BNN jobs", UVM_LOW)
      //                         C   G   D   weights        inputs         result
      run_job("smallest",  make_job( 1,  1,  1, DMEM,          XMEM,          XMEM + 'h1000));
      run_job("max_wblk",  make_job(31,  1,  8, DMEM,          XMEM,          DMEM + 'h1F80));  // 7968 B, across 4 KiB
      run_job("full_xbuf", make_job( 4,  2, 64, DMEM + 'h100,  XMEM,          XMEM + 'h1000));  // C*D = 256, D = R
      run_job("groups8",   make_job( 2,  8,  5, DMEM,          XMEM + 'h200,  DMEM + 'h1800));
      run_job("partial",   make_job( 5,  1,  3, DMEM + 'h400,  XMEM + 'h100,  XMEM + 'h1F00));  // 48 result bits
      // thresholds
      run_job("thr_exact", make_job( 6,  4, 16, DMEM,          XMEM,          XMEM + 'h1800,
                                     BPAT_RANDOM, BPAT_RANDOM, THR_EXACT));   // popcount == T -> 0, T - 1 -> 1
      run_job("all_one",   make_job( 3,  2,  7, DMEM,          XMEM,          XMEM + 'h1800,
                                     BPAT_ZERO,   BPAT_ZERO,   THR_MIN));     // popcount = C*N > 0
      run_job("all_zero",  make_job( 3,  2,  7, DMEM,          XMEM,          XMEM + 'h1800,
                                     BPAT_RANDOM, BPAT_RANDOM, THR_MAX));     // popcount <= C*N = T
      run_job("pc_zero",   make_job( 2,  1,  4, DMEM,          XMEM,          XMEM + 'h1800,
                                     BPAT_ONES,   BPAT_ZERO,   THR_MIN));     // popcount 0, T 0: 0 > 0 is false
      `uvm_info(get_type_name(), "[TEST] all jobs done", UVM_LOW)
      phase.drop_objection(this);
   endtask
endclass
