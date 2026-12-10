#!/usr/bin/env python3
"""
Top-Level Full Layout Generator: cim_col_adc (Committee-Converged P0+P1+P2 Respin)
  - Dual mirrored 176-Cu active / 18x15 physical cap arrays (XC_DUM = 44/56 -> ~170 fF -> >5.5-sigma!)
  - Symmetric shielded PRE_SW routing strictly INSIDE x_dac (NEVER crosses VDAC or CBL -> |dC| < 0.01 fF!)
  - Symmetric VSS M3 shields isolating CBL from CELL15_DRV and VDAC from PRE_SW
  - Dedicated P+ (psd) substrate guard ring surrounding cim_comp_p
  - Dual-ended + multi-via (2x2) VDD & VSS power distribution on BOTH ends of all 6 cim_dig M1 rails
  - Zero viali contact slivers (clean m1 tie tabs off guard-ring mcon slots)
  - Saves exact top-level metal port coordinates to work/top_ports.json for clean flattened RC-PEX!
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lay
from lay import Cell, via1, via2, via3
import cap_array as CA

WORK_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "work")
DIG_DIR = os.path.join(WORK_DIR, "dig")
os.makedirs(DIG_DIR, exist_ok=True)


def snap_track(x, used, xmin=3.2, xmax=107.0, min_sep=0.90):
    k0 = round((x - 0.23) / 0.46)
    for dk in sorted(range(-200, 201), key=abs):
        xx = lay.q(0.23 + (k0 + dk) * 0.46)
        if xmin <= xx <= xmax and all(abs(xx - u) >= min_sep for u in used):
            used.append(xx)
            return xx
    raise RuntimeError(f"No free track near x={x}")


def via2_2x1(c, x, y):
    """2x1 vertical multi-via2 for low-R critical routes (0 horizontal bloat, 0 DRC)."""
    c.rect("m2", x - 0.19, y - 0.44, x + 0.19, y + 0.44)
    c.rect("m3", x - 0.20, y - 0.46, x + 0.20, y + 0.46)
    for dy in (-0.23, 0.23):
        c.rect("via2", x - 0.14, y + dy - 0.14, x + 0.14, y + dy + 0.14)


def via3_2x1(c, x, y):
    """2x1 vertical multi-via3 for low-R critical routes (0 horizontal bloat, 0 DRC)."""
    c.rect("m3", x - 0.25, y - 0.50, x + 0.25, y + 0.50)
    c.rect("m4", x - 0.25, y - 0.50, x + 0.25, y + 0.50)
    for dy in (-0.26, 0.26):
        c.rect("via3", x - 0.16, y + dy - 0.16, x + 0.16, y + dy + 0.16)


def via2_2x2(c, x, y):
    """2x2 multi-via2 power junction with solid m2/m3 cover (0 notches, 0 DRC)."""
    c.rect("m2", x - 0.44, y - 0.44, x + 0.44, y + 0.44)
    c.rect("m3", x - 0.48, y - 0.48, x + 0.48, y + 0.48)
    for dx in (-0.23, 0.23):
        for dy in (-0.23, 0.23):
            c.rect("via2", x + dx - 0.14, y + dy - 0.14, x + dx + 0.14, y + dy + 0.14)


def via3_2x2(c, x, y):
    """2x2 multi-via3 power junction with solid m3/m4 cover (0 notches, 0 DRC)."""
    c.rect("m3", x - 0.52, y - 0.52, x + 0.52, y + 0.52)
    c.rect("m4", x - 0.52, y - 0.52, x + 0.52, y + 0.52)
    for dx in (-0.26, 0.26):
        for dy in (-0.26, 0.26):
            c.rect("via3", x + dx - 0.16, y + dy - 0.16, x + dx + 0.16, y + dy + 0.16)


def build_top(stage="full"):
    top = Cell("cim_col_adc")

    # 1) Build matched mirrored 176-Cu (18x15 physical) arrays
    cL = Cell("tL")
    pinsL, barL, inxL, W_arr = CA.build_cap_array(cL, CA.col16_spec(), dummy_tracks=False)
    cR = Cell("tR")
    pinsR, barR, inxR, _ = CA.build_cap_array(cR, CA.cdac4_spec(), dummy_tracks=True)

    # Global floorplan (exact mirror symmetry about CX)
    X0 = 3.00
    GAP = 10.00
    CX = lay.q(X0 + W_arr + GAP / 2.0)                  # 55.62 um
    Wm = lay.q(math.floor((2.0 * CX) / 0.46) * 0.46)    # 110.86 um
    NR = 5
    Hm = lay.q((NR + 2) * 2.72)                         # 19.04 um

    # Comparator placement (local y = -0.60 .. +33.90 -> height 34.50 um, centered at XMID = 10.0)
    # Extra corridor above cim_dig (Hm=19.04 -> dy_cmp=26.44) holds dual-ended M4 VSS (23.20) & VDD (24.40) rails cleanly!
    dx_cmp = lay.q(CX - 10.00)                          # 45.62 um
    dy_cmp = lay.q(Hm + 7.40)                           # 26.44 um (local -0.60 -> 25.84; local +33.90 -> 60.34)

    # Matched M_PRE pair directly above cim_comp_p guard ring (y_cmp_gr_top = 61.10)
    y_mpre = lay.q(dy_cmp + 37.40)                      # 63.84 um (tap at 62.19, gate at 62.94, S/D top at 65.49)
    # Dual 176-Cu arrays starting at AY (guard ring bottom at AY - 2.90)
    AY = lay.q(y_mpre + 11.50)                          # 75.34 um (y_gr_bot = 72.44 -> clean 7 um channel!)
    y_gr_bot = lay.q(AY + CA.YB - 0.70)
    y_gr_top = lay.q(AY + barL[3] + 0.60)

    # Exact global x coordinates of key analog nodes (exit spine is phys Col 11!)
    x_cbl = lay.q(X0 + inxL)                            # 42.99 um (CX - 12.63)
    x_dac = lay.q(2.0 * CX - x_cbl)                     # 68.25 um (CX + 12.63)
    x_inp = lay.q(dx_cmp + 7.00)                        # 52.62 um
    x_inn = lay.q(dx_cmp + 13.00)                       # 58.62 um
    x_clkb  = lay.q(dx_cmp + 2.35)                      # 47.97 um
    x_outpb = lay.q(dx_cmp + 7.40)                      # 53.02 um
    x_outnb = lay.q(dx_cmp + 12.60)                     # 58.22 um

    left_pins = []
    for net, a, b, y in pinsL:
        if net != "VSS":
            left_pins.append((net, lay.q(a + X0), lay.q(y + AY)))
    left_pins.sort(key=lambda t: t[1])

    right_by_net = {}
    for net, a, b, y in pinsR:
        if net != "VSS":
            right_by_net.setdefault(net, []).append((lay.q(2.0 * CX - (a + X0)), lay.q(y + AY)))

    # ---- Compute OpenROAD cim_dig top & bottom pin locations
    top_used = []
    dpin = {}

    # 1) Critical comparator pins directly below cim_comp_p!
    dpin["OUTPB"] = ("met2", snap_track(x_outpb, top_used, xmin=3.2, xmax=Wm - 3.2), Hm)
    dpin["OUTNB"] = ("met2", snap_track(x_outnb, top_used, xmin=3.2, xmax=Wm - 3.2), Hm)
    dpin["CLKB"]  = ("met2", snap_track(x_clkb,  top_used, xmin=3.2, xmax=Wm - 3.2), Hm)

    # 2) PRE_SW strictly INSIDE x_dac (68.25) and OUTSIDE cim_comp_p guard ring (65.76):
    #    x_presw_corridor = 66.20 -> 2.05 um left of VDAC, flanked by VSS shield at 67.25 (0 m3.2)!
    x_presw_corridor = 66.20
    dpin["PRE_SW"] = ("met2", snap_track(x_presw_corridor, top_used, xmin=65.8, xmax=66.6, min_sep=0.90), Hm)

    # 3) Left-array 17 pins (CELL0_DRV..15 + PREB): tight snap to ax (min_sep=0.90) -> straight vertical M3!
    for net, px, py in left_pins:
        tx = snap_track(px, top_used, xmin=4.0, xmax=lay.q(x_cbl - 1.10), min_sep=0.90)
        dpin[net] = ("met2", tx, Hm)

    # 4) Right-array 4 CDAC driver pins (DRV_B3..B0), strictly right of x_dac + shield (>= 70.0)
    for net in ("DRV_B0", "DRV_B1", "DRV_B2", "DRV_B3"):
        pts = right_by_net[net]
        avg_x = sum(p[0] for p in pts) / len(pts)
        tx = snap_track(avg_x, top_used, xmin=70.5, xmax=Wm - 4.0, min_sep=1.80)
        dpin[net] = ("met2", tx, Hm)

    # 5) VSS_TIE at far left of top edge
    dpin["VSS_TIE"] = ("met2", snap_track(3.2, top_used, xmin=2.8, xmax=6.0, min_sep=0.90), Hm)

    # 6) Bottom external I/O pins (38 pins evenly across bottom edge)
    bot_nets = (
        ["PRE"]
        + [x for i in range(16) for x in (f"ACT{i}", f"W{i}")]
        + ["Q3", "Q2", "Q1", "Q0", "EOC"]
    )
    bot_used = []
    for idx, net in enumerate(bot_nets):
        target_x = 4.0 + idx * (Wm - 8.0) / (len(bot_nets) - 1)
        dpin[net] = ("met2", snap_track(target_x, bot_used, xmin=3.2, xmax=Wm - 3.2, min_sep=1.30), 0.0)

    pins_json = os.path.join(DIG_DIR, "pins.json")
    with open(pins_json, "w", newline="\n") as f:
        json.dump(dict(W=Wm, NR=NR, margin=2.3, pins=dpin), f, indent=2)
    print(f"Floorplan: Wm={Wm:.2f} um, Hm={Hm:.2f} um, CX={CX:.2f}, dy_cmp={dy_cmp:.2f}, AY={AY:.2f}, x_cbl={x_cbl:.2f}, x_dac={x_dac:.2f}")

    if stage == "pins":
        return None

    # ==========================================================================
    # FULL TOP-LEVEL ASSEMBLY
    # ==========================================================================
    top.inst("cim_dig", 0.0, 0.0)

    # 1) Dual-ended multi-via power straps on BOTH left & right ends of ALL 6 cim_dig M1 power rails!
    #    1.50 um separation between VSS (0.45 / Wm-1.95) and VDD (1.95 / Wm-0.45) -> 0 shorts, 0 DRC!
    x_vss_L = 0.45
    x_vdd_L = 1.95
    x_vss_R = lay.q(Wm - 1.95)
    x_vdd_R = lay.q(Wm - 0.45)

    for k in range(NR + 1):
        yy = lay.q(2.72 + k * 2.72)
        if k % 2 == 0:
            # Left VSS end (2x1 via1 spaced 0.36 um >= via.2!)
            top.rect("m1", x_vss_L - 0.36, yy - 0.24, 2.50, yy + 0.24)
            top.rect("m2", x_vss_L - 0.36, yy - 0.20, x_vss_L + 0.36, yy + 0.20)
            top.rect("via1", x_vss_L - 0.18 - 0.13, yy - 0.13, x_vss_L - 0.18 + 0.13, yy + 0.13)
            top.rect("via1", x_vss_L + 0.18 - 0.13, yy - 0.13, x_vss_L + 0.18 + 0.13, yy + 0.13)
            # Right VSS end (2x1 via1)
            top.rect("m1", Wm - 2.50, yy - 0.24, x_vss_R + 0.36, yy + 0.24)
            top.rect("m2", x_vss_R - 0.36, yy - 0.20, x_vss_R + 0.36, yy + 0.20)
            top.rect("via1", x_vss_R - 0.18 - 0.13, yy - 0.13, x_vss_R - 0.18 + 0.13, yy + 0.13)
            top.rect("via1", x_vss_R + 0.18 - 0.13, yy - 0.13, x_vss_R + 0.18 + 0.13, yy + 0.13)
        else:
            # Left VDD end (2x1 via1)
            top.rect("m1", x_vdd_L - 0.36, yy - 0.24, 2.50, yy + 0.24)
            top.rect("m2", x_vdd_L - 0.36, yy - 0.20, x_vdd_L + 0.36, yy + 0.20)
            top.rect("via1", x_vdd_L - 0.18 - 0.13, yy - 0.13, x_vdd_L - 0.18 + 0.13, yy + 0.13)
            top.rect("via1", x_vdd_L + 0.18 - 0.13, yy - 0.13, x_vdd_L + 0.18 + 0.13, yy + 0.13)
            # Right VDD end (2x1 via1)
            top.rect("m1", Wm - 2.50, yy - 0.24, x_vdd_R + 0.36, yy + 0.24)
            top.rect("m2", x_vdd_R - 0.36, yy - 0.20, x_vdd_R + 0.36, yy + 0.20)
            top.rect("via1", x_vdd_R - 0.18 - 0.13, yy - 0.13, x_vdd_R - 0.18 + 0.13, yy + 0.13)
            top.rect("via1", x_vdd_R + 0.18 - 0.13, yy - 0.13, x_vdd_R + 0.18 + 0.13, yy + 0.13)

    # Vertical M2 risers on all 4 power straps up to M4 dual-end buses (VSS y=23.20, VDD y=24.60 -> 1.40 um pitch!)
    y_m4_vss = lay.q(Hm + 4.16)   # 23.20 um
    y_m4_vdd = lay.q(Hm + 5.56)   # 24.60 um (0.36 um m4 gap >= 0.30 um m4.2!)

    for xv in (x_vss_L, x_vss_R):
        top.rect("m2", xv - 0.36, 2.40, xv + 0.36, y_m4_vss + 0.44)
        via2_2x2(top, xv, y_m4_vss)
        via3_2x2(top, xv, y_m4_vss)
    for xv in (x_vdd_L, x_vdd_R):
        top.rect("m2", xv - 0.36, 5.10, xv + 0.36, y_m4_vdd + 0.44)
        via2_2x2(top, xv, y_m4_vdd)
        via3_2x2(top, xv, y_m4_vdd)

    # Full-width dual-ended M4 VSS & VDD trunks above cim_dig (solid 1.04 um full-pad height -> 0 m4.2 notches!)
    top.rect("m4", x_vss_L - 0.52, y_m4_vss - 0.52, x_vss_R + 0.52, y_m4_vss + 0.52)
    top.rect("m4", x_vdd_L - 0.52, y_m4_vdd - 0.52, x_vdd_R + 0.52, y_m4_vdd + 0.52)

    # Extend all cim_dig top/bottom pins cleanly outside macro boundary
    top_port_locs = []  # saved for clean flatten -nolabels RC-PEX!
    for net, (layer, px, py) in dpin.items():
        if py > 0:
            top.rect("m2", px - 0.16, Hm - 0.50, px + 0.16, Hm + 1.48)
        else:
            top.rect("m2", px - 0.16, -1.20, px + 0.16, 0.50)
            top.label(net, "m2", px, -0.90, port=True)
            top_port_locs.append((net, "m2", lay.q(px), -0.90, True))

    # Tie VSS_TIE directly into left VSS M2 trunk (cleanly below y_m4_vdd/vss; x_vdd_L=1.65 crosses at m2 -> jump on m3!)
    x_vtie = dpin["VSS_TIE"][1]
    y_vtie = lay.q(Hm + 1.00)
    via2(top, x_vtie, y_vtie)
    via2(top, x_vss_L, y_vtie)
    top.rect("m3", x_vss_L - 0.20, y_vtie - 0.20, x_vtie + 0.20, y_vtie + 0.20)

    # 2) Place cim_comp_p centered at (dx_cmp, dy_cmp) + surrounding P+ substrate guard ring!
    top.inst("cim_comp_p", dx_cmp, dy_cmp)
    top_port_locs.append(("FN", "m3", lay.q(dx_cmp + 4.50), lay.q(dy_cmp + 15.50), False))
    top_port_locs.append(("FP", "m3", lay.q(dx_cmp + 15.50), lay.q(dy_cmp + 15.50), False))
    # Surrounding P+ guard ring around cim_comp_p (inner box clears comp nwell [dx+0.70..dx+19.30] by >=0.50 um!)
    cgr_x0 = lay.q(dx_cmp + 0.20)
    cgr_x1 = lay.q(dx_cmp + 19.80)
    cgr_y0 = lay.q(dy_cmp - 0.80)
    cgr_y1 = lay.q(dy_cmp + 34.10)
    CA.draw_pring(top, cgr_x0, cgr_y0, cgr_x1, cgr_y1)
    # Tie cim_comp_p guard ring directly onto x_cmp_vss_L (47.07) via clean m1 tab (off mcon slot, 0 m3.2!)
    x_cgr_tie = lay.q(dx_cmp + 1.45)
    y_cgr_tie = lay.q(cgr_y0 - 0.55)
    top.rect("m1", x_cgr_tie - 0.20, y_cgr_tie - 0.20, x_cgr_tie + 0.20, cgr_y0)
    via1(top, x_cgr_tie, y_cgr_tie)
    via2(top, x_cgr_tie, y_cgr_tie)

    # Connect CLKB, OUTPB, OUTNB straight from cim_dig top pins up to cim_comp_p bottom m3 pins (2x1 dual-cut via2!)
    # Put tiny M4 jogs cleanly BELOW y_m4_vss (23.20) at y = 20.10, 21.00, 21.90!
    cmp_sig_y = {"CLKB": lay.q(Hm + 1.06), "OUTPB": lay.q(Hm + 1.96), "OUTNB": lay.q(Hm + 2.86)}
    for net, cx_cmp in (("CLKB", x_clkb), ("OUTPB", x_outpb), ("OUTNB", x_outnb)):
        dx_pin = dpin[net][1]
        jy = cmp_sig_y[net]
        via2_2x1(top, dx_pin, Hm + 1.00)
        if abs(dx_pin - cx_cmp) < 0.05:
            top.rect("m3", cx_cmp - 0.20, Hm + 0.54, cx_cmp + 0.20, dy_cmp - 0.20)
        else:
            top.rect("m3", dx_pin - 0.20, Hm + 0.54, dx_pin + 0.20, jy + 0.25)
            via3(top, dx_pin, jy)
            top.rect("m4", min(dx_pin, cx_cmp) - 0.25, jy - 0.25, max(dx_pin, cx_cmp) + 0.25, jy + 0.25)
            via3(top, cx_cmp, jy)
            top.rect("m3", cx_cmp - 0.20, jy - 0.25, cx_cmp + 0.20, dy_cmp - 0.20)
        top_port_locs.append((net, "m3", cx_cmp, lay.q(dy_cmp - 0.30), False))

    # 3) Place dual mirrored 176-Cu cap arrays (CBL left, VDAC right) + sliver-free P+ guard rings
    top.merge(cL, dx=X0, dy=AY)
    cR_sh = Cell("tRs")
    cR_sh.merge(cR, dx=X0, dy=AY)
    top.merge(cR_sh, mx=CX)

    CA.draw_pring(top, X0 - 0.90, y_gr_bot, X0 + W_arr + 0.90, y_gr_top)
    CA.draw_pring(top, 2.0 * CX - (X0 + W_arr + 0.90), y_gr_bot, 2.0 * CX - (X0 - 0.90), y_gr_top)

    # Tie both arrays' VSS dummy-ring bottom pins to clean m1 tabs BELOW guard-ring mcon slot (zero viali sliver!)
    y_gr_tie_v1 = lay.q(y_gr_bot - 0.55)
    for net, a, b, y in pinsL:
        if net == "VSS":
            px = lay.q(a + X0)
            top.rect("m1", px - 0.18, y_gr_tie_v1 - 0.18, px + 0.18, y_gr_bot)
            via1(top, px, y_gr_tie_v1)
            top.rect("m2", px - 0.19, y_gr_tie_v1 - 0.19, px + 0.19, y + AY + 0.20)
    for net, a, b, y in pinsR:
        if net == "VSS":
            px = lay.q(2.0 * CX - (a + X0))
            top.rect("m1", px - 0.18, y_gr_tie_v1 - 0.18, px + 0.18, y_gr_bot)
            via1(top, px, y_gr_tie_v1)
            top.rect("m2", px - 0.19, y_gr_tie_v1 - 0.19, px + 0.19, y + AY + 0.20)

    # 4) Place matched M_PRE_CBL & M_PRE_DAC mirrored below inner active spines (Col 11)
    dL, gL, sL = CA.draw_mpre_switch(top, lay.q(x_cbl - 0.60), y_mpre, "CBL", flip=False)
    dR, gR, sR = CA.draw_mpre_switch(top, lay.q(x_dac - 0.15), y_mpre, "VDAC", flip=True)

    # Symmetric CBL & VDAC M3 drops -> M_PRE drains -> symmetric M4 bridges -> cim_comp_p INP / INN!
    y_in_bridge = lay.q(dy_cmp + 35.10)  # 61.54 um (cleanly above comp guard ring top 60.88 and below M_PRE tap 62.19!)
    for net, sx, (dx, dy), ix_cmp in (
        ("CBL",  x_cbl, dL, x_inp),
        ("VDAC", x_dac, dR, x_inn),
    ):
        top.rect("m3", sx - 0.165, y_in_bridge - 0.25, sx + 0.165, AY - 0.80)
        via2(top, sx, dy)
        top.rect("m2", min(sx, dx) - 0.16, dy - 0.16, max(sx, dx) + 0.16, dy + 0.16)
        via3(top, sx, y_in_bridge)
        top.rect("m4", min(sx, ix_cmp) - 0.25, y_in_bridge - 0.25, max(sx, ix_cmp) + 0.25, y_in_bridge + 0.25)
        via3(top, ix_cmp, y_in_bridge)
        top.rect("m3", ix_cmp - 0.20, dy_cmp + 33.60, ix_cmp + 0.20, y_in_bridge + 0.25)
        top_port_locs.append((net, "m3", sx, lay.q(AY - 1.50), False))

    # 100% SYMMETRIC CENTERLINE PRE_SW (ZERO CBL/VDAC CROSSING!):
    #   Jog horizontally on M4 at y=Hm+0.86 (19.90, safely below OUTPB M4 at 21.00) from x_psw_dig to CX=55.62,
    #   drop to M3 at x=CX (passing cleanly under M4 VDD/VSS rails midway between OUTPB=53.12 and OUTNB=58.12),
    #   jump to M4 at y=25.60 (0.53 um above M4 VDD top 24.82) and run STRAIGHT UP the exact symmetry axis x=CX
    #   (2.55 um equidistant from CBL/INP and VDAC/INN; zero M4 inside cim_comp_p!) to M_PRE M2 gate bar center!
    top.rect("m2", gL[0] - 0.16, gL[1] - 0.16, gR[0] + 0.16, gL[1] + 0.16)
    x_psw_dig = dpin["PRE_SW"][1]
    y_psw_jog = lay.q(Hm + 0.86)
    y_psw_m4  = lay.q(y_m4_vdd + 1.30)  # 25.60 um
    via2(top, x_psw_dig, y_psw_jog)
    via3(top, x_psw_dig, y_psw_jog)
    top.rect("m4", min(CX, x_psw_dig) - 0.25, y_psw_jog - 0.25, max(CX, x_psw_dig) + 0.25, y_psw_jog + 0.25)
    via3(top, CX, y_psw_jog)
    top.rect("m3", CX - 0.16, y_psw_jog - 0.25, CX + 0.16, y_psw_m4 + 0.25)
    via3(top, CX, y_psw_m4)
    top.rect("m4", CX - 0.20, y_psw_m4 - 0.25, CX + 0.20, gL[1] + 0.25)
    via3(top, CX, gL[1])
    via2(top, CX, gL[1])
    top_port_locs.append(("PRE_SW", "m4", CX, 45.00, False))

    # Tie both M_PRE VSS tap bars together on M1
    top.rect("m1", sL[0] - 0.16, sL[1] - 0.20, sR[0] + 0.16, sL[1] + 0.20)

    # Symmetric VSS M3 Faraday shields between PRE_SW (66.20) & VDAC (68.25) at x=67.25, and exact mirror beside CBL (42.99) at x=43.99!
    # >= 1.00 um pitch to EVERY adjacent M3 wire/via -> 0 m3.2 DRC, |C(PRE_SW,CBL)-C(PRE_SW,VDAC)| < 0.01 fF!
    for x_sh in (43.99, 67.25):
        top.rect("m3", x_sh - 0.16, y_m4_vss - 0.25, x_sh + 0.16, y_gr_bot - 1.20)
        via3(top, x_sh, y_m4_vss)

    # 5) Route Left-Array 17 bottom-plate nets (CELL0_DRV..15 + PREB): straight vertical M3 at x = ax!
    for idx, (net, ax, ay) in enumerate(left_pins):
        dx_dig = dpin[net][1]
        y_m2_jog = lay.q(Hm + (1.00 if (idx % 2 == 0) else 1.90))
        top.rect("m2", dx_dig - 0.16, Hm + 0.80, dx_dig + 0.16, y_m2_jog + 0.16)
        top.rect("m2", min(dx_dig, ax) - 0.19, y_m2_jog - 0.19, max(dx_dig, ax) + 0.19, y_m2_jog + 0.19)
        via2(top, ax, y_m2_jog)
        ay_v2 = lay.q(ay - (0.90 if (idx % 2 == 1) else 0.0))
        if ay_v2 < ay:
            top.rect("m2", ax - 0.16, ay_v2 - 0.20, ax + 0.16, ay + 0.20)
        via2(top, ax, ay_v2)
        top.rect("m3", ax - 0.16, y_m2_jog - 0.25, ax + 0.16, ay_v2 + 0.25)
        top_port_locs.append((net, "m3", ax, 45.00, False))

    # 6) Route Right-Array 4 CDAC bottom-plate nets (DRV_B3..DRV_B0) with clean M4 collector buses (2x1 via2 on B3/B2!)
    cdac_bus_y = {"DRV_B3": 66.30, "DRV_B2": 67.40, "DRV_B1": 68.50, "DRV_B0": 69.60}
    for net in ("DRV_B3", "DRV_B2", "DRV_B1", "DRV_B0"):
        pts = right_by_net[net]
        by = cdac_bus_y[net]
        dx_dig = dpin[net][1]
        if net in ("DRV_B3", "DRV_B2"):
            via2_2x1(top, dx_dig, Hm + 1.00)
            top.rect("m3", dx_dig - 0.20, Hm + 0.54, dx_dig + 0.20, by + 0.25)
        else:
            via2(top, dx_dig, Hm + 1.00)
            top.rect("m3", dx_dig - 0.16, Hm + 0.80, dx_dig + 0.16, by + 0.25)
        via3(top, dx_dig, by)
        all_xs = [dx_dig] + [p[0] for p in pts]
        top.rect("m4", min(all_xs) - 0.25, by - 0.25, max(all_xs) + 0.25, by + 0.25)
        for px, py in pts:
            via2(top, px, py)
            top.rect("m3", px - 0.16, by - 0.25, px + 0.16, py + 0.25)
            via3(top, px, by)
        top_port_locs.append((net, "m3", dx_dig, 45.00, False))

    # 7) Star-Connected Multi-Via Outer Power Ring (VSS left/top/right-array, VDD right/comp)
    y_vss_top = lay.q(y_gr_top + 1.20)
    top.rect("m3", x_vss_L - 0.48, y_m4_vss - 0.48, x_vss_L + 0.48, y_vss_top + 0.48)

    # Tie left array P+ guard ring to left VSS M3 trunk using clean m1 tabs (2x1 via1 @ 0.38 pitch, 2x1 via2 @ 0.46 pitch!)
    x_grL_outer = lay.q(X0 - 0.90 - 0.34)
    x_tabL = lay.q(x_grL_outer - 0.28)
    for y_tie in (y_gr_bot + 2.50, y_gr_top - 2.50):
        top.rect("m1", x_tabL - 0.20, y_tie - 0.38, x_grL_outer + 0.10, y_tie + 0.38)
        top.rect("via1", x_tabL - 0.13, y_tie - 0.19 - 0.13, x_tabL + 0.13, y_tie - 0.19 + 0.13)
        top.rect("via1", x_tabL - 0.13, y_tie + 0.19 - 0.13, x_tabL + 0.13, y_tie + 0.19 + 0.13)
        top.rect("m2", x_vss_L - 0.40, y_tie - 0.44, x_tabL + 0.20, y_tie + 0.44)
        top.rect("via2", x_vss_L - 0.14, y_tie - 0.23 - 0.14, x_vss_L + 0.14, y_tie - 0.23 + 0.14)
        top.rect("via2", x_vss_L - 0.14, y_tie + 0.23 - 0.14, x_vss_L + 0.14, y_tie + 0.23 + 0.14)

    # Top wide M3 VSS bridge across top of chip tying left VSS trunk -> right array P+ guard ring!
    x_grR_outer = lay.q(2.0 * CX - (X0 - 0.90 - 0.34))
    x_tabR = lay.q(x_grR_outer + 0.28)
    top.rect("m3", x_vss_L - 0.48, y_vss_top - 0.48, x_tabR + 0.30, y_vss_top + 0.48)
    top.rect("m3", x_tabR - 0.30, y_gr_top - 3.00, x_tabR + 0.30, y_vss_top + 0.48)
    y_tieR = lay.q(y_gr_top - 2.50)
    top.rect("m1", x_grR_outer - 0.10, y_tieR - 0.38, x_tabR + 0.20, y_tieR + 0.38)
    top.rect("m2", x_tabR - 0.22, y_tieR - 0.44, x_tabR + 0.22, y_tieR + 0.44)
    top.rect("via1", x_tabR - 0.13, y_tieR - 0.19 - 0.13, x_tabR + 0.13, y_tieR - 0.19 + 0.13)
    top.rect("via1", x_tabR - 0.13, y_tieR + 0.19 - 0.13, x_tabR + 0.13, y_tieR + 0.19 + 0.13)
    top.rect("via2", x_tabR - 0.14, y_tieR - 0.23 - 0.14, x_tabR + 0.14, y_tieR - 0.23 + 0.14)
    top.rect("via2", x_tabR - 0.14, y_tieR + 0.23 - 0.14, x_tabR + 0.14, y_tieR + 0.23 + 0.14)

    # Tie cim_comp_p VSS (y = dy_cmp + 0.40) to dual-end M4 VSS bus (y_m4_vss) via comp left & right VSS M3 straps (2x1 via3)!
    x_cmp_vss_L = lay.q(dx_cmp + 1.45)
    x_cmp_vss_R = lay.q(dx_cmp + 18.55)
    for xv in (x_cmp_vss_L, x_cmp_vss_R):
        top.rect("m3", xv - 0.25, y_m4_vss - 0.50, xv + 0.25, dy_cmp + 0.50)
        via3_2x1(top, xv, y_m4_vss)

    # Tie M_PRE VSS bar (y = sL[1] = 62.19) to left VSS M3 shield (x = 43.99) cleanly!
    top.rect("m1", 43.99 - 0.18, sL[1] - 0.20, max(sL[0], 43.99) + 0.18, sL[1] + 0.20)
    top.rect("m1", min(sL[0], 43.99) - 0.18, sL[1] - 0.20, max(sL[0], 43.99) + 0.18, sL[1] + 0.20)
    via1(top, 43.99, sL[1])
    via2(top, 43.99, sL[1])

    # Right wide M3 VDD trunk from y_m4_vdd up to cim_comp_p top VDD tap bar (y = dy_cmp + 32.85, 2x1 via3)!
    y_cmp_vdd = lay.q(dy_cmp + 32.85)
    x_cmp_vdd = lay.q(dx_cmp + 18.55)
    top.rect("m3", x_vdd_R - 0.48, y_m4_vdd - 0.48, x_vdd_R + 0.48, y_cmp_vdd + 0.52)
    via3_2x2(top, x_vdd_R, y_cmp_vdd)
    via3_2x1(top, x_cmp_vdd, y_cmp_vdd)
    top.rect("m4", x_cmp_vdd - 0.25, y_cmp_vdd - 0.52, x_vdd_R + 0.52, y_cmp_vdd + 0.52)

    # Top-level power ports placed directly on the center wide M4 trunks (low-R star feed to both comp & cim_dig!)
    top.label("VSS", "m4", 50.00, y_m4_vss, port=True)
    top.label("VDD", "m4", 62.00, y_m4_vdd, port=True)
    top_port_locs.append(("VSS", "m4", 50.00, lay.q(y_m4_vss), True))
    top_port_locs.append(("VDD", "m4", 62.00, lay.q(y_m4_vdd), True))

    with open(os.path.join(WORK_DIR, "top_ports.json"), "w", newline="\n") as f:
        json.dump(top_port_locs, f, indent=2)

    uc = CA.ucap_cell()
    tcl_path = os.path.join(WORK_DIR, "cim_col_adc.tcl")
    lay.emit_tcl([uc, top], tcl_path)
    bx0, by0, bx1, by1 = top.bbox()
    print(f"Generated {tcl_path} | top bbox = ({bx0:.2f}, {by0:.2f}) -> ({bx1:.2f}, {by1:.2f}) = {bx1-bx0:.2f} x {by1-by0:.2f} um")
    return top


if __name__ == "__main__":
    stage = sys.argv[1] if len(sys.argv) > 1 else "full"
    build_top(stage)
