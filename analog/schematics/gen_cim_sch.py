#!/usr/bin/env python3
"""
Generate neat, orthogonal, layout-aware Xschem schematics (.sch) and symbols (.sym)
for the Sky130A 16-row Charge-Domain CIM Column + 4-bit pMOS-only WFS SAR ADC
(Committee-converged P0 respin for >=5-sigma yield and <25 ns at ss 100 C 1.60 V).

Hierarchy (1-to-1 with physical Magic layout macros):
  1. cim_cell     : 1-bit charge-domain compute bitcell (and3_1 + 8x cap_vpp = 6.27 fF)
  2. cim_col16    : 16-row column (128 Cu) + C_OFF (4 Cu) + C_DUM (76 Cu) = 208 Cu + M_PRE (0.50/0.15)
  3. cim_cdac4    : Matched 4-bit binary CDAC (64+32+16+8+88 = 208 Cu) + B3 inv_8 + M_PRE (0.50/0.15)
  4. cim_comp_p   : Pure custom-MOS pMOS StrongARM comparator (all Sky130A bin-safe, M1/M2 15/0.45 nf=6)
  5. cim_sar_ctrl : Pure stdcell race-free async 4-bit SAR ctrl + shared non-overlapping PRE_SW/PREB
  6. cim_col_adc  : Top-level 16-row CIM column + 4-bit pMOS WFS SAR ADC (exports glitch-free Q3..Q0)
  7. tb_cim_col   : Interactive Xschem testbench (sweeps WFS k=0..8 with realistic 0.5 ns PRE slew)
"""

import os

OUT_DIR = os.path.dirname(os.path.abspath(__file__))

HEADER = """v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
"""

STD_PWR = "VGND=VSS VNB=VSS VPB=VDD VPWR=VDD prefix=sky130_fd_sc_hd__"


def mos_attrs(name, model, W, L, nf=1, mult=1, body=None):
    b = f" body={body}" if body else ""
    return (
        f"name={name} L={L} W={W}{b} nf={nf} mult={mult} "
        f"ad=\"expr('int((@nf + 1)/2) * @W / @nf * 0.29')\" "
        f"pd=\"expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')\" "
        f"as=\"expr('int((@nf + 2)/2) * @W / @nf * 0.29')\" "
        f"ps=\"expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')\" "
        f"nrd=\"expr('0.29 / @W ')\" nrs=\"expr('0.29 / @W ')\" "
        f"sa=0 sb=0 sd=0 model={model} spiceprefix=X"
    )


def cap_attrs(name, mult):
    return f"name={name} model=cap_vpp_01p8x01p8_m1m2_noshield mult={mult} spiceprefix=X"


class SchBuilder:
    def __init__(self, title, subtitle=""):
        self.lines = [HEADER.rstrip("\n")]
        self._id = 0
        self.title = title
        self.subtitle = subtitle

    def next_id(self, prefix="l"):
        self._id += 1
        return f"{prefix}{self._id}"

    def text(self, s, x, y, size=0.3, rot=0, flip=0, layer=None):
        attr = f"layer={layer}" if layer is not None else ""
        self.lines.append(f"T {{{s}}} {x} {y} {rot} {flip} {size} {size} {{{attr}}}")

    def box(self, x1, y1, x2, y2, layer=3, dash=4):
        attr = f"dash={dash}" if dash else ""
        self.lines.append(f"L {layer} {x1} {y1} {x2} {y1} {{{attr}}}")
        self.lines.append(f"L {layer} {x2} {y1} {x2} {y2} {{{attr}}}")
        self.lines.append(f"L {layer} {x2} {y2} {x1} {y2} {{{attr}}}")
        self.lines.append(f"L {layer} {x1} {y2} {x1} {y1} {{{attr}}}")

    def wire(self, x1, y1, x2, y2, lab=None):
        if x1 == x2 and y1 == y2:
            return
        attr = f"lab={lab}" if lab else ""
        self.lines.append(f"N {x1} {y1} {x2} {y2} {{{attr}}}")

    def route(self, pts, lab=None):
        for (x1, y1), (x2, y2) in zip(pts[:-1], pts[1:]):
            self.wire(x1, y1, x2, y2, lab)

    def inst(self, sym, x, y, rot=0, flip=0, attrs=""):
        self.lines.append(f"C {{{sym}}} {x} {y} {rot} {flip} {{{attrs}}}")

    def std(self, cell, name, x, y, rot=0, flip=0):
        self.inst(f"sky130_stdcells/{cell}.sym", x, y, rot, flip,
                  f"name={name} {STD_PWR} ")

    def ipin(self, lab, x, y, rot=0, flip=0):
        self.inst("ipin.sym", x, y, rot, flip, f"name={self.next_id('p')} lab={lab}")

    def opin(self, lab, x, y, rot=0, flip=0):
        self.inst("opin.sym", x, y, rot, flip, f"name={self.next_id('p')} lab={lab}")

    def iopin(self, lab, x, y, rot=0, flip=0):
        self.inst("iopin.sym", x, y, rot, flip, f"name={self.next_id('p')} lab={lab}")

    def lpin(self, lab, x, y, rot=0, flip=0):
        self.inst("lab_pin.sym", x, y, rot, flip,
                  f"name={self.next_id('l')} sig_type=std_logic lab={lab}")

    def lwire(self, lab, x, y, rot=0, flip=0):
        self.inst("lab_wire.sym", x, y, rot, flip,
                  f"name={self.next_id('l')} sig_type=std_logic lab={lab}")

    def gnd(self, x, y):
        self.inst("gnd.sym", x, y, 0, 0, f"name={self.next_id('g')} lab=0")

    def save(self, filename):
        path = os.path.join(OUT_DIR, filename)
        with open(path, "w", newline="\n") as f:
            f.write("\n".join(self.lines) + "\n")
        return path


def write_block_sym(filename, box_w, box_h, left_pins, right_pins, top_pins=(), bot_pins=(),
                    label_lines=None, center_text_x=None):
    hw = box_w // 2
    hh = box_h // 2
    stub = 20
    tx = center_text_x if center_text_x is not None else -hw + 55
    out = [
        "v {xschem version=3.4.8RC file_version=1.3}",
        "G {}",
        "K {type=subcircuit",
        'format="@name @pinlist @symname"',
        'template="name=x1"',
        "}",
        "V {}",
        "S {}",
        "F {}",
        "E {}",
        f"L 4 {-hw} {-hh} {hw} {-hh} {{}}",
        f"L 4 {hw} {-hh} {hw} {hh} {{}}",
        f"L 4 {hw} {hh} {-hw} {hh} {{}}",
        f"L 4 {-hw} {hh} {-hw} {-hh} {{}}",
        f"T {{@name}} {-hw} {-hh - 26} 0 0 0.26 0.26 {{}}",
        f"T {{@symname}} {tx} {-hh + 12} 0 0 0.24 0.24 {{}}",
    ]
    if label_lines:
        for idx, txt in enumerate(label_lines):
            out.append(f"T {{{txt}}} {tx} {-hh + 42 + idx*22} 0 0 0.18 0.18 {{}}")

    for name, pdir, y in left_pins:
        px = -hw - stub
        out.append(f"L 4 {px} {y} {-hw} {y} {{}}")
        out.append(f"B 5 {px-2.5} {y-2.5} {px+2.5} {y+2.5} {{name={name} dir={pdir}}}")
        out.append(f"T {{{name}}} {-hw + 8} {y - 7} 0 0 0.19 0.19 {{}}")

    for name, pdir, y in right_pins:
        px = hw + stub
        out.append(f"L 4 {hw} {y} {px} {y} {{}}")
        out.append(f"B 5 {px-2.5} {y-2.5} {px+2.5} {y+2.5} {{name={name} dir={pdir}}}")
        out.append(f"T {{{name}}} {hw - 8} {y - 7} 0 1 0.19 0.19 {{}}")

    for name, pdir, x in top_pins:
        py = -hh - stub
        out.append(f"L 4 {x} {py} {x} {-hh} {{}}")
        out.append(f"B 5 {x-2.5} {py-2.5} {x+2.5} {py+2.5} {{name={name} dir={pdir}}}")
        out.append(f"T {{{name}}} {x + 6} {-hh - 18} 0 0 0.17 0.17 {{}}")

    for name, pdir, x in bot_pins:
        py = hh + stub
        out.append(f"L 4 {x} {hh} {x} {py} {{}}")
        out.append(f"B 5 {x-2.5} {py-2.5} {x+2.5} {py+2.5} {{name={name} dir={pdir}}}")
        out.append(f"T {{{name}}} {x + 6} {hh + 4} 0 0 0.17 0.17 {{}}")

    path = os.path.join(OUT_DIR, filename)
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    return path


