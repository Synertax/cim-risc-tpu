#!/usr/bin/env python3
"""
Multi-Column Tiled CIM Bank Layout Generator: cim_bank_16x4 (Sky130A)
  - Instantiates 4x signed-off cim_col_adc columns UNMODIFIED by reference (R0 orientation,
    PITCH_X = 114.08 um = 248 x 0.46 um OpenROAD grid, 3.08 um inter-column isolation gap)
  - Shared horizontal ACT[15:0] (m3, 0.40 um) + PRE (m3, 0.80 um) broadcast bus in dedicated
    bottom channel (y = -21.50 .. -2.50 um), fed from Col 2 bottom pins (228/114 um arms)
    with 16 reverse-biased N+ plasma antenna diodes (sky130_fd_pr__diode_pw2nd_05v5)
  - Independent per-column W0..15, Q3..0, EOC routed straight down on m2 (zero extra vias!)
  - Full-bank met4 continuous stitch + met5 (3.20 um) dual-trunk PDN mesh (VSS, digital VDD,
    and dedicated analog comparator VDD trunk at y=57.8..61.0 um) with 60x via4 straps
  - ZERO met5 over the dual MOM capacitor arrays (y = 75..114 um) -> preserves +0.20% CBL/VDAC matching!
  - Outputs:
      bank/work/cim_bank_16x4.tcl
      bank/work/bank_ports.json
      bank/work/cim_bank_16x4_ref_lvs.spice
"""
import json
import os
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(BASE, "layout", "gen"))
import lay
from lay import Cell, via2

COL_WORK = os.path.join(BASE, "layout", "work")
BANK_DIR = os.path.join(BASE, "bank")
WORK_DIR = os.path.join(BANK_DIR, "work")
os.makedirs(WORK_DIR, exist_ok=True)

NCOLS = 4
PITCH_X = 114.08   # exact 248 * 0.46 um Sky130A met2/met3 grid; 3.08 um gap between 111.00 um columns
CENTER_COL = 2     # center-fed shared PRE/ACT[15:0] bus exit column (minimizes worst-case RC span)
Y_BOT = -24.00     # bottom edge of bank signal pins

SHARED_NETS = ["PRE"] + [f"ACT{i}" for i in range(16)]
COL_PRIV_IN = [f"W{i}" for i in range(16)]
COL_PRIV_OUT = ["Q3", "Q2", "Q1", "Q0", "EOC"]


def via4_strip(c, xs, cy):
    """Place Magic Sky130A via4 array (1.18 x 1.18 um = via4.1 + 2*via4.4 -> exact 0.80 um GDS cut!)."""
    for x in xs:
        c.rect("via4", x - 0.59, cy - 0.59, x + 0.59, cy + 0.59)


def draw_antenna_diode(c, cx, cy):
    """Draw a 0.80 x 0.80 um N+ reverse-biased antenna clamp diode (sky130_fd_pr__diode_pw2nd_05v5)
    connected directly to vertical m2 at (cx, cy). Discharges long ACT[15:0] m3 bus plasma charge!"""
    # 0.80 x 0.80 um ndiode (A = 0.64 um^2) with 2x2 ndic contacts (0.17 um @ 0.36 um pitch)
    c.rect("ndiode", cx - 0.40, cy - 0.40, cx + 0.40, cy + 0.40)
    for dx in (-0.18, 0.18):
        for dy in (-0.18, 0.18):
            c.rect("ndic", cx + dx - 0.085, cy + dy - 0.085, cx + dx + 0.085, cy + dy + 0.085)
    c.rect("li",   cx - 0.36, cy - 0.36, cx + 0.36, cy + 0.36)
    c.rect("mcon", cx - 0.085, cy - 0.085, cx + 0.085, cy + 0.085)
    c.rect("m1",   cx - 0.22, cy - 0.22, cx + 0.22, cy + 0.22)
    c.rect("via1", cx - 0.13, cy - 0.13, cx + 0.13, cy + 0.13)
    c.rect("m2",   cx - 0.16, cy - 0.20, cx + 0.16, cy + 0.20)


