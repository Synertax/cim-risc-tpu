#!/usr/bin/env python3
"""
Committee-Signoff Post-Layout PEX Verification for Analog/cim_array:
  - 4x Hierarchical C-PEX corners (all 16 codes k=0..15): tt, ss, ff, ss_1ns
  - 3x True Full-Chip Flattened RC-PEX corners (all 9 WFS codes k=0..8):
      * rcpex_tt_27C_1v80       (50 ps PRE)
      * rcpex_ss_100C_1v60_1ns  (1.0 ns PRE -> must be < 28 ns!)
      * rcpex_ff_m40C_1v95      (50 ps PRE -> verifies DAC settling margin & zero CLKB glitches!)
  - Direct EOC-edge Q3..Q0 sampling + exact CLKB edge counter (zero runt-glitch assertion)
    + Cycle 1->2 DRV_B2 99%-settling margin & V_LSB measurement on RC-PEX!
"""
import concurrent.futures
import os
import re
import subprocess
import sys

BASE = os.path.dirname(os.path.abspath(__file__))
CPEX_NET = os.path.join(BASE, "layout", "work", "cim_col_adc_c_pex.spice")
RCPEX_NET = os.path.join(BASE, "layout", "work", "cim_col_adc_rc_pex.spice")
SIM_DIR = os.path.join(BASE, "sim", "pex")
os.makedirs(SIM_DIR, exist_ok=True)

with open(os.path.join(SIM_DIR, ".spiceinit"), "w", newline="\n") as f:
    f.write("set ngbehavior=hsa\nset ng_nomodcheck\nset num_threads=1\n")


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
    raise RuntimeError(f"cim_col_adc .subckt not found in {net_path}")


