#!/usr/bin/env python3
"""Draw the expected-vs-actual charts used in docs/05_results.md.

Usage:
    python3 tools/plot_results.py results/analog docs/img/results

Reads the CSVs written by tools/extract_analog_results.py.
"""
import csv
import os
import statistics as st
import sys
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

# reference categorical palette (slots 1-3) + text inks
BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 10, "axes.edgecolor": INK2,
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.8,
    "legend.frameon": False, "figure.dpi": 150,
})


def load(path):
    return list(csv.DictReader(open(path)))


def fit(xs, ys):
    mx, my = st.mean(xs), st.mean(ys)
    a = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sum((x - mx) ** 2 for x in xs)
    return a, my - a * mx


def transfer(rows, out):
    series = [("schematic", "tt_27C_1v80", BLUE, "Schematic, tt 27 °C 1.80 V"),
              ("post-layout RC-PEX", "tt_27C_1v80", ORANGE, "Post-layout (R+C extracted), tt"),
              ("schematic", "ss_100C_1v60", AQUA, "Schematic, ss 100 °C 1.60 V")]
    fig, ax = plt.subplots(figsize=(7.2, 4.2))
    ax.axvspan(-0.5, 8.5, color="#f2f2f2", zorder=0, lw=0)
    ax.text(4, 1.12, "WFS operating range (k = 0…8)", ha="center", color=INK2, fontsize=9)
    stats = []
    for view, corner, col, label in series:
        pts = sorted((int(r["k"]), float(r["v_cbl"])) for r in rows
                     if r["view"] == view and r["corner"] == corner)
        if not pts:
            continue
        ks, vs = zip(*pts)
        inr = [(k, v) for k, v in pts if k <= 8]
        a, b = fit(*zip(*inr))
        inl = max(abs(v - (a * k + b)) / a for k, v in inr)
        stats.append((label, a * 1e3, inl))
        ax.plot([0, max(ks)], [b, a * max(ks) + b], ls=(0, (4, 3)), lw=1, color=col, alpha=0.7)
        ax.plot(ks, vs, "o-", ms=5, lw=2, color=col, label=label,
                markeredgecolor="white", markeredgewidth=1.2)
    ax.set_xlabel("k = number of rows with ACT·W = 1 (ideal analog count)")
    ax.set_ylabel("Summing-line voltage V_CBL (V)")
    ax.set_xticks(range(16))
    ax.set_title("Column transfer: measured V_CBL (dots) vs ideal straight line (dashed)",
                 loc="left", fontsize=11, color=INK)
    ax.legend(loc="lower right", fontsize=8.5)
    fig.tight_layout()
    fig.savefig(os.path.join(out, "column_transfer.png"))
    plt.close(fig)
    return stats


def codes(rows, out):
    fig, ax = plt.subplots(figsize=(7.2, 4.0))
    ax.plot([0, 15], [0, 15], color=INK2, lw=1, ls=(0, (4, 3)), label="Expected: code = k")
    groups = [("schematic", "tt_27C_1v80", BLUE, "o", "Schematic tt"),
              ("schematic", "ss_100C_1v60", AQUA, "s", "Schematic ss"),
              ("post-layout RC-PEX", "tt_27C_1v80", ORANGE, "D", "Post-layout tt"),
              ("post-layout RC-PEX", "ff_m40C_1v95", "#6a4ce2", "^", "Post-layout ff")]
    for gi, (view, corner, col, mk, label) in enumerate(groups):
        dx = (gi - 1.5) * 0.14
        ok = [(int(r["k"]) + dx, int(r["code"])) for r in rows if r["view"] == view
              and r["corner"] == corner and r["code"] not in ("", None) and r["eoc"] == "True"]
        bad = [int(r["k"]) + dx for r in rows if r["view"] == view and r["corner"] == corner and r["eoc"] != "True"]
        if ok:
            ax.scatter(*zip(*ok), s=40, marker=mk, color=col, label=label, edgecolor="white", lw=1, zorder=3)
        if bad:
            ax.scatter(bad, [-1] * len(bad), s=40, marker="x", color=col, zorder=3)
    ax.axvspan(-0.5, 8.5, color="#f2f2f2", zorder=0, lw=0)
    ax.text(13.5, -0.4, "× = no end-of-conversion\n(outside WFS range, by design)", ha="center",
            va="bottom", fontsize=8.5, color=INK2)
    ax.set_xticks(range(16))
    ax.set_yticks(range(-1, 16, 2))
    ax.set_xlabel("k (ideal count)")
    ax.set_ylabel("4-bit ADC output code")
    ax.set_title("ADC code vs ideal count — every in-range conversion lands on the diagonal",
                 loc="left", fontsize=11, color=INK)
    ax.legend(loc="upper left", fontsize=8.5)
    fig.tight_layout()
    fig.savefig(os.path.join(out, "adc_codes.png"))
    plt.close(fig)


