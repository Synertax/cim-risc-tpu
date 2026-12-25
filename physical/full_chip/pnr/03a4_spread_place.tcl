# =============================================================================
# Stage 3a4: Routability-Driven Post-CTS Density Spreading & Placement Timing Heal
#            Reads work_v3/03_grt_pre_spread.odb -> writes work_v3/03_grt_spread.odb
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set in_db  [expr {[info exists ::env(IN_DB)]  ? $::env(IN_DB)  : "$WORK/03_grt_pre_spread.odb"}]
set out_db [expr {[info exists ::env(OUT_DB)] ? $::env(OUT_DB) : "$WORK/03_grt_spread.odb"}]
puts "=== STAGE3A4 DENSITY SPREAD (IN_DB=$in_db OUT_DB=$out_db) ==="

set_thread_count 12

# 1. Load max_ss libraries (incl. tpu_sfu v10)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $in_db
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

foreach pat {*u_pre_root_buf* clkfix_*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} { set_dont_touch $c }
}

source $PNR/pnr_rc_cal.tcl
apply_sky130_max_rc
source $PNR/openram_derate.tcl
apply_openram_ss_derate

set db    [ord::get_db]
set tech  [$db getTech]
set block [[$db getChip] getBlock]
set dbu   [expr {double([$block getDbUnitsPerMicron])}]

proc check_bay_overlaps {} {
    set block [[[ord::get_db] getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set bay_ov 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} { incr bay_ov }
    }
    return $bay_ov
}

proc apply_clean_padding {} {
    set_placement_padding -global -left 1 -right 1
    set_placement_padding -masters {
        sky130_fd_sc_hd__buf_2 sky130_fd_sc_hd__mux2_1 sky130_fd_sc_hd__mux2_2
        sky130_fd_sc_hd__mux2i_1 sky130_fd_sc_hd__a32oi_1 sky130_fd_sc_hd__a22o_1
        sky130_fd_sc_hd__a221oi_1 sky130_fd_sc_hd__a221oi_2
    } -left 2 -right 2
    set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
}

proc find_gcell_idx {coords val} {
    set n [llength $coords]
    for {set i 0} {$i < $n - 2} {incr i} {
        if {$val < [lindex $coords [expr {$i + 1}]]} { return $i }
    }
    return [expr {$n - 2}]
}

proc tighten_detoured_openram_guides {} {
    set db [ord::get_db]
    set tech [$db getTech]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set grid [$block getGCellGrid]
    set gx_list [$grid getGridX]
    set gy_list [$grid getGridY]
    set l_met4 [$tech findLayer met4]
    set l_met3 [$tech findLayer met3]
    set l_met2 [$tech findLayer met2]
    set l_met1 [$tech findLayer met1]
    set l_li1  [$tech findLayer li1]

    set tightened 0
    foreach m {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1} {
        set minst [$block findInst $m]
        if {$minst eq "NULL"} { continue }
        for {set b 0} {$b < 32} {incr b} {
            set it [$minst findITerm "dout1\[$b\]"]
            set dbn [$it getNet]
            if {$dbn eq "NULL"} { continue }
            set loads {}
            foreach lit [$dbn getITerms] {
                if {[$lit isInputSignal]} { lappend loads $lit }
            }
            if {[llength $loads] != 1} { continue }
            set lit0 [lindex $loads 0]
            set pbb [$it getBBox]
            set lbb [$lit0 getBBox]
            set px [expr {int(round(([$pbb xMin] + [$pbb xMax]) / 2.0))}]
            set py [expr {int(round(([$pbb yMin] + [$pbb yMax]) / 2.0))}]
            set bx [expr {int(round(([$lbb xMin] + [$lbb xMax]) / 2.0))}]
            set by [expr {int(round(([$lbb yMin] + [$lbb yMax]) / 2.0))}]
            if {(abs($bx - $px) + abs($by - $py)) > (35.0 * $dbu)} { continue }

            set gx0 2000000000; set gx1 -2000000000
            foreach gd [$dbn getGuides] {
                set gb [$gd getBox]
                if {[$gb xMin] < $gx0} { set gx0 [$gb xMin] }
                if {[$gb xMax] > $gx1} { set gx1 [$gb xMax] }
            }
            if {($gx1 - $gx0) <= (30.0 * $dbu)} { continue }

            set pgx [find_gcell_idx $gx_list $px]
            set pgy [find_gcell_idx $gy_list $py]
            set bgx [find_gcell_idx $gx_list $bx]
            set bgy [find_gcell_idx $gy_list $by]
            set p0x [lindex $gx_list $pgx]; set p1x [lindex $gx_list [expr {$pgx + 1}]]
            set p0y [lindex $gy_list $pgy]; set p1y [lindex $gy_list [expr {$pgy + 1}]]
            set b0x [lindex $gx_list $bgx]; set b1x [lindex $gx_list [expr {$bgx + 1}]]
            set b0y [lindex $gy_list $bgy]; set b1y [lindex $gy_list [expr {$bgy + 1}]]
            set vy0 [expr {min($p0y, $b0y)}]
            set vy1 [expr {max($p1y, $b1y)}]

            $dbn clearGuides
            set r4 [odb::new_Rect $p0x $vy0 $p1x $vy1]
            set g4 [odb::dbGuide_create $dbn $l_met4 $l_met3 $r4 0]
            $g4 setIsConnectedToTerm 1
            odb::delete_Rect $r4

            if {$pgx != $bgx} {
                set hx0 [expr {min($p0x, $b0x)}]
                set hx1 [expr {max($p1x, $b1x)}]
                set rh [odb::new_Rect $hx0 $b0y $hx1 $b1y]
                odb::dbGuide_create $dbn $l_met3 $l_met3 $rh 0
                odb::delete_Rect $rh
            }
            foreach {lay vlay conn} [list $l_met3 $l_met2 0 $l_met2 $l_met1 0 $l_met1 $l_met1 0 $l_li1 $l_met1 1] {
                set rb [odb::new_Rect $b0x $b0y $b1x $b1y]
                set gb [odb::dbGuide_create $dbn $lay $vlay $rb 0]
                if {$conn} { $gb setIsConnectedToTerm 1 }
                odb::delete_Rect $rb
            }
            incr tightened
        }
    }
    puts "TIGHTENED_DETOURED_OPENRAM_GUIDES: $tightened"
    return $tightened
}

