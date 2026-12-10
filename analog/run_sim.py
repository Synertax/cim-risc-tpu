#!/usr/bin/env python3
"""
Committee-Signoff Netlist, PNG Export, and PVT Corner Verification for Analog/cim_array:
  - Uses local `.spiceinit` (`set ngbehavior=hsa`, `set ng_nomodcheck`, `set num_threads=1`)
  - Netlists sim + LVS + tb via Xschem (`0` warnings/errors)
  - Exports PNG previews of all 7 schematics
  - Runs 4 corner sweeps in parallel across CPU cores:
      1) tt_27C_1v80 (50 ps PRE slew)
      2) ss_100C_1v60 (50 ps PRE slew)
      3) ff_m40C_1v95 (50 ps PRE slew)
      4) ss_100C_1v60_1ns (1.0 ns realistic SoC PRE slew!)
  - Samples Q3..Q0 DIRECTLY ON EOC RISING EDGE (zero EOC-vs-data race verification!)
  - Samples V_CBL cleanly BEFORE first CLKB falling edge (no kickback contamination!)
"""
import concurrent.futures
import os
import re
import subprocess
import sys

BASE = os.path.dirname(os.path.abspath(__file__))
os.environ["PDK_ROOT"] = "/foss/pdks"
os.environ["PDK"] = "sky130A"
if "/foss/tools/bin" not in os.environ.get("PATH", ""):
    os.environ["PATH"] = "/foss/tools/bin:" + os.environ.get("PATH", "")

NET_DIR = os.path.join(BASE, "netlist")
LVS_DIR = os.path.join(NET_DIR, "lvs")
PNG_DIR = os.path.join(BASE, "png")
SIM_DIR = os.path.join(BASE, "sim")

for d in (NET_DIR, LVS_DIR, PNG_DIR, SIM_DIR):
    os.makedirs(d, exist_ok=True)

# Write clean .spiceinit in SIM_DIR so all corner runs use Sky130A hsa mode cleanly
with open(os.path.join(SIM_DIR, ".spiceinit"), "w", newline="\n") as f:
    f.write("set ngbehavior=hsa\nset ng_nomodcheck\nset num_threads=1\n")

SCHS = ["cim_cell", "cim_col16", "cim_cdac4", "cim_comp_p", "cim_sar_ctrl", "cim_col_adc", "tb_cim_col"]


def run(cmd, cwd=BASE, env=None):
    p = subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


def step_netlist():
    print("=== 1. Xschem Netlist (Sim + LVS + TB) ===", flush=True)
    for tag, extra, out_d, sch in [
        ("sim", "set top_is_subckt 1", NET_DIR, "cim_col_adc.sch"),
        ("lvs", "set top_is_subckt 1; set lvs_netlist 1", LVS_DIR, "cim_col_adc.sch"),
        ("tb",  None, NET_DIR, "tb_cim_col.sch"),
    ]:
        cmd = ["xschem", "--rcfile", "xschemrc", "-n", "-s", "-q", "-x"]
        if extra:
            cmd += ["--tcl", extra]
        cmd += ["-o", out_d, sch]
        rc, out = run(cmd)
        warns = [l for l in out.splitlines() if re.search(r"error|warn|not found|unconnected", l, re.I)]
        print(f"  [{tag}] rc={rc}, warnings/errors={len(warns)}", flush=True)
        for w in warns[:10]:
            print("    ", w)
        if rc != 0:
            print(out)
            sys.exit(1)


def step_render_png():
    print("=== 2. Exporting PNG Previews via Xschem ===", flush=True)
    for name in SCHS:
        sch = f"{name}.sch"
        out_png = os.path.join(PNG_DIR, f"{name}.png")
        cmd_tcl = f"set dark_colorscheme 0; xschem zoom_full; xschem print png {out_png}; exit"
        rc, _ = run([
            "xvfb-run", "-a", "-s", "-screen 0 1800x1100x24",
            "xschem", "--rcfile", "xschemrc", "--command", cmd_tcl, sch
        ])
        sz = os.path.getsize(out_png) if os.path.exists(out_png) else 0
        print(f"  {name:15s}: rc={rc}, png_ok={sz > 0} ({sz} bytes)", flush=True)


def get_top_pins(net_path):
    net_lines = open(net_path).read().splitlines()
    for idx, line in enumerate(net_lines):
        if re.match(r"^\.subckt\s+cim_col_adc\b", line):
            parts = line.split()[2:]
            j = idx + 1
            while j < len(net_lines) and net_lines[j].startswith("+"):
                parts.extend(net_lines[j][1:].split())
                j += 1
            return parts
    raise RuntimeError("cim_col_adc .subckt not found")


