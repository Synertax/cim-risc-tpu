#!/usr/bin/env python3
"""Timing files of the repaired OpenRAM memories, from the PDK's file and the numbers of the layout simulation (timing.json).
mklib.py <timing.json> <PDK lib folder> <out folder>
Changed against the PDK's file (tt 1.8 V 25 C, analytical, read delay 0.4 ns):
  - read delay after the falling clock edge: simulated, slowest of both ports, for each corner. The slope over the load is the PDK's, scaled
  - a second arc from the rising clock edge: the output goes back to its idle level that early (for hold checks)
  - hold time of all inputs: the clock passes a buffer inside the memory before it reaches the input flip-flops
Setup times are the PDK's. They are on the safe side, because the same buffer delays the clock."""
import gzip, json, os, re, sys
T = json.load(open(sys.argv[1])); src, out = sys.argv[2], sys.argv[3]; LOAD = 0.02
os.makedirs(out, exist_ok=True)
for macro, corners in T.items():
    raw = os.path.join(src, macro + '_TT_1p8V_25C.lib'); raw = raw if os.path.exists(raw) else raw + '.gz'
    t0 = (gzip.open if raw.endswith('.gz') else open)(raw, 'rt').read()
    for corner, v in corners.items():
        proc, temp, volt = re.fullmatch(r'(\w\w)_(n?\d+)C_(\dv\d+)', corner).groups(); temp = temp.replace('n', '-'); volt = volt.replace('v', '.')
        idx = [float(x) for x in re.search(r'CELL_TABLE\)\{.*?index_2\("([^"]*)"', t0, re.S)[1].split(',')]
        def rows(f): return 'values("' + '",\\\n                   "'.join(', '.join('%.3f' % f(i) for i in range(3)) for _ in range(3)) + '");'
        slope = (0.529 - 0.383) / (idx[2] - idx[0]) * v['read'] / 5.0           # ns per pF
        read = rows(lambda i: v['read'] + slope * (idx[i] - LOAD)); keep = rows(lambda i: v['idle'])
        def dout(m):
            s = m[0]; a = re.search(r'timing\(\)\s*\{.*?timing_type : falling_edge;.*?(cell_rise.*?\}\s*cell_fall.*?\})', s, re.S)
            new = re.sub(r'values\([^;]*;', lambda _: read, a[1]); body = a[0].replace(a[1], new)
            end = s.index(a[0]) + len(a[0]); rest = s[end:]; depth = 1; k = 0
            while depth: depth += {'{': 1, '}': -1}.get(rest[k], 0); k += 1
            arc = body + rest[:k]; early = arc.replace('falling_edge', 'rising_edge').replace(read, keep)
            return s[:s.index(a[0])] + arc + '\n            ' + early + rest[k:]
        t, n = re.subn(r'bus\(dout[01]\)\{.*?(?=\n\s*bus\(|\Z)', dout, t0, flags=re.S); assert n == 2, n
        def hold(m): return re.sub(r'values\([^;]*;', lambda _: rows(lambda i: v['hold']), m[0])
        t, n = re.subn(r'timing_type : hold_rising;.*?rise_constraint.*?\}\s*fall_constraint.*?\}', hold, t, flags=re.S); assert n >= 7, n
        t = t.replace(macro + '_TT_1p8V_25C_lib', f'{macro}_{corner}').replace('voltage : 1.8 ;', f'voltage : {volt} ;').replace('temperature : 25;', f'temperature : {temp};')
        t = t.replace('nom_voltage : 1.8;', f'nom_voltage : {volt};').replace('nom_temperature : 25;', f'nom_temperature : {temp};').replace('VCCD1, 1.8', f'VCCD1, {volt}')
        assert t.count('{') == t.count('}')
        open(f'{out}/{macro}_{corner}.lib', 'w', newline='\n').write(t)
        print(macro, corner, v)
