# =============================================================================
# Stage 3a3: Clock De-Inflation (CLKDEINF) + Dual-Corner Hold/Setup Closure
#            Invoked via PHASE in {ss_deinf, ff_hold, ss_close}
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set phase [expr {[info exists ::env(PHASE)] ? $::env(PHASE) : "ss_deinf"}]
if {$phase eq "ss_deinf"} {
    set default_in  "$WORK/03_grt_pre_purge.odb"
    set default_out "$WORK/03_grt_deinf_ss1.odb"
} elseif {$phase eq "ff_hold"} {
    set default_in  "$WORK/03_grt_deinf_ss1.odb"
    set default_out "$WORK/03_grt_deinf_ff.odb"
} elseif {$phase eq "ss_close"} {
    set default_in  "$WORK/03_grt_deinf_ff.odb"
    set default_out "$WORK/03_grt.odb"
} elseif {$phase eq "ss_polish"} {
    set default_in  "$WORK/03_grt_p3.odb"
    set default_out "$WORK/03_grt_p4.odb"
} elseif {$phase eq "ss_hold"} {
    set default_in  "$WORK/03_grt_p4.odb"
    set default_out "$WORK/03_grt.odb"
} else {
    puts "ERROR: Unknown PHASE=$phase (expected ss_deinf, ff_hold, ss_close, ss_polish, or ss_hold)"
    exit 1
}

set in_db  [expr {[info exists ::env(IN_DB)]  ? $::env(IN_DB)  : $default_in}]
set out_db [expr {[info exists ::env(OUT_DB)] ? $::env(OUT_DB) : $default_out}]
puts "=== STAGE3A3 PHASE=$phase (IN_DB=$in_db OUT_DB=$out_db) ==="

set_thread_count 12

# 1. Load libraries for requested corner + database
if {$phase eq "ff_hold"} {
    read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
    read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
    read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
    read_liberty $CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib
} else {
    read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
    read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
    read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
    read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib
}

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
source $PNR/openram_derate.tcl
if {$phase eq "ff_hold"} {
    apply_sky130_min_rc
    apply_openram_ff_derate
} else {
    apply_sky130_max_rc
    apply_openram_ss_derate
}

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

proc run_clean_dpl_grt {work_dir} {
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
    catch {estimate_parasitics -placement}
    catch {grt::clear_route_guides}
    global_route -congestion_iterations 80 -congestion_report_file $work_dir/grt_congestion.rpt -verbose
    tighten_detoured_openram_guides
}

proc get_protected_nets {} {
    set rams [get_cells {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1}]
    set oram_pins [get_pins -of_objects $rams -filter {name =~ addr* || name =~ wmask* || name =~ dout*}]
    return [get_nets -of_objects $oram_pins]
}

proc safe_repair_design {args} {
    set oram_nets [get_protected_nets]
    set clkfix_cells [get_cells -hier -quiet clkfix_*]
    set_dont_touch $oram_nets
    if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }
    set rc [catch {repair_design {*}$args} err]
    if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
    unset_dont_touch $oram_nets
    if {$rc != 0} {
        puts "ERROR: safe_repair_design failed: $err"
        exit 1
    }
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