proc align_openram_dout1 {} {
    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]

    set row_info {}
    foreach r [$block getRows] {
        set rb [$r getBBox]
        lappend row_info [list [$rb yMin] [$rb xMin] [$rb xMax] [$r getOrient]]
    }
    set row_info [lsort -integer -index 0 $row_info]

    set row_fixed [dict create]
    foreach inst [$block getInsts] {
        set st [$inst getPlacementStatus]
        set mn [[$inst getMaster] getName]
        if {$st eq "FIRM" || $st eq "LOCKED" || [string match "*tap*" $mn]} {
            lassign [$inst getOrigin] ox oy
            set cw [[$inst getMaster] getWidth]
            dict lappend row_fixed $oy [list $ox [expr {$ox + $cw}]]
        }
    }

    set aligned_insts {}
    foreach m {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1} {
        set minst [$block findInst $m]
        if {$minst eq "NULL"} { continue }
        set my1 [[$minst getBBox] yMax]
        for {set b 0} {$b < 32} {incr b} {
            set it [$minst findITerm "dout1\[$b\]"]
            set net [$it getNet]
            set pbb [$it getBBox]
            set px_raw [expr {int(round(([$pbb xMin] + [$pbb xMax]) / 2.0))}]
            set want_y [expr {int(round($my1 + (11.5 + ($b % 2) * 2.72) * $dbu))}]
            set loads {}
            foreach lit [$net getITerms] {
                if {[$lit isInputSignal]} { lappend loads $lit }
            }
            if {[llength $loads] == 1} {
                set linst [[lindex $loads 0] getInst]
                set mname [[$linst getMaster] getName]
                if {[regexp {^sky130_fd_sc_hd__(?:clk)?buf_} $mname]} {
                    set cw [[$linst getMaster] getWidth]
                    set best_y -1; set best_o "R0"; set best_x $px_raw
                    foreach ri $row_info {
                        lassign $ri ry rx0 rx1 ro
                        if {$ry >= $want_y && $px_raw >= ($rx0 + 460) && $px_raw <= ($rx1 - $cw - 2000)} {
                            set x_base [expr {$rx0 + int(round(($px_raw - $rx0) / 460.0)) * 460}]
                            set fx_list [expr {[dict exists $row_fixed $ry] ? [dict get $row_fixed $ry] : {}}]
                            foreach s_off {0 1 -1 2 -2 3 -3 4 -4 5 -5 6 -6 7 -7 8 -8} {
                                set tx [expr {$x_base + $s_off * 460}]
                                if {$tx < ($rx0 + 460) || ($tx + $cw + 920) > $rx1} { continue }
                                set hit 0
                                foreach iv $fx_list {
                                    lassign $iv fx0 fx1
                                    if {($tx - 920) < $fx1 && ($tx + $cw + 920) > $fx0} { set hit 1; break }
                                }
                                if {!$hit} {
                                    set best_y $ry; set best_o $ro; set best_x $tx
                                    dict lappend row_fixed $ry [list $tx [expr {$tx + $cw}]]
                                    break
                                }
                            }
                            if {$best_y >= 0} { break }
                        }
                    }
                    if {$best_y >= 0} {
                        $linst setOrigin $best_x $best_y
                        $linst setOrient $best_o
                        $linst setPlacementStatus FIRM
                        lappend aligned_insts $linst
                    }
                }
            }
        }
    }
    puts "ALIGN_OPENRAM_DOUT1_BUFFERS: [llength $aligned_insts]"
    global_connect
    apply_clean_padding
    detailed_placement
    foreach li $aligned_insts { $li setPlacementStatus PLACED }
    detailed_placement
    check_placement -verbose
}

