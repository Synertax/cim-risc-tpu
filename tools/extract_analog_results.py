#!/usr/bin/env python3
"""Pull the analog SPICE measurements out of the ngspice logs into CSV files.

Usage:
    python3 tools/extract_analog_results.py <cim_array_dir> <out_dir>

<cim_array_dir> is the analog design folder. Both layouts are accepted:
  this repo's   analog/sim/{corners,pex,bank,pex_mc}/
  the original  cim_array/sim/{,pex,pex_mc}/ + cim_array/bank/sim/
It writes, into <out_dir>:
    column_transfer.csv  one row per (corner, view, k): CBL voltage, DAC level,
                         decoded 4-bit code, EOC time (schematic + post-layout)
    bank_conversions.csv one row per bank conversion (2-cycle, 4 columns)
    comparator_mc.csv    every Monte-Carlo comparator offset trial (mV)
    column_mc.csv        every post-layout column Monte-Carlo conversion
"""
import csv
import glob
import os
import re
import sys

NUM = r"([-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)"


def meas(txt, name):
    m = re.search(rf"^{re.escape(name)}\s*=\s*{NUM}", txt, re.M)
    return float(m.group(1)) if m else None


def vdd_of(tag):
    return {"1v80": 1.80, "1v60": 1.60, "1v95": 1.95}[re.search(r"1v\d\d", tag).group(0)]


def code_of(bits, vdd):
    if any(b is None for b in bits):
        return None
    return sum((1 << (3 - i)) for i, b in enumerate(bits) if b > vdd / 2)


def g(base, *pats):
    out = []
    for p in pats:
        out += glob.glob(os.path.join(base, *p.split("/")))
    return sorted(set(out))


def column_transfer(base, rows):
    logs = [("schematic", p) for p in g(base, "sim/sim_*.log", "sim/corners/sim_*.log")]
    logs += [("post-layout C-PEX", p) for p in glob.glob(os.path.join(base, "sim", "pex", "cpex_*.log"))]
    logs += [("post-layout RC-PEX", p) for p in glob.glob(os.path.join(base, "sim", "pex", "rcpex_*.log"))]
    for view, path in sorted(logs):
        tag = os.path.basename(path).split("_", 1)[1].rsplit(".", 1)[0]
        vdd = vdd_of(tag)
        txt = open(path, errors="replace").read()
        for k in range(16):
            cbl = meas(txt, f"cbl_{k}")
            if cbl is None:
                continue
            bits = [meas(txt, f"q{b}_{k}") for b in (3, 2, 1, 0)]
            teoc = meas(txt, f"teoc_{k}")
            rows.append(dict(view=view, corner=tag, vdd=vdd, k=k, v_cbl=cbl,
                             v_dac=meas(txt, f"vdac_{k}"), code=code_of(bits, vdd),
                             eoc=teoc is not None))


PATTERNS = {"max_recov": ([8, 8, 8, 8], [0, 0, 0, 0]),
            "hetero_recov": ([0, 3, 5, 8], [8, 8, 0, 8])}


def bank(base, rows):
    for path in g(base, "bank/sim/tb_bank2_*.log", "sim/bank/tb_bank2_*.log"):
        name = os.path.basename(path)[len("tb_bank2_"):-4]
        pat = next(p for p in PATTERNS if name.endswith(p))
        corner = name[: -len(pat) - 1]
        vdd = vdd_of(corner)
        txt = open(path, errors="replace").read()
        energy = re.search(r"BANK_ENERGY_C2_PJ\s*=\s*" + NUM, txt)
        for cyc in (1, 2):
            for col in range(4):
                exp = PATTERNS[pat][cyc - 1][col]
                bits = [meas(txt, f"vq{b}_c{cyc}_{col}") for b in (3, 2, 1, 0)]
                teoc = meas(txt, f"teoc_c{cyc}_{col}")
                rows.append(dict(corner=corner, pattern=pat, cycle=cyc, column=col,
                                 expected=exp, measured=code_of(bits, vdd),
                                 t_eoc_ns=None if teoc is None else round(teoc * 1e9, 3),
                                 vdd_min=meas(txt, f"vmin_vdd_c{cyc}_{col}"),
                                 vss_max=meas(txt, f"vmax_vss_c{cyc}_{col}"),
                                 energy_cycle2_pj=float(energy.group(1)) if energy else None))


def comp_mc(base, rows):
    for path in sorted(glob.glob(os.path.join(base, "sim", "pex_mc", "mc_*", "comp_mc.log"))):
        tag = os.path.basename(os.path.dirname(path)).rsplit("_s", 1)[0]
        for m in re.finditer(r"VOS_TRIAL\s+(\d+)\s*=\s*" + NUM, open(path, errors="replace").read()):
            rows.append(dict(set=tag, file=os.path.basename(os.path.dirname(path)),
                             trial=int(m.group(1)), vos_mv=float(m.group(2))))


def col_mc(base, rows):
    for path in sorted(glob.glob(os.path.join(base, "sim", "pex_mc", "col_*", "col_mc.log"))):
        d = os.path.basename(os.path.dirname(path))
        tag = d.rsplit("_s", 1)[0]
        vdd = 1.95 if "_ff_" in tag else 1.60
        for m in re.finditer(r"COL_MC\s+(\d+)\s+(\d+)\s+" + r"\s+".join([NUM] * 5), open(path, errors="replace").read()):
            bits = [float(m.group(i)) for i in range(4, 8)]
            rows.append(dict(set=tag, seed=d.rsplit("_s", 1)[1], trial=int(m.group(1)),
                             expected=int(m.group(2)), measured=code_of(bits, vdd)))


def dump(rows, path):
    if not rows:
        print("  (no rows) " + path)
        return
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"  {len(rows):5d} rows -> {path}")


def main():
    base, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    for fn, name in ((column_transfer, "column_transfer"), (bank, "bank_conversions"),
                     (comp_mc, "comparator_mc"), (col_mc, "column_mc")):
        rows = []
        fn(base, rows)
        dump(rows, os.path.join(out, name + ".csv"))


if __name__ == "__main__":
    main()
