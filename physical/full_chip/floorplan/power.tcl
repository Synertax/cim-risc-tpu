# Power of the heaviest load with the switching of the simulation (power_sim.sh). B = block name or "chip", VCD, IN = database (chip), TAG
# Fast corner, 1.95 V, as for the earlier chip. The timing models of the three blocks hold no power: each block is a run of its own
set ::env(CRN) ff_n40C_1v95; set ::env(RC) min
source /fp/scripts/common.tcl
set_thread_count 2
if {$::env(B) eq "chip"} {
    load_libs
    if {[string match *.odb $::env(IN)]} { read_db $O/$::env(IN) } else { load_lefs; foreach m {cim_bit_supply cim_bit_qcap} { read_lef /fp/cap/out/$m.lef }; read_verilog $O/$::env(IN); link_design cim_soc_top_pnr }
    create_clock -name clk -period 28 [get_ports clk]
    if {[info exists ::env(CTS)]} { set_propagated_clock [all_clocks] }
    if {[string match *.odb $::env(IN)]} { source /nv/physical/full_chip/pnr/pnr_rc_cal.tcl; apply_sky130_max_rc; estimate_parasitics -placement }
    read_vcd -scope tb_power_gls_v2/u_dut $::env(VCD)
} else {
    set b $::env(B); set u [dict get {cim_risc_core u_core tpu_dma_2d u_dma tpu_sfu u_sfu} $b]
    read_liberty $HD/lib/sky130_fd_sc_hd__$CRN.lib.gz
    read_lef $HD/techlef/sky130_fd_sc_hd__nom.tlef; read_lef $HD/lef/sky130_fd_sc_hd.lef
    read_verilog $RUN($b)/nl/$b.nl.v; link_design $b
    create_clock -name clk -period 28 [get_ports clk]; set_propagated_clock [all_clocks]
    read_spef [glob $RUN($b)/spef/max/*.spef]
    read_vcd -scope tb_power_gls_v2/u_dut/$u $::env(VCD)
}
report_activity_annotation
report_power -digits 4
puts POWER_DONE
exit
