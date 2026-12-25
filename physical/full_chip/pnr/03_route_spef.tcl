# =============================================================================
# Stage 3a: Checkpointed Multi-Process Global Route (met1-met4 only),
#           True-GRT Calibrated Sky130A RC + OpenRAM SS Derate ECO Closure,
#           Macro Near-Pin Shielding, and Pre-DRT Antenna Repair -> work_v3/03_grt.odb
# Invoked via 03_route_spef.sh with STAGE in:
#   {pass1_drv, align_openram, close, antenna, final_ant, verify_final}
# and CORNER in {max_ss (default), min_ff}. min_ff is only for closing hold.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set stage [expr {[info exists ::env(STAGE)] ? $::env(STAGE) : "pass1_drv"}]
set in_db [expr {[info exists ::env(IN_DB)] ? $::env(IN_DB) : [expr {$stage eq "pass1_drv" ? "$WORK/02_cts.odb" : "$WORK/03_grt_step.odb"}]}]
set corner [expr {[info exists ::env(CORNER)] ? $::env(CORNER) : "max_ss"}]
if {$corner ni {max_ss min_ff}} { puts "ERROR: Unknown CORNER=$corner"; exit 1 }
puts "=== STAGE3A SUB-STAGE: $stage $corner (IN_DB=$in_db) ==="

set_thread_count 12

# 1. Load the libraries of the corner & checkpoint database
lassign [expr {$corner eq "min_ff" ? {ff_n40C_1v95 min_ff_n40C_1v95} : {ss_100C_1v60 max_ss_100C_1v60}}] lib_pvt lib_corner
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__${lib_pvt}.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/$lib_corner/cim_risc_core__${lib_corner}.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/$lib_corner/tpu_dma_2d__${lib_corner}.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/$lib_corner/tpu_sfu__${lib_corner}.lib
read_liberty $CIM/lib/cim_bank_16x4_${lib_pvt}.lib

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
foreach pat {*u_pre_root_buf*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} { set_dont_touch $c }
}

source $PNR/pnr_rc_cal.tcl
source $PNR/openram_derate.tcl
if {$corner eq "min_ff"} {
    apply_sky130_min_rc
    apply_openram_ff_derate
} else {
    apply_sky130_max_rc
    apply_openram_ss_derate
}

# A locked (dont_touch) cell cannot be reconnected, so its net can only be helped by a stronger driver.
proc has_locked_load {iterms} {
    foreach it $iterms { if {[[$it getInst] isDoNotTouch]} { return 1 } }
    return 0
}

proc safe_repair_design {args} {
    set oram_pins [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask* || name =~ dout*}]
    set oram_nets [get_nets -of_objects $oram_pins]
    set_dont_touch $oram_nets
    set rc [catch {repair_design {*}$args} err]
    unset_dont_touch $oram_nets
    if {$rc != 0} {
        puts "ERROR: safe_repair_design failed: $err"
        exit 1
    }
}

# Measure OpenSTA metrics under active -global_routing parasitics (never calls -placement).
proc measure_grt_metrics {slew_limit {collect_bad 0}} {
    estimate_parasitics -global_routing
    set wns [sta::worst_slack -max]
    set hld [sta::worst_slack -min]
    set cap [sta::max_capacitance_violation_count]
    set fan [sta::max_fanout_violation_count]
    set slew_v 0
    set worst_slew 0.0
    set worst_pin ""
    set bad_slews {}
    foreach pin [get_pins -hier *] {
        set sl [get_property $pin slew_max_rise]
        set sf [get_property $pin slew_max_fall]
        if {$sl eq "" || $sf eq ""} { continue }
        set sm [expr {max($sl, $sf)}]
        if {$sm > $worst_slew} { set worst_slew $sm; set worst_pin [get_full_name $pin] }
        if {$sm > $slew_limit} {
            incr slew_v
            if {$collect_bad} { lappend bad_slews [list $sm [get_full_name $pin]] }
        }
    }
    return [list $wns $hld $slew_v $worst_slew $worst_pin $cap $fan $bad_slews]
}