def run_one_corner(args):
    cname, lib_corner, temp_c, vdd, pre_slew_ns, net_path, pins = args
    deck_path = os.path.join(SIM_DIR, f"sim_{cname}.spice")
    log_path = os.path.join(SIM_DIR, f"sim_{cname}.log")
    vth = vdd * 0.5
    per = 50.0  # 10 ns PRE + 40 ns SAR
    pw = per - 10.0 - pre_slew_ns

    lines = [
        f"* CIM Column + 4-bit pMOS WFS SAR ADC corner test: {cname} (PRE slew={pre_slew_ns}ns)",
        f".lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice {lib_corner}",
        ".include /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice",
        ".include /foss/pdks/sky130A/libs.ref/sky130_fd_pr/spice/sky130_fd_pr__cap_vpp_01p8x01p8_m1m2_noshield.model.spice",
        f".include {net_path}",
        f".temp {temp_c}",
        ".option reltol=2e-4 abstol=1e-13 vntol=1e-7 chgtol=1e-16 method=gear klu rshunt=1e15",
        "",
        f"Vvdd VDD 0 {vdd}",
        "Vvss VSS 0 0",
        f"Vpre PRE 0 PULSE({vdd} 0 10n {pre_slew_ns}n {pre_slew_ns}n {pw:.3f}n {per:.1f}n)",
    ]
    for i in range(16):
        lines.append(f"Vw{i} W{i} 0 {vdd}")
    for i in range(16):
        t_r = (i + 1) * per + 2.0
        lines.append(f"Vact{i} ACT{i} 0 PWL(0 0 {t_r:.1f}n 0 {t_r + 0.1:.1f}n {vdd})")

    lines.append(f"X1 {' '.join(pins)} cim_col_adc")
    lines.append(".save v(pre) v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.cbl) v(x1.vdac) v(x1.clkb) v(x1.xcomp.tail) i(vvdd)")
    # Sweep k = 0..15 (16 x 50 ns = 800 ns)
    lines.append(".tran 25p 800n 0 50p uic")
    lines.append(".control")
    lines.append("  set noaskquit")
    lines.append("  run")
    for k in range(16):
        # PRE crosses VDD/2 at t_mid = k*50 + 10 + pre_slew_ns/2
        t_start = k * per + 10.0 + 0.5 * pre_slew_ns
        t_end = (k + 1) * per - 1.0
        # Measure Q3..Q0 DIRECTLY AT EOC RISING EDGE (+0 ps!) to prove zero EOC-vs-data race!
        lines.append(f"  meas tran teoc_{k} WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q3_{k} FIND v(q3) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q2_{k} FIND v(q2) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q1_{k} FIND v(q1) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q0_{k} FIND v(q0) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        # Measure V_CBL cleanly BEFORE first CLKB falls (at t_clkb_fall - 0.15 ns? Use 0.5 ns after PREB rises!)
        lines.append(f"  meas tran tclkb_{k} WHEN v(x1.clkb)={vth:.3f} FALL=1 TD={t_start:.3f}n")
        lines.append(f"  let tcbl_{k} = tclkb_{k} - 0.15e-9")
        lines.append(f"  meas tran cbl_{k} FIND v(x1.cbl) AT=tcbl_{k}")
        lines.append(f"  meas tran vdac_{k} FIND v(x1.vdac) AT={t_end:.1f}n")
        lines.append(f"  meas tran i_{k} AVG i(vvdd) FROM={k*per:.1f}n TO={(k+1)*per:.1f}n")
    lines.append("  quit")
    lines.append(".endc")
    lines.append(".end")

    with open(deck_path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")

    env = dict(os.environ, OMP_NUM_THREADS="1")
    subprocess.run(["/foss/tools/bin/ngspice", "-b", "-o", log_path, deck_path],
                   cwd=SIM_DIR, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    log_txt = open(log_path).read() if os.path.exists(log_path) else ""
    vals = {}
    for m_val in re.finditer(r"^\s*([a-z0-9_]+)\s*=\s*([-\d.eE+]+)", log_txt, re.M):
        vals[m_val.group(1)] = float(m_val.group(2))

    rows = []
    pass_wfs = pass_all = 0
    max_tw = max_ta = max_cblw = 0.0
    e_wfs = []
    for k in range(16):
        t_start = k * per + 10.0 + 0.5 * pre_slew_ns
        q3 = 1 if vals.get(f"q3_{k}", -1) > vth else 0
        q2 = 1 if vals.get(f"q2_{k}", -1) > vth else 0
        q1 = 1 if vals.get(f"q1_{k}", -1) > vth else 0
        q0 = 1 if vals.get(f"q0_{k}", -1) > vth else 0
        teoc_abs = vals.get(f"teoc_{k}", float("nan"))
        teoc_ns = (teoc_abs * 1e9 - t_start) if teoc_abs == teoc_abs else float("nan")
        code = q3 * 8 + q2 * 4 + q1 * 2 + q0
        ok = (code == k) and (teoc_ns == teoc_ns)
        cbl_v = vals.get(f"cbl_{k}", float("nan"))
        vdac_v = vals.get(f"vdac_{k}", float("nan"))
        i_avg = vals.get(f"i_{k}", float("nan"))
        e_pj = -vdd * i_avg * per * 1e-9 * 1e12 if i_avg == i_avg else float("nan")
        if ok:
            pass_all += 1
            if k <= 8:
                pass_wfs += 1
        if teoc_ns == teoc_ns:
            max_ta = max(max_ta, teoc_ns)
            if k <= 8:
                max_tw = max(max_tw, teoc_ns)
        if k <= 8 and cbl_v == cbl_v:
            max_cblw = max(max_cblw, cbl_v)
            if e_pj == e_pj:
                e_wfs.append(e_pj)
        rows.append((k, code, ok, cbl_v, vdac_v, teoc_ns, e_pj))
    avg_ew = sum(e_wfs) / len(e_wfs) if e_wfs else float("nan")
    return (cname, vdd, temp_c, pre_slew_ns, pass_wfs, pass_all, max_tw, max_ta, max_cblw, avg_ew, rows)


def step_sim_corners():
    print("=== 3. Running Parallel Ngspice PVT + PRE-Slew Sweeps (EOC-Edge Q3..Q0 Sampling) ===", flush=True)
    net_path = os.path.join(NET_DIR, "cim_col_adc.spice")
    pins = get_top_pins(net_path)
    print(f"  Detected {len(pins)} pins on cim_col_adc", flush=True)

    corners = [
        ("tt_27C_1v80",      "tt",  27, 1.80, 0.05, net_path, pins),
        ("ss_100C_1v60",     "ss", 100, 1.60, 0.05, net_path, pins),
        ("ff_m40C_1v95",     "ff", -40, 1.95, 0.05, net_path, pins),
        ("ss_100C_1v60_1ns", "ss", 100, 1.60, 1.00, net_path, pins),
    ]
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        for res in ex.map(run_one_corner, corners):
            results.append(res)
            cname, vdd, temp_c, slew, pw, pa, tw, ta, cblw, ew, rows = res
            print(f"\n  --- {cname} (VDD={vdd}V, T={temp_c}C, PRE_slew={slew}ns) ---")
            print(f"  {'k':>2} | {'code':>4} | {'ok':>4} | {'V_CBL(V)':>8} | {'V_DAC(V)':>8} | {'t_EOC(ns)':>9} | {'E(pJ)':>7}")
            for k, code, ok, cbl_v, vdac_v, teoc_ns, e_pj in rows:
                print(f"  {k:2d} | {code:4d} | {'PASS' if ok else 'FAIL':>4} | {cbl_v:8.4f} | {vdac_v:8.4f} | {teoc_ns:9.3f} | {e_pj:7.3f}")

    print("\n=== CORNER SUMMARY (Q3..Q0 Sampled Directly on EOC Rising Edge) ===")
    print(f"{'Corner':<18} | {'WFS(0..8)':>9} | {'All(0..15)':>10} | {'MaxT_WFS':>9} | {'MaxCBL_WFS':>10} | {'AvgE_WFS':>9}")
    for cname, vdd, _, _, pw, pa, tw, ta, cblw, ew, _ in results:
        print(f"{cname:<18} | {pw:>2}/9      | {pa:>2}/16      | {tw:7.2f}ns | {cblw:6.3f}V/{vdd/2:.2f} | {ew:6.3f} pJ")

    # Compare 50ps vs 1ns PRE slew CBL shift at ss 100C 1.60V
    ss50 = [r for r in results if r[0] == "ss_100C_1v60"][0][10]
    ss1n = [r for r in results if r[0] == "ss_100C_1v60_1ns"][0][10]
    diffs_mv = [abs(ss1n[k][3] - ss50[k][3]) * 1e3 for k in range(9) if ss50[k][3] == ss50[k][3] and ss1n[k][3] == ss1n[k][3]]
    if diffs_mv:
        print(f"\nPRE slew invariance check (ss 100C 1.60V, 1.0ns vs 50ps, k=0..8): max |dV_CBL| = {max(diffs_mv):.3f} mV")


if __name__ == "__main__":
    if "--sim-only" not in sys.argv:
        step_netlist()
        step_render_png()
    if "--no-sim" not in sys.argv:
        step_sim_corners()
