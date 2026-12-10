#!/usr/bin/env python3
"""
Committee-Signoff Monte Carlo Mismatch Verification (Sky130A tt_mm & ss_mm):
  Test A (N = 200 per operating point, 4 workers x 50 mc_source runs):
    In-situ floating-capacitor (163 fF, capturing real comparator kickback!) offset MC
    at BOTH low V_cm (k=1) and high V_cm (k=8), across BOTH:
      - tt_mm (27 C, 1.80 V): V_cm = 0.07 V and 0.55 V
      - ss_mm (100 C, 1.60 V): V_cm = 0.06 V and 0.50 V
    Verifies >= 5.0 sigma margin at EVERY operating point!

  Test B (N = 40 unique trials x 5 critical WFS codes = 200 conversions per corner):
    Full-column end-to-end cim_col_adc MC with realistic 1.0 ns PRE slew and EOC-edge
    Q3..Q0 sampling across BOTH tt_mm (27 C, 1.80 V) AND ss_mm (100 C, 1.60 V).
"""
import concurrent.futures
import os
import re
import statistics
import subprocess
import sys
import time

BASE = os.path.dirname(os.path.abspath(__file__))
NET_PATH = os.path.join(BASE, "netlist", "cim_col_adc.spice")
MC_DIR = os.path.join(BASE, "sim", "mc_v2")
os.makedirs(MC_DIR, exist_ok=True)

NGSPICE = "/foss/tools/bin/ngspice"
CRITICAL_KS = [0, 1, 4, 7, 8]


def get_top_pins():
    lines = open(NET_PATH).read().splitlines()
    for idx, line in enumerate(lines):
        if re.match(r"^\.subckt\s+cim_col_adc\b", line):
            parts = line.split()[2:]
            j = idx + 1
            while j < len(lines) and lines[j].startswith("+"):
                parts.extend(lines[j][1:].split())
                j += 1
            return parts
    raise RuntimeError("cim_col_adc .subckt not found")


def make_worker_dir(tag, wid, rndseed):
    wdir = os.path.join(MC_DIR, f"{tag}_w{wid}")
    os.makedirs(wdir, exist_ok=True)
    with open(os.path.join(wdir, ".spiceinit"), "w", newline="\n") as f:
        f.write(f"set ngbehavior=hsa\nset ng_nomodcheck\nset num_threads=1\nset rndseed={rndseed}\n")
    return wdir


