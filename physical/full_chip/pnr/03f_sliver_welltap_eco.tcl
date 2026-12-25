# =============================================================================
# Stage 3f: Post-DRT Sliver Welltap ECO on 03_drt_clean.odb (or IN_DB, if an ECO step ran in between)
#   Root cause fix for Magic DRC (nwell.4, LU.2, LU.3 in 1,261 narrow 9.66 um
#   West/East perimeter row segments where `tapcell -distance 13` inserted 0
#   welltaps): replaces each left-edge `decap_3` endcap at (x0_db, y0_db) with
#   a `sky130_fd_sc_hd__tapvpwrvgnd_1` at (x0_db + 460, y0_db) (`FIRM`) and
#   runs `filler_placement` so `fill_1` closes both adjacent 1-site slots.
#   Signal routing, buffers, logic cells, and clock tree remain untouched.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load the SS liberties and the clean detailed-routed database, still without fillers
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db [expr {[info exists ::env(IN_DB)] ? $::env(IN_DB) : "$WORK/03_drt_clean.odb"}]
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

set db [ord::get_db]
set drt_block [[$db getChip] getBlock]
set dbu_int [$drt_block getDbUnitsPerMicron]
set dbu [expr {double($dbu_int)}]
if {$dbu_int != 1000} {
    puts "ERROR: Expected dbu=1000, got $dbu_int"
    exit 1
}

set tap_master [$db findMaster "sky130_fd_sc_hd__tapvpwrvgnd_1"]
if {$tap_master eq "NULL"} {
    puts "ERROR: Master sky130_fd_sc_hd__tapvpwrvgnd_1 not found!"
    exit 1
}

# 2. Index existing tapvpwrvgnd_1 and decap_3 instances by bbox (xMin, yMin)
#    Note: For MX (FS) rows, getOrigin y differs from bbox yMin, so always index/place via bbox / setLocation!
set taps_by_y [dict create]
set decap3_by_y [dict create]
foreach inst [$drt_block getInsts] {
    set mname [[$inst getMaster] getName]
    if {$mname eq "sky130_fd_sc_hd__tapvpwrvgnd_1"} {
        set bb [$inst getBBox]
        dict lappend taps_by_y [$bb yMin] [$bb xMin]
    } elseif {$mname eq "sky130_fd_sc_hd__decap_3"} {
        set bb [$inst getBBox]
        dict lappend decap3_by_y [$bb yMin] [list [$bb xMin] $inst]
    }
}

# 3. Identify every tapless row segment chip-wide
set tapless_rows {}
foreach row [$drt_block getRows] {
    set rbb [$row getBBox]
    set x0_db [$rbb xMin]
    set y0_db [$rbb yMin]
    set x1_db [$rbb xMax]
    set y1_db [$rbb yMax]
    set ori [$row getOrient]
    set has_tap 0
    if {[dict exists $taps_by_y $y0_db]} {
        foreach tx [dict get $taps_by_y $y0_db] {
            if {$tx >= $x0_db && $tx < $x1_db} {
                set has_tap 1
                break
            }
        }
    }
    if {!$has_tap} {
        lappend tapless_rows [list $x0_db $y0_db $x1_db $y1_db $ori [$row getName]]
    }
}

puts "PRE_ECO_TAPLESS_ROWS: [llength $tapless_rows]"
if {[llength $tapless_rows] != 1261} {
    puts "ERROR: Expected 1261 tapless row segments, found [llength $tapless_rows]!"
    exit 1
}

