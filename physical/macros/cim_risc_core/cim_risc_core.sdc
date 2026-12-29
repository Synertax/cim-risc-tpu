# =============================================================================
# Timing constraints for hardening cim_risc_core: LibreLane's generic ones, plus the
# real times at the pins. The generic rule gives every input and output 20 % of
# the period (5.6 ns), and that stays the minimum. The values below come from the
# timing of the synthesised chip top (no wires, 100 C / 1.60 V), plus 2 to 3 ns for
# the wires of the chip and -40 C. Read data comes from the output registers behind
# the SRAMs, so it is early in the cycle. Grants pass through the arbiters late.
# =============================================================================
source $::env(SCRIPTS_DIR)/base.sdc
foreach {port ns} {dmem_rdata 7 cim_rd_data 20 sfu_busy 9} {
    set_input_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
foreach {port ns} {dmem_addr 18 dmem_re 14 dmem_we 15.5 dmem_wmask 11.5 dmem_wdata 10 cim_cfg_out 10 cim_cmd_col 11 cim_cmd_op 12 cim_cmd_valid 15 cim_cmd_wdata 14 cim_cmd_rd_quant 6.5} {
    set_output_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
# The chip connects imem_addr[11:2] only (4 KB program memory, words). The other bits end at the edge of the macro:
# timing them let the repair work on wires without a receiver. Remove this if the program memory grows beyond 4 KB
# (one more address bit per doubling). The program counter inside keeps its timing.
set_false_path -to [get_ports {imem_addr[0] imem_addr[1]}]
for {set i 12} {$i < 32} {incr i} { set_false_path -to [get_ports "imem_addr\[$i\]"] }
