# From the global placement to a repaired chip with clock tree. All repairs use the routes of a trial route: with straight lines the tool
# puts buffers on top of blocks, and they end up in the narrow corridors beside them. IN = global placement, TAG
source /fp/scripts/common.tcl
set_thread_count $::env(THR)
load_libs; read_db $O/$::env(IN); source /fp/scripts/cons.tcl; source /nv/physical/full_chip/pnr/pnr_rc_cal.tcl; apply_sky130_max_rc
source /fp/scripts/dont_use.tcl; source /fp/scripts/gated.tcl
set block [ord::get_db_block]; set T $::env(TAG); set t0 [clock seconds]
foreach b [$block getBlockages] { odb::dbBlockage_destroy $b }
set_routing_layers -signal met1-met4 -clock met2-met4
foreach {l a} {met1 0.15 met2 0.04 met3 0 met4 0} { set_global_routing_layer_adjustment $l $a }
proc state {t} { puts [format "STATE %-22s setup %.2f  total %.1f  hold %.2f  slew %d cap %d fanout %d  %s s" $t [sta::worst_slack -max] [total_negative_slack -max] [sta::worst_slack -min] [sta::max_slew_violation_count] [sta::max_capacitance_violation_count] [sta::max_fanout_violation_count] [expr {[clock seconds]-$::t0}]] }
proc legal {} {
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement -use_diamond_legalizer -max_displacement {700 700}; if {[catch {check_placement -verbose} e]} { puts "ERROR placement: $e" } }
proc route {t} { global O T; global_route -use_cugr -allow_congestion -congestion_report_file $O/${T}_$t.cong -verbose; estimate_parasitics -global_routing; state "routed $t" }
# The address pins of the memories have a slew limit of 0.04 ns in their models, which no buffer can reach: leave those nets alone
proc repair {} { set n [get_nets -of_objects [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask*}]]; set_dont_touch $n; fresh
    set e [catch {repair_design -slew_margin 10 -cap_margin 20} m]; unset_dont_touch $n; if {$e} { puts "ERROR wire repair: $m" } }
proc attempt {n c} { if {[catch {uplevel #0 $c} e]} { puts "ERROR $n: $e" } }
# The repairs refuse to start (EST-0104) while nets are marked as outdated, and only an estimate from the placement clears the marks
proc fresh {} { estimate_parasitics -placement; estimate_parasitics -global_routing }
if {![info exists ::env(FROM)]} {
legal; route 1; repair; state "wires repaired"; legal; write_db $O/${T}_p.odb
# ---- clock tree
set g {}; foreach p [get_pins -of_objects [get_cells -hier *u_w_icg*] -filter "name == GCLK"] { lappend g [get_nets -of_objects $p] }
if {[llength $g]!=1024} { puts "ERROR: [llength $g] weight clock gates"; exit 1 }
unset_dont_touch [get_cells u_imc_pre*]; unset_dont_touch [get_nets imc_pre_b*]
set_cts_config -skip_nets $g
clock_tree_synthesis -root_buf sky130_fd_sc_hd__clkbuf_16 -buf_list {sky130_fd_sc_hd__clkbuf_8 sky130_fd_sc_hd__clkbuf_16} -sink_clustering_enable -sink_clustering_size 14 -sink_clustering_max_diameter 80 -delay_buffer_derate 0
set k 0; foreach i [$block getInsts] { if {![string match clkbuf_0_imc_* [$i getName]]} continue
    set d [[[$i findITerm A] getNet] getFirstOutput]; if {$d eq "NULL"} continue; set g [$d getInst]; if {[string match *clkbuf* [[$g getMaster] getName]]} continue
    lassign [$i getLocation] x y; $g setPlacementStatus PLACED; $g setLocation $x $y; incr k }
puts "PULSE GATES: $k moved to their first buffer"
set_dont_touch [get_cells u_imc_pre*]; set_dont_touch [get_nets imc_pre_b*]
set_propagated_clock [all_clocks]; estimate_parasitics -placement; gated_buffers; legal; write_db $O/${T}_c.odb
}
set_propagated_clock [all_clocks]
route 2; repair; state "wires repaired"
attempt "setup repair" {fresh; repair_timing -setup -setup_margin 0.80}; state "setup repaired"
attempt "hold repair" {fresh; repair_timing -hold -hold_margin 0.20 -max_buffer_percent 15}; state "hold repaired"
legal; write_db $O/${T}_r.odb
foreach n {3 4} { route $n; if {[sta::worst_slack -max]>=0.10 && [sta::worst_slack -min]>=0.05} break
    repair; attempt "setup repair" {fresh; repair_timing -setup -setup_margin 0.60}; if {[sta::worst_slack -min]<0.10} { attempt "hold repair" {fresh; repair_timing -hold -hold_margin 0.20 -max_buffer_percent 15} }; state "repaired $n"; legal; write_db $O/${T}_r.odb }
route end; write_db $O/$T.odb
report_design_area
report_checks -path_delay max -group_path_count 3000 -unique_paths_to_endpoint -format end > $O/${T}_ends.txt
report_checks -path_delay max -group_path_count 3 -fields {slew cap net fanout} > $O/${T}_paths.txt
report_checks -path_delay min -group_path_count 3000 -unique_paths_to_endpoint -format end > $O/${T}_hold.txt
report_check_types -max_slew -max_cap -max_fanout -violators > $O/${T}_drv.txt
write_verilog $O/$T.v; write_sdf -include_typ $O/$T.sdf
puts FLOW_DONE
exit
