# Pictures of the floor plan, exported by KLayout in the PDK's colours. Shown are diffusion, polysilicon, local interconnect, metals and capacitors; implants and wells would cover them. klayout -zz -r pictures.py
import pya
v=pya.LayoutView(); v.set_config('background-color','#000000'); v.set_config('grid-visible','false'); v.set_config('text-visible','false'); v.set_config('cell-box-visible','false')
v.load_layout('/fp/out/chip.gds',True); v.load_layer_props('/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.lyp'); v.max_hier()
SHOW={(65,20),(66,20),(67,20),(68,20),(69,20),(70,20),(71,20),(72,20),(89,44),(97,44)}
it=v.begin_layers()
while not it.at_end():
    lp=it.current(); n=lp.dup(); n.visible=lp.has_children() or (lp.source_layer,lp.source_datatype) in SHOW; v.set_layer_properties(it,n); it.next()
for n,b,w,h in (('chip',(-20,-20,2940,2820),2200,2110),('supplies_of_the_in_memory_block',(2560,2380,2920,2620),1800,1200),('corridor_cpu_to_in_memory_block',(1780,2050,2240,2350),1800,1174)):
    v.zoom_box(pya.DBox(*b)); v.save_image(f'/fp/out/{n}.png',w,h); print('WROTE',n)