# 4. Replace left-edge decap_3 at bbox (x0_db, y0_db) with FIRM tapvpwrvgnd_1 at (x0_db + 460, y0_db)
set inserted 0
foreach rinfo $tapless_rows {
    lassign $rinfo x0_db y0_db x1_db y1_db ori rname
    set target_inst "NULL"
    if {[dict exists $decap3_by_y $y0_db]} {
        foreach pair [dict get $decap3_by_y $y0_db] {
            lassign $pair cx cand
            if {abs($cx - $x0_db) <= 1} {
                set target_inst $cand
                break
            }
        }
    }
    if {$target_inst eq "NULL"} {
        puts "ERROR: Missing left-edge decap_3 at ($x0_db, $y0_db) in row $rname"
        exit 1
    }
    set ori_inst [$target_inst getOrient]
    odb::dbInst_destroy $target_inst
    incr inserted
    set new_tap [odb::dbInst_create $drt_block $tap_master "SLIVER_TAP_${inserted}"]
    if {$new_tap eq "NULL"} {
        puts "ERROR: Failed creating SLIVER_TAP_${inserted}"
        exit 1
    }
    $new_tap setOrient $ori_inst
    $new_tap setLocation [expr {$x0_db + 460}] $y0_db
    $new_tap setPlacementStatus FIRM
    set nbb [$new_tap getBBox]
    if {[$nbb xMin] != ($x0_db + 460) || [$nbb yMin] != $y0_db || [$nbb yMax] != $y1_db} {
        puts "ERROR: SLIVER_TAP_${inserted} bbox mismatch ([$nbb xMin],[$nbb yMin],[$nbb yMax]) vs expected ([expr {$x0_db + 460}],$y0_db,$y1_db)!"
        exit 1
    }
}

puts "SLIVER_TAPS_INSERTED: $inserted"
global_connect
check_placement -verbose

# 5. Run Filler / Decap Placement (places fill_1 at x0_db and x0_db + 920 beside each SLIVER_TAP_*)
puts "=== DECAP & FILLER PLACEMENT (POST SLIVER WELLTAP ECO) ==="
filler_placement {
    sky130_fd_sc_hd__decap_12
    sky130_fd_sc_hd__decap_8
    sky130_fd_sc_hd__decap_6
    sky130_fd_sc_hd__decap_4
    sky130_fd_sc_hd__fill_8
    sky130_fd_sc_hd__fill_4
    sky130_fd_sc_hd__fill_2
    sky130_fd_sc_hd__fill_1
}
global_connect
check_placement -verbose

# 6. Full Post-ECO Chip-Wide Audits: Tapless Rows, Met5 Signals, DRT DRC, Analog Bay, PG Connectivity, Antennas
set taps_post_by_y [dict create]
foreach inst [$drt_block getInsts] {
    if {[[$inst getMaster] getName] eq "sky130_fd_sc_hd__tapvpwrvgnd_1"} {
        set bb [$inst getBBox]
        dict lappend taps_post_by_y [$bb yMin] [$bb xMin]
    }
}
set post_tapless 0
foreach row [$drt_block getRows] {
    set rbb [$row getBBox]
    set x0_db [$rbb xMin]
    set y0_db [$rbb yMin]
    set x1_db [$rbb xMax]
    set has_tap 0
    if {[dict exists $taps_post_by_y $y0_db]} {
        foreach tx [dict get $taps_post_by_y $y0_db] {
            if {$tx >= $x0_db && $tx < $x1_db} {
                set has_tap 1
                break
            }
        }
    }
    if {!$has_tap} { incr post_tapless }
}

