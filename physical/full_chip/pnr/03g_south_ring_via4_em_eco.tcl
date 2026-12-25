# =============================================================================
# Stage 3g: South Core-Ring via4 EM ECO on work_v3/03_routed.odb
#   Upgrades the 4 hottest South-ring via5_6_1600_3200_2_1_1600_1600 (2-cut,
#   4.98 mA @ 90C DC limit) vias at the VPWR/VGND South ring taps under the
#   clock root / high-activity core columns to 4-cut (9.96 mA limit)
#   via5_6_3200_3200_2_2_1600_1600 vias:
#     - VPWR: (1138.62, 28.20) [was 5.144 mA = 103.3%], (1078.62, 28.20) [4.629 mA]
#     - VGND: (1135.02, 33.20) [was 5.282 mA = 106.1%], (1075.02, 33.20) [4.710 mA]
#   All stdcells, macros, signal/clock routes, and analog bay remain untouched.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load exact same SS liberties as Stage 3f and read work_v3/03_routed.odb
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $WORK/03_routed.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

set db [ord::get_db]
set tech [$db getTech]
set block [[$db getChip] getBlock]
set dbu_int [$block getDbUnitsPerMicron]
set dbu [expr {double($dbu_int)}]
if {$dbu_int != 1000} {
    puts "ERROR: Expected dbu=1000, got $dbu_int"
    exit 1
}

# 2. Locate target 4-cut block via master: via5_6_3200_3200_2_2_1600_1600
set via2x2 [$block findVia "via5_6_3200_3200_2_2_1600_1600"]
if {$via2x2 eq "NULL"} {
    puts "ERROR: Block via via5_6_3200_3200_2_2_1600_1600 not found!"
    exit 1
}

set m4_off {}
set m5_off {}
set v4_cuts 0
foreach vbox [$via2x2 getBoxes] {
    set lname [[$vbox getTechLayer] getName]
    if {$lname eq "met4"} {
        set m4_off [list [$vbox xMin] [$vbox yMin] [$vbox xMax] [$vbox yMax]]
    } elseif {$lname eq "met5"} {
        set m5_off [list [$vbox xMin] [$vbox yMin] [$vbox xMax] [$vbox yMax]]
    } elseif {$lname eq "via4"} {
        incr v4_cuts
    }
}
if {$m4_off eq "" || $m5_off eq "" || $v4_cuts != 4} {
    puts "ERROR: Unexpected boxes in via5_6_3200_3200_2_2_1600_1600 (m4=$m4_off m5=$m5_off cuts=$v4_cuts)"
    exit 1
}
puts "TARGET_VIA2X2: via5_6_3200_3200_2_2_1600_1600 cuts=$v4_cuts met4_off=$m4_off met5_off=$m5_off"

# 3. Upgrade the 4 South-ring via5_6_1600_3200_2_1_1600_1600 instances -> via2x2
set targets {
    {VPWR 1138620 28200}
    {VPWR 1078620 28200}
    {VGND 1135020 33200}
    {VGND 1075020 33200}
}

set upgraded 0
set upgraded_pads {}
foreach tgt $targets {
    lassign $tgt net_name tx_db ty_db
    set net [$block findNet $net_name]
    if {$net eq "NULL"} {
        puts "ERROR: Net $net_name not found!"
        exit 1
    }
    set found 0
    foreach swire [$net getSWires] {
        foreach sbox [list {*}[$swire getWires]] {
            if {![$sbox isVia]} { continue }
            set bvia [$sbox getBlockVia]
            if {$bvia eq "NULL"} { continue }
            if {[$bvia getName] ne "via5_6_1600_3200_2_1_1600_1600"} { continue }
            set pt [$sbox getViaXY]
            set cx [lindex $pt 0]
            set cy [lindex $pt 1]
            if {abs($cx - $tx_db) <= 10 && abs($cy - $ty_db) <= 10} {
                set stype [$sbox getWireShapeType]
                odb::dbSBox_destroy $sbox
                set new_box [odb::dbSBox_create $swire $via2x2 $cx $cy $stype]
                if {$new_box eq "NULL"} {
                    puts "ERROR: Failed creating via2x2 at ($cx, $cy) on $net_name"
                    exit 1
                }
                lassign $m4_off ox0 oy0 ox1 oy1
                set px0 [expr {$cx + $ox0}]
                set py0 [expr {$cy + $oy0}]
                set px1 [expr {$cx + $ox1}]
                set py1 [expr {$cy + $oy1}]
                lappend upgraded_pads [list $net_name $cx $cy $px0 $py0 $px1 $py1]
                puts [format "UPGRADED_VIA4 net=%-4s center=(%.2f,%.2f) met4_pad=(%.2f,%.2f)-(%.2f,%.2f) 2cuts->4cuts" \
                    $net_name [expr {$cx/$dbu}] [expr {$cy/$dbu}] \
                    [expr {$px0/$dbu}] [expr {$py0/$dbu}] [expr {$px1/$dbu}] [expr {$py1/$dbu}]]
                incr upgraded
                set found 1
                break
            }
        }
        if {$found} { break }
    }
    if {!$found} {
        puts "ERROR: Could not locate via5_6_1600_3200_2_1_1600_1600 on $net_name near ($tx_db, $ty_db)!"
        exit 1
    }
}
puts "UPGRADED_SOUTH_RING_VIA4: $upgraded"
if {$upgraded != 4} {
    puts "ERROR: Expected UPGRADED_SOUTH_RING_VIA4=4, got $upgraded"
    exit 1
}

