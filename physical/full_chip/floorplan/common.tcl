# Paths, libraries and constraints of the floor plan trial. CRN picks the corner, default slow, -40 C, 1.60 V: the tightest for the CPU
set L /foss/designs/Digital/cim_risc_tpu/layout
set RUN(cim_risc_core) $L/cim_risc_core/runs/sky130_core_v12_strict_decode/final
set RUN(tpu_dma_2d)    $L/tpu_dma_2d/runs/sky130_dma_v5_stream/final
set RUN(tpu_sfu)       $L/tpu_sfu/runs/sky130_sfu_v12_ln_range/final
set HD  /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd
set RAM /foss/pdks/sky130A/libs.ref/sky130_sram_macros/lef
set M   /nv/analog/macro
set O   /fp/out
set CRN [expr {[info exists ::env(CRN)] ? $::env(CRN) : "ss_n40C_1v60"}]
set RC  [expr {[info exists ::env(RC)] ? $::env(RC) : "max"}]
proc load_lefs {} {
    upvar #0 RUN RUN HD HD RAM RAM O O
    read_lef $HD/techlef/sky130_fd_sc_hd__nom.tlef
    read_lef $HD/lef/sky130_fd_sc_hd.lef
    foreach m {1kbyte_1rw1r_32x256_8 2kbyte_1rw1r_32x512_8} { read_lef $RAM/sky130_sram_$m.lef }
    foreach b {cim_risc_core tpu_dma_2d tpu_sfu} { read_lef $RUN($b)/lef/$b.lef }
    read_lef $O/cim_bit_macro.lef
}
proc load_libs {} {
    upvar #0 RUN RUN HD HD M M CRN CRN RC RC
    read_liberty $HD/lib/sky130_fd_sc_hd__$CRN.lib.gz
    foreach m {1kbyte_1rw1r_32x256_8 2kbyte_1rw1r_32x512_8} { read_liberty $M/openram_repaired/lib/sky130_sram_${m}_$CRN.lib }
    foreach b {cim_risc_core tpu_dma_2d tpu_sfu} { read_liberty $RUN($b)/lib/${RC}_$CRN/${b}__${RC}_$CRN.lib }
    read_liberty $M/cim_bit_macro/lib/cim_bit_macro_$CRN.lib
}
