#!/usr/bin/env python3
"""Evaluate RTL neural network accuracy (vs. FP32 golden) and compare
preloaded-weight CIM TPU performance & energy against a normal GPU at 16x16
and desktop scales.
"""
import argparse
import json
import math
import os
import sys


def metrics(ref_logits, rtl_logits_q8, y_true, scale=256.0):
    n_samples = len(y_true)
    top1 = 0
    agree_fp = 0
    sq_err = 0.0
    sq_ref = 0.0
    cos_sum = 0.0
    for s in range(n_samples):
        ref = ref_logits[s][:8]
        rtl = [v / scale for v in rtl_logits_q8[s][:8]]
        p_ref = max(range(8), key=lambda k: ref[k])
        p_rtl = max(range(8), key=lambda k: rtl[k])
        if p_rtl == y_true[s]:
            top1 += 1
        if p_rtl == p_ref:
            agree_fp += 1
        for a, b in zip(ref, rtl):
            sq_err += (a - b) ** 2
            sq_ref += a ** 2
        dot = sum(a * b for a, b in zip(ref, rtl))
        na = math.sqrt(sum(a * a for a in ref)) or 1e-12
        nb = math.sqrt(sum(b * b for b in rtl)) or 1e-12
        cos_sum += dot / (na * nb)
    rmse = math.sqrt(sq_err / (n_samples * 8))
    sqnr = 10.0 * math.log10(sq_ref / max(sq_err, 1e-12))
    return {
        'top1_pct': 100.0 * top1 / n_samples,
        'top1_hits': top1,
        'agree_pct': 100.0 * agree_fp / n_samples,
        'rmse': rmse,
        'cos': cos_sum / n_samples,
        'sqnr_db': sqnr,
    }


