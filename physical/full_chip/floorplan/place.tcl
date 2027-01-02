# Placement of a floor plan (IN), repair of the long wires and legal positions. Results: TAG_gpl, TAG_rep, TAG.odb
source /fp/scripts/common.tcl
set_thread_count $::env(THR)
load_libs; read_db $O/$::env(IN); source /fp/scripts/cons.tcl; source /nv/physical/full_chip/pnr/pnr_rc_cal.tcl; apply_sky130_max_rc
source /fp/scripts/dont_use.tcl
set_dont_touch [get_cells u_imc_pre*]; set_dont_touch [get_nets {imc_pre_b* imc_td_b*}]
set block [ord::get_db_block]; set D [$block getDbUnitsPerMicron]; set obs {}
if {![info exists ::env(FROM)]} {
# the area of the block's own supplies has no rows; tell the placer too, so that it does not count on it
set b [[$block findInst u_imc] getBBox]
create_blockage -region [list [expr 1.*[$b xMin]/$D-38] [expr 1.*[$b yMin]/$D-52] 2880 [expr 1.*[$b yMax]/$D+52]]
# No logic in the gaps between the memories: only their output registers and wires
foreach {a b} {u_dmem_b1 u_dmem_b0 u_dmem_b0 u_imem_b0 u_imem_b0 u_imem_b1} { set p [[$block findInst $a] getBBox]; set q [[$block findInst $b] getBBox]; create_blockage -region [list 40 [expr 1.*[$p yMax]/$D] [expr 1.*[$p xMax]/$D+8] [expr 1.*[$q yMin]/$D]] }
# No logic in the gaps beside and below the scratchpads either
set p [[$block findInst u_spad0] getBBox]; set q [[$block findInst u_spad1] getBBox]; set sf [[$block findInst u_sfu] getBBox]
create_blockage -region [list [expr 1.*[$sf xMax]/$D] 40 2880 [expr 1.*[$p yMax]/$D]]
# The strip left of the memories is for repair buffers only: cells there have no way out
set p [[$block findInst u_dmem_b1] getBBox]; create_blockage -region [list 40 [expr 1.*[$p yMin]/$D] [expr 1.*[$p xMin]/$D] 2760]
set_routing_layers -signal met1-met4 -clock met2-met4
foreach {l a} {met1 0.4 met2 0.25 met3 0.15 met4 0.15} { set_global_routing_layer_adjustment $l $a }
source /fp/scripts/capture.tcl
global_placement -density $::env(DENS) -pad_left 1 -pad_right 1 -routability_driven {*}$::env(OPT)
write_db $O/$::env(TAG)_gpl.odb
}
foreach b [$block getBlockages] { odb::dbBlockage_destroy $b }
estimate_parasitics -placement
puts "== after placement"; report_worst_slack -max; report_tns
repair_design -slew_margin 10 -cap_margin 20
puts "== after repair"; estimate_parasitics -placement; report_worst_slack -max; report_tns; report_design_area
write_db $O/$::env(TAG)_rep.odb
set_placement_padding -global -left 1 -right 1
set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
detailed_placement -use_diamond_legalizer -max_displacement {700 700}; if {[catch {check_placement -verbose} e]} { puts "ERROR placement: $e" }
write_db $O/$::env(TAG).odb
estimate_parasitics -placement
puts "== legal"; report_worst_slack -max; report_tns
report_checks -path_delay max -group_path_count 400 -unique_paths_to_endpoint -format end > $O/$::env(TAG)_ends.txt
report_checks -path_delay max -group_path_count 3 -fields {slew cap net} > $O/$::env(TAG)_paths.txt
report_check_types -max_slew -max_cap -max_fanout -violators > $O/$::env(TAG)_drv.txt
puts PLACE_DONE
exit