proc measure_grt_metrics {slew_limit} {
    estimate_parasitics -global_routing
    set wns [sta::worst_slack -max]
    set hld [sta::worst_slack -min]
    set cap [sta::max_capacitance_violation_count]
    set fan [sta::max_fanout_violation_count]
    set slew_v 0
    set worst_slew 0.0
    set worst_pin ""
    foreach pin [get_pins -hier *] {
        set sl [get_property $pin slew_max_rise]
        set sf [get_property $pin slew_max_fall]
        if {$sl eq "" || $sf eq ""} { continue }
        set sm [expr {max($sl, $sf)}]
        if {$sm > $worst_slew} { set worst_slew $sm; set worst_pin [get_full_name $pin] }
        if {$sm > $slew_limit} { incr slew_v }
    }
    return [list $wns $hld $slew_v $worst_slew $worst_pin $cap $fan]
}

proc get_protected_nets {} {
    set rams [get_cells {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1}]
    set oram_pins [get_pins -of_objects $rams -filter {name =~ addr* || name =~ wmask* || name =~ dout*}]
    return [get_nets -of_objects $oram_pins]
}

# 2. Pin clock anchors, near-pin OpenRAM dout* shield loads, and near-pin macro drv_* buffers FIRM
set firm_set [dict create]
foreach inst [$block getInsts] {
    set nm [$inst getName]
    if {[$inst getPlacementStatus] ne "PLACED"} { continue }
    if {$nm eq "u_quiet_icg.u_icg" || [string match "clkfix_*" $nm] || [string match "*u_pre_root_buf*" $nm] || $nm eq "drv_addr_fix_b0"} {
        dict set firm_set $nm $inst
    }
}

foreach m {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1} {
    set minst [$block findInst $m]
    if {$minst eq "NULL"} { continue }
    foreach it [$minst getITerms] {
        set mn [[$it getMTerm] getName]
        if {![string match "dout*" $mn]} { continue }
        set net [$it getNet]
        if {$net eq "NULL"} { continue }
        set pbb [$it getBBox]
        set px [expr {([$pbb xMin] + [$pbb xMax]) / 2.0}]
        set py [expr {([$pbb yMin] + [$pbb yMax]) / 2.0}]
        foreach lit [$net getITerms] {
            if {[$lit isInputSignal]} {
                set li [$lit getInst]
                if {[$li getPlacementStatus] eq "PLACED"} {
                    set lbb [$lit getBBox]
                    set lx [expr {([$lbb xMin] + [$lbb xMax]) / 2.0}]
                    set ly [expr {([$lbb yMin] + [$lbb yMax]) / 2.0}]
                    if {(abs($lx - $px) + abs($ly - $py)) <= (50.0 * $dbu)} {
                        dict set firm_set [$li getName] $li
                    }
                }
            }
        }
    }
}

