// ============================================================================
// Module: bnn_core
// Description:
//   Binary neural network (BNN) layer accelerator for the NPU wrapper, after
//   the DAEBI architecture (M computing units with N XNOR gates each, popcount
//   adder tree, accumulator, binarization), as parameterizable SystemVerilog.
//
//   One layer computes, for every neuron a and input column d,
//       out[a][d] = popcount(XNOR(W[a], X[d])) > T[a]
//   (W: weights, X: inputs, beta bits each, T: threshold on the popcount).
//   Padding bits (beta not a multiple of N, alpha not a multiple of M) are
//   handled by software: pad with equal bits and add the padding to T.
//
// Parameters (design space)
//   M         computing units (PEs) in parallel, M divides 64
//   N         XNOR gates per PE, N = 16, 32, 64, 128, ...
//   DATAFLOW  0 = output stationary (OS), 1 = weight stationary (WS)
//   R         WS only: accumulator registers per PE = max. columns per job
//   PC_PIPE   popcount pipeline: register after every PC_PIPE levels (0: none)
//
// Interfaces
//   s_*  64-bit input stream (from the read DMA), cut into N-bit chunks
//   m_*  64-bit output stream (to the write DMA), output bits packed LSB first
//   cfg_chunks_i  C = beta/N chunks per neuron
//   cfg_groups_i  G = alpha/M neuron groups
//   cfg_cols_i    D = delta input columns (WS: D <= R)
//
// Input stream (chunks of N bits, thresholds in bits [15:0] of a chunk)
//   OS: for d in D: for g in G:  T[M] ; for c in C: { X[d][c], W[g*M+0..M-1][c] }
//   WS: for g in G:  T[M] ; for c in C: { W[g*M+0..M-1][c], X[0..D-1][c] }
// Output stream (M bits per output step, neuron g*M+i in bit i of the step)
//   OS: for d in D: for g in G: M bits      WS: for g in G: for d in D: M bits
//   The last word of a job is padded with zeros and carries m_last_o.
//
// Pipeline: chunk -> registers (X, W[M], T banks) -> fire -> XNOR + popcount
// (PC_PIPE stages) -> accumulate (+ threshold on the first chunk) -> pack.
// The threshold is subtracted when the accumulator starts (acc = popc - T),
// so the binarization is just "acc > 0". Two threshold banks (alternating
// per group) let the next group load its thresholds while the previous one is
// still in the pipeline; an interlock stalls only if that bank is still used.
// A full output register with m_ready_i low stalls the whole core.
// ============================================================================

