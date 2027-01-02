# Synthesis of the chip top with the v12/v5 blocks and the repaired SRAMs. Uses the repo's own 00_synth.sh with a private copy of the paths
export PATH=/foss/tools/bin:/foss/tools/yosys/bin:$PATH
set -e; rm -rf /tmp/proj; mkdir -p /tmp/proj/layout/cim_soc_top/pnr_v2 /tmp/sram
cp -r /nv/rtl /tmp/proj/rtl; cp /nv/physical/full_chip/pnr/cim_soc_top_pnr.sv /tmp/proj/layout/cim_soc_top/pnr_v2/
for b in cim_risc_core tpu_dma_2d tpu_sfu; do ln -s /foss/designs/Digital/cim_risc_tpu/layout/$b /tmp/proj/layout/$b; done
R=/nv/analog/macro/openram_repaired/lib; for m in 1kbyte_1rw1r_32x256_8 2kbyte_1rw1r_32x512_8; do cp $R/sky130_sram_${m}_ss_100C_1v60.lib /tmp/sram/sky130_sram_${m}_TT_1p8V_25C.lib; done
sed -e 's#^PROJ=.*#PROJ=/tmp/proj#; s#^PDK_SRAM=.*#PDK_SRAM=/tmp/sram#' /nv/physical/full_chip/pnr/00_synth.sh > /tmp/proj/synth.sh
export CIM_BIT_LIB=/nv/analog/macro/cim_bit_macro/lib CORE_RUN=layout/cim_risc_core/runs/sky130_core_v12_strict_decode DMA_RUN=layout/tpu_dma_2d/runs/sky130_dma_v5_stream SFU_RUN=layout/tpu_sfu/runs/sky130_sfu_v12_ln_range
time bash /tmp/proj/synth.sh; cp /tmp/proj/layout/cim_soc_top/pnr_v2/work_v3/00_synth.nl.v /fp/out/synth.v; cp /tmp/proj/layout/cim_soc_top/pnr_v2/work_v3/00_synth.log /fp/out/synth.log
