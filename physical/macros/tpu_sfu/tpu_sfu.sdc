# =============================================================================
# Timing constraints for hardening tpu_sfu: LibreLane's generic ones, plus the
# real times at the pins. The generic rule gives every input and output 20 % of
# the period (5.6 ns), and that stays the minimum. The values below come from the
# timing of the synthesised chip top (no wires, 100 C / 1.60 V), plus 2 to 3 ns for
# the wires of the chip and -40 C. Read data comes from the output registers behind
# the SRAMs, so it is early in the cycle. Grants pass through the arbiters late.
# =============================================================================
source $::env(SCRIPTS_DIR)/base.sdc
foreach {port ns} {rd_a_data 7.5 rd_b_data 9 rd_gnt 21.5 wr_gnt 12 mmio_we 9 mmio_wdata 6} {
    set_input_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
foreach {port ns} {rd_a_addr 16 rd_a_re 14.5 rd_b_addr 10 rd_b_re 9.5 wr_addr 17 wr_we 13.5 wr_data 7} {
    set_output_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
