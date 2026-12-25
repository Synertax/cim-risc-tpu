# =============================================================================
# Stage 4a: Post-Route Dual-Corner OpenSTA with Real OpenRCX SPEF & Propagated
#           Clocks + OpenRAM PVT Derating + SDF Export
#           (invoked separately for CORNER=max_ss and CORNER=min_ff;
#            supports optional SPEF_OVERRIDE for 2x Miller coupling audit)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set corner $::env(CORNER)
puts "=================================================================="
puts "  POST-ROUTE OPENRCX SPEF STA (v2) — CORNER: $corner"
puts "=================================================================="

if {$corner eq "max_ss"} {
    read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
    read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
    read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
    read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib
    set spef_file "$WORK/cim_soc_top_max.spef"
} elseif {$corner eq "min_ff"} {
    read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
    read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
    read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
    read_liberty $CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib
    set spef_file "$WORK/cim_soc_top_min.spef"
} else {
    puts "ERROR: Unknown CORNER=$corner"
    exit 1
}

set is_override 0
if {[info exists ::env(SPEF_OVERRIDE)] && $::env(SPEF_OVERRIDE) ne ""} {
    set spef_file $::env(SPEF_OVERRIDE)
    set is_override 1
    puts "USING SPEF_OVERRIDE: $spef_file"
}

read_verilog $WORK/cim_soc_top_pnr.nl.v
link_design cim_soc_top_pnr
read_spef $spef_file
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

source $PNR/openram_derate.tcl
if {$corner eq "max_ss"} {
    apply_openram_ss_derate
} else {
    apply_openram_ff_derate
}

puts "--- check_setup ---"
check_setup -verbose

# For information only, and it takes ten times as long as all the rest. Every slack below already contains the skew.
if {[info exists ::env(REPORT_SKEW)]} {
    puts "--- Clock Skew (Propagated SPEF) ---"
    report_clock_skew -setup
    report_clock_skew -hold
}

puts "--- Overall Setup / Hold Summary ---"
report_worst_slack -max
report_tns
report_worst_slack -min
report_checks -path_delay max -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5
report_checks -path_delay min -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5

puts "--- Analog CIM Bank Interface Paths ---"
puts "1. clk -> PRE_CIM_CLK (ACT/W setup & hold at cim_bank_16x4):"
report_checks -from [get_clocks clk] -to [get_clocks PRE_CIM_CLK] -path_delay max -digits 4
report_checks -from [get_clocks clk] -to [get_clocks PRE_CIM_CLK] -path_delay min -digits 4
puts "2. PRE_CIM_CLK -> clk (Q/EOC setup & Cycle-1 hold at capture FFs):"
report_checks -from [get_clocks PRE_CIM_CLK] -to [get_clocks clk] -path_delay max -digits 4
report_checks -from [get_clocks PRE_CIM_CLK] -to [get_clocks clk] -path_delay min -digits 4
puts "3. PRE_CIM_CLK rise -> clk (asynchronous Q/EOC clear vs the edge that captured them):"
# OpenSTA skips asynchronous clear arcs by default. Turn them on for this report only.
set sta_preset_clear_arcs_enabled 1
report_checks -rise_from [get_clocks PRE_CIM_CLK] -to [get_clocks clk] -path_delay min -digits 4
set clear_paths [find_timing_paths -rise_from [get_clocks PRE_CIM_CLK] -to [get_clocks clk] -path_delay min]
set clear_slack [expr {[llength $clear_paths] ? [get_property [lindex $clear_paths 0] slack] : -999.0}]
puts "ADC_CLEAR_AFTER_CAPTURE: slack=$clear_slack"
set sta_preset_clear_arcs_enabled 0

puts "--- Electrical DRV Checks (Slew / Cap / Fanout / MPW) ---"
report_check_types -max_slew -max_capacitance -max_fanout -min_pulse_width -violators

# Two runs of this script can overlap, so each one needs its own file names
set mpw_rpt "/tmp/mpw_${corner}_[pid].rpt"
report_check_types -min_pulse_width -violators > $mpw_rpt
set mpw_v 0
set fp_mpw [open $mpw_rpt r]
while {[gets $fp_mpw line] >= 0} {
    if {[string match "*VIOLATED*" $line]} { incr mpw_v }
}
close $fp_mpw
file delete -force $mpw_rpt

