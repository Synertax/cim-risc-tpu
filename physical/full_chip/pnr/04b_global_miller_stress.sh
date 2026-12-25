#!/usr/bin/env bash
# =============================================================================
# Stage 4b: Reproducible Global Miller Stress Suite (All 3 Corners)
#   1. GLOBAL_MILLER_2X_MAX_SS     : max_ss + cim_soc_top_max_miller2x.spef
#   2. GLOBAL_MILLER_0X_MAXCC_MIN_FF: min_ff + cim_soc_top_max_cc.spef (-coupling_reduction_factor 0.0)
#   3. GLOBAL_MILLER_0X_MIN_MIN_FF : min_ff + cim_soc_top_min.spef (-coupling_reduction_factor 0.0)
# Writes work_v3/04b_global_miller_stress.log.
# =============================================================================
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$SCRIPT_DIR/work_v3"
LOG="$WORK/04b_global_miller_stress.log"

run_stress_case() {
    local mode="$1"      # ss or ff
    local banner="$2"
    local prefix="$3"
    local spef="$4"
    local extra_flag="$5"
    local check_kind="$6" # max or min

    sta -exit /dev/stdin <<EOF
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "\$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "\$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source \$PROJ/layout/cim_soc_top/pnr_v2/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

if {"$mode" eq "ss"} {
    read_liberty [pdk_lib \$PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
    read_liberty [pdk_lib \$PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib \$PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty \$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
    read_liberty \$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
    read_liberty \$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
    read_liberty \$CIM/lib/cim_bank_16x4_ss_100C_1v60.lib
} else {
    read_liberty [pdk_lib \$PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
    read_liberty [pdk_lib \$PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
    read_liberty [pdk_lib \$PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
    read_liberty \$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
    read_liberty \$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
    read_liberty \$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
    read_liberty \$CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib
}

read_verilog \$WORK/cim_soc_top_pnr.nl.v
link_design cim_soc_top_pnr
if {"$extra_flag" ne ""} {
    read_spef $extra_flag $spef
} else {
    read_spef $spef
}
read_sdc \$PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]
source \$PNR/openram_derate.tcl
if {"$mode" eq "ss"} { apply_openram_ss_derate } else { apply_openram_ff_derate }

puts "=== $banner ==="
puts "${prefix}_WNS_SETUP: [sta::worst_slack -max]"
puts "${prefix}_WNS_HOLD:  [sta::worst_slack -min]"
if {"$check_kind" eq "max"} {
    puts "${prefix}_CAP_V:     [sta::max_capacitance_violation_count]"
    puts "${prefix}_FAN_V:     [sta::max_fanout_violation_count]"
    report_tns -max
} else {
    report_tns -min
}
exit
EOF
}

{
    run_stress_case ss "GLOBAL_MILLER_2X_MAX_SS"      "GLOBAL_2X"       "\$WORK/cim_soc_top_max_miller2x.spef" ""                            max
    run_stress_case ff "GLOBAL_MILLER_0X_MAXCC_MIN_FF" "GLOBAL_0X_MAXCC" "\$WORK/cim_soc_top_max_cc.spef"       "-coupling_reduction_factor 0.0" min
    run_stress_case ff "GLOBAL_MILLER_0X_MIN_MIN_FF"   "GLOBAL_0X_MIN"   "\$WORK/cim_soc_top_min.spef"          "-coupling_reduction_factor 0.0" min
} > "$LOG" 2>&1

grep -q "GLOBAL_MILLER_2X_MAX_SS" "$LOG"
grep -q "GLOBAL_MILLER_0X_MAXCC_MIN_FF" "$LOG"
grep -q "GLOBAL_MILLER_0X_MIN_MIN_FF" "$LOG"
echo "STAGE4B_GLOBAL_STRESS_LOG_WRITTEN: $LOG"
