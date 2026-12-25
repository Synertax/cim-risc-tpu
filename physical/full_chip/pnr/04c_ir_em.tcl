# =============================================================================
# Stage 4c: 4-Domain Isolated Power Grid IR-Drop & Electromigration Signoff
#   Domains: VPWR (1.95 V), VGND (0.00 V), AVDD (1.95 V), AVSS (0.00 V)
#   Load: All units busy at the fast corner, where the chip draws the most.
#         Switching from a simulation of the routed netlist (04d_sdf_gls.sh
#         power), plus the power of the three hard macros.
#   IR Threshold: 0 NaN nodes, worst IR drop < 0.080 V (5% of 1.60 V, the
#                 supply that timing is signed off at)
#   EM Threshold: Full CSV check against official Sky130A Tj=90C DC limits
#                 (sky130_fd_sc_hvl__rram__nom.tlef), segs > 0, nan=0, viols=0
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"
set EM_TLEF "$PDK/sky130_fd_sc_hvl/techlef/sky130_fd_sc_hvl__rram__nom.tlef"

set_thread_count [expr {[info exists ::env(THREADS)] ? $::env(THREADS) : 12}]

# Parse official Sky130A 90C DC EM limits directly from PDK techLEF
if {![file exists $EM_TLEF]} {
    puts "ERROR: Sky130A EM techLEF not found: $EM_TLEF"
    exit 1
}
array set dc_metal_ma_um {}
array set dc_via_ma_cut {}
set cur_lay ""
set fp_tl [open $EM_TLEF r]
while {[gets $fp_tl tl_line] >= 0} {
    set s [string trim $tl_line]
    if {[regexp {^LAYER\s+(\S+)} $s -> lnm]} {
        set cur_lay $lnm
    } elseif {[regexp {^END\s+(\S+)} $s]} {
        set cur_lay ""
    } elseif {$cur_lay ne "" && [regexp {^DCCURRENTDENSITY\s+AVERAGE\s+([0-9.eE+-]+)\s*;} $s -> val]} {
        if {[string match "met*" $cur_lay]} {
            set dc_metal_ma_um($cur_lay) [expr {double($val)}]
        } elseif {$cur_lay eq "via"} {
            set dc_via_ma_cut(via1) [expr {double($val)}]
        } elseif {[string match "via*" $cur_lay]} {
            set dc_via_ma_cut($cur_lay) [expr {double($val)}]
        }
    }
}
close $fp_tl

foreach ml {met1 met2 met3 met4 met5} {
    if {![info exists dc_metal_ma_um($ml)]} {
        puts "ERROR: Missing DCCURRENTDENSITY AVERAGE for $ml in $EM_TLEF"
        exit 1
    }
}
foreach vl {via1 via2 via3 via4} {
    if {![info exists dc_via_ma_cut($vl)]} {
        puts "ERROR: Missing DCCURRENTDENSITY AVERAGE for $vl in $EM_TLEF"
        exit 1
    }
}
puts [format "SKY130A_EM_LIMITS_90C: met1=%.2f met2=%.2f met3=%.2f met4=%.2f met5=%.2f mA/um; via1=%.2f via2=%.2f via3=%.2f via4=%.2f mA/cut (source=sky130_fd_sc_hvl__rram__nom.tlef)" \
    $dc_metal_ma_um(met1) $dc_metal_ma_um(met2) $dc_metal_ma_um(met3) $dc_metal_ma_um(met4) $dc_metal_ma_um(met5) \
    $dc_via_ma_cut(via1) $dc_via_ma_cut(via2) $dc_via_ma_cut(via3) $dc_via_ma_cut(via4)]

set VDD 1.95
set CORE_RUN "$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final"
set DMA_RUN  "$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final"
set SFU_RUN  "$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final"
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $CORE_RUN/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
read_liberty $DMA_RUN/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
read_liberty $SFU_RUN/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
read_liberty $CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib

read_db $WORK/03_routed.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]
read_spef $WORK/cim_soc_top_max.spef

# The switching of every net, from the simulation. An estimate from a switching rate at the inputs is no substitute:
# for the chip of December 2026 it gave less than half of the current.
read_vcd -scope tb_power_gls_v2/u_dut $WORK/04d_power_load.vcd
report_activity_annotation > /tmp/annotation.rpt
set fp_ann [open /tmp/annotation.rpt r]
set ann_txt [read $fp_ann]
close $fp_ann
set n_vcd 0
set n_none 0
regexp {(?n)^vcd\s+(\d+)} $ann_txt -> n_vcd
regexp {(?n)^unannotated\s+(\d+)} $ann_txt -> n_none
puts "SWITCHING_FROM_SIMULATION: pins=$n_vcd without=$n_none"
if {$n_vcd < 100 * $n_none || $n_vcd == 0} {
    puts "ERROR: the simulation covers too few pins of the netlist"
    exit 1
}
puts "=== REPORT_POWER (min_ff, $VDD V, 28.0 ns, all units busy, hard macros without power) ==="
report_power -digits 4

# The timing models of the hard macros hold no power. These figures come from their own layout runs, for the same
# clock at 1.80 V.
foreach {inst run} [list u_core $CORE_RUN u_dma $DMA_RUN u_sfu $SFU_RUN] {
    set fp_m [open $run/metrics.csv r]
    set m_txt [read $fp_m]
    close $fp_m
    if {![regexp {(?n)^power__total,([0-9.eE+-]+)} $m_txt -> watt]} {
        puts "ERROR: no power__total in $run/metrics.csv"
        exit 1
    }
    set watt [expr {$watt * ($VDD / 1.80) ** 2}]
    set_pdnsim_inst_power -inst $inst -power $watt
    puts [format "MACRO_POWER: %-6s %.2f mW at %.2f V" $inst [expr {$watt * 1000.0}] $VDD]
}

# In-RAM only (no write_db): mark Analog Bay met5 routing blockage as PG-exempt
# so PSM recognizes AVDD/AVSS met5 bay ring & straps.
set blk [[[ord::get_db] getChip] getBlock]
set obs_marked 0
foreach obs [$blk getObstructions] {
    $obs setExceptPGNetsObstruction
    incr obs_marked
}
puts "MARKED_IN_RAM_OBS_EXCEPT_PG: $obs_marked"

# Index exact SPECIALNETS wire widths & via cut counts from OpenDB
set dbu [expr {double([$blk getDbUnitsPerMicron])}]
array set min_width_um {}
set via_cuts_dict [dict create]
set indexed_vias 0
foreach net_name {VPWR VGND AVDD AVSS} {
    set snet [$blk findNet $net_name]
    if {$snet eq "NULL"} {
        puts "ERROR: Power net $net_name missing in DB!"
        exit 1
    }
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} {
                set pt [$sbox getViaXY]
                set rx [format "%.2f" [expr {[lindex $pt 0] / $dbu}]]
                set ry [format "%.2f" [expr {[lindex $pt 1] / $dbu}]]
                set bvia [$sbox getBlockVia]
                set tvia [$sbox getTechVia]
                set vboxes {}
                if {$bvia ne "NULL"} {
                    set vboxes [$bvia getBoxes]
                } elseif {$tvia ne "NULL"} {
                    set vboxes [$tvia getBoxes]
                }
                set vly ""
                set cuts 0
                foreach vbox $vboxes {
                    set lay [$vbox getTechLayer]
                    if {$lay ne "NULL" && [$lay getType] eq "CUT"} {
                        set lnm [$lay getName]
                        if {$lnm eq "via"} { set lnm "via1" }
                        set vly $lnm
                        incr cuts
                    }
                }
                if {$vly ne "" && $cuts > 0} {
                    set k "$net_name,$vly,$rx,$ry"
                    if {![dict exists $via_cuts_dict $k] || $cuts > [dict get $via_cuts_dict $k]} {
                        dict set via_cuts_dict $k $cuts
                    }
                    incr indexed_vias
                }
            } else {
                set lay [$sbox getTechLayer]
                if {$lay eq "NULL"} { continue }
                set lname [$lay getName]
                set wx [expr {([$sbox xMax] - [$sbox xMin]) / $dbu}]
                set wy [expr {([$sbox yMax] - [$sbox yMin]) / $dbu}]
                set w_um [expr {min($wx, $wy)}]
                if {$w_um > 0.0} {
                    set wk "$net_name,$lname"
                    if {![info exists min_width_um($wk)] || $w_um < $min_width_um($wk)} {
                        set min_width_um($wk) $w_um
                    }
                }
            }
        }
    }
}
puts "INDEXED_PDN_EM_GEOM: via_boxes=$indexed_vias unique_via_keys=[dict size $via_cuts_dict]"

