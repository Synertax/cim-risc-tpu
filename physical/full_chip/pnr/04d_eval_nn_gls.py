#!/usr/bin/env python3
"""Evaluate zero-RTL post-route NN benchmark GLS (work_v3/nn_gls_out.json)
against golden RTL (sim/nn_rtl_out.json) and FP32 reference (sim/nn_golden.json).
"""
import json
import math
import os
import sys


def metrics(ref_logits, gls_logits_q8, y_true, scale=256.0):
    n_samples = len(y_true)
    top1 = 0
    agree_fp = 0
    sq_err = 0.0
    sq_ref = 0.0
    cos_sum = 0.0
    for s in range(n_samples):
        ref = ref_logits[s][:8]
        gls = [v / scale for v in gls_logits_q8[s][:8]]
        p_ref = max(range(8), key=lambda k: ref[k])
        p_gls = max(range(8), key=lambda k: gls[k])
        if p_gls == y_true[s]:
            top1 += 1
        if p_gls == p_ref:
            agree_fp += 1
        for a, b in zip(ref, gls):
            sq_err += (a - b) ** 2
            sq_ref += a ** 2
        dot = sum(a * b for a, b in zip(ref, gls))
        na = math.sqrt(sum(a * a for a in ref)) or 1e-12
        nb = math.sqrt(sum(b * b for b in gls)) or 1e-12
        cos_sum += dot / (na * nb)
    rmse = math.sqrt(sq_err / (n_samples * 8))
    sqnr = 10.0 * math.log10(sq_ref / max(sq_err, 1e-12))
    return {
        "top1_pct": 100.0 * top1 / n_samples,
        "top1_hits": top1,
        "agree_pct": 100.0 * agree_fp / n_samples,
        "rmse": rmse,
        "cos": cos_sum / n_samples,
        "sqnr_db": sqnr,
    }


def main():
    pnr = os.path.dirname(os.path.abspath(__file__))
    proj = os.path.abspath(os.path.join(pnr, "..", "..", ".."))
    gold = json.load(open(os.path.join(proj, "sim", "nn_golden.json"), encoding="utf-8"))
    rtl = json.load(open(os.path.join(proj, "sim", "nn_rtl_out.json"), encoding="utf-8"))
    gls = json.load(open(os.path.join(pnr, "work_v3", "nn_gls_out.json"), encoding="utf-8"))

    y_true = gold["y_test"]
    fp_logs = gold["fp32_logits"]

    m_ex = metrics(fp_logs, gls["exact_logits"], y_true)
    m_s5 = metrics(fp_logs, gls["sar5_wfs_logits"], y_true)

    sm_fp = gold["fp32_softmax_s0"]
    sm_gls = [v / 32768.0 for v in gls["rtl_softmax_s0"]]
    sm_mae = sum(abs(a - b) for a, b in zip(sm_fp, sm_gls)) / 8.0

    print("=== ZERO-RTL POST-ROUTE NN BENCHMARK EVALUATION ===")
    for label, m in [
        ("GLS Exact INT8 CIM", m_ex),
        ("GLS 5b WFS Phys Bank + ZSkip", m_s5),
    ]:
        print(
            f"{label:30s}: Top-1={m['top1_hits']:2d}/16 ({m['top1_pct']:5.1f}%) "
            f"| FP32_Agree={m['agree_pct']:5.1f}% | RMSE={m['rmse']:.4f} "
            f"| CosSim={m['cos']:.4f} | SQNR={m['sqnr_db']:.2f} dB"
        )
    print(f"GLS SFU Softmax S0 MAE={sm_mae:.4f} (gls={gls['rtl_softmax_s0']})")
    print(f"GLS WFS 5b cycles (L1+L2)={gls['cycles']['sar5_wfs_l1'] + gls['cycles']['sar5_wfs_l2']} vs RTL={rtl['cycles']['sar5_wfs_l1'] + rtl['cycles']['sar5_wfs_l2']}")

    failures = []
    for k in ("exact_logits", "sar5_wfs_logits", "rtl_softmax_s0"):
        if gls[k] != rtl[k]:
            failures.append(f"Bit-exact mismatch vs sim/nn_rtl_out.json on '{k}'!")
    if gls["sar5_wfs_logits"] != gls["exact_logits"]:
        failures.append("GLS sar5_wfs_logits != GLS exact_logits!")
    for label, m in [("GLS Exact", m_ex), ("GLS WFS5b", m_s5)]:
        if m["top1_pct"] < 100.0:
            failures.append(f"{label}: top1_pct={m['top1_pct']:.1f}% < 100%")
        if m["agree_pct"] < 100.0:
            failures.append(f"{label}: agree_pct={m['agree_pct']:.1f}% < 100%")
        if m["cos"] < 0.94:
            failures.append(f"{label}: cos={m['cos']:.4f} < 0.94")
    if sm_mae > 0.05:
        failures.append(f"Softmax MAE={sm_mae:.4f} > 0.05")

    if failures:
        print("FAIL:")
        for f in failures:
            print("  -", f)
        sys.exit(1)

    print("NN_GOLDEN_CHECK PASSED (GLS Exact, WFS5b Phys Bank, SFU Softmax 100% bit-exact vs RTL & 100% Top-1 vs FP32!)")


if __name__ == "__main__":
    main()
