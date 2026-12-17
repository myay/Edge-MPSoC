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
//   BETA_MAX  OS only: input buffer, max. bits per neuron (C*N <= BETA_MAX)
//   PC_PIPE   popcount pipeline: register after every PC_PIPE levels (0: none)
//
// Interfaces
//   s_*  64-bit input stream (from the read DMA), cut into N-bit chunks
//   m_*  64-bit output stream (to the write DMA), output bits packed LSB first
//   cfg_chunks_i  C = beta/N chunks per neuron
//   cfg_groups_i  G = alpha/M neuron groups
//   cfg_cols_i    D = delta input columns (WS: D <= R)
//
// Input stream (chunks of N bits; thresholds: N/16 per chunk, 16 bits each,
// threshold j of a chunk in bits [16j+15:16j], TC = ceil(M*16/N) chunks)
//   OS: for d in D: X[d][0..C-1] (into the input buffer, C*N <= BETA_MAX);
//                   for g in G: T[g*M..] (TC chunks); for c in C: W[g*M+0..M-1][c]
//   WS: for g in G: T[g*M..] (TC chunks); for c in C: W[g*M+0..M-1][c], X[0..D-1][c]
//   The weight part is the same in both: per group TC threshold chunks, then
//   for c: for i: W[g*M+i][c]. Stored once in memory, the "weight block" is
//   read again for every column (OS); WS reads the inputs again per group.
// Output stream (M bits per output step, neuron g*M+i in bit i of the step)
//   OS: for d in D: for g in G: M bits      WS: for g in G: for d in D: M bits
//   The last word of a job is padded with zeros and carries m_last_o.
//
// Pipeline: chunk -> registers (X, W[M], T banks) -> fire -> XNOR + popcount
// (PC_PIPE stages) -> [WS: accumulator read] -> accumulate (+ threshold on
// the first chunk) -> pack.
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
   parameter int unsigned BETA_MAX = 1024,  // OS: input buffer, max. bits per neuron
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
   localparam int unsigned TPC    = N / ACC_W;                  // thresholds per chunk
   localparam int unsigned TC     = (M + TPC - 1) / TPC;        // threshold chunks per group
   localparam int unsigned XBC    = WS ? 1 : ((BETA_MAX + N - 1) / N); // OS input buffer chunks
   localparam int unsigned XW     = (XBC > 1) ? $clog2(XBC) : 1;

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
   logic [N-1:0]       x_q;                 // WS: current input chunk
   logic [N-1:0]       xbuf_q [XBC];        // OS: input column buffer
   logic [N-1:0]       w_q    [M];
   logic [ACC_W-1:0]   thr_q  [2][M];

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
   logic [XW-1:0] f_xc_q;                   // OS: chunk index in the input buffer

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

   // Order of the chunks (k_q counts inside a phase)
   //   OS: for d: INP x C (input buffer); for g: THR x TC; for c: WGT x M
   //   WS: for g: THR x TC; for c: WGT x M, INP x D
   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         phase_q <= WS ? PH_THR : PH_INP;
         k_q     <= '0;
         c_q     <= '0;
         g_q     <= '0;
         d_q     <= '0;
         bank_q  <= 1'b0;
      end else if (take) begin
         unique case (phase_q)
           PH_THR: begin
              if (k_q == 0) bank_q <= !bank_q;          // new group: other bank
              if (k_q == TC - 1) begin
                 k_q     <= '0;
                 c_q     <= '0;
                 phase_q <= PH_WGT;
              end else begin
                 k_q <= k_q + 1'b1;
              end
           end
           PH_INP: begin
              if (!WS) begin
                 if (k_q != C - 1) begin
                    k_q <= k_q + 1'b1;                   // OS: fill the buffer
                 end else begin
                    k_q     <= '0;
                    g_q     <= '0;
                    phase_q <= PH_THR;                   // then the groups
                 end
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
                    c_q <= c_q + 1'b1;                   // OS: next chunk
                 end else begin
                    c_q <= '0;
                    if (g_q != G - 1) begin
                       g_q     <= g_q + 1'b1;            // OS: next group
                       phase_q <= PH_THR;
                    end else begin
                       g_q     <= '0;                    // OS: next column
                       d_q     <= (d_q == D - 1) ? '0 : d_q + 1'b1;
                       phase_q <= PH_INP;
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
         if (phase_q == PH_INP && WS)  x_q <= ch_data;
         if (phase_q == PH_INP && !WS) xbuf_q[k_q[XW-1:0]] <= ch_data;
         if (phase_q == PH_WGT) w_q[k_q[MW-1:0]] <= ch_data;
         // TPC thresholds per chunk; the first chunk of a group goes to the
         // other bank (bank_q toggles with it)
         if (phase_q == PH_THR)
           for (int j = 0; j < TPC; j++)
             if (k_q * TPC + j < M)
               thr_q[(k_q == 0) ? !bank_q : bank_q][k_q * TPC + j] <= ch_data[j*ACC_W +: ACC_W];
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
         f_xc_q    <= '0;
      end else if (en) begin
         fire_q    <= trig;
         f_first_q <= trig_first;
         f_last_q  <= trig_last;
         f_final_q <= trig_final;
         f_bank_q  <= bank_q;
         f_acc_q   <= trig_acc;
         f_xc_q    <= c_q[XW-1:0];
      end
   end

   // =========================================================================
   // PE ARRAY: XNOR + popcount (pipelined)
   // =========================================================================
   logic [CW-1:0] popc [M];
   logic [N-1:0]  x_op;
   assign x_op = WS ? x_q : xbuf_q[f_xc_q];

   for (genvar i = 0; i < M; i++) begin : g_pe
      bnn_popcount #(.N(N), .PIPE(PC_PIPE)) i_popcount (
         .clk_i,
         .en_i    (en),
         .bits_i  (~(w_q[i] ^ x_op)),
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

   // =========================================================================
   // ACCUMULATOR READ STAGE (WS only)
   // WS has R accumulators per PE. Reading one of them (R:1 multiplexer),
   // adding, comparing and writing back in one cycle limits the clock, so WS
   // reads the accumulator one stage earlier into acc_rd_q. No forwarding is
   // needed: two steps on the same accumulator are at least two cycles apart
   // (at least one weight chunk and one input chunk lie between them, and a
   // stall holds the whole pipeline), see assertion a_acc_gap.
   // OS (one accumulator) has no extra stage.
   // =========================================================================
   localparam bit ACC_PIPE = WS;

   side_t                   side_acc;          // step in the accumulate stage
   logic [CW-1:0]           popc_acc [M];
   logic signed [ACC_W-1:0] acc_old  [M];      // accumulator value before this step
   logic signed [ACC_W-1:0] acc_q    [NACC][M];
   logic signed [ACC_W-1:0] acc_new  [M];
   logic [M-1:0]            out_bits;

   if (ACC_PIPE) begin : g_acc_pipe
      side_t                   side_q;
      logic [CW-1:0]           popc_q [M];
      logic signed [ACC_W-1:0] acc_rd_q [M];
      always_ff @(posedge clk_i or negedge rst_ni) begin
         if (!rst_ni)  side_q <= '0;
         else if (en)  side_q <= side_out;
      end
      always_ff @(posedge clk_i) begin
         if (en) begin
            for (int i = 0; i < M; i++) begin
               popc_q[i]   <= popc[i];
               acc_rd_q[i] <= acc_q[side_out.acc][i];
            end
         end
      end