module bnn_core #(
   parameter int unsigned M        = 4,
   parameter int unsigned N        = 64,
   parameter int unsigned DATAFLOW = 0,     // 0 = OS, 1 = WS
   parameter int unsigned R        = 64,    // WS: accumulators per PE
   parameter int unsigned PC_PIPE  = 2,
   parameter int unsigned ACC_W    = 16     // signed accumulator width
) (
   input  logic        clk_i,
   input  logic        rst_ni,

   input  logic [15:0] cfg_chunks_i,
   input  logic [15:0] cfg_groups_i,
   input  logic [15:0] cfg_cols_i,

   input  logic [63:0] s_data_i,
   input  logic        s_valid_i,
   output logic        s_ready_o,

   output logic [63:0] m_data_o,
   output logic        m_valid_o,
   input  logic        m_ready_i,
   output logic        m_last_o,

   output logic        busy_o,
   output logic        done_o          // one-cycle pulse at the end of a job
);

   localparam bit          WS     = (DATAFLOW == 1);
   localparam int unsigned NACC   = WS ? R : 1;            // accumulators per PE
   localparam int unsigned AW     = (NACC > 1) ? $clog2(NACC) : 1;
   localparam int unsigned MW     = (M > 1) ? $clog2(M) : 1;
   localparam int unsigned CW     = $clog2(N) + 1;         // popcount width
   localparam int unsigned STEPS  = 64 / M;                // output steps per word
   localparam int unsigned SW     = (STEPS > 1) ? $clog2(STEPS) : 1;
   localparam int unsigned PC_LAT = (PC_PIPE == 0) ? 0 : $clog2(N) / PC_PIPE;

   initial begin
      if (M == 0 || M > 64 || 64 % M != 0) $error("bnn_core: M must divide 64");
      if (N < 16) $error("bnn_core: N must be >= 16 (thresholds use 16 bits of a chunk)");
      if (DATAFLOW > 1) $error("bnn_core: DATAFLOW must be 0 (OS) or 1 (WS)");
   end

   // =========================================================================
   // INPUT: 64-bit words -> N-bit chunks
   // =========================================================================
   logic [N-1:0] ch_data;
   logic         ch_valid, ch_ready;
   logic         trig_final;    // the chunk taken now is the last of the job

   bnn_gearbox #(.N(N)) i_gearbox (
      .clk_i, .rst_ni,
      .s_data_i, .s_valid_i, .s_ready_o,
      .m_data_o (ch_data), .m_valid_o (ch_valid), .m_ready_i (ch_ready),
      .flush_i  (trig_final)    // last chunk of a job: drop the rest of the word
   );

   // =========================================================================
   // STALL: the output register is full and not accepted
   // =========================================================================
   logic en;
   assign en = !(m_valid_o && !m_ready_i);

   // =========================================================================
   // SEQUENCER: what is the next chunk?
   // =========================================================================
   typedef enum logic [1:0] {PH_THR, PH_WGT, PH_INP} phase_e;

   phase_e        phase_q;
   logic [15:0]   k_q;          // index inside the phase (PE or column)
   logic [15:0]   c_q, g_q, d_q;
   logic          bank_q;       // threshold bank of the current group

   logic [15:0]   C, G, D;
   assign C = cfg_chunks_i;
   assign G = cfg_groups_i;
   assign D = cfg_cols_i;

   // Operand registers
   logic [N-1:0]       x_q;
   logic [N-1:0]       w_q   [M];
   logic [ACC_W-1:0]   thr_q [2][M];

   // Threshold interlock: first steps in flight per bank
   logic [15:0]  inflight_q [2];
   logic         thr_block;
   assign thr_block = (phase_q == PH_THR) && (k_q == 0) && (inflight_q[!bank_q] != 0);

   logic take;
   assign ch_ready = en && !thr_block;
   assign take     = ch_valid && ch_ready;

   // Fire: one compute step for all M PEs, one cycle after its last operand
   logic          fire_q, f_first_q, f_last_q, f_final_q, f_bank_q;
   logic [AW-1:0] f_acc_q;

   // Decoded events of the chunk taken in this cycle
   logic trig, trig_first, trig_last;
   logic [AW-1:0] trig_acc;

   always_comb begin
      trig       = 1'b0;
      trig_first = (c_q == 0);
      trig_last  = (c_q == C - 1);
      trig_acc   = WS ? AW'(k_q) : '0;
      trig_final = 1'b0;
      if (take) begin
         if (!WS && phase_q == PH_WGT && k_q == M - 1) begin
            trig       = 1'b1;
            trig_final = trig_last && (g_q == G - 1) && (d_q == D - 1);
         end
         if (WS && phase_q == PH_INP) begin
            trig       = 1'b1;
            trig_final = trig_last && (g_q == G - 1) && (k_q == D - 1);
         end
      end
   end

   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         phase_q <= PH_THR;
         k_q     <= '0;
         c_q     <= '0;
         g_q     <= '0;
         d_q     <= '0;
         bank_q  <= 1'b0;
      end else if (take) begin
         unique case (phase_q)
           PH_THR: begin
              if (k_q == 0) bank_q <= !bank_q;          // new group: other bank
              if (k_q == M - 1) begin
                 k_q     <= '0;
                 phase_q <= WS ? PH_WGT : PH_INP;
              end else begin
                 k_q <= k_q + 1'b1;
              end
           end
           PH_INP: begin
              if (!WS) begin
                 phase_q <= PH_WGT;                      // OS: then M weights
                 k_q     <= '0;
              end else if (k_q != D - 1) begin
                 k_q <= k_q + 1'b1;                      // WS: next column
              end else begin
                 k_q <= '0;
                 if (c_q != C - 1) begin
                    c_q     <= c_q + 1'b1;
                    phase_q <= PH_WGT;
                 end else begin
                    c_q     <= '0;
                    phase_q <= PH_THR;
                    g_q     <= (g_q == G - 1) ? '0 : g_q + 1'b1;
                 end
              end
           end
           PH_WGT: begin
              if (k_q != M - 1) begin
                 k_q <= k_q + 1'b1;
              end else begin
                 k_q <= '0;
                 if (WS) begin
                    phase_q <= PH_INP;                   // WS: then D inputs
                 end else if (c_q != C - 1) begin
                    c_q     <= c_q + 1'b1;               // OS: next chunk
                    phase_q <= PH_INP;
                 end else begin
                    c_q     <= '0;                       // OS: next group
                    phase_q <= PH_THR;
                    if (g_q != G - 1) begin
                       g_q <= g_q + 1'b1;
                    end else begin
                       g_q <= '0;
                       d_q <= (d_q == D - 1) ? '0 : d_q + 1'b1;
                    end
                 end
              end
           end
           default: phase_q <= PH_THR;
         endcase
      end
   end

   // Operand registers
   always_ff @(posedge clk_i) begin
      if (take) begin
         if (phase_q == PH_INP) x_q <= ch_data;
         if (phase_q == PH_WGT) w_q[k_q[MW-1:0]] <= ch_data;
         // first threshold of a group goes to the other bank (bank_q toggles)
         if (phase_q == PH_THR) thr_q[(k_q == 0) ? !bank_q : bank_q][k_q[MW-1:0]] <= ch_data[ACC_W-1:0];
      end
   end

   // Fire register
   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         fire_q    <= 1'b0;
         f_first_q <= 1'b0;
         f_last_q  <= 1'b0;
         f_final_q <= 1'b0;
         f_bank_q  <= 1'b0;
         f_acc_q   <= '0;
      end else if (en) begin
         fire_q    <= trig;
         f_first_q <= trig_first;
         f_last_q  <= trig_last;
         f_final_q <= trig_final;
         f_bank_q  <= bank_q;
         f_acc_q   <= trig_acc;
      end
   end

   // =========================================================================
   // PE ARRAY: XNOR + popcount (pipelined)
   // =========================================================================
   logic [CW-1:0] popc [M];

   for (genvar i = 0; i < M; i++) begin : g_pe
      bnn_popcount #(.N(N), .PIPE(PC_PIPE)) i_popcount (
         .clk_i,
         .en_i    (en),
         .bits_i  (~(w_q[i] ^ x_q)),
         .count_o (popc[i])
      );
   end

   // Sideband pipeline, same latency as the popcount
   typedef struct packed {
      logic          valid;
      logic          first;
      logic          last;
      logic          final_step;
      logic          bank;
      logic [AW-1:0] acc;
   } side_t;

   side_t side_in, side_out;
   assign side_in = '{valid: fire_q, first: f_first_q, last: f_last_q,
                      final_step: f_final_q, bank: f_bank_q, acc: f_acc_q};

   if (PC_LAT == 0) begin : g_side_comb
      assign side_out = side_in;
   end else begin : g_side_pipe
      side_t side_q [PC_LAT];
      always_ff @(posedge clk_i or negedge rst_ni) begin
         if (!rst_ni) begin
            for (int s = 0; s < PC_LAT; s++) side_q[s] <= '0;
         end else if (en) begin
            side_q[0] <= side_in;
            for (int s = 1; s < PC_LAT; s++) side_q[s] <= side_q[s-1];
         end
      end
      assign side_out = side_q[PC_LAT-1];
   end

   // Interlock bookkeeping: count first steps between trigger and accumulate
   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         inflight_q[0] <= '0;
         inflight_q[1] <= '0;
      end else if (en) begin
         for (int b = 0; b < 2; b++) begin
            inflight_q[b] <= inflight_q[b]
                             + ((trig && trig_first && bank_q == b) ? 16'd1 : 16'd0)
                             - ((side_out.valid && side_out.first && side_out.bank == b) ? 16'd1 : 16'd0);
         end
      end
   end

   // =========================================================================
   // ACCUMULATE + BINARIZE
   // =========================================================================
   logic signed [ACC_W-1:0] acc_q  [NACC][M];
   logic signed [ACC_W-1:0] acc_new [M];
   logic [M-1:0]            out_bits;

   always_comb begin
      for (int i = 0; i < M; i++) begin
         acc_new[i]  = (side_out.first ? -$signed(thr_q[side_out.bank][i])
                                       : acc_q[side_out.acc][i])
                       + $signed({1'b0, popc[i]});
         out_bits[i] = (acc_new[i] > 0);
      end
   end

   always_ff @(posedge clk_i) begin
      if (en && side_out.valid) begin
         for (int i = 0; i < M; i++) acc_q[side_out.acc][i] <= acc_new[i];
      end
   end

   // =========================================================================
   // OUTPUT PACKER: M bits per step, 64-bit words, LSB first
   // =========================================================================
   logic [63:0]   pack_q;
   logic [SW-1:0] pcnt_q;
   logic [63:0]   pack_word;
   logic          push;

   assign pack_word = pack_q | (64'(out_bits) << (pcnt_q * M));
   assign push      = en && side_out.valid && side_out.last;

   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         pack_q    <= '0;
         pcnt_q    <= '0;
         m_data_o  <= '0;
         m_valid_o <= 1'b0;
         m_last_o  <= 1'b0;
         done_o    <= 1'b0;
      end else begin
         done_o <= 1'b0;
         if (m_valid_o && m_ready_i) begin
            m_valid_o <= 1'b0;
            m_last_o  <= 1'b0;
         end
         if (push) begin
            if (pcnt_q == SW'(STEPS - 1) || side_out.final_step) begin
               m_data_o  <= pack_word;
               m_valid_o <= 1'b1;
               m_last_o  <= side_out.final_step;
               pack_q    <= '0;
               pcnt_q    <= '0;
               done_o    <= side_out.final_step;
            end else begin
               pack_q <= pack_word;
               pcnt_q <= pcnt_q + 1'b1;
            end
         end
      end
   end

   // busy: from the first chunk of a job until its last output word
   logic busy_q;
   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni)     busy_q <= 1'b0;
      else if (take)   busy_q <= 1'b1;
      else if (done_o) busy_q <= 1'b0;
   end
   assign busy_o = busy_q;

`ifndef SYNTHESIS
   // =========================================================================
   // ASSERTIONS
   // =========================================================================
   // output stream: data stable while valid and not accepted
   a_out_stable: assert property (@(posedge clk_i) disable iff (!rst_ni)
      m_valid_o && !m_ready_i |=> m_valid_o && $stable(m_data_o) && $stable(m_last_o));
   // WS: the column index never exceeds the accumulators
   a_ws_cols: assert property (@(posedge clk_i) disable iff (!rst_ni)
      WS && take |-> D <= R);
   // configuration is non-zero while a job runs
   a_cfg: assert property (@(posedge clk_i) disable iff (!rst_ni)
      take |-> C != 0 && G != 0 && D != 0);
`endif

endmodule
