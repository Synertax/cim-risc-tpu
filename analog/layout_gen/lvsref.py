#!/usr/bin/env python3
"""
Generate Netgen LVS reference netlist for cim_col_adc from Xschem LVS netlist:
  - Expands sky130_fd_pr__cap_vpp_01p8x01p8_m1m2_noshield m=N into N black-box cim_ucap(T, B) instances
  - Keeps MOS L, W, nf/m parameters cleanly
  - Includes exact used sky130_fd_sc_hd subcircuit definitions from Sky130A PDK
"""
import re
import sys

REF = "/foss/designs/Analog/cim_array/netlist/lvs/cim_col_adc.spice"
LIB = "/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice"


def build_lvs_ref(out_path):
    out = ["* Netgen LVS reference netlist for cim_col_adc"]
    used = set()
    custom_cap = False
    txt = re.sub(r"\n\+", " ", open(REF).read())
    for line in txt.splitlines():
        t = line.split()
        if not t or line.startswith("*"):
            continue
        if "cap_vpp" in line:
            m_tok = [x for x in t if x.startswith("m=")]
            m = int(float(m_tok[0][2:])) if m_tok else 1
            custom_cap = True
            # Xschem cap_vpp pins: c0 (bottom plate, t[1]), c1 (top plate, t[2]), b (t[3])
            # cim_ucap ports: T (top plate = t[2]), B (bottom plate = t[1])
            for i in range(m):
                out.append(f"{t[0]}_{i} {t[2]} {t[1]} cim_ucap")
            continue
        if "fet_01v8" in line:
            keep = t[:6] + [x for x in t[6:] if x.split("=")[0].lower() in ("l", "w", "m", "nf")]
            out.append(" ".join(keep))
            continue
        if t[-1].startswith("sky130_fd_sc_hd__"):
            used.add(t[-1])
        out.append(line)

    lib_txt = re.sub(r"\n\+", " ", open(LIB).read())
    for cell in sorted(used):
        m = re.search(rf"\.subckt {re.escape(cell)} .*?\.ends", lib_txt, re.S)
        assert m, f"Could not find {cell} in {LIB}"
        out.append(m.group(0))
    if custom_cap:
        out.append(".subckt cim_ucap T B\n.ends")

    with open(out_path, "w", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"Wrote {out_path} ({len(used)} stdcell defs, custom cim_ucap={custom_cap})")


if __name__ == "__main__":
    build_lvs_ref(sys.argv[1])