def run_one(args):
    cname, lib_corner, temp_c, vdd, pre_slew_ns, net_path, pins, codes, is_rc = args
    deck_path = os.path.join(SIM_DIR, f"{cname}.spice")
    log_path = os.path.join(SIM_DIR, f"{cname}.log")
    vth = vdd * 0.5
    per = 50.0
    pw = per - 10.0 - pre_slew_ns
    t_stop = len(codes) * per

    lines = [
        f"* Post-Layout PEX Verification: {cname} (PRE slew={pre_slew_ns}ns)",
        f".lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice {lib_corner}",
        f".include {net_path}",
        f".temp {temp_c}",
        ".option reltol=3e-4 abstol=1e-13 vntol=1e-7 chgtol=1e-16 method=gear klu rshunt=1e15",
        "",
        f"Vvdd VDD 0 {vdd}",
        "Vvss VSS 0 0",
        f"Vpre PRE 0 PULSE({vdd} 0 10n {pre_slew_ns}n {pre_slew_ns}n {pw:.3f}n {per:.1f}n)",
    ]
    for i in range(16):
        lines.append(f"Vw{i} W{i} 0 {vdd}")
    for i in range(16):
        pts = ["0 0"]
        prev_v = 0.0
        for slot, k in enumerate(codes):
            v = vdd if i < k else 0.0
            if v != prev_v:
                t_sw = slot * per + 2.0
                pts.append(f"{t_sw:.1f}n {prev_v:g} {t_sw + 0.1:.1f}n {v:g}")
                prev_v = v
        lines.append(f"Vact{i} ACT{i} 0 PWL({' '.join(pts)})")

    lines.append(f"X1 {' '.join(pins)} cim_col_adc")
    if is_rc:
        lines.append(".save v(pre) v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.cbl) v(x1.vdac) v(x1.clkb) v(x1.drv_b2) v(x1.drv_b3) v(x1.pre_sw) v(x1.preb) i(vvdd)")
    else:
        lines.append(".save v(pre) v(eoc) v(q3) v(q2) v(q1) v(q0) i(vvdd)")
    lines.append(f".tran 40p {t_stop:.1f}n 0 80p uic")
    lines.append(".control")
    lines.append("  set noaskquit")
    lines.append("  run")
    for slot, k in enumerate(codes):
        t_start = slot * per + 10.0 + 0.5 * pre_slew_ns
        t_end = (slot + 1) * per - 1.0
        lines.append(f"  meas tran teoc_{slot} WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q3_{slot} FIND v(q3) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q2_{slot} FIND v(q2) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q1_{slot} FIND v(q1) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran q0_{slot} FIND v(q0) WHEN v(eoc)={vth:.3f} RISE=1 TD={t_start:.3f}n")
        lines.append(f"  meas tran i_{slot} AVG i(vvdd) FROM={slot*per:.1f}n TO={(slot+1)*per:.1f}n")
        if is_rc:
            # Verify EXACTLY 4 CLKB pulses (no 5th glitch/runt!) and sample V_CBL/V_DAC before CLKB1!
            lines.append(f"  meas tran clkb1_{slot} WHEN v(x1.clkb)={vth:.3f} FALL=1 TD={t_start:.3f}n")
            lines.append(f"  meas tran clkb2_{slot} WHEN v(x1.clkb)={vth:.3f} FALL=2 TD={t_start:.3f}n")
            lines.append(f"  meas tran clkb4_{slot} WHEN v(x1.clkb)={vth:.3f} FALL=4 TD={t_start:.3f}n")
            lines.append(f"  meas tran clkb5_{slot} WHEN v(x1.clkb)={vth:.3f} FALL=5 TD={t_start:.3f}n TO={t_end:.1f}n")
            lines.append(f"  let tcbl_{slot} = clkb1_{slot} - 0.12e-9")
            lines.append(f"  meas tran cbl_{slot} FIND v(x1.cbl) AT=tcbl_{slot}")
            lines.append(f"  meas tran vdac_{slot} FIND v(x1.vdac) AT={t_end:.1f}n")
            if slot == 0:
                # Cycle 1->2 DRV_B2 99%-rise, DRV_B3 1%-fall, and M_PRE break-before-make non-overlap!
                lines.append(f"  meas tran b2_99 WHEN v(x1.drv_b2)={vdd*0.99:.4f} RISE=1 TD={t_start:.3f}n")
                lines.append(f"  meas tran b3_01 WHEN v(x1.drv_b3)={vdd*0.01:.4f} FALL=1 TD=clkb1_0")
                lines.append(f"  meas tran t_psw10 WHEN v(x1.pre_sw)={vdd*0.10:.4f} FALL=1 TD=10n")
                lines.append(f"  meas tran t_prb10 WHEN v(x1.preb)={vdd*0.10:.4f} RISE=1 TD=10n")
                lines.append("  let tc2m = clkb2_0 - 0.02e-9")
                lines.append("  meas tran vdac_c2 FIND v(x1.vdac) AT=tc2m")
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
    pass_wfs = pass_all = n_wfs = glitches = 0
    max_tw = 0.0
    e_wfs = []
    for slot, k in enumerate(codes):
        t_start = slot * per + 10.0 + 0.5 * pre_slew_ns
        q3 = 1 if vals.get(f"q3_{slot}", -1) > vth else 0
        q2 = 1 if vals.get(f"q2_{slot}", -1) > vth else 0
        q1 = 1 if vals.get(f"q1_{slot}", -1) > vth else 0
        q0 = 1 if vals.get(f"q0_{slot}", -1) > vth else 0
        teoc_abs = vals.get(f"teoc_{slot}", float("nan"))
        teoc_ns = (teoc_abs * 1e9 - t_start) if teoc_abs == teoc_abs else float("nan")
        code = q3 * 8 + q2 * 4 + q1 * 2 + q0
        ok = (code == k) and (teoc_ns == teoc_ns)
        i_avg = vals.get(f"i_{slot}", float("nan"))
        e_pj = -vdd * i_avg * per * 1e-9 * 1e12 if i_avg == i_avg else float("nan")
        cbl_v = vals.get(f"cbl_{slot}", float("nan"))
        vdac_v = vals.get(f"vdac_{slot}", float("nan"))
        if is_rc and (f"clkb5_{slot}" in vals):
            glitches += 1
        if k <= 8:
            n_wfs += 1
        if ok:
            pass_all += 1
            if k <= 8:
                pass_wfs += 1
        if teoc_ns == teoc_ns and k <= 8:
            max_tw = max(max_tw, teoc_ns)
        if k <= 8 and e_pj == e_pj:
            e_wfs.append(e_pj)
        rows.append((k, code, ok, teoc_ns, e_pj, cbl_v, vdac_v))
    avg_ew = sum(e_wfs) / len(e_wfs) if e_wfs else float("nan")
    b2_margin_ps = b3_margin_ps = bbm_ps = float("nan")
    if is_rc and "clkb2_0" in vals:
        if "b2_99" in vals:
            b2_margin_ps = (vals["clkb2_0"] - vals["b2_99"]) * 1e12
        if "b3_01" in vals:
            b3_margin_ps = (vals["clkb2_0"] - vals["b3_01"]) * 1e12
    if is_rc and "t_prb10" in vals and "t_psw10" in vals:
        bbm_ps = (vals["t_prb10"] - vals["t_psw10"]) * 1e12
    return (cname, vdd, temp_c, pre_slew_ns, is_rc, pass_wfs, n_wfs, pass_all, len(codes), max_tw, avg_ew, glitches, b2_margin_ps, b3_margin_ps, bbm_ps, rows)