set wns_max [sta::worst_slack -max]
set wns_min [sta::worst_slack -min]
set max_slew_all [sta::max_slew_violation_count]
set max_cap_v    [sta::max_capacitance_violation_count]
set all_fan_v    [sta::max_fanout_violation_count]

# Antenna repair during detailed routing adds diodes, and OpenSTA counts each one as a load. A diode is not a gate
# input. It only adds capacitance, which the slew and capacitance checks already include. So a net fails here only
# if it drives more gate inputs than allowed. A net that cannot be looked up counts as a failure.
set fan_rpt "/tmp/fanout_${corner}_[pid].rpt"
report_check_types -max_fanout -violators > $fan_rpt
set diode_only_v 0
set fp_fan [open $fan_rpt r]
while {[gets $fp_fan line] >= 0} {
    if {![regexp {^(\S+)\s+([0-9.]+)\s+[0-9.]+\s.*VIOLATED} $line -> drv_pin fan_limit]} { continue }
    set gates 0
    set diodes 0
    foreach load_pin [get_pins -quiet -of_objects [get_nets -quiet -of_objects [get_pins -quiet $drv_pin]]] {
        if {[get_property $load_pin direction] ne "input"} { continue }
        if {[string match "*/DIODE" [get_full_name $load_pin]]} { incr diodes } else { incr gates }
    }
    if {$gates > 0 && $diodes > 0 && $gates <= $fan_limit} { incr diode_only_v }
    puts "FANOUT_OVER_LIMIT: $drv_pin drives $gates gate inputs and $diodes antenna diodes (limit $fan_limit)"
}
close $fp_fan
file delete -force $fan_rpt
set max_fan_v [expr {$all_fan_v - $diode_only_v}]

set real_slew_v 0
set worst_all_slew 0.0
set worst_all_pin ""
set worst_bank_slew 0.0
set worst_bank_pin ""
foreach pin [get_pins -hier *] {
    set sl [get_property $pin slew_max_rise]
    set sf [get_property $pin slew_max_fall]
    if {$sl eq "" || $sf eq ""} { continue }
    set sm [expr {max($sl, $sf)}]
    if {$sm > $worst_all_slew} {
        set worst_all_slew $sm
        set worst_all_pin [get_full_name $pin]
    }
    if {$sm > 1.25} {
        incr real_slew_v
    }
    if {[string match "*u_bank/*" [get_full_name $pin]] && [get_property $pin direction] eq "input"} {
        if {$sm > $worst_bank_slew} {
            set worst_bank_slew $sm
            set worst_bank_pin [get_full_name $pin]
        }
    }
}

puts [format "SPEF_STA_SUMMARY corner=%s wns_setup=%.4f wns_hold=%.4f real_slew_gt1p25=%d raw_slew_v=%d cap_v=%d fan_v=%d mpw_v=%d worst_all_slew=%.4f (%s) worst_bank_slew=%.4f (%s)" \
    $corner $wns_max $wns_min $real_slew_v $max_slew_all $max_cap_v $max_fan_v $mpw_v $worst_all_slew $worst_all_pin $worst_bank_slew $worst_bank_pin]

if {!$is_override} {
    set sdf_out "$WORK/cim_soc_top_${corner}.sdf"
    write_sdf -divider / -include_typ $sdf_out
    puts "WROTE_SDF: $sdf_out"
}

set min_hold_req [expr {$corner eq "min_ff" ? 0.12 : 0.0}]
if {$clear_slack < 0.0} {
    puts "ERROR: PRE clears the ADC codes before they are captured, or this path is missing (slack $clear_slack)"
    exit 1
}
if {$wns_max < 0.0 || $wns_min < $min_hold_req || $real_slew_v > 0 || $max_cap_v > 0 || $max_fan_v > 0 || $mpw_v > 0 || $worst_bank_slew > 1.25} {
    puts "ERROR: Post-route SPEF STA failed hard signoff gate on corner $corner (min_hold_req=$min_hold_req)!"
    exit 1
}
puts "POST_ROUTE_SPEF_STA_${corner} PASSED!"
exit