proc clamp_legal_xy {px_in py_in minx maxx miny maxy dbu} {
    set px [expr {int(round($px_in))}]
    set py [expr {int(round($py_in))}]
    if {$px < $minx} { set px [expr {int(round($minx))}] }
    if {$px > $maxx} { set px [expr {int(round($maxx))}] }
    if {$py < $miny} { set py [expr {int(round($miny))}] }
    if {$py > $maxy} { set py [expr {int(round($maxy))}] }
    set bay_x0 [expr {int(round(238.0 * $dbu))}]
    set bay_x1 [expr {int(round(2362.0 * $dbu))}]
    set bay_y0 [expr {int(round(2315.0 * $dbu))}]
    if {$px > $bay_x0 && $px < $bay_x1 && $py > $bay_y0} {
        set py [expr {int(round(2313.12 * $dbu))}]
    }
    set block [ord::get_db_block]
    set best_x $px
    set best_y $py
    set best_dist 1.0e18
    set iminx [expr {int(round($minx))}]
    set imaxx [expr {int(round($maxx))}]
    set iminy [expr {int(round($miny))}]
    set imaxy [expr {int(round($maxy))}]
    foreach r [$block getRows] {
        set bb [$r getBBox]
        set rx0 [$bb xMin]; set rx1 [$bb xMax]; set ry0 [$bb yMin]
        if {$ry0 < $iminy || $ry0 > $imaxy} { continue }
        set sub_segs {}
        if {$ry0 > $bay_y0} {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {min($rx1 - 6000, $bay_x0 - 6000)}]]
            lappend sub_segs [list [expr {max($rx0 + 920, $bay_x1 + 920)}] [expr {$rx1 - 6000}]]
        } else {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {$rx1 - 6000}]]
        }
        foreach seg $sub_segs {
            set sx0 [lindex $seg 0]; set sx1 [lindex $seg 1]
            if {$sx0 < $iminx} { set sx0 $iminx }
            if {$sx1 > $imaxx} { set sx1 $imaxx }
            if {$sx1 < $sx0} { continue }
            set cx $px
            if {$cx < $sx0} { set cx $sx0 }
            if {$cx > $sx1} { set cx $sx1 }
            set dist [expr {abs($cx - $px) + abs($ry0 - $py)}]
            if {$dist < $best_dist} {
                set best_dist $dist; set best_x $cx; set best_y $ry0
            }
        }
    }
    return [list $best_x $best_y]
}

proc macro_shield_xy {drv_inst dx dy dbu minx maxx miny maxy} {
    set mbb [$drv_inst getBBox]
    set off [expr {15.0 * $dbu}]
    set mx0 [$mbb xMin]; set my0 [$mbb yMin]
    set mx1 [$mbb xMax]; set my1 [$mbb yMax]
    set idx [expr {int(round($dx))}]
    set idy [expr {int(round($dy))}]
    set bay_x0 [expr {238.0 * $dbu}]; set bay_x1 [expr {2362.0 * $dbu}]; set bay_y0 [expr {2315.0 * $dbu}]
    set cands [list \
        [list [expr {abs($dy - $my1)}] $idx [expr {int(round($my1 + $off))}]] \
        [list [expr {abs($dy - $my0)}] $idx [expr {int(round($my0 - $off))}]] \
        [list [expr {abs($dx - $mx1)}] [expr {int(round($mx1 + $off))}] $idy] \
        [list [expr {abs($dx - $mx0)}] [expr {int(round($mx0 - $off))}] $idy]]
    foreach cand [lsort -real -index 0 $cands] {
        set cx [lindex $cand 1]; set cy [lindex $cand 2]
        if {$cx >= $minx && $cx <= $maxx && $cy >= $miny && $cy <= $maxy} {
            if {!($cx > $bay_x0 && $cx < $bay_x1 && $cy > $bay_y0)} {
                return [clamp_legal_xy $cx $cy $minx $maxx $miny $maxy $dbu]
            }
        }
    }
    return [clamp_legal_xy [expr {int(round($dx))}] [expr {int(round($my1 + $off))}] $minx $maxx $miny $maxy $dbu]
}

