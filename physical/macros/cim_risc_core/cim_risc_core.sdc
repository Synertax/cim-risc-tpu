# =============================================================================
# Timing constraints for hardening cim_risc_core: LibreLane's generic ones, plus
# the real arrival time of memory data.
# The generic rule lets every input arrive 20 % into the period (5.6 ns). The SRAMs
# launch read data on the falling clock edge, so in the signed-off chip (v2) it
# reached the CPU 23.4 ns (DMEM) and 17.6 ns (IMEM) after the CPU's own clock edge,
# at max_ss with the OpenRAM derate of openram_derate.tcl.
# =============================================================================
source $::env(SCRIPTS_DIR)/base.sdc
set_input_delay -max 23.4 -clock [get_clocks clk] [get_ports dmem_rdata*]
set_input_delay -max 17.6 -clock [get_clocks clk] [get_ports imem_rdata*]
