# Opens the blockages of the block's LEF where the chip's supply straps enter, and checks every corridor against the real layout.
# Writes /fp/out/cim_bit_macro.lef and /fp/out/corridors.txt (net layer side x0 y0 x1 y1)
import re,pya
SRC='/nv/analog/macro/cim_bit_macro/'; t=open(SRC+'cim_bit_macro.lef').read(); W,H=572.23,1246.29
def rects(b,l): return [[float(x) for x in r.split()] for L,body in re.findall(r"LAYER (\S+) ;(.*?)(?=LAYER|END)",b,re.S) if L==l for r in re.findall(r"RECT ([\d. -]+);",body)]
C=[]
for p in ('VPWR','VGND','VDDQ','VSSQ','VCM'):
    b=re.search(r"PIN %s\b(.*?)END %s\b"%(p,p),t,re.S)[1]
    for r in rects(b,'met4'):                                  # side rails: out at the bottom and top edge
        if (r[2]<=52 or r[0]>=520) and r[2]-r[0]>1.5:
            if r[1]<3: C.append((p,'met4','S',r[0],0,r[2],r[1]))
            if r[3]>H-3: C.append((p,'met4','N',r[0],r[3],r[2],H))
    for r in rects(b,'met5'):                                  # rows: out at the right edge, quiet supply at the left edge
        if p in('VPWR','VGND') and r[2]>557: C.append((p,'met5','E',r[2],r[1],W,r[3]))
        if p in('VDDQ','VSSQ') and r[0]<4: C.append((p,'met5','W',0,r[1],r[0],r[3]))
# real layout: a corridor plus spacing may only touch its own net's metal, i.e. nothing beyond the pin's end
ly=pya.Layout(); ly.read(SRC+'cim_bit_macro.gds.gz'); c=ly.top_cells()[0]; D=ly.dbu; L={'met4':(71,20),'met5':(72,20)}; S={'met4':.3,'met5':1.6}
ok=[]
for p,l,s,x0,y0,x1,y1 in C:
    sp=S[l]; box=(x0-(0 if s=='E' else sp),y0-(0 if s=='N' else sp),x1+(0 if s=='W' else sp),y1+(0 if s=='S' else sp)) if l=='met4' else (x0+(.01 if s=='E' else 0),y0-sp,x1-(.01 if s=='W' else 0),y1+sp)
    if l=='met4': box=(x0-sp,y0+(.01 if s=='N' else 0),x1+sp,y1-(.01 if s=='S' else 0))
    q=pya.Box(*[int(round(v/D)) for v in box]); r=pya.Region(c.begin_shapes_rec_touching(ly.layer(*L[l]),q))&pya.Region(q)
    if r.area()*D*D>1e-4: print('NOT CLEAR',p,l,s,[round(v,2) for v in (x0,y0,x1,y1)],r.merged().bbox().to_s())
    else: ok.append((p,l,s,x0,y0,x1,y1))
print('corridors',len(C),'clear',len(ok)); 
import collections; print(collections.Counter((o[0],o[1],o[2]) for o in ok))
def cut(r,k):
    if k[0]>=r[2] or k[2]<=r[0] or k[1]>=r[3] or k[3]<=r[1]: return [r]
    o=[]; a=[max(r[0],k[0]),max(r[1],k[1]),min(r[2],k[2]),min(r[3],k[3])]
    if r[0]<a[0]: o.append([r[0],r[1],a[0],r[3]])
    if a[2]<r[2]: o.append([a[2],r[1],r[2],r[3]])
    if r[1]<a[1]: o.append([a[0],r[1],a[2],a[1]])
    if a[3]<r[3]: o.append([a[0],a[3],a[2],r[3]])
    return o
i=t.index('OBS'); obs=t[i:]
def sub(m):
    l,body=m[1],m[2]
    if l not in S: return m[0]
    R=[[float(x) for x in r.split()] for r in re.findall(r"RECT ([\d. -]+);",body)]
    for o in ok:
        if o[1]!=l: continue
        sp=S[l]+.02; k=(o[3]-sp,o[4]-.01,o[5]+sp,o[6]+.01) if l=='met4' else (o[3]-.01,o[4]-sp,o[5]+.01,o[6]+sp)
        R=[q for r in R for q in cut(r,k)]
    return 'LAYER %s ;\n'%l+''.join('        RECT %.3f %.3f %.3f %.3f ;\n'%tuple(r) for r in R if r[2]-r[0]>.005 and r[3]-r[1]>.005)+'      '
open('/fp/out/cim_bit_macro.lef','w').write(t[:i]+re.sub(r"LAYER (\S+) ;(.*?)(?=LAYER|END)",sub,obs,flags=re.S))
open('/fp/out/corridors.txt','w').write(''.join('%s %s %s %.3f %.3f %.3f %.3f\n'%o for o in ok))
