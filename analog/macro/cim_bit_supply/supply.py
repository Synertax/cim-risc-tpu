# Draws the supply blocks beside the in-memory block:
#   cim_bit_supply  strip at its right edge: capacitor of the main supply (VDDM, VSSM), the 0.25 V source (five resistors, MIM capacitor)
#   cim_bit_qcap    band above and below it: capacitor of the quiet supply (VDDQ, VSSQ)
# y = 0 is the bottom edge of the in-memory block in the strip, x = 0 its right edge. In the band x = 0 is its left edge and the top of the band touches the block.
# klayout -b -r supply.py -rd res=<gds of one resistor> -rd out=<folder> [-rd plant=<mistake>]
import pya, re, json
HB, WB = 1246.29, 572.23            # size of the in-memory block
WS, Y0, Y1 = 130.0, -52.0, HB + 52.0  # strip
plant = globals().get('plant', '')
L = dict(nwell=(64, 20), diff=(65, 20), tap=(65, 44), poly=(66, 20), licon=(66, 44), npc=(95, 20), nsdm=(93, 44), psdm=(94, 20), li=(67, 20), mcon=(67, 44), m1=(68, 20), via=(68, 44), m2=(69, 20), via2=(69, 44),
         m3=(70, 20), via3=(70, 44), m4=(71, 20), via4=(71, 44), m5=(72, 20), capm=(89, 44), cap2m=(97, 44), t1=(68, 5), t4=(71, 5), t5=(72, 5), p4=(71, 16), p5=(72, 16), edge=(235, 4))
ly = pya.Layout(); ly.dbu = .001; LI = {k: ly.layer(*v) for k, v in L.items()}


