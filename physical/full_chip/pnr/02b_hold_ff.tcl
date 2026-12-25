# =============================================================================
# Stage 2b: Post-CTS Hold Timing Closure (FF Corner + OpenRAM 0.72x Derate)
#           & Physical Tiecell Insertion
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load FF corner libraries & Stage-2a CTS database (SFU v10!)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
read_liberty $CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib

read_db $WORK/02_cts_ss.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

# 2. Enforce exact Sky130A dont_use list & protect PRE anchor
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
    if {[llength $c] > 0} {
        set_dont_touch $c
    }
}

source $PNR/pnr_rc_cal.tcl
apply_sky130_min_rc
source $PNR/openram_derate.tcl
apply_openram_ff_derate
estimate_parasitics -placement

puts "=== PRE-HOLD-REPAIR FF TIMING ==="
report_clock_skew -hold
report_worst_slack -min
report_checks -path_delay min -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5

# 3. Post-CTS Hold Repair (targeting >= 0.15 ns extra margin on top of 0.25 ns SDC uncertainty!)
puts "=== POST-CTS HOLD REPAIR (FF, hold_margin=0.18) ==="
repair_timing -hold -hold_margin 0.18 -max_buffer_percent 20

# 4. Insert physical tiecells BEFORE routing
insert_tiecells sky130_fd_sc_hd__conb_1/HI
insert_tiecells sky130_fd_sc_hd__conb_1/LO

set_placement_padding -global -left 1 -right 1
set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
detailed_placement
check_placement -verbose

estimate_parasitics -placement
puts "=== POST-HOLD-REPAIR FF TIMING ==="
report_worst_slack -min
report_checks -path_delay min -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5

set hold_ff [sta::worst_slack -min]
puts [format "STAGE2B_FF_HOLD_WNS: %.4f ns" $hold_ff]
if {$hold_ff < 0.15} {
    puts "ERROR: Stage 2b FF hold WNS ($hold_ff ns) is below 0.15 ns target!"
    exit 1
}

write_db $WORK/02_cts.odb
puts "PNR_STAGE2B_HOLD_FF PASSED (saved $WORK/02_cts.odb)!"
exit
