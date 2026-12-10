#!/usr/bin/env python3
"""
Block 1 Layout Generator: cim_comp_p (14-transistor 2-Stage pMOS Double-Tail Miyahara Comparator)
Committee-Converged P0 Respin:
  - Strict Top-S/D / Bottom-Gate topological separation (0 m1.2 / 0 m1.5 / 0 gate-drain shorts)
  - Exact common-centroid & identical-diffusion-area (ad/pd) split-stack arrays:
      * M1/M2 (12 fingers, W=15/L=0.45): [A,B,B,A,A,B] || [B,A,A,B,B,A] (centroid=5.500, ad(FN)==ad(FP))
      * MP3/MP4 (4 fingers, W=4/L=0.30): [MP3,MP4] || [MP4,MP3] (centroid=1.500, ad(OUTPB)==ad(OUTNB))
  - Exact L/R mirror symmetry about XMID = 10.0 um across all 3 rows, m2 channels, and m3 trunks
  - Split symmetric CLKB m3 trunks (x=2.35 & x=17.65) -> ZERO CLKB routing under INP/INN
  - Dedicated M2 electrostatic shield bars eliminating M2 track-order systematic offset:
      * VSS M2 shield between CLKB and FP/FN (Row 3) -> eliminates CLKB->FP/FN coupling asymmetry
      * VDD M2 shield between CLKB_L/R and INP/INN (Row 1 gate) -> eliminates CLKB->INP/INN asymmetry
      * VDD M2 shield between TAIL and FN/FP (Row 1 S/D) -> eliminates TAIL->FN/FP coupling asymmetry
  - Outer VDD-tied litho-density (OPC/etch) dummy poly bars flanking M1/M2 and MP3/MP4
  - Continuous nsd/nwell VDD and psd VSS substrate guard tap bars
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lay
from lay import Cell, draw_interdigitated_stack, draw_tap_bar, via1, via2

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "work")
os.makedirs(OUT_DIR, exist_ok=True)


def draw_m2_bus(c, spans):
    out = {}
    for net, (a, b, y) in spans.items():
        if b - a < 0.6:
            mid = 0.5 * (a + b)
            a, b = mid - 0.35, mid + 0.35
        else:
            a -= 0.22
            b += 0.22
        c.rect("m2", a, y - 0.16, b, y + 0.16)
        out[net] = (a, b, y)
    return out


def merge_spans(*dicts):
    out = {}
    for d in dicts:
        for k, (a, b, y) in d.items():
            if k not in out:
                out[k] = [a, b, y]
            else:
                out[k][0] = min(out[k][0], a)
                out[k][1] = max(out[k][1], b)
    return out


def tie_dummy_poly_to_vdd(c, x0, x1, y_diff_bot, y_diff_top, y_vdd_m2):
    """Draw a litho-density dummy poly bar outside active diffusion and tie it to VDD (0 floating poly, 0 LVS impact)."""
    cx = 0.5 * (x0 + x1)
    c.rect("poly", x0, y_diff_bot - 0.15, x1, y_diff_top + 0.65)
    py_bot = y_diff_top + 0.28
    py_top = py_bot + 0.34
    c.rect("poly", cx - 0.17,  py_bot,        cx + 0.17,  py_top)
    c.rect("pc",   cx - 0.085, py_bot + 0.085, cx + 0.085, py_top - 0.085)
    c.rect("li",   cx - 0.17,  py_bot + 0.085, cx + 0.17,  py_top - 0.085)
    c.rect("mcon", cx - 0.085, py_bot + 0.085, cx + 0.085, py_top - 0.085)
    c.rect("m1",   cx - 0.12,  py_bot + 0.02,  cx + 0.12,  y_vdd_m2)
    via1(c, cx, y_vdd_m2)


def build_cim_comp_p():
    c = Cell("cim_comp_p")

    # ==========================================================================
    # ROW 3 (Bottom): nMOS Stage 1 Reset (MR1/MR2) + Stage 2 Latch (MN1..MN4)
    #   Dedicated VSS M2 shield at y=1.75 isolates CLKB (1.15) from FP/FN!
    # ==========================================================================
    y3_tap = 0.40
    y3_vss_shield = 1.75
    y3_diff = 5.80
    r3_g = {
        "CLKB":  1.15,
        "FP":    2.35,
        "FN":    2.95,
        "OUTNB": 3.55,
        "OUTPB": 4.15,
    }
    r3_sd = {
        "VSS":   8.35,
        "FN":    8.95,
        "FP":    8.95,
        "YN":    9.55,
        "YP":    9.55,
        "OUTPB": 10.15,
        "OUTNB": 10.15,
    }

    _, g_mr1, sd_mr1 = draw_interdigitated_stack(
        c, "n", 3.45, y3_diff, 1.50, 0.15,
        [("MR1", "CLKB", "VSS", "FN")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    _, g_mn1, sd_mn1 = draw_interdigitated_stack(
        c, "n", 5.30, y3_diff, 2.00, 0.30,
        [("MN1_0", "FP", "VSS", "YN"), ("MN1_1", "FP", "YN", "VSS")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    _, g_mn3, sd_mn3 = draw_interdigitated_stack(
        c, "n", 7.90, y3_diff, 2.00, 0.30,
        [("MN3_0", "OUTNB", "YN", "OUTPB"), ("MN3_1", "OUTNB", "OUTPB", "YN")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    _, g_mn4, sd_mn4 = draw_interdigitated_stack(
        c, "n", 10.60, y3_diff, 2.00, 0.30,
        [("MN4_0", "OUTPB", "YP", "OUTNB"), ("MN4_1", "OUTPB", "OUTNB", "YP")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    _, g_mn2, sd_mn2 = draw_interdigitated_stack(
        c, "n", 13.20, y3_diff, 2.00, 0.30,
        [("MN2_0", "FN", "VSS", "YP"), ("MN2_1", "FN", "YP", "VSS")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    _, g_mr2, sd_mr2 = draw_interdigitated_stack(
        c, "n", 15.80, y3_diff, 1.50, 0.15,
        [("MR2", "CLKB", "FP", "VSS")],
        rail_y=None, gate_y_map=r3_g, sd_y_map=r3_sd
    )
    draw_tap_bar(c, "n", 1.10, 18.90, y3_tap)
    # Full-width VSS M2 shield bar between CLKB (1.15) and FP/FN (2.35/2.95)
    c.rect("m2", 1.25, y3_vss_shield - 0.16, 18.75, y3_vss_shield + 0.16)
    r3_g_bars  = draw_m2_bus(c, merge_spans(g_mr1, g_mn1, g_mn3, g_mn4, g_mn2, g_mr2))
    r3_sd_bars = draw_m2_bus(c, merge_spans(sd_mr1, sd_mn1, sd_mn3, sd_mn4, sd_mn2, sd_mr2))

    # ==========================================================================
    # ROW 2 (Middle): pMOS Stage 2 Latch (MP1 | [MP3,MP4] || [MP4,MP3] | MP2)
    #   Exact ad(OUTPB) == ad(OUTNB) AND exact common centroid = 1.500!
    # ==========================================================================
    y2_diff = 16.05
    r2_g = {
        "FP":    12.60,
        "FN":    13.20,
        "OUTPB": 13.80,
        "OUTNB": 14.40,
    }
    r2_sd = {
        "VDD":   19.40,
        "OUTPB": 20.00,
        "OUTNB": 20.60,
    }
    y2_tap = 21.45

    _, g_mp1, sd_mp1 = draw_interdigitated_stack(
        c, "p", 6.35, y2_diff, 2.50, 0.20,
        [("MP1", "FP", "VDD", "OUTPB")],
        rail_y=None, gate_y_map=r2_g, sd_y_map=r2_sd
    )
    _, g_mp34_l, sd_mp34_l = draw_interdigitated_stack(
        c, "p", 8.25, y2_diff, 2.00, 0.30,
        [("MP3_0", "OUTNB", "OUTPB", "VDD"), ("MP4_0", "OUTPB", "VDD", "OUTNB")],
        rail_y=None, gate_y_map=r2_g, sd_y_map=r2_sd
    )
    _, g_mp34_r, sd_mp34_r = draw_interdigitated_stack(
        c, "p", 10.25, y2_diff, 2.00, 0.30,
        [("MP4_1", "OUTPB", "OUTNB", "VDD"), ("MP3_1", "OUTNB", "VDD", "OUTPB")],
        rail_y=None, gate_y_map=r2_g, sd_y_map=r2_sd
    )
    _, g_mp2, sd_mp2 = draw_interdigitated_stack(
        c, "p", 12.85, y2_diff, 2.50, 0.20,
        [("MP2", "FN", "OUTNB", "VDD")],
        rail_y=None, gate_y_map=r2_g, sd_y_map=r2_sd
    )
    tie_dummy_poly_to_vdd(c, 7.65, 7.95, y2_diff, y2_diff + 2.00, r2_sd["VDD"])
    tie_dummy_poly_to_vdd(c, 12.05, 12.35, y2_diff, y2_diff + 2.00, r2_sd["VDD"])

    draw_tap_bar(c, "p", 1.10, 18.90, y2_tap)
    r2_g_bars  = draw_m2_bus(c, merge_spans(g_mp1, g_mp34_l, g_mp34_r, g_mp2))
    r2_sd_bars = draw_m2_bus(c, merge_spans(sd_mp1, sd_mp34_l, sd_mp34_r, sd_mp2))

    # ==========================================================================
    # ROW 1 (Top): pMOS Stage 1 Preamp (M0 | [A,B,B,A,A,B] || [B,A,A,B,B,A] | M0B)
    #   Symmetric VDD M2 shields bracketing BOTH INP/INN (23.20 & 25.00) and FN/FP (30.80 & 32.60)!
    # ==========================================================================
    y1_vdd_g_shield_bot  = 23.20
    y1_vdd_g_shield_top  = 25.00
    y1_diff = 26.20
    y1_vdd_sd_shield_bot = 30.80
    y1_vdd_sd_shield_top = 32.60
    r1_g = {
        "CLKB_L": 22.60,
        "CLKB_R": 22.60,
        "INP":    23.80,
        "INN":    24.40,
    }
    r1_sd = {
        "VDD":  29.60,
        "TAIL": 30.20,
        "FN":   31.40,
        "FP":   32.00,
    }
    y1_tap = 32.85

    m12_l = [
        ("M1_0", "INP", "FN",   "TAIL"),
        ("M2_0", "INN", "TAIL", "FP"),
        ("M2_1", "INN", "FP",   "TAIL"),
        ("M1_1", "INP", "TAIL", "FN"),
        ("M1_2", "INP", "FN",   "TAIL"),
        ("M2_2", "INN", "TAIL", "FP"),
    ]
    m12_r = [
        ("M2_3", "INN", "FP",   "TAIL"),
        ("M1_3", "INP", "TAIL", "FN"),
        ("M1_4", "INP", "FN",   "TAIL"),
        ("M2_4", "INN", "TAIL", "FP"),
        ("M2_5", "INN", "FP",   "TAIL"),
        ("M1_5", "INP", "TAIL", "FN"),
    ]
    _, g_m0, sd_m0 = draw_interdigitated_stack(
        c, "p", 3.05, y1_diff, 2.50, 0.20,
        [("M0", "CLKB_L", "VDD", "TAIL")],
        rail_y=None, gate_y_map=r1_g, sd_y_map=r1_sd
    )
    _, g_m12_l, sd_m12_l = draw_interdigitated_stack(
        c, "p", 4.95, y1_diff, 2.50, 0.45,
        m12_l,
        rail_y=None, gate_y_map=r1_g, sd_y_map=r1_sd
    )
    _, g_m12_r, sd_m12_r = draw_interdigitated_stack(
        c, "p", 10.25, y1_diff, 2.50, 0.45,
        m12_r,
        rail_y=None, gate_y_map=r1_g, sd_y_map=r1_sd
    )
    _, g_m0b, sd_m0b = draw_interdigitated_stack(
        c, "p", 16.15, y1_diff, 2.50, 0.20,
        [("M0B", "CLKB_R", "TAIL", "VDD")],
        rail_y=None, gate_y_map=r1_g, sd_y_map=r1_sd
    )
    tie_dummy_poly_to_vdd(c, 4.20, 4.65, y1_diff, y1_diff + 2.50, r1_sd["VDD"])
    tie_dummy_poly_to_vdd(c, 15.35, 15.80, y1_diff, y1_diff + 2.50, r1_sd["VDD"])

    draw_tap_bar(c, "p", 1.10, 18.90, y1_tap)
    # Symmetric full-width VDD M2 shield bars bracketing INP/INN (23.20 & 25.00) and FN/FP (30.80 & 32.60)!
    for ys in (y1_vdd_g_shield_bot, y1_vdd_g_shield_top, y1_vdd_sd_shield_bot, y1_vdd_sd_shield_top):
        c.rect("m2", 1.25, ys - 0.16, 18.75, ys + 0.16)

    r1_g_merged = merge_spans(g_m0, g_m12_l, g_m12_r, g_m0b)
    in_min = min(r1_g_merged["INP"][0], r1_g_merged["INN"][0])
    in_max = max(r1_g_merged["INP"][1], r1_g_merged["INN"][1])
    r1_g_merged["INP"][0], r1_g_merged["INP"][1] = in_min, in_max
    r1_g_merged["INN"][0], r1_g_merged["INN"][1] = in_min, in_max
    r1_g_bars = draw_m2_bus(c, r1_g_merged)

    r1_sd_merged = merge_spans(sd_m0, sd_m12_l, sd_m12_r, sd_m0b)
    r1_sd_merged["FN"][0] = 4.50
    r1_sd_merged["FN"][1] = 14.90
    r1_sd_merged["FP"][0] = 5.10
    r1_sd_merged["FP"][1] = 15.50
    r1_sd_bars = draw_m2_bus(c, r1_sd_merged)

    # Continuous nwell enclosing Row 2 + Row 1 pMOS + both nsd tap bars
    c.rect("nwell", 0.70, 15.55, 19.30, 33.40)

    # ==========================================================================
    # SYMMETRIC M3 VERTICAL TRUNKS (exact L/R mirror symmetry about XMID = 10.0!)
    # ==========================================================================
    all_bars = [r3_g_bars, r3_sd_bars, r2_g_bars, r2_sd_bars, r1_g_bars, r1_sd_bars]

    def connect_m3(net, x, ys, bar_net=None):
        bn = bar_net or net
        y0, y1 = min(ys), max(ys)
        c.rect("m3", x - 0.20, y0 - 0.25, x + 0.20, y1 + 0.25)
        for y in ys:
            via2(c, x, y)
            for bars in all_bars:
                if bn in bars and abs(bars[bn][2] - y) < 0.01:
                    a, b, _ = bars[bn]
                    if x < a:
                        c.rect("m2", x - 0.20, y - 0.16, a + 0.10, y + 0.16)
                    elif x > b:
                        c.rect("m2", b - 0.10, y - 0.16, x + 0.20, y + 0.16)

    # 1) FN (left x=4.50) <-> FP (right x=15.50): exact mirror
    connect_m3("FN", 4.50,  [r3_g["FN"], r3_sd["FN"], r2_g["FN"], r1_sd["FN"]])
    connect_m3("FP", 15.50, [r3_g["FP"], r3_sd["FP"], r2_g["FP"], r1_sd["FP"]])

    # 2) OUTPB (left x=7.40) <-> OUTNB (right x=12.60): exact mirror + bottom pin drop
    connect_m3("OUTPB", 7.40,  [r3_g["OUTPB"], r3_sd["OUTPB"], r2_g["OUTPB"], r2_sd["OUTPB"]])
    c.rect("m3", 7.40 - 0.20, -0.60, 7.40 + 0.20, r3_g["OUTPB"])
    connect_m3("OUTNB", 12.60, [r3_g["OUTNB"], r3_sd["OUTNB"], r2_g["OUTNB"], r2_sd["OUTNB"]])
    c.rect("m3", 12.60 - 0.20, -0.60, 12.60 + 0.20, r3_g["OUTNB"])

    # 3) Symmetric split CLKB trunks: left x=2.35 & right x=17.65, joined at bottom y=1.15
    connect_m3("CLKB", 2.35,  [r3_g["CLKB"]], bar_net="CLKB")
    connect_m3("CLKB", 2.35,  [r3_g["CLKB"], r1_g["CLKB_L"]], bar_net="CLKB_L")
    c.rect("m3", 2.35 - 0.20, -0.60, 2.35 + 0.20, r3_g["CLKB"])
    connect_m3("CLKB", 17.65, [r3_g["CLKB"]], bar_net="CLKB")
    connect_m3("CLKB", 17.65, [r3_g["CLKB"], r1_g["CLKB_R"]], bar_net="CLKB_R")

    # 4) Symmetric VDD power straps on left (x=1.45) & right (x=18.55) tying BOTH tap bars + ALL 4 VDD M2 shields!
    for vx in (1.45, 18.55):
        for yt in (y2_tap, y1_tap):
            via1(c, vx, yt)
            via2(c, vx, yt)
        # Cleanly merge top shield (32.60) and y1_tap (32.85) m2 pads at both ends (zero notch)
        c.rect("m2", vx - 0.20, y1_vdd_sd_shield_top - 0.16, vx + 0.20, y1_tap + 0.20)
        connect_m3("VDD", vx, [r2_sd["VDD"], y2_tap, y1_vdd_g_shield_bot, y1_vdd_g_shield_top, r1_sd["VDD"], y1_vdd_sd_shield_bot, y1_tap])

    # 5) Symmetric VSS power straps on left (x=1.45) & right (x=18.55) tying bottom psd tap bar + VSS M2 shield + Row 3 VSS!
    for vx in (1.45, 18.55):
        via1(c, vx, y3_tap)
        via2(c, vx, y3_tap)
        connect_m3("VSS", vx, [y3_tap, y3_vss_shield, r3_sd["VSS"]])

    # 6) Symmetric top-edge INP (left x=7.00) & INN (right x=13.00) input drops
    for net, ix in (("INP", 7.00), ("INN", 13.00)):
        iy = r1_g[net]
        connect_m3(net, ix, [iy])
        c.rect("m3", ix - 0.20, iy - 0.25, ix + 0.20, 33.90)

    # Top-level ports (exact match to cim_comp_p.spice)
    c.label("INP",   "m3", 7.00,  33.60, port=True)
    c.label("INN",   "m3", 13.00, 33.60, port=True)
    c.label("CLKB",  "m3", 2.35,  -0.30, port=True)
    c.label("OUTPB", "m3", 7.40,  -0.30, port=True)
    c.label("OUTNB", "m3", 12.60, -0.30, port=True)
    c.label("VDD",   "m3", 1.45,  y1_tap, port=True)
    c.label("VSS",   "m1", 10.00, y3_tap, port=True)

    # Non-port internal labels (for RC-PEX symmetry reporting)
    c.label("FN",   "m3", 4.50,  15.50, port=False)
    c.label("FP",   "m3", 15.50, 15.50, port=False)
    c.label("YN",   "m2", 7.00,  r3_sd["YN"], port=False)
    c.label("YP",   "m2", 13.00, r3_sd["YP"], port=False)
    c.label("TAIL", "m2", 10.00, r1_sd["TAIL"], port=False)

    tcl_path = os.path.join(OUT_DIR, "cim_comp_p.tcl")
    lay.emit_tcl([c], tcl_path)
    bx0, by0, bx1, by1 = c.bbox()
    print(f"Generated {tcl_path} | bbox = ({bx0:.2f}, {by0:.2f}) -> ({bx1:.2f}, {by1:.2f}) = {bx1-bx0:.2f} x {by1-by0:.2f} um")


if __name__ == "__main__":
    build_cim_comp_p()