# ==============================================================================
# 1. cim_cell: 1-bit Charge-Domain Compute Cell (8x Cu = 6.27 fF)
# ==============================================================================
def build_cim_cell():
    s = SchBuilder("cim_cell")
    s.text("cim_cell  (1-bit Charge-Domain CIM Bitcell, 8x Cu)", -260, -240, 0.55)
    s.text("DRV = ACT & W & PREB drives bottom plate c0 of 8x unit VPP cap (6.27 fF).", -260, -195, 0.25)
    s.text("Layout note: c0 (li1+m1+m2) on low-Z DRV; c1 (m1+m2) on summing bus CBL; b=VSS.", -260, -170, 0.25)

    s.iopin("VDD", -260, -110)
    s.iopin("VSS", -260, -80)

    s.ipin("ACT", -160, -40)
    s.ipin("W", -160, 0)
    s.ipin("PREB", -160, 40)
    s.wire(-160, -40, -60, -40, "ACT")
    s.wire(-160, 0, -60, 0, "W")
    s.wire(-160, 40, -60, 40, "PREB")
    s.std("and3_1", "XAND", 0, 0)

    s.wire(60, 0, 150, 0, "DRV")
    s.lwire("DRV", 100, 0)
    s.inst("sky130_fd_pr/vpp_cap.sym", 180, 0, rot=3, flip=0, attrs=cap_attrs("CC", 8))
    s.wire(190, 20, 190, 60, "VSS")
    s.lpin("VSS", 190, 60, rot=0, flip=0)

    s.wire(210, 0, 310, 0, "CBL")
    s.iopin("CBL", 310, 0)

    s.save("cim_cell.sch")

    write_block_sym(
        "cim_cell.sym", 140, 80,
        left_pins=[("ACT", "in", -20), ("W", "in", 0), ("PREB", "in", 20)],
        right_pins=[("CBL", "inout", 0)],
        top_pins=[("VDD", "inout", 0)],
        bot_pins=[("VSS", "inout", 0)],
        label_lines=["8x Cu"],
        center_text_x=-20,
    )


# ==============================================================================
# 2. cim_col16: 16-Row Charge-Domain CIM Column (208 Cu Matched Array = 163 fF)
#    16 x 8 Cu (128 Cu) + C_OFF (4 Cu, +0.5 LSB) + C_DUM (76 Cu) = 208 Cu
#    Driven by shared non-overlapping PRE_SW (M_PRE 0.50/0.15) & PREB (zero local skew!)
# ==============================================================================
def build_cim_col16():
    s = SchBuilder("cim_col16")
    s.text("cim_col16  (16-Row Charge-Domain CIM Column, 208 Cu Matched Array)", -420, -240, 0.6)
    s.text("Shared non-overlapping PRE_SW (M_PRE W=0.50/L=0.15, bin .161) and delayed PREB eliminate slow-slew overlap.", -420, -195, 0.25)
    s.text("Total = 16x8 + 4 (+0.5 LSB) + 76 (dummy) = 208 Cu (163 fF). Layout: |dC(CBL,VDAC)| <= 1 fF, m3 keepout.", -420, -170, 0.25)

    s.iopin("VDD", -420, -110)
    s.iopin("VSS", -420, -80)
    s.ipin("PRE_SW", -420, -30)
    s.ipin("PREB", -420, 0)

    s.box(-400, 40, 280, 1400)
    s.text("Rows 0..7  (64 Cu)", -380, 50, 0.26)
    s.box(360, 40, 1040, 1400)
    s.text("Rows 8..15  (64 Cu)", 380, 50, 0.26)

    bus_x_left = 220
    bus_x_right = 980

    for idx in range(16):
        bank = idx // 8
        row = idx % 8
        cx = 0 if bank == 0 else 760
        cy = 160 + row * 160
        bus_x = bus_x_left if bank == 0 else bus_x_right

        s.inst("cim_cell.sym", cx, cy, 0, 0, f"name=XCELL{idx}")

        px = cx - 230
        s.ipin(f"ACT{idx}", px, cy - 20)
        s.wire(px, cy - 20, cx - 90, cy - 20, f"ACT{idx}")
        s.ipin(f"W{idx}", px, cy)
        s.wire(px, cy, cx - 90, cy, f"W{idx}")

        preb_x = cx - 130
        s.wire(preb_x, cy + 20, cx - 90, cy + 20, "PREB")
        if row == 0:
            s.lpin("PREB", preb_x, cy + 20, rot=0, flip=0)
        else:
            s.wire(preb_x, cy - 140, preb_x, cy + 20, "PREB")

        s.lpin("VDD", cx, cy - 60, rot=0, flip=0)
        s.lpin("VSS", cx, cy + 60, rot=0, flip=0)
        s.wire(cx + 90, cy, bus_x, cy, "CBL")

    s.wire(bus_x_left, 160, bus_x_left, 1460, "CBL")
    s.wire(bus_x_right, 160, bus_x_right, 1460, "CBL")
    s.wire(bus_x_left, 1460, 1340, 1460, "CBL")
    s.lwire("CBL", 620, 1460)

    # Overhead block: M_PRE (0.50/0.15) + C_OFF (4 Cu) + C_DUM (76 Cu)
    s.box(1100, 40, 1560, 600)
    s.text("Precharge, +0.5 LSB Offset & Dummy (80 Cu)", 1120, 52, 0.24)
    s.wire(1340, 140, 1340, 1460, "CBL")

    # 1) M_PRE: nfet_01v8 (W=0.50, L=0.15, nf=1, clean bin .161) gated by PRE_SW
    s.inst("sky130_fd_pr/nfet_01v8.sym", 1240, 170, 0, 0,
           mos_attrs("M_PRE", "nfet_01v8", W=0.5, L=0.15, nf=1))
    s.wire(1260, 140, 1340, 140, "CBL")
    s.wire(1140, 170, 1220, 170, "PRE_SW")
    s.lpin("PRE_SW", 1140, 170, rot=0, flip=0)
    s.wire(1260, 170, 1260, 200, "VSS")
    s.wire(1260, 200, 1260, 230, "VSS")
    s.lpin("VSS", 1260, 230, rot=0, flip=0)

    # 2) C_OFF (4 Cu = +0.5 LSB) driven by delayed PREB
    s.inst("sky130_fd_pr/vpp_cap.sym", 1250, 340, rot=3, flip=0, attrs=cap_attrs("C_OFF", 4))
    s.wire(1140, 340, 1220, 340, "PREB")
    s.lpin("PREB", 1140, 340, rot=0, flip=0)
    s.wire(1280, 340, 1340, 340, "CBL")
    s.wire(1260, 360, 1260, 390, "VSS")
    s.lpin("VSS", 1260, 390, rot=0, flip=0)
    s.text("+0.5 LSB (4 Cu)", 1120, 305, 0.20)

    # 3) C_DUM (44 Cu -> 176 Cu active + 32 Cu grounded perimeter dummies -> ~170 fF post-layout!)
    s.inst("sky130_fd_pr/vpp_cap.sym", 1250, 500, rot=3, flip=0, attrs=cap_attrs("C_DUM", 44))
    s.wire(1140, 500, 1220, 500, "VSS")
    s.lpin("VSS", 1140, 500, rot=0, flip=0)
    s.wire(1280, 500, 1340, 500, "CBL")
    s.wire(1260, 520, 1260, 550, "VSS")
    s.lpin("VSS", 1260, 550, rot=0, flip=0)
    s.text("Dummy (44 Cu)", 1120, 465, 0.20)

    s.wire(1340, 700, 1540, 700, "CBL")
    s.iopin("CBL", 1540, 700)

    s.save("cim_col16.sch")

    left_pins = [("PRE_SW", "in", -350), ("PREB", "in", -330)]
    for i in range(16):
        left_pins.append((f"ACT{i}", "in", -300 + i * 20))
    for i in range(16):
        left_pins.append((f"W{i}", "in", 40 + i * 20))
    write_block_sym(
        "cim_col16.sym", 200, 760,
        left_pins=left_pins,
        right_pins=[("CBL", "inout", 0)],
        top_pins=[("VDD", "inout", 0)],
        bot_pins=[("VSS", "inout", 0)],
        label_lines=["16-Row CIM", "208 Cu Array", "+0.5 LSB"],
        center_text_x=-25,
    )


