// ============================================================================
// Test bench: bnn_perf_tb
// Description:
//   Performance of the BNN core inside the SoC (crossbar, data SRAM, DMAs)
//   for one BNN layer, the workload of DAEBI: alpha = 64 neurons, beta = 576
//   bits per neuron, delta = 196 input columns (VGG3 / FashionMNIST).
//
//   The layer does not fit into the 8 KB data SRAM, so it is split into jobs:
//   DT input columns per job (default 28, 196 = 7 x 28) and AT neurons per
//   job (the largest power of two, multiple of M, for which weight block,
//   inputs and results of one job fit into the SRAM). Each job: layer size
//   and addresses into the BNN registers, write DMA, start; the descriptor
//   generator does the rest.
//
//   Counted in every cycle of a job (start .. result written):
//     fire      compute steps (all M units busy)
//     starve    the core can take data but the stream has none (waits for data)
//     outstall  the output register is full (write side back-pressure)
//     interlock threshold bank still in use
//     sram_rd / sram_wr  64-bit beats on the data SRAM port of the crossbar
//   Loading the tiles into the SRAM is not counted (it depends on where the
//   data comes from); the data values do not change the timing.
//
//   Result: one line "PERF,..." (CSV) at the end.
//   Parameters (Verilator -G): M, N, DATAFLOW; plusargs: +ALPHA= +BETA= +DELTA= +DT=
// ============================================================================