def main():
    parser = argparse.ArgumentParser(description='Evaluate RTL NN accuracy vs FP32 golden.')
    parser.add_argument('--check', action='store_true',
                        help='Enforce pass/fail accuracy thresholds against sim/nn_golden.json.')
    args = parser.parse_args()

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    gold = json.load(open(os.path.join(root, 'sim', 'nn_golden.json'), encoding='utf-8'))
    rtl = json.load(open(os.path.join(root, 'sim', 'nn_rtl_out.json'), encoding='utf-8'))

    y_true = gold['y_test']
    fp_logs = gold['fp32_logits']
    names = gold['class_names']

    m_fp = metrics(fp_logs, [[v * 256.0 for v in row] for row in fp_logs], y_true)
    m_ex = metrics(fp_logs, rtl['exact_logits'], y_true)
    m_s5 = metrics(fp_logs, rtl['sar5_wfs_logits'], y_true)
    m_s6 = metrics(fp_logs, rtl['sar6_logits'], y_true)
    m_s10 = metrics(fp_logs, rtl['sar10_logits'], y_true)

    print('====================================================================================')
    print('1. ACCURACY & SIGNAL QUALITY vs. FP32 EXPECTED OUTPUTS (16-Sample 8-Class Pattern Net)')
    print('====================================================================================')
    print(f'{"Execution Mode":34s} | {"Top-1 Acc":11s} | {"FP32 Agree":10s} | {"Logit RMSE":10s} | {"CosSim":7s} | {"SQNR":8s}')
    print('-' * 88)
    for label, m in [
        ('FP32 Golden Reference', m_fp),
        ('RTL Exact INT8 CIM', m_ex),
        ('RTL 5b WFS pMOS SAR + ZeroSkip', m_s5),
        ('RTL 6b SAR (1b-SRAM+1C Cal)', m_s6),
        ('RTL 10b SAR (Lumped Cal)', m_s10),
    ]:
        sq = 'inf' if m['sqnr_db'] > 90 else f"{m['sqnr_db']:.1f} dB"
        print(f'{label:34s} | {m["top1_hits"]:2d}/16 ({m["top1_pct"]:5.1f}%) | {m["agree_pct"]:6.1f}%   | {m["rmse"]:10.4f} | {m["cos"]:7.4f} | {sq:>8s}')

    # Softmax Sample 0 comparison
    sm_fp = gold['fp32_softmax_s0']
    sm_rtl = [v / 32768.0 for v in rtl['rtl_softmax_s0']]
    sm_mae = sum(abs(a - b) for a, b in zip(sm_fp, sm_rtl)) / 8.0
    print(f'\nSample 0 Softmax (SFU vs FP32): true={names[y_true[0]]}, FP32 P[true]={sm_fp[y_true[0]]:.4f}, '
          f'RTL SFU P[true]={sm_rtl[y_true[0]]:.4f}, mean abs prob err={sm_mae:.4f}')

    print('\nSample-by-sample predictions (first 8 / hardest noisy rep):')
    print(f'{"S":>2s} {"True":8s} | {"FP32":8s} {"Exact":8s} {"WFS5b":8s} {"SAR6":8s} {"SAR10":8s} | {"FP_Logit":>8s} {"Ex_Log":>8s} {"W5_Log":>8s}')
    for s in range(1, 16, 2):
        pf = max(range(8), key=lambda k: fp_logs[s][k])
        pe = max(range(8), key=lambda k: rtl['exact_logits'][s][k])
        p5 = max(range(8), key=lambda k: rtl['sar5_wfs_logits'][s][k])
        p6 = max(range(8), key=lambda k: rtl['sar6_logits'][s][k])
        p10 = max(range(8), key=lambda k: rtl['sar10_logits'][s][k])
        yt = y_true[s]
        print(f'{s:2d} {names[yt]:8s} | {names[pf]:8s} {names[pe]:8s} {names[p5]:8s} {names[p6]:8s} {names[p10]:8s} | '
              f'{fp_logs[s][yt]:8.2f} {rtl["exact_logits"][s][yt]/256:8.2f} {rtl["sar5_wfs_logits"][s][yt]/256:8.2f}')

    # 2. Preloaded-weight Performance & Energy Comparison vs. GPU
    # Workload per inference (2 layers x 16x16 int8 GEMV = 512 MACs = 1024 Ops)
    cyc = rtl['cycles']
    # Measured RTL cycles per sample (preloaded weights):
    c_ex = (cyc['exact_l1'] + cyc['exact_l2']) / 16.0
    c_s5 = (cyc['sar5_wfs_l1'] + cyc['sar5_wfs_l2']) / 16.0
    c_s6 = (cyc['sar6_l1'] + cyc['sar6_l2']) / 16.0
    c_s10 = (cyc['sar10_l1'] + cyc['sar10_l2']) / 16.0
    wfs_planes_per_inf = rtl.get('wfs_sar_starts', 2048) / 16.0

    # Real silicon timing estimates anchored to 100 MHz RISC core + sky130A SAR_ADC
    # 5b pMOS SAR conv = 10 ns (100 MS/s, 32 Cu); 6b SAR = 20 ns (50 MS/s); 10b SAR = 40 ns (25 MS/s)
    t_rtl_ex_us = c_ex * 0.01          # 10 ns/cyc
    t_rtl_s5_us = c_s5 * 0.01          # conv=1 -> 10 ns/conv = 100 MS/s + bit-plane zero-skip!
    t_rtl_s6_us = c_s6 * 0.01          # conv=2 -> 20 ns/conv = 50 MS/s
    t_rtl_s10_us = c_s10 * 0.01        # conv=4 -> 40 ns/conv = 25 MS/s

    # Energy estimates (sky130A: 10b SAR 14.4 pJ/conv, 6b SAR ~5 pJ/conv, 5b pMOS WFS SAR ~1.5 pJ/conv
    # because CDAC is 32x smaller + <=VDD/2 swing + zero-skipped planes skip ADC completely!):
    e_s5_nj  = (wfs_planes_per_inf * 16 * 0.0015) + (t_rtl_s5_us * 0.5)
    e_s10_nj = (2 * 8 * 16 * 0.0144) + (t_rtl_s10_us * 0.5)   # 256 ADC convs @ 14.4 pJ + digital
    e_s6_nj  = (2 * 64 * 16 * 0.005) + (t_rtl_s6_us * 0.5)    # 2048 6b ADC convs @ 5 pJ + digital

    print('\n====================================================================================')
    print('2. PRELOADED-WEIGHT PERFORMANCE & ENERGY COMPARISON (2-Layer 16x16 MLP, 1024 Ops/Inf)')
    print('====================================================================================')
    print(f'Measured RTL cycles/inf (W1/W2 preloaded): Exact={c_ex:.1f} | WFS5b+ZSkip={c_s5:.1f} ({wfs_planes_per_inf:.1f}/128 planes active) | SAR6={c_s6:.1f} | SAR10={c_s10:.1f}')
    print(f'{"Platform (16x16 Workload, Batch=1)":40s} | {"Latency/Inf":11s} | {"Throughput":11s} | {"Energy/Inf":10s} | {"Eff (TOPS/W)":12s}')
    print('-' * 94)
    rows = [
        ('CIM-TPU (RTL Exact @ 100 MHz, 130nm)',      f'{t_rtl_ex_us:.2f} us',  f'{1024/(t_rtl_ex_us*1e3):.2f} GOPS', '~1.0 nJ',  '~1.0 TOPS/W'),
        ('CIM-TPU (5b WFS pMOS+ZSkip @100MS/s)',      f'{t_rtl_s5_us:.2f} us',  f'{1024/(t_rtl_s5_us*1e3):.2f} GOPS', f'{e_s5_nj:.2f} nJ', f'{1.024/e_s5_nj:.2f} TOPS/W'),
        ('CIM-TPU (6b SAR 1b-SRAM @ 50MS/s, 130nm)',  f'{t_rtl_s6_us:.2f} us',  f'{1024/(t_rtl_s6_us*1e3):.2f} GOPS', f'{e_s6_nj:.2f} nJ', f'{1.024/e_s6_nj:.2f} TOPS/W'),
        ('CIM-TPU (10b SAR v11a @ 25MS/s, 130nm)',    f'{t_rtl_s10_us:.2f} us', f'{1024/(t_rtl_s10_us*1e3):.2f} GOPS',f'{e_s10_nj:.2f} nJ',f'{1.024/e_s10_nj:.2f} TOPS/W'),
        ('Iso-Scale 16x16 GPU Slice (1.5GHz, 7nm)',   '~0.15-0.40us*',          '~2.5-6.8GOPS', '~20-60 nJ*', '~0.02-0.05*',),
        ('Edge GPU (Jetson-class, B=1, ~10 W)',       '~8-20 us**',             '~0.05 GOPS',   '~80,000 nJ', '~0.00001**'),
        ('Desktop GPU (RTX-class, B=1, ~80 W idle)',  '~10-25 us**',            '~0.04 GOPS',   '~800,000nJ', '~0.000001**'),
        ('Desktop GPU (Batched B=4096 INT8 Tensor)',  '~0.001 us/inf',          '~660 TOPS',    '~0.7 nJ',    '~1.5 TOPS/W'),
    ]
    for p, lat, thr, eng, eff in rows:
        print(f'{p:40s} | {lat:>11s} | {thr:>11s} | {eng:>10s} | {eff:>12s}')
    print('*Iso-scale GPU slice must still read 512 B weights from SRAM/L1 per layer unless register-pinned.')
    print('**Real GPUs at Batch=1 on 16x16 tiny models are 100% kernel-launch + DRAM-latency bound (~5-20 us),')
    print('  whereas weight-stationary CIM executes directly in-memory with sub-10 nJ/inference.')

    if args.check:
        failures = []
        for label, m in [
            ('RTL Exact INT8 CIM', m_ex),
            ('RTL 5b WFS pMOS SAR + ZeroSkip', m_s5),
            ('RTL 6b SAR (1b-SRAM+1C Cal)', m_s6),
            ('RTL 10b SAR (Lumped Cal)', m_s10),
        ]:
            if m['top1_pct'] < 100.0:
                failures.append(f"{label}: top1_pct={m['top1_pct']:.1f}% < 100.0%")
            if m['agree_pct'] < 100.0:
                failures.append(f"{label}: agree_pct={m['agree_pct']:.1f}% < 100.0%")
            if m['cos'] < 0.94:
                failures.append(f"{label}: cos={m['cos']:.4f} < 0.94")
        if rtl['sar5_wfs_logits'] != rtl['exact_logits']:
            failures.append("RTL 5b WFS pMOS SAR + ZeroSkip logits diverged from Exact INT8 CIM!")
        if sm_mae > 0.05:
            failures.append(f"Sample 0 Softmax MAE={sm_mae:.4f} > 0.05")
        if failures:
            print("\nFAIL: NN GOLDEN ACCURACY CHECK FAILED:")
            for f in failures:
                print("  -", f)
            sys.exit(1)
        print("\nNN_GOLDEN_CHECK PASSED (Exact/WFS5b+ZSkip/SAR6/SAR10 Top-1=100%, WFS5b bit-exact==Exact, CosSim>=0.94)")


if __name__ == '__main__':
    main()