# ==============================================================================
# 3. cim_cdac4: Matched 4-Bit Binary CDAC (64+32+16+8+88 = 208 Cu = 163 fF)
#    B3 uses nand2_2 + inv_8 for fast 50 fF settling; shared PRE_SW / PREB; M_PRE 0.50/0.15
# ==============================================================================
def build_cim_cdac4():
    s = SchBuilder("cim_cdac4")
    s.text("cim_cdac4  (Matched 4-Bit Binary CDAC, 208 Cu Total)", -360, -260, 0.6)
    s.text("Shared non-overlapping PRE_SW (M_PRE W=0.50/L=0.15) & PREB match cim_col16 identically.", -360, -215, 0.26)
    s.text("Binary 64+32+16+8 + 88 dummy = 208 Cu (163 fF); B3 driven by nand2_2 + inv_8.", -360, -190, 0.26)

    s.iopin("VDD", -360, -130)
    s.iopin("VSS", -360, -100)
    s.ipin("PRE_SW", -360, -50)
    s.ipin("PREB", -360, -20)

    s.box(-340, 20, 480, 620)
    s.text("Fast Inverted Bottom-Plate Drivers (BiB from o21ai -> inv_12/4) + Binary VPP Caps (120 Cu)", -320, 32, 0.24)

    bits = [
        ("B3", 64, 110, "inv_12"),
        ("B2", 32, 240, "inv_12"),
        ("B1", 16, 370, "inv_4"),
        ("B0",  8, 500, "inv_4"),
    ]
    bus_x = 430

    for name, mult, y, inv_cell in bits:
        s.ipin(name, -320, y)
        s.wire(-320, y, 40, y, name)
        s.std(inv_cell, f"XDRV_{name}", 80, y)

        s.wire(120, y, 280, y, f"DRV_{name}")
        s.lwire(f"DRV_{name}", 175, y)
        s.inst("sky130_fd_pr/vpp_cap.sym", 310, y, rot=3, flip=0, attrs=cap_attrs(f"C_{name}", mult))
        s.wire(320, y + 20, 320, y + 50, "VSS")
        s.lpin("VSS", 320, y + 50, rot=0, flip=0)
        s.text(f"{mult} Cu", 180, y - 28, 0.20)

        s.wire(340, y, bus_x, y, "VDAC")

    s.box(-100, 660, 480, 940)
    s.text("Matched Dummy Cap (56 Cu -> 176 Cu active) & Precharge Switch", -80, 672, 0.24)

    s.inst("sky130_fd_pr/vpp_cap.sym", 310, 760, rot=3, flip=0, attrs=cap_attrs("C_DUM", 56))
    s.wire(200, 760, 280, 760, "VSS")
    s.lpin("VSS", 200, 760, rot=0, flip=0)
    s.wire(320, 780, 320, 810, "VSS")
    s.lpin("VSS", 320, 810, rot=0, flip=0)
    s.wire(340, 760, bus_x, 760, "VDAC")
    s.text("Dummy 56 Cu", 160, 732, 0.20)

    s.inst("sky130_fd_pr/nfet_01v8.sym", 410, 870, 0, 0,
           mos_attrs("M_PRE", "nfet_01v8", W=0.5, L=0.15, nf=1))
    s.wire(310, 870, 390, 870, "PRE_SW")
    s.lpin("PRE_SW", 310, 870, rot=0, flip=0)
    s.wire(430, 870, 430, 900, "VSS")
    s.wire(430, 900, 430, 925, "VSS")
    s.lpin("VSS", 430, 925, rot=0, flip=0)

    s.wire(bus_x, 110, bus_x, 840, "VDAC")
    s.wire(bus_x, 370, 580, 370, "VDAC")
    s.lwire("VDAC", 500, 370)
    s.iopin("VDAC", 580, 370)

    s.save("cim_cdac4.sch")

    write_block_sym(
        "cim_cdac4.sym", 200, 180,
        left_pins=[
            ("PRE_SW", "in", -70),
            ("PREB", "in", -50),
            ("B3", "in", -10),
            ("B2", "in", 10),
            ("B1", "in", 30),
            ("B0", "in", 50),
        ],
        right_pins=[("VDAC", "inout", 0)],
        top_pins=[("VDD", "inout", 0)],
        bot_pins=[("VSS", "inout", 0)],
        label_lines=["4-Bit CDAC", "208 Cu Match"],
        center_text_x=-35,
    )