# 4. Geometry clearance check against all signal NETS and opposite-rail SPECIALNETS on met4
proc rect_dist_dbu {ax0 ay0 ax1 ay1 bx0 by0 bx1 by1} {
    set dx [expr {max(0, max($ax0 - $bx1, $bx0 - $ax1))}]
    set dy [expr {max(0, max($ay0 - $by1, $by0 - $ay1))}]
    return [expr {hypot(double($dx), double($dy))}]
}

set min_clear_dbu 1e12
set min_clear_desc "none"
set sig_spacing_viols 0
set min_req_dbu 800.0 ;# 0.80 um (>= 2x Sky130A wide-metal met4.5b = 0.40 um)

proc check_met4_box_clearance {desc self_pg bx0 by0 bx1 by1} {
    global upgraded_pads min_clear_dbu min_clear_desc sig_spacing_viols min_req_dbu dbu
    if {$by1 < 20000 || $by0 > 45000 || $bx1 < 1060000 || $bx0 > 1155000} { return }
    foreach pad $upgraded_pads {
        lassign $pad pnet pcx pcy px0 py0 px1 py1
        if {$self_pg ne "" && $self_pg eq $pnet} { continue }
        set d [rect_dist_dbu $px0 $py0 $px1 $py1 $bx0 $by0 $bx1 $by1]
        if {$d < $min_clear_dbu} {
            set min_clear_dbu $d
            set min_clear_desc "$desc vs $pnet@($pcx,$pcy)"
        }
        if {$d < $min_req_dbu} {
            puts [format "ERROR: met4 spacing violation %.3f um < 0.800 um: %s vs %s@(%.2f,%.2f)" \
                [expr {$d/$dbu}] $desc $pnet [expr {$pcx/$dbu}] [expr {$pcy/$dbu}]]
            incr sig_spacing_viols
        }
    }
}

set pitr [odb::new_dbWirePathItr]
set wpath [odb::new_dbWirePath]
set pshape [odb::new_dbWirePathShape]
foreach net [$block getNets] {
    set wire [$net getWire]
    if {$wire eq "NULL"} { continue }
    set nname [$net getName]
    $pitr begin $wire
    while {[$pitr getNextPath $wpath]} {
        while {[$pitr getNextShape $pshape]} {
            set sh [$pshape cget -shape]
            set lay [$pshape cget -layer]
            if {$lay eq "NULL"} { continue }
            set lname [$lay getName]
            if {$lname ne "met4" && $lname ne "met5"} { continue }
            check_met4_box_clearance "signal($lname) $nname" "" \
                [$sh xMin] [$sh yMin] [$sh xMax] [$sh yMax]
        }
    }
}
odb::delete_dbWirePath $wpath
odb::delete_dbWirePathShape $pshape
odb::delete_dbWirePathItr $pitr

# Also check opposite-rail SPECIALNETS met4 shapes near the upgraded pads
foreach pg_other {VPWR VGND} {
    set snet [$block findNet $pg_other]
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            set lay [$sbox getTechLayer]
            if {$lay eq "NULL" || [$lay getName] ne "met4"} { continue }
            check_met4_box_clearance "pg $pg_other" $pg_other \
                [$sbox xMin] [$sbox yMin] [$sbox xMax] [$sbox yMax]
        }
    }
}
puts [format "SIGNAL_SPACING_VIOLS: %d (min_met4_clearance=%.3f um, %s)" \
    $sig_spacing_viols [expr {$min_clear_dbu / $dbu}] $min_clear_desc]

# 5. Digital power-grid connectivity check first (before any in-RAM obs marking)
check_power_grid -net VPWR
check_power_grid -net VGND

