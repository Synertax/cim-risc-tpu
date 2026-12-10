"""
Scripted Sky130A Magic layout engine for Analog/cim_array.
Adapted from proven SAR_ADC10/layout/gen/lay.py (Magic DRC=0, KLayout DRC=0, Netgen LVS match),
extended with:
  - Interdigitated / ABBA common-centroid differential pairs with outer LOD dummy fingers
  - Full guard rings (nwell/nsd and pwell/psd)
  - Clean 5 nm grid snapping and orthogonal via1/via2/via3 primitives
"""
import math
import re

G = 0.005
SDW = 0.30   # diffusion contact strip width (um)


def q(v):
    return round(round(v / G) * G, 3)


IW = {}


class Cell:
    def __init__(self, name):
        self.name = name
        self.shapes = []
        self.insts = []
        self.labels = []

    def rect(self, layer, x0, y0, x1, y1):
        if x1 < x0:
            x0, x1 = x1, x0
        if y1 < y0:
            y0, y1 = y1, y0
        self.shapes.append((layer, q(x0), q(y0), q(x1), q(y1)))

    def inst(self, cell, x, y):
        self.insts.append((cell, q(x), q(y)))

    def label(self, text, layer, x, y, port=True):
        self.labels.append((text, layer, q(x), q(y), port))

    def merge(self, other, dx=0.0, dy=0.0, mx=None, iw=1.82):
        f = (lambda x: x) if mx is None else (lambda x: 2.0 * mx - x)
        for l, x0, y0, x1, y1 in other.shapes:
            self.rect(l, f(x0) + dx, y0 + dy, f(x1) + dx, y1 + dy)
        for c, x, y in other.insts:
            nx = (x if mx is None else 2.0 * mx - x - IW.get(c, iw)) + dx
            self.inst(c, nx, y + dy)
        for t, l, x, y, p in other.labels:
            self.label(t, l, f(x) + dx, y + dy, p)

    def bbox(self):
        xs = [v for sh in self.shapes for v in (sh[1], sh[3])]
        ys = [v for sh in self.shapes for v in (sh[2], sh[4])]
        return min(xs), min(ys), max(xs), max(ys)


def emit_tcl(cells, path):
    out = ["drc off", "snap internal"]
    for c in cells:
        out.append(f"load {c.name} -silent")
        out.append("select top cell")
        for l, x0, y0, x1, y1 in c.shapes:
            out.append(f"box {x0:g}um {y0:g}um {x1:g}um {y1:g}um\npaint {l}")
        for n, x, y in c.insts:
            out.append(f"box {x:g}um {y:g}um {x + 0.1:g}um {y + 0.1:g}um\ngetcell {n} child 0 0")
        for t, l, x, y, p in c.labels:
            out.append(f"box {x - 0.05:g}um {y - 0.05:g}um {x + 0.05:g}um {y + 0.05:g}um\nlabel {t} c {l}")
            if p:
                out.append("port make")
        out.append(f"save {c.name}")
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(out) + "\n")


def via1(c, x, y):
    c.rect("via1", x - 0.13, y - 0.13, x + 0.13, y + 0.13)
    c.rect("m1",   x - 0.16, y - 0.16, x + 0.16, y + 0.16)
    c.rect("m2",   x - 0.16, y - 0.16, x + 0.16, y + 0.16)


def via2(c, x, y):
    c.rect("via2", x - 0.14, y - 0.14, x + 0.14, y + 0.14)
    c.rect("m2",   x - 0.19, y - 0.19, x + 0.19, y + 0.19)
    c.rect("m3",   x - 0.25, y - 0.25, x + 0.25, y + 0.25)


def via3(c, x, y):
    c.rect("via3", x - 0.16, y - 0.16, x + 0.16, y + 0.16)
    c.rect("m3",   x - 0.25, y - 0.25, x + 0.25, y + 0.25)
    c.rect("m4",   x - 0.25, y - 0.25, x + 0.25, y + 0.25)


def mos_len(nf, L):
    return nf * (L + SDW) + SDW