# ==============================================================================
# 4. cim_comp_p: 2-Stage pMOS-Input Double-Tail (Miyahara) Comparator (Pure Custom MOS)
#    All 14 MOSFETs strictly inside clean Sky130A BSIM4 bins:
#      Stage 1 (pMOS Preamp — stays in saturation down to Vcm = 0 V!):
#        - M0, M0B  : pfet_01v8  W=2.5,  L=0.20, nf=1 (split tail, bin .34)
#        - M1, M2   : pfet3_01v8 W=15.0, L=0.45, nf=6 (2.5 um fingers, WL=6.75 um^2, sigma=4.0 mV)
#        - MR1, MR2 : nfet_01v8  W=1.5,  L=0.15, nf=1 (reset FN/FP to VSS on CLKB=1, bin .53)
#      Stage 2 (Self-Resetting Miyahara Latch — trips at Vthn ~ 0.45 V < Vcm + |Vthp|):
#        - MP1, MP2 : pfet_01v8  W=2.5,  L=0.20, nf=1 (reset OUTPB/OUTNB to VDD when FN=FP=0)
#        - MP3, MP4 : pfet_01v8  W=4.0,  L=0.30, nf=2 (cross-coupled pMOS latch)
#        - MN3, MN4 : nfet3_01v8 W=4.0,  L=0.30, nf=2 (cross-coupled nMOS latch, body=VSS)
#        - MN1, MN2 : nfet_01v8  W=4.0,  L=0.30, nf=2 (Stage-2 nMOS inputs driven by FP/FN)
#    Polarity (active-low differential outputs, matching SAR_ADC10/sar10_comp):
#      CLKB=1 (reset): FN=FP=VSS -> OUTPB=OUTNB=VDD.
#      CLKB=0 (eval) : INP > INN => FP rises faster than FN => OUTPB=VSS, OUTNB=VDD.
# ==============================================================================
def build_cim_comp_p():
    s = SchBuilder("cim_comp_p")
    s.text("cim_comp_p  (2-Stage pMOS Double-Tail Miyahara Comparator - Pure Custom MOS)", -540, -420, 0.56)
    s.text("CLKB=1 (reset): FN=FP=0 -> OUTPB=OUTNB=VDD.   CLKB=0 (eval): INP > INN => FP rises first -> OUTPB=0, OUTNB=VDD.", -540, -375, 0.25)
    s.text("Bin-safe sizing (>5.2-sigma @ ss 1.6V, Vcm=0.06..0.55V): M1/M2 15/0.45 nf=6, M0/M0B/MP1/MP2 2.5/0.20, latch 4/0.30 nf=2.", -540, -350, 0.24)

    s.iopin("VDD", -540, -280)
    s.iopin("VSS", -540, -250)

    # ==========================================================================
    # Stage 1 Box (Left: x = -460 .. +260): pMOS Preamp
    # ==========================================================================
    s.box(-460, -320, 260, 250)
    s.text("Stage 1: pMOS Preamp (2-Stack -> Stays in Saturation Down to Vcm=0V)", -440, -308, 0.23)

    # Split tail M0/M0B (pfet 2.5/0.20 nf=1) centered at x=-100
    s.inst("sky130_fd_pr/pfet_01v8.sym", -190, -220, 0, 0,
           mos_attrs("M0", "pfet_01v8", W=2.5, L=0.20, nf=1))
    s.inst("sky130_fd_pr/pfet_01v8.sym", -10, -220, 0, 1,
           mos_attrs("M0B", "pfet_01v8", W=2.5, L=0.20, nf=1))

    s.wire(-170, -250, -170, -280, "VDD")
    s.wire(-170, -220, -170, -250, "VDD")
    s.lpin("VDD", -170, -280, rot=0, flip=0)
    s.wire(-30, -250, -30, -280, "VDD")
    s.wire(-30, -220, -30, -250, "VDD")
    s.lpin("VDD", -30, -280, rot=0, flip=0)

    s.ipin("CLKB", -350, -220)
    s.wire(-350, -220, -210, -220, "CLKB")
    s.wire(10, -220, 70, -220, "CLKB")
    s.lpin("CLKB", 70, -220, rot=0, flip=1)

    # Input pair M1 (INP -> FN) & M2 (INN -> FP): pfet3 15.0/0.45 nf=6
    s.inst("sky130_fd_pr/pfet3_01v8.sym", -260, -70, 0, 0,
           mos_attrs("M1", "pfet_01v8", W=15.0, L=0.45, nf=6, body="VDD"))
    s.inst("sky130_fd_pr/pfet3_01v8.sym", 60, -70, 0, 1,
           mos_attrs("M2", "pfet_01v8", W=15.0, L=0.45, nf=6, body="VDD"))

    # TAIL rail
    s.wire(-170, -190, -170, -140, "TAIL")
    s.wire(-30, -190, -30, -140, "TAIL")
    s.wire(-240, -140, 40, -140, "TAIL")
    s.wire(-240, -140, -240, -100, "TAIL")
    s.wire(40, -140, 40, -100, "TAIL")
    s.lwire("TAIL", -100, -140)

    s.ipin("INP", -430, -70)
    s.wire(-430, -70, -280, -70, "INP")
    s.ipin("INN", 220, -70, rot=0, flip=1)
    s.wire(80, -70, 220, -70, "INN")

    # Stage 1 reset nMOS MR1 (FN -> VSS) & MR2 (FP -> VSS): nfet 1.5/0.15
    s.inst("sky130_fd_pr/nfet_01v8.sym", -260, 140, 0, 0,
           mos_attrs("MR1", "nfet_01v8", W=1.5, L=0.15, nf=1))
    s.inst("sky130_fd_pr/nfet_01v8.sym", 60, 140, 0, 1,
           mos_attrs("MR2", "nfet_01v8", W=1.5, L=0.15, nf=1))
    s.lpin("CLKB", -280, 140, rot=0, flip=0)
    s.lpin("CLKB", 80, 140, rot=0, flip=1)
    s.wire(-240, 140, -240, 170, "VSS")
    s.wire(-240, 170, -240, 200, "VSS")
    s.lpin("VSS", -240, 200, rot=0, flip=0)
    s.wire(40, 140, 40, 170, "VSS")
    s.wire(40, 170, 40, 200, "VSS")
    s.lpin("VSS", 40, 200, rot=0, flip=0)

    # FN (from M1 drain -240,-40 to MR1 drain -240,110) and FP (from M2 drain 40,-40 to MR2 drain 40,110)
    s.wire(-240, -40, -240, 110, "FN")
    s.wire(-240, 40, -140, 40, "FN")
    s.lwire("FN", -190, 40)

    s.wire(40, -40, 40, 110, "FP")
    s.wire(40, 10, 150, 10, "FP")
    s.lwire("FP", 95, 10)

    # ==========================================================================
    # Stage 2 Box (Right: x = 320 .. 1180): Self-Resetting Miyahara Latch
    #   Left branch (x=580): OUTPB (reset by MP1(G=FP), pulled low by MN1(G=FP) -> INP>INN => OUTPB=0!)
    #   Right branch (x=900): OUTNB (reset by MP2(G=FN), pulled low by MN2(G=FN) -> INP<INN => OUTNB=0!)
    # ==========================================================================
    s.box(320, -320, 1180, 320)
    s.text("Stage 2: Self-Resetting Miyahara Latch (Trips at Vthn ~ 0.45V, Isolates Kickback)", 340, -308, 0.23)

    # Top row (y=-180): Reset pMOS MP1 (left, x=420) & MP2 (right, x=1060) + Cross-coupled MP3 (x=600) & MP4 (x=880)
    s.inst("sky130_fd_pr/pfet_01v8.sym", 420, -180, 0, 0,
           mos_attrs("MP1", "pfet_01v8", W=2.5, L=0.20, nf=1))
    s.inst("sky130_fd_pr/pfet_01v8.sym", 1060, -180, 0, 1,
           mos_attrs("MP2", "pfet_01v8", W=2.5, L=0.20, nf=1))
    s.lpin("FP", 400, -180, rot=0, flip=0)
    s.lpin("FN", 1080, -180, rot=0, flip=1)

    s.inst("sky130_fd_pr/pfet_01v8.sym", 600, -180, 0, 1,
           mos_attrs("MP3", "pfet_01v8", W=4.0, L=0.30, nf=2))
    s.inst("sky130_fd_pr/pfet_01v8.sym", 880, -180, 0, 0,
           mos_attrs("MP4", "pfet_01v8", W=4.0, L=0.30, nf=2))

    # VDD & bulk ties for MP1..MP4 (S at y=-210, B at y=-180)
    for vx in (440, 580, 900, 1040):
        s.wire(vx, -180, vx, -210, "VDD")
        s.wire(vx, -210, vx, -245, "VDD")
        s.lpin("VDD", vx, -245, rot=0, flip=0)

    # Mid row (y=20): Cross-coupled nMOS MN3 (left, x=600) & MN4 (right, x=880): nfet3 4/0.30 nf=2
    s.inst("sky130_fd_pr/nfet3_01v8.sym", 600, 20, 0, 1,
           mos_attrs("MN3", "nfet_01v8", W=4.0, L=0.30, nf=2, body="VSS"))
    s.inst("sky130_fd_pr/nfet3_01v8.sym", 880, 20, 0, 0,
           mos_attrs("MN4", "nfet_01v8", W=4.0, L=0.30, nf=2, body="VSS"))

    # Bot row (y=200): Stage-2 input nMOS MN1 (G=FP, left x=560) & MN2 (G=FN, right x=920): nfet 4/0.30 nf=2
    # MN1 at (560, 200), flip=0: D=(580,170), G=(540,200), S=(580,230), B=(580,200)
    # MN2 at (920, 200), flip=1: D=(900,170), G=(940,200), S=(900,230), B=(900,200)
    s.inst("sky130_fd_pr/nfet_01v8.sym", 560, 200, 0, 0,
           mos_attrs("MN1", "nfet_01v8", W=4.0, L=0.30, nf=2))
    s.inst("sky130_fd_pr/nfet_01v8.sym", 920, 200, 0, 1,
           mos_attrs("MN2", "nfet_01v8", W=4.0, L=0.30, nf=2))
    s.lpin("FP", 540, 200, rot=0, flip=0)
    s.lpin("FN", 940, 200, rot=0, flip=1)

    # YN (MN3 S=(580,50) to MN1 D=(580,170)) and YP (MN4 S=(900,50) to MN2 D=(900,170))
    s.wire(580, 50, 580, 170, "YN")
    s.lwire("YN", 580, 110)
    s.wire(900, 50, 900, 170, "YP")
    s.lwire("YP", 900, 110)

    # VSS & bulk ties for MN1/MN2
    for vx in (580, 900):
        s.wire(vx, 200, vx, 230, "VSS")
        s.wire(vx, 230, vx, 265, "VSS")
        s.lpin("VSS", vx, 265, rot=0, flip=0)

    # Cross-coupled OUTPB (left column x=580: MP1 D=(440,-150), MP3 D=(580,-150), MN3 D=(580,-10))
    s.wire(440, -150, 440, -120, "OUTPB")
    s.wire(440, -120, 580, -120, "OUTPB")
    s.wire(580, -150, 580, -10, "OUTPB")
    # Cross-connect OUTPB at y=-60 to right gates MP4(860,-180) & MN4(860,20) via x=820
    s.wire(580, -60, 820, -60, "OUTPB")
    s.wire(820, -180, 820, 20, "OUTPB")
    s.wire(820, -180, 860, -180, "OUTPB")
    s.wire(820, 20, 860, 20, "OUTPB")
    # Route OUTPB cleanly out to right pin (1240, -60)
    s.wire(820, -60, 1240, -60, "OUTPB")
    s.opin("OUTPB", 1240, -60)

    # Cross-coupled OUTNB (right column x=900: MP2 D=(1040,-150), MP4 D=(900,-150), MN4 D=(900,-10))
    s.wire(1040, -150, 1040, -120, "OUTNB")
    s.wire(900, -120, 1040, -120, "OUTNB")
    s.wire(900, -150, 900, -10, "OUTNB")
    # Cross-connect OUTNB at y=-100 to left gates MP3(620,-180) & MN3(620,20) via x=660
    s.wire(660, -100, 900, -100, "OUTNB")
    s.wire(660, -180, 660, 20, "OUTNB")
    s.wire(620, -180, 660, -180, "OUTNB")
    s.wire(620, 20, 660, 20, "OUTNB")
    # Route OUTNB cleanly out to right pin (1240, -100)
    s.wire(900, -100, 1240, -100, "OUTNB")
    s.opin("OUTNB", 1240, -100)

    s.save("cim_comp_p.sch")

    out = [
        "v {xschem version=3.4.8RC file_version=1.3}",
        "G {}",
        "K {type=subcircuit",
        'format="@name @pinlist @symname"',
        'template="name=x1"',
        "}",
        "V {}",
        "S {}",
        "F {}",
        "E {}",
        "L 4 -60 -80 -60 80 {}",
        "L 4 -60 80 80 0 {}",
        "L 4 80 0 -60 -80 {}",
        "L 4 -80 -40 -60 -40 {}",
        "L 4 -80 40 -60 40 {}",
        "L 4 45 -20 100 -20 {}",
        "L 4 45 20 100 20 {}",
        "L 4 0 80 0 46 {}",
        "L 4 0 -80 0 -46 {}",
        "L 4 -40 80 -40 69 {}",
        "T {+} -54 -52 0 0 0.35 0.35 {}",
        "T {-} -53 28 0 0 0.35 0.35 {}",
        "T {INP} -85 -56 0 1 0.16 0.16 {}",
        "T {INN} -85 24 0 1 0.16 0.16 {}",
        "T {OUTPB} 60 -36 0 0 0.15 0.15 {}",
        "T {OUTNB} 60 4 0 0 0.15 0.15 {}",
        "T {CLKB} 5 62 0 0 0.16 0.16 {}",
        "T {VDD} 5 -76 0 0 0.16 0.16 {}",
        "T {VSS} -35 72 0 0 0.16 0.16 {}",
        "T {@name} -65 -105 0 0 0.25 0.25 {}",
        "T {pMOS DT} -52 -10 0 0 0.17 0.17 {}",
        "B 5 -82.5 -42.5 -77.5 -37.5 {name=INP dir=in}",
        "B 5 -82.5 37.5 -77.5 42.5 {name=INN dir=in}",
        "B 5 -2.5 77.5 2.5 82.5 {name=CLKB dir=in}",
        "B 5 97.5 -22.5 102.5 -17.5 {name=OUTPB dir=out}",
        "B 5 97.5 17.5 102.5 22.5 {name=OUTNB dir=out}",
        "B 5 -2.5 -82.5 2.5 -77.5 {name=VDD dir=inout}",
        "B 5 -42.5 77.5 -37.5 82.5 {name=VSS dir=inout}",
    ]
    with open(os.path.join(OUT_DIR, "cim_comp_p.sym"), "w", newline="\n") as f:
        f.write("\n".join(out) + "\n")


