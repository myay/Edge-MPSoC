// Blackbox for ASIC synthesis: same name, parameters and ports as
// modules/sram_node/sram_behavioral.sv, but no contents.
// Stands in for a future SRAM macro (IHP SG13G2).
(* blackbox *)
module sram_behavioral #(
   parameter int unsigned DataWidth = 64,
   parameter int unsigned MemDepth  = 1024,
   parameter int unsigned AddrWidth = $clog2(MemDepth),
   parameter              InitFile  = ""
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
endmodule
