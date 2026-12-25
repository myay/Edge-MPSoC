// =============================================================================
// SRAM wrapper for the ASIC flow (IHP SG13G2)
//
// Same module name, parameters and ports as modules/sram_node/sram_behavioral.sv.
// The filelist (sources_asic.f) selects this file instead of the behavioral
// model, so the RTL stays unchanged.
//
// Inside: one IHP single-port SRAM macro, chosen by MemDepth:
//   1024 words x 64 bit =  8 KiB: RM_IHPSG13_1P_1024x64_c2_bm_bist
//   2048 words x 64 bit = 16 KiB: RM_IHPSG13_1P_2048x64_c2_bm_bist (soc.sv)
// The macro behaves like the behavioral model:
//   - read data appears one cycle after the request (registered output)
//   - A_DOUT only changes on a read and holds its value otherwise
// Not supported: InitFile (an ASIC SRAM cannot be preloaded; the firmware
// is loaded via SPI).
// =============================================================================

module sram_behavioral #(
   parameter int unsigned DataWidth = 64,
   parameter int unsigned MemDepth  = 1024,
   parameter int unsigned AddrWidth = $clog2(MemDepth),
   parameter              InitFile  = ""                  // ignored in the ASIC
)(
   input  logic                   clk_i,
   input  logic                   rst_ni,

   input  logic                   req_i,
   input  logic                   we_i,
   input  logic [AddrWidth-1:0]   addr_i,
   input  logic [DataWidth-1:0]   wdata_i,
   input  logic [DataWidth/8-1:0] be_i,

   output logic                   rvalid_o,
   output logic [DataWidth-1:0]   rdata_o
);

   // The macros below only exist in these sizes: stop elaboration otherwise
   if (DataWidth != 64 || (MemDepth != 1024 && MemDepth != 2048)) begin : gen_size_check
      $error("sram_behavioral (IHP): only DataWidth=64, MemDepth=1024 or 2048 supported");
   end

   // =========================================================================
   // CONTROL
   // =========================================================================

   // rvalid goes high 1 cycle after a request (same as the behavioral model)
   always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
         rvalid_o <= 1'b0;
      end else begin
         rvalid_o <= req_i;
      end
   end

   // Byte enables -> bit mask (the macro masks every single bit)
   logic [DataWidth-1:0] bit_mask;
   always_comb begin
      for (int i = 0; i < DataWidth/8; i++) begin
         bit_mask[8*i +: 8] = {8{be_i[i]}};
      end
   end

   // =========================================================================
   // IHP SRAM MACRO (1024 x 64 or 2048 x 64)
   // =========================================================================

   if (MemDepth == 2048) begin : gen_2048x64
      RM_IHPSG13_1P_2048x64_c2_bm_bist i_sram_macro (
         .A_CLK       (clk_i),
         .A_MEN       (req_i),           // memory enable: active for each access
         .A_WEN       (req_i &  we_i),   // write
         .A_REN       (req_i & ~we_i),   // read
         .A_ADDR      (addr_i),
         .A_DIN       (wdata_i),
         .A_BM        (bit_mask),
         .A_DLY       (1'b1),            // must be tied to 1 (IHP datasheet)
         .A_DOUT      (rdata_o),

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
   end else begin : gen_1024x64
      RM_IHPSG13_1P_1024x64_c2_bm_bist i_sram_macro (
         .A_CLK       (clk_i),
         .A_MEN       (req_i),           // memory enable: active for each access
         .A_WEN       (req_i &  we_i),   // write
         .A_REN       (req_i & ~we_i),   // read
         .A_ADDR      (addr_i),
         .A_DIN       (wdata_i),
         .A_BM        (bit_mask),
         .A_DLY       (1'b1),            // must be tied to 1 (IHP datasheet)
         .A_DOUT      (rdata_o),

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