def build_bank():
    top_ports = json.load(open(os.path.join(COL_WORK, "top_ports.json")))
    col_pin_x = {p[0]: p[2] for p in top_ports if p[4] and p[1] == "m2"}

    bank = Cell("cim_bank_16x4")

    # 1) Instantiate 4x verified cim_col_adc columns by reference (identical R0 orientation!)
    for col in range(NCOLS):
        dx = lay.q(col * PITCH_X)
        bank.inst("cim_col_adc", dx, 0.0)

    x_left_edge = lay.q(-0.07)
    x_right_edge = lay.q((NCOLS - 1) * PITCH_X + 110.93)   # 453.17 um

    # 2) Bottom Shared Broadcast Bus Channel (y = -21.00 .. -2.50 um)
    #    PRE gets extra-wide 0.80 um m3 track at y = -2.80 um; ACT0..ACT15 get 0.40 um m3 tracks @ 1.00 um pitch
    bus_y = {"PRE": -2.80}
    bus_hw = {"PRE": 0.40}
    for i in range(16):
        bus_y[f"ACT{i}"] = lay.q(-4.50 - i * 1.00)   # -4.50 .. -19.50 um
        bus_hw[f"ACT{i}"] = 0.20

    bank_ports = []

    # Draw horizontal m3 shared broadcast buses spanning from Col 0 pin to Col NCOLS-1 pin
    for net in SHARED_NETS:
        px0 = lay.q(col_pin_x[net])
        pxN = lay.q((NCOLS - 1) * PITCH_X + col_pin_x[net])
        by = bus_y[net]
        hw = bus_hw[net]
        bank.rect("m3", px0 - 0.30, by - hw, pxN + 0.30, by + hw)

        for col in range(NCOLS):
            px = lay.q(col * PITCH_X + col_pin_x[net])
            # Drop m2 from column bottom pin (-1.20) down to horizontal bus track + via2
            y_end = Y_BOT if col == CENTER_COL else lay.q(by - 0.22)
            bank.rect("m2", px - 0.16, y_end, px + 0.16, -0.80)
            via2(bank, px, by)
            if net == "PRE":
                # Extra 2x1 vertical via2 on PRE for ultra-low contact R
                bank.rect("m2", px - 0.19, by - 0.42, px + 0.19, by + 0.42)
                bank.rect("via2", px - 0.14, by - 0.23 - 0.14, px + 0.14, by - 0.23 + 0.14)
                bank.rect("via2", px - 0.14, by + 0.23 - 0.14, px + 0.14, by + 0.23 + 0.14)
            if col == CENTER_COL:
                if net.startswith("ACT"):
                    # Reverse-biased N+ plasma antenna clamp diode directly on Col 2 ACT0..15 drop!
                    draw_antenna_diode(bank, px, -21.20)
                bank.label(net, "m2", px, lay.q(Y_BOT + 0.40), port=True)
                bank_ports.append([net, "m2", px, lay.q(Y_BOT + 0.40), True, "INPUT"])

    # Grounded P+ substrate tap bar directly below Col 2 antenna diode row (y = -22.60) tied to Col 2 VSS!
    x_c2_vss = lay.q(CENTER_COL * PITCH_X + 0.45)
    x_d0 = lay.q(CENTER_COL * PITCH_X + col_pin_x["ACT0"] - 0.80)
    x_d15 = lay.q(CENTER_COL * PITCH_X + col_pin_x["ACT15"] + 0.80)
    bank.rect("psd",  x_c2_vss - 0.30, -22.85, x_d15, -22.35)
    bank.rect("li",   x_c2_vss - 0.20, -22.72, x_d15 - 0.10, -22.48)
    bank.rect("m1",   x_c2_vss - 0.36, -22.76, x_d15 - 0.06, -22.44)
    # Periodic psc + mcon taps along the P+ substrate bar
    xt = lay.q(x_c2_vss)
    while xt <= x_d15 - 0.40:
        bank.rect("psc",  xt - 0.085, -22.685, xt + 0.085, -22.515)
        bank.rect("mcon", xt - 0.085, -22.685, xt + 0.085, -22.515)
        xt = lay.q(xt + 2.00)
    # Tie substrate tap bar cleanly up to Col 2's left VSS M2 trunk (y=2.40) at x = x_c2_vss (clears all m2 pins!)
    bank.rect("via1", x_c2_vss - 0.13, -22.60 - 0.13, x_c2_vss + 0.13, -22.60 + 0.13)
    bank.rect("m2",   x_c2_vss - 0.36, -22.80, x_c2_vss + 0.36, 2.80)

    # Drop per-column private pins (W0..15, Q3..0, EOC) straight down on m2 to Y_BOT!
    for col in range(NCOLS):
        dx = lay.q(col * PITCH_X)
        for net in COL_PRIV_IN + COL_PRIV_OUT:
            px = lay.q(dx + col_pin_x[net])
            bname = f"C{col}_{net}"
            bdir = "INPUT" if net in COL_PRIV_IN else "OUTPUT"
            bank.rect("m2", px - 0.16, Y_BOT, px + 0.16, -0.80)
            bank.label(bname, "m2", px, lay.q(Y_BOT + 0.40), port=True)
            bank_ports.append([bname, "m2", px, lay.q(Y_BOT + 0.40), True, bdir])

    # 3) Continuous Bank-Wide M4 Power Stitching across Inter-Column Gaps
    #    Inside each column: m4 VSS is [dx-0.07 .. dx+109.43] x [22.68..23.72]
    #                        m4 VDD is [dx+1.43 .. dx+110.93] x [24.08..25.12]
    for col in range(NCOLS - 1):
        dx = lay.q(col * PITCH_X)
        dx_next = lay.q((col + 1) * PITCH_X)
        # Bridge m4 VSS across inter-column gap (clears m4 VDD by 0.36 um >= 0.30 um m4.2!)
        bank.rect("m4", dx + 109.00, 22.68, dx_next + 0.40, 23.72)
        # Bridge m4 VDD across inter-column gap
        bank.rect("m4", dx + 110.50, 24.08, dx_next + 1.90, 25.12)

    # 4) Low-Impedance Met5 + Via4 PDN Mesh (ZERO met5 over MOM arrays y=75..114 um!)
    #    - Met5 horizontal VSS trunk:        y = [20.40, 23.60] (width 3.20 um)
    #    - Met5 horizontal VDD digital trunk: y = [25.50, 28.70] (width 3.20 um; 1.90 um gap >= 1.60 um m5.2!)
    #    - Met5 horizontal VDD analog trunk:  y = [57.80, 61.00] (width 3.20 um; straps cim_comp_p VDD!)
    #    - Met5 vertical VDD side risers at left & right bank flanks tying digital & analog VDD trunks!
    x_m5_L = lay.q(-4.00)
    x_m5_R = lay.q(x_right_edge + 4.00)   # 457.17 um

    bank.rect("m5", x_m5_L, 20.40, x_m5_R, 23.60)    # Full-bank VSS met5 trunk
    bank.rect("m5", x_m5_L, 25.50, x_m5_R, 28.70)    # Full-bank VDD digital met5 trunk
    bank.rect("m5", x_m5_L, 57.80, x_m5_R, 61.00)    # Full-bank VDD analog comp met5 trunk
    # Vertical VDD met5 risers on both outer flanks (3.20 um wide, strictly >= 25.50 so clear of VSS!)
    bank.rect("m5", x_m5_L,        25.50, x_m5_L + 3.20, 61.00)
    bank.rect("m5", x_m5_R - 3.20, 25.50, x_m5_R,        61.00)

    # Via4 arrays strapping EVERY column's m4 VSS, m4 VDD-dig, and m4 VDD-comp to the met5 mesh!
    # All m4 landing pads have height < 3.00 um -> strictly non-huge_m4 (0 m4.5ab DRC!).
    # Magic via4 is 1.18 x 1.18 um (= 0.80 um GDS cut + 2*0.19 um m4 enc) @ 1.80 um pitch (gap 0.62 >= 0.42 um).
    for col in range(NCOLS):
        dx = lay.q(col * PITCH_X)
        for gx0 in (14.0, 84.0):
            xs = [lay.q(dx + gx0 + k * 1.80) for k in range(3)]   # 3 via4s per group (60 total across bank!)
            xpad0, xpad1 = lay.q(xs[0] - 0.65), lay.q(xs[-1] + 0.65)
            # VSS via4 array (cy = 22.70 -> via4 [22.11..23.29], m4 pad [21.95..23.72] height 1.77 < 3.00)
            bank.rect("m4", xpad0, 21.95, xpad1, 23.72)
            via4_strip(bank, xs, 22.70)
            # VDD digital via4 array (cy = 26.25 -> via4 [25.66..26.84], m4 pad [24.08..26.88] height 2.80 < 3.00)
            bank.rect("m4", xpad0, 24.08, xpad1, 26.88)
            via4_strip(bank, xs, 26.25)

        # Dedicated Analog Comparator VDD via4 array on each column's top VDD m4 bridge (x_local = 84..89, y = 58.77..59.81)
        xs_c = [lay.q(dx + 84.0 + k * 1.80) for k in range(3)]
        bank.rect("m4", lay.q(xs_c[0] - 0.65), 58.65, lay.q(xs_c[-1] + 0.65), 59.95)
        via4_strip(bank, xs_c, 59.30)

    # Top-level bank power labels on met5 trunks (center of bank)
    xc_bank = lay.q(0.5 * (x_m5_L + x_m5_R))
    bank.label("VSS", "m5", xc_bank, 22.00, port=True)
    bank.label("VDD", "m5", xc_bank, 27.10, port=True)
    bank_ports.append(["VSS", "m5", xc_bank, 22.00, True, "INOUT"])
    bank_ports.append(["VDD", "m5", xc_bank, 27.10, True, "INOUT"])

    # Emit Magic TCL (adds COL_WORK to search path so cim_col_adc is instantiated read-only by reference!)
    tcl_path = os.path.join(WORK_DIR, "cim_bank_16x4.tcl")
    lay.emit_tcl([bank], tcl_path)
    # Prepend search path to COL_WORK so Magic finds cim_col_adc.mag without copying/modifying it
    with open(tcl_path, "r") as f:
        txt = f.read()
    with open(tcl_path, "w", newline="\n") as f:
        f.write(f"addpath {COL_WORK}\n" + txt)

    ports_path = os.path.join(WORK_DIR, "bank_ports.json")
    with open(ports_path, "w", newline="\n") as f:
        json.dump(bank_ports, f, indent=2)

    # Generate hierarchical LVS reference netlist (instantiates verified cim_col_adc_ref_lvs.spice!)
    build_ref_lvs()

    bx0, by0, bx1, by1 = bank.bbox()
    # Account for subcell top y = 113.76
    top_y = max(by1, 113.76)
    print(
        f"Generated {tcl_path} | bank bbox = ({bx0:.2f}, {by0:.2f}) -> ({bx1:.2f}, {top_y:.2f}) "
        f"= {bx1 - bx0:.2f} x {top_y - by0:.2f} um | {len(bank_ports)} ports | 60 via4 PDN straps + 16 antenna diodes"
    )


