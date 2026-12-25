# =============================================================================
# Stage 3c: Official Sky130A LibreLane-Equivalent OpenRCX Parasitic Extraction
#           CORNER in {max, min, max_cc}:
#             - max    : max.tlef + rules.openrcx.sky130A.max.calibre -lef_res
#             - min    : min.tlef + rules.openrcx.sky130A.min.calibre -lef_res
#             - max_cc : max.tlef + rules.openrcx.sky130A.max.calibre -lef_res -coupling_threshold 0.05
#           env IN_DEF and OUT_SPEF take another layout or write to another file (stage 3b2)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
set RCX  "/foss/pdks/sky130A/libs.tech/librelane"
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set corner $::env(CORNER)
set_thread_count [expr {[info exists ::env(THREADS)] ? $::env(THREADS) : 12}]

if {$corner eq "max"} {
    set tlef       "$PDK/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__max.tlef"
    set rules      "$RCX/rules.openrcx.sky130A.max.calibre"
    set spef       "$WORK/cim_soc_top_max.spef"
    set corner_tag "max"
} elseif {$corner eq "min"} {
    set tlef       "$PDK/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__min.tlef"
    set rules      "$RCX/rules.openrcx.sky130A.min.calibre"
    set spef       "$WORK/cim_soc_top_min.spef"
    set corner_tag "min"
} elseif {$corner eq "max_cc"} {
    set tlef       "$PDK/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__max.tlef"
    set rules      "$RCX/rules.openrcx.sky130A.max.calibre"
    set spef       "$WORK/cim_soc_top_max_cc.spef"
    set corner_tag "max"
} else {
    puts "ERROR: Unknown CORNER=$corner (expected max, min, or max_cc)"
    exit 1
}
if {[info exists ::env(OUT_SPEF)]} { set spef $::env(OUT_SPEF) }

puts "=== OPENRCX EXTRACTION (corner=$corner, tlef=$tlef, rules=$rules) ==="
read_lef $tlef
read_lef $PDK/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef
read_lef $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lef/cim_risc_core.lef
read_lef $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lef/tpu_dma_2d.lef
read_lef $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lef/tpu_sfu.lef
read_lef $CIM/cim_bank_16x4.lef

read_def [expr {[info exists ::env(IN_DEF)] ? $::env(IN_DEF) : "$WORK/cim_soc_top_pnr.def"}]

define_process_corner -ext_model_index 0 $corner_tag
if {$corner eq "max_cc"} {
    extract_parasitics -ext_model_file $rules -lef_res -coupling_threshold 0.05
} else {
    extract_parasitics -ext_model_file $rules -lef_res
}
write_spef $spef
puts "OPENRCX_${corner}_CALIBRE_LEF_RES PASSED ($spef)!"
exit
