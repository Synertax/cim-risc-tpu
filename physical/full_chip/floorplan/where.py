# Map of missing tracks from a congestion report: python3 where.py file
import re,sys,collections
t=open(sys.argv[1]).read(); c=collections.Counter(); m=collections.Counter(); N=14
bl=[(l.split()[0],[float(x) for x in l.split()[1:]]) for l in open('/fp/out/blocks.txt')]; W=2860 if len(sys.argv)>2 else 2800
for v in re.finditer(r'capacity:\s*(\d+) usage:\s*(\d+).*?\n\s*bbox = \(([-\d.]+), ([-\d.]+)\) - \(([-\d.]+), ([-\d.]+)\)(?: on Layer (\S+))?',t,re.S):
    x=(float(v[3])+float(v[5]))/2; y=(float(v[4])+float(v[6]))/2; e=int(v[2])-int(v[1]); m[int(x//200),int(y//200)]+=e
    k=[n for n,b in bl if b[0]<x<b[2] and b[1]<y<b[3]]; c[('over '+k[0]) if k else 'free area']+=e; c['layer '+str(v[7])]+=e
print('missing tracks',sum(m.values())); [print('  ',k,n) for k,n in c.most_common(16)]
print('map 200 x 200 um, top first'); [print('   ',' '.join('%5d'%m[i,j] for i in range(N))) for j in range(N-1,-1,-1)]