# 6. Re-verify Stage 3f invariants (tapless rows, met5 signal shapes, bay overlaps, PG cells)
set taps_post_by_y [dict create]
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getName] eq "sky130_fd_sc_hd__tapvpwrvgnd_1"} {
        set bb [$inst getBBox]
        dict lappend taps_post_by_y [$bb yMin] [$bb xMin]
    }
}
set post_tapless 0
foreach row [$block getRows] {
    set rbb [$row getBBox]
    set x0_db [$rbb xMin]; set y0_db [$rbb yMin]; set x1_db [$rbb xMax]
    set has_tap 0
    if {[dict exists $taps_post_by_y $y0_db]} {
        foreach tx [dict get $taps_post_by_y $y0_db] {
            if {$tx >= $x0_db && $tx < $x1_db} { set has_tap 1; break }
        }
    }
    if {!$has_tap} { incr post_tapless }
}

set dec [odb::new_dbWireDecoder]
set met5_sig_shapes 0
foreach net [$block getNets] {
    set wire [$net getWire]
    if {$wire eq "NULL"} { continue }
    $dec begin $wire
    while {1} {
        set op [$dec next]
        if {$op == $::odb::dbWireDecoder_END_DECODE} { break }
        if {$op == $::odb::dbWireDecoder_PATH || $op == $::odb::dbWireDecoder_SHORT || $op == $::odb::dbWireDecoder_VWIRE} {
            set lay [$dec getLayer]
            if {$lay ne "NULL" && [$lay getName] eq "met5"} {
                incr met5_sig_shapes
                break
            }
        }
    }
}
odb::delete_dbWireDecoder $dec

set bay_ov 0
set unconn_pg 0
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    set mname [$m getName]
    if {[$m getType] ne "BLOCK"} {
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} {
            incr bay_ov
        }
    }
    foreach it [$inst getITerms] {
        set st [[$it getMTerm] getSigType]
        if {$st eq "POWER" || $st eq "GROUND"} {
            set pnet [$it getNet]
            if {$pnet eq "NULL"} { incr unconn_pg; break }
            set pname [$pnet getName]
            if {$mname eq "cim_bank_16x4"} {
                if {($st eq "POWER" && $pname ne "AVDD") || ($st eq "GROUND" && $pname ne "AVSS")} {
                    incr unconn_pg; break
                }
            } else {
                if {($st eq "POWER" && $pname ne "VPWR") || ($st eq "GROUND" && $pname ne "VGND")} {
                    incr unconn_pg; break
                }
            }
        }
    }
}

puts "TAPLESS_ROW_SEGMENTS: $post_tapless"
puts "DRT_MET5_SIGNAL_SHAPES: $met5_sig_shapes"
puts "BAY_CELL_OVERLAPS: $bay_ov"
puts "UNCONNECTED_PG_CELLS: $unconn_pg"

if {$sig_spacing_viols > 0 || $post_tapless > 0 || $met5_sig_shapes > 0 || $bay_ov > 0 || $unconn_pg > 0} {
    puts "ERROR: Stage 3g South-ring via4 EM ECO audit failed!"
    exit 1
}

# 7. Stage clean outputs before in-RAM-only obstruction marking for AVDD/AVSS check
write_db $WORK/03_routed.odb.tmp
write_def $WORK/cim_soc_top_pnr.def.tmp
write_verilog $WORK/cim_soc_top_pnr.phys.nl.v.tmp
write_verilog -include_pwr_gnd -remove_cells {
    sky130_fd_sc_hd__fill_1
    sky130_fd_sc_hd__fill_2
    sky130_fd_sc_hd__fill_4
    sky130_fd_sc_hd__fill_8
    sky130_fd_sc_hd__tapvpwrvgnd_1
} $WORK/cim_soc_top_pnr.pnl.v.tmp
write_verilog -remove_cells {
    sky130_fd_sc_hd__fill_1
    sky130_fd_sc_hd__fill_2
    sky130_fd_sc_hd__fill_4
    sky130_fd_sc_hd__fill_8
    sky130_fd_sc_hd__decap_3
    sky130_fd_sc_hd__decap_4
    sky130_fd_sc_hd__decap_6
    sky130_fd_sc_hd__decap_8
    sky130_fd_sc_hd__decap_12
    sky130_fd_sc_hd__tapvpwrvgnd_1
} $WORK/cim_soc_top_pnr.nl.v.tmp

# In-RAM only (never saved to 03_routed.odb): mark Analog Bay met5 routing blockage
# as PG-exempt so PSM checks AVDD/AVSS connectivity cleanly, then commit outputs.
set obs_marked 0
foreach obs [$block getObstructions] {
    $obs setExceptPGNetsObstruction
    incr obs_marked
}
puts "MARKED_IN_RAM_OBS_EXCEPT_PG: $obs_marked"
check_power_grid -net AVDD
check_power_grid -net AVSS

foreach f {03_routed.odb cim_soc_top_pnr.def cim_soc_top_pnr.phys.nl.v cim_soc_top_pnr.pnl.v cim_soc_top_pnr.nl.v} {
    file rename -force "$WORK/${f}.tmp" "$WORK/${f}"
}

puts "PNR_STAGE3G_VIA4_EM_ECO PASSED!"
exit
