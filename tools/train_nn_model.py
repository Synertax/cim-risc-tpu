#!/usr/bin/env python3
"""Train a custom 2-layer MLP (16 -> 16 GELU -> 16) on an 8-class 4x4 pattern dataset,
quantize weights/biases/inputs to INT8 + Q8.8 fixed point, and export EXT_MEM hex
and FP32/INT8 golden references for the CIM-RISC TPU RTL benchmark.
"""
import json
import math
import os
import random

CLASS_NAMES = [
    'H-Bars', 'V-Bars', 'Cross', 'Box', 'Diag-/', 'Diag-\\', 'Corners', 'Checker'
]

# 8 canonical 4x4 visual patterns (flattened row-major, 16 pixels in {-1.0, +1.0})
BASE_PATTERNS = [
    # 0: H-Bars (rows 0, 2)
    [ 1, 1, 1, 1,  -1,-1,-1,-1,   1, 1, 1, 1,  -1,-1,-1,-1],
    # 1: V-Bars (cols 0, 2)
    [ 1,-1, 1,-1,   1,-1, 1,-1,   1,-1, 1,-1,   1,-1, 1,-1],
    # 2: Cross (+)
    [-1, 1, 1,-1,   1, 1, 1, 1,   1, 1, 1, 1,  -1, 1, 1,-1],
    # 3: Hollow Box
    [ 1, 1, 1, 1,   1,-1,-1, 1,   1,-1,-1, 1,   1, 1, 1, 1],
    # 4: Diag-/
    [-1,-1,-1, 1,  -1,-1, 1,-1,  -1, 1,-1,-1,   1,-1,-1,-1],
    # 5: Diag-\
    [ 1,-1,-1,-1,  -1, 1,-1,-1,  -1,-1, 1,-1,  -1,-1,-1, 1],
    # 6: Corners
    [ 1,-1,-1, 1,  -1,-1,-1,-1,  -1,-1,-1,-1,   1,-1,-1, 1],
    # 7: Checkerboard
    [ 1,-1, 1,-1,  -1, 1,-1, 1,   1,-1, 1,-1,  -1, 1,-1, 1],
]


def hard_gelu_and_grad(z):
    """Exact FP32 equivalent of RTL SFU_GELU (Q8.8 hard-sigmoid approx)."""
    zg = 1.625 * z
    s_raw = 0.5 + 0.25 * zg
    if s_raw <= 0.0:
        return 0.0, 0.0
    if s_raw >= 1.0:
        return z, 1.0
    # y = z * (0.5 + 0.40625 * z) -> dy/dz = 0.5 + 0.8125 * z
    return z * s_raw, 0.5 + 0.8125 * z


def softmax_fp32(logits):
    m = max(logits)
    exps = [math.exp(v - m) for v in logits]
    s = sum(exps)
    return [e / s for e in exps]


def make_dataset(n_per_class, rng, noise_std=0.22):
    xs, ys = [], []
    for cls in range(8):
        base = BASE_PATTERNS[cls]
        for k in range(n_per_class):
            vec = [max(-1.5, min(1.5, b + rng.gauss(0.0, noise_std))) for b in base]
            xs.append(vec)
            ys.append(cls)
    return xs, ys


def clamp_i8(v):
    return max(-127, min(127, int(round(v))))


def pack4_i8(vals4):
    w = 0
    for k, v in enumerate(vals4):
        w |= (v & 0xFF) << (8 * k)
    return w


