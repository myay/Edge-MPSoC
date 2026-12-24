// =============================================================================
// Buffer memory of the BNN core for the ASIC flow (IHP SG13G2)
//
// Same module name, parameters and ports as modules/bnn_core/bnn_buf_mem.sv.
// The filelist (sources_asic.f) selects this file instead of the behavioral
// model, so the RTL stays unchanged.
//
// Inside: WIDTH/64 IHP single-port SRAM macros RM_IHPSG13_1P_256x64 side by
// side (256 words x 64 bit = 2 KB each, 784 x 119 um). Used for the input
// buffer of the WS core (XBUF) and the lanes of the OS weight buffer (WBUF).
// Read data one cycle after the request, held until the next read (as the
// behavioral model).
// =============================================================================

module bnn_buf_mem #(
   parameter int unsigned WIDTH = 64,
   parameter int unsigned DEPTH = 256,
   parameter int unsigned AW    = (DEPTH > 1) ? $clog2(DEPTH) : 1
) (
   input  logic             clk_i,
   input  logic             req_i,
   input  logic             we_i,
   input  logic [AW-1:0]    addr_i,
   input  logic [WIDTH-1:0] wdata_i,
   output logic [WIDTH-1:0] rdata_o
);

   if (WIDTH % 64 != 0 || DEPTH != 256) begin : gen_size_check
      $error("bnn_buf_mem (IHP): only WIDTH = k*64 and DEPTH = 256 supported");
   end

   for (genvar b = 0; b < WIDTH / 64; b++) begin : g_macro
      RM_IHPSG13_1P_256x64_c2_bm_bist i_sram_macro (
         .A_CLK       (clk_i),
         .A_MEN       (req_i),
         .A_WEN       (req_i &  we_i),
         .A_REN       (req_i & ~we_i),
         .A_ADDR      (addr_i),
         .A_DIN       (wdata_i[b*64 +: 64]),
         .A_BM        ({64{1'b1}}),
         .A_DLY       (1'b1),            // must be tied to 1 (IHP datasheet)
         .A_DOUT      (rdata_o[b*64 +: 64]),

         // Built-in self-test port: unused, tied off
         .A_BIST_CLK  (1'b0),
         .A_BIST_EN   (1'b0),
         .A_BIST_MEN  (1'b0),
         .A_BIST_WEN  (1'b0),
         .A_BIST_REN  (1'b0),
         .A_BIST_ADDR ('0),
         .A_BIST_DIN  ('0),
         .A_BIST_BM   ('0)
      );
   end

endmodule
