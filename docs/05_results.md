# 5 · Results: expected vs. actual

Every "actual" number on this page comes from a log file in this repository; the file is named in the **Source** column so you can check it. "Expected" numbers come from the hand analysis in [Theory §1.9](01_theory.md#19-expected-numbers-derived-by-hand) or from the design target set before the block was built.

> **Nothing here is silicon data.** The chip has not been fabricated. "Actual" means post-layout simulation or static analysis on the final extracted design.

**Verdict legend:** ✅ met · ⚠️ met with a note · ❌ not met

- [5.1 Summary](#51-summary)
- [5.2 Analog column: transfer and codes](#2-analog-column-transfer-and-codes)
- [5.3 Comparator offset Monte Carlo](#53-comparator-offset-monte-carlo)
- [5.4 Four-column bank under worst-case switching](#54-four-column-bank-under-worst-case-switching)
- [5.5 System performance](#55-system-performance)
- [5.6 Neural-network accuracy](#56-neural-network-accuracy)
- [5.7 Timing, power integrity and physical signoff](#57-timing-power-integrity-and-physical-signoff)
- [5.8 Where actual differs from expected, and why](#58-where-actual-differs-from-expected-and-why)

---

## 5.1 Summary

| # | Check | Expected | Actual | | Source |
|---|---|---|---|---|---|
| 1 | ADC code = k for every in-range count (k = 0…8) | 100 % | **9/9 per corner, schematic + post-layout, tt/ss/ff** | ✅ | `results/analog/column_transfer.csv` |
| 2 | Post-layout column Monte Carlo (mismatch on) | 100 % correct | **336 / 336** conversions | ✅ | `results/analog/column_mc.csv` |
| 3 | 4-column bank, back-to-back worst case | 48 / 48 | **48 / 48** | ✅ | `analog/sim/bank/*.log` |
| 4 | Comparator offset margin vs ½ LSB | ≥ 5 σ | **5.6 – 6.9 σ** (σ = 4.5 – 4.9 mV) | ✅ | `results/analog/comparator_mc.csv` |
| 5 | Column linearity (INL, k = 0…8) | < 0.5 LSB | **0.009 – 0.014 LSB** | ✅ | `column_transfer.csv` |
| 6 | Absolute LSB size at tt | 69.2 mV (ideal caps) | 75.1 mV schematic · **63.6 mV post-layout** | ⚠️ ±9 %, cancels (see §5.8) | `column_transfer.csv` |
| 7 | Dense 16×16 INT8 MVM latency | ≈ 384 cycles (64 planes × 6) | **386 cycles** | ✅ | `results/gls/04d_gls_sdf_max_ss_tail.log` |
| 8 | Zero-skip speed-up on test data | > 1, data-dependent | **3.71×** (104 cycles) | ✅ | same |
| 9 | NN top-1 agreement with FP32 (post-route netlist) | 16 / 16 | **16 / 16** exact and analog-WFS modes | ✅ | `results/nn/04d_nn_gls.log` |
| 10 | Setup timing at 28 ns, ss 100 °C 1.60 V | slack ≥ 0 | **+1.227 ns** | ✅ | `results/signoff/04_signoff_v2.log` |
| 11 | Hold timing, ff −40 °C 1.95 V | slack ≥ 0 | **+0.143 ns** | ✅ | same |
| 12 | Setup with 2× coupling on 553 analog-boundary nets | slack ≥ 0 | **+1.175 ns** | ✅ | same |
| 13 | Setup with 2× coupling on *every* net (stress) | info only | **−2.919 ns** | ⚠️ open item | same |
| 14 | Worst IR drop, digital | < 5 % VDD | **1.46 %** (23.3 mV) | ✅ | `results/ir_em/04c_ir_em.log` |
| 15 | Electromigration violations | 0 | **0** of 537,555 segments | ✅ | same |
| 16 | DRC (KLayout + Magic) | 0 | **0 / 0** | ✅ | `results/signoff/04e_drc_summary.log`, `04e_magic_drc.rpt` |
| 17 | LVS | match | **"Circuits match uniquely"**, 114,345 devices | ✅ | `results/signoff/04e_netgen_lvs_tail.log` |
| 18 | WFS NN cycles, post-route vs RTL model | equal | **25,048 vs 20,952** (+19.5 %) | ⚠️ see §5.8 | `results/nn/04d_nn_gls.log` |

---

<a id="2-analog-column-transfer-and-codes"></a>
## 5.2 Analog column: transfer and codes

**Expected:** `V_CBL` rises by one LSB per count in a straight line (theory §1.3), and the 4-bit code equals `k`. Above the WFS range the pMOS comparator is expected to run out of input range.

<p align="center"><img src="img/results/column_transfer.png" width="820" alt="Column transfer curve"></p>

| View, corner | LSB (slope) | Offset at k = 0 | INL, k = 0…8 |
|---|---:|---:|---:|
| Hand estimate, ideal caps, 1.80 V | 69.2 mV | 34.6 mV | 0 |
| Schematic, tt 27 °C 1.80 V | 75.1 mV | 37.3 mV | 0.014 LSB |
| Schematic, ss 100 °C 1.60 V | 66.1 mV | – | 0.009 LSB |
| **Post-layout RC-extracted, tt** | **63.6 mV** | **34.6 mV** | **0.011 LSB** |

<p align="center"><img src="img/results/adc_codes.png" width="820" alt="ADC codes vs k"></p>

**Actual:** every conversion with `k ≤ 11` on the schematic and every `k ≤ 8` post-layout (the only range swept after layout, because WFS guarantees `k ≤ 8`) produced exactly `code = k`. At `k = 12…15` the schematic column never raised `EOC` – exactly the out-of-range behaviour that WFS was designed to avoid. The chip-level wrapper also has a 28–30 ns `EOC` timeout as a second line of defence.

## 5.3 Comparator offset Monte Carlo

**Expected:** an offset smaller than ½ LSB never changes a code. Target: ½ LSB is at least 5 σ away from the mean.

<p align="center"><img src="img/results/comparator_mc.png" width="820" alt="Comparator MC histogram"></p>

| Corner, input level | N | Mean | σ | ½ LSB | Margin | Worst trial |
|---|---:|---:|---:|---:|---:|---:|
| tt, k = 1 (V_cm ≈ 0.10 V) | 200 | +1.32 mV | 4.54 mV | 31.8 mV | **6.7 σ** | 13.2 mV |
| tt, k = 8 (V_cm ≈ 0.55 V) | 200 | +0.76 mV | 4.51 mV | 31.8 mV | **6.9 σ** | 12.3 mV |
| ss, k = 1 | 200 | +0.94 mV | 4.86 mV | 28.1 mV | **5.6 σ** | 16.3 mV |
| ss, k = 8 | 200 | +1.34 mV | 4.58 mV | 28.1 mV | **5.8 σ** | 13.6 mV |

Post-layout RC-extracted comparator with SKY130 mismatch models. ½ LSB uses the *post-layout* LSB, which is the honest (smaller) one. Full-column post-layout MC then ran **336 conversions with mismatch at ss and ff: 336 / 336 correct.**

## 5.4 Four-column bank under worst-case switching

Simulated with all 1,390 extracted bank capacitances, distributed bus RC, 0.5 nH package inductance, temperature-scaled wire resistance, and two back-to-back conversions. The second conversion starts after the minimum allowed precharge pulse, to stress recovery.

| Corner | Pattern (cycle 1 → cycle 2) | Expected codes | Measured codes | VDD droop | VSS bounce | Energy, cycle 2 |
|---|---|---|---|---:|---:|---:|
| ss 100 °C 1.60 V | all 8 → all 0 | 8888 → 0000 | 8888 → 0000 ✅ | 15.4 mV | 15.2 mV | 29.2 pJ |
| ss 100 °C 1.60 V | 0,3,5,8 → 8,8,0,8 | 0358 → 8808 | 0358 → 8808 ✅ | 13.9 mV | 13.8 mV | 28.9 pJ |
| tt 25 °C 1.80 V | all 8 → all 0 | 8888 → 0000 | 8888 → 0000 ✅ | 30.3 mV | 30.3 mV | 35.9 pJ |
| tt 25 °C 1.80 V | 0,3,5,8 → 8,8,0,8 | 0358 → 8808 | 0358 → 8808 ✅ | 27.5 mV | 26.9 mV | 35.4 pJ |
| ff −40 °C 1.95 V | all 8 → all 0 | 8888 → 0000 | 8888 → 0000 ✅ | 51.8 mV | 50.5 mV | 41.2 pJ |
| ff −40 °C 1.95 V | 0,3,5,8 → 8,8,0,8 | 0358 → 8808 | 0358 → 8808 ✅ | 46.5 mV | 47.0 mV | 40.5 pJ |

Slowest conversion: **26.38 ns at ss with a realistic 1 ns `PRE` edge** – inside the 28 ns clock period (from the bank macro README).

## 5.5 System performance

Cycle counts are from post-route gate-level simulation with SDF delays at 28 ns.

| Workload | Expected | Actual | Latency | Throughput |
|---|---:|---:|---:|---:|
| Raw analog array, one 1-bit plane | 6 cycles | 6 cycles | 168 ns | 3.05 GOPS (1-bit) |
| 16×16 INT8×INT8 MVM, dense | ≈ 384 | **386** | 10.8 µs | 47.4 MOPS |
| 16×16 INT8×INT8 MVM, sparse (zero-skip) | < 386 | **104** (3.71×) | 2.9 µs | 175.8 MOPS |
| 2-layer 16×16 MLP, analog WFS path | – | 1,566 / inference | 43.8 µs | 22.8 k inf/s |
| 2-layer 16×16 MLP, exact digital reference | – | 812 / inference | 22.7 µs | 44 k inf/s |

**Energy.** The analog core uses 4 × the per-bank energy in §5.4 per plane: **117 pJ (ss) / 144 pJ (tt) / 165 pJ (ff)**. One plane is 256 one-bit MACs = 512 ops, giving **4.38 TOPS/W (ss) and 3.56 TOPS/W (tt)** for the analog core alone. The whole chip is far less efficient (≈ 78 mW digital, see the [spec sheet](SPEC_SHEET.md#power)) because at 16×16 the CPU, SRAMs and SFU dominate.

## 5.6 Neural-network accuracy

Model: 2-layer MLP (16 → 16 GELU → 16 logits, 8 classes used) trained on 8 synthetic 4×4 patterns (H-Bars, V-Bars, Cross, Box, two diagonals, Corners, Checker), quantised to INT8 weights / activations by `tools/train_nn_model.py`. 16 noisy test samples.

| Metric | Expected | Post-route netlist (actual) |
|---|---|---|
| Top-1 vs labels and vs FP32, exact INT8 mode | 16 / 16 | **16 / 16** |
| Top-1, analog 5-bit WFS physical-bank mode + zero-skip | 16 / 16 | **16 / 16** |
| Analog WFS logits vs exact INT8 logits | bit-identical | **bit-identical** (same RMSE, same cos-sim) |
| Logit cosine similarity vs FP32 | < 1 (INT8 quantisation) | 0.9685 |
| SFU softmax mean absolute error vs float | small | 0.038, bit-exact vs RTL |

The cosine similarity below 1.0 is the cost of **INT8 quantisation**, not of the analog hardware: the analog result is bit-identical to the exact INT8 digital result.

## 5.7 Timing, power integrity and physical signoff

| Corner | Setup slack | Hold slack | f_max |
|---|---:|---:|---:|
| ss 100 °C 1.60 V | +1.227 ns | +0.246 ns | 37.35 MHz |
| ss + 2× coupling on analog-boundary nets | +1.175 ns | +0.248 ns | 37.28 MHz |
| ff −40 °C 1.95 V | +10.312 ns | +0.143 ns | 56.54 MHz |
| **Signoff clock** | | | **35.71 MHz (28.0 ns)** |

| Net | Worst IR drop | Max EM utilisation |
|---|---:|---:|
| VPWR | 23.3 mV (1.46 %) | 69.8 % |
| VGND | 22.0 mV (1.38 %) | 75.2 % |
| AVDD | 0.81 mV (0.05 %) | 24.3 % |
| AVSS | 5.15 mV (0.32 %) | 25.7 % |

Signoff gates G1–G8 all **PASSED** (`results/signoff/04_signoff_v2.log`): netlist audit, ECO checks (0 antenna, 0 met5 signal shapes), 3-corner extraction, STA, coupling stress on analog nets, IR/EM, gate-level sim (0 errors, no forced signals), DRC + LVS.

## 5.8 Where actual differs from expected, and why

1. **LSB size is ±9 % off the hand estimate – and it doesn't matter.** Extra parasitic capacitance on the post-layout `CBL` node lowers the swing (63.6 vs 69.2 mV); the schematic's VPP cap model gives slightly more (75.1 mV). The CDAC is built from the same unit capacitor with the same total, so its steps scale the same way, and every code stays exact. This is the ratiometric design working as intended.
2. **Global 2× coupling stress fails setup by 2.9 ns.** Doubling coupling on *every* net is very pessimistic and was run for information; the realistic check (2× on the 553 nets that touch the analog bay) passes with +1.18 ns. It remains an open item: a real tape-out would want a proper SI-aware STA.
3. **The post-route WFS NN path takes 19.5 % more cycles than the RTL model** (25,048 vs 20,952 for 16 samples, both layers). The physical-bank path adds re-arm and EOC-wait states that the behavioural RTL model does not count. Results are still bit-exact; only latency differs. The headline latency numbers above use the post-route counts.
4. **Old audit log shows `gls0_nn FAIL`.** `results/dv_audit/audit_summary.log` is from the earlier v1 flow (26 Nov) and its NN log was empty (the job did not run). It was superseded by the v2 signoff (8 Dec), where the NN gate-level run passes (`results/nn/04d_nn_gls.log`). It is kept for history.
5. **SDF simulation warnings.** Icarus Verilog reported 32 `Could not insert intermodpath` warnings, all on interconnect arcs into antenna-diode `DIODE` pins on SRAM read-data nets. Antenna diodes have no logic function, so these arcs carry no timing that matters; all other SDF delays were annotated.
6. **Digital power is an estimate.** 78.1 mW is a vectorless estimate at 10 % switching activity, not simulation-based.

Next: [Spec sheet](SPEC_SHEET.md)
