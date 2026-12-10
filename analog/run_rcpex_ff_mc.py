#!/usr/bin/env python3
"""28-run True Connected Full-Chip RC-PEX ff_mm (-40C, 1.95V) MC spot check with per-run B2/B3 settling margins."""
import concurrent.futures, math, os, re, subprocess

BASE = os.path.dirname(os.path.abspath(__file__))
COL_RCPEX = os.path.join(BASE, "layout", "work", "cim_col_adc_rc_pex.spice")
MC_DIR = os.path.join(BASE, "sim", "pex_mc")
os.makedirs(MC_DIR, exist_ok=True)


def get_top_pins(net_path):
    ls = open(net_path).read().splitlines()
    for idx, l in enumerate(ls):
        if re.match(r"^\.subckt\s+cim_col_adc\b", l):
            parts = l.split()[2:]
            j = idx + 1
            while j < len(ls) and ls[j].startswith("+"):
                parts.extend(ls[j][1:].split())
                j += 1
            return parts
    raise RuntimeError("cim_col_adc .subckt not found")


def run_worker(args):
    seed, n_trials, pins = args
    wdir = os.path.join(MC_DIR, f"col_rcpex_ff_mm_s{seed}")
    os.makedirs(wdir, exist_ok=True)
    with open(os.path.join(wdir, ".spiceinit"), "w", newline="\n") as f:
        f.write(f"set ngbehavior=hsa\nset ng_nomodcheck\nset num_threads=1\nset rndseed={seed}\n")

    codes = [0, 8]
    per = 50.0
    slew = 0.05
    pw = per - 10.0 - slew
    vdd = 1.95
    vth = vdd * 0.5
    deck = os.path.join(wdir, "col_mc.spice")
    log = os.path.join(wdir, "col_mc.log")

    lines = [
        f"* True Connected Full-Chip RC-PEX ff_mm MC (seed={seed}, N={n_trials})",
        ".lib /foss/pdks/sky130A/libs.tech/ngspice/sky130.lib.spice ff_mm",
        f".include {COL_RCPEX}",
        ".temp -40",
        ".option reltol=3e-4 abstol=1e-13 vntol=1e-7 method=gear klu rshunt=1e15",
        "",
        f"Vvdd VDD 0 {vdd}",
        "Vvss VSS 0 0",
        f"Vpre PRE 0 PULSE({vdd} 0 10n {slew}n {slew}n {pw:.3f}n {per:.1f}n)",
    ]
    for i in range(16):
        lines.append(f"Vw{i} W{i} 0 {vdd}")
    for i in range(16):
        pts = ["0 0"]
        pv = 0.0
        for s, k in enumerate(codes):
            v = vdd if i < k else 0.0
            if v != pv:
                ts = s * per + 2.0
                pts.append(f"{ts:.1f}n {pv:g} {ts+0.1:.1f}n {v:g}")
                pv = v
        lines.append(f"Vact{i} ACT{i} 0 PWL({' '.join(pts)})")

    lines.append(f"X1 {' '.join(pins)} cim_col_adc")
    lines.append(".save v(eoc) v(q3) v(q2) v(q1) v(q0) v(x1.clkb) v(x1.drv_b2) v(x1.drv_b3)")
    lines.append(".control")
    lines.append("  set noaskquit")
    lines.append("  let trial = 0")
    lines.append(f"  dowhile trial < {n_trials}")
    lines.append("    if trial > 0")
    lines.append("      mc_source")
    lines.append("    end")
    lines.append(f"    tran 40p {len(codes)*per:.1f}n 0 80p uic")
    for s, k in enumerate(codes):
        t0 = s * per + 10.0 + 0.5 * slew
        lines.append(f"    meas tran te_{s} WHEN v(eoc)={vth:.3f} RISE=1 TD={t0:.3f}n")
        lines.append(f"    meas tran b3_{s} FIND v(q3) WHEN v(eoc)={vth:.3f} RISE=1 TD={t0:.3f}n")
        lines.append(f"    meas tran b2_{s} FIND v(q2) WHEN v(eoc)={vth:.3f} RISE=1 TD={t0:.3f}n")
        lines.append(f"    meas tran b1_{s} FIND v(q1) WHEN v(eoc)={vth:.3f} RISE=1 TD={t0:.3f}n")
        lines.append(f"    meas tran b0_{s} FIND v(q0) WHEN v(eoc)={vth:.3f} RISE=1 TD={t0:.3f}n")
        if s == 0:
            lines.append(f"    meas tran cf1 WHEN v(x1.clkb)={vth:.3f} FALL=1 TD={t0:.3f}n")
            lines.append(f"    meas tran cf2 WHEN v(x1.clkb)={vth:.3f} FALL=2 TD={t0:.3f}n")
            lines.append(f"    meas tran b2_99 WHEN v(x1.drv_b2)={vdd*0.99:.4f} RISE=1 TD={t0:.3f}n")
            lines.append(f"    meas tran b3_01 WHEN v(x1.drv_b3)={vdd*0.01:.4f} FALL=1 TD=cf1")
            lines.append("    let mb2 = (cf2 - b2_99) * 1e12")
            lines.append("    let mb3 = (cf2 - b3_01) * 1e12")
            lines.append("    echo FF_SETTLE $&trial $&mb2 $&mb3")
        lines.append(f"    echo COL_MC $&trial {k} $&te_{s} $&b3_{s} $&b2_{s} $&b1_{s} $&b0_{s}")
    lines.append("    destroy all")
    lines.append("    let trial = trial + 1")
    lines.append("  end")
    lines.append("  quit")
    lines.append(".endc")
    lines.append(".end")

    open(deck, "w", newline="\n").write("\n".join(lines) + "\n")
    env = dict(os.environ, OMP_NUM_THREADS="1")
    subprocess.run(["/foss/tools/bin/ngspice", "-b", "-o", log, deck],
                   cwd=wdir, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    txt = open(log).read() if os.path.exists(log) else ""
    passed = total = 0
    max_t = 0.0
    b2s, b3s, fails = [], [], []
    for m in re.finditer(r"COL_MC\s+(\d+)\s+(\d+)\s+([-\d.eE+]+)\s+([-\d.eE+]+)\s+([-\d.eE+]+)\s+([-\d.eE+]+)\s+([-\d.eE+]+)", txt):
        tr, k = int(m.group(1)), int(m.group(2))
        te, b3, b2, b1, b0 = [float(m.group(i)) for i in range(3, 8)]
        slot = codes.index(k)
        te_ns = te * 1e9 - (slot * per + 10.0 + 0.5 * slew)
        code = (1 if b3 > vth else 0) * 8 + (1 if b2 > vth else 0) * 4 + (1 if b1 > vth else 0) * 2 + (1 if b0 > vth else 0)
        total += 1
        max_t = max(max_t, te_ns)
        if code == k:
            passed += 1
        else:
            fails.append((seed, tr, k, code, te_ns))
    for m in re.finditer(r"FF_SETTLE\s+\d+\s+([-\d.eE+]+)\s+([-\d.eE+]+)", txt):
        b2s.append(float(m.group(1)))
        b3s.append(float(m.group(2)))
    return passed, total, max_t, b2s, b3s, fails


def main():
    pins = get_top_pins(COL_RCPEX)
    jobs = [(8300 + w, 2, pins) for w in range(7)]  # 14 trials x 2 codes = 28 conversions
    tp = tn = 0
    mt = 0.0
    all_b2, all_b3, all_f = [], [], []
    with concurrent.futures.ThreadPoolExecutor(max_workers=7) as ex:
        for p, n, m, b2, b3, fl in ex.map(run_worker, jobs):
            tp += p; tn += n; mt = max(mt, m)
            all_b2.extend(b2); all_b3.extend(b3); all_f.extend(fl)
    def stats(xs):
        mu = sum(xs) / len(xs)
        sd = math.sqrt(sum((x - mu) ** 2 for x in xs) / (len(xs) - 1)) if len(xs) > 1 else 0.0
        return mu, sd, min(xs), max(xs)
    b2_mu, b2_sd, b2_min, b2_max = stats(all_b2)
    b3_mu, b3_sd, b3_min, b3_max = stats(all_b3)
    print(f"col_rcpex_ff_mm : {tp}/{tn} ({100.0*tp/tn if tn else 0:.2f}%) PASS | max t_EOC = {mt:.2f} ns | fails = {len(all_f)}")
    print(f"  B2_99% margin (n={len(all_b2)}): mean={b2_mu:+.1f} ps, sigma={b2_sd:.1f} ps, min={b2_min:+.1f} ps, max={b2_max:+.1f} ps")
    print(f"  B3_01% margin (n={len(all_b3)}): mean={b3_mu:+.1f} ps, sigma={b3_sd:.1f} ps, min={b3_min:+.1f} ps, max={b3_max:+.1f} ps")


if __name__ == "__main__":
    main()
