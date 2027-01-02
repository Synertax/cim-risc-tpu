# Checks of a finished floor plan (IN) along one trial route at one corner (CRN, RC): timing, limits, rules of the in-memory block
source /fp/scripts/common.tcl
set_thread_count [expr {[info exists ::env(THR)] ? $::env(THR) : 4}]
load_libs; read_db $O/$::env(IN); source /fp/scripts/cons.tcl; source /nv/physical/full_chip/pnr/pnr_rc_cal.tcl
if {$RC eq "min"} { apply_sky130_min_rc } else { apply_sky130_max_rc }
set block [ord::get_db_block]; set D [$block getDbUnitsPerMicron]; set_propagated_clock [all_clocks]
set_routing_layers -signal met1-met4 -clock met2-met4
foreach {l a} {met1 0.15 met2 0.04 met3 0 met4 0} { set_global_routing_layer_adjustment $l $a }
global_route -use_cugr -allow_congestion; estimate_parasitics -global_routing
puts [format "RESULT %s %s setup %.2f total %.1f hold %.2f total %.1f slew %d cap %d fanout %d" $CRN $RC [sta::worst_slack -max] [total_negative_slack -max] [sta::worst_slack -min] [total_negative_slack -min] [sta::max_slew_violation_count] [sta::max_capacitance_violation_count] [sta::max_fanout_violation_count]]
if {$::env(PART) eq "timing"} {
foreach b {u_core u_sfu u_dma u_imc} { foreach m {max min} { foreach e [find_timing_paths -path_delay $m -to [get_pins $b/*] -group_path_count 1] { puts [format "INTO %s %s %.2f %s" $b $m [get_property $e slack] [get_full_name [get_property $e endpoint]]] }
    foreach e [find_timing_paths -path_delay $m -from [get_pins $b/*] -group_path_count 1] { puts [format "FROM %s %s %.2f %s" $b $m [get_property $e slack] [get_full_name [get_property $e endpoint]]] } } }
report_checks -path_delay max -group_path_count 2000 -unique_paths_to_endpoint -slack_max 0 -format end > $O/final_${CRN}_max.txt
report_checks -path_delay min -group_path_count 2000 -unique_paths_to_endpoint -slack_max 0 -format end > $O/final_${CRN}_min.txt
report_check_types -max_slew -max_cap -max_fanout -violators > $O/final_${CRN}_drv.txt
} else {
# ---- rules 1 to 3, from the routes of this trial
    set imc [$block findInst u_imc]
    set mq 0; set nq 0; foreach t [$imc getITerms] { set pn [[$t getMTerm] getName]; set n [$t getNet]; if {$n eq "NULL"} continue
        if {[regexp {^(Q|EOC)\[} $pn]} { sta::redirect_string_begin; report_net -digits 5 [$n getName]; set rn [sta::redirect_string_end]; regexp {Wire capacitance: ([\d.]+)(-([\d.]+))?} $rn m c1 x c2; set c [expr {$c2 ne "" ? $c2 : $c1}]; if {$c>.03} { incr nq }; if {$c>$mq} { set mq $c; set mqn $pn } } }
    puts [format "RULE3 wire load on Q and EOC: largest %.4f pF (%s), %d above 0.03" $mq $mqn $nq]
    set md 0; set far 0; foreach t [$imc getITerms] { set pn [[$t getMTerm] getName]; if {![regexp {^(TD|PRE)\[} $pn m k]} continue; set n [$t getNet]; set b [$t getBBox]; set best 1e9
        foreach u [$n getITerms] { set i [$u getInst]; set ms [[$i getMaster] getName]; if {($k eq "TD" && [string match *diode* $ms]) || ($k eq "PRE" && [string match *clkbuf* $ms])} { set q [$u getBBox]; set d [expr (abs([$q xMin]-[$b xMin])+abs([$q yMin]-[$b yMin]))/1./$D]; if {$d<$best} { set best $d } } }
        if {![info exists MX($k)] || $best>$MX($k)} { set MX($k) $best; set MN($k) $pn } }
    foreach k [array names MX] { puts [format "RULE12 %s: farthest diode or buffer %.1f um from its pin (%s)" $k $MX($k) $MN($k)] }

# ---- pulse gates: the register must not change before the gate is closed (rule 4 of cim_bit_macro)
set ng 0; set gd {}
# LE is closed by UPD as well (cim_bit_gap). That comes later than the clock and does not count here
set g [$block findNet u_imc_ctrl.le_open]; if {$g eq "NULL"} { puts "ERROR net le_open not found" } else { set_disable_timing [get_cells [[[$g getFirstOutput] getInst] getName]] }
foreach pat {imc_pre imc_wst imc_le* imc_tg0* imc_tg1*} { foreach n [$block getNets] { if {![string match $pat [$n getName]]} continue
    set d [$n getFirstOutput]; if {$d eq "NULL"} continue; set i [$d getInst]; set cp ""; set dp {}
    foreach t [$i getITerms] { if {![$t isInputSignal]} continue; set nn [[$t getNet] getName]; set pn [$i getName]/[[$t getMTerm] getName]
        if {[regexp {^(clk|clknet_|delaynet_|clk_)} $nn]} { set cp $pn } else { lappend dp $pn } }
    if {$cp eq ""} { puts "ERROR pulse gate [$n getName] ([$i getName]) has no clock pin"; continue }
    foreach p $dp { set_data_check -rise_from [get_pins $cp] -to [get_pins $p] -hold 0; set_multicycle_path -hold -end -1 -to [get_pins $p]; lappend gd $p }
    incr ng } }
puts "RULE4 $ng pulse gates, [llength $gd] data pins"
set w 1e9; set wp ""; foreach p $gd { foreach e [find_timing_paths -path_delay min -to [get_pins $p]] { set s [get_property $e slack]; if {$s<$w} { set w $s; set wp $p } } }; puts "RULE4 smallest margin $w at $wp"
if {$wp ne ""} { report_checks -path_delay min -to [get_pins $wp] -format full_clock_expanded }
}
puts FINAL_DONE
exit
