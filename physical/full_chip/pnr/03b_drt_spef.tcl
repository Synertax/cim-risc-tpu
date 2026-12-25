# =============================================================================
# Stage 3b: Multi-Threaded Detailed Route (met1-met4 only, met5 100% pure PDN),
#           Automated Post-DRT 0-Antenna Closure Loop, Decap/Filler Insertion,
#           Full PG & Bay Integrity Audits, and Export DB/DEF/Netlists (.nl.v/.pnl.v)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count [expr {[info exists ::env(THREADS)] ? $::env(THREADS) : 12}]

# 1. Load SS libraries (SFU v10!)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

set in_grt_db [expr {[info exists ::env(IN_GRT_DB)] && $::env(IN_GRT_DB) ne "" ? $::env(IN_GRT_DB) : "$WORK/03_grt.odb"}]
set skip_pre_ant [expr {[info exists ::env(SKIP_PRE_ANT)] && $::env(SKIP_PRE_ANT) eq "1"}]
set raw_out_db [expr {$skip_pre_ant ? "$WORK/03_drt_eco_raw.odb" : "$WORK/03_drt_ant_raw.odb"}]
set reuse_drt [expr {[info exists ::env(REUSE_DRT_RAW)] && $::env(REUSE_DRT_RAW) eq "1" && [file exists $raw_out_db]}]
proc rename_existing_antenna_diodes {} {
    set cur_blk [[[ord::get_db] getChip] getBlock]
    set ren_ant 0
    foreach a_ins [$cur_blk getInsts] {
        set aname [$a_ins getName]
        if {[string match "ANTENNA_*" $aname]} {
            set new_aname "PRE_ANT_0_[string range $aname 8 end]"
            while {[$cur_blk findInst $new_aname] ne "NULL"} {
                set new_aname "${new_aname}_x"
            }
            $a_ins rename $new_aname
            incr ren_ant
        }
    }
    if {$ren_ant > 0} { puts "RENAMED_EXISTING_ANTENNA_DIODES: $ren_ant (prefix PRE_ANT_0_)" }
}

if {$reuse_drt} {
    puts "=== REUSING SAVED DETAILED-ROUTED DB ($raw_out_db) ==="
    read_db $raw_out_db
    rename_existing_antenna_diodes
    read_sdc $PNR/cim_soc_top_pnr.sdc
    set_propagated_clock [all_clocks]
    global_connect
    set_routing_layers -signal met1-met4 -clock met2-met4
    set_macro_extension 0
    set_global_routing_layer_adjustment met1 0.15
    set_global_routing_layer_adjustment met2 0.04
    set_global_routing_layer_adjustment met3 0.00
    set_global_routing_layer_adjustment met4 0.00
} else {
    puts "=== LOADING GRT DB ($in_grt_db) ==="
    read_db $in_grt_db
    if {$skip_pre_ant} { rename_existing_antenna_diodes }
    read_sdc $PNR/cim_soc_top_pnr.sdc
    set_propagated_clock [all_clocks]

    set db [ord::get_db]
    set block [[$db getChip] getBlock]
    set buf8_master [$db findMaster sky130_fd_sc_hd__buf_8]
    set swapped 0
    foreach inst [$block getInsts] {
        set mname [[$inst getMaster] getName]
        if {[string match "sky130_fd_sc_hd__probe*_p_8" $mname]} {
            $inst swapMaster $buf8_master
            incr swapped
        }
    }
    puts "SWAPPED_PROBE_P_8_TO_BUF_8: $swapped"

    global_connect
    set_routing_layers -signal met1-met4 -clock met2-met4
    if {!$skip_pre_ant} {
        set_macro_extension 0
        set_global_routing_layer_adjustment met1 0.15
        set_global_routing_layer_adjustment met2 0.04
        set_global_routing_layer_adjustment met3 0.00
        set_global_routing_layer_adjustment met4 0.00
        puts "=== PRE-DRT ANTENNA REPAIR (jumpers + diodes on GRT guides) ==="
        set pre_ant_diodes [repair_antennas sky130_fd_sc_hd__diode_2 -iterations 3 -ratio_margin 10 -allow_congestion]
        global_connect
        check_placement -verbose
        set pre_ant_rem [check_antennas]
        puts "PRE_DRT_ANTENNA_REPAIR: diodes=$pre_ant_diodes remaining_nets=$pre_ant_rem"
        write_db $WORK/03_grt_ant.odb
    } else {
        puts "=== SKIP_PRE_ANT=1 (using already-antenna-closed GRT ECO DB) ==="
    }

    puts "=== DETAILED ROUTING (met1-met4 only, met5 100% pure PDN) ==="
    detailed_route \
        -output_drc $WORK/drt.drc \
        -drc_report_iter_step 4 \
        -droute_end_iter 64 \
        -or_seed 42 \
        -save_guide_updates \
        -verbose 1

    write_db $raw_out_db
}