def main():
    rng = random.Random(42)
    x_train, y_train = make_dataset(24, rng, noise_std=0.24)
    # 16 held-out test samples (2 per class, deterministic noisy patterns)
    rng_test = random.Random(2026)
    x_test, y_test = [], []
    for cls in range(8):
        for rep in range(2):
            noise = 0.18 if rep == 0 else 0.30
            vec = [max(-1.4, min(1.4, b + rng_test.gauss(0.0, noise))) for b in BASE_PATTERNS[cls]]
            x_test.append(vec)
            y_test.append(cls)

    # Xavier-like init for 16 -> 16 -> 16
    W1 = [[rng.gauss(0.0, 0.25) for _ in range(16)] for _ in range(16)]
    b1 = [0.0] * 16
    W2 = [[rng.gauss(0.0, 0.25) for _ in range(16)] for _ in range(16)]
    b2 = [0.0] * 16

    lr = 0.04
    wd = 0.002
    for epoch in range(220):
        order = list(range(len(x_train)))
        rng.shuffle(order)
        for idx in order:
            x = x_train[idx]
            y = y_train[idx]
            # Forward
            z1 = [b1[c] + sum(x[r] * W1[r][c] for r in range(16)) for c in range(16)]
            h = []
            dh = []
            for z in z1:
                v, dv = hard_gelu_and_grad(z)
                h.append(v); dh.append(dv)
            logits16 = [b2[c] + sum(h[r] * W2[r][c] for r in range(16)) for c in range(16)]
            probs8 = softmax_fp32(logits16[:8])

            # Cross-entropy gradient on classes 0..7 (+ suppress aux outputs 8..15 mildly)
            dlog = [probs8[c] - (1.0 if c == y else 0.0) for c in range(8)] + [0.05 * logits16[c] for c in range(8, 16)]

            # Backprop W2, b2
            dh_err = [0.0] * 16
            for r in range(16):
                hr = h[r]
                for c in range(16):
                    dh_err[r] += dlog[c] * W2[r][c]
                    W2[r][c] -= lr * (hr * dlog[c] + wd * W2[r][c])
                    W2[r][c] = max(-0.98, min(0.98, W2[r][c]))
            for c in range(16):
                b2[c] -= lr * dlog[c]

            # Backprop W1, b1
            dz1 = [dh_err[c] * dh[c] for c in range(16)]
            for r in range(16):
                xr = x[r]
                for c in range(16):
                    W1[r][c] -= lr * (xr * dz1[c] + wd * W1[r][c])
                    W1[r][c] = max(-0.98, min(0.98, W1[r][c]))
            for c in range(16):
                b1[c] -= lr * dz1[c]

    # Quantize to RTL fixed point:
    #   X_q  = round(x * 64),   W1_q = round(W1 * 128)  -> acc1 >>> 5 is Q8.8 (* 256)
    #   b1_q = round(b1 * 256)                          -> Q8.8
    #   H_q  = clamp_i8(gelu_q8 >>> 4)                  -> scale 16 (range +/-7.9; |H| peaks at 5.35, so nothing clips)
    #   W2_q = round(W2 * 128), b2_q = round(b2 * 256)  -> acc2 >>> 3 + b2_q is Q8.8 (* 256)
    W1_q = [[clamp_i8(W1[r][c] * 128.0) for c in range(16)] for r in range(16)]
    b1_q = [int(round(b1[c] * 256.0)) for c in range(16)]
    W2_q = [[clamp_i8(W2[r][c] * 128.0) for c in range(16)] for r in range(16)]
    b2_q = [int(round(b2[c] * 256.0)) for c in range(16)]
    X_q  = [[clamp_i8(x_test[s][r] * 64.0) for r in range(16)] for s in range(16)]

    fp32_logits = []
    fp32_preds = []
    int8_logits = []
    int8_preds = []
    for s in range(16):
        # FP32 forward
        x = x_test[s]
        z1 = [b1[c] + sum(x[r] * W1[r][c] for r in range(16)) for c in range(16)]
        h = [hard_gelu_and_grad(z)[0] for z in z1]
        log_f = [b2[c] + sum(h[r] * W2[r][c] for r in range(16)) for c in range(16)]
        fp32_logits.append(log_f)
        fp32_preds.append(max(range(8), key=lambda k: log_f[k]))

        # Bit-exact RTL INT8 forward
        acc1 = [sum(X_q[s][r] * W1_q[r][c] for r in range(16)) for c in range(16)]
        pre1 = [(acc1[c] >> 5) + b1_q[c] for c in range(16)]
        hq = []
        for a in pre1:
            z = a + (a >> 1) + (a >> 3)
            sig = max(0, min(256, 128 + (z >> 2)))
            g_q8 = (a * sig) >> 8
            rq = max(-128, min(127, g_q8 >> 4))
            hq.append(rq)
        acc2 = [sum(hq[r] * W2_q[r][c] for r in range(16)) for c in range(16)]
        log_q = [(acc2[c] >> 3) + b2_q[c] for c in range(16)]
        int8_logits.append(log_q)
        int8_preds.append(max(range(8), key=lambda k: log_q[k]))

    fp32_acc = sum(int(fp32_preds[i] == y_test[i]) for i in range(16)) / 16.0 * 100.0
    int8_acc = sum(int(int8_preds[i] == y_test[i]) for i in range(16)) / 16.0 * 100.0
    print(f'Trained 16->16->16 MLP | FP32 Test Acc: {fp32_acc:.1f}% | INT8 Exact Acc: {int8_acc:.1f}%')

    # Build 4096-word EXT_MEM image:
    #   0x1000_0000 (word   0.. 63): W1 (16 rows x 4 words)
    #   0x1000_0100 (word  64.. 79): b1 (16 words, int32 Q8.8)
    #   0x1000_0140 (word  80..143): W2 (16 rows x 4 words)
    #   0x1000_0240 (word 144..159): b2 (16 words, int32 Q8.8)
    #   0x1000_0400 (word 256..319): X_test[0..15] (16 samples x 4 words)
    ext = [0] * 4096
    for r in range(16):
        for g in range(4):
            ext[r * 4 + g] = pack4_i8(W1_q[r][4 * g : 4 * g + 4])
            ext[80 + r * 4 + g] = pack4_i8(W2_q[r][4 * g : 4 * g + 4])
    for c in range(16):
        ext[64 + c] = b1_q[c] & 0xFFFFFFFF
        ext[144 + c] = b2_q[c] & 0xFFFFFFFF
    for s in range(16):
        for g in range(4):
            ext[256 + s * 4 + g] = pack4_i8(X_q[s][4 * g : 4 * g + 4])

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    sim_dir = os.path.join(root, 'sim')
    os.makedirs(sim_dir, exist_ok=True)
    hex_path = os.path.join(sim_dir, 'nn_ext.hex')
    with open(hex_path, 'w', encoding='utf-8') as f:
        for w in ext:
            f.write(f'{w:08x}\n')

    golden_path = os.path.join(sim_dir, 'nn_golden.json')
    json.dump({
        'class_names': CLASS_NAMES,
        'y_test': y_test,
        'fp32_preds': fp32_preds,
        'int8_preds': int8_preds,
        'fp32_logits': fp32_logits,
        'int8_logits': int8_logits,
        'fp32_softmax_s0': softmax_fp32(fp32_logits[0][:8]),
    }, open(golden_path, 'w', encoding='utf-8'), indent=2)
    print(f'Wrote {hex_path} and {golden_path}')


if __name__ == '__main__':
    main()
