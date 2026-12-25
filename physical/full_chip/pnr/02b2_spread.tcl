# =============================================================================
# Stage 2b2: Spread the cells once more before routing
#   Clock tree and timing repair insert thousands of buffers right next to the pins they serve. Some 25 um squares
#   end up more than 80 % full, and the detailed router then cannot reach all pins there. Let the global placer move
#   all cells once more from where they are, then repair drive strengths and timing, and legalize.
#   Reads and updates work_v3/02_cts.odb. Stage 2c checks the result.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $WORK/02_cts.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

set_dont_use {
    sky130_fd_sc_hd__lpflow_*
    sky130_fd_sc_hd__probe_p_*
    sky130_fd_sc_hd__probec_p_*
    sky130_fd_sc_hd__clkdlybuf*
    sky130_fd_sc_hd__dlygate*
    sky130_fd_sc_hd__dlymetal*
    sky130_fd_sc_hd__*_0
    sky130_fd_sc_hd__buf_1
    sky130_fd_sc_hd__clkbuf_1
    sky130_fd_sc_hd__nor4_1   sky130_fd_sc_hd__nor4_2
    sky130_fd_sc_hd__nor4b_1  sky130_fd_sc_hd__nor4b_2
    sky130_fd_sc_hd__nor4bb_1 sky130_fd_sc_hd__nor4bb_2
    sky130_fd_sc_hd__nor3_1   sky130_fd_sc_hd__nor3b_1
    sky130_fd_sc_hd__o21ai_1  sky130_fd_sc_hd__o22ai_1  sky130_fd_sc_hd__a22oi_1
    sky130_fd_sc_hd__a21boi_1 sky130_fd_sc_hd__o2bb2ai_1
    sky130_fd_sc_hd__a211oi_1 sky130_fd_sc_hd__o211ai_1 sky130_fd_sc_hd__o2111ai_2
    sky130_fd_sc_hd__o31ai_1  sky130_fd_sc_hd__o311ai_1 sky130_fd_sc_hd__o41ai_1
    sky130_fd_sc_hd__a21oi_1  sky130_fd_sc_hd__a31oi_1  sky130_fd_sc_hd__o21bai_1 sky130_fd_sc_hd__a2bb2oi_1
    sky130_fd_sc_hd__a311oi_1 sky130_fd_sc_hd__o2111a_1
    sky130_fd_sc_hd__a2111oi_1 sky130_fd_sc_hd__a2111oi_2
    sky130_fd_sc_hd__o2111ai_1 sky130_fd_sc_hd__a41oi_1 sky130_fd_sc_hd__a41o_1
    sky130_fd_sc_hd__a2111o_1 sky130_fd_sc_hd__or4_1
    sky130_fd_sc_hd__nand4_1  sky130_fd_sc_hd__nand4b_1 sky130_fd_sc_hd__nand4bb_1
    sky130_fd_sc_hd__and4_1   sky130_fd_sc_hd__and4b_1  sky130_fd_sc_hd__and4bb_1
}
foreach pat {*u_pre_root_buf*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} { set_dont_touch $c }
}

source $PNR/pnr_rc_cal.tcl
apply_sky130_max_rc
source $PNR/openram_derate.tcl
apply_openram_ss_derate
estimate_parasitics -placement

set db [ord::get_db]
set block [[$db getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]

proc legalize {pad} {
    global_connect
    set_placement_padding -global -left $pad -right $pad
    set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
}

# Cells and pins in 25 um squares: how many squares are too full to route well
proc report_density {tag} {
    global block dbu
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
        set b [$inst getBBox]
        set k "[expr {([$b xMin] + [$b xMax]) / 50000}],[expr {([$b yMin] + [$b yMax]) / 50000}]"
        if {![info exists a($k)]} { set a($k) 0.0 }
        set a($k) [expr {$a($k) + ([$b xMax] - [$b xMin]) / $dbu * ([$b yMax] - [$b yMin]) / $dbu}]
    }
    foreach {n lim} {n60 0.6 n70 0.7 n80 0.8} { set $n 0; foreach k [array names a] { if {$a($k) > $lim * 625.0} { incr $n } } }
    puts "DENSITY($tag): 25 um squares over 60/70/80 % full: $n60 / $n70 / $n80"
}

proc report_state {tag} {
    estimate_parasitics -placement
    puts [format "SPREAD(%s): wns=%.4f ns hold_ss=%.4f ns cap_v=%d fan_v=%d" $tag [sta::worst_slack -max] [sta::worst_slack -min]         [sta::max_capacitance_violation_count] [sta::max_fanout_violation_count]]
}

# The database escapes brackets in names of flattened nets, the timer does not. findNet alone misses those nets.
proc find_net {name} {
    global block net_by_name
    set net [$block findNet $name]
    if {$net ne "NULL"} { return $net }
    if {![info exists net_by_name]} {
        foreach n [$block getNets] { set net_by_name([string map [list [format %c 92] {}] [$n getName]]) $n }
    }
    return [expr {[info exists net_by_name($name)] ? $net_by_name($name) : "NULL"}]
}

