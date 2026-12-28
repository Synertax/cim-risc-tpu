# Repair of the OpenRAM memories: precharge the two inputs of every sense amplifier. Reads the PDK's layout, writes the repaired one:
#   klayout -b -r add_precharge.py -rd k=2kbyte_1rw1r_32x512_8 -rd out=sky130_sram_2kbyte_1rw1r_32x512_8.gds        (or k=1kbyte_1rw1r_32x256_8)
# One strip of three PMOS (0.55/0.15) per output bit: vdd | bl_out | br_out | vdd, gates on p_en_bar. Coordinates: port_data of the 2 KB macro, first amplifier.
import pya
n='sky130_sram_'+k; src=f'/foss/pdks/sky130A/libs.ref/sky130_sram_macros/gds/{n}.gds'
l=pya.Layout(); l.read(src); dy=0 if k[0]=='2' else -1.24
Y=lambda a,b:l.layer(a,b); NW,DI,PO,LC,NPC,LI,MC,M1,V1,M2,V2,M3,PS=Y(64,20),Y(65,20),Y(66,20),Y(66,44),Y(95,20),Y(67,20),Y(67,44),Y(68,20),Y(68,44),Y(69,20),Y(69,44),Y(70,20),Y(94,20)
c=l.create_cell(n+'_out_precharge'); B=lambda ly,x0,y0,x1,y1:c.shapes(ly).insert(pya.DBox(round(x0,3),round(y0,3),round(x1,3),round(y1,3)))
sq=lambda ly,x,y,s:B(ly,x-s/2,y-s/2,x+s/2,y+s/2)
xc=10.375; ys=[21.295,21.895,22.495,23.095]                          # vdd, bl_out, br_out, vdd
B(DI,xc-.275,ys[0]-.2,xc+.275,ys[3]+.2); B(PS,xc-.4,ys[0]-.325,xc+.4,ys[3]+.325); B(NW,xc-.575,ys[0]-.4,11.55,ys[3]+.4)  # the whole strip: Magic recognises transistors cell by cell
for i in range(3): y=(ys[i]+ys[i+1])/2; B(PO,xc-.405,y-.075,11.0,y+.075)
xg,yg=10.935,23.66
B(PO,10.85,ys[0]+.225,11.0,yg); B(PO,xg-.165,yg-.135,xg+.165,yg+.135); sq(LC,xg,yg,.17); sq(NPC,xg,yg,.37); B(LI,xg-.18,yg-.085,xg+.18,yg+.085); sq(MC,xg,yg,.17)
for y in ys: sq(LC,xc,y,.17)
for y in ys[1:3]: B(LI,xc-.18,y-.085,xc+.18,y+.085); sq(MC,xc,y,.17)
for y in(ys[0],ys[3]): B(LI,9.6,y-.085,xc+.18,y+.085)                 # vdd from the well contact of the amplifier
B(LI,8.9,ys[3]-.085,9.7,ys[3]+.085); B(LI,9.6,ys[0]-.085,9.77,ys[3]+.085)
B(M1,8.25,ys[2]-.07,xc+.16,ys[2]+.07); B(M1,xc-.145,ys[2]-.115,xc+.145,ys[2]+.115)      # br_out on met1
yb=ys[1]; xb=7.935; B(M1,xb-.13,yb-.16,xb+.13,yb+.16); sq(V1,xb,yb,.15); B(M2,xb-.14,yb-.16,xb+.14,yb+.16); B(M2,xb,yb-.07,xc,yb+.07)   # bl_out on met2
sq(V1,xc,yb,.15); B(M2,xc-.14,yb-.16,xc+.14,yb+.16); B(M1,xc-.16,yb-.16,xc+.16,yb+.16)
yr=24.865; B(M1,xg-.115,yg-.145,xg+.115,yr); B(M1,xg-.13,yr-.16,xg+.13,yr+.16); sq(V1,xg,yr,.15); B(M2,xg-.185,yr-.185,xg+.185,yr+.185); sq(V2,xg,yr,.2)
rep=[]
for cn in('port_data_0','port_data'):
    p=l.cell(n+'_'+cn); arr=[i for i in p.each_inst() if i.cell.name==n+'_sense_amp_array'][0]
    xs=sorted((arr.dtrans*j.dtrans).disp.x for j in arr.cell.each_inst() if j.cell.name.endswith('sense_amp')); assert len(xs)==32,len(xs)
    for x in xs: p.insert(pya.DCellInstArray(c.cell_index(),pya.DTrans(x-xs[0],dy)))
    pen=[q.bbox().to_dtype(l.dbu) for q in pya.Region(p.begin_shapes_rec(M3)).merged().each()]; pen=[q for q in pen if q.width()>100 and abs(q.center().y-4.905)<.01]; assert len(pen)==1
    P=lambda ly,x0,y0,x1,y1:p.shapes(ly).insert(pya.DBox(round(x0,3),round(y0,3),round(x1,3),round(y1,3)))
    yy=yr+dy; X=3.0; P(M3,X-.185,yy-.165,xg+xs[-1]-xs[0]+.165,yy+.165)  # control wire over all amplifiers, met2 down to the rail of the bit line precharge
    P(M2,X-.185,4.905-.185,X+.185,yy+.185); 
    P(M3,X-.185,4.905-.185,X+.185,4.905+.185)
    for y in(4.905,yy): P(V2,X-.1,y-.1,X+.1,y+.1)
    rep.append((cn,xs[:3],xs[-1]))
l.write(out); print(k,rep,'cell',c.dbbox())