proc polish_drv {tag} {
    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set buf4_master     [$db findMaster sky130_fd_sc_hd__buf_4]
    set buf6_master     [$db findMaster sky130_fd_sc_hd__buf_6]
    set buf16_master    [$db findMaster sky130_fd_sc_hd__buf_16]
    set clkbuf16_master [$db findMaster sky130_fd_sc_hd__clkbuf_16]
    set minx [expr {int(round(46.0 * $dbu))}]
    set maxx [expr {int(round(2554.0 * $dbu))}]
    set miny [expr {int(round(46.0 * $dbu))}]
    set maxy [expr {int(round(2554.0 * $dbu))}]

    estimate_parasitics -global_routing
    set fix_nets {}
    set fixed_set [dict create]
    report_check_types -max_capacitance -violators > /tmp/cap_viol_${tag}.rpt
    set fp [open /tmp/cap_viol_${tag}.rpt r]
    while {[gets $fp line] >= 0} {
        if {[regexp {^\s*(\S+)\s+[0-9.]+\s+[0-9.]+\s+-[0-9.]+\s+\(VIOLATED\)} $line -> pname]} {
            set p [get_pins -quiet $pname]
            if {[llength $p] > 0} {
                set net [get_nets -of_objects $p]
                if {[llength $net] > 0} {
                    set nname [get_full_name $net]
                    if {![dict exists $fixed_set $nname]} {
                        dict set fixed_set $nname "cap"
                        lappend fix_nets $nname
                    }
                }
            }
        }
    }
    close $fp
    file delete -force /tmp/cap_viol_${tag}.rpt
    foreach pin [get_pins -hier *] {
        set sl [get_property $pin slew_max_rise]
        set sf [get_property $pin slew_max_fall]
        if {$sl eq "" || $sf eq ""} { continue }
        set sm [expr {max($sl, $sf)}]
        if {$sm > 1.15} {
            set net [get_nets -of_objects $pin]
            if {[llength $net] > 0} {
                set nname [get_full_name $net]
                if {![dict exists $fixed_set $nname]} {
                    dict set fixed_set $nname [format "slew=%.2f" $sm]
                    lappend fix_nets $nname
                }
            }
        }
    }
    if {[llength $fix_nets] == 0} {
        puts "POLISH_DRV($tag): targets=0 changed=0"
        return 0
    }

    set changed 0
    set bidx 0
    foreach nname $fix_nets {
        set db_net [$block findNet $nname]
        if {$db_net eq "NULL" || [llength [$db_net getBTerms]] > 0} { continue }
        set drv_iterm "NULL"
        set load_iterms {}
        foreach it [$db_net getITerms] {
            if {[$it isOutputSignal]} { set drv_iterm $it } elseif {[$it isInputSignal]} { lappend load_iterms $it }
        }
        if {$drv_iterm eq "NULL" || [llength $load_iterms] == 0} { continue }
        set drv_inst [$drv_iterm getInst]
        set drv_name [$drv_inst getName]
        if {[string match "*u_pre_root_buf*" $drv_name] || [string match "clkfix_*" $drv_name]} { continue }
        set drv_master [$drv_inst getMaster]
        set drv_mname  [$drv_master getName]
        set is_macro   [expr {[$drv_master getType] eq "BLOCK"}]

        if {!$is_macro} {
            if {[regexp {^(sky130_fd_sc_hd__(?:clk)?buf)_([2468])$} $drv_mname -> base s]} {
                set nxt [expr {$s < 8 ? "${base}_8" : "${base}_16"}]
                if {[$db findMaster $nxt] ne "NULL"} {
                    replace_cell $drv_name $nxt
                    incr changed; continue
                }
            } elseif {[regexp {^(sky130_fd_sc_hd__[a-z0-9]+)_([12])$} $drv_mname -> base s]} {
                if {[$db findMaster "${base}_4"] ne "NULL"} {
                    replace_cell $drv_name "${base}_4"
                    incr changed; continue
                } elseif {[$db findMaster "${base}_2"] ne "NULL" && $s == 1} {
                    replace_cell $drv_name "${base}_2"
                    incr changed; continue
                }
            }
        }

        set dbb [$drv_iterm getBBox]
        set dx [expr {([$dbb xMin] + [$dbb xMax]) / 2.0}]
        set dy [expr {([$dbb yMin] + [$dbb yMax]) / 2.0}]

        if {$is_macro} {
            if {[llength $load_iterms] == 1} {
                set lit0 [lindex $load_iterms 0]
                set lbb0 [$lit0 getBBox]
                set lcx0 [expr {([$lbb0 xMin] + [$lbb0 xMax]) / 2.0}]
                set lcy0 [expr {([$lbb0 yMin] + [$lbb0 yMax]) / 2.0}]
                if {(abs($lcx0 - $dx) + abs($lcy0 - $dy)) <= (30.0 * $dbu)} {
                    set linst0 [$lit0 getInst]
                    set lm0 [[$linst0 getMaster] getName]
                    if {[regexp {^sky130_fd_sc_hd__(?:clk)?buf_([1246])$} $lm0]} {
                        replace_cell [$linst0 getName] sky130_fd_sc_hd__buf_8
                        incr changed
                    }
                    continue
                }
            }
            set sh_master [expr {[string match "sky130_sram_*" $drv_mname] ? $buf4_master : $buf6_master}]
            set xy [macro_shield_xy $drv_inst $dx $dy $dbu $minx $maxx $miny $maxy]
            set px [lindex $xy 0]; set py [lindex $xy 1]
            set target_loads $load_iterms
        } else {
            set is_clk_branch [expr {[$db_net getSigType] eq "CLOCK"}]
            foreach lit $load_iterms {
                set ln [[$lit getInst] getName]
                if {[string match "*clkbuf*" $ln] || [string match "clkfix_*" $ln] || [string match "delaybuf_*" $ln]} {
                    set is_clk_branch 1; break
                }
            }
            if {$is_clk_branch && $drv_mname eq "sky130_fd_sc_hd__buf_16"} {
                replace_cell $drv_name sky130_fd_sc_hd__clkbuf_16
            }
            set sh_master [expr {$is_clk_branch ? $clkbuf16_master : $buf16_master}]
            set far_loads {}
            foreach lit $load_iterms {
                set lbb [$lit getBBox]
                set lcx [expr {([$lbb xMin] + [$lbb xMax]) / 2.0}]
                set lcy [expr {([$lbb yMin] + [$lbb yMax]) / 2.0}]
                if {(abs($lcx - $dx) + abs($lcy - $dy)) > (400.0 * $dbu)} {
                    lappend far_loads $lit
                }
            }
            set target_loads [expr {[llength $far_loads] > 0 ? $far_loads : $load_iterms}]
            set sx 0.0; set sy 0.0
            foreach lit $target_loads {
                set lbb [$lit getBBox]
                set sx [expr {$sx + ([$lbb xMin] + [$lbb xMax]) / 2.0}]
                set sy [expr {$sy + ([$lbb yMin] + [$lbb yMax]) / 2.0}]
            }
            set lx [expr {$sx / [llength $target_loads]}]
            set ly [expr {$sy / [llength $target_loads]}]
            set xy [clamp_legal_xy [expr {int(round(($dx + $lx) / 2.0))}] [expr {int(round(($dy + $ly) / 2.0))}] $minx $maxx $miny $maxy $dbu]
            set px [lindex $xy 0]; set py [lindex $xy 1]
        }

        incr bidx
        while {[$block findInst "drv_${tag}_b${bidx}"] ne "NULL" || [$block findNet "drv_${tag}_n${bidx}"] ne "NULL"} {
            incr bidx
        }
        set bname "drv_${tag}_b${bidx}"
        set nnet [odb::dbNet_create $block "drv_${tag}_n${bidx}"]
        set binst [odb::dbInst_create $block $sh_master $bname]
        $binst setOrigin [expr {int(round($px))}] [expr {int(round($py))}]
        $binst setOrient R0
        $binst setPlacementStatus PLACED
        foreach lit $target_loads { $lit disconnect; $lit connect $nnet }
        [$binst findITerm A] connect $db_net
        [$binst findITerm X] connect $nnet
        incr changed
    }
    puts "POLISH_DRV($tag): targets=[llength $fix_nets] changed=$changed"
    if {$changed > 0} {
        global_connect
        apply_clean_padding
        detailed_placement
        check_placement -verbose
    }
    return $changed
}

