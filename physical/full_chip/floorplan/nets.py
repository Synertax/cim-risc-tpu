# Which nets cross the crowded spots: nets.py <cong> x0 y0 x1 y1
import re,sys,collections
x0,y0,x1,y1=map(float,sys.argv[2:6]); c=collections.Counter()
for v in re.finditer(r'srcs: (.*?)\n\s*comment: .*?\n\s*bbox = \(([-\d.]+), ([-\d.]+)\)',open(sys.argv[1]).read()):
    if x0<=float(v[2])<x1 and y0<=float(v[3])<y1:
        for n in v[1].split(): c[n[4:]]+=1
print(len(c),'nets'); k=collections.Counter(); w=collections.Counter()
for n,q in c.items(): s=re.sub(r'\d+','#',n); k[s]+=1; w[s]+=q
for s,q in w.most_common(14): print(q,k[s],s)
print([n for n,_ in c.most_common(25)])
