# Floor plan with the real layouts of all cells and blocks. klayout -b -r merge.py
import pya, glob
L='/foss/designs/Digital/cim_risc_tpu/layout'; M='/nv/analog/macro'; HD='/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd'; RAM='/foss/pdks/sky130A/libs.ref/sky130_sram_macros/lef'
R=dict(cim_risc_core='sky130_core_v12_strict_decode',tpu_dma_2d='sky130_dma_v5_stream',tpu_sfu='sky130_sfu_v12_ln_range'); S=('sky130_sram_1kbyte_1rw1r_32x256_8','sky130_sram_2kbyte_1rw1r_32x512_8')
o=pya.LoadLayoutOptions(); c=o.lefdef_config; c.read_lef_with_def=False; c.dbu=.001
c.lef_files=[HD+'/techlef/sky130_fd_sc_hd__nom.tlef',HD+'/lef/sky130_fd_sc_hd.lef',*[f'{RAM}/{s}.lef' for s in S],*[f'{L}/{b}/runs/{r}/final/lef/{b}.lef' for b,r in R.items()],'/fp/out/cim_bit_macro.lef','/fp/cap/out/cim_bit_supply.lef','/fp/cap/out/cim_bit_qcap.lef']
c.macro_layout_files=[HD+'/gds/sky130_fd_sc_hd.gds',*[f'{M}/openram_repaired/{s}.gds.gz' for s in S],*[f'{L}/{b}/runs/{r}/final/gds/{b}.gds' for b,r in R.items()],M+'/cim_bit_macro/cim_bit_macro.gds.gz','/fp/cap/out/cim_bit_supply.gds','/fp/cap/out/cim_bit_qcap.gds']
c.macro_resolution_mode=2; c.produce_blockages=False; c.produce_regions=False
c.map_file='/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.map' if glob.glob('/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.map') else ''
ly=pya.Layout(); ly.read('/fp/out/chip.def',o); ly.write('/fp/out/chip.gds'); print('top',[t.name for t in ly.top_cells()],ly.top_cells()[0].dbbox(),'empty cells',[x.name for x in ly.each_cell() if x.is_empty()][:10])
