// =============================================================================
// Clock multiplexer for the ASIC flow (IHP SG13G2)
//
// Same module name and ports as modules/spi/deps/pulp_clock_mux2.sv.
// The filelist (sources_asic.f) selects this file instead.
//
// Fixed IHP mux cell instead of generic logic, see pulp_clock_inverter.sv.
//   clk_sel_i = 0 -> clk0_i,  clk_sel_i = 1 -> clk1_i
// =============================================================================

module pulp_clock_mux2
(
    input  logic clk0_i,
    input  logic clk1_i,
    input  logic clk_sel_i,
    output logic clk_o
);

   (* keep *)
   sg13g2_mux2_2 i_clk_mux (
      .A0 (clk0_i),
      .A1 (clk1_i),
      .S  (clk_sel_i),
      .X  (clk_o)
   );

endmodule