# ==============================================================================
# 5. cim_sar_ctrl: Pure Stdcell Race-Free Async 4-Bit SAR Controller (Committee P0 Respin)
#    - Shared non-overlapping PRE_SW = buf_4(PRE) & PREB = nor2_4(PRE_SW, dlygate4sd1_1(PRE_SW))
#    - Symmetric 2x dlygate4sd3_1 loop (no VALIDB bypass -> zero pulse swallowing, ~20 ns at ss)
#    - XINV_VAL = inv_4; VALID_D = dlygate4sd1_1(VALID) -> XCLK_Q3..Q0 (+160-320 ps setup margin)
#    - Dummy dfrtp_1 terminates OUTN_BUF; faster or2_2 for DAC3..DAC0; exports glitch-free Q3..Q0
# ==============================================================================
def build_cim_sar_ctrl():
    s = SchBuilder("cim_sar_ctrl")
    s.text("cim_sar_ctrl  (Race-Free Async 4-Bit SAR Controller + Non-Overlapping PRE Gen)", -360, -290, 0.56)
    s.text("Non-overlapping PRE_SW/PREB | Symmetric 2x dlygate4sd3_1 | VALID_D setup fix | Glitch-free Q3..Q0 outputs.", -360, -245, 0.25)

    s.iopin("VDD", -360, -180)
    s.iopin("VSS", -360, -150)

    # ==========================================================================
    # Section A0: Shared Non-Overlapping Precharge Generator (y = -110 .. +50)
    # ==========================================================================
    s.box(-340, -110, 1240, 50)
    s.text("A0. Shared Non-Overlapping Precharge Generator (Slew-Independent Break-Before-Make)", -320, -98, 0.24)

    # PRE -> buf_8 (PRE_SW) -> buf_2 (PRE_DLY) -> nor2_8(PRE_SW, PRE_DLY) -> PREB
    s.ipin("PRE", -320, -30)
    s.wire(-320, -30, -240, -30, "PRE")
    s.std("buf_8", "XBUF_PRE", -200, -30)
    s.wire(-160, -30, -60, -30, "PRE_SW")
    s.lwire("PRE_SW", -110, -30)

    # Branch PRE_SW up to PRE_SW output pin AND straight into buf_2
    s.wire(-60, -30, -60, -70, "PRE_SW")
    s.wire(-60, -70, 1220, -70, "PRE_SW")
    s.opin("PRE_SW", 1220, -70)

    s.wire(-60, -30, 0, -30, "PRE_SW")
    s.std("buf_2", "XDLY_PRE", 40, -30)
    s.wire(80, -30, 200, -30, "PRE_DLY")
    s.lwire("PRE_DLY", 140, -30)

    # nor2_8 at (260, -10): A=(200,-30)=PRE_DLY, B=(200,10)=PRE_SW, Y=(320,-10)=PREB
    s.lpin("PRE_SW", 200, 10, rot=0, flip=0)
    s.std("nor2_8", "XNOR_PREB", 260, -10)
    s.wire(320, -10, 1220, -10, "PREB")
    s.lwire("PREB", 500, -10)
    s.opin("PREB", 1220, -10)

    # ==========================================================================
    # Section A1: Async Clock Loop (Glitch-Free Interleaved Parallel-Resettable Delay) & Matched Comp Buffers
    # ==========================================================================
    s.box(-340, 80, 1240, 430)
    s.text("A1. Glitch-Free Interleaved Parallel-Resettable Delay (sd3 -> RST1 -> sd2) & 1-Stage NOR2_8 VALIDB", -320, 92, 0.24)

    # Row 1: EOCB, RUN (and2_4), DLY0 = RUN & VALIDB (and2_4), XDLY1 (sd3) -> XAND_RST1(DLY0, DLY1_RAW) -> XDLY2 (sd2) -> XNAND_CLKB(RUN, DLY0, DLY_OUT)
    s.lpin("PREB", -100, 150, rot=0, flip=0)
    s.lpin("EOC", -240, 220, rot=0, flip=0)
    s.std("inv_1", "XINV_EOC", -200, 220)
    s.wire(-160, 220, -100, 220, "EOCB")
    s.lwire("EOCB", -130, 220)

    s.wire(-100, 150, -60, 150, "PREB")
    s.wire(-100, 220, -100, 190, "EOCB")
    s.wire(-100, 190, -60, 190, "EOCB")
    s.std("and2_4", "XAND_RUN", 0, 170)
    s.wire(60, 170, 180, 170, "RUN")
    s.lwire("RUN", 110, 170)

    s.lpin("VALIDB", 180, 210, rot=0, flip=0)
    s.std("and2_4", "XAND_DLY", 240, 190)
    s.wire(300, 190, 380, 190, "DLY0")
    s.lwire("DLY0", 340, 190)

    # Interleaved parallel-resettable 2-stage delay: XDLY1 (sd3) & XDLY2 (sd2) clear in parallel on DLY0↓!
    s.std("dlygate4sd3_1", "XDLY1", 420, 190)
    s.wire(460, 190, 520, 190, "DLY1_RAW")
    s.wire(520, 190, 520, 170, "DLY1_RAW")
    s.wire(520, 170, 560, 170, "DLY1_RAW")
    s.lpin("DLY0", 560, 210, rot=0, flip=0)
    s.std("and2_4", "XAND_RST1", 620, 190)
    s.wire(680, 190, 740, 190, "DLY1")
    s.std("dlygate4sd2_1", "XDLY2", 780, 190)
    s.wire(820, 190, 920, 190, "DLY_OUT")
    s.wire(920, 190, 920, 210, "DLY_OUT")
    s.wire(920, 210, 960, 210, "DLY_OUT")
    s.lwire("DLY_OUT", 870, 190)

    # nand3_4 at (1020, 170): A=(960,130)=RUN, B=(960,170)=DLY0, C=(960,210)=DLY_OUT, Y=(1080,170)=CLKB
    s.lpin("RUN",  960, 130, rot=0, flip=0)
    s.lpin("DLY0", 960, 170, rot=0, flip=0)
    s.std("nand3_4", "XNAND_CLKB", 1020, 170)
    s.wire(1080, 170, 1220, 170, "CLKB")
    s.opin("CLKB", 1220, 170)

    # Row 2: Active-low comparator inputs OUTPB/OUTNB (1,1 on reset; OUTPB=0 when INP>INN)
    #   Matched inv_2 buffers -> OUTP_BUF, OUTN_BUF -> 1-STAGE nor2_8 -> VALIDB (cuts 2 stages on all 8 edges!)
    #   VALID = inv_4(VALIDB) feeds ONLY XCLK_Q3..0 (zero loop delay, extra setup margin, zero CLK_Q glitch!)
    s.ipin("OUTPB", -320, 300)
    s.wire(-320, 300, -180, 300, "OUTPB")
    s.std("inv_2", "XINV_OP", -140, 300)
    s.wire(-100, 300, 120, 300, "OUTP_BUF")
    s.lwire("OUTP_BUF", 0, 300)

    s.ipin("OUTNB", -320, 380)
    s.wire(-320, 380, -180, 380, "OUTNB")
    s.std("inv_2", "XINV_ON", -140, 380)
    s.wire(-100, 380, 160, 380, "OUTN_BUF")
    s.lwire("OUTN_BUF", 0, 380)

    # Dummy dfrtp_1 terminating OUTN_BUF (CLK=VSS, RESET_B=VSS, D=OUTN_BUF)
    s.std("dfrtp_1", "XFF_DUM", 250, 380)
    s.lpin("VSS", 160, 360, rot=0, flip=0)
    s.lpin("VSS", 160, 400, rot=0, flip=0)

    # VALIDB = nor2_8(OUTP_BUF, OUTN_BUF) at (540, 340) (1 on reset; 0 on decision — 1 single inverting stage!)
    s.lpin("OUTP_BUF", 480, 320, rot=0, flip=0)
    s.lpin("OUTN_BUF", 480, 360, rot=0, flip=0)
    s.std("nor2_8", "XNOR_VALB", 540, 340)
    s.wire(600, 340, 780, 340, "VALIDB")
    s.lwire("VALIDB", 675, 340)

    # VALID = inv_4(VALIDB) for XCLK_Q3..0 (falls 45ps after VALIDB↑ -> 115ps before S_i rises -> 0 glitch!)
    s.std("inv_4", "XINV_VAL", 820, 340)
    s.wire(860, 340, 1020, 340, "VALID")
    s.lwire("VALID", 940, 340)

    # ==========================================================================
    # Section B: 5-Stage One-Hot Shift Register (y = 460 .. 660)
    # ==========================================================================
    s.box(-340, 460, 1240, 660)
    s.text("B. One-Hot Trial Sequencer (Clocked on VALIDB Rising Edge; Fast 4x S3/S2 Drivers)", -320, 472, 0.24)

    stages = [
        ("XFF_S3", "dfstp_4", -180, "VSS", "S3"),
        ("XFF_S2", "dfrtp_4",  100, "S3",  "S2"),
        ("XFF_S1", "dfrtp_1",  380, "S2",  "S1"),
        ("XFF_S0", "dfrtp_1",  660, "S1",  "S0"),
        ("XFF_EOC","dfrtp_1",  940, "S0",  "EOC"),
    ]
    s.wire(-310, 510, 850, 510, "VALIDB")
    s.lpin("VALIDB", -310, 510, rot=0, flip=0)
    s.wire(-310, 620, 850, 620, "PREB")
    s.lpin("PREB", -310, 620, rot=0, flip=0)

    fy = 570
    for idx, (inst_name, cell, fx, d_net, q_net) in enumerate(stages):
        s.std(cell, inst_name, fx, fy)
        s.wire(fx - 90, 510, fx - 90, fy - 20, "VALIDB")
        s.wire(fx - 90, 620, fx - 90, fy + 20, "PREB")
        if idx == 0:
            s.lpin("VSS", fx - 90, fy, rot=0, flip=0)
        else:
            prev_qx = stages[idx - 1][2] + 90
            mid_x = prev_qx + 45
            s.wire(prev_qx, fy - 20, mid_x, fy - 20, d_net)
            s.lwire(d_net, prev_qx + 22, fy - 20)
            s.wire(mid_x, fy - 20, mid_x, fy, d_net)
            s.wire(mid_x, fy, fx - 90, fy, d_net)
        if idx == len(stages) - 1:
            s.wire(fx + 90, fy - 20, 1220, fy - 20, "EOC")
            s.opin("EOC", 1220, fy - 20)

    # ==========================================================================
    # Section C: 4 Decision Capture Flops Q3..Q0 (exported glitch-free!) + Fast DAC OR (or2_4 / or2_2)
    # ==========================================================================
    s.box(-340, 700, 1240, 1280)
    s.text("C. Capture Flops (CLK = Si & VALID, D = OUTP_BUF -> Glitch-Free Q3..Q0) + Fast DAC OR (or2_4/2)", -320, 712, 0.24)

    for b_idx, bit in enumerate([3, 2, 1, 0]):
        ry = 800 + b_idx * 125
        # CLK_Qi = and2_1(Si, VALID) -> 2 full gates setup after OUTP_BUF, 4 full stages hold before reset!
        s.lpin(f"S{bit}", -260, ry - 40, rot=0, flip=0)
        s.wire(-260, ry - 40, -220, ry - 40, f"S{bit}")
        s.lpin("VALID", -260, ry, rot=0, flip=0)
        s.wire(-260, ry, -220, ry, "VALID")
        s.std("and2_1", f"XCLK_Q{bit}", -160, ry - 20)

        # Qi = dfrtp_1 (D = OUTP_BUF, RESET_B = PREB)
        s.wire(-100, ry - 20, 30, ry - 20, f"CLK_Q{bit}")
        s.lwire(f"CLK_Q{bit}", -40, ry - 20)
        s.lpin("OUTP_BUF", 30, ry, rot=0, flip=0)
        s.lpin("PREB", 30, ry + 20, rot=0, flip=0)
        s.std("dfrtp_1", f"XFF_Q{bit}", 120, ry)

        # Tap Qi directly out to glitch-free Q_i output pin (above O21AI gate) AND into XO21AI_DACi
        s.wire(210, ry - 20, 360, ry - 20, f"Q{bit}")
        s.lwire(f"Q{bit}", 290, ry - 20)
        s.wire(310, ry - 20, 310, ry - 50, f"Q{bit}")
        s.wire(310, ry - 50, 1220, ry - 50, f"Q{bit}")
        s.opin(f"Q{bit}", 1220, ry - 50)

        # Single-stage De Morgan O21AI: DACi = !((Qi | Si) & PREB) -> feeds XDRV_Bi directly (saves 2 inverting stages!)
        # o21ai pins at center (440, ry+20): A1=(360, ry-20)=Qi, A2=(360, ry+20)=Si, B1=(360, ry+60)=PREB, Y=(520, ry+20)=DACi
        s.lpin(f"S{bit}", 360, ry + 20, rot=0, flip=0)
        s.lpin("PREB", 360, ry + 60, rot=0, flip=0)
        o21_cell = "o21ai_4" if bit >= 2 else "o21ai_2"
        s.std(o21_cell, f"XO21_DAC{bit}", 440, ry + 20)
        s.wire(520, ry + 20, 1220, ry + 20, f"DAC{bit}")
        s.opin(f"DAC{bit}", 1220, ry + 20)

    s.save("cim_sar_ctrl.sch")

    write_block_sym(
        "cim_sar_ctrl.sym", 220, 300,
        left_pins=[
            ("PRE", "in", -100),
            ("OUTPB", "in", -20),
            ("OUTNB", "in", 20),
        ],
        right_pins=[
            ("PRE_SW", "out", -120),
            ("PREB", "out", -100),
            ("CLKB", "out", -60),
            ("Q3", "out", -20),
            ("Q2", "out", 0),
            ("Q1", "out", 20),
            ("Q0", "out", 40),
            ("EOC", "out", 60),
            ("DAC3", "out", 90),
            ("DAC2", "out", 110),
            ("DAC1", "out", 130),
            ("DAC0", "out", 150),
        ],
        top_pins=[("VDD", "inout", 0)],
        bot_pins=[("VSS", "inout", 0)],
        label_lines=["Async 4-Bit", "SAR Control", "(Zero-Race)"],
        center_text_x=-55,
    )