foreach inst [$block getInsts] {
    if {[[$inst getMaster] getType] ne "BLOCK"} { continue }
    set iname [$inst getName]
    if {!($iname eq "u_core" || $iname eq "u_dma" || $iname eq "u_sfu" || [string match "*u_bank*" $iname])} {
        continue
    }
    foreach it [$inst getITerms] {
        if {![$it isOutputSignal]} { continue }
        set net [$it getNet]
        if {$net eq "NULL"} { continue }
        set pbb [$it getBBox]
        set px [expr {([$pbb xMin] + [$pbb xMax]) / 2.0}]
        set py [expr {([$pbb yMin] + [$pbb yMax]) / 2.0}]
        foreach lit [$net getITerms] {
            if {[$lit isInputSignal]} {
                set li [$lit getInst]
                set liname [$li getName]
                if {[$li getPlacementStatus] eq "PLACED" && [string match "drv_*" $liname]} {
                    set lbb [$lit getBBox]
                    set lx [expr {([$lbb xMin] + [$lbb xMax]) / 2.0}]
                    set ly [expr {([$lbb yMin] + [$lbb yMax]) / 2.0}]
                    if {(abs($lx - $px) + abs($ly - $py)) <= (40.0 * $dbu)} {
                        dict set firm_set $liname $li
                    }
                }
            }
        }
    }
}

dict for {nm inst} $firm_set { $inst setPlacementStatus FIRM }
puts "PINNED_FIRM_ANCHORS_AND_SHIELDS: [dict size $firm_set]"

# 3. Routability-driven post-CTS density spreading
catch {est::set_parasitics_src "placement"}
catch {grt::clear_route_guides}
set_routing_layers -signal met1-met4 -clock met2-met4
global_placement -skip_initial_place -density 0.65 -pad_left 2 -pad_right 2 \
    -init_density_penalty 0.05 \
    -routability_driven -routability_target_rc_metric 1.00 -routability_inflation_ratio_coef 2.5 \
    -routability_max_density 0.90

# Restore PLACED on temporarily-FIRM stdcells
dict for {nm inst} $firm_set { $inst setPlacementStatus PLACED }

global_connect
apply_clean_padding
detailed_placement
check_placement -verbose

# 4. Placement-stage DRV & timing heal (before GRT, immune to EST-0104)
puts "=== STAGE3A4 PLACEMENT-STAGE DRV & TIMING HEAL ==="
set oram_nets [get_protected_nets]
set clkfix_cells [get_cells -hier -quiet clkfix_*]
set_dont_touch $oram_nets
if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }

estimate_parasitics -placement
set_max_transition 1.15 [current_design]

repair_design -slew_margin 15 -cap_margin 25
repair_timing -setup -setup_margin 0.50 -skip_buffering
if {[sta::worst_slack -max] < 0.25} {
    repair_timing -setup -setup_margin 0.50
    repair_timing -setup -setup_margin 0.35 -skip_buffering
}
if {[sta::worst_slack -min] < 0.10} {
    repair_timing -hold -hold_margin 0.14 -max_buffer_percent 5
}

if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
unset_dont_touch $oram_nets
# Re-apply dont_touch on anchor patterns just in case
foreach pat {*u_pre_root_buf* clkfix_*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} { set_dont_touch $c }
}

# 5. Re-align 1-load OpenRAM dout1 shield buffers + clean DPL + GRT
align_openram_dout1
global_connect
apply_clean_padding
detailed_placement
check_placement -verbose

set_routing_layers -signal met1-met4 -clock met2-met4
set_macro_extension 0
set_global_routing_layer_adjustment met1 0.15
set_global_routing_layer_adjustment met2 0.04
set_global_routing_layer_adjustment met3 0.00
set_global_routing_layer_adjustment met4 0.00
catch {est::set_parasitics_src "placement"}
catch {grt::clear_route_guides}
global_route -congestion_iterations 80 -congestion_report_file $WORK/grt_congestion.rpt -verbose
tighten_detoured_openram_guides

# 6. Post-GRT audits & metrics
lassign [measure_grt_metrics 1.25] post_wns post_hld real_slew wslew wpin cap_v fan_v
set bay_ov [check_bay_overlaps]
set icg_cnt [llength [get_cells -quiet -filter {ref_name == sky130_fd_sc_hd__dlclkp_4}]]
set banned_dly 0
foreach inst [$block getInsts] {
    set mn [[$inst getMaster] getName]
    if {[string match "*dlygate*" $mn] || [string match "*dlymetal*" $mn] || [string match "*clkdlybuf*" $mn]} {
        incr banned_dly
    }
}

puts [format "STAGE3A4_POST_GRT_SS: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d bay_ov=%d dlclkp_4=%d banned_dly=%d" \
    $post_wns $post_hld $real_slew $wslew $wpin $cap_v $fan_v $bay_ov $icg_cnt $banned_dly]