# 2. Automated Post-DRT 0-Antenna Closure Loop (strictly BEFORE filler_placement!)
#    Adding diodes moves wires, and some of the moved wires break the rule themselves. Each round leaves about a tenth
#    to a third of the nets. The state is saved after each round, and REUSE_DRT_RAW=1 continues from there.
set ant_v [check_antennas -report_file $WORK/antenna.rpt]
puts "POST_DRT_ANTENNA_INITIAL: violating_nets=$ant_v"
for {set aiter 1} {$aiter <= 10 && $ant_v > 0} {incr aiter} {
    set margin [expr {$aiter == 1 ? 5 : 10}]
    puts "=== POST-DRT ANTENNA ECO ITER $aiter (violating_nets=$ant_v, ratio_margin=$margin) ==="
    repair_antennas sky130_fd_sc_hd__diode_2 -iterations 1 -ratio_margin $margin -allow_congestion
    global_connect
    check_placement -verbose
    set_routing_layers -signal met1-met4 -clock met2-met4
    detailed_route \
        -output_drc $WORK/drt.drc \
        -drc_report_iter_step 4 \
        -droute_end_iter 64 \
        -or_seed 42 \
        -verbose 1
    set ant_v [check_antennas -report_file $WORK/antenna.rpt]
    puts "POST_DRT_ANTENNA_ITER_${aiter}: violating_nets=$ant_v"
    write_db $raw_out_db
}
if {$ant_v == 0} {
    write_db $WORK/03_drt_clean.odb
}

# 3. Pre-Filler DRT, Met5-Signal, Antenna-Pin, and North Analog Bay Audit
set drt_block [[[ord::get_db] getChip] getBlock]
set dbu [expr {double([$drt_block getDbUnitsPerMicron])}]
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
puts "DRT_MET5_SIGNAL_SHAPES: $met5_sig_shapes"
puts "DRT_DRC_VIOLATIONS: $drt_drc_cnt"
puts "POST_DRT_ANTENNA_NETS: $ant_v"
puts "POST_DRT_ANTENNA_RPT_VIOL_LINES: $ant_pin_v"
puts "ANTENNA_DIODE_2_COUNT: $diode_cnt"

# 4. Decap & Filler Insertion
puts "=== DECAP & FILLER PLACEMENT ==="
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

# 5. Full PG Connectivity Audit, Analog Bay Overlap Check, Decap Summary, & Post-Filler Antenna Confirm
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
puts [format "DECAP_SUMMARY: total_decap_cells=%d analog_zone_decap_cells=%d est_analog_zone_decap_pF=%.2f" \
    $total_decap $analog_decap [expr {$analog_decap_ff / 1000.0}]]
puts "BAY_CELL_OVERLAPS: $bay_ov"
puts "UNCONNECTED_PG_CELLS: $unconn_pg"
if {$unconn_pg > 0} { puts "UNCONNECTED_PG_EXAMPLES: $unconn_examples" }
puts "POST_FILLER_ANTENNA_NETS: $ant_post_fill"

# 6. Export DB, DEF, Phys Netlist, Power/Ground Netlist (.pnl.v), and Filler-Free Functional Netlist (.nl.v, keeping diode_2!)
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

if {$met5_sig_shapes > 0 || $drt_drc_cnt > 0 || $ant_v > 0 || $ant_post_fill > 0 || $ant_pin_v > 0 || $bay_ov > 0 || $unconn_pg > 0} {
    puts "ERROR: Stage 3b hard signoff gate failed! met5=$met5_sig_shapes drc=$drt_drc_cnt ant=$ant_v/$ant_post_fill ant_pins=$ant_pin_v bay=$bay_ov unconn_pg=$unconn_pg"
    exit 1
}

puts "PNR_STAGE3B_DRT_FILL PASSED!"
exit