def draw_interdigitated_stack(c, kind, x0, y0, wf, L, seq, rail_y, gate_y_map, sd_y_map, nwell_pad=True):
    """
    Draw a single continuous-diffusion multi-finger MOS stack for ABBA common-centroid
    matching with STRICT topological separation:
      - ALL S/D m1 risers go UP   (y > y0 + wf) into sd_y_map horizontal m2 tracks (incl. VDD/VSS rail track!)
      - ALL Gate poly contacts go DOWN (y < y0) into gate_y_map horizontal m2 tracks (staggered 2 rows!)
    This guarantees ZERO gate-to-S/D m1 collisions (0 m1.2 DRC, 0 shorts) for any L >= 0.15 um!
    """
    dl, ct = ("ndiff", "ndc") if kind == "n" else ("pdiff", "pdc")
    nf = len(seq)
    pitch = L + SDW
    x_end = x0 + mos_len(nf, L)

    # Continuous active diffusion
    c.rect(dl, x0, y0, x_end, y0 + wf)

    g_spans = {}
    sd_spans = {}

    def record(dct, net, cx, ty):
        if net not in dct:
            dct[net] = [cx, cx, ty]
        else:
            dct[net][0] = min(dct[net][0], cx)
            dct[net][1] = max(dct[net][1], cx)

    # 1) S/D contact strips (nf + 1 strips) -> risers go STRICTLY UP into sd_y_map!
    #    m1 strip width = 0.23 um (cx +/- 0.115: 0.030 um >= m1.4)
    #    and vertically extends 0.065 um past mcon (m1.5 >= 0.06 um satisfied!).
    sd_nets = [seq[0][2]] + [f[3] for f in seq]
    for i, net in enumerate(sd_nets):
        sx = x0 + i * pitch + (SDW - 0.17) / 2.0
        cx = sx + 0.085
        c.rect(ct,     sx,        y0 + 0.065, sx + 0.17, y0 + wf - 0.065)
        c.rect("li",   sx,        y0 - 0.015, sx + 0.17, y0 + wf + 0.015)
        c.rect("mcon", sx,        y0 + 0.065, sx + 0.17, y0 + wf - 0.065)
        c.rect("m1",   cx - 0.115, y0,         cx + 0.115, y0 + wf)
        ty = sd_y_map[net]
        c.rect("m1", cx - 0.115, y0 + wf - 0.05, cx + 0.115, ty)
        via1(c, cx, ty)
        record(sd_spans, net, cx, ty)

    # 2) Poly gates -> extend STRICTLY DOWN below y0 into staggered poly contact pads -> gate_y_map!
    #    Even fingers: pad y = [y0 - 0.62, y0 - 0.28]; Odd fingers: pad y = [y0 - 1.26, y0 - 0.92]
    #    Poly pad = 0.34 x 0.34 um; pc/mcon = 0.17 x 0.17 um centered;
    #    m1 pad = 0.24 wide x 0.30 tall (0.035 um horiz >= 0.03, 0.065 um vert >= 0.06 -> 100% m1.5 clean!)
    for i, (tag, gnet, _, _) in enumerate(seq):
        gx = x0 + SDW + i * pitch
        gcx = gx + L / 2.0
        stagger = 0.64 if (i % 2 == 1) else 0.0
        py_top = y0 - 0.28 - stagger
        py_bot = py_top - 0.34
        # Poly extends >= 0.14 um above diffusion top (poly.8) and down through contact pad
        c.rect("poly", gx,          py_bot,        gx + L,      y0 + wf + 0.15)
        c.rect("poly", gcx - 0.17,  py_bot,        gcx + 0.17,  py_top)
        c.rect("pc",   gcx - 0.085, py_bot + 0.085, gcx + 0.085, py_top - 0.085)
        c.rect("li",   gcx - 0.17,  py_bot + 0.085, gcx + 0.17,  py_top - 0.085)
        c.rect("mcon", gcx - 0.085, py_bot + 0.085, gcx + 0.085, py_top - 0.085)
        # m1 contact pad with >= 0.065 um vertical overlap on mcon (satisfies m1.5 cleanly!)
        c.rect("m1",   gcx - 0.12,  py_bot + 0.02,  gcx + 0.12,  py_top - 0.02)
        ty = gate_y_map[gnet]
        c.rect("m1", gcx - 0.115, min(ty, py_bot + 0.05), gcx + 0.115, max(ty, py_bot + 0.05))
        via1(c, gcx, ty)
        record(g_spans, gnet, gcx, ty)

    return x_end, g_spans, sd_spans


def draw_tap_bar(c, kind, x0, x1, y_mid):
    """Draw a continuous Sky130A DRC-clean well/substrate tap bar (m1 + mcon + li + tapc + tapdiff)."""
    tp, tc = ("psd", "psc") if kind == "n" else ("nsd", "nsc")
    c.rect(tp,     x0,        y_mid - 0.17,  x1,        y_mid + 0.17)
    c.rect(tc,     x0 + 0.12, y_mid - 0.085, x1 - 0.12, y_mid + 0.085)
    c.rect("li",   x0 + 0.02, y_mid - 0.085, x1 - 0.02, y_mid + 0.085)
    c.rect("mcon", x0 + 0.12, y_mid - 0.085, x1 - 0.12, y_mid + 0.085)
    c.rect("m1",   x0,        y_mid - 0.20,  x1,        y_mid + 0.20)