# Clamp candidate buffer coordinates into legal core bounds outside the North Analog Bay.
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
        set rx0 [$bb xMin]
        set rx1 [$bb xMax]
        set ry0 [$bb yMin]
        if {$ry0 < $iminy || $ry0 > $imaxy} { continue }
        set sub_segs {}
        if {$ry0 > $bay_y0} {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {min($rx1 - 6000, $bay_x0 - 6000)}]]
            lappend sub_segs [list [expr {max($rx0 + 920, $bay_x1 + 920)}] [expr {$rx1 - 6000}]]
        } else {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {$rx1 - 6000}]]
        }
        foreach seg $sub_segs {
            set sx0 [lindex $seg 0]
            set sx1 [lindex $seg 1]
            if {$sx0 < $iminx} { set sx0 $iminx }
            if {$sx1 > $imaxx} { set sx1 $imaxx }
            if {$sx1 < $sx0} { continue }
            set cx $px
            if {$cx < $sx0} { set cx $sx0 }
            if {$cx > $sx1} { set cx $sx1 }
            set dist [expr {abs($cx - $px) + abs($ry0 - $py)}]
            if {$dist < $best_dist} {
                set best_dist $dist
                set best_x $cx
                set best_y $ry0
            }
        }
    }
    return [list $best_x $best_y]
}

# Compute near-pin shield buffer placement 15 um outside nearest open macro edge.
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
        set cx [lindex $cand 1]
        set cy [lindex $cand 2]
        if {$cx >= $minx && $cx <= $maxx && $cy >= $miny && $cy <= $maxy} {
            if {!($cx > $bay_x0 && $cx < $bay_x1 && $cy > $bay_y0)} {
                return [clamp_legal_xy $cx $cy $minx $maxx $miny $maxy $dbu]
            }
        }
    }
    return [clamp_legal_xy [expr {int(round($dx))}] [expr {int(round($my1 + $off))}] $minx $maxx $miny $maxy $dbu]
}

# Single-pass GRT-parasitic DRV polish: upsize weak cells, near-pin shield macros, split >400 um nets.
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
        # A buffer in one clock branch shifts the clock of everything behind it. Stage "close" handles slow clock nets.
        if {[$db_net getSigType] eq "CLOCK"} { continue }
        set drv_iterm "NULL"
        set load_iterms {}
        foreach it [$db_net getITerms] {
            if {[$it isOutputSignal]} { set drv_iterm $it } elseif {[$it isInputSignal]} { lappend load_iterms $it }
        }
        if {$drv_iterm eq "NULL" || [llength $load_iterms] == 0} { continue }
        set drv_inst [$drv_iterm getInst]
        set drv_name [$drv_inst getName]
        if {[string match "*u_pre_root_buf*" $drv_name]} { continue }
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

        if {[has_locked_load $load_iterms]} { continue }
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
                if {[string match "*clkbuf*" [[$lit getInst] getName]]} { set is_clk_branch 1; break }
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
        set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
        detailed_placement
        check_placement -verbose
    }
    return $changed
}

# 2. Restrict ALL signal & clock routing to met1-met4 (met5 100% pure PDN chip-wide!),
#    and set zero macro extension on every fresh OpenROAD invocation.
set db    [ord::get_db]
set tech  [$db getTech]
set block [[$db getChip] getBlock]
set dbu   [expr {double([$block getDbUnitsPerMicron])}]

set_routing_layers -signal met1-met4 -clock met2-met4
set_macro_extension 0
set_global_routing_layer_adjustment met1 0.15
set_global_routing_layer_adjustment met2 0.04
set_global_routing_layer_adjustment met3 0.00
set_global_routing_layer_adjustment met4 0.00

proc find_gcell_idx {coords val} {
    set n [llength $coords]
    for {set i 0} {$i < $n - 2} {incr i} {
        if {$val < [lindex $coords [expr {$i + 1}]]} { return $i }
    }
    return [expr {$n - 2}]
}

# Replace coarse lateral GRT detours (>60 um X span) on closely shielded OpenRAM dout1 nets (<=35 um)
# with a direct local vertical met4->li1 corridor so DRT/OpenSTA sees real straight-up escape routes.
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

# Clear stale GRT guides and reset parasitic source before re-running GRT to prevent EST-0104.
proc run_clean_grt {iters} {
    global WORK
    catch {est::set_parasitics_src "placement"}
    catch {grt::clear_route_guides}
    global_route -congestion_iterations $iters -allow_congestion -congestion_report_file $WORK/grt_congestion.rpt -verbose
    tighten_detoured_openram_guides
}

# Align 1-load OpenRAM dout1 buffers directly over their own pin X in 2 alternating tap-safe rows.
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
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    foreach li $aligned_insts { $li setPlacementStatus PLACED }
    detailed_placement
    check_placement -verbose
}

