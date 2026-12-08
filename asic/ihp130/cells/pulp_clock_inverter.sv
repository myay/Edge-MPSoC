// =============================================================================
// Clock inverter for the ASIC flow (IHP SG13G2)
//
// Same module name and ports as modules/spi/deps/pulp_clock_inverter.sv.
// The filelist (sources_asic.f) selects this file instead.
//
// Why a fixed cell: the generic version (assign clk_o = ~clk_i) is ordinary
// logic, so synthesis may merge it with other gates (here: inverter + clock
// mux became one XNOR gate). In a clock path we want a known cell with a
// known name, so timing constraints and clock tree synthesis can refer to it.
// (* keep *) tells Yosys not to remove or change the instance.
// =============================================================================

module pulp_clock_inverter
(
    input  logic clk_i,
    output logic clk_o
);

   (* keep *)
   sg13g2_inv_2 i_clk_inv (
      .A (clk_i),
      .Y (clk_o)
   );

endmodule
