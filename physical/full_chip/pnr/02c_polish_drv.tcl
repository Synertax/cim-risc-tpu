# =============================================================================
# Stage 2c: Targeted Post-CTS DRV Polish (SS Corner + OpenRAM Derate)
#           Fixes any residual max_capacitance or slew > 1.15 ns nets,
#           clamps any inserted buffer out of North Analog Bay, re-legalizes.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
# A locked (dont_touch) cell cannot be reconnected, so its net can only be helped by a stronger driver.
proc has_locked_load {iterms} {
    foreach it $iterms { if {[[$it getInst] isDoNotTouch]} { return 1 } }
    return 0
}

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

puts "=== PRE-POLISH SS AUDIT ==="
report_worst_slack -max
report_tns
puts "pre_cap_v=[sta::max_capacitance_violation_count] pre_fan_v=[sta::max_fanout_violation_count]"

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

set total_changed 0
set buf16_master [$db findMaster sky130_fd_sc_hd__buf_16]
set minx [expr {int(round(60.0 * $dbu))}]
set maxx [expr {int(round(2540.0 * $dbu))}]
set miny [expr {int(round(60.0 * $dbu))}]
set maxy [expr {int(round(2540.0 * $dbu))}]
for {set pass 1} {$pass <= 4} {incr pass} {
    estimate_parasitics -placement
    # Asking for the worst slack updates all delays. Without it the edge times below are those of the last pass.
    sta::worst_slack -max
    set fix_nets {}
    set fixed_set [dict create]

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
                    dict set fixed_set $nname "slew=$sm"
                    lappend fix_nets $nname
                }
            }
        }
    }

    report_check_types -max_capacitance -violators > /tmp/cap_viol_2c_v2.rpt
    set fp [open /tmp/cap_viol_2c_v2.rpt r]
    while {[gets $fp line] >= 0} {
        if {[regexp {^\s*(\S+)\s+[0-9.]+\s+[0-9.]+\s+-[0-9.]+\s+\(VIOLATED\)} $line -> pname]} {
            set p [get_pins -quiet $pname]
            if {[llength $p] > 0} {
                set net [get_nets -of_objects $p]
                if {[llength $net] > 0} {
                    set nname [get_full_name $net]
                    if {![dict exists $fixed_set $nname]} {
                        dict set fixed_set $nname "cap_viol"
                        lappend fix_nets $nname
                    }
                }
            }
        }
    }
    close $fp
    file delete -force /tmp/cap_viol_2c_v2.rpt

    puts "PASS $pass: FOUND [llength $fix_nets] NETS FOR TARGETED DRV POLISH:"
    if {[llength $fix_nets] == 0} { break }
    set buf_idx 0
    set changed 0
    foreach nname $fix_nets {
        set reason [dict get $fixed_set $nname]
        set db_net [find_net $nname]
        if {$db_net eq "NULL"} { continue }
        # A buffer in one clock branch shifts the clock behind it. Stage 2b2 splits slow clock nets instead.
        if {[$db_net getSigType] eq "CLOCK"} { continue }
        set drv_iterm "NULL"
        set load_iterms {}
        foreach it [$db_net getITerms] {
            if {[$it isOutputSignal]} {
                set drv_iterm $it
            } elseif {[$it isInputSignal]} {
                lappend load_iterms $it
            }
        }
        if {$drv_iterm eq "NULL"} { continue }
        set drv_inst [$drv_iterm getInst]
        set drv_mname [[$drv_inst getMaster] getName]
        set drv_name [$drv_inst getName]
        if {[string match "*u_pre_root_buf*" $drv_name]} { continue }
        puts [format "  POLISH net=%s reason=%s drv=%s (%s) loads=%d" $nname $reason $drv_name $drv_mname [llength $load_iterms]]

        if {[regexp {^(sky130_fd_sc_hd__(?:clk)?buf)_([2468])$} $drv_mname -> base s]} {
            set nxt [expr {$s < 8 ? "${base}_8" : "${base}_16"}]
            if {[$db findMaster $nxt] ne "NULL"} {
                replace_cell $drv_name $nxt
                puts "    -> upsized $drv_name to $nxt"
                incr changed
                continue
            }
        } elseif {[regexp {^(sky130_fd_sc_hd__[a-z0-9]+)_([12])$} $drv_mname -> base drv_str]} {
            set try4 "${base}_4"
            set try2 "${base}_2"
            if {[$db findMaster $try4] ne "NULL"} {
                replace_cell $drv_name $try4
                puts "    -> upsized $drv_name to $try4"
                incr changed
                continue
            } elseif {$drv_str == 1 && [$db findMaster $try2] ne "NULL"} {
                replace_cell $drv_name $try2
                puts "    -> upsized $drv_name to $try2"
                incr changed
                continue
            }
        }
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

        incr buf_idx
        set bname "drv_polish_p${pass}_buf_${buf_idx}"
        set new_net_name "drv_polish_p${pass}_net_${buf_idx}"
        set new_net [odb::dbNet_create $block $new_net_name]
        set binst [odb::dbInst_create $block $buf16_master $bname]
        $binst setOrigin $px $py
        $binst setOrient R0
        $binst setPlacementStatus PLACED
        foreach lit $target_loads {
            $lit disconnect
            $lit connect $new_net
        }
        [$binst findITerm A] connect $db_net
        [$binst findITerm X] connect $new_net
        incr changed
        puts [format "    -> inserted %s (buf_16) at midpoint (%.1f, %.1f) for %d/%d loads" \
            $bname [expr {$px/$dbu}] [expr {$py/$dbu}] [llength $target_loads] [llength $load_iterms]]
    }
    incr total_changed $changed
    if {$changed == 0} { break }
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
}

