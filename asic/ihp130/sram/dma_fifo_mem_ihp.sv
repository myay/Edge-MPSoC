// =============================================================================
// FIFO data memory for the DMA output FIFOs (ASIC flow, IHP SG13G2)
//
// Used by the ASIC copies of the DMA engines (asic/ihp130/dma/axi_dma_wr.sv
// and axi_dma_rd.sv) in place of the flip-flop array
//    reg [DATA_WIDTH-1:0] out_fifo_...[2**ADDR_WIDTH-1:0];
//
// Inside: DATA_WIDTH/32 IHP two-port SRAM macros RM_IHPSG13_2P_64x32_c2
// (64 words x 32 bit each) side by side. Port A only writes, port B only
// reads, both on the same clock. The macro has 64 words; the DMAs use
// ADDR_WIDTH = 6 (64 FIFO entries), so all rows are used (with ADDR_WIDTH = 5
// the upper half would stay unused).
//
// Behavior, same as the flip-flop array with registered read in the DMA:
//   - write: mem[waddr_i] <= wdata_i at the clock edge when we_i = 1
//   - read:  rdata_o <= mem[raddr_i] at the clock edge when re_i = 1,
//            rdata_o holds its value otherwise (the macro's output latch)
// The FIFO never reads the entry that it writes in the same cycle (a read
// needs "not empty", a write "not full"), so no read/write collision.
// Difference: after reset rdata_o is undefined until the first read (the
// RTL register starts at 0); the DMA only uses it together with valid.
// =============================================================================

module dma_fifo_mem_ihp #(
   parameter int unsigned DATA_WIDTH = 64,
   parameter int unsigned ADDR_WIDTH = 6
)(
   input  logic                  clk_i,

   input  logic                  we_i,
   input  logic [ADDR_WIDTH-1:0] waddr_i,
   input  logic [DATA_WIDTH-1:0] wdata_i,

   input  logic                  re_i,
   input  logic [ADDR_WIDTH-1:0] raddr_i,
   output logic [DATA_WIDTH-1:0] rdata_o
);

   localparam int unsigned MacroWidth = 32;
   localparam int unsigned MacroAbits = 6;          // 64 words
   localparam int unsigned NumMacros  = DATA_WIDTH / MacroWidth;

   // Only the sizes the macro can hold: stop elaboration otherwise
   if (DATA_WIDTH % MacroWidth != 0 || ADDR_WIDTH > MacroAbits) begin : gen_size_check
      $error("dma_fifo_mem_ihp: DATA_WIDTH must be a multiple of 32, ADDR_WIDTH <= 6");
   end

   // FIFO address -> macro address (upper rows unused)
   logic [MacroAbits-1:0] waddr_m, raddr_m;
   assign waddr_m = MacroAbits'(waddr_i);
   assign raddr_m = MacroAbits'(raddr_i);

   for (genvar i = 0; i < NumMacros; i++) begin : gen_macro
      RM_IHPSG13_2P_64x32_c2 i_sram_macro (
         // Port A: write only
         .A_CLK  (clk_i),
         .A_MEN  (we_i),
         .A_WEN  (we_i),
         .A_REN  (1'b0),
         .A_ADDR (waddr_m),
         .A_DIN  (wdata_i[i*MacroWidth +: MacroWidth]),
         .A_DLY  (1'b1),             // must be tied to 1 (IHP datasheet)
         .A_DOUT (),

         // Port B: read only
         .B_CLK  (clk_i),
         .B_MEN  (re_i),
         .B_WEN  (1'b0),
         .B_REN  (re_i),
         .B_ADDR (raddr_m),
         .B_DIN  ('0),
         .B_DLY  (1'b1),             // must be tied to 1 (IHP datasheet)
         .B_DOUT (rdata_o[i*MacroWidth +: MacroWidth])
      );
   end

endmodule