# 50x50 bin util, sig_pins, and 5 macro-channel summaries
array set ba {}; array set bp {}
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    if {[$m getType] eq "BLOCK"} { continue }
    set mn [$m getName]
    if {[string match "*tap*" $mn] || [string match "*decap*" $mn] || [string match "*fill*" $mn]} { continue }
    set b [$inst getBBox]
    set cx0 [expr {[$b xMin]/$dbu}]; set cy0 [expr {[$b yMin]/$dbu}]
    set cx1 [expr {[$b xMax]/$dbu}]; set cy1 [expr {[$b yMax]/$dbu}]
    set bx [expr {int(($cx0+$cx1)/100.0)*50}]
    set by [expr {int(($cy0+$cy1)/100.0)*50}]
    set k "${bx},${by}"
    if {![info exists ba($k)]} { set ba($k) 0.0; set bp($k) 0 }
    set ba($k) [expr {$ba($k) + ($cx1-$cx0)*($cy1-$cy0)}]
    foreach it [$inst getITerms] {
        set net [$it getNet]
        if {$net ne "NULL"} {
            set st [$net getSigType]
            if {$st eq "SIGNAL" || $st eq "CLOCK"} { incr bp($k) }
        }
    }
}
set rows {}; set gt55 0; set gt60 0
foreach k [array names ba] {
    set u [expr {100.0 * $ba($k) / 2500.0}]
    if {$u > 55.0} { incr gt55 }
    if {$u > 60.0} { incr gt60 }
    lappend rows [list $u $k $bp($k)]
}
puts "STAGE3A4_BIN_DENSITY: bins>55%=$gt55  bins>60%=$gt60"
puts "TOP 12 UTIL BINS:"
foreach r [lrange [lsort -real -decreasing -index 0 $rows] 0 11] {
    puts [format "  bin (%-9s) util=%5.1f%%  sig_pins=%3d" [lindex $r 1] [lindex $r 0] [lindex $r 2]]
}
puts "TOP 12 SIG_PINS BINS:"
foreach r [lrange [lsort -integer -decreasing -index 2 $rows] 0 11] {
    puts [format "  bin (%-9s) sig_pins=%3d  util=%5.1f%%" [lindex $r 1] [lindex $r 2] [lindex $r 0]]
}

foreach region {{dma_spad1 1000 1200 78 400} {core_sfu 50 750 1435 1591} {imem_gap 1850 2540 1643 1801} {imem_top 1850 2540 2217 2318} {dmem_gap 1850 2540 495 653}} {
    lassign $region rname x0 x1 y0 y1
    set cnt 0; set area 0.0; set pins 0; set hld 0; set cim 0; set clk 0; set comb 0
    foreach inst [$block getInsts] {
        set m [$inst getMaster]
        if {[$m getType] eq "BLOCK"} { continue }
        set mn [$m getName]
        if {[string match "*tap*" $mn] || [string match "*decap*" $mn] || [string match "*fill*" $mn]} { continue }
        set b [$inst getBBox]
        set cx [expr {([$b xMin]+[$b xMax])/(2.0*$dbu)}]
        set cy [expr {([$b yMin]+[$b yMax])/(2.0*$dbu)}]
        if {$cx >= $x0 && $cx <= $x1 && $cy >= $y0 && $cy <= $y1} {
            incr cnt
            set area [expr {$area + ([$b xMax]-[$b xMin])*([$b yMax]-[$b yMin])/($dbu*$dbu)}]
            set n [$inst getName]
            if {[string match "hold*" $n]} { incr hld } \
            elseif {[string match "*u_cim_array*" $n]} { incr cim } \
            elseif {[string match "*clk*" $n] || [string match "delaybuf*" $n]} { incr clk } \
            else { incr comb }
            foreach it [$inst getITerms] {
                set net [$it getNet]
                if {$net ne "NULL"} {
                    set st [$net getSigType]
                    if {$st eq "SIGNAL" || $st eq "CLOCK"} { incr pins }
                }
            }
        }
    }
    set rarea [expr {double($x1-$x0)*($y1-$y0)}]
    puts [format "REGION %-10s area=%.0f um2  util=%5.1f%%  cells=%4d (comb=%d cim=%d hold=%d clk=%d)  pins/bin=%.0f" \
        $rname $rarea [expr {100.0*$area/$rarea}] $cnt $comb $cim $hld $clk [expr {$pins / ($rarea / 2500.0)}]]
}

if {$bay_ov > 0 || $icg_cnt != 1025 || $banned_dly > 0} {
    puts "ERROR: Stage 3a4 hard check failed (bay_ov=$bay_ov dlclkp_4=$icg_cnt banned_dly=$banned_dly)!"
    exit 1
}

write_db $out_db
puts "STAGE3A4_SPREAD_SAVED $out_db"
exit 0