proc count_bay_overlaps {block dbu} {
    set bay_ov 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} {
            incr bay_ov
        }
    }
    return $bay_ov
}

estimate_parasitics -placement
if {[sta::worst_slack -max] < 0.0} {
    puts "=== POST-POLISH SETUP GUARD TRIGGERED (WNS < 0) ==="
    repair_timing -setup -setup_margin 0.20 -skip_buffering
    set_placement_padding -global -left 1 -right 1; set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
    detailed_placement
    check_placement -verbose
    estimate_parasitics -placement
}

# Check North Analog Bay cell overlap after polish & optional setup guard
set bay_ov [count_bay_overlaps $block $dbu]
puts "BAY_CELL_OVERLAPS: $bay_ov"

puts "=== POST-POLISH SS AUDIT ==="
report_worst_slack -max
report_tns
report_check_types -max_capacitance -max_fanout -violators

set real_slew_v 0
set worst_slew 0.0
set worst_pin ""
foreach pin [get_pins -hier *] {
    set sl [get_property $pin slew_max_rise]
    set sf [get_property $pin slew_max_fall]
    if {$sl eq "" || $sf eq ""} { continue }
    set sm [expr {max($sl, $sf)}]
    if {$sm > $worst_slew} {
        set worst_slew $sm
        set worst_pin [get_full_name $pin]
    }
    if {$sm > 1.25} { incr real_slew_v }
}
set wns_ss   [sta::worst_slack -max]
set hold_ss  [sta::worst_slack -min]
set cap_v    [sta::max_capacitance_violation_count]
set fan_v    [sta::max_fanout_violation_count]
puts [format "STAGE2C_POLISH_SUMMARY: wns=%.4f ns hold_ss=%.4f ns real_slew_gt1p25=%d worst_slew=%.4f (%s) cap_v=%d fan_v=%d" \
    $wns_ss $hold_ss $real_slew_v $worst_slew $worst_pin $cap_v $fan_v]

if {$wns_ss < 0.0 || $hold_ss < 0.0 || $real_slew_v > 0 || $cap_v > 0 || $fan_v > 0 || $bay_ov > 0} {
    puts "ERROR: Residual DRV, analog bay overlap, or timing item after polish!"
    exit 1
}

write_db $WORK/02_cts.odb
puts "PNR_STAGE2C_POLISH PASSED (updated $WORK/02_cts.odb)!"
exit
