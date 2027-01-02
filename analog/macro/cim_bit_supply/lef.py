# LEF of the two supply blocks. The band lets wires pass on metals 2 to 4 between its four rails
import pya
O='/fp/cap/out/'; F={'m4':(71,20),'m5':(72,20)}; HB=1246.29
def rects(c,ly,l): 
    return [[v*ly.dbu for v in (b.left,b.bottom,b.right,b.top)] for p in pya.Region(c.begin_shapes_rec(ly.layer(*F[l]))).merged().each() for b in ([p.bbox()] if p.is_box() else [q.bbox() for q in p.decompose_trapezoids()])]
def lef(name,w,h,oy,pins,obs):
    s=f'VERSION 5.7 ;\nBUSBITCHARS "[]" ;\nDIVIDERCHAR "/" ;\nMACRO {name}\n  CLASS BLOCK ;\n  ORIGIN 0 {-oy:g} ;\n  FOREIGN {name} 0 {oy:g} ;\n  SIZE {w:g} BY {h:g} ;\n  SYMMETRY X Y ;\n'
    for n,(use,R) in pins.items():
        s+=f'  PIN {n}\n    DIRECTION INOUT ;\n    USE {use} ;\n    PORT\n'+''.join(f'      LAYER {l} ;\n        RECT {r[0]:.3f} {r[1]:.3f} {r[2]:.3f} {r[3]:.3f} ;\n' for l,r in R)+f'    END\n  END {n}\n'
    s+='  OBS\n'+''.join(f'      LAYER {l} ;\n        RECT {r[0]:.3f} {r[1]:.3f} {r[2]:.3f} {r[3]:.3f} ;\n' for l,r in obs)+f'  END\nEND {name}\n'
    open(O+name+'.lef','w').write(s)
# strip: pins are the metal 5 rows and bars at full width, and the VCM plate at the left edge; everything else closed
W,Y0,Y1=130.,-52.,HB+52; P={n:('POWER' if n in('VDDM','VDDQ','VCM') else 'GROUND',[]) for n in ('VDDM','VSSM','VDDQ','VSSQ','VCM')}
for l in open('/fp/out/corridors.txt'):
    n,m,sd,_,a,_,b=l.split()
    if m=='met5' and sd=='E': P[{'VPWR':'VDDM','VGND':'VSSM'}[n]][1].append(('met5',[0,float(a),W,float(b)]))
for n,(a,b) in {'VDDQ':(3,15),'VSSQ':(18,30)}.items():
    for y0,y1 in ((-b,-a),(HB+a,HB+b)): P[n][1].append(('met5',[0,y0,W,y1]))
P['VCM'][1].append(('met4',[0,408.,3.,838.]))
lef('cim_bit_supply',W,Y1-Y0,Y0,P,[(l,[0,Y0,W,Y1]) for l in ('li1','met1','met2','met3')]+[('met4',[3.4,Y0,W,Y1])]+[('met5',[4.2,395,W,851])])
# band
W,H=572.23,36.; P={'VDDQ':('POWER',[('met5',[0,H-15,W,H-3])]),'VSSQ':('GROUND',[('met5',[0,H-30,W,H-18])])}; R=[(25.19,37.19,'VDDQ'),(38.19,50.19,'VSSQ'),(522.23,534.23,'VSSQ'),(535.23,547.23,'VDDQ')]
for a,b,n in R: P[n][1].append(('met4',[a,.8,b,H]))
lef('cim_bit_qcap',W,H,0,P,[(l,[0,0,W,H]) for l in ('li1','met1')]+[(l,[a,.8,b,H-.4]) for l in ('met2','met3') for a,b in ((25.19,50.19),(522.23,547.23))])
print(open(O+'cim_bit_qcap.lef').read()[:900])
