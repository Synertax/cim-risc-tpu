# 1 · Theory of operation

This page explains *why* the chip is built the way it is, starting from the basic problem and ending with the math the analog column actually performs. If you only read one design doc, read this one.

- [1.1 The problem: moving weights costs more than multiplying them](#11-the-problem)
- [1.2 Compute-in-memory in one picture](#12-compute-in-memory-in-one-picture)
- [1.3 The charge-domain column: the actual physics](#13-the-charge-domain-column)
- [1.4 Reading the answer: a 4-bit SAR ADC matched to the column](#14-reading-the-answer-the-sar-adc)
- [1.5 Bit-serial processing: getting INT8 out of 1-bit hardware](#15-bit-serial-processing)
- [1.6 Weight-flip storage (WFS): keeping every count in range](#16-weight-flip-storage-wfs)
- [1.7 Zero-skipping](#17-zero-skipping)
- [1.8 How the CPU drives all this](#18-how-the-cpu-drives-it)
- [1.9 Expected numbers you can derive by hand](#19-expected-numbers-derived-by-hand)

---

## 1.1 The problem

A neural-network layer is mostly matrix-vector multiplication: `y = W · x`. In a conventional accelerator each weight is read out of SRAM, sent across a bus to a multiplier, multiplied, and accumulated. In older and mid-size process nodes, **reading and moving the weight costs far more energy than the multiply itself.**

Compute-in-memory (CIM) removes most of that movement: the memory array that stores the weights *also* computes the products, and a whole column adds its products in a single analog step.

## 1.2 Compute-in-memory in one picture

<p align="center"><img src="img/cim_operation.svg" width="900" alt="How one CIM column computes a dot product"></p>

Each column of the 16 × 16 array holds 16 weight bits (one per row). Each row receives one activation bit. A cell contributes "1" only when **both** its weight bit and its activation bit are 1, so the column computes

```
k = Σ_{i=0..15}  ACT_i · W_i        (0 ≤ k ≤ 16)
```

which is a 1-bit dot product: a **popcount of an AND**. 16 columns do this in parallel, giving 256 one-bit multiply-accumulates per step.

## 1.3 The charge-domain column

Each cell (`cim_cell`) is an AND3 gate driving the bottom plate of a metal-oxide-metal (MOM) capacitor of `8·Cu`. All top plates are tied to one shared summing line, `CBL`.

```
DRV_i = ACT_i AND W_i AND PREB          (cell output: 0 V or VDD)
```

The column runs in two phases:

1. **Precharge (`PRE = 1`)** – `PRE_SW` grounds `CBL`, `PREB = 0` holds every bottom plate at 0 V. All capacitors are empty.
2. **Evaluate (`PRE = 0`)** – `PRE_SW` opens (CBL floats), `PREB` goes high. Every cell with `ACT·W = 1` pulls its bottom plate to VDD. Charge conservation on the floating `CBL` node gives

```
            8·Cu · k  +  4·Cu
V_CBL = VDD · ──────────────────          C_total = 16·8 Cu + 4 Cu + 76 Cu (dummy) = 208 Cu
                 C_total
```

The extra `4·Cu` is driven by `PREB` on every evaluation. It adds a fixed **+½ LSB offset**, so the ADC decision thresholds land halfway between codes instead of right on them. The 76 Cu dummy capacitors make the column's total capacitance exactly equal to the DAC's (next section).

So **V_CBL is a straight-line function of k**. With `VDD = 1.8 V` the hand estimate is one LSB = `1.8 × 8/208 = 69.2 mV`.

> **Why this is robust:** the result depends on a *ratio* of capacitors, not on their absolute value or on transistor currents. Capacitor ratios in the same layout match to well under 1 %, which is why charge-domain CIM is more accurate than current-domain CIM.

## 1.4 Reading the answer: the SAR ADC

Each column has its own 4-bit successive-approximation (SAR) ADC, made of three pieces:

| Block | Schematic | What it does |
|---|---|---|
| **CDAC** (`cim_cdac4`) | binary caps 64 / 32 / 16 / 8 Cu + 88 Cu dummy = 208 Cu | Produces `V_DAC = VDD · (Σ bit·weight)/208` with the **same total capacitance and the same unit cap as the column**. One DAC step (8 Cu) equals one column count. |
| **Comparator** (`cim_comp_p`) | 2-stage pMOS double-tail (Miyahara) latch | Decides `V_CBL > V_DAC`. pMOS input pair because the signal sits near ground (0.03 – 0.65 V). |
| **SAR logic** (`cim_sar_ctrl`) | asynchronous one-hot sequencer + capture flops | Self-timed: each comparator decision triggers the next trial, so there is **no high-speed clock**. Raises `EOC` when all 4 bits are resolved. |

Because the DAC and the column are built from the same unit capacitor with the same total, **any global error in Cu, parasitics, or VDD scales both sides equally and cancels in the comparison.** This is the most important design decision in the analog block, and the results page shows it working: the absolute LSB size moves by ±9 % between schematic and post-layout, but every code stays exact.

Binary search (MSB first): try `B3` (8 counts) → keep it if `V_CBL > V_DAC`, then `B2`, `B1`, `B0`. Four comparisons give `Q[3:0] = k`.

## 1.5 Bit-serial processing

The analog column natively does only 1-bit × 1-bit products. INT8 × INT8 is built from bit-planes:

```
x = −x7·2⁷ + Σ_{i=0..6} x_i·2^i            (two's complement activation)
w = −w7·2⁷ + Σ_{j=0..6} w_j·2^j            (two's complement weight)

y = Σ_rows w·x = Σ_i Σ_j  s_ij · 2^(i+j) · popcount( X_i AND W_j )
                         └─ sign: −1 if exactly one of i, j is 7, else +1
```

The array computes each `popcount(X_i AND W_j)` in one analog step (1 *plane*). Digital logic shifts and adds the 8 × 8 = **64 plane results**. Because each plane result is a small integer (0–16) read by an ADC that resolves every integer, the INT8 result is **bit-exact** – no analog error survives into the accumulator.

Precision modes (`cim.cfg prec_mode`) change the number of planes: INT8×INT8 = 64, INT8×INT4 or INT4×INT8 = 32, INT4×INT4 = 16.

## 1.6 Weight-flip storage (WFS)

The comparator's pMOS input pair only works while its input is low enough to keep the pair in saturation. Above roughly `k ≈ 12` (V_CBL ≈ 0.94 V at tt) the comparator stops resolving and `EOC` never rises (you can see this in the [results](05_results.md#2-analog-column-transfer-and-codes)). WFS removes that problem with a bit of algebra.

For each weight column and bit-plane, count the ones. If there are more than 8, store the **inverted** bits `W' = NOT W` and set a per-column flip flag. Then

```
popcount(X AND W) = popcount(X) − popcount(X AND W')
```

`popcount(X)` is computed digitally once per activation plane, so the true result is recovered exactly. Because the stored column has at most 8 ones, the **analog count is always k ≤ 8**, which keeps `V_CBL ≤ ~0.64 V` – deep inside the comparator's accurate range – and makes conversions faster (fewer DAC bits flip).

## 1.7 Zero-skipping

If an activation bit-plane `X_i` is all zeros, every `popcount(X_i AND W_j)` for that `i` is 0. The controller detects this before starting the plane and skips it. ReLU outputs and small activations are often sparse in their high bits, so this saves cycles at no accuracy cost. The controller looks for the next non-empty plane while the current one converts, so an empty plane costs no time. The test workload saw a **3.88×** speed-up.

## 1.8 How the CPU drives it

A 5-stage RV32I pipeline issues seven custom instructions (opcode `0001011`) – see [isa.md](isa.md):

```asm
cim.cfg  x0, x0, 0x000      # INT8×INT8, exact mode, no zero-skip
cim.ldw  ...                # load packed weights into sub-bank b
cim.lda  ...                # load packed activations
cim.mac  0, 0               # start MAC on bank 0 (non-blocking)
...                         # CPU keeps running
cim.rd   a0, x0, 0x20       # read acc[0], requantised; stalls only if still busy
cim.act.relu a0, a0         # 1-cycle ReLU in EX stage
```

The MAC is **non-blocking**: the CPU can keep loading the next weights into one of the 8 weight sub-banks while the array computes on another (double buffering), and the 2D DMA can stream tiles into inactive sub-banks at the same time.

## 1.9 Expected numbers derived by hand

These are the "expected" column of the [expected-vs-actual tables](05_results.md).

| Quantity | Derivation | Expected |
|---|---|---|
| LSB at tt (ideal caps) | `1.8 V × 8 Cu / 208 Cu` | 69.2 mV |
| V_CBL at k = 0 (offset) | `1.8 V × 4 / 208` | 34.6 mV |
| Max V_CBL in WFS range (k = 8) | `1.8 × (64+4)/208` | 0.588 V |
| Cycles per bit-plane | half a cycle to load the plane + half a cycle precharge + two cycles to evaluate and convert; the next plane is prepared meanwhile | 3 cycles |
| Dense INT8×INT8 16×16 MVM | `64 planes × 3 cycles` + issue/drain | ≈ 192 + small overhead |
| Raw 1-bit array throughput | `256 MAC × 2 ops / (3 × 28 ns)` | 6.10 GOPS |
| Analog energy efficiency | `512 ops / E_plane(4 banks)` | depends on E_plane (SPICE) |
| ADC accuracy requirement | comparator offset `|V_os| < ½ LSB` with ≥ 5σ margin | σ ≲ 5 mV |

Next: [2 · Design flow](02_design_flow.md)