proc via_kind_from_pair {l0 l1} {
    if {$l0 eq $l1} { return $l0 }
    if {($l0 eq "met1" && $l1 eq "met2") || ($l0 eq "met2" && $l1 eq "met1")} { return "via1" }
    if {($l0 eq "met2" && $l1 eq "met3") || ($l0 eq "met3" && $l1 eq "met2")} { return "via2" }
    if {($l0 eq "met3" && $l1 eq "met4") || ($l0 eq "met4" && $l1 eq "met3")} { return "via3" }
    if {($l0 eq "met4" && $l1 eq "met5") || ($l0 eq "met5" && $l1 eq "met4")} { return "via4" }
    return ""
}

proc lookup_via_cuts {via_cuts_dict net_name vly x0 y0 x1 y1} {
    set rx0 [format "%.2f" $x0]; set ry0 [format "%.2f" $y0]
    set rx1 [format "%.2f" $x1]; set ry1 [format "%.2f" $y1]
    foreach pair [list [list $rx0 $ry0] [list $rx1 $ry1]] {
        lassign $pair rx ry
        set k "$net_name,$vly,$rx,$ry"
        if {[dict exists $via_cuts_dict $k]} { return [dict get $via_cuts_dict $k] }
    }
    foreach pair [list [list $x0 $y0] [list $x1 $y1]] {
        lassign $pair cx cy
        foreach dx {-0.01 0.00 0.01} {
            foreach dy {-0.01 0.00 0.01} {
                set rx [format "%.2f" [expr {$cx + $dx}]]
                set ry [format "%.2f" [expr {$cy + $dy}]]
                set k "$net_name,$vly,$rx,$ry"
                if {[dict exists $via_cuts_dict $k]} { return [dict get $via_cuts_dict $k] }
            }
        }
    }
    return 0
}