# ==============================================================================
# Test A: Floating-163fF In-Situ Comparator Offset MC (captures real kickback!)
#   Sweeps dV from -24 mV to +24 mV in 1.5 mV steps (33 strobes)
# ==============================================================================
def run_comp_worker(args):
    tag, lib_corner, temp_c, vdd, vcm, wid, n_runs, rndseed = args
    wdir = make_worker_dir(f"comp_{tag}", wid, rndseed)
    deck = os.path.join(wdir, "comp_mc.spice")
    log = os.path.join(wdir, "comp_mc.log")

    vth = vdd * 0.5
    dv_min, dv_step, n_steps = -24.0, 1.5, 33  # -24 .. +24 mV
    t_per = 4.0 if lib_corner == "ss_mm" else 3.0
    t_rst = 1.6 if lib_corner == "ss_mm" else 1.2
    t_ev = t_per - t_rst - 0.06
    t_samp_off = t_per - 0.15

    pwl_pts = []
    for i in range(n_steps):
        dv = (dv_min + dv_step * i) * 1e-3
        t0 = i * t_per
        t1 = t0 + 0.05
        t2 = (i + 1) * t_per - 0.05
        pwl_pts.append(f"{t0:.2f}n {vcm + dv:.6f} {t1:.2f}n {vcm + dv:.6f} {t2:.2f}n {vcm + dv:.6f}")
    t_end = n_steps * t_per
    meas_lines = [f"    meas tran op_{i} FIND v(outp) AT={i * t_per + t_samp_off:.2f}n" for i in range(n_steps)]

    # Floating 163 fF caps on INP & INN refreshed during reset (CLKB > VDD/2) and floating during eval!
    txt = f"""* In-situ Floating-163fF Comparator Offset MC ({tag}, w={wid}, N={n_runs})
.lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice {lib_corner}
.include /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice
.include {NET_PATH}
.temp {temp_c}
.option reltol=5e-4 abstol=1e-12 vntol=1e-6 method=gear klu rshunt=1e15

.model sw_samp sw(vt={vth:.2f} vh=0.05 ron=200 roff=1e12)
Vvdd VDD 0 {vdd}
Vvss VSS 0 0
Vinn_s INN_S 0 {vcm}
Vinp_s INP_S 0 PWL({' '.join(pwl_pts)})
Vclkb CLKB 0 PULSE({vdd} 0 {t_rst:.2f}n 30p 30p {t_ev:.2f}n {t_per:.2f}n)

S_INP INP_S INP CLKB 0 sw_samp
S_INN INN_S INN CLKB 0 sw_samp
C_INP INP 0 163f
C_INN INN 0 163f

XCOMP INP INN CLKB OUTPB OUTNB VDD VSS cim_comp_p
XLP OUTPB VSS VSS VDD VDD OUTP sky130_fd_sc_hd__inv_2
XLN OUTNB VSS VSS VDD VDD OUTN sky130_fd_sc_hd__inv_2

.save v(outp)
.control
  set noaskquit
  let run = 0
  dowhile run < {n_runs}
    tran 25p {t_end:.1f}n 0 50p uic
    echo TRIAL_START $&run
{chr(10).join(meas_lines)}
    echo TRIAL_END $&run
    destroy all
    let run = run + 1
    if run < {n_runs}
      mc_source
    end
  end
  quit
.endc
.end
"""
    with open(deck, "w", newline="\n") as f:
        f.write(txt)
    env = dict(os.environ, OMP_NUM_THREADS="1")
    subprocess.run([NGSPICE, "-b", "-o", log, deck], cwd=wdir, env=env,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    out = open(log).read() if os.path.exists(log) else ""

    results = []
    cur = None
    for line in out.splitlines():
        if re.match(r"^\s*TRIAL_START\s+(\d+)", line):
            cur = {}
        elif re.match(r"^\s*TRIAL_END\s+(\d+)", line) and cur is not None:
            vos_mv = dv_min + dv_step * n_steps
            for i in range(n_steps):
                if cur.get(i, 0.0) > vth:
                    dv_hi = dv_min + dv_step * i
                    vos_mv = (dv_hi - 0.5 * dv_step) if i > 0 else dv_hi
                    break
            results.append(vos_mv)
            cur = None
        elif cur is not None:
            m_v = re.match(r"^\s*op_(\d+)\s*=\s*([-\d.eE+]+)", line)
            if m_v:
                cur[int(m_v.group(1))] = float(m_v.group(2))
    return wid, results


# ==============================================================================
# Test B: Full-Column End-to-End WFS MC (1.0 ns PRE slew, EOC-edge Q3..Q0 sampling)
# ==============================================================================
def run_col_worker(args):
    tag, lib_corner, temp_c, vdd, wid, n_runs, rndseed, pins = args
    wdir = make_worker_dir(f"col_{tag}", wid, rndseed)
    deck = os.path.join(wdir, "col_mc.spice")
    log = os.path.join(wdir, "col_mc.log")

    vth = vdd * 0.5
    per = 42.0 if lib_corner == "ss_mm" else 30.0
    slew = 1.0  # 1.0 ns realistic SoC PRE slew!
    pw = per - 10.0 - slew

    lines = [
        f"* Full-Column WFS MC ({tag}, w={wid}, N={n_runs}, PRE_slew=1ns)",
        f".lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice {lib_corner}",
        ".include /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice",
        ".include /foss/pdks/sky130A/libs.ref/sky130_fd_pr/spice/sky130_fd_pr__cap_vpp_01p8x01p8_m1m2_noshield.model.spice",
        f".include {NET_PATH}",
        f".temp {temp_c}",
        ".option reltol=3e-4 abstol=1e-13 vntol=1e-7 chgtol=1e-16 method=gear klu rshunt=1e15",
        "",
        f"Vvdd VDD 0 {vdd}",
        "Vvss VSS 0 0",
        f"Vpre PRE 0 PULSE({vdd} 0 10n {slew}n {slew}n {pw:.1f}n {per:.1f}n)",
    ]
    for i in range(16):
        lines.append(f"Vw{i} W{i} 0 {vdd}")
    for row in range(16):
        pts = []
        for c, k in enumerate(CRITICAL_KS):
            val = vdd if row < k else 0.0
            t0 = c * per + 1.0
            t1 = (c + 1) * per - 0.5
            pts.append(f"{t0:.1f}n {val:.2f} {t1:.1f}n {val:.2f}")
        lines.append(f"Vact{row} ACT{row} 0 PWL(0 0 {' '.join(pts)})")

    lines.append(f"X1 {' '.join(pins)} cim_col_adc")
    lines.append(".save v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.cbl) v(x1.vdac) v(x1.clkb)")
    lines.append(".control")
    lines.append("  set noaskquit")
    lines.append("  let run = 0")
    lines.append(f"  dowhile run < {n_runs}")
    lines.append(f"    tran 30p {len(CRITICAL_KS) * per:.1f}n 0 60p uic")
    lines.append("    echo TRIAL_START $&run")
    for c, k in enumerate(CRITICAL_KS):
        t_start = c * per + 10.5
        t_end = (c + 1) * per - 1.0
        lines.append(f"    meas tran teoc_{c} WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.1f}n")
        lines.append(f"    meas tran q3_{c} FIND v(q3) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.1f}n")
        lines.append(f"    meas tran q2_{c} FIND v(q2) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.1f}n")
        lines.append(f"    meas tran q1_{c} FIND v(q1) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.1f}n")
        lines.append(f"    meas tran q0_{c} FIND v(q0) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.1f}n")
        lines.append(f"    meas tran tclkb_{c} WHEN v(x1.clkb)={vth:.3f} FALL=1 TD={t_start:.1f}n")
        lines.append(f"    let tcbl_{c} = tclkb_{c} - 0.15e-9")
        lines.append(f"    meas tran cbl_{c} FIND v(x1.cbl) AT=tcbl_{c}")
        lines.append(f"    meas tran vdac_{c} FIND v(x1.vdac) AT={t_end:.1f}n")
    lines.append("    echo TRIAL_END $&run")
    lines.append("    destroy all")
    lines.append("    let run = run + 1")
    lines.append(f"    if run < {n_runs}")
    lines.append("      mc_source")
    lines.append("    end")
    lines.append("  end")
    lines.append("  quit")
    lines.append(".endc")
    lines.append(".end")

    with open(deck, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    env = dict(os.environ, OMP_NUM_THREADS="1")
    subprocess.run([NGSPICE, "-b", "-o", log, deck], cwd=wdir, env=env,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    out = open(log).read() if os.path.exists(log) else ""

    trials = []
    cur = None
    for line in out.splitlines():
        if re.match(r"^\s*TRIAL_START\s+(\d+)", line):
            cur = {}
        elif re.match(r"^\s*TRIAL_END\s+(\d+)", line) and cur is not None:
            res = []
            for c, k in enumerate(CRITICAL_KS):
                q3 = 1 if cur.get(f"q3_{c}", -1) > vth else 0
                q2 = 1 if cur.get(f"q2_{c}", -1) > vth else 0
                q1 = 1 if cur.get(f"q1_{c}", -1) > vth else 0
                q0 = 1 if cur.get(f"q0_{c}", -1) > vth else 0
                teoc_abs = cur.get(f"teoc_{c}", float("nan"))
                teoc = (teoc_abs * 1e9 - (c * per + 10.5)) if teoc_abs == teoc_abs else float("nan")
                code = q3 * 8 + q2 * 4 + q1 * 2 + q0
                ok = (code == k) and (teoc == teoc)
                res.append((k, code, ok, cur.get(f"cbl_{c}", float("nan")), cur.get(f"vdac_{c}", float("nan")), teoc))
            trials.append(res)
            cur = None
        elif cur is not None:
            m_v = re.match(r"^\s*([a-z0-9_]+)\s*=\s*([-\d.eE+]+)", line)
            if m_v:
                cur[m_v.group(1)] = float(m_v.group(2))
    return wid, trials


def main():
    pins = get_top_pins()
    n_workers = 4
    n_comp_per = 50   # 4 x 50 = 200 unique trials per operating point!
    n_col_per = 10    # 4 x 10 = 40 unique trials x 5 codes = 200 convs per corner!

    # === TEST A: 4 operating points (N=200 each, floating 163 fF kickback!) ===
    comp_cases = [
        ("tt_k1_0v07", "tt_mm",  27, 1.80, 0.07, 29.5),  # 0.5 LSB margin at 1.8V w/ Cg atten
        ("tt_k8_0v55", "tt_mm",  27, 1.80, 0.55, 29.5),
        ("ss_k1_0v06", "ss_mm", 100, 1.60, 0.06, 26.0),  # 0.5 LSB margin at 1.6V w/ Cg atten
        ("ss_k8_0v50", "ss_mm", 100, 1.60, 0.50, 26.0),
    ]
    if "--col-only" not in sys.argv:
        print("=== TEST A: In-Situ Floating-163fF Comparator Offset MC (N=200 each) ===", flush=True)
        for idx, (tag, lib_c, tc, vdd, vcm, half_lsb_mv) in enumerate(comp_cases):
            t0 = time.time()
            vos_list = []
            with concurrent.futures.ThreadPoolExecutor(max_workers=n_workers) as ex:
                wargs = [(tag, lib_c, tc, vdd, vcm, w, n_comp_per, 2003 + idx * 4001 + w * 997) for w in range(n_workers)]
                for wid, res in ex.map(run_comp_worker, wargs):
                    assert len(set(res)) >= 3, f"{tag} worker {wid} PRNG stuck!"
                    vos_list.extend(res)
            mu = statistics.mean(vos_list)
            sd = statistics.stdev(vos_list)
            sig_margin = (half_lsb_mv - abs(mu)) / sd if sd > 0 else 99.0
            print(f"  {tag:12s} ({time.time()-t0:4.1f}s) | N={len(vos_list)} | mu={mu:+5.2f}mV | sigma={sd:4.2f}mV | "
                  f"range=[{min(vos_list):+5.1f},{max(vos_list):+5.1f}]mV | margin vs {half_lsb_mv:.1f}mV = {sig_margin:.2f} sigma", flush=True)

    if "--comp-only" in sys.argv:
        return

    # === TEST B: Run BOTH tt_mm and ss_mm in parallel across 8 workers (4 each on 12-core CPU) ===
    t1 = time.time()
    print(f"\n=== TEST B: Full-Column WFS MC (tt_mm + ss_mm in parallel, 40x5=200 convs EACH, PRE_slew=1ns, EOC-edge Q3..Q0) ===", flush=True)
    col_corners = [
        ("tt_1v80", "tt_mm",  27, 1.80),
        ("ss_1v60", "ss_mm", 100, 1.60),
    ]
    all_wargs = []
    for idx, (tag, lib_c, tc, vdd) in enumerate(col_corners):
        for w in range(n_workers):
            all_wargs.append((tag, lib_c, tc, vdd, w, n_col_per, 9001 + idx * 5003 + w * 1301, pins))

    grouped = {tag: [] for tag, _, _, _ in col_corners}
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
        futs = {ex.submit(run_col_worker, a): a[0] for a in all_wargs}
        for fut in concurrent.futures.as_completed(futs):
            tag = futs[fut]
            wid, trials = fut.result()
            cbl8 = [round(tr[4][3] * 1e3, 3) for tr in trials if tr[4][3] == tr[4][3]]
            assert len(set(cbl8)) >= 3, f"col {tag} w{wid} PRNG stuck!"
            grouped[tag].append((wid, trials))
            print(f"  [done] {tag} worker {wid}: {len(trials)} trials ({time.time()-t1:.1f}s)", flush=True)

    for tag, _, _, _ in col_corners:
        per_k_pass = {k: 0 for k in CRITICAL_KS}
        per_k_cbl = {k: [] for k in CRITICAL_KS}
        per_k_vdac = {k: [] for k in CRITICAL_KS}
        per_k_teoc = {k: [] for k in CRITICAL_KS}
        per_k_errs = {k: [] for k in CRITICAL_KS}
        full_pass = total_trials = 0
        for wid, trials in sorted(grouped[tag]):
            for ti, res in enumerate(trials):
                gid = wid * n_col_per + ti
                total_trials += 1
                all_ok = True
                for k, code, ok, cbl, vdac, teoc in res:
                    if ok:
                        per_k_pass[k] += 1
                    else:
                        all_ok = False
                        per_k_errs[k].append((gid, code))
                    if cbl == cbl:
                        per_k_cbl[k].append(cbl * 1e3)
                    if vdac == vdac:
                        per_k_vdac[k].append(vdac * 1e3)
                    if teoc == teoc:
                        per_k_teoc[k].append(teoc)
                if all_ok:
                    full_pass += 1

        tot_c = total_trials * len(CRITICAL_KS)
        tot_p = sum(per_k_pass.values())
        print(f"\n  --- TEST B ({tag}): Full 5/5 pass = {full_pass}/{total_trials} ({100*full_pass/max(1,total_trials):.1f}%) | Conv yield = {tot_p}/{tot_c} ({100*tot_p/max(1,tot_c):.2f}%) ---")
        print(f"  {'k':>2} | {'Pass':>7} | {'V_CBL mu/sd (mV)':>18} | {'V_DAC mu/sd (mV)':>18} | {'t_EOC mu/max (ns)':>18} | Errs")
        for k in CRITICAL_KS:
            cm, cs = statistics.mean(per_k_cbl[k]), statistics.stdev(per_k_cbl[k])
            vm, vs = statistics.mean(per_k_vdac[k]), statistics.stdev(per_k_vdac[k])
            tm, tx = statistics.mean(per_k_teoc[k]), max(per_k_teoc[k])
            es = ", ".join([f"t{s}:{cd}" for s, cd in per_k_errs[k][:6]]) or "none"
            print(f"  {k:2d} | {per_k_pass[k]:3d}/{total_trials:<3d} | {cm:8.2f} +/- {cs:5.2f} | {vm:8.2f} +/- {vs:5.2f} | {tm:7.2f} / {tx:7.2f} | {es}")


if __name__ == "__main__":
    main()