# -----------------------------------------------------------------------------
# Stage "close": repair on the routed state
# -----------------------------------------------------------------------------
# Run an edit, legalize, and route only the nets it touched. All other nets keep their route and so their timing.
# A full reroute would move thousands of nets a little and open new violations each time.
proc edit_and_reroute {script} {
    global WORK
    global_route -start_incremental -allow_congestion
    uplevel 1 $script
    global_connect
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
    global_route -end_incremental -allow_congestion -congestion_report_file $WORK/grt_congestion.rpt
}

# repair_timing refuses to start (EST-0104) while the tool has nets listed as outdated. Estimating from the routes
# updates every net but leaves that list as it is. Estimating from the placement empties it.
proc fresh_parasitics {} {
    estimate_parasitics -placement
    estimate_parasitics -global_routing
}

# Drivers and nets with a slow edge or too much load, worst first, as {net reason}
proc bad_nets {bad_slews} {
    global block
    set seen [dict create]
    set out {}
    foreach item [lsort -real -decreasing -index 0 $bad_slews] {
        set net [get_nets -of_objects [get_pins [lindex $item 1]]]
        if {[llength $net] == 0} { continue }
        set nname [get_full_name $net]
        if {[dict exists $seen $nname]} { continue }
        dict set seen $nname 1
        lappend out [list $nname [format "slew=%.2f" [lindex $item 0]]]
    }
    set rpt "/tmp/close_cap_[pid].rpt"
    report_check_types -max_capacitance -violators > $rpt
    set fp [open $rpt r]
    while {[gets $fp line] >= 0} {
        if {![regexp {^\s*(\S+)\s+[0-9.]+\s+[0-9.]+\s+-[0-9.]+\s+\(VIOLATED\)} $line -> pname]} { continue }
        set net [get_nets -of_objects [get_pins -quiet $pname]]
        if {[llength $net] == 0} { continue }
        set nname [get_full_name $net]
        if {[dict exists $seen $nname]} { continue }
        dict set seen $nname 1
        lappend out [list $nname "cap"]
    }
    close $fp
    file delete -force $rpt
    return $out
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

proc route_length_um {net} {
    global dbu
    set len 0
    foreach gd [$net getGuides] {
        set b [$gd getBox]
        set len [expr {$len + abs(([$b xMax] - [$b xMin]) - ([$b yMax] - [$b yMin]))}]
    }
    return [expr {$len / $dbu}]
}

# The routed grid cell closest to a pin. Legalizing can move a cell a little off its route, diodes above all.
proc nearest_route_cell {adj_name cell} {
    upvar 1 $adj_name adj
    if {[info exists adj($cell)]} { return $cell }
    lassign [split $cell ,] cx cy
    set best ""; set best_d 1e9
    foreach c [array names adj] {
        lassign [split $c ,] x y
        set d [expr {abs($x - $cx) + abs($y - $cy)}]
        if {$d < $best_d} { set best_d $d; set best $c }
    }
    return [expr {$best_d <= 6 ? $best : ""}]
}

# Buffers along the route of one net. Many nets lie across a macro, so the router leads them around it, several times
# the straight distance. The placer and repair_design only see the straight line, and a buffer halfway along that would
# sit on the macro or on its wrong side. So follow the route guides from the driver to the farthest load and place a
# buffer every seg_um. Returns the number of buffers.
set route_buf_idx 0
proc buffer_along_route {net seg_um} {
    global db block dbu route_buf_idx
    if {[llength [$net getBTerms]] > 0} { return 0 }
    set is_clk [expr {[$net getSigType] eq "CLOCK"}]
    set master [$db findMaster [expr {$is_clk ? "sky130_fd_sc_hd__clkbuf_16" : "sky130_fd_sc_hd__buf_8"}]]
    set guides [$net getGuides]
    set drv "NULL"; set loads {}
    foreach it [$net getITerms] {
        if {[$it isOutputSignal]} { set drv $it } elseif {[$it isInputSignal]} { lappend loads $it }
    }
    if {[llength $guides] == 0 || $drv eq "NULL" || [llength $loads] == 0 || [has_locked_load $loads]} { return 0 }
    if {[string match "*u_pre_root_buf*" [[$drv getInst] getName]]} { return 0 }

    # The route as a graph of routing-grid cells
    set g [expr {int(6.9 * $dbu)}]
    foreach gd $guides {
        set b [$gd getBox]
        set x0 [expr {[$b xMin] / $g}]; set x1 [expr {([$b xMax] - 1) / $g}]
        set y0 [expr {[$b yMin] / $g}]; set y1 [expr {([$b yMax] - 1) / $g}]
        for {set x $x0} {$x <= $x1} {incr x} {
            for {set y $y0} {$y <= $y1} {incr y} {
                if {![info exists adj($x,$y)]} { set adj($x,$y) {} }
                if {$x < $x1} { lappend adj($x,$y) [expr {$x + 1}],$y; lappend adj([expr {$x + 1}],$y) $x,$y }
                if {$y < $y1} { lappend adj($x,$y) $x,[expr {$y + 1}]; lappend adj($x,[expr {$y + 1}]) $x,$y }
            }
        }
    }
    set cells {}
    foreach it [concat [list $drv] $loads] {
        set b [$it getBBox]
        set c [nearest_route_cell adj "[expr {([$b xMin] + [$b xMax]) / 2 / $g}],[expr {([$b yMin] + [$b yMax]) / 2 / $g}]"]
        if {$c eq ""} { return 0 }
        lappend cells $c
    }
    set root [lindex $cells 0]
    set par($root) ""; set dist($root) 0; set q [list $root]
    for {set qi 0} {$qi < [llength $q]} {incr qi} {
        set u [lindex $q $qi]
        foreach v $adj($u) {
            if {![info exists dist($v)]} { set dist($v) [expr {$dist($u) + 1}]; set par($v) $u; lappend q $v }
        }
    }
    set far ""; set fd -1
    foreach c [lrange $cells 1 end] {
        if {![info exists dist($c)]} { return 0 }
        if {$dist($c) > $fd} { set fd $dist($c); set far $c }
    }
    set path {}
    for {set u $far} {$u ne ""} {set u $par($u)} { set path [linsert $path 0 $u] }
    set k 0
    foreach u $path { set on($u) $k; incr k }

    # Where along the main path? A weak driver gets its first buffer nearby.
    set weak [expr {![regexp {_(8|12|16)$} [[[$drv getInst] getMaster] getName]]}]
    set at {}
    set d [expr {$weak ? min(150.0, 0.5 * $seg_um) : $seg_um}]
    while {$d < $fd * 6.9 - 0.35 * $seg_um} { lappend at [expr {int($d / 6.9)}]; set d [expr {$d + $seg_um}] }
    if {[llength $at] == 0} { return 0 }

    # Each load hangs on the segment of the main path it branches off from
    set leave {}
    foreach c [lrange $cells 1 end] {
        set u $c
        while {![info exists on($u)]} { set u $par($u) }
        lappend leave $on($u)
    }
    set seg_nets [list $net]
    set prev $net
    foreach a $at {
        lassign [split [lindex $path $a] ,] cx cy
        lassign [clamp_legal_xy [expr {($cx + 0.5) * $g}] [expr {($cy + 0.5) * $g}] \
            [expr {60.0 * $dbu}] [expr {2540.0 * $dbu}] [expr {42.0 * $dbu}] [expr {2540.0 * $dbu}] $dbu] px py
        incr route_buf_idx
        while {[$block findInst "route_b${route_buf_idx}"] ne "NULL" || [$block findNet "route_n${route_buf_idx}"] ne "NULL"} { incr route_buf_idx }
        set nn [odb::dbNet_create $block "route_n${route_buf_idx}"]
        if {$is_clk} { $nn setSigType CLOCK }
        set bi [odb::dbInst_create $block $master "route_b${route_buf_idx}"]
        $bi setOrigin $px $py; $bi setOrient R0; $bi setPlacementStatus PLACED
        [$bi findITerm A] connect $prev
        [$bi findITerm X] connect $nn
        lappend seg_nets $nn
        set prev $nn
    }
    foreach it $loads lv $leave {
        set n 0
        foreach a $at { if {$a <= $lv} { incr n } }
        if {$n > 0} { $it disconnect; $it connect [lindex $seg_nets $n] }
    }
    return [llength $at]
}

# Next larger size for the driver of a net. Returns 1 if there was one.
proc upsize_driver {net} {
    global db
    foreach it [$net getITerms] {
        if {![$it isOutputSignal]} { continue }
        set inst [$it getInst]
        if {[$inst isDoNotTouch]} { return 0 }
        if {![regexp {^(sky130_fd_sc_hd__\w+)_([0-9]+)$} [[$inst getMaster] getName] -> base size]} { return 0 }
        foreach bigger {2 4 8 16} {
            if {$bigger > $size && $bigger >= 4 && [$db findMaster "${base}_$bigger"] ne "NULL"} {
                replace_cell [$inst getName] "${base}_$bigger"
                return 1
            }
        }
    }
    return 0
}

# Slow edges and overloaded drivers. A long net gets buffers along its route, a short one a stronger driver.
proc repair_bad_nets {names} {
    global block
    set buffered 0; set upsized 0; set left {}
    foreach item $names {
        lassign $item nname why
        set net [find_net $nname]
        if {$net eq "NULL"} { lappend left "$nname ($why)"; continue }
        set len [route_length_um $net]
        set n 0
        if {$len >= 500.0} { set n [buffer_along_route $net 600.0] }
        if {$n > 0} { incr buffered $n; continue }
        if {[$net getSigType] ne "CLOCK" && [upsize_driver $net]} { incr upsized; continue }
        if {$len >= 150.0} { set n [buffer_along_route $net [expr {0.5 * $len}]] }
        if {$n > 0} { incr buffered $n } else { lappend left "$nname ($why, [format %.0f $len] um)" }
    }
    puts "CLOSE_BAD_NETS: nets=[llength $names] route_buffers=$buffered upsized=$upsized unchanged=[llength $left] [lrange $left 0 4]"
    return [expr {$buffered + $upsized}]
}

# Nets that detour around a macro, before they become slow
proc buffer_detours {min_um min_ratio seg_um} {
    global block dbu
    set nets 0; set bufs 0
    foreach net [$block getNets] {
        if {[$net getSigType] ne "SIGNAL" || [llength [$net getGuides]] == 0} { continue }
        set len [route_length_um $net]
        if {$len < $min_um} { continue }
        set tb [$net getTermBBox]
        if {$len < $min_ratio * ([$tb xMax] - [$tb xMin] + [$tb yMax] - [$tb yMin]) / $dbu} { continue }
        set n [buffer_along_route $net $seg_um]
        if {$n > 0} { incr nets; incr bufs $n }
    }
    puts "CLOSE_DETOURS: nets=$nets route_buffers=$bufs (route >= $min_um um and >= $min_ratio x the straight distance)"
    return $bufs
}

proc worst_path {min_max} {
    set worst ""
    foreach p [find_timing_paths -path_delay $min_max -group_path_count 1] {
        if {$worst eq "" || [get_property $p slack] < [get_property $worst slack]} { set worst $p }
    }
    if {$worst eq ""} { return "none" }
    return "[get_full_name [get_property $worst startpoint]] -> [get_full_name [get_property $worst endpoint]]"
}

# Measure, report, and keep the database if it is the closest to the targets so far. How far a state is from them is
# counted in ns; 0 means it meets them all.
proc close_check {tag} {
    global c_wns c_hold c_bad c_score c_best c_best_tag tgt_setup tgt_hold WORK
    lassign [measure_grt_metrics 1.25 1] c_wns c_hold nslow wslew wpin cap fan c_bad
    set c_score [expr {max(0.0, $tgt_setup - $c_wns) + max(0.0, $tgt_hold - $c_hold) + 0.02 * $nslow + max(0.0, $wslew - 1.25) + 0.05 * ($cap + $fan)}]
    puts [format "CLOSE %-4s wns=%.4f hold=%.4f slow=%d worst_slew=%.2f (%s) cap_v=%d fan_v=%d off_target=%.3f" \
        $tag $c_wns $c_hold $nslow $wslew $wpin $cap $fan $c_score]
    puts "  worst setup [worst_path max]"
    puts "  worst hold  [worst_path min]"
    if {$c_score < $c_best} {
        set c_best $c_score; set c_best_tag $tag
        tighten_detoured_openram_guides
        write_db $WORK/03_grt_close.odb
    }
}

proc report_top10_bad_slews {bad_slews} {
    if {[llength $bad_slews] > 0} {
        puts "=== TOP 10 SLEW > 1.25 ns PINS ==="
        foreach item [lrange [lsort -real -decreasing -index 0 $bad_slews] 0 9] {
            puts [format "  slew=%.4f pin=%s" [lindex $item 0] [lindex $item 1]]
        }
    }
    report_check_types -max_capacitance -max_fanout -violators
}

if {$stage eq "pass1_drv"} {
    set l_met5 [$tech findLayer met5]
    odb::dbObstruction_create $block $l_met5 \
        [expr {int(round(248.0 * $dbu))}]  [expr {int(round(2332.0 * $dbu))}] \
        [expr {int(round(2352.0 * $dbu))}] [expr {int(round(2556.0 * $dbu))}]
    puts "CREATED_ANALOG_BAY_MET5_ROUTING_OBS: (248, 2332) -> (2352, 2556)"

    set cleared_ndr 0
    foreach net [$block getNets] {
        if {[$net getNonDefaultRule] ne "NULL"} {
            $net setNonDefaultRule NULL
            incr cleared_ndr
        }
    }
    puts "CLEARED_CLOCK_NDRS: $cleared_ndr"

    puts "=== GLOBAL ROUTING PASS 1 (met1-met4 only, 90 iters) ==="
    global_connect
    global_route -congestion_iterations 90 -allow_congestion -congestion_report_file $WORK/grt_congestion.rpt -verbose
    tighten_detoured_openram_guides

    lassign [measure_grt_metrics 1.20 0] pre_wns pre_hld pre_real_slew pre_wslew pre_wpin pre_cap pre_fan _
    set pre_slew [sta::max_slew_violation_count]
    puts [format "POST_GRT_PRE_ECO: wns=%.4f ns hold_ss=%.4f ns cap_v=%d real_slew_gt1p20=%d raw_slew_v=%d fan_v=%d" \
        $pre_wns $pre_hld $pre_cap $pre_real_slew $pre_slew $pre_fan]
    report_worst_slack -min
    report_checks -path_delay max -fields {slew cap input_pins} -digits 3 -endpoint_path_count 3

    if {$pre_cap > 0 || $pre_wns < 0.15 || $pre_real_slew > 0 || $pre_fan > 0 || $pre_hld < 0.05} {
        puts "=== PASS1 DRV & MACRO NEAR-PIN SHIELD POLISH ==="
        safe_repair_design -slew_margin 15 -cap_margin 25
        polish_drv "grt_a"
        global_connect
        set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
        detailed_placement
        check_placement -verbose
        run_clean_grt 80
    } else {
        puts "=== SKIPPING PASS1 DRV (Pass 1 already clean!) ==="
    }
    write_db $WORK/03_grt_step.odb

} elseif {$stage eq "close"} {
    # Each round: detours, then slow edges and overloads, then setup and hold. Every part starts from complete routes.
    set tgt_setup [expr {[info exists ::env(SETUP_TGT)] ? double($::env(SETUP_TGT)) : 0.10}]
    set tgt_hold  [expr {[info exists ::env(HOLD_TGT)]  ? double($::env(HOLD_TGT))  : ($corner eq "min_ff" ? 0.14 : 0.10)}]
    set rounds    [expr {[info exists ::env(ROUNDS)] ? $::env(ROUNDS) : 6}]
    set c_best 1e9; set c_best_tag "none"

    # Take the routes over from the database
    global_route -start_incremental -allow_congestion
    global_route -end_incremental -allow_congestion
    close_check "0"
    for {set r 1} {$r <= $rounds && $c_score > 0.0} {incr r} {
        if {$corner eq "max_ss"} {
            set n 0
            edit_and_reroute { set n [buffer_detours 1200.0 1.8 700.0] }
            if {$n > 0} { close_check "${r}a" }
            set names [bad_nets $c_bad]
            if {[llength $names] > 0} {
                edit_and_reroute { repair_bad_nets $names }
                close_check "${r}b"
            }
        }
        if {$c_wns < $tgt_setup || $c_hold < $tgt_hold} {
            fresh_parasitics
            if {$c_wns < $tgt_setup} { repair_timing -setup -setup_margin [expr {$tgt_setup + 0.20}] }
            if {[sta::worst_slack -min] < $tgt_hold} { repair_timing -hold -hold_margin [expr {$tgt_hold + 0.08}] -max_buffer_percent 10 }
            edit_and_reroute {}
            close_check "${r}c"
        }
    }
    file rename -force $WORK/03_grt_close.odb $WORK/03_grt_step.odb
    puts [format "STAGE3A_CLOSE(%s): best=%s off_target=%.3f" $corner $c_best_tag $c_best]
    if {$c_best <= 0.0} { puts "STAGE3A_CLOSE_CONVERGED=1" }

} elseif {$stage eq "antenna"} {
    # Jumpers and diodes for the antenna rules, while the routes are still global. The diodes load the nets and push
    # cells aside, so stage "close" has to run again after this.
    global_route -start_incremental -allow_congestion
    global_route -end_incremental -allow_congestion
    set before [check_antennas]
    set added [repair_antennas sky130_fd_sc_hd__diode_2 -iterations 3 -ratio_margin 10 -allow_congestion]
    global_connect
    check_placement -verbose
    puts "STAGE3A_ANTENNA: violating_nets=$before diodes=$added remaining=[check_antennas]"
    write_db $WORK/03_grt_step.odb

} elseif {$stage eq "timing_opt"} {
    set iter        [expr {[info exists ::env(ITER)] ? $::env(ITER) : "w1"}]
    set setup_tgt   [expr {[info exists ::env(SETUP_TGT)] ? double($::env(SETUP_TGT)) : 0.15}]
    set setup_marg  [expr {[info exists ::env(SETUP_MARGIN)] ? double($::env(SETUP_MARGIN)) : 0.30}]
    set hold_tgt    [expr {[info exists ::env(HOLD_TGT)] ? double($::env(HOLD_TGT)) : 0.10}]
    set hold_marg   [expr {[info exists ::env(HOLD_MARGIN)] ? double($::env(HOLD_MARGIN)) : 0.14}]

    lassign [measure_grt_metrics 1.25 0] wns hld real_slew wslew wpin cap_v fan_v _
    puts [format "POST_GRT_TIMING_PRE(%s): wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $iter $wns $hld $real_slew $wslew $wpin $cap_v $fan_v]

    set did_opt 0
    if {$wns < $setup_tgt} {
        repair_timing -setup -setup_margin $setup_marg -skip_buffering
        set did_opt 1
        if {[sta::worst_slack -max] < $setup_tgt} {
            repair_timing -setup -setup_margin $setup_marg
            repair_timing -setup -setup_margin $setup_marg -skip_buffering
        }
    }
    if {[sta::worst_slack -min] < $hold_tgt} {
        repair_timing -hold -hold_margin $hold_marg -max_buffer_percent 15
        set did_opt 1
    }
    if {$did_opt} {
        global_connect
        set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
        detailed_placement
        check_placement -verbose
        run_clean_grt 80
        write_db $WORK/03_grt_step.odb
    } else {
        puts "POST_GRT_TIMING_OPT($iter): skipped (setup >= $setup_tgt and hold >= $hold_tgt)"
    }

} elseif {$stage eq "drv_opt"} {
    set iter [expr {[info exists ::env(ITER)] ? $::env(ITER) : "w2_1"}]
    lassign [measure_grt_metrics 1.25 0] wns hld real_slew wslew wpin cap_v fan_v _
    puts [format "POST_GRT_DRV_PRE(%s): wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $iter $wns $hld $real_slew $wslew $wpin $cap_v $fan_v]

    if {$wns >= 0.05 && $hld >= 0.05 && $cap_v == 0 && $fan_v == 0 && $real_slew == 0} {
        puts "STAGE3A_CONVERGED=1"
        exit 0
    }
    if {$cap_v > 0 || $fan_v > 0 || $real_slew > 0} {
        if {$cap_v == 0 && $fan_v == 0 && $real_slew <= 15} {
            puts "POST_GRT_DRV_OPT($iter): surgical polish_drv only (real_slew=$real_slew)"
            polish_drv "drv_${iter}"
        } else {
            puts "POST_GRT_DRV_OPT($iter): repairing DRV/slew (real_slew=$real_slew cap_v=$cap_v fan_v=$fan_v)"
            safe_repair_design -slew_margin 15 -cap_margin 25
            global_connect
            set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
            detailed_placement
            run_clean_grt 80
            polish_drv "drv_${iter}"
        }
        global_connect
        set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
        detailed_placement
        check_placement -verbose
        run_clean_grt 80
        write_db $WORK/03_grt_step.odb
    } else {
        puts "POST_GRT_DRV_OPT($iter): no cap/fan/slew violations, skipping DRV polish"
    }

} elseif {$stage eq "align_openram"} {
    align_openram_dout1
    run_clean_grt 80
    write_db $WORK/03_grt_step.odb

} elseif {$stage eq "tail_close"} {
    set iter [expr {[info exists ::env(ITER)] ? $::env(ITER) : "tc_1"}]
    set retapped 0
    set inst_src [$block findInst rebuffer11143]
    set inst_f1  [$block findInst fanout10298]
    set inst_ls  [$block findInst load_slew10299]
    set inst_dst [$block findInst rebuffer13198]
    if {$inst_src ne "NULL" && $inst_f1 ne "NULL" && $inst_ls ne "NULL" && $inst_dst ne "NULL"} {
        if {[string match "sky130_fd_sc_hd__buf_*" [[$inst_src getMaster] getName]] &&
            [string match "sky130_fd_sc_hd__buf_*" [[$inst_f1 getMaster] getName]] &&
            [string match "sky130_fd_sc_hd__buf_*" [[$inst_ls getMaster] getName]] &&
            [string match "sky130_fd_sc_hd__buf_*" [[$inst_dst getMaster] getName]]} {
            set it_a [$inst_dst findITerm A]
            set it_x [$inst_src findITerm X]
            if {$it_a ne "NULL" && $it_x ne "NULL"} {
                set cur_net [$it_a getNet]
                set src_net [$it_x getNet]
                if {$cur_net ne "NULL" && $src_net ne "NULL" &&
                    [$cur_net getName] eq "net10299" && [$src_net getName] eq "net11143"} {
                    $it_a disconnect
                    $it_a connect $src_net
                    set retapped 1
                    puts "RETAPPED_BOOMERANG: rebuffer13198/A -> net11143"
                }
            }
        }
    }
    if {$retapped} {
        run_clean_grt 80
    }
    lassign [measure_grt_metrics 1.25 0] wns hld real_slew wslew wpin cap_v fan_v _
    puts [format "POST_GRT_TAIL_CLOSE_PRE(%s): wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d retapped=%d" \
        $iter $wns $hld $real_slew $wslew $wpin $cap_v $fan_v $retapped]

    if {!$retapped && $wns >= 0.015 && $hld >= 0.05 && $cap_v == 0 && $fan_v == 0 && $real_slew == 0} {
        puts "STAGE3A_TAIL_CLOSE_CONVERGED=1"
        exit 0
    }

    set_max_transition 1.15 [current_design]
    set oram_pins_tc [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask* || name =~ dout*}]
    set oram_nets_tc [get_nets -of_objects $oram_pins_tc]
    set_dont_touch $oram_nets_tc
    if {[sta::worst_slack -max] < 0.12} {
        repair_timing -setup -setup_margin 0.25 -skip_buffering
        if {[sta::worst_slack -max] < 0.08} {
            repair_timing -setup -setup_margin 0.25
        }
    }
    if {[sta::worst_slack -min] < 0.12} {
        repair_timing -hold -hold_margin 0.18 -max_buffer_percent 15
    }
    unset_dont_touch $oram_nets_tc
    safe_repair_design -slew_margin 5 -cap_margin 20
    if {[sta::worst_slack -max] < 0.02} {
        set_dont_touch $oram_nets_tc
        repair_timing -setup -setup_margin 0.12 -skip_buffering
        unset_dont_touch $oram_nets_tc
        safe_repair_design -slew_margin 5 -cap_margin 20
    }
    global_connect
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
    run_clean_grt 80
    write_db $WORK/03_grt_step.odb

} elseif {$stage eq "final_ant"} {
    lassign [measure_grt_metrics 1.25 1] post_wns post_hld real_slew_v worst_slew worst_pin post_cap post_fan bad_slews
    puts [format "POST_GRT_FINAL: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $post_wns $post_hld $real_slew_v $worst_slew $worst_pin $post_cap $post_fan]

    if {$post_wns < 0.0 || $post_hld < 0.0 || $real_slew_v > 0 || $post_cap > 0 || $post_fan > 0} {
        report_top10_bad_slews $bad_slews
        puts "ERROR: Stage 3a POST_GRT_FINAL failed gate!"
        exit 1
    }

    write_db $WORK/03_grt_pre_ant.odb
    puts "=== SKIPPING PRE-DRT DIODE FLOOD (jumper_only + post-DRT closure runs in 03b_drt_spef.tcl) ==="
    write_db $WORK/03_grt_step.odb

} elseif {$stage eq "verify_final"} {
    lassign [measure_grt_metrics 1.25 1] pa_wns pa_hld pa_slew pa_wslew pa_wpin pa_cap pa_fan pa_bad
    puts [format "POST_ANTENNA_GRT: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
        $pa_wns $pa_hld $pa_slew $pa_wslew $pa_wpin $pa_cap $pa_fan]
    if {$pa_wns < 0.0 || $pa_hld < 0.0 || $pa_slew > 0 || $pa_cap > 0 || $pa_fan > 0} {
        report_top10_bad_slews $pa_bad
        puts "ERROR: Stage 3a POST_ANTENNA_GRT regressed below zero-sacrifice gate!"
        exit 2
    }

    set bay_ov_3a 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} {
            incr bay_ov_3a
        }
    }
    puts "STAGE3A_ANALOG_BAY_CELL_OVERLAPS: $bay_ov_3a"
    if {$bay_ov_3a > 0} {
        puts "ERROR: Non-block instances intruded into v2 North Analog Bay in Stage 3a!"
        exit 1
    }

    write_db $WORK/03_grt.odb
    puts "PNR_STAGE3A_GRT PASSED (saved $WORK/03_grt.odb)!"

} else {
    puts "ERROR: Unknown STAGE=$stage"
    exit 1
}
exit 0
