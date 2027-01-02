#!/bin/bash
# The random products of tb_cim_soc_top_pnr, from the pins, on the gates of the chip top ($1) and of the three blocks
export PATH=/foss/tools/iverilog/bin:/foss/tools/bin:$PATH LD_LIBRARY_PATH=/foss/tools/iverilog/lib
set -e; V=/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/verilog; L=/foss/designs/Digital/cim_risc_tpu/layout; R=/nv/rtl; mkdir -p /tmp/gs/sim; cp /nv/sim/*.hex /tmp/gs/sim/; cd /tmp/gs
iverilog -g2012 -DFUNCTIONAL "-DUNIT_DELAY=#(0.1)" -s tb_cim_soc_top_pnr -o gs.vvp $V/primitives.v $V/sky130_fd_sc_hd.v $R/cim_isa_pkg.sv \
  $L/cim_risc_core/runs/sky130_core_v12_strict_decode/final/nl/cim_risc_core.nl.v $L/tpu_dma_2d/runs/sky130_dma_v5_stream/final/nl/tpu_dma_2d.nl.v $L/tpu_sfu/runs/sky130_sfu_v12_ln_range/final/nl/tpu_sfu.nl.v \
  $R/sky130_sram_1kbyte_1rw1r_32x256_8.v $R/sky130_sram_2kbyte_1rw1r_32x512_8.v $(find /nv/analog/macro/cim_bit_macro/verilog -name '*.v') $1 /fp/scripts/phys_stubs.v /nv/tb/tb_cim_soc_top_pnr.sv
vvp -n gs.vvp; echo GATES_DONE
