#!/usr/bin/env python3
"""
Block 3 Generator: cim_dig (OpenROAD sky130_fd_sc_hd digital macro — Committee-Converged P0 Respin).
  - Extracts all 58 stdcells from cim_sar_ctrl + cim_col16 + cim_cdac4
  - FIRM symmetric placement of XINV_OP / XOR_VAL / XINV_ON directly beneath cim_comp_p OUTPB/OUTNB pins
  - Compact clustering of the entire interleaved parallel-resettable async clock loop directly beneath cim_comp_p
  - TRUE COUNTER-FLOW shift register: XINV_VAL -> XFF_EOC -> XFF_S0 -> XFF_S1 -> XFF_S2 -> XFF_S3 (left-to-right),
    so VALIDB propagates opposite to data flow (S3 -> S2 -> S1 -> S0 -> EOC) AND cuts VALIDB cap in half!
"""
import json
import os
import re
import sys

PDK = "/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd"
REF_LVS = "/foss/designs/Analog/cim_array/netlist/lvs/cim_col_adc.spice"


def parse_subckts(path):
    txt = re.sub(r"\n\+", " ", open(path).read())
    out = {}
    cur = None
    for line in txt.splitlines():
        s = line.strip()
        if not s or s.startswith("*"):
            continue
        toks = s.split()
        low = toks[0].lower()
        if low == ".subckt":
            cur = toks[1]
            out[cur] = (toks[2:], [])
        elif low == ".ends":
            cur = None
        elif cur and not low.startswith("."):
            out[cur][1].append(toks)
    return out