class Cell:
    def __init__(s, name): s.c = ly.create_cell(name)
    def box(s, l, x0, y0, x1, y1):
        v = [int(round(round(q / .005) * 5)) for q in (x0, y0, x1, y1)]; assert v[2] > v[0] and v[3] > v[1], (l, x0, y0, x1, y1); s.c.shapes(LI[l]).insert(pya.Box(*v))
    def arr(s, l, x0, y0, x1, y1, w, sp, enx, eny=None):
        # as many cuts as fit, centred
        eny = enx if eny is None else eny; p = w + sp; nx = int((x1 - x0 - 2 * enx + sp + 1e-6) // p); ny = int((y1 - y0 - 2 * eny + sp + 1e-6) // p); assert nx > 0 and ny > 0, (l, x0, y0, x1, y1)
        ox = (x0 + x1 - nx * p + sp) / 2; oy = (y0 + y1 - ny * p + sp) / 2; ox = round(ox / .005) * .005; oy = round(oy / .005) * .005
        c = ly.cell(f'cut_{l}') or ly.create_cell(f'cut_{l}')
        if c.is_empty(): c.shapes(LI[l]).insert(pya.Box(0, 0, int(w * 1000), int(w * 1000)))
        s.c.insert(pya.CellInstArray(c.cell_index(), pya.Trans(int(round(ox * 1000)), int(round(oy * 1000))), pya.Vector(int(round(p * 1000)), 0), pya.Vector(0, int(round(p * 1000))), nx, ny))
    def text(s, l, t, x, y): s.c.shapes(LI[l]).insert(pya.Text(t, int(x * 1000), int(y * 1000)))
    def stack(s, a, b, x0, y0, x1, y1):
        # cuts between two metals over the same area
        for lo, v, w, sp, e in (('m1', 'via', .15, .17, .09), ('m2', 'via2', .2, .2, .09), ('m3', 'via3', .2, .2, .09), ('m4', 'via4', .8, .8, .31)):
            if a <= int(lo[1]) < b: s.arr(v, x0, y0, x1, y1, w, sp, e)


PX, PY, LG, WD = 2.28, 11.5, 2.0, 10.0       # finger pitch, row pitch, gate length, width
def row(c, x0, y0, n, split=(3.6, 6.8)):
    """One row of pfet capacitors: gates at the low supply, everything else at the high one. Returns the two metal 1 bars (y0, y1)."""
    x1 = x0 + n * PX + .28
    c.box('diff', x0, y0, x1, y0 + WD); c.box('psdm', x0 - .125, y0 - .125, x1 + .125, y0 + WD + .125)
    c.box('tap', x0, y0 - .75, x1, y0 - .46); c.box('nsdm', x0 - .125, y0 - .875, x1 + .125, y0 - .335)
    for j in range(n): c.box('poly', x0 + .28 + j * PX, y0 - .13, x0 + .28 + j * PX + LG, y0 + WD + .25)
    gx0, gx1 = x0 + .28, x0 + .28 + (n - 1) * PX + LG
    c.box('poly', gx0, y0 + WD + .20, gx1, y0 + WD + .55); c.box('npc', gx0 - .02, y0 + WD + .19, gx1 + .02, y0 + WD + .56)
    c.arr('licon', gx0, y0 + WD + .29, gx1, y0 + WD + .46, .17, .17, .08, 0); c.box('li', gx0, y0 + WD + .205, gx1, y0 + WD + .545)
    c.arr('licon', x0, y0 - .69, x1, y0 - .52, .17, .17, .12, 0); c.box('li', x0, y0 - .75, x1, y0 - .46)
    for j in range(n + 1):
        xc = x0 + .14 + j * PX; c.arr('licon', xc - .085, y0 + .05, xc + .085, y0 + WD - .05, .17, .17, 0, .06); c.box('li', xc - .085, y0 - .6, xc + .085, y0 + WD)
        c.arr('mcon', xc - .085, y0 + .1, xc + .085, y0 + split[0] - .1, .17, .19, 0)
    c.arr('mcon', gx0, y0 + WD + .29, gx1, y0 + WD + .46, .17, .19, .08, 0); c.arr('mcon', x0, y0 - .69, x1, y0 - .52, .17, .19, .12, 0)
    hi, lo = (y0 - .72, y0 + split[0]), (y0 + split[1], y0 + WD + .49)
    c.box('m1', x0 - .06, hi[0], x1 + .06, hi[1]); c.box('m1', x0 - .06, lo[0], x1 + .06, lo[1])
    return hi, lo


info = {}
# ---------------------------------------------------------------- strip
S = Cell('cim_bit_supply'); cor = [l.split() for l in open('/fp/out/corridors.txt')]; fingers = 0
RES = (14.0, 62.0, 4)                         # the first four rows leave x 14 to 62 to the resistors
S.box('nwell', 62.3, Y0 + .6, WS - .4, Y1 - .6); S.box('nwell', .9, Y0 + .9 + RES[2] * PY - .3, WS - .4, Y1 - .6)
rows = []; k = 0
while True:
    y = Y0 + 1.9 + k * PY
    if y + WD + 1.2 > Y1: break
    x0 = 1.3 if k >= RES[2] else RES[1] + .8; n = int((WS - .9 - x0 - .28) // PX); hi, lo = row(S, x0, y, n); fingers += n; rows.append((x0, x0 + n * PX + .28, hi, lo)); k += 1
COL = [(16 + 14.2 * i, 25.5 + 14.2 * i, 'VDDM' if i % 2 == 0 else 'VSSM') for i in range(8)]
MY0, MY1 = 408.0, 838.0                       # MIM capacitor of the 0.25 V line
parts = ((Y0 + 1, MY0 - 8), (MY1 + 8, Y1 - 1))
for x0, x1, net in COL:
    S.box('m2', x0, Y0 + 1, x1, Y1 - 1)
    for a, b in parts: S.box('m3', x0, a, x1, b); S.box('m4', x0, a, x1, b)
    for rx0, rx1, hi, lo in rows:
        b = hi if net == 'VDDM' else lo
        if rx0 < x0: S.arr('via', x0, b[0], x1, b[1], .15, .35, .1)
        yc = (lo[1] + hi[0]) / 2
        if any(p < yc - 3 and yc + 3 < q for p, q in parts): S.arr('via2', x0, yc - 2, x1, yc + 2, .2, .3, .1); S.arr('via3', x0, yc - 2, x1, yc + 2, .2, .3, .1)
for net, lay, side, a, b, c_, d in cor:       # the rows of the block go on through the strip
    if lay == 'met5' and side == 'E':
        y0, y1 = float(b), float(d); S.box('m5', 0, y0, WS, y1); m = {'VPWR': 'VDDM', 'VGND': 'VSSM'}[net]; S.text('t5', m, .5, (y0 + y1) / 2); S.box('p5', 0, y0, 1, y1)
        for x0, x1, n_ in COL:
            if n_ == m: S.arr('via4', x0, max(y0, (y0 + y1) / 2 - 1.5) if y1 - y0 >= 1.6 else y0, x1, y1, .8, .8, .31, .31)
# bars of the quiet supply: (net, distance from the block)
BAR = {'VDDQ': (3, 15), 'VSSQ': (18, 30)}
for net, (a, b) in BAR.items():
    for y0, y1 in ((-b, -a), (HB + a, HB + b)): S.box('m5', 0, y0, WS, y1); S.text('t5', net, .5, (y0 + y1) / 2); S.box('p5', 0, y0, 1, y1)
# 0.25 V: lanes, plates
S.box('m4', .4, -46, 3.4, MY0); S.box('m4', 0, MY0, 128.4, MY1); S.text('t4', 'VCM', .5, MY0 + 5); S.box('p4', 0, MY0, 1, MY1)
for a, b, bar in ((-30, MY0 - 6, (-30, -18)), (MY1 + 6, HB + 30, (HB + 18, HB + 30))):
    S.box('m4', 5, a, 13, b); S.arr('via4', 5, bar[0], 13, bar[1], .8, .8, .31)
    e = (MY0 - 13, MY0 - 6.5) if a < 0 else (MY1 + 6.5, MY1 + 13)
    S.arr('via3', 5, e[0], 13, e[1], .2, .3, .1); S.arr('via4', 5, e[0], 13, e[1], .8, .8, .31)
S.box('m3', 4.2, MY0, 128.4, MY1); S.box('m5', 4.2, MY0, 128.4, MY1)
for a, b in ((MY0 - 13, MY0), (MY1, MY1 + 13)): S.box('m3', 5, a, 13, b); S.box('m5', 5, a, 13, b)
nm = 0
for i in range(4):
    for j in range(14):
        x, y = 5.0 + 30.7 * i, MY0 + .6 + 30.7 * j
        S.box('capm', x, y, x + 29.8, y + 29.8); S.box('cap2m', x, y, x + 29.8, y + 29.8); S.arr('via3', x, y, x + 29.8, y + 29.8, .2, .8, .3); S.arr('via4', x, y, x + 29.8, y + 29.8, .8, 1.2, .5); nm += 1
# resistors: three in series to VDDQ, two in parallel to VSSQ. One unit comes from Magic, its ends are on metal 1
r = pya.Layout(); r.read(res); rc = ly.create_cell('cim_bit_res'); rc.copy_tree(r.top_cell());
for i_ in ly.layer_indexes():             # its own labels R1, R2 would join all ends by name
    for sh in [q for q in rc.shapes(i_).each() if q.is_text()]: rc.shapes(i_).erase(sh)
rb = rc.bbox(); rw, rh = rb.width() * ly.dbu, rb.height() * ly.dbu
ends = sorted((b.bbox() for b in pya.Region(rc.begin_shapes_rec(ly.layer(68, 20))).merged().each()), key=lambda b: b.bottom); assert len(ends) == 2, len(ends)
RY = Y0 + 6; rx = [17.5 + 8.6 * i for i in range(5)]; E = []
for x in rx:
    S.c.insert(pya.CellInstArray(rc.cell_index(), pya.Trans(int(round(x * 1000)) - rb.left, int(round(RY * 1000)) - rb.bottom))); d = (x - rb.left * ly.dbu, RY - rb.bottom * ly.dbu)
    E.append([(b.left * ly.dbu + d[0], b.bottom * ly.dbu + d[1], b.right * ly.dbu + d[0], b.top * ly.dbu + d[1]) for b in ends])
def bar(i, a, j, b_, dy=0):                   # metal 1 from end a of resistor i to end b_ of resistor j (same height)
    p, q = E[i][a], E[j][b_]; S.box('m1', p[0], p[1], q[2], p[3])
# 0,1,2 in series: top of 0 to VDDQ, bottom 0-1, top 1-2, bottom of 2 is VCM and goes on to the bottoms of 3 and 4; their tops are VSSQ
bar(0, 0, 1, 0); bar(1, 1, 2, 1); bar(2, 0, 4, 0); bar(3, 1, 4, 1)
def up(x0, y0, x1, y1, to):                   # stack of all metals from 1 up
    for m in range(1, to + 1): S.box(f'm{m}', x0, y0, x1, y1)
    S.stack(1, to, x0, y0, x1, y1)
G = [(25.5 + 14.2 * i + .6, 30.2 + 14.2 * i - .6) for i in range(3)]      # gaps between the straps, 3.5 um wide
# VDDQ: from the bar on metal 5 (y -15 to -3) down in gap 0, metal 1 to the top of resistor 0
up(G[0][0], -12, G[0][1], -6, 4); S.arr('via4', G[0][0], -12, G[0][1], -6, .8, .8, .31); t = E[0][1]; S.box('m1', t[0], t[1], t[2], -8); S.box('m1', t[0], -10, G[0][1], -6.5)
# VSSQ: from the bar (y -30 to -18) in gap 2 to the tops of 3 and 4
up(G[2][0], -29, G[2][1], -20, 4); S.arr('via4', G[2][0], -29, G[2][1], -20, .8, .8, .31); t = E[3][1]; S.box('m1', t[0], t[1], t[2], -20); S.box('m1', t[0], -24, G[2][1], -20)
if plant == 'short': S.box('m1', E[0][1][0], E[0][1][1], E[2][1][2], E[0][1][3])
# VCM: metal 1 below the resistors to the lane on metal 4 at the left
t = E[2][0]; yb = Y0 + 2.2; S.box('m1', t[0], yb, t[2], t[3]); S.box('m1', .4, yb, t[2], yb + 2.2); up(.4, yb, 3.4, yb + 6.5, 4)
S.text('t4', 'VDDM', COL[0][0] + 2, 300); S.text('t4', 'VSSM', COL[1][0] + 2, 300); S.box('edge', 0, Y0, WS, Y1)
info['strip'] = dict(fingers=fingers, gate_um2=fingers * LG * WD, mim_units=nm, mim_um2=nm * 29.8 ** 2 * 2, size=[WS, Y1 - Y0], resistor=[rw, rh])

# ---------------------------------------------------------------- band
B = Cell('cim_bit_qcap'); HQ = 36.0; fq = 0; RAIL = [(25.19, 37.19, 'VDDQ'), (38.19, 50.19, 'VSSQ'), (522.23, 534.23, 'VSSQ'), (535.23, 547.23, 'VDDQ')]; nq = int((WB - 2.6 - .28) // PX)
B.box('nwell', .5, .4, WB - .5, HQ - .2)
for net, (a, b) in BAR.items(): B.box('m5', 0, HQ - b, WB, HQ - a); B.text('t5', net, 300, HQ - (a + b) / 2); B.box('p5', 0, HQ - b, 1, HQ - a)
for x0, x1, net in RAIL:
    for m in (2, 3, 4): B.box(f'm{m}', x0, .8, x1, HQ if m == 4 else HQ - .4)
    a, b = BAR[net]; B.arr('via4', x0, HQ - b, x1, HQ - a, .8, .8, .31); B.box('p4', x0, HQ - 1, x1, HQ); B.text('t4', net, (x0 + x1) / 2, HQ - .5)
for k in range(3):
    y = 1.55 + k * PY; hi, lo = row(B, 1.3, y, nq, (4.75, 5.15)); fq += nq
    for x0, x1, net in RAIL:
        b = hi if net == 'VDDQ' else lo; B.arr('via', x0, b[0], x1, b[1], .15, .3, .1); B.arr('via2', x0, b[0], x1, b[1], .2, .3, .1); B.arr('via3', x0, b[0], x1, b[1], .2, .3, .1)
B.box('edge', 0, 0, WB, HQ); info['band'] = dict(fingers=fq, gate_um2=fq * LG * WD, size=[WB, HQ])
if plant == 'space': S.box('m4', 25.5, 110, 30.0, 110.3)          # 0.2 um from the next strap
for c in ('cim_bit_supply', 'cim_bit_qcap'):
    ly.cell(c).flatten(-1, True)          # Magic reads each cell alone, so a cut in a cell of its own would lose the metals around it
    o = pya.SaveLayoutOptions(); o.add_cell(ly.cell(c).cell_index()); ly.write(f'{out}/{c}{"_" + plant if plant else ""}.gds', o)
json.dump(info, open(f'{out}/supply.json', 'w'), indent=1); print(json.dumps(info))
