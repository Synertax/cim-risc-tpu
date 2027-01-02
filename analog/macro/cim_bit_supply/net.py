# Counts the devices of an extracted supply cell by the nets they join: python3 net.py <file.spice>
import re,sys,collections
t=open(sys.argv[1]).read().replace('\n+',' '); subs={m[1]:(m[2].split(),m[3]) for m in re.finditer(r'\.subckt (\S+) (.*?)\n(.*?)\.ends',t,re.S)}; top=sys.argv[2]; c=collections.Counter()
def walk(s,env):
    for l in subs[s][1].splitlines():
        if not l.startswith('X'): continue
        w=[x for x in l.split()[1:] if '=' not in x]; m=re.search(r'\bm=(\d+)',l); n=[env.get(x,s+'.'+x if s!=top else x) for x in w[:-1]]
        if w[-1] in subs: walk(w[-1],dict(zip(subs[w[-1]][0],n)))
        else: 
            q=dict(x.split('=') for x in l.split() if '=' in x); c[w[-1],tuple(n),q.get('w'),q.get('l')]+=int(m[1]) if m else 1
print('ports',subs[top][0]); walk(top,{p:p for p in subs[top][0]})
for k,v in sorted(c.items(),key=str)[:30]: print('%6d %s %s w=%s l=%s'%(v,k[0].replace('sky130_fd_pr__',''),' '.join(k[1]),k[2],k[3]))