def build_dig(pins_json_path):
    S = parse_subckts(REF_LVS)
    lib = parse_subckts(os.path.join(PDK, "spice", "sky130_fd_sc_hd.spice"))

    insts = []

    def add_stdcell(prefix, inst_tok, port_map):
        cell = inst_tok[-1]
        pins = lib[cell][0]
        conn = {}
        for p, n in zip(pins, inst_tok[1:-1]):
            if p in ("VGND", "VNB", "VPB", "VPWR"):
                continue
            rn = port_map.get(n, f"{prefix}_{n}")
            if rn == "VSS":
                rn = "VSS_TIE"
            conn[p] = rn
        insts.append((f"{prefix}_{inst_tok[0]}", cell, conn))

    # 1) cim_sar_ctrl (XCTRL)
    ctrl_map = {p: p for p in S["cim_sar_ctrl"][0]}
    for u in S["cim_sar_ctrl"][1]:
        if u[-1].startswith("sky130_fd_sc_hd__"):
            add_stdcell("XCTRL", u, ctrl_map)

    # 2) cim_col16 (XCOL): 16x and3_1
    for i in range(16):
        cell_map = {
            "ACT": f"ACT{i}", "W": f"W{i}", "PREB": "PREB",
            "CBL": "CBL", "VDD": "VDD", "VSS": "VSS", "DRV": f"CELL{i}_DRV",
        }
        for u in S["cim_cell"][1]:
            if u[-1].startswith("sky130_fd_sc_hd__"):
                add_stdcell(f"XCELL{i}", u, cell_map)

    # 3) cim_cdac4 (XCDAC): 8 drivers (B3 & B2 = nand2_2 + inv_8, B1 & B0 = nand2_1 + inv_4)
    cdac_map = {
        "PRE_SW": "PRE_SW", "PREB": "PREB",
        "B3": "DAC3", "B2": "DAC2", "B1": "DAC1", "B0": "DAC0",
        "VDAC": "VDAC", "VDD": "VDD", "VSS": "VSS",
        "DRV_B3": "DRV_B3", "DRV_B2": "DRV_B2", "DRV_B1": "DRV_B1", "DRV_B0": "DRV_B0",
    }
    for u in S["cim_cdac4"][1]:
        if u[-1].startswith("sky130_fd_sc_hd__"):
            add_stdcell("XCDAC", u, cdac_map)

    ins = (
        ["PRE", "OUTPB", "OUTNB", "VSS_TIE"]
        + [f"ACT{i}" for i in range(16)]
        + [f"W{i}" for i in range(16)]
    )
    outs = (
        ["PRE_SW", "PREB", "CLKB", "Q3", "Q2", "Q1", "Q0", "EOC"]
        + [f"CELL{i}_DRV" for i in range(16)]
        + ["DRV_B3", "DRV_B2", "DRV_B1", "DRV_B0"]
    )
    all_nets = sorted({n for _, _, conn in insts for n in conn.values()})
    port_set = set(ins + outs)
    wires = [n for n in all_nets if n not in port_set]

    v = [f"module cim_dig ({', '.join(ins + outs)});"]
    v += [f"  input {n};" for n in ins]
    v += [f"  output {n};" for n in outs]
    v += [f"  wire {n};" for n in wires]
    for name, cell, conn in insts:
        plist = ", ".join(f".{p}({n})" for p, n in conn.items())
        v.append(f"  {cell} {name} ({plist});")
    v.append("endmodule\n")

    out_dir = os.path.dirname(os.path.abspath(pins_json_path))
    v_path = os.path.join(out_dir, "cim_dig.v")
    with open(v_path, "w", newline="\n") as f:
        f.write("\n".join(v))
    print(f"Wrote {v_path}: {len(insts)} stdcells, {len(all_nets)} nets ({len(ins)} in, {len(outs)} out)")

    J = json.load(open(pins_json_path))
    W = J["W"]
    NR = J["NR"]
    MG = J.get("margin", 2.3)
    pins = J["pins"]
    H = (NR + 2) * 2.72
    tapd = os.environ.get("DIG_TAPD", "12")
    dens = os.environ.get("DIG_DENS", "0.65")

    o = [
        f"read_lef {PDK}/techlef/sky130_fd_sc_hd__nom.tlef",
        f"read_lef {PDK}/lef/sky130_fd_sc_hd.lef",
        f"read_verilog {v_path}",
        "link_design cim_dig",
        f"initialize_floorplan -die_area {{0 0 {W:g} {H:g}}} -core_area {{{MG:g} 2.72 {W - MG:g} {H - 2.72:g}}} -site unithd",
        "make_tracks",
    ]
    for pname, (layer, px, py) in pins.items():
        o.append(
            f"place_pin -pin_name {pname} -layer {layer} -location {{{px:g} {py:g}}} -pin_size {{0.3 0.8}} -force_to_die_boundary"
        )

    o.append(f"tapcell -distance {tapd} -tapcell_master sky130_fd_sc_hd__tapvpwrvgnd_1")

    if "OUTPB" in pins and "OUTNB" in pins:
        y_top  = 2720 * NR
        ori_top = "R0" if (NR - 1) % 2 == 0 else "MX"
        y_row2 = 2720 * (NR - 1)
        ori_row2 = "R0" if (NR - 2) % 2 == 0 else "MX"
        y_row3 = 2720 * (NR - 2)
        ori_row3 = "R0" if (NR - 3) % 2 == 0 else "MX"

        snap = lambda um: 2300 + 460 * round((um * 1000 - 2300) / 460)
        x_clkb = snap(pins["CLKB"][1])
        x_op   = snap(pins["OUTPB"][1])
        x_mid  = snap(0.5 * (pins["OUTPB"][1] + pins["OUTNB"][1]))
        x_on   = snap(pins["OUTNB"][1])

        o += [
            "set blk [ord::get_db_block]",
            "proc place_firm_safe {blk name x0 y ori} {",
            "  set blocks {}",
            "  foreach i [$blk getInsts] {",
            "    set st [$i getPlacementStatus]",
            "    if {($st eq \"FIRM\" || $st eq \"LOCKED\" || [string match TAP* [$i getName]]) && [$i getName] ne $name} {",
            "      set bb [$i getBBox]",
            "      if {[$bb yMin] == $y} { lappend blocks [list [$bb xMin] [$bb xMax]] }",
            "    }",
            "  }",
            "  set inst [$blk findInst $name]",
            "  set w [[$inst getMaster] getWidth]",
            "  set x $x0",
            "  set ok 0",
            "  while {!$ok} {",
            "    set ok 1",
            "    foreach t $blocks { if {$x < [lindex $t 1] && [expr {$x + $w}] > [lindex $t 0]} { set x [lindex $t 1]; set ok 0 } }",
            "  }",
            "  $inst setOrient $ori",
            "  $inst setLocation $x $y",
            "  $inst setPlacementStatus FIRM",
            '  puts "FIRM $name -> ($x, $y) w=$w"',
            "  return [expr {$x + $w}]",
            "}",
            # Row 5 (top): comparator receivers, CLKB driver & 1-stage XNOR_VALB directly beneath cim_comp_p pins!
            f"place_firm_safe $blk XCTRL_XNAND_CLKB {x_clkb - 2760} {y_top} {ori_top}",
            f"set tx [place_firm_safe $blk XCTRL_XINV_OP {x_op} {y_top} {ori_top}]",
            f"set tx [place_firm_safe $blk XCTRL_XNOR_VALB [expr {{max($tx, {x_mid})}}] {y_top} {ori_top}]",
            f"set tx [place_firm_safe $blk XCTRL_XINV_ON [expr {{max($tx, {x_on})}}] {y_top} {ori_top}]",
            f"set tx [place_firm_safe $blk XCTRL_XINV_VAL $tx {y_top} {ori_top}]",
            # Place B3/B2 final inv_12 drivers directly beneath DRV_B3/DRV_B2 top pins!
            f"set dx [place_firm_safe $blk XCDAC_XDRV_B3 [expr {{max($tx, {snap(pins['DRV_B3'][1] - 2.0)})}}] {y_top} {ori_top}]",
            f"place_firm_safe $blk XCDAC_XDRV_B2 [expr {{max($dx, {snap(pins['DRV_B2'][1] - 2.0)})}}] {y_top} {ori_top}",
            # Row 4: CENTERED TRUE COUNTER-FLOW shift register (38..92 um, safely inside core!)
            f"set sx {snap(pins['CLKB'][1] - 10.0)}",
            f"foreach n {{XCTRL_XFF_EOC XCTRL_XFF_S0 XCTRL_XFF_S1 XCTRL_XFF_S2 XCTRL_XFF_S3}} {{ set sx [place_firm_safe $blk $n $sx {y_row2} {ori_row2}] }}",
            # Row 3: Interleaved parallel-resettable delay chain (sd3 -> RST1 -> sd2) clustered right beneath CLKB/VALIDB,
            #        plus 1-stage O21AI B3/B2 pre-drivers directly beneath XFF_S3/S2 and XDRV_B3/B2!
            f"set lx {snap(pins['CLKB'][1] - 4.0)}",
            f"foreach n {{XCTRL_XAND_RUN XCTRL_XAND_DLY XCTRL_XDLY1 XCTRL_XAND_RST1 XCTRL_XDLY2}} {{ set lx [place_firm_safe $blk $n $lx {y_row3} {ori_row3}] }}",
            f"set bx [expr {{max($lx, {snap(pins['DRV_B3'][1] - 4.0)})}}]",
            f"foreach n {{XCTRL_XO21_DAC3 XCTRL_XO21_DAC2}} {{ set bx [place_firm_safe $blk $n $bx {y_row3} {ori_row3}] }}",
        ]

    o += [
        f"global_placement -density {dens}",
        "detailed_placement",
        "filler_placement {sky130_fd_sc_hd__fill_8 sky130_fd_sc_hd__fill_4 sky130_fd_sc_hd__fill_2 sky130_fd_sc_hd__fill_1}",
        "check_placement",
        "set_routing_layers -signal met1-met3",
        "global_route",
        "detailed_route",
        f"write_def {os.path.join(out_dir, 'cim_dig.def')}",
        "exit",
    ]
    tcl_path = os.path.join(out_dir, "or.tcl")
    with open(tcl_path, "w", newline="\n") as f:
        f.write("\n".join(o) + "\n")


if __name__ == "__main__":
    build_dig(sys.argv[1])