proc report_clock_summary {tag} {
    puts "=== CLOCK ARRIVALS ($tag) ==="
    foreach p {
        u_quiet_icg.u_icg/CLK
        u_quiet_icg.u_icg/GCLK
        u_dma/clk
        u_core/clk
        u_sfu/clk
        u_imem_b0/clk0
        u_dmem_b0/clk0
        u_spad0/clk0
        ffrep_1_c2/CLK
        _084494_/CLK
    } {
        set po [get_pins -quiet $p]
        if {[llength $po] > 0} {
            set p0 [lindex $po 0]
            puts [format "  %-28s arr=%.4f ns  slew=%.4f ns" $p [get_property $p0 arrival_max_rise] [get_property $p0 slew_max_rise]]
        }
    }
    set icg_cnt [llength [get_cells -quiet -filter {ref_name == sky130_fd_sc_hd__dlclkp_4}]]
    puts "  dlclkp_4 count = $icg_cnt"
    if {$icg_cnt != 1025} {
        puts "ERROR: Expected 1025 dlclkp_4 cells, found $icg_cnt!"
        exit 1
    }
}

# =============================================================================
# PHASE: ss_deinf
# =============================================================================
if {$phase eq "ss_deinf"} {
    set clkbuf16 [$db findMaster "sky130_fd_sc_hd__clkbuf_16"]
    if {$clkbuf16 eq "NULL"} {
        puts "ERROR: sky130_fd_sc_hd__clkbuf_16 master not found!"
        exit 1
    }

    # --- A. Rewire u_quiet_icg.u_icg/CLK from PORT:clk via clkfix_icg_root ---
    puts "=== STEP A: REWIRING u_quiet_icg.u_icg/CLK VIA clkfix_icg_root ==="
    if {[$block findInst "clkfix_icg_root"] ne "NULL"} {
        puts "ERROR: clkfix_icg_root already exists in $in_db!"
        exit 1
    }
    set icg [$block findInst "u_quiet_icg.u_icg"]
    set clk_net [$block findNet "clk"]
    if {$icg eq "NULL" || $clk_net eq "NULL"} {
        puts "ERROR: Missing u_quiet_icg.u_icg or net clk!"
        exit 1
    }
    set icg_clk_it [$icg findITerm CLK]
    if {$icg_clk_it eq "NULL"} {
        puts "ERROR: u_quiet_icg.u_icg/CLK not found!"
        exit 1
    }
    if {[$icg_clk_it getNet] ne "NULL"} {
        odb::dbITerm_disconnect $icg_clk_it
    }
    set icg_root_net [odb::dbNet_create $block "clkfix_icg_root_n"]
    $icg_root_net setSigType CLOCK
    set icg_root_inst [odb::dbInst_create $block $clkbuf16 "clkfix_icg_root"]
    $icg_root_inst setOrigin [expr {int(round(1200.0 * $dbu))}] [expr {int(round(580.0 * $dbu))}]
    $icg_root_inst setOrient R0
    $icg_root_inst setPlacementStatus PLACED
    odb::dbITerm_connect [$icg_root_inst findITerm A] $clk_net
    odb::dbITerm_connect [$icg_root_inst findITerm X] $icg_root_net
    odb::dbITerm_connect $icg_clk_it $icg_root_net
    puts "REWIRING_DONE: clk -> clkfix_icg_root@(1200,580) -> clkfix_icg_root_n -> u_quiet_icg.u_icg/CLK"

    # --- B. Trim 65 interior delaybuf_*_clk buffers across the 7 long chains ---
    puts "=== STEP B: TRIMMING 65 INTERIOR delaybuf_*_clk BUFFERS ==="
    set d113 [$block findInst "delaybuf_113_clk"]
    if {$d113 eq "NULL"} {
        puts "ERROR: delaybuf_113_clk not found!"
        exit 1
    }
    if {[[$d113 getMaster] getName] eq "sky130_fd_sc_hd__clkbuf_8"} {
        replace_cell "delaybuf_113_clk" "sky130_fd_sc_hd__clkbuf_16"
        puts "UPSIZED delaybuf_113_clk: clkbuf_8 -> clkbuf_16"
    }

    set bypass_indices {
        114 115 117 118 120 121 123 124
        103 104 105 106 107 108 109 110 111
        89 90 92 93 95 96 97 99 100
        72 73 75 76 78 79 80 82 83
        59 60 61 62 63 64 65 66 67 68
        43 44 45 47 48 49 50 52 53 54
        29 30 31 33 34 35 36 38 39 40
    }
    set trimmed_dbuf 0
    foreach idx $bypass_indices {
        set nm "delaybuf_${idx}_clk"
        set inst [$block findInst $nm]
        if {$inst eq "NULL"} {
            puts "ERROR: Expected buffer $nm not found!"
            exit 1
        }
        set a_it [$inst findITerm A]
        set x_it [$inst findITerm X]
        if {$a_it eq "NULL" || $x_it eq "NULL"} {
            puts "ERROR: Missing A/X ITerm on $nm!"
            exit 1
        }
        set n_in [$a_it getNet]
        set n_out [$x_it getNet]
        if {$n_in eq "NULL" || $n_out eq "NULL" || $n_in eq $n_out} {
            puts "ERROR: Invalid in/out nets on $nm!"
            exit 1
        }
        if {[llength [$n_in getBTerms]] > 0 || [llength [$n_out getBTerms]] > 0} {
            puts "ERROR: BTerm encountered on bypassed buffer $nm!"
            exit 1
        }
        if {[llength [$n_out getITerms]] != 2} {
            puts "ERROR: Expected fanout=1 (2 ITerms total) on $nm output net [$n_out getName], got [llength [$n_out getITerms]]!"
            exit 1
        }
        odb::dbITerm_disconnect $a_it
        odb::dbITerm_disconnect $x_it
        foreach it [$n_out getITerms] {
            odb::dbITerm_disconnect $it
            odb::dbITerm_connect $it $n_in
        }
        odb::dbNet_destroy $n_out
        odb::dbInst_destroy $inst
        incr trimmed_dbuf
    }
    puts "TRIMMED_INTERIOR_DELAYBUFS: $trimmed_dbuf (expected 65)"
    if {$trimmed_dbuf != 65} {
        puts "ERROR: Trimmed $trimmed_dbuf delaybufs != 65!"
        exit 1
    }

    global_connect
    apply_clean_padding
    detailed_placement
    check_placement -verbose
    estimate_parasitics -placement
    sta::find_timing
    report_clock_summary "ss_deinf_placement"
    puts "--- u_quiet_icg.u_icg/GATE setup & hold (placement est) ---"
    report_checks -to [get_pins u_quiet_icg.u_icg/GATE] -path_delay max -digits 4
    report_checks -to [get_pins u_quiet_icg.u_icg/GATE] -path_delay min -digits 4

    # --- C. Bypass all legacy hold* buffers & repair hold cleanly at new latency ---
    puts "=== STEP C: BYPASSING LEGACY HOLD* BUFFERS ==="
    set hold_inst_list {}
    foreach inst [$block getInsts] {
        if {[string match "hold*" [$inst getName]]} { lappend hold_inst_list $inst }
    }
    set removed 0; set skipped 0
    foreach inst $hold_inst_list {
        set a_it [$inst findITerm A]
        set x_it [$inst findITerm X]
        if {$a_it eq "NULL" || $x_it eq "NULL"} { incr skipped; continue }
        set n_in [$a_it getNet]
        set n_out [$x_it getNet]
        if {$n_in eq "NULL" || $n_out eq "NULL" || $n_in eq $n_out} { incr skipped; continue }
        set in_bt [llength [$n_in getBTerms]]
        set out_bt [llength [$n_out getBTerms]]
        if {$in_bt > 0 && $out_bt > 0} { incr skipped; continue }
        odb::dbITerm_disconnect $a_it
        odb::dbITerm_disconnect $x_it
        if {$out_bt > 0} {
            foreach it [$n_in getITerms] {
                odb::dbITerm_disconnect $it
                odb::dbITerm_connect $it $n_out
            }
            odb::dbNet_destroy $n_in
        } else {
            foreach it [$n_out getITerms] {
                odb::dbITerm_disconnect $it
                odb::dbITerm_connect $it $n_in
            }
            odb::dbNet_destroy $n_out
        }
        odb::dbInst_destroy $inst
        incr removed
    }
    puts "BYPASSED_HOLD_BUFFERS: removed=$removed skipped=$skipped"
    if {$skipped > 0} {
        puts "ERROR: Skipped $skipped hold* buffers unexpectedly!"
        exit 1
    }

    estimate_parasitics -placement
    puts [format "SS_HOLD_AFTER_BYPASS: %.4f ns" [sta::worst_slack -min]]

    set oram_nets [get_protected_nets]
    set clkfix_cells [get_cells -hier -quiet clkfix_*]
    set_dont_touch $oram_nets
    if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }
    set_max_transition 1.15 [current_design]

    repair_timing -hold -hold_margin 0.12 -max_buffer_percent 15

    if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
    unset_dont_touch $oram_nets

    run_clean_dpl_grt $WORK
    estimate_parasitics -global_routing
    sta::find_timing
    report_clock_summary "ss_deinf_post_grt"
    puts "--- u_quiet_icg.u_icg/GATE setup & hold (post-GRT SS) ---"
    report_checks -to [get_pins u_quiet_icg.u_icg/GATE] -path_delay max -digits 4
    report_checks -to [get_pins u_quiet_icg.u_icg/GATE] -path_delay min -digits 4

    set new_hold_cnt 0
    foreach inst [$block getInsts] {
        if {[string match "hold*" [$inst getName]]} { incr new_hold_cnt }
    }
    set bay_ov [check_bay_overlaps]
    puts [format "STAGE3A3_SS_DEINF: wns=%.4f ns hold_ss=%.4f ns hold_bufs=%d cap_v=%d fan_v=%d bay_ov=%d" \
        [sta::worst_slack -max] [sta::worst_slack -min] $new_hold_cnt \
        [sta::max_capacitance_violation_count] [sta::max_fanout_violation_count] $bay_ov]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a3 ss_deinf placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $out_db
    puts "STAGE3A3_SS_DEINF_SAVED $out_db"
    exit 0