# Spreading can pull the loads of a clock net apart. Give each half of the loads of a slow clock net a clock buffer of its
# own, in the middle of that half. Returns the number of nets split.
set clk_split_idx 0
proc split_slow_clock_nets {limit} {
    global db block dbu clk_split_idx
    estimate_parasitics -placement
    sta::worst_slack -max
    set slow [dict create]
    foreach pin [get_pins -hier *] {
        set sr [get_property $pin slew_max_rise]
        set sf [get_property $pin slew_max_fall]
        if {$sr eq "" || $sf eq "" || max($sr, $sf) <= $limit} { continue }
        set net [get_nets -of_objects $pin]
        if {[llength $net] > 0} { dict set slow [get_full_name $net] 1 }
    }
    set master [$db findMaster sky130_fd_sc_hd__clkbuf_8]
    set done 0
    foreach nname [dict keys $slow] {
        set net [find_net $nname]
        if {$net eq "NULL" || [$net getSigType] ne "CLOCK" || [llength [$net getBTerms]] > 0} { continue }
        set loads {}; set locked 0
        foreach it [$net getITerms] {
            if {[[$it getInst] isDoNotTouch]} { set locked 1 }
            if {![$it isInputSignal]} { continue }
            set b [$it getBBox]
            lappend loads [list [expr {([$b xMin] + [$b xMax]) / 2}] [expr {([$b yMin] + [$b yMax]) / 2}] $it]
        }
        if {$locked || [llength $loads] < 2} { continue }
        set tb [$net getTermBBox]
        set axis [expr {([$tb xMax] - [$tb xMin]) >= ([$tb yMax] - [$tb yMin]) ? 0 : 1}]
        set loads [lsort -integer -index $axis $loads]
        set mid [expr {[llength $loads] / 2}]
        foreach half [list [lrange $loads 0 [expr {$mid - 1}]] [lrange $loads $mid end]] {
            set sx 0; set sy 0
            foreach p $half { incr sx [lindex $p 0]; incr sy [lindex $p 1] }
            incr clk_split_idx
            set buf [odb::dbInst_create $block $master "clkbuf_spread_${clk_split_idx}"]
            set out [odb::dbNet_create $block "clknet_spread_${clk_split_idx}"]
            $out setSigType CLOCK
            $buf setOrigin [expr {$sx / [llength $half]}] [expr {$sy / [llength $half]}]
            $buf setOrient R0
            $buf setPlacementStatus PLACED
            foreach p $half { [lindex $p 2] disconnect; [lindex $p 2] connect $out }
            [$buf findITerm A] connect $net
            [$buf findITerm X] connect $out
        }
        incr done
    }
    # repair_design refuses to start (EST-0104) while edited nets have no new estimate.
    if {$done > 0} { estimate_parasitics -placement }
    puts "SPLIT_SLOW_CLOCK_NETS: $done"
    return $done
}

report_density "before"
report_state "before"

# The clock gate of the quiet mode and the start of the precharge clock stay where they are.
set firm {}
foreach inst [$block getInsts] {
    set iname [$inst getName]
    if {[string match "*u_pre_gate" $iname] || [string match "*u_pre_root_buf" $iname] || [string match "u_quiet_icg*" $iname]} { lappend firm $inst }
}
foreach inst $firm { $inst setPlacementStatus FIRM }

source $PNR/density_limits.tcl
create_density_limits
global_placement -skip_initial_place -density [expr {[info exists ::env(SPREAD_DENSITY)] ? $::env(SPREAD_DENSITY) : 0.65}] -pad_left 2 -pad_right 2     -init_density_penalty 0.05     -routability_driven -routability_target_rc_metric 1.00 -routability_inflation_ratio_coef 2.5 -routability_max_density 0.90
remove_density_limits
foreach inst $firm { $inst setPlacementStatus PLACED }
legalize 2
report_density "spread"
report_state "spread"

# The wires have changed, so drive strengths and timing need another look.
set oram_nets [get_nets -of_objects [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask*}]]
for {set r 1} {$r <= 4} {incr r} {
    set n_split [split_slow_clock_nets 1.10]
    set_dont_touch $oram_nets
    repair_design -slew_margin 10 -cap_margin 20
    unset_dont_touch $oram_nets
    if {[sta::worst_slack -max] < 0.50} { repair_timing -setup -setup_margin 0.60 }
    if {[sta::worst_slack -min] < 0.15} { repair_timing -hold -hold_margin 0.20 -max_buffer_percent 15 }
    legalize 1
    report_state "repair $r"
    if {$n_split == 0 && [sta::worst_slack -max] >= 0.30 && [sta::worst_slack -min] >= 0.10 && [sta::max_capacitance_violation_count] == 0 && [sta::max_fanout_violation_count] == 0} { break }
}
report_density "after repair"

write_db $WORK/02_cts.odb
puts "PNR_STAGE2B2_SPREAD PASSED (updated $WORK/02_cts.odb)!"
exit