def comp_mc(rows, out):
    half_lsb = {"mc_tt_k1": 31.80, "mc_tt_k8": 31.80, "mc_ss_k1": 28.11, "mc_ss_k8": 28.11}
    g = defaultdict(list)
    for r in rows:
        g[r["set"]].append(float(r["vos_mv"]))
    fig, ax = plt.subplots(figsize=(7.2, 3.8))
    tt = g["mc_tt_k1"] + g["mc_tt_k8"]
    ss = g["mc_ss_k1"] + g["mc_ss_k8"]
    bins = [x * 1.5 - 33 for x in range(45)]
    ax.hist(tt, bins=bins, histtype="step", color=BLUE, lw=2, label=f"tt 27 °C (N={len(tt)})")
    ax.hist(ss, bins=bins, histtype="step", color=ORANGE, lw=2, label=f"ss 100 °C (N={len(ss)})")
    for x, col, txt in ((31.8, BLUE, "½ LSB tt\n31.8 mV"), (-31.8, BLUE, "½ LSB tt\n31.8 mV"),
                        (28.11, ORANGE, "½ LSB ss\n28.1 mV"), (-28.11, ORANGE, "½ LSB ss\n28.1 mV")):
        ax.axvline(x, color=col, lw=1.2, ls=(0, (4, 3)))
    ymax = ax.get_ylim()[1]
    ax.text(27.5, ymax * 0.55, "½ LSB\nss 28.1 mV", ha="right", fontsize=8.5, color=INK2)
    ax.text(32.3, ymax * 0.55, "½ LSB\ntt 31.8 mV", ha="left", fontsize=8.5, color=INK2)
    ax.set_xlim(-36, 40)
    ax.set_xlabel("Comparator input offset V_os (mV), post-layout RC-extracted, with mismatch")
    ax.set_ylabel("Trials")
    ax.set_title("Comparator offset Monte Carlo vs the ±½ LSB budget", loc="left", fontsize=11, color=INK)
    ax.legend(loc="upper left", fontsize=8.5, bbox_to_anchor=(0.06, 1))
    fig.tight_layout()
    fig.savefig(os.path.join(out, "comparator_mc.png"))
    plt.close(fig)
    res = {}
    for k, v in g.items():
        mu, sd = st.mean(v), st.stdev(v)
        res[k] = (len(v), mu, sd, half_lsb[k], (half_lsb[k] - abs(mu)) / sd, max(abs(x) for x in v))
    return res


def main():
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    col = load(os.path.join(src, "column_transfer.csv"))
    for s in transfer(col, out):
        print("transfer: %-36s slope=%.2f mV/count  INL(k<=8)=%.3f LSB" % s)
    codes(col, out)
    for k, (n, mu, sd, h, m, mx) in sorted(comp_mc(load(os.path.join(src, "comparator_mc.csv")), out).items()):
        print(f"comp_mc: {k:9s} N={n} mu={mu:+.2f} mV sigma={sd:.2f} mV half_lsb={h} margin={m:.1f} sigma worst={mx:.1f} mV")


if __name__ == "__main__":
    main()