set analog_load_applied 0
set bank_mw [expr {10.0 * $VDD / 4}]
set failed 0
foreach {net nom_v is_gnd} [list VPWR $VDD 0 VGND 0.00 1 AVDD $VDD 0 AVSS 0.00 1] {
    if {($net eq "AVDD" || $net eq "AVSS") && !$analog_load_applied} {
        set bank_cnt 0
        foreach inst [$blk getInsts] {
            if {[[$inst getMaster] getName] eq "cim_bank_16x4"} {
                set_pdnsim_inst_power -inst [$inst getName] -power [expr {$bank_mw / 1000.0}]
                incr bank_cnt
            }
        }
        if {$bank_cnt != 4} {
            puts "ERROR: Expected 4 cim_bank_16x4 instances for analog peak power, found $bank_cnt"
            exit 1
        }
        puts [format "ANALOG_PEAK_LOAD_APPLIED: banks=4 power_per_bank=%.3fmW total_power=%.1fmW total_current=10.0mA" $bank_mw [expr {4 * $bank_mw}]]
        set analog_load_applied 1
    }

    puts "\n=== ANALYZE_POWER_GRID net=$net nominal=${nom_v}V ==="
    set csv_path "$WORK/ir_${net}.csv"
    set em_csv   "$WORK/em_${net}.csv"
    file delete -force $csv_path $em_csv
    set_pdnsim_net_voltage -net $net -voltage $nom_v
    if {[catch {analyze_power_grid -net $net -voltage_file $csv_path -em_outfile $em_csv -enable_em} err]} {
        puts "NOTE analyze_power_grid -em_outfile fallback ($net): $err"
        analyze_power_grid -net $net -voltage_file $csv_path -enable_em
    }

    set min_v 1e9
    set max_v -1e9
    set npts 0
    set nan_pts 0
    if {[file exists $csv_path]} {
        set fp [open $csv_path r]
        set hdr 1
        while {[gets $fp line] >= 0} {
            set line [string trim $line]
            if {$line eq ""} { continue }
            if {$hdr} { set hdr 0; continue }
            set cols [split $line ","]
            set vstr [string trim [lindex $cols end]]
            if {[string match "*nan*" [string tolower $vstr]] || [string match "*inf*" [string tolower $vstr]]} {
                incr nan_pts
            } elseif {[string is double -strict $vstr]} {
                incr npts
                if {$vstr < $min_v} { set min_v $vstr }
                if {$vstr > $max_v} { set max_v $vstr }
            }
        }
        close $fp
    }
    if {$npts == 0 || $nan_pts > 0} {
        puts "ERROR: invalid voltage nodes for $net (valid=$npts nan=$nan_pts)"
        set failed 1
        continue
    }
    set drop_v [expr {$is_gnd ? ($max_v - $nom_v) : ($nom_v - $min_v)}]
    set pct    [expr {100.0 * $drop_v / $VDD}]
    puts [format "IR_SUMMARY net=%-4s nodes=%d nan=%d min_v=%.6f max_v=%.6f worst_drop_v=%.6f pct=%.3f%%" \
        $net $npts $nan_pts $min_v $max_v $drop_v $pct]

    # Full EM CSV verification against Sky130A Tj=90C DC limits
    if {![file exists $em_csv]} {
        puts "ERROR: Missing EM CSV output for $net: $em_csv"
        set failed 1
        continue
    }
    set em_segs 0
    set em_nan 0
    set em_viols 0
    set unmatched_vias 0
    set max_abs_i 0.0
    set max_util_all 0.0
    array unset lay_cnt
    array unset lay_maxi
    array unset lay_wu_i
    array unset lay_maxu
    array unset lay_lim
    array unset lay_viols
    array unset lay_worst

    set fp_em [open $em_csv r]
    set hdr_em 1
    while {[gets $fp_em ln] >= 0} {
        set ln [string trim $ln]
        if {$ln eq ""} { continue }
        if {$hdr_em} { set hdr_em 0; continue }
        set cols [split $ln ","]
        if {[llength $cols] < 7} {
            puts "ERROR: Unexpected EM CSV format in $em_csv: $ln"
            set failed 1
            break
        }
        set l0 [string trim [lindex $cols 0]]
        set x0 [expr {double([string trim [lindex $cols 1]])}]
        set y0 [expr {double([string trim [lindex $cols 2]])}]
        set l1 [string trim [lindex $cols 3]]
        set x1 [expr {double([string trim [lindex $cols 4]])}]
        set y1 [expr {double([string trim [lindex $cols 5]])}]
        set istr [string trim [lindex $cols end]]
        if {[string match "*nan*" [string tolower $istr]] || [string match "*inf*" [string tolower $istr]]} {
            incr em_nan
            continue
        }
        if {![string is double -strict $istr]} {
            puts "ERROR: Non-numeric EM current in $em_csv: $ln"
            set failed 1
            break
        }
        incr em_segs
        set ai [expr {abs(double($istr))}]
        set ima [expr {$ai * 1000.0}]
        if {$ai > $max_abs_i} { set max_abs_i $ai }

        set kind [via_kind_from_pair $l0 $l1]
        if {$kind eq ""} {
            puts "ERROR: Unknown EM layer pair ($l0 -> $l1) in $em_csv"
            set failed 1
            break
        }
        if {$l0 eq $l1} {
            if {![info exists min_width_um($net,$kind)]} {
                puts "ERROR: Missing SPECIALNETS minimum width for $net $kind"
                set failed 1
                break
            }
            set lim_ma [expr {$dc_metal_ma_um($kind) * $min_width_um($net,$kind)}]
        } else {
            set cuts [lookup_via_cuts $via_cuts_dict $net $kind $x0 $y0 $x1 $y1]
            if {$cuts <= 0} {
                incr unmatched_vias
                set cuts 1
            }
            set lim_ma [expr {$dc_via_ma_cut($kind) * $cuts}]
        }
        set util [expr {100.0 * $ima / $lim_ma}]
        if {$util > $max_util_all} { set max_util_all $util }

        if {![info exists lay_cnt($kind)]} {
            set lay_cnt($kind) 0
            set lay_maxi($kind) 0.0
            set lay_wu_i($kind) 0.0
            set lay_maxu($kind) 0.0
            set lay_lim($kind) $lim_ma
            set lay_viols($kind) 0
            set lay_worst($kind) ""
        }
        incr lay_cnt($kind)
        if {$ima > $lay_maxi($kind)} { set lay_maxi($kind) $ima }
        if {$util > $lay_maxu($kind)} {
            set lay_maxu($kind) $util
            set lay_wu_i($kind) $ima
            set lay_lim($kind) $lim_ma
            set lay_worst($kind) [format "(%.2f,%.2f)-(%.2f,%.2f)" $x0 $y0 $x1 $y1]
        }
        if {$util > 100.0} {
            incr lay_viols($kind)
            incr em_viols
        }
    }
    close $fp_em

    foreach kind [lsort [array names lay_cnt]] {
        puts [format "EM_LAYER net=%-4s layer=%-4s segs=%6d max_i_mA=%8.4f worst_util_i_mA=%8.4f limit_mA=%7.4f max_util_pct=%6.2f%% viols=%3d worst=%s" \
            $net $kind $lay_cnt($kind) $lay_maxi($kind) $lay_wu_i($kind) $lay_lim($kind) $lay_maxu($kind) $lay_viols($kind) $lay_worst($kind)]
    }
    puts [format "EM_SUMMARY net=%-4s segs=%d nan=%d viols=%d max_abs_current_A=%.6e max_util_pct=%.2f%% unmatched_vias=%d" \
        $net $em_segs $em_nan $em_viols $max_abs_i $max_util_all $unmatched_vias]
    if {$em_segs == 0 || $em_nan > 0 || $em_viols > 0} {
        puts "ERROR: EM gate failed on $net (segs=$em_segs nan=$em_nan viols=$em_viols)!"
        set failed 1
    }

    if {$net eq "AVDD" || $net eq "AVSS"} {
        if {$drop_v <= 0.0} {
            puts "ERROR: Expected non-zero $net drop under 10 mA peak load!"
            set failed 1
        } else {
            set r_eff [expr {$drop_v / 0.010}]
            puts [format "ANALOG_GRID_10MA net=%-4s load_mW=%.1f load_mA=10.0 worst_drop_v=%.6f pct=%.3f%% R_eff=%.4f_Ohm" \
                $net [expr {4 * $bank_mw}] $drop_v $pct $r_eff]
        }
    }

    if {$drop_v >= 0.080} {
        puts "ERROR: IR drop on $net exceeds 0.080 V (5%)!"
        set failed 1
    }
}

if {$failed} {
    puts "ERROR: PNR_STAGE4C_IR_EM FAILED!"
    exit 1
}

puts "PNR_STAGE4C_IR_EM PASSED!"
exit
