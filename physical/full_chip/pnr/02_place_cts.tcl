# =============================================================================
# Stage 2a: Global/Detailed Placement, Resizer DRV Repair, Top-Level CTS &
#           Post-CTS Setup Timing Closure (28.0 ns, SS Corner + OpenRAM Derate)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load SS corner libraries & Stage-1 PDN database (SFU v10!)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

set reuse_pre [expr {[info exists ::env(REUSE_PRE_CTS)] && $::env(REUSE_PRE_CTS) eq "1" && [file exists $WORK/02_pre_cts.odb]}]
set reuse_gpl [expr {!$reuse_pre && [info exists ::env(REUSE_GPL)] && $::env(REUSE_GPL) eq "1" && [file exists $WORK/02_gpl.odb]}]
if {$reuse_pre} {
    puts "=== REUSING SAVED PRE-CTS LEGALIZED PLACEMENT ($WORK/02_pre_cts.odb) ==="
    read_db $WORK/02_pre_cts.odb
} elseif {$reuse_gpl} {
    puts "=== REUSING SAVED GLOBAL PLACEMENT ($WORK/02_gpl.odb) ==="
    read_db $WORK/02_gpl.odb
} else {
    read_db $WORK/01_pdn.odb
}
read_sdc $PNR/cim_soc_top_pnr.sdc

# 2. Enforce exact Sky130A dont_use list (matching 00_synth.sh BAN_REGEX)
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

# Protect only PRE_CIM_CLK SDC anchor (*u_pre_root_buf*); leave u_quiet_icg/GCLK unblocked for CTS!
foreach pat {*u_pre_root_buf*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} {
        set_dont_touch $c
        puts "DONT_TOUCH: [llength $c] cells matching $pat"
    }
}

# A locked (dont_touch) cell cannot be reconnected, so its net can only be helped by a stronger driver.
proc has_locked_load {iterms} {
    foreach it $iterms { if {[[$it getInst] isDoNotTouch]} { return 1 } }
    return 0
}

proc safe_repair_design {args} {
    set oram_pins [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask*}]
    set oram_nets [get_nets -of_objects $oram_pins]
    set_dont_touch $oram_nets
    set rc [catch {repair_design {*}$args} err]
    unset_dont_touch $oram_nets
    if {$rc != 0} {
        puts "ERROR: safe_repair_design failed: $err"
        exit 1
    }
}