`timescale 1ns/1ps

module bnn_perf_tb #(
   parameter int unsigned M        = 8,
   parameter int unsigned N        = 64,
   parameter int unsigned DATAFLOW = 0,
   parameter int unsigned R        = 64
);

   logic clk = 0, rst_n = 0;
   always #5 clk = ~clk;

   // SPI inactive
   logic spi_cs = 1'b1, spi_sclk = 1'b0;
   logic [1:0] spi_mode;
   logic spi_sdo0, spi_sdo1, spi_sdo2, spi_sdo3;

   soc #(.BnnM(M), .BnnN(N), .BnnDataflow(DATAFLOW), .BnnR(R)) i_soc (
      .clk_i (clk), .rst_ni (rst_n), .test_mode_i (1'b0),
      .spi_sclk_i (spi_sclk), .spi_cs_i (spi_cs), .spi_mode_o (spi_mode),
      .spi_sdi0_i (1'b0), .spi_sdi1_i (1'b0), .spi_sdi2_i (1'b0), .spi_sdi3_i (1'b0),
      .spi_sdo0_o (spi_sdo0), .spi_sdo1_o (spi_sdo1), .spi_sdo2_o (spi_sdo2), .spi_sdo3_o (spi_sdo3)
   );

   // -------------------------------------------------------------------------
   // Counters (active while in_job)
   // -------------------------------------------------------------------------
   bit     in_job = 0;
   longint cyc = 0, fire = 0, starve = 0, outstall = 0, interlock = 0;
   longint sram_rd = 0, sram_wr = 0, npu_rd = 0;

   always @(posedge clk) if (in_job) begin
      cyc++;
      if (i_soc.i_npu_top.g_bnn.i_bnn_core.fire_q && i_soc.i_npu_top.g_bnn.i_bnn_core.en) fire++;
      if (!i_soc.i_npu_top.g_bnn.i_bnn_core.en) outstall++;
      else if (i_soc.i_npu_top.g_bnn.i_bnn_core.thr_block && i_soc.i_npu_top.g_bnn.i_bnn_core.ch_valid) interlock++;
      else if (!i_soc.i_npu_top.g_bnn.i_bnn_core.ch_valid && i_soc.i_npu_top.g_bnn.i_bnn_core.busy_q) starve++;
      if (i_soc.mst_resps[3].r_valid && i_soc.mst_reqs[3].r_ready) sram_rd++;
      if (i_soc.mst_reqs[3].w_valid  && i_soc.mst_resps[3].w_ready) sram_wr++;
      if (i_soc.i_npu_top.mst_resp_i.r_valid && i_soc.i_npu_top.mst_req_o.r_ready) npu_rd++;
   end

   // write DMA finished (status of the write DMA in the wrapper)
   bit wdma_done;
   always @(posedge clk) if (i_soc.i_npu_top.debug_wdma_status_valid) wdma_done = 1;

   // -------------------------------------------------------------------------
   // Layer, tiling, jobs
   // -------------------------------------------------------------------------
   initial begin
      int unsigned alpha = 64, beta = 576, delta = 196, dt = 28, sram = 8192;
      int unsigned C, TC, CB, at, G, wbytes, xbytes, obytes, jobs = 0, cols;
      longint t0, cyc_total;
      logic [31:0] waddr, xaddr, oaddr;

      void'($value$plusargs("ALPHA=%d", alpha));
      void'($value$plusargs("BETA=%d", beta));
      void'($value$plusargs("DELTA=%d", delta));
      void'($value$plusargs("DT=%d", dt));
      if (DATAFLOW == 1 && dt > R) dt = R;

      C  = (beta + N - 1) / N;                 // chunks per neuron (padded)
      TC = (16 * M + N - 1) / N;               // threshold chunks per group
      CB = N / 8;                              // bytes per chunk
      // largest neuron tile that fits (with dt columns)
      at = alpha;
      forever begin
         G      = at / M;
         wbytes = G * (TC + C * M) * CB;
         xbytes = dt * C * CB;
         obytes = ((at * dt + 63) / 64) * 8;
         if (wbytes + xbytes + obytes <= sram || at <= M) break;
         at = at / 2;
      end
      if (wbytes + xbytes + obytes > sram) begin
         $display("PERF_ERROR: one job does not fit into %0d bytes (M=%0d N=%0d)", sram, M, N);
         $finish;
      end
      waddr = 32'h1000_0000;
      xaddr = waddr + wbytes;
      oaddr = xaddr + xbytes;

      repeat (5) @(posedge clk);
      rst_n = 1;
      repeat (20) @(posedge clk);
      $display("bnn_perf_tb: M=%0d N=%0d %s, layer %0dx%0d x %0d columns, C=%0d, tile %0d neurons x %0d columns, job memory %0d+%0d+%0d bytes",
               M, N, DATAFLOW ? "WS" : "OS", alpha, beta, delta, C, at, dt, wbytes, xbytes, obytes);

      cyc_total = 0;
      for (int a0 = 0; a0 < alpha; a0 += at)
        for (int d0 = 0; d0 < delta; d0 += dt) begin
           cols = (delta - d0 < dt) ? delta - d0 : dt;
           // job setup by the CPU (BFM): not counted in the accelerator cycles
           t0 = $time;
           i_soc.i_cpu_bfm.axi_write(32'h4000_0018, 64'(C));
           i_soc.i_cpu_bfm.axi_write(32'h4000_001C, 64'(at / M));
           i_soc.i_cpu_bfm.axi_write(32'h4000_0020, 64'(cols));
           i_soc.i_cpu_bfm.axi_write(32'h4000_0028, 64'(waddr));
           i_soc.i_cpu_bfm.axi_write(32'h4000_002C, 64'(xaddr));
           i_soc.i_cpu_bfm.axi_write(32'h4000_000C, 64'(oaddr));
           i_soc.i_cpu_bfm.axi_write(32'h4000_0010, 64'(((at * cols + 63) / 64) * 8));
           i_soc.i_cpu_bfm.axi_write(32'h4000_0014, 64'd1);
           wdma_done = 0;
           in_job = 1;                         // count from the start write on
           i_soc.i_cpu_bfm.axi_write(32'h4000_0030, 64'd1);
           while (!wdma_done) @(posedge clk);
           in_job = 0;
           cyc_total += ($time - t0) / 10;
           jobs++;
        end

      $display("PERF_HDR,dataflow,M,N,C,tile_neurons,tile_cols,jobs,cycles,cycles_with_setup,fire,starve,outstall,interlock,sram_rd,sram_wr,npu_rd,pe_util,sram_util");
      $display("PERF,%s,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0.3f,%0.3f",
               DATAFLOW ? "WS" : "OS", M, N, C, at, dt, jobs, cyc, cyc_total, fire, starve, outstall, interlock,
               sram_rd, sram_wr, npu_rd, real'(fire) / cyc, real'(sram_rd + sram_wr) / cyc);
      $finish;
   end

endmodule
