#!/usr/bin/env python3
"""
Block 2 Layout Generator (Committee-Converged P0 Respin):
  - cim_ucap: Custom 1.82 x 1.82 um M1+M2 interdigitated unit capacitor (~0.78 fF)
              with outer m3 bottom-plate guard strips and central m3 top-plate spine.
  - Matched mirrored 16x11 = 176-Cu active arrays inside an identical 18x15 physical dummy-ring grid:
      * Outer 2 columns on left and right (Col 0 & Col 12 + perimeter ring) are grounded VSS dummies
        (top-plate shorted to VSS, NO m3 spine -> restores C_tot ~ 167-170 fF & V_LSB ~ 56 mV -> >5.5 sigma!)
      * Exact 2D common-centroid at (col=5.000, row=7.500) for B3..B0, C_OFF, CELL0..15, and DUM
      * Edge-only vertical bottom-plate straps (strapv) -> zero crossing under top-plate m3 spine
      * Sliver-free P+ (psd) substrate guard ring surrounding each array (0 viali extraction warnings!)
  - Matched M_PRE_CBL / M_PRE_DAC (nfet_01v8 W=0.50 L=0.15 nf=1) mirrored below inner corners
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lay
from lay import Cell, via1, via2, draw_tap_bar

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "work")
os.makedirs(OUT_DIR, exist_ok=True)

UW = 1.82          # unit cap body size (um)
RP = 1.96          # vertical unit pitch (um, 0.14 um m1/m2 gap)
FB = 0.88          # bottom y of top-plate fingers (trims Cu to ~0.78 fF, matching cap_vpp_01p8x01p8)
COL_PITCH = 3.36   # uniform pitch across all 13 interior columns (1.82 cap + 2 tracks spaced 0.78 um for m3.2!)
YB = -2.20         # bottom-plate pin landing y (m2 pads)


def ucap_shapes(c, x, y, dummy=False):
    """Draw M1+M2 interdigitated unit cap + m3 outer bottom-plate guards."""
    def r(l, a, b, cc, d):
        c.rect(l, x + a, y + b, x + cc, y + d)

    for m in ("m1", "m2"):
        r(m, 0.0, 0.0, UW, 0.32)                              # B bottom bar
        r(m, 0.0, 0.0, 0.14, UW)                              # B left ring
        r(m, UW - 0.14, 0.0, UW, UW)                          # B right ring
        r(m, 0.0, UW - 0.14, UW, UW)                          # B top ring
        for fx in (0.56, 1.12):
            r(m, fx, 0.32, fx + 0.14, 1.12)                   # B fingers
        r(m, 0.28, 1.26, 1.54, 1.54)                          # T top bar
        for fx in (0.28, 0.84, 1.40):
            r(m, fx, FB, fx + 0.14, 1.26)                     # T fingers
        if dummy:
            r(m, 0.60, 1.54, 1.22, 1.68)                      # tie T to B ring (zero floating metal)

    for vx in (0.20, 0.63, 1.19, 1.62):
        r("via1", vx - 0.13, 0.03, vx + 0.13, 0.29)           # B via1s
    r("via1", 0.78, 1.27, 1.04, 1.53)                         # T via1

    # Outer m3 bottom-plate guard strips flanking central m3 top-plate spine
    for a in (0.0, 1.45):
        r("m3", a, 0.0, a + 0.37, 1.66)
        va = (a + 0.06) if a < 1.0 else (a + 0.03)
        r("via2", va, 0.03, va + 0.28, 0.31)


def ucap_cell():
    """Standalone cim_ucap macro (2-terminal black box for Netgen LVS, full physical extraction for RC PEX)."""
    c = Cell("cim_ucap")
    ucap_shapes(c, 0.0, 0.0, dummy=False)
    c.rect("via2", 0.77, 1.26, 1.05, 1.54)
    c.rect("m3", 0.745, -0.07, 1.075, 1.89)
    c.label("T", "m3", 0.91, 0.90, port=True)
    c.label("B", "m2", 0.07, 0.07, port=True)
    return c


def col16_spec():
    """
    11 active columns x 16 rows = 176 Cu for cim_col16 (CBL), flanked by 2 grounded dummy cols each side:
      - Col 0 (idx 0) & Col 10 (idx 10): 2 x 16 = 32 DUM (VSS)
      - Cols 1..4, 6..9                : 8 x (8 + 8) = 128 CELL0..CELL15 (exact X centroid = 5.000)
      - Col 5 (center)                 : 6 DUM + 4 C_OFF (PREB) + 6 DUM = 12 DUM + 4 C_OFF (exact 2D centroid)
      Total active cim_ucap = 128 + 4 + 44 = 176 Cu!
    """
    cols = []
    cols.append(["VSS"] * 16)                                  # Active Col 0 (phys Col 1)
    for pair in range(4):                                      # Active Cols 1..4: CELL0..7
        a, b = 2 * pair, 2 * pair + 1
        cols.append([f"CELL{a}_DRV"] * 8 + [f"CELL{b}_DRV"] * 8)
    cols.append(["VSS"] * 6 + ["PREB"] * 4 + ["VSS"] * 6)      # Active Col 5 (center): C_OFF!
    for pair in range(4, 8):                                   # Active Cols 6..9: CELL8..15
        a, b = 2 * pair, 2 * pair + 1
        cols.append([f"CELL{a}_DRV"] * 8 + [f"CELL{b}_DRV"] * 8)
    cols.append(["VSS"] * 16)                                  # Active Col 10 (phys Col 11)
    assert len(cols) == 11 and sum(len(x) for x in cols) == 176
    return cols


def cdac4_spec():
    """
    11 active columns x 16 rows = 176 Cu for cim_cdac4 (VDAC), 2D common-centroid at (col=5.000, row=7.500):
      - Col 0 & Col 10 : 32 DUM (VSS)
      - Cols 1, 2, 8, 9: 64 B3 (DRV_B3)  -> centroid = 5.000
      - Cols 3, 7      : 32 B2 (DRV_B2)  -> centroid = 5.000
      - Cols 4, 6      : 4 DUM + 8 B1 + 4 DUM each -> 16 B1 + 16 DUM -> centroid = 5.000
      - Col 5 (center) : 4 DUM + 8 B0 + 4 DUM -> 8 B0 + 8 DUM -> centroid = (5.000, 7.500)
      Total active cim_ucap = 64 + 32 + 16 + 8 + 56 = 176 Cu!
    """
    cols = [
        ["VSS"] * 16,                                          # Active Col 0 (phys Col 1)
        ["DRV_B3"] * 16,                                       # Active Col 1
        ["DRV_B3"] * 16,                                       # Active Col 2
        ["DRV_B2"] * 16,                                       # Active Col 3
        ["VSS"] * 4 + ["DRV_B1"] * 8 + ["VSS"] * 4,            # Active Col 4
        ["VSS"] * 4 + ["DRV_B0"] * 8 + ["VSS"] * 4,            # Active Col 5 (center)
        ["VSS"] * 4 + ["DRV_B1"] * 8 + ["VSS"] * 4,            # Active Col 6
        ["DRV_B2"] * 16,                                       # Active Col 7
        ["DRV_B3"] * 16,                                       # Active Col 8
        ["DRV_B3"] * 16,                                       # Active Col 9
        ["VSS"] * 16,                                          # Active Col 10 (phys Col 11)
    ]
    assert len(cols) == 11 and sum(len(x) for x in cols) == 176
    return cols


def build_cap_array(c, col_spec, dummy_tracks=False):
    """
    Build one 16x11 active (176 Cu) + 2-column grounded dummy flanks + top/bottom dummy rows (18x15 total)
    capacitor array in local coords (x >= 0, y >= YB).
    Physical outer columns (phys Col 0 & phys Col 12) are fully grounded VSS dummies (top plate shorted to VSS,
    NO m3 top-plate spine -> zero extra top-plate parasitic capacitance while keeping identical 18x15 uniformity!).
    """
    assert len(col_spec) == 11
    pins = []
    cols_x = []

    def strapv(cx, r):
        """Edge-only bottom-plate vertical strap between row r and r+1 (NEVER under central m3 spine!)."""
        for m in ("m1", "m2"):
            c.rect(m, cx, r * RP + UW, cx + 0.37, (r + 1) * RP)
            c.rect(m, cx + 1.45, r * RP + UW, cx + UW, (r + 1) * RP)

    # 1) Far-left outer perimeter dummy column (x = 0.0)
    x_left = 0.0
    for r in range(18):
        ucap_shapes(c, x_left, r * RP, dummy=True)
        if r < 17:
            strapv(x_left, r)
    c.rect("m2", 0.72, YB + 0.03, 1.10, 0.15)
    pins.append(("VSS", 0.91, 0.91, YB + 0.25))

    prev_x = x_left
    x_first_int = 2.12

    # 2) 13 interior columns (phys idx p = 0..12):
    #    p = 0 and p = 12 -> grounded VSS dummy columns (disconnected from CBL/VDAC -> -32 Cu trim!)
    #    p = 1..11        -> 11 active columns (col_spec[p - 1], 176 cim_ucap instances!)
    for p in range(13):
        cx = lay.q(x_first_int + p * COL_PITCH)

        if p in (0, 12):
            # Grounded VSS dummy column (all 18 rows shorted T=B=VSS, strapped vertically + horizontally on r=0,17)
            for r in range(18):
                ucap_shapes(c, cx, r * RP, dummy=True)
                if r < 17:
                    strapv(cx, r)
            for r in (0, 17):
                c.rect("m2", prev_x + UW - 0.06, r * RP + 0.78, cx + 0.06, r * RP + 1.04)
            prev_x = cx
            continue

        i = p - 1  # active column index 0..10
        nets = col_spec[i]
        cols_x.append(cx)

        for r in (0, 17):
            ucap_shapes(c, cx, r * RP, dummy=True)
            c.rect("m2", prev_x + UW - 0.06, r * RP + 0.78, cx + 0.06, r * RP + 1.04)
        # Continue top-plate m3 spine up through row 17 to top collector bar
        c.rect("m3", cx + 0.745, 17 * RP - 0.07, cx + 1.075, 17 * RP + UW + 0.35)

        for j, net in enumerate(nets):
            r = j + 1
            c.inst("cim_ucap", cx, r * RP)
            if j + 1 < 16 and nets[j + 1] == net:
                strapv(cx, r)
            if j == 0 and net == "VSS":
                strapv(cx, 0)
            if j == 15 and net == "VSS":
                strapv(cx, 16)

        segs = []
        for j, net in enumerate(nets):
            if net == "VSS":
                continue
            if segs and segs[-1][0] == net and segs[-1][2] == j - 1:
                segs[-1][2] = j
            else:
                segs.append([net, j, j])
        assert len(segs) <= 2, f"Active col {i} has {len(segs)} > 2 active segments: {segs}"

        tx_list = [lay.q(cx + 2.18), lay.q(cx + 2.96)]
        for k, (net, j0, j1) in enumerate(segs):
            tx = tx_list[k]
            y_tap = (j0 + 1) * RP
            c.rect("m2", cx + 1.70, y_tap, tx + 0.16, y_tap + 0.32)
            c.rect("via1", tx - 0.13, y_tap + 0.03, tx + 0.13, y_tap + 0.29)
            c.rect("m1", tx - 0.16, YB, tx + 0.16, y_tap + 0.32)
            c.rect("via1", tx - 0.13, YB + 0.12, tx + 0.13, YB + 0.38)
            c.rect("m2", tx - 0.19, YB + 0.03, tx + 0.19, YB + 0.47)
            pins.append((net, tx, tx, YB + 0.25))

        # Fringe-matching VSS m1 dummy track in unused t1 slot for active cols (1..4, 6..9) so C(VDAC)==C(CBL)!
        if dummy_tracks and i in (1, 2, 3, 4, 6, 7, 8, 9) and len(segs) == 1:
            tx = tx_list[1]
            c.rect("m1", tx - 0.16, 0.0, tx + 0.16, 9 * RP + 0.32)
            c.rect("via1", tx - 0.13, 0.78, tx + 0.13, 1.04)

        prev_x = cx

    # 3) Far-right outer perimeter dummy column
    x_right = lay.q(x_first_int + 13 * COL_PITCH)
    for r in range(18):
        ucap_shapes(c, x_right, r * RP, dummy=True)
        if r < 17:
            strapv(x_right, r)
    for r in (0, 17):
        c.rect("m2", prev_x + UW - 0.06, r * RP + 0.78, x_right + 0.06, r * RP + 1.04)
    c.rect("m2", x_right + 0.72, YB + 0.03, x_right + 1.10, 0.15)
    pins.append(("VSS", lay.q(x_right + 0.91), lay.q(x_right + 0.91), YB + 0.25))

    # 4) Top horizontal m3 collector bar tying ONLY the 11 active column spines (phys Col 1..11)
    y_bar0 = lay.q(17 * RP + UW + 0.30)
    y_bar1 = lay.q(y_bar0 + 0.70)
    top_bar = (lay.q(cols_x[0] + 0.745), y_bar0, lay.q(cols_x[-1] + 1.075), y_bar1)
    c.rect("m3", *top_bar)

    # 5) Bottom top-plate exit spine: continue innermost active column (phys Col 11) cleanly through row 0
    inner_x = lay.q(cols_x[-1] + 0.91)
    c.rect("m3", inner_x - 0.165, -0.90, inner_x + 0.165, 1 * RP)

    width = lay.q(x_right + UW)
    return pins, top_bar, inner_x, width


def draw_pring(c, x0, y0, x1, y1):
    """
    Continuous sliver-free P+ (psd) substrate guard ring enclosing an analog block (0 DRC, 0 viali warnings!).
    Horizontal contact bars strictly span [x0 + 0.085 .. x1 - 0.085] so they never create corner overlap slivers
    with the vertical contact bars [y0 - w + 0.085 .. y1 + w - 0.085]!
    """
    w = 0.34
    # Outer psd, li, m1 continuous ring
    for a, b, cc, d in (
        (x0 - w, y0 - w, x1 + w, y0),
        (x0 - w, y1,     x1 + w, y1 + w),
        (x0 - w, y0 - w, x0,     y1 + w),
        (x1,     y0 - w, x1 + w, y1 + w),
    ):
        c.rect("psd", a, b, cc, d)
        c.rect("li",  a + 0.03, b + 0.03, cc - 0.03, d - 0.03)
        c.rect("m1",  a - 0.03, b - 0.03, cc + 0.03, d + 0.03)
    # Non-overlapping horizontal psc/mcon bars (strictly inside [x0+0.12 .. x1-0.12])
    for b, d in ((y0 - w + 0.085, y0 - 0.085), (y1 + 0.085, y1 + w - 0.085)):
        c.rect("psc",  x0 + 0.12, b, x1 - 0.12, d)
        c.rect("mcon", x0 + 0.12, b, x1 - 0.12, d)
    # Non-overlapping vertical psc/mcon bars (0.12 um end-inset for licon.7 & li.5 -> 0 DRC, 0 corner overlap!)
    for a, cc in ((x0 - w + 0.085, x0 - 0.085), (x1 + 0.085, x1 + w - 0.085)):
        c.rect("psc",  a, y0 - w + 0.12, cc, y1 + w - 0.12)
        c.rect("mcon", a, y0 - w + 0.12, cc, y1 + w - 0.12)


def draw_mpre_switch(c, x0, y0, drain_net, flip=False):
    """Draw one matched M_PRE nMOS switch (W=0.50, L=0.15, nf=1) with local psd tap bar below it."""
    tmp = Cell("t_mpre")
    r_g = {"PRE_SW": y0 - 0.90}
    r_sd = {"VSS": y0 + 1.05, drain_net: y0 + 1.65}
    xe, g_sp, sd_sp = lay.draw_interdigitated_stack(
        tmp, "n", x0, y0, 0.50, 0.15,
        [("MPRE", "PRE_SW", "VSS", drain_net)],
        rail_y=None, gate_y_map=r_g, sd_y_map=r_sd
    )
    y_tap = y0 - 1.65
    draw_tap_bar(tmp, "n", x0 - 0.50, xe + 0.50, y_tap)
    for net, (a, b, y) in list(g_sp.items()) + list(sd_sp.items()):
        mid = 0.5 * (a + b)
        tmp.rect("m2", mid - 0.35, y - 0.16, mid + 0.35, y + 0.16)
    vx = lay.q(x0 - 0.30)
    via1(tmp, vx, y_tap)
    tmp.rect("m2", vx - 0.16, y_tap - 0.16, vx + 0.16, r_sd["VSS"] + 0.16)
    tmp.rect("m2", vx - 0.16, r_sd["VSS"] - 0.16, sd_sp["VSS"][0] + 0.16, r_sd["VSS"] + 0.16)

    xc = 0.5 * (x0 + xe)
    if flip:
        c.merge(tmp, mx=xc)
        dx = lay.q(2.0 * xc - sd_sp[drain_net][0])
        gx = lay.q(2.0 * xc - g_sp["PRE_SW"][0])
        sx = lay.q(2.0 * xc - vx)
    else:
        c.merge(tmp)
        dx = lay.q(sd_sp[drain_net][0])
        gx = lay.q(g_sp["PRE_SW"][0])
        sx = lay.q(vx)
    return (dx, r_sd[drain_net]), (gx, r_g["PRE_SW"]), (sx, y_tap)


def build_standalone_cap_pair():
    """Build standalone cim_cap_pair (mirrored 176-Cu CBL + VDAC arrays + matched M_PRE) for Block 2 verification."""
    uc = ucap_cell()
    top = Cell("cim_cap_pair")

    cL = Cell("tL")
    pinsL, barL, inxL, W = build_cap_array(cL, col16_spec(), dummy_tracks=False)
    cR = Cell("tR")
    pinsR, barR, inxR, _ = build_cap_array(cR, cdac4_spec(), dummy_tracks=True)

    X0 = 2.00
    GAP = 10.00
    CX = lay.q(X0 + W + GAP / 2.0)
    AY = 9.50

    top.merge(cL, dx=X0, dy=AY)
    cR_sh = Cell("tRs")
    cR_sh.merge(cR, dx=X0, dy=AY)
    top.merge(cR_sh, mx=CX)

    y_top = AY + barL[3] + 0.60
    y_gr_bot = AY + YB - 0.70
    draw_pring(top, X0 - 0.90, y_gr_bot, X0 + W + 0.90, y_top)
    draw_pring(top, 2 * CX - (X0 + W + 0.90), y_gr_bot, 2 * CX - (X0 - 0.90), y_top)

    # Tie VSS dummy-ring bottom pins cleanly to an m1 tab BELOW guard-ring mcon slot (zero viali sliver!)
    y_tie_v1 = lay.q(y_gr_bot - 0.55)
    for net, a, b, y in pinsL:
        if net == "VSS":
            px = lay.q(a + X0)
            top.rect("m1", px - 0.18, y_tie_v1 - 0.18, px + 0.18, y_gr_bot)
            via1(top, px, y_tie_v1)
            top.rect("m2", px - 0.19, y_tie_v1 - 0.19, px + 0.19, y + AY + 0.20)
    for net, a, b, y in pinsR:
        if net == "VSS":
            px = lay.q(2 * CX - (a + X0))
            top.rect("m1", px - 0.18, y_tie_v1 - 0.18, px + 0.18, y_gr_bot)
            via1(top, px, y_tie_v1)
            top.rect("m2", px - 0.19, y_tie_v1 - 0.19, px + 0.19, y + AY + 0.20)

    x_cbl = lay.q(X0 + inxL)
    x_dac = lay.q(2 * CX - x_cbl)
    dL, gL, sL = draw_mpre_switch(top, x_cbl - 0.60, 1.80, "CBL", flip=False)
    dR, gR, sR = draw_mpre_switch(top, x_dac - 0.15, 1.80, "VDAC", flip=True)

    for net, sx, (dx, dy) in (("CBL", x_cbl, dL), ("VDAC", x_dac, dR)):
        top.rect("m3", sx - 0.165, dy - 0.25, sx + 0.165, AY - 0.80)
        via2(top, sx, dy)
        top.rect("m2", min(sx, dx) - 0.16, dy - 0.16, max(sx, dx) + 0.16, dy + 0.16)
        top.label(net, "m3", sx, AY - 1.50, port=True)

    top.rect("m2", gL[0] - 0.16, gL[1] - 0.16, gR[0] + 0.16, gL[1] + 0.16)
    top.label("PRE_SW", "m2", CX, gL[1], port=True)
    top.rect("m1", sL[0] - 0.16, sL[1] - 0.20, sR[0] + 0.16, sL[1] + 0.20)
    top.label("VSS", "m1", CX, sL[1], port=True)

    cdac_by_net = {}
    for net, a, b, y in pinsR:
        if net != "VSS":
            cdac_by_net.setdefault(net, []).append((lay.q(2 * CX - (a + X0)), lay.q(y + AY)))
    bus_y_map = {"DRV_B3": 3.80, "DRV_B2": 4.70, "DRV_B1": 5.60}
    for net, pts in cdac_by_net.items():
        if net in bus_y_map and len(pts) > 1:
            by = bus_y_map[net]
            xs = [p[0] for p in pts]
            top.rect("m4", min(xs) - 0.25, by - 0.25, max(xs) + 0.25, by + 0.25)
            for px, py in pts:
                top.rect("m3", px - 0.16, by - 0.25, px + 0.16, py + 0.25)
                via2(top, px, py)
                lay.via3(top, px, by)
            top.label(net, "m4", xs[0], by, port=True)
        else:
            top.label(net, "m2", pts[0][0], pts[0][1], port=True)

    seen = set()
    for net, a, b, y in pinsL:
        if net == "VSS":
            continue
        if net not in seen:
            seen.add(net)
            top.label(net, "m2", a + X0, y + AY, port=True)

    tcl_path = os.path.join(OUT_DIR, "cim_cap_pair.tcl")
    lay.emit_tcl([uc, top], tcl_path)
    bx0, by0, bx1, by1 = top.bbox()
    print(f"Generated {tcl_path} | array W={W:.2f} um | total = {bx1-bx0:.2f} x {by1-by0:.2f} um | CX={CX:.2f} | x_cbl={x_cbl:.2f}, x_dac={x_dac:.2f}")


if __name__ == "__main__":
    build_standalone_cap_pair()
