// =============================================================================
// chip_top: the Edge-MPSoC core (soc) with its I/O pad ring (IHP SG13G2)
//
// Structural netlist, written by hand (no synthesis needed): every top-level
// port of the chip gets one IHP I/O pad cell between the bond pad and the
// core. The port names are the same as in soc, so constraints/soc.sdc works
// for both.
//
//   input pads   sg13g2_IOPadIn:       pad (from outside) -> p2c (to core)
//   output pads  sg13g2_IOPadOut*mA:   c2p (from core)    -> pad (to outside)
//                30 mA for all outputs: the only output pad whose edges stay
//                below the 3.5 ns slew limit at 10 pF in the slow corner
//                (16 mA: 3.8 ns, 4 mA: far above). All three sizes have the
//                same footprint (80 x 180 um).
//
// Power pads (VDD/VSS for the core, IOVDD/IOVSS for the pad ring), corner
// cells and pad fillers have no signal pins: they are added in the floorplan
// stage (scripts/or_padring.tcl), not here.
// The power pins of the pads (vdd, vss, iovdd, iovss) are connected there
// too (global_connect).
// =============================================================================

module chip_top (
   clk_i,
   rst_ni,
   test_mode_i,
   spi_sclk_i,
   spi_cs_i,
   spi_sdi0_i,
   spi_sdi1_i,
   spi_sdi2_i,
   spi_sdi3_i,
   \spi_mode_o[0] ,
   \spi_mode_o[1] ,
   spi_sdo0_o,
   spi_sdo1_o,
   spi_sdo2_o,
   spi_sdo3_o,
   cpu_trap_o
);
   input  clk_i;
   input  rst_ni;
   input  test_mode_i;
   input  spi_sclk_i;
   input  spi_cs_i;
   input  spi_sdi0_i;
   input  spi_sdi1_i;
   input  spi_sdi2_i;
   input  spi_sdi3_i;
   output \spi_mode_o[0] ;
   output \spi_mode_o[1] ;
   output spi_sdo0_o;
   output spi_sdo1_o;
   output spi_sdo2_o;
   output spi_sdo3_o;
   output cpu_trap_o;

   // Core side of the pads
   wire clk_i_core;
   wire rst_ni_core;
   wire test_mode_i_core;
   wire spi_sclk_i_core;
   wire spi_cs_i_core;
   wire spi_sdi0_i_core;
   wire spi_sdi1_i_core;
   wire spi_sdi2_i_core;
   wire spi_sdi3_i_core;
   wire spi_mode_o_0_core;
   wire spi_mode_o_1_core;
   wire spi_sdo0_o_core;
   wire spi_sdo1_o_core;
   wire spi_sdo2_o_core;
   wire spi_sdo3_o_core;
   wire cpu_trap_o_core;

   // Input pads
   sg13g2_IOPadIn pad_clk_i (.pad(clk_i), .p2c(clk_i_core));
   sg13g2_IOPadIn pad_rst_ni (.pad(rst_ni), .p2c(rst_ni_core));
   sg13g2_IOPadIn pad_test_mode_i (.pad(test_mode_i), .p2c(test_mode_i_core));
   sg13g2_IOPadIn pad_spi_sclk_i (.pad(spi_sclk_i), .p2c(spi_sclk_i_core));
   sg13g2_IOPadIn pad_spi_cs_i (.pad(spi_cs_i), .p2c(spi_cs_i_core));
   sg13g2_IOPadIn pad_spi_sdi0_i (.pad(spi_sdi0_i), .p2c(spi_sdi0_i_core));
   sg13g2_IOPadIn pad_spi_sdi1_i (.pad(spi_sdi1_i), .p2c(spi_sdi1_i_core));
   sg13g2_IOPadIn pad_spi_sdi2_i (.pad(spi_sdi2_i), .p2c(spi_sdi2_i_core));
   sg13g2_IOPadIn pad_spi_sdi3_i (.pad(spi_sdi3_i), .p2c(spi_sdi3_i_core));

   // Output pads
   sg13g2_IOPadOut30mA pad_spi_mode_o_0 (.c2p(spi_mode_o_0_core), .pad(\spi_mode_o[0] ));
   sg13g2_IOPadOut30mA pad_spi_mode_o_1 (.c2p(spi_mode_o_1_core), .pad(\spi_mode_o[1] ));
   sg13g2_IOPadOut30mA pad_spi_sdo0_o (.c2p(spi_sdo0_o_core), .pad(spi_sdo0_o));
   sg13g2_IOPadOut30mA pad_spi_sdo1_o (.c2p(spi_sdo1_o_core), .pad(spi_sdo1_o));
   sg13g2_IOPadOut30mA pad_spi_sdo2_o (.c2p(spi_sdo2_o_core), .pad(spi_sdo2_o));
   sg13g2_IOPadOut30mA pad_spi_sdo3_o (.c2p(spi_sdo3_o_core), .pad(spi_sdo3_o));
   sg13g2_IOPadOut30mA pad_cpu_trap_o (.c2p(cpu_trap_o_core), .pad(cpu_trap_o));

   // The core
   soc i_soc (
      .clk_i(clk_i_core),
      .rst_ni(rst_ni_core),
      .test_mode_i(test_mode_i_core),
      .spi_sclk_i(spi_sclk_i_core),
      .spi_cs_i(spi_cs_i_core),
      .spi_sdi0_i(spi_sdi0_i_core),
      .spi_sdi1_i(spi_sdi1_i_core),
      .spi_sdi2_i(spi_sdi2_i_core),
      .spi_sdi3_i(spi_sdi3_i_core),
      .\spi_mode_o[0] (spi_mode_o_0_core),
      .\spi_mode_o[1] (spi_mode_o_1_core),
      .spi_sdo0_o(spi_sdo0_o_core),
      .spi_sdo1_o(spi_sdo1_o_core),
      .spi_sdo2_o(spi_sdo2_o_core),
      .spi_sdo3_o(spi_sdo3_o_core),
      .cpu_trap_o(cpu_trap_o_core)
   );

endmodule
