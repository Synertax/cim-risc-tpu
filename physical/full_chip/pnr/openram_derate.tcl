# =============================================================================
# OpenRAM Cross-Corner Derating Helpers for Cim_SoC v2
# Models OpenRAM PVT scaling over the shipped TT_1p8V_25C liberty:
#   - SS (1.60V, 100C): +35% late delay/check, -10% early hold margin
#   - FF (1.95V, -40C): -28% early delay, +5% late check/delay
# =============================================================================
proc apply_openram_ss_derate {} {
    set rams [get_cells {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1}]
    set_timing_derate -cell_delay -late  1.35 $rams
    set_timing_derate -cell_check -late  1.35 $rams
    set_timing_derate -cell_delay -early 0.90 $rams
    puts "APPLIED_OPENRAM_SS_DERATE (late=1.35x, early=0.90x on [llength $rams] OpenRAM macros)"
}

proc apply_openram_ff_derate {} {
    set rams [get_cells {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1}]
    set_timing_derate -cell_delay -early 0.72 $rams
    set_timing_derate -cell_delay -late  1.05 $rams
    set_timing_derate -cell_check -late  1.05 $rams
    puts "APPLIED_OPENRAM_FF_DERATE (early=0.72x, late=1.05x on [llength $rams] OpenRAM macros)"
}