set dec [odb::new_dbWireDecoder]
set met5_sig_shapes 0
foreach net [$drt_block getNets] {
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

set drt_drc_cnt 0
if {[file exists $WORK/drt.drc]} {
    set fp_drc [open $WORK/drt.drc r]
    while {[gets $fp_drc ln] >= 0} {
        if {[string match "*violation type:*" $ln]} { incr drt_drc_cnt }
    }
    close $fp_drc
}

set total_decap 0
set analog_decap 0
set analog_decap_ff 0.0
set bay_ov 0
set unconn_pg 0
set unconn_examples {}
foreach inst [$drt_block getInsts] {
    set m [$inst getMaster]
    set mname [$m getName]
    set mtype [$m getType]
    if {$mtype ne "BLOCK"} {
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} {
            incr bay_ov
        }
        if {[string match "sky130_fd_sc_hd__decap_*" $mname]} {
            incr total_decap
            if {$cy0 >= 2000.0} {
                incr analog_decap
                if {[regexp {decap_(\d+)} $mname -> mult]} {
                    set analog_decap_ff [expr {$analog_decap_ff + $mult * 1.8}]
                }
            }
        }
    }
    set pg_bad 0
    foreach it [$inst getITerms] {
        set mt [$it getMTerm]
        set st [$mt getSigType]
        if {$st eq "POWER" || $st eq "GROUND"} {
            set pnet [$it getNet]
            if {$pnet eq "NULL"} {
                set pg_bad 1
                break
            }
            set pname [$pnet getName]
            if {$mname eq "cim_bank_16x4"} {
                if {($st eq "POWER" && $pname ne "AVDD") || ($st eq "GROUND" && $pname ne "AVSS")} {
                    set pg_bad 1
                    break
                }
            } else {
                if {($st eq "POWER" && $pname ne "VPWR") || ($st eq "GROUND" && $pname ne "VGND")} {
                    set pg_bad 1
                    break
                }
            }
        }
    }
    if {$pg_bad} {
        incr unconn_pg
        if {[llength $unconn_examples] < 10} {
            lappend unconn_examples "[$inst getName] ($mname)"
        }
    }
}

set ant_post_fill [check_antennas -report_file $WORK/antenna.rpt]
set ant_pin_v 0
if {[file exists $WORK/antenna.rpt]} {
    set fp_ant [open $WORK/antenna.rpt r]
    while {[gets $fp_ant ln] >= 0} {
        if {[string match "*VIOLATED*" $ln] || [regexp -nocase {pin\s+violations:\s*([1-9][0-9]*)} $ln]} {
            incr ant_pin_v
        }
    }
    close $fp_ant
}
set diode_cnt [llength [get_cells -quiet -filter {ref_name == sky130_fd_sc_hd__diode_2}]]

puts "TAPLESS_ROW_SEGMENTS: $post_tapless"
puts "DRT_MET5_SIGNAL_SHAPES: $met5_sig_shapes"
puts "DRT_DRC_VIOLATIONS: $drt_drc_cnt"
puts [format "DECAP_SUMMARY: total_decap_cells=%d analog_zone_decap_cells=%d est_analog_zone_decap_pF=%.2f" \
    $total_decap $analog_decap [expr {$analog_decap_ff / 1000.0}]]
puts "ANTENNA_DIODE_2_COUNT: $diode_cnt"
puts "BAY_CELL_OVERLAPS: $bay_ov"
puts "UNCONNECTED_PG_CELLS: $unconn_pg"
if {$unconn_pg > 0} { puts "UNCONNECTED_PG_EXAMPLES: $unconn_examples" }
puts "POST_FILLER_ANTENNA_NETS: $ant_post_fill"
puts "POST_DRT_ANTENNA_RPT_VIOL_LINES: $ant_pin_v"

if {$post_tapless > 0 || $met5_sig_shapes > 0 || $drt_drc_cnt > 0 || $ant_post_fill > 0 || $ant_pin_v > 0 || $bay_ov > 0 || $unconn_pg > 0} {
    puts "ERROR: Stage 3f sliver welltap ECO signoff gate failed!"
    exit 1
}

# 7. Export updated DB, DEF, Phys Netlist, PG Netlist (.pnl.v), and Filler-Free Functional Netlist (.nl.v)
write_db $WORK/03_routed.odb
write_def $WORK/cim_soc_top_pnr.def
write_verilog $WORK/cim_soc_top_pnr.phys.nl.v
write_verilog -include_pwr_gnd -remove_cells {
    sky130_fd_sc_hd__fill_1
    sky130_fd_sc_hd__fill_2
    sky130_fd_sc_hd__fill_4
    sky130_fd_sc_hd__fill_8
    sky130_fd_sc_hd__tapvpwrvgnd_1
} $WORK/cim_soc_top_pnr.pnl.v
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
} $WORK/cim_soc_top_pnr.nl.v

puts "PNR_STAGE3F_SLIVER_WELLTAP_ECO PASSED!"
exit
