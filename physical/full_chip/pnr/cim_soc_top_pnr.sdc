# =============================================================================
# Signoff SDC for Full-Chip v2 OpenROAD PnR of cim_soc_top_pnr (28.0 ns / 35.71 MHz, Sky130A)
# =============================================================================
create_clock -name clk -period 28.0 [get_ports clk]
set_clock_uncertainty -setup 0.50 [get_clocks clk]
set_clock_uncertainty -hold  0.25 [get_clocks clk]

set_input_transition 0.25 [all_inputs]
set_load 0.05 [all_outputs]
set_input_delay  -max 4.00 -clock clk [all_inputs -no_clocks]
set_input_delay  -min 1.50 -clock clk [all_inputs -no_clocks]
set_output_delay -max 2.00 -clock clk [all_outputs]
set_output_delay -min 0.50 -clock clk [all_outputs]

set_max_fanout 26 [current_design]
set_max_transition 1.25 [current_design]

# Real 4x cim_bank_16x4 PRE generated clock (overlapped planes, 3 cycles = 84 ns each).
# ACT/W load @ 0 ns, PRE is high from 14 ns to 28 ns, Q/EOC are captured @ 84 ns, and
# PRE rises again @ 98 ns. That is edges {2 3 8} of the 28 ns clk.
# The rise clears Q/EOC asynchronously, 14 ns after their capture. OpenSTA skips clear arcs by
# default, so 04_sta_spef.tcl turns them on to check this one against the capturing edge.
set pre_root_in [get_pins -hier -quiet *u_pre_root_buf/A]
if {[llength $pre_root_in] > 0} {
    set pre_driver [get_pins -of_objects [get_nets -of_objects $pre_root_in] -filter "direction==output"]
    create_generated_clock -name PRE_CIM_CLK -source [get_ports clk] -edges {2 3 8} $pre_driver
    set_propagated_clock [get_clocks PRE_CIM_CLK]
    set_clock_uncertainty -setup 0.50 [get_clocks PRE_CIM_CLK]
    set_clock_uncertainty -hold  0.25 [get_clocks PRE_CIM_CLK]
    set_multicycle_path -setup 2 -end   -from [get_clocks PRE_CIM_CLK] -to [get_clocks clk]
    set_multicycle_path -hold  1 -end   -from [get_clocks PRE_CIM_CLK] -to [get_clocks clk]
    set_multicycle_path -hold  2 -start -from [get_clocks clk]         -to [get_clocks PRE_CIM_CLK]
}