# =============================================================================
# PHASE: ff_hold
# =============================================================================
} elseif {$phase eq "ff_hold"} {
    estimate_parasitics -global_routing
    sta::find_timing
    set hold_ff [sta::worst_slack -min]
    set cap_v [sta::max_capacitance_violation_count]
    set fan_v [sta::max_fanout_violation_count]
    set bay_ov [check_bay_overlaps]
    foreach p {u_dma/clk _084494_/CLK} {
        set po [lindex [get_pins -quiet $p] 0]
        if {$po ne ""} {
            puts [format "  FF_CLK_ARR %-20s : %.4f ns" $p [get_property $po arrival_min_rise]]
        }
    }
    puts [format "FF_HOLD_PRE: hold_ff=%.4f ns cap_v=%d fan_v=%d bay_ov=%d" $hold_ff $cap_v $fan_v $bay_ov]

    if {$hold_ff < 0.16} {
        set oram_nets [get_protected_nets]
        set clkfix_cells [get_cells -hier -quiet clkfix_*]
        set_dont_touch $oram_nets
        if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }
        set_max_transition 1.15 [current_design]

        repair_timing -hold -hold_margin 0.18 -max_buffer_percent 15

        if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
        unset_dont_touch $oram_nets

        run_clean_dpl_grt $WORK
        estimate_parasitics -global_routing
        set hold_ff [sta::worst_slack -min]
        set cap_v [sta::max_capacitance_violation_count]
        set fan_v [sta::max_fanout_violation_count]
        set bay_ov [check_bay_overlaps]
    } else {
        puts "FF_HOLD_PRE >= 0.16 ns: skipping extra hold repair"
    }

    set hcnt 0
    foreach inst [$block getInsts] {
        if {[string match "hold*" [$inst getName]]} { incr hcnt }
    }
    puts [format "STAGE3A3_FF_HOLD_POST: hold_ff=%.4f ns hold_bufs=%d cap_v=%d fan_v=%d bay_ov=%d" \
        $hold_ff $hcnt $cap_v $fan_v $bay_ov]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a3 ff_hold placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $out_db
    puts "STAGE3A3_FF_HOLD_SAVED $out_db"
    exit 0