`ifndef SYNTHESIS
      // the accumulator read in this cycle is not written in this cycle
      a_acc_gap: assert property (@(posedge clk_i) disable iff (!rst_ni)
         en && side_q.valid && side_out.valid |-> side_q.acc != side_out.acc);
`endif
      assign side_acc = side_q;
      assign popc_acc = popc_q;
      assign acc_old  = acc_rd_q;
   end else begin : g_acc_direct
      assign side_acc = side_out;
      assign popc_acc = popc;
      for (genvar i = 0; i < M; i++) begin : g_old
         assign acc_old[i] = acc_q[side_out.acc][i];
      end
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
                             - ((side_acc.valid && side_acc.first && side_acc.bank == b) ? 16'd1 : 16'd0);
         end
      end
   end

   // =========================================================================
   // ACCUMULATE + BINARIZE
   // =========================================================================
   always_comb begin
      for (int i = 0; i < M; i++) begin
         acc_new[i]  = (side_acc.first ? -$signed(thr_q[side_acc.bank][i]) : acc_old[i])
                       + $signed({1'b0, popc_acc[i]});
         out_bits[i] = (acc_new[i] > 0);
      end
   end

   always_ff @(posedge clk_i) begin
      if (en && side_acc.valid) begin
         for (int i = 0; i < M; i++) acc_q[side_acc.acc][i] <= acc_new[i];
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
   assign push      = en && side_acc.valid && side_acc.last;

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
            if (pcnt_q == SW'(STEPS - 1) || side_acc.final_step) begin
               m_data_o  <= pack_word;
               m_valid_o <= 1'b1;
               m_last_o  <= side_acc.final_step;
               pack_q    <= '0;
               pcnt_q    <= '0;
               done_o    <= side_acc.final_step;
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
   // OS: one input column fits into the input buffer
   a_os_beta: assert property (@(posedge clk_i) disable iff (!rst_ni)
      !WS && take |-> C <= XBC);
`endif

endmodule
