# =============================================================================
# Stage 3e: Post-DRT 8-Cell Size-Only ECO on 03_drt_clean_eco.odb
#   - wire3988: buf_16 -> buf_4 (eliminates +7.5 ps slew tail on net3989)
#   - gen_cim_bank[3].u_pre_bank_buf: clkbuf_4 -> clkbuf_8 (1.04 -> ~0.62 ns)
#   - 6 analog weight FFs (_164654_, _164850_, _164854_, _164659_, _164844_,
#     _164658_): dfrtp_1 -> dfrtp_2 (~1.24 -> ~0.70 ns under 2x Miller)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load SS libraries
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

# Keep 03_drt_clean_eco.odb untouched as backup
read_db $WORK/03_drt_clean_eco.odb

# Rename existing ANTENNA_* -> PRE_ANT_1_* once before any repair_antennas/detailed_route
set cur_blk [[[ord::get_db] getChip] getBlock]
set ren_ant 0
foreach a_ins [$cur_blk getInsts] {
    set aname [$a_ins getName]
    if {[string match "ANTENNA_*" $aname]} {
        set new_aname "PRE_ANT_1_[string range $aname 8 end]"
        while {[$cur_blk findInst $new_aname] ne "NULL"} {
            set new_aname "${new_aname}_x"
        }
        $a_ins rename $new_aname
        incr ren_ant
    }
}
if {$ren_ant > 0} { puts "RENAMED_EXISTING_ANTENNA_DIODES: $ren_ant (prefix PRE_ANT_1_)" }

read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]
global_connect
set_routing_layers -signal met1-met4 -clock met2-met4
set_macro_extension 0
set_global_routing_layer_adjustment met1 0.15
set_global_routing_layer_adjustment met2 0.04
set_global_routing_layer_adjustment met3 0.00
set_global_routing_layer_adjustment met4 0.00

# 2. Apply exact 8-cell size-only ECO (inside GRT incremental so guides & stale dbWires update cleanly)
puts "=== APPLYING 8-CELL SIZE-ONLY ECO ==="
global_route -start_incremental
replace_cell wire3988 sky130_fd_sc_hd__buf_4
replace_cell {u_cim_array.gen_phys_cim.u_phys_cim.gen_cim_bank[3].u_pre_bank_buf} sky130_fd_sc_hd__clkbuf_8
foreach c {_164654_ _164850_ _164854_ _164659_ _164844_ _164658_} {
    replace_cell $c sky130_fd_sc_hd__dfrtp_2
}
global_connect
detailed_placement
check_placement -verbose
global_route -end_incremental -verbose

# 3. Detailed Route + Optional Antenna Closure
file delete -force $WORK/drt.drc
set_routing_layers -signal met1-met4 -clock met2-met4
detailed_route \
    -output_drc $WORK/drt.drc \
    -drc_report_iter_step 4 \
    -droute_end_iter 64 \
    -or_seed 42 \
    -verbose 1

set ant_v [check_antennas -report_file $WORK/antenna.rpt]
puts "POST_ECO_ANTENNA_INITIAL: violating_nets=$ant_v"
for {set aiter 1} {$aiter <= 2 && $ant_v > 0} {incr aiter} {
    puts "=== POST-ECO ANTENNA ITER $aiter (violating_nets=$ant_v, ratio_margin=10) ==="
    repair_antennas sky130_fd_sc_hd__diode_2 -iterations 1 -ratio_margin 10 -allow_congestion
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
    puts "POST_ECO_ANTENNA_ITER_${aiter}: violating_nets=$ant_v"
}
if {$ant_v == 0} {
    write_db $WORK/03_drt_clean.odb
    write_db $WORK/03_drt_clean_eco2.odb
}

# 4. Pre-Filler DRT, Met5-Signal, Antenna-Pin, and North Analog Bay Audit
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

# 5. Decap & Filler Insertion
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

# 6. Full PG Connectivity Audit, Analog Bay Overlap Check, Decap Summary, & Post-Filler Antenna Confirm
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

# 7. Export DB, DEF, Phys Netlist, Power/Ground Netlist (.pnl.v), and Filler-Free Functional Netlist (.nl.v, keeping diode_2!)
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
    puts "ERROR: Stage 3e hard signoff gate failed! met5=$met5_sig_shapes drc=$drt_drc_cnt ant=$ant_v/$ant_post_fill ant_pins=$ant_pin_v bay=$bay_ov unconn_pg=$unconn_pg"
    exit 1
}

puts "PNR_STAGE3E_SIZE_ECO PASSED!"
exit
