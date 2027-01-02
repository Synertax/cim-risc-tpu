# Last repairs at one corner (CRN, RC) after a fresh trial route. MODE = hold (fast corner) or setup (slow corner). IN, TAG, MARGIN
source /fp/scripts/common.tcl
set_thread_count $::env(THR)
load_libs; read_db $O/$::env(IN); source /fp/scripts/cons.tcl; source /nv/physical/full_chip/pnr/pnr_rc_cal.tcl; if {$RC eq "min"} { apply_sky130_min_rc } else { apply_sky130_max_rc }
source /fp/scripts/dont_use.tcl; source /fp/scripts/gated.tcl
set block [ord::get_db_block]; set T $::env(TAG); set t0 [clock seconds]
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
set_propagated_clock [all_clocks]; route 0
if {$::env(MODE) eq "hold"} { attempt "hold repair" {fresh; repair_timing -hold -hold_margin $::env(MARGIN) -max_buffer_percent 15} } else { repair; attempt "setup repair" {fresh; repair_timing -setup -setup_margin $::env(MARGIN)} }
state repaired; legal; write_db $O/$T.odb; write_verilog $O/$T.v; puts LAST_DONE
exit
