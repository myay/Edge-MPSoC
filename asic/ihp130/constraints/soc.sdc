# =============================================================================
# Timing constraints (SDC) for the Edge-MPSoC ASIC (IHP SG13G2)
#
# Based on the FPGA constraints (fpga/boards/test/constraints/constraints.xdc):
# same clocks, clock groups, case analysis, false paths and I/O budgets, so
# FPGA and ASIC timing can be compared. See there for detailed explanations.
#
# ASIC additions (no FPGA equivalent):
#   - clock uncertainty and clock transition (no clock tree before CTS)
#   - driving cell / input transition and load at the ports (block level or
#     with pads, see the end of this file)
#
# Units (from the IHP liberty files): time in ns, capacitance in pF
# =============================================================================

# -----------------------------------------------------------------------------
# Clocks
# -----------------------------------------------------------------------------

# System clock, 7 ns = 143 MHz (typical corner). The design closes at about
# 150 MHz typical; the target leaves a small margin. (Before the crossbar
# register stage the target was 10 ns = 100 MHz.)
create_clock -name sys_clk  -period 7.000 [get_ports clk_i]

# SPI clock from the external SPI master, 25 MHz (the FPGA test board uses
# 50 MHz). On the chip, the output pads alone need about 2.8 ns (typical) to
# 4.5 ns (slow corner) at 10 pF; at 50 MHz the half period (10 ns) is too
# short for the slow corner, 25 MHz gives 20 ns. SPI has no minimum clock:
# any master that runs at 25 MHz or slower works.
# The TX register uses the inverted clock: spi_sclk_i -> clk_inv_i (sg13g2_inv_2)
# -> clk_mux_i (sg13g2_mux2_2). STA follows the clock through both cells and
# knows from the inverter that these flops capture on the falling SPI edge.
create_clock -name spi_sclk -period 40.000 [get_ports spi_sclk_i]

# Before clock tree synthesis, clocks are ideal: they reach every flip-flop at
# the same time with a perfect edge. These two lines make that more realistic:
#   uncertainty: margin for jitter and the future clock skew (setup and hold)
#   transition:  slope of the clock edge at the flip-flops
# After CTS (stage cts), the real clock tree replaces these estimates.
set_clock_uncertainty 0.250 [all_clocks]
set_clock_transition  0.150 [all_clocks]

# -----------------------------------------------------------------------------
# Clock mux and test mode
# -----------------------------------------------------------------------------

# test_mode_i = 0 in normal operation: the clock mux selects the inverted SPI
# clock. Without this, STA would time both mux inputs.
set_case_analysis 0 [get_ports test_mode_i]
set_false_path -from [get_ports test_mode_i]

# -----------------------------------------------------------------------------
# Clock domain crossings
# -----------------------------------------------------------------------------

# sys_clk and spi_sclk are asynchronous; the crossings go through
# synchronizers / dual-clock FIFOs in the SPI slave.
set_clock_groups -asynchronous \
   -group [get_clocks sys_clk] \
   -group [get_clocks spi_sclk]

# -----------------------------------------------------------------------------
# Reset
# -----------------------------------------------------------------------------

# rst_ni is assumed to come from a reset synchronizer in sys_clk: the release
# is timed (recovery/removal) against sys_clk.
set_input_delay -clock sys_clk 2.000 [get_ports rst_ni]
set_false_path -from [get_ports rst_ni] -to [get_clocks spi_sclk]

# -----------------------------------------------------------------------------
# I/O
# -----------------------------------------------------------------------------

# Budgets for the outside world (same as the FPGA): max for setup, min for hold
set_input_delay  -clock spi_sclk -max 4.000 [get_ports {spi_cs_i spi_sdi*_i}]
set_input_delay  -clock spi_sclk -min 0.000 [get_ports {spi_cs_i spi_sdi*_i}]
set_output_delay -clock spi_sclk -max 4.000 [get_ports {spi_sdo*_o spi_mode_o*}]
set_output_delay -clock spi_sclk -min 0.000 [get_ports {spi_sdo*_o spi_mode_o*}]

# PicoRV32 trap flag: status output without timing requirement.
# The output delay only marks the port as constrained (check_setup);
# the false path then removes the timing check.
set_output_delay -clock sys_clk 0.000 [get_ports cpu_trap_o]
set_false_path -to [get_ports cpu_trap_o]

# Electrical environment of the ports
#   The same SDC is used for the core alone (soc: synthesis, pre-layout STA,
#   PADS=0) and for the whole chip (chip_top with pads, PADS=1). The ports
#   have the same names, but different things sit behind them:
#   - core alone: the ports are pins of a block. We assume that a pad (or
#     another block) drives the inputs like a medium-strength IHP buffer, and
#     that each output drives 50 fF (roughly the input of a pad).
#   - whole chip: the ports are the bond areas of the pads. Outside is the
#     board: input edges of about 1 ns from the other chips, and on every
#     output a load of package pin + board trace + receiver input. 10 pF is
#     a typical assumption (the IHP output pads are characterized for 2-40 pF
#     (30 mA, used here), 1-20 pF (16 mA) and 1-12 pF (4 mA)).
#   The pad library is only loaded for the whole chip, so its presence tells
#   which case applies.
if {[llength [get_lib_cells -quiet */sg13g2_IOPadIn]] > 0} {
   set_input_transition 1.0 [all_inputs]
   set_load 10.0 [all_outputs]
} else {
   # Clock ports are excluded: clocks are ideal until CTS.
   set_driving_cell -lib_cell sg13g2_buf_4 -pin X \
      [get_ports {rst_ni test_mode_i spi_cs_i spi_sdi*_i}]
   set_load 0.050 [all_outputs]
}