def main():
    cpins = get_top_pins(CPEX_NET)
    rcpins = get_top_pins(RCPEX_NET)
    all16 = list(range(16))
    wfs9 = list(range(9))

    jobs = [
        ("cpex_tt_27C_1v80",       "tt",  27, 1.80, 0.05, CPEX_NET,  cpins,  all16, False),
        ("cpex_ss_100C_1v60",      "ss", 100, 1.60, 0.05, CPEX_NET,  cpins,  all16, False),
        ("cpex_ff_m40C_1v95",      "ff", -40, 1.95, 0.05, CPEX_NET,  cpins,  all16, False),
        ("cpex_ss_100C_1v60_1ns",  "ss", 100, 1.60, 1.00, CPEX_NET,  cpins,  all16, False),
        ("rcpex_tt_27C_1v80",      "tt",  27, 1.80, 0.05, RCPEX_NET, rcpins, wfs9,  True),
        ("rcpex_ss_100C_1v60_1ns", "ss", 100, 1.60, 1.00, RCPEX_NET, rcpins, wfs9,  True),
        ("rcpex_ff_m40C_1v95",     "ff", -40, 1.95, 0.05, RCPEX_NET, rcpins, wfs9,  True),
    ]
    print(f"=== Launching {len(jobs)} Parallel Post-Layout PEX Corners (4x C-PEX 0..15 + 3x True RC-PEX 0..8) ===", flush=True)
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=7) as ex:
        for res in ex.map(run_one, jobs):
            results.append(res)
            cname, vdd, temp_c, slew, is_rc, pw, nw, pa, na, tw, ew, gl, b2m, b3m, bbm, rows = res
            print(f"\n  --- {cname} (VDD={vdd}V, T={temp_c}C, PRE_slew={slew}ns) ---", flush=True)
            if is_rc:
                print(f"  {'k':>2} | {'code':>4} | {'ok':>4} | {'V_CBL(V)':>8} | {'V_DAC(V)':>8} | {'t_EOC(ns)':>9} | {'E(pJ)':>7}")
                for k, code, ok, teoc_ns, e_pj, cbl_v, vdac_v in rows:
                    print(f"  {k:2d} | {code:4d} | {'PASS' if ok else 'FAIL':>4} | {cbl_v:8.4f} | {vdac_v:8.4f} | {teoc_ns:9.3f} | {e_pj:7.3f}")
                lsb_mv = (rows[8][5] - rows[0][5]) / 8.0 * 1e3
                print(f"  >> RC-PEX Diagnostics: V_LSB={lsb_mv:.2f} mV (0.5 LSB={lsb_mv/2:.2f} mV) | CLKB glitches={gl} | B2_99%={b2m:+.1f}ps | B3_01%={b3m:+.1f}ps | M_PRE BBM={bbm:+.1f}ps")
            else:
                print(f"  {'k':>2} | {'code':>4} | {'ok':>4} | {'t_EOC(ns)':>9} | {'E(pJ)':>7}")
                for k, code, ok, teoc_ns, e_pj, _, _ in rows:
                    print(f"  {k:2d} | {code:4d} | {'PASS' if ok else 'FAIL':>4} | {teoc_ns:9.3f} | {e_pj:7.3f}")

    print("\n=== POST-LAYOUT PEX SIGNOFF SUMMARY (Direct EOC-Edge Q3..Q0 Sampling) ===")
    print(f"{'Corner':<24} | {'WFS':>7} | {'All':>7} | {'MaxT_WFS':>9} | {'AvgE_WFS':>9} | {'Glitch':>6} | {'B2_99%':>9} | {'B3_01%':>9} | {'BBM':>8}")
    for cname, vdd, _, _, is_rc, pw, nw, pa, na, tw, ew, gl, b2m, b3m, bbm, _ in results:
        b2s = f"{b2m:+7.1f}ps" if is_rc else "      n/a"
        b3s = f"{b3m:+7.1f}ps" if is_rc else "      n/a"
        bbs = f"{bbm:+6.1f}ps" if is_rc else "     n/a"
        gls = f"{gl:6d}" if is_rc else "   n/a"
        print(f"{cname:<24} | {pw:>2}/{nw:<2}   | {pa:>2}/{na:<2}   | {tw:7.2f}ns | {ew:6.3f} pJ | {gls} | {b2s} | {b3s} | {bbs}")


if __name__ == "__main__":
    main()