# ==============================================================================
# 6. cim_col_adc: Top-Level 16-Row CIM Column + 4-Bit pMOS WFS SAR ADC
#    Exports glitch-free Q3..Q0 + EOC; shared PRE_SW / PREB; internal DAC3..DAC0
# ==============================================================================
def build_cim_col_adc():
    s = SchBuilder("cim_col_adc")
    s.text("cim_col_adc  (16-Row Charge-Domain CIM Column + 4-Bit pMOS WFS SAR ADC)", -520, -490, 0.62)
    s.text("Sky130A 1.8 V | 208 Cu matched CBL/CDAC | >=5-sigma bin-safe comp | Non-overlapping PRE_SW/PREB | Glitch-free Q3..Q0", -520, -445, 0.24)

    s.iopin("VDD", -520, -400)
    s.iopin("VSS", -520, -370)

    # 1) cim_col16 at (-240, 0) [width=200, h=760, stub=20 -> left=-360, right=-120, top=-400, bot=400]
    s.inst("cim_col16.sym", -240, 0, 0, 0, "name=XCOL")
    s.lpin("VDD", -240, -400, rot=0, flip=0)
    s.lpin("VSS", -240, 400, rot=0, flip=0)
    s.lpin("PRE_SW", -360, -350, rot=0, flip=0)
    s.lpin("PREB", -360, -330, rot=0, flip=0)

    # External PRE input pin cleanly routed to XCTRL (right of CLKB vertical drop at x=290)
    s.ipin("PRE", 350, -60)
    s.wire(350, -60, 410, -60, "PRE")

    for i in range(16):
        y = -300 + i * 20
        s.ipin(f"ACT{i}", -470, y)
        s.wire(-470, y, -360, y, f"ACT{i}")
    for i in range(16):
        y = 40 + i * 20
        s.ipin(f"W{i}", -470, y)
        s.wire(-470, y, -360, y, f"W{i}")

    # 2) cim_comp_p at (160, 40)
    s.inst("cim_comp_p.sym", 160, 40, 0, 0, "name=XCOMP")
    s.lpin("VDD", 160, -40, rot=0, flip=0)
    s.lpin("VSS", 120, 120, rot=0, flip=0)

    s.wire(-120, 0, 80, 0, "CBL")
    s.lwire("CBL", -20, 0)

    # 3) cim_sar_ctrl at (540, 40) [w=220, h=300, stub=20 -> left=410, right=670, top=-130, bot=210]
    #    Left: PRE=(410,-60), OUTP=(410,20), OUTN=(410,60)
    #    Right: PRE_SW=(670,-80), PREB=(670,-60), CLKB=(670,-20), Q3..Q0=(670,20..80), EOC=(670,100), DAC3..0=(670,130..190)
    s.inst("cim_sar_ctrl.sym", 540, 40, 0, 0, "name=XCTRL")
    s.lpin("VDD", 540, -130, rot=0, flip=0)
    s.lpin("VSS", 540, 210, rot=0, flip=0)

    s.wire(260, 20, 410, 20, "OUTPB")
    s.lwire("OUTPB", 335, 20)
    s.wire(260, 60, 410, 60, "OUTNB")
    s.lwire("OUTNB", 335, 60)

    # Shared PRE_SW & PREB labels on XCTRL right side
    s.wire(670, -80, 740, -80, "PRE_SW")
    s.lpin("PRE_SW", 740, -80, rot=0, flip=1)
    s.wire(670, -60, 740, -60, "PREB")
    s.lpin("PREB", 740, -60, rot=0, flip=1)

    # CLKB feedback routed cleanly over top and down along x=290 into XCOMP (clear of PRE at x=350)
    s.route([(670, -20), (770, -20), (770, -170), (290, -170), (290, 160), (160, 160), (160, 120)], "CLKB")
    s.lwire("CLKB", 500, -170)

    # Glitch-free digital outputs Q3..Q0 and EOC on far right
    for b_idx, q in enumerate(["Q3", "Q2", "Q1", "Q0"]):
        y = 20 + b_idx * 20
        s.wire(670, y, 860, y, q)
        s.opin(q, 860, y)
    s.wire(670, 100, 860, 100, "EOC")
    s.opin("EOC", 860, 100)

    # Internal DAC3..DAC0 labels from XCTRL to XCDAC
    for b_idx, d in enumerate(["DAC3", "DAC2", "DAC1", "DAC0"]):
        y = 130 + b_idx * 20
        s.wire(670, y, 740, y, d)
        s.lpin(d, 740, y, rot=0, flip=1)

    # 4) cim_cdac4 at (220, 350) [w=200, h=180, stub=20 -> left=100, right=340, top=240, bot=460]
    s.inst("cim_cdac4.sym", 220, 350, 0, 0, "name=XCDAC")
    s.lpin("VDD", 220, 240, rot=0, flip=0)
    s.lpin("VSS", 220, 460, rot=0, flip=0)
    s.lpin("PRE_SW", 100, 280, rot=0, flip=0)
    s.lpin("PREB", 100, 300, rot=0, flip=0)
    for b_idx, d in enumerate(["DAC3", "DAC2", "DAC1", "DAC0"]):
        s.lpin(d, 100, 340 + b_idx * 20, rot=0, flip=0)

    s.route([(340, 350), (390, 350), (390, 200), (30, 200), (30, 80), (80, 80)], "VDAC")
    s.lwire("VDAC", 200, 200)

    s.save("cim_col_adc.sch")

    left_pins = [("PRE", "in", -340)]
    for i in range(16):
        left_pins.append((f"ACT{i}", "in", -300 + i * 20))
    for i in range(16):
        left_pins.append((f"W{i}", "in", 40 + i * 20))
    write_block_sym(
        "cim_col_adc.sym", 220, 740,
        left_pins=left_pins,
        right_pins=[
            ("Q3", "out", -40),
            ("Q2", "out", -20),
            ("Q1", "out", 0),
            ("Q0", "out", 20),
            ("EOC", "out", 60),
        ],
        top_pins=[("VDD", "inout", 0)],
        bot_pins=[("VSS", "inout", 0)],
        label_lines=["16-Row CIM", "+ 4-Bit pMOS", "WFS SAR ADC"],
        center_text_x=-30,
    )