# =============================================================================
# PHASE: ss_close (single-pass per process to guarantee clean OpenROAD GRT state)
# =============================================================================
} elseif {$phase eq "ss_close"} {
    lassign [measure_grt_metrics 1.25] wns hld real_slew wslew wpin cap_v fan_v
    puts [format "SS_CLOSE_PRE: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $wns $hld $real_slew $wslew $wpin $cap_v $fan_v]

    if {$wns >= 0.03 && $hld >= 0.03 && $real_slew == 0 && $cap_v == 0 && $fan_v == 0} {
        puts "SS_CLOSE_CONVERGED=1"
        set bay_ov [check_bay_overlaps]
        if {$bay_ov > 0} {
            puts "ERROR: Stage 3a3 ss_close placed cells inside North Analog Bay ($bay_ov)!"
            exit 1
        }
        if {$out_db ne $in_db} {
            write_db $out_db
        }
        puts [format "STAGE3A3_SS_CLOSE_FINAL: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d cap_v=%d fan_v=%d bay_ov=%d" \
            $wns $hld $real_slew $cap_v $fan_v $bay_ov]
        puts "STAGE3A3_SS_CLOSE_SAVED $out_db"
        exit 0
    }

    puts "=== SS_CLOSE SINGLE-PASS REPAIR ==="
    set oram_nets [get_protected_nets]
    set clkfix_cells [get_cells -hier -quiet clkfix_*]
    set_dont_touch $oram_nets
    if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }
    set_max_transition 1.15 [current_design]

    if {$wns < 0.05} {
        repair_timing -setup -setup_margin 0.25 -skip_buffering
        if {[sta::worst_slack -max] < 0.05} {
            repair_timing -setup -setup_margin 0.25
            repair_timing -setup -setup_margin 0.20 -skip_buffering
        }
    }
    if {[sta::worst_slack -min] < 0.08} {
        repair_timing -hold -hold_margin 0.12 -max_buffer_percent 15
    }

    if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
    unset_dont_touch $oram_nets

    if {$cap_v > 0 || $fan_v > 0 || $real_slew > 0} {
        if {$cap_v > 0 || $fan_v > 0 || $real_slew > 15} {
            safe_repair_design -slew_margin 10 -cap_margin 20
        } else {
            polish_drv "ss_close"
        }
    }

    run_clean_dpl_grt $WORK
    set bay_ov [check_bay_overlaps]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a3 ss_close placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $out_db
    puts "STAGE3A3_SS_CLOSE_PASS_SAVED $out_db"
    exit 0

# =============================================================================
# PHASE: ss_polish (DRV/OpenRAM-shield polish ONLY + DPL + GRT, no EST-0104)
# =============================================================================
} elseif {$phase eq "ss_polish"} {
    lassign [measure_grt_metrics 1.25] wns hld real_slew wslew wpin cap_v fan_v
    puts [format "SS_POLISH_PRE: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $wns $hld $real_slew $wslew $wpin $cap_v $fan_v]

    set changed [polish_drv "ss_p4"]
    if {$changed > 0} {
        run_clean_dpl_grt $WORK
    }
    set bay_ov [check_bay_overlaps]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a3 ss_polish placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $out_db
    puts "STAGE3A3_SS_POLISH_SAVED $out_db (changed=$changed)"
    exit 0

# =============================================================================
# PHASE: ss_hold (SS-corner hold closure ONLY + DPL + GRT, no EST-0104)
# =============================================================================
} elseif {$phase eq "ss_hold"} {
    lassign [measure_grt_metrics 1.25] wns hld real_slew wslew wpin cap_v fan_v
    puts [format "SS_HOLD_PRE: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $wns $hld $real_slew $wslew $wpin $cap_v $fan_v]

    if {$hld < 0.03} {
        set oram_nets [get_protected_nets]
        set clkfix_cells [get_cells -hier -quiet clkfix_*]
        set_dont_touch $oram_nets
        if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }
        set_max_transition 1.15 [current_design]

        repair_timing -hold -hold_margin 0.12 -max_buffer_percent 5

        if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
        unset_dont_touch $oram_nets
        foreach pat {*u_pre_root_buf* clkfix_*} {
            set c [get_cells -hier -quiet $pat]
            if {[llength $c] > 0} { set_dont_touch $c }
        }
        run_clean_dpl_grt $WORK
    }
    set bay_ov [check_bay_overlaps]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a3 ss_hold placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $out_db
    puts "STAGE3A3_SS_HOLD_SAVED $out_db"
    exit 0
}