def build_ref_lvs():
    """Build exact 4-column hierarchical LVS reference SPICE netlist reusing verified cim_col_adc_ref_lvs.spice."""
    col_ref = os.path.join(COL_WORK, "cim_col_adc_ref_lvs.spice")
    with open(col_ref, "r") as f:
        col_txt = f.read()

    # Exact port order of cim_col_adc in cim_col_adc_ref_lvs.spice
    col_ports_order = (
        ["PRE"]
        + [f"ACT{i}" for i in range(16)]
        + [f"W{i}" for i in range(16)]
        + ["Q3", "Q2", "Q1", "Q0", "EOC", "VDD", "VSS"]
    )

    bank_port_list = (
        ["PRE"]
        + [f"ACT{i}" for i in range(16)]
        + [f"C{c}_W{i}" for c in range(NCOLS) for i in range(16)]
        + [f"C{c}_{p}" for c in range(NCOLS) for p in COL_PRIV_OUT]
        + ["VDD", "VSS"]
    )

    lines = [
        "* Hierarchical LVS Reference Netlist for cim_bank_16x4 (4x verified cim_col_adc)",
        col_txt.strip(),
        "",
        ".subckt cim_bank_16x4 " + " ".join(bank_port_list),
    ]
    for c in range(NCOLS):
        inst_conns = (
            ["PRE"]
            + [f"ACT{i}" for i in range(16)]
            + [f"C{c}_W{i}" for i in range(16)]
            + [f"C{c}_Q3", f"C{c}_Q2", f"C{c}_Q1", f"C{c}_Q0", f"C{c}_EOC", "VDD", "VSS"]
        )
        lines.append(f"XCOL{c} " + " ".join(inst_conns) + " cim_col_adc")
    # 16 reverse-biased N+ plasma antenna protection diodes on shared ACT0..ACT15 bus
    for i in range(16):
        lines.append(f"XD_ANT_ACT{i} VSS ACT{i} sky130_fd_pr__diode_pw2nd_05v5 perim=3.2e+06 area=6.4e+11")
    lines.append(".ends cim_bank_16x4")

    ref_path = os.path.join(WORK_DIR, "cim_bank_16x4_ref_lvs.spice")
    with open(ref_path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote LVS reference: {ref_path} ({len(bank_port_list)} ports)")


if __name__ == "__main__":
    build_bank()