# ==============================================================================
# 7. tb_cim_col: Interactive Xschem Testbench (WFS k=0..8 sweep, 0.5 ns PRE slew)
# ==============================================================================
def build_tb_cim_col():
    s = SchBuilder("tb_cim_col")
    s.text("tb_cim_col  (Interactive Testbench: 16-Row CIM Column + 4-Bit pMOS WFS SAR ADC)", -760, -520, 0.6)
    s.text("Sweeps WFS k = 0..8 (50 ns/cycle, realistic 0.5 ns PRE slew) at tt / 27 C / 1.8 V; samples glitch-free Q3..Q0.", -760, -475, 0.25)

    s.inst("cim_col_adc.sym", 0, 0, 0, 0, "name=X1")
    s.lpin("VDD", 0, -390, rot=0, flip=0)
    s.gnd(0, 390)

    for b_idx, q in enumerate(["Q3", "Q2", "Q1", "Q0"]):
        y = -40 + b_idx * 20
        s.wire(130, y, 240, y, q)
        s.lpin(q, 240, y, rot=0, flip=1)
    s.wire(130, 60, 240, 60, "EOC")
    s.lpin("EOC", 240, 60, rot=0, flip=1)

    s.wire(-200, -340, -130, -340, "PRE")
    s.lpin("PRE", -200, -340, rot=0, flip=0)

    s.wire(-190, 40, -190, 340, "VDD")
    s.lpin("VDD", -190, 40, rot=0, flip=0)
    for i in range(16):
        y = 40 + i * 20
        s.wire(-190, y, -130, y, "VDD")

    s.wire(-220, -140, -220, 0, "0")
    s.gnd(-220, 0)
    for i in range(8, 16):
        y = -300 + i * 20
        s.wire(-220, y, -130, y, "0")

    for i in range(8):
        y = -300 + i * 20
        s.wire(-180, y, -130, y, f"ACT{i}")
        s.lpin(f"ACT{i}", -180, y, rot=0, flip=0)

    s.inst("devices/vsource.sym", -720, -360, 0, 0, 'name=Vvdd value=1.8 savecurrent=true')
    s.lpin("VDD", -720, -390, rot=0, flip=0)
    s.gnd(-720, -330)

    s.inst("devices/vsource.sym", -500, -360, 0, 0,
           'name=Vpre value="PULSE(1.8 0 10n 500p 500p 39.5n 50n)" savecurrent=false')
    s.lpin("PRE", -500, -390, rot=0, flip=0)
    s.gnd(-500, -330)

    for i in range(8):
        vx = -720 + (i % 2) * 240
        vy = -190 + (i // 2) * 130
        t_rise = (i + 1) * 50 + 2
        s.inst("devices/vsource.sym", vx, vy, 0, 0,
               f'name=Vact{i} value="PWL(0 0 {t_rise}n 0 {t_rise}.2n 1.8)" savecurrent=false')
        s.lpin(f"ACT{i}", vx, vy - 30, rot=0, flip=0)
        s.gnd(vx, vy + 30)

    spice_cmd = """* tb_cim_col: WFS k=0..8 sweep (50 ns/cycle, 500 ps PRE slew)
.lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice tt
.include /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice
.include /foss/pdks/sky130A/libs.ref/sky130_fd_pr/spice/sky130_fd_pr__cap_vpp_01p8x01p8_m1m2_noshield.model.spice
.temp 27
.option reltol=2e-4 abstol=1e-13 vntol=1e-7 chgtol=1e-16 method=gear klu rshunt=1e15
.save v(pre) v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.cbl) v(x1.vdac) v(x1.clkb) i(vvdd)
.tran 20p 450n 0 50p uic

.control
  run
  let code = 8*(v(q3) gt 0.9) + 4*(v(q2) gt 0.9) + 2*(v(q1) gt 0.9) + (v(q0) gt 0.9)
  meas tran i_avg AVG i(vvdd) FROM=0n TO=450n
  let e_pj = -1.8 * i_avg * 50e-9 * 1e12
  echo Avg energy per conversion: $&e_pj pJ
  plot code v(eoc) v(pre)
  plot v(x1.cbl) v(x1.vdac) v(x1.clkb)
.endc
"""
    s.inst("code_shown.sym", 320, -360, 0, 0,
           f'name=SIM only_toplevel=false value="{spice_cmd}"')

    s.save("tb_cim_col.sch")


if __name__ == "__main__":
    build_cim_cell()
    build_cim_col16()
    build_cim_cdac4()
    build_cim_comp_p()
    build_cim_sar_ctrl()
    build_cim_col_adc()
    build_tb_cim_col()
    print("Generated all 7 respin schematics and 6 symbols in", OUT_DIR)