proc polish_drv {tag} {
    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set buf16_master [$db findMaster sky130_fd_sc_hd__buf_16]
    set minx [expr {int(round(60.0 * $dbu))}]
    set maxx [expr {int(round(2540.0 * $dbu))}]
    set miny [expr {int(round(60.0 * $dbu))}]
    set maxy [expr {int(round(2540.0 * $dbu))}]
    set total_changed 0
    for {set pass 1} {$pass <= 4} {incr pass} {
        estimate_parasitics -placement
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
        if {[llength $fix_nets] == 0} { break }
        set changed 0
        set bidx 0
        foreach nname $fix_nets {
            set db_net [$block findNet $nname]
            if {$db_net eq "NULL"} { continue }
            set drv_iterm "NULL"
            set load_iterms {}
            foreach it [$db_net getITerms] {
                if {[$it isOutputSignal]} { set drv_iterm $it } elseif {[$it isInputSignal]} { lappend load_iterms $it }
            }
            if {$drv_iterm eq "NULL"} { continue }
            set drv_inst [$drv_iterm getInst]
            set drv_name [$drv_inst getName]
            if {[string match "*u_pre_root_buf*" $drv_name]} { continue }
            set drv_mname [[$drv_inst getMaster] getName]
            # 1. Upsize weak _1/_2 gates to _4, or buffers buf_2/4/6/8 -> buf_8/16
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
            # 2. Insert a buf_16 repeater at midpoint (clamped out of North Analog Bay) for far loads
            if {[llength $load_iterms] == 0 || [llength [$db_net getBTerms]] > 0} { continue }
            if {[has_locked_load $load_iterms]} { continue }
            set dbb [$drv_iterm getBBox]
            set dx [expr {([$dbb xMin] + [$dbb xMax]) / 2.0}]
            set dy [expr {([$dbb yMin] + [$dbb yMax]) / 2.0}]
            set far_loads {}
            foreach lit $load_iterms {
                set lbb [$lit getBBox]
                set lcx [expr {([$lbb xMin] + [$lbb xMax]) / 2.0}]
                set lcy [expr {([$lbb yMin] + [$lbb yMax]) / 2.0}]
                if {(abs($lcx - $dx) + abs($lcy - $dy)) > (500.0 * $dbu)} {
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
            set px [expr {int(round(($dx + $lx) / 2.0))}]
            set py [expr {int(round(($dy + $ly) / 2.0))}]
            if {$px < $minx} { set px $minx }
            if {$px > $maxx} { set px $maxx }
            if {$py < $miny} { set py $miny }
            if {$py > $maxy} { set py $maxy }
            if {$px > int(round(238.0 * $dbu)) && $px < int(round(2362.0 * $dbu)) && $py > int(round(2315.0 * $dbu))} {
                set py [expr {int(round(2313.12 * $dbu))}]
            }
            incr bidx
            set bname "drv_${tag}_p${pass}_b${bidx}"
            set nnet [odb::dbNet_create $block "drv_${tag}_p${pass}_n${bidx}"]
            set binst [odb::dbInst_create $block $buf16_master $bname]
            $binst setOrigin $px $py
            $binst setOrient R0
            $binst setPlacementStatus PLACED
            foreach lit $target_loads { $lit disconnect; $lit connect $nnet }
            [$binst findITerm A] connect $db_net
            [$binst findITerm X] connect $nnet
            incr changed
        }
        puts "POLISH_DRV($tag pass=$pass): targets=[llength $fix_nets] changed=$changed"
        incr total_changed $changed
        if {$changed == 0} { break }
        set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
        detailed_placement
        check_placement -verbose
    }
    if {$total_changed > 0} {
        estimate_parasitics -placement
    }
}

proc split_2d_clusters {pts k {depth 0}} {
    if {$k <= 1 || [llength $pts] <= 1} {
        return [list $pts]
    }
    set axis [expr {$depth % 2}]
    set sorted [lsort -integer -index $axis $pts]
    set mid [expr {[llength $sorted] / 2}]
    set left  [lrange $sorted 0 [expr {$mid - 1}]]
    set right [lrange $sorted $mid end]
    set half_k [expr {$k / 2}]
    return [concat [split_2d_clusters $left $half_k [expr {$depth + 1}]] [split_2d_clusters $right $half_k [expr {$depth + 1}]]]
}

proc clamp_bay_xy {px py dbu} {
    set minx [expr {int(round(60.0 * $dbu))}]
    set maxx [expr {int(round(2540.0 * $dbu))}]
    set miny [expr {int(round(60.0 * $dbu))}]
    set maxy [expr {int(round(2540.0 * $dbu))}]
    if {$px < $minx} { set px $minx }
    if {$px > $maxx} { set px $maxx }
    if {$py < $miny} { set py $miny }
    if {$py > $maxy} { set py $maxy }
    if {$px > int(round(238.0 * $dbu)) && $px < int(round(2362.0 * $dbu)) && $py > int(round(2315.0 * $dbu))} {
        set py [expr {int(round(2313.12 * $dbu))}]
    }
    return [list $px $py]
}

proc replicate_broadcast_ffs {} {
    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set m_ff4 [$db findMaster sky130_fd_sc_hd__dfrtp_4]
    if {$m_ff4 eq "NULL"} {
        puts "ERROR: sky130_fd_sc_hd__dfrtp_4 master not found!"
        exit 1
    }

    set work_list {}
    foreach net [$block getNets] {
        set nn [$net getName]
        set k 0
        if {[regexp {^cim_active_bank\[[0-2]\]$} $nn]} {
            set k 8
        } elseif {[regexp {wbit_idx\[[0-2]\]$} $nn]} {
            set k 8
        } elseif {[regexp {^u_cim_array\.bit_idx\[[0-2]\]$} $nn]} {
            set k 4
        } elseif {[regexp {^u_cim_array\.cfg_latched\[(9|10)\]$} $nn]} {
            set k 4
        }
        if {$k > 0} {
            lappend work_list [list $net $k $nn]
        }
    }

    set rep_idx 0
    set rep_nets 0
    set added_clones 0
    set removed_old_bufs 0

    foreach item $work_list {
        lassign $item root_net k nn
        if {[llength [$root_net getBTerms]] > 0} { continue }
        set drv_iterm "NULL"
        foreach it [$root_net getITerms] {
            if {[$it isOutputSignal]} { set drv_iterm $it; break }
        }
        if {$drv_iterm eq "NULL"} { continue }
        set orig_ff [$drv_iterm getInst]
        set orig_mname [[$orig_ff getMaster] getName]
        if {![regexp {^sky130_fd_sc_hd__dfrtp_} $orig_mname]} { continue }
        set clk_it [$orig_ff findITerm CLK]
        set d_it   [$orig_ff findITerm D]
        set rst_it [$orig_ff findITerm RESET_B]
        if {$clk_it eq "NULL" || $d_it eq "NULL" || $rst_it eq "NULL"} { continue }
        set clk_net [$clk_it getNet]
        set d_net   [$d_it getNet]
        set rst_net [$rst_it getNet]
        if {$clk_net eq "NULL" || $d_net eq "NULL" || $rst_net eq "NULL"} { continue }

        set queue [list $root_net]
        set visited_nets [dict create $nn 1]
        set old_bufs {}
        set old_nets {}
        set leaf_pts {}
        while {[llength $queue] > 0} {
            set cur_net [lindex $queue 0]
            set queue [lrange $queue 1 end]
            foreach it [$cur_net getITerms] {
                if {![$it isInputSignal]} { continue }
                set inst [$it getInst]
                set mname [[$inst getMaster] getName]
                if {[regexp {^sky130_fd_sc_hd__(?:clk)?buf_[0-9]+$} $mname] && [[$it getMTerm] getName] eq "A"} {
                    set onet [[$inst findITerm X] getNet]
                    if {$onet ne "NULL" && [llength [$onet getBTerms]] == 0} {
                        lappend old_bufs $inst
                        lappend old_nets $onet
                        set onn [$onet getName]
                        if {![dict exists $visited_nets $onn]} {
                            dict set visited_nets $onn 1
                            lappend queue $onet
                        }
                        continue
                    }
                }
                set bb [$it getBBox]
                set px [expr {([$bb xMin] + [$bb xMax]) / 2}]
                set py [expr {([$bb yMin] + [$bb yMax]) / 2}]
                lappend leaf_pts [list $px $py $it]
            }
        }

        if {[llength $leaf_pts] < [expr {2 * $k}]} { continue }

        incr rep_idx
        incr rep_nets
        incr removed_old_bufs [llength $old_bufs]

        foreach p $leaf_pts { [lindex $p 2] disconnect }
        foreach b $old_bufs {
            [$b findITerm A] disconnect
            [$b findITerm X] disconnect
            odb::dbInst_destroy $b
        }
        foreach on $old_nets { odb::dbNet_destroy $on }

        set clusters [split_2d_clusters $leaf_pts $k]
        set c_num [llength $clusters]

        for {set c 0} {$c < $c_num} {incr c} {
            set grp [lindex $clusters $c]
            if {[llength $grp] == 0} { continue }
            set sx 0.0; set sy 0.0
            foreach p $grp {
                set sx [expr {$sx + [lindex $p 0]}]
                set sy [expr {$sy + [lindex $p 1]}]
            }
            set cx [expr {int(round($sx / [llength $grp]))}]
            set cy [expr {int(round($sy / [llength $grp]))}]
            lassign [clamp_bay_xy $cx $cy $dbu] cx cy
            if {$c == 0} {
                if {$orig_mname ne "sky130_fd_sc_hd__dfrtp_4"} {
                    replace_cell [$orig_ff getName] sky130_fd_sc_hd__dfrtp_4
                }
                $orig_ff setOrigin $cx $cy
                $orig_ff setOrient R0
                $orig_ff setPlacementStatus PLACED
                foreach p $grp { [lindex $p 2] connect $root_net }
            } else {
                set cname "ffrep_${rep_idx}_c${c}"
                set nname "ffrep_${rep_idx}_n${c}"
                set cinst [odb::dbInst_create $block $m_ff4 $cname]
                set cnet  [odb::dbNet_create $block $nname]
                $cinst setOrigin $cx $cy
                $cinst setOrient R0
                $cinst setPlacementStatus PLACED
                [$cinst findITerm CLK]     connect $clk_net
                [$cinst findITerm D]       connect $d_net
                [$cinst findITerm RESET_B] connect $rst_net
                [$cinst findITerm Q]       connect $cnet
                foreach p $grp { [lindex $p 2] connect $cnet }
                incr added_clones
            }
        }
        puts [format "  FF_REPLICATED %-48s k=%d leaves=%4d old_bufs=%3d" $nn $k [llength $leaf_pts] [llength $old_bufs]]
    }
    puts [format "REPLICATED_BROADCAST_FFS: nets=%d added_clones=%d removed_old_bufs=%d" $rep_nets $added_clones $removed_old_bufs]
    estimate_parasitics -placement
    safe_repair_design -slew_margin 10 -cap_margin 20
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
}

# Clock buffers for the weight gates whose 16 flops sit too far apart to be driven directly: one clkbuf_8 in
# the middle of each cluster, and for the longest reach a clkbuf_16 right behind the gate to drive them.
# They switch only while weights are being loaded.
proc buffer_spread_gated_nets {} {
    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set master [$db findMaster sky130_fd_sc_hd__clkbuf_8]
    set root_master [$db findMaster sky130_fd_sc_hd__clkbuf_16]
    set gates {}
    foreach inst [$block getInsts] {
        if {[string match *u_w_icg* [$inst getName]]} { lappend gates $inst }
    }
    set idx 0; set added 0
    foreach inst $gates {
        set net [[$inst findITerm GCLK] getNet]
        set bb [$net getTermBBox]
        set span [expr {([$bb xMax] - [$bb xMin] + [$bb yMax] - [$bb yMin]) / $dbu}]
        set k [expr {$span > 900.0 ? 4 : ($span > 500.0 ? 2 : 0)}]
        if {$k == 0} { continue }
        set pts {}
        foreach it [$net getITerms] {
            if {![$it isInputSignal]} { continue }
            set b [$it getBBox]
            lappend pts [list [expr {([$b xMin] + [$b xMax]) / 2}] [expr {([$b yMin] + [$b yMax]) / 2}] $it]
        }
        incr idx
        if {$span > 700.0} {
            set gb [$inst getBBox]
            set rinst [odb::dbInst_create $block $root_master "clkbuf_wicg_${idx}_r"]
            set rnet  [odb::dbNet_create $block "wicg_net_${idx}_r"]
            $rnet setSigType CLOCK
            $rinst setOrigin [$gb xMax] [$gb yMin]
            $rinst setOrient R0
            $rinst setPlacementStatus PLACED
            [$rinst findITerm A] connect $net
            [$rinst findITerm X] connect $rnet
            set net $rnet
            incr added
        }
        set c 0
        foreach grp [split_2d_clusters $pts $k] {
            set sx 0; set sy 0
            foreach p $grp { incr sx [lindex $p 0]; incr sy [lindex $p 1] }
            lassign [clamp_bay_xy [expr {$sx / [llength $grp]}] [expr {$sy / [llength $grp]}] $dbu] cx cy
            set binst [odb::dbInst_create $block $master "clkbuf_wicg_${idx}_${c}"]
            set bnet  [odb::dbNet_create $block "wicg_net_${idx}_${c}"]
            $bnet setSigType CLOCK
            $binst setOrigin $cx $cy
            $binst setOrient R0
            $binst setPlacementStatus PLACED
            foreach p $grp { [lindex $p 2] disconnect; [lindex $p 2] connect $bnet }
            [$binst findITerm A] connect $net
            [$binst findITerm X] connect $bnet
            incr c; incr added
        }
    }
    puts "BUFFERED_SPREAD_GATED_NETS: gates=[llength $gates] split=$idx buffers=$added"
}

# 3. Apply calibrated Sky130A max RC + OpenRAM SS derate (1.35x late / 0.90x early)
source $PNR/pnr_rc_cal.tcl
apply_sky130_max_rc
source $PNR/openram_derate.tcl
apply_openram_ss_derate

if {!$reuse_pre && !$reuse_gpl} {
    puts "=== GLOBAL PLACEMENT (2600x2600 compact die, density=0.48, pad=2) ==="
    global_placement -density 0.48 -pad_left 2 -pad_right 2 -routability_driven -routability_target_rc_metric 1.00 -routability_inflation_ratio_coef 2.5
    write_db $WORK/02_gpl.odb
}

if {!$reuse_pre} {
    puts "=== PRE-CTS DRV REPAIR ==="
    estimate_parasitics -placement
    safe_repair_design -slew_margin 10 -cap_margin 20

    puts "=== PRE-CTS DETAILED PLACEMENT ==="
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
    write_db $WORK/02_pre_cts.odb
}

puts "=== PRE-CTS SPATIAL REGISTER REPLICATION (11 BROADCAST CONTROL FFS) ==="
replicate_broadcast_ffs

# 4. Top-Level Clock Tree Synthesis (CTS) for clk & gated u_quiet_icg/1024 ICG trees
puts "=== CLOCK TREE SYNTHESIS ==="
# Newer OpenROAD versions copy each clock gate once per sink cluster (1,024 -> 7,056). The copies sit on the part
# of the clock that never stops and raise its load from 37 to 95 pF. Each weight gate drives only 16 flops, so
# leave those nets without a tree. buffer_spread_gated_nets handles the ones whose flops sit far apart.
set gated_nets {}
foreach p [get_pins -of_objects [get_cells -hier *u_w_icg*] -filter "name == GCLK"] {
    lappend gated_nets [get_nets -of_objects $p]
}
if {[llength $gated_nets] != 1024} {
    puts "ERROR: Expected 1024 weight clock gates, found [llength $gated_nets]!"
    exit 1
}
set_cts_config -skip_nets $gated_nets
clock_tree_synthesis \
    -root_buf sky130_fd_sc_hd__clkbuf_16 \
    -buf_list {sky130_fd_sc_hd__clkbuf_8 sky130_fd_sc_hd__clkbuf_16} \
    -sink_clustering_enable \
    -sink_clustering_size 14 \
    -sink_clustering_max_diameter 80

set_propagated_clock [all_clocks]
repair_clock_nets
buffer_spread_gated_nets
set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
detailed_placement
check_placement -verbose
estimate_parasitics -placement

# Verify clock propagation to key endpoints (macros + u_quiet_icg/GCLK)
puts "=== CLOCK PROPAGATION VERIFICATION ==="
foreach p {u_core/clk u_sfu/clk u_dma/clk u_imem_b0/clk0} {
    set pin [get_pins -quiet $p]
    if {[llength $pin] == 0} {
        puts "ERROR: Clock pin $p not found!"
        exit 1
    }
    set arr [get_property [lindex $pin 0] arrival_max_rise]
    puts [format "  CLK_ARRIVAL %-20s : %s ns" $p $arr]
}
set icg_pin [get_pins -of_objects [get_cells -quiet *quiet_icg*] -filter "name == GCLK"]
if {[llength $icg_pin] == 0} {
    puts "ERROR: u_quiet_icg/GCLK pin not found!"
    exit 1
}
foreach ip $icg_pin {
    puts [format "  ICG_ARRIVAL %-30s : %s ns" [get_full_name $ip] [get_property $ip arrival_max_rise]]
}
puts [format "  ICG_CELL_COUNT (dlclkp_4)          : %d" [llength [get_cells -quiet -filter {ref_name == sky130_fd_sc_hd__dlclkp_4}]]]

# 5. Post-CTS Setup & SS-Corner Hold Timing Closure (28.0 ns + OpenRAM 1.35x derating)
puts "=== POST-CTS SETUP & SS-HOLD TIMING REPAIR (SS) ==="
report_clock_skew -setup
report_clock_skew -hold
puts "--- Pre-repair SS WNS/TNS/Hold ---"
report_worst_slack -max
report_tns
report_worst_slack -min

# Post-CTS DRV + Setup + SS-Hold + Post-DPL Incremental Setup Closure
safe_repair_design -slew_margin 10 -cap_margin 20
polish_drv "postcts_a"
repair_timing -setup -setup_margin 0.70
repair_timing -hold  -hold_margin 0.20 -max_buffer_percent 15
safe_repair_design -slew_margin 10 -cap_margin 20
polish_drv "postcts_b"
repair_timing -setup -setup_margin 0.60
safe_repair_design -slew_margin 10 -cap_margin 20
set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
detailed_placement
check_placement -verbose
estimate_parasitics -placement
# Incremental post-DPL setup, hold & DRV closure so legalization never leaves negative WNS or cap_v.
# Setup repair can undo a hold fix, so hold is checked here too.
for {set ptouch 1} {$ptouch <= 3} {incr ptouch} {
    set hold_now [sta::worst_slack -min]
    if {[sta::worst_slack -max] >= 0.15 && $hold_now >= 0.05 && [sta::max_capacitance_violation_count] == 0 && [sta::max_fanout_violation_count] == 0} {
        break
    }
    puts "TOUCHUP $ptouch: setup [sta::worst_slack -max] hold $hold_now"
    if {[sta::worst_slack -max] < 0.35} { repair_timing -setup -setup_margin 0.35 }
    if {$hold_now < 0.05} { repair_timing -hold -hold_margin 0.15 }
    safe_repair_design -slew_margin 10 -cap_margin 20
    polish_drv "postdpl_${ptouch}"
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
    estimate_parasitics -placement
}
puts "--- Post-repair SS WNS/TNS/Hold ---"
report_worst_slack -max
report_tns
report_worst_slack -min
report_check_types -max_capacitance -max_fanout -violators

set wns_ss   [sta::worst_slack -max]
set hold_ss  [sta::worst_slack -min]
set cap_v    [sta::max_capacitance_violation_count]
set slew_v   [sta::max_slew_violation_count]
set fan_v    [sta::max_fanout_violation_count]
puts [format "STAGE2A_SS_SUMMARY: wns=%.4f ns hold_ss=%.4f ns raw_slew_v=%d cap_v=%d fan_v=%d" $wns_ss $hold_ss $slew_v $cap_v $fan_v]
puts [format "STAGE2A_INST_SUMMARY: total=%d buf_all=%d place=%d wire=%d rebuffer=%d hold=%d" \
    [llength [get_cells *]] \
    [llength [get_cells -quiet -filter {ref_name =~ *buf*}]] \
    [llength [get_cells -quiet place*]] \
    [llength [get_cells -quiet wire*]] \
    [llength [get_cells -quiet rebuffer*]] \
    [llength [get_cells -quiet hold*]]]

puts "=== KEY DIAGNOSTIC CHECKS ==="
set icg_gate_pins [get_pins -of_objects [get_cells -quiet *quiet_icg*] -filter "name == GATE"]
if {[llength $icg_gate_pins] > 0} {
    puts "--- u_quiet_icg GATE setup & hold ---"
    report_checks -to $icg_gate_pins -path_delay max -fields {slew cap input_pins fanout} -digits 4 -group_path_count 1
    report_checks -to $icg_gate_pins -path_delay min -fields {slew cap input_pins fanout} -digits 4 -group_path_count 1
}
set macro_cells [get_cells -quiet {u_imem* u_dmem* u_spad* u_core u_sfu u_dma}]
if {[llength $macro_cells] > 0} {
    puts "--- Worst setup path touching any macro ---"
    if {[catch {report_checks -through $macro_cells -path_delay max -fields {slew cap input_pins fanout} -digits 4 -group_path_count 1} merr]} {
        puts "NOTE: macro report_checks: $merr"
    }
}

write_db $WORK/02_cts_ss.odb
if {$wns_ss < 0.0 || $hold_ss < 0.0 || $cap_v > 0 || $fan_v > 0} {
    puts "ERROR: Stage 2a SS gate failed (wns=$wns_ss hold_ss=$hold_ss cap_v=$cap_v fan_v=$fan_v)!"
    exit 1
}

puts "PNR_STAGE2A_PLACE_CTS_SS PASSED (saved $WORK/02_cts_ss.odb)!"
exit
