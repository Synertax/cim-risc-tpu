# =============================================================================
# Timing constraints for hardening tpu_dma_2d: LibreLane's generic ones, plus the
# real times at the pins. The generic rule gives every input and output 20 % of
# the period (5.6 ns), and that stays the minimum. The values below come from the
# timing of the synthesised chip top (no wires, 100 C / 1.60 V), plus 2 to 3 ns for
# the wires of the chip and -40 C. Read data comes from the output registers behind
# the SRAMs, so it is early in the cycle. Grants pass through the arbiters late.
# =============================================================================
source $::env(SCRIPTS_DIR)/base.sdc
foreach {port ns} {mem_rd_data 7 mem_rd_gnt 20 mem_wr_gnt 19 cim_dma_gnt 10 mmio_we 9 mmio_wdata 6} {
    set_input_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
foreach {port ns} {mem_rd_addr 15.5 mem_rd_re 14 mem_wr_addr 15 mem_wr_we 14.5 mem_wr_data 7 cim_dma_op 10 cim_dma_wdata 12} {
    set_output_delay -max $ns -clock [get_clocks clk] [get_ports ${port}*]
}
