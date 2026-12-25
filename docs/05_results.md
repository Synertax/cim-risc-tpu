# 5 · Results: expected vs. actual

Every "actual" number on this page comes from a log file in this repository; the file is named in the **Source** column so you can check it. "Expected" numbers come from the hand analysis in [Theory §1.9](01_theory.md#19-expected-numbers-derived-by-hand) or from the design target set before the block was built.

> **Nothing here is silicon data.** The chip has not been fabricated. "Actual" means post-layout simulation or static analysis on the final extracted design.

These are the numbers of the **v3** chip (25 Dec 2026). The previous chip, its results and its documents are at the tag `v2-signoff`; [§5.9](#59-what-changed-since-v2) compares the two. The analog macros are the same in both.

**Verdict legend:** ✅ met · ⚠️ met with a note · ❌ not met

- [5.1 Summary](#51-summary)
- [5.2 Analog column: transfer and codes](#2-analog-column-transfer-and-codes)
- [5.3 Comparator offset Monte Carlo](#53-comparator-offset-monte-carlo)
- [5.4 Four-column bank under worst-case switching](#54-four-column-bank-under-worst-case-switching)
- [5.5 System performance](#55-system-performance)
- [5.6 Neural-network accuracy](#56-neural-network-accuracy)
- [5.7 Timing, power integrity and physical signoff](#57-timing-power-integrity-and-physical-signoff)
- [5.8 Where actual differs from expected, and why](#58-where-actual-differs-from-expected-and-why)
- [5.9 What changed since v2](#59-what-changed-since-v2)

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
| 7 | Dense 16×16 INT8 MVM latency | ≈ 192 cycles (64 planes × 3) | **194 cycles** | ✅ | `results/gls/04d_gls_sdf_max_ss_tail.log` |
| 8 | Zero-skip speed-up on test data | > 1, data-dependent | **3.88×** (50 cycles) | ✅ | same |
| 9 | NN top-1 agreement with FP32 (post-route netlist) | 16 / 16 | **16 / 16** exact and analog-WFS modes | ✅ | `results/nn/04d_nn_gls.log` |
| 10 | Setup timing at 28 ns, ss 100 °C 1.60 V | slack ≥ 0 | **+1.283 ns** | ✅ | `results/signoff/04_signoff.log` |
| 11 | Hold timing, worst of both corners (ss) | slack ≥ 0 | **+0.131 ns** | ✅ | same |
| 12 | Setup with 2× coupling on 552 analog-boundary nets | slack ≥ 0 | **+1.234 ns** | ✅ | same |
| 13 | Setup with 2× coupling on *every* net (stress) | info only | **−2.746 ns** | ⚠️ open item | same |
| 14 | Worst IR drop, digital, every unit busy | < 5 % VDD | **1.20 %** (23.5 mV) | ✅ | `results/ir_em/04c_ir_em.log` |
| 15 | Electromigration violations | 0 | **0** of 552,070 segments | ✅ | same |
| 16 | DRC (KLayout + Magic) | 0 | **0 / 0** | ✅ | `results/signoff/04e_drc_summary.log`, `04e_magic_drc.rpt` |
| 17 | LVS | match | **"Circuits match uniquely"**, 115,532 devices | ✅ | `results/signoff/04e_netgen_lvs_tail.log` |
| 18 | NN on the netlist vs RTL, exact INT8 mode | equal | **equal**: every logit, and 4,892 cycles in both | ✅ | `results/nn/04d_nn_gls.log`, `sim/nn_rtl_out.json` |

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

**Actual:** every conversion with `k ≤ 11` on the schematic and every `k ≤ 8` post-layout (the only range swept after layout, because WFS guarantees `k ≤ 8`) produced exactly `code = k`. At `k = 12…15` the schematic column never raised `EOC` – exactly the out-of-range behaviour that WFS was designed to avoid. The chip-level wrapper is a second line of defence: a column that has not raised `EOC` when the codes are captured, 56 ns after the conversion starts, sets a flag that software can read.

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
| Raw analog array, one 1-bit plane | 3 cycles | 3 cycles | 84 ns | 6.10 GOPS (1-bit) |
| 16×16 INT8×INT8 MVM, exact digital path | 10 | **10** | 0.28 µs | 1.83 GOPS |
| 16×16 INT8×INT8 MVM, dense | ≈ 192 | **194** | 5.43 µs | 94.3 MOPS |
| 16×16 INT8×INT8 MVM, sparse (zero-skip) | < 194 | **50** (3.88×) | 1.40 µs | 365.7 MOPS |
| 2-layer 16×16 MLP, analog WFS path | – | 534 / inference | 15.0 µs | 66.9 k inf/s |
| 2-layer 16×16 MLP, exact digital path | – | 306 / inference | 8.56 µs | 116.8 k inf/s |

One MAC counts as two operations. An inference is two products plus bias, rescaling and GELU, with the weights already loaded. The SFU and the DMA do everything between the products and the CPU only starts them (see [isa.md](isa.md), "Moving results without the CPU").

**Energy.** The analog core uses 4 × the per-bank energy in §5.4 per plane: **117 pJ (ss) / 144 pJ (tt) / 165 pJ (ff)**. One plane is 256 one-bit MACs = 512 ops, giving **4.38 TOPS/W (ss) and 3.56 TOPS/W (tt)** for the analog core alone. The whole chip is far less efficient (about 416 nJ for a dense product, see the [spec sheet](SPEC_SHEET.md#8-power)) because at 16×16 the CPU, the memories, the clock tree and the array's own control logic dominate.

## 5.6 Neural-network accuracy

Model: 2-layer MLP (16 → 16 GELU → 16 logits, 8 classes used) trained on 8 synthetic 4×4 patterns (H-Bars, V-Bars, Cross, Box, two diagonals, Corners, Checker), quantised to INT8 weights / activations by `tools/train_nn_model.py`. 16 noisy test samples.

| Metric | Expected | Post-route netlist (actual) |
|---|---|---|
| Top-1 vs labels and vs FP32, exact INT8 mode | 16 / 16 | **16 / 16** |
| Top-1, analog 5-bit WFS physical-bank mode + zero-skip | 16 / 16 | **16 / 16** |
| Analog WFS logits vs exact INT8 logits | bit-identical | **bit-identical** (same RMSE, same cos-sim) |
| Logit cosine similarity vs FP32 | < 1 (INT8 quantisation) | 0.9999 |
| Logit SQNR vs FP32 | > 30 dB | 37.85 dB |
| SFU softmax mean absolute error vs float | small | < 0.0001, bit-exact vs RTL |

The remaining difference to FP32 is the cost of **INT8 quantisation**, not of the analog hardware: the analog result is bit-identical to the exact INT8 digital result. The test set is small and easy, so 16 / 16 shows that the hardware computes correctly, not how well it would do on a real data set.

## 5.7 Timing, power integrity and physical signoff

| Corner | Setup slack | Hold slack | f_max |
|---|---:|---:|---:|
| ss 100 °C 1.60 V | +1.283 ns | +0.131 ns | 37.43 MHz |
| ss + 2× coupling on analog-boundary nets | +1.234 ns | +0.126 ns | 37.36 MHz |
| ff −40 °C 1.95 V | +9.622 ns | +0.156 ns | 54.41 MHz |
| **Signoff clock** | | | **35.71 MHz (28.0 ns)** |

| Net | Worst IR drop | Max EM utilisation |
|---|---:|---:|
| VPWR | 23.2 mV (1.19 %) | 90.4 % |
| VGND | 23.5 mV (1.20 %) | 97.9 % |
| AVDD | 0.81 mV (0.04 %) | 24.3 % |
| AVSS | 5.15 mV (0.26 %) | 25.7 % |

The supply check uses the fast corner (1.95 V, the highest current) with exact digital products, a DMA transfer and GELU in the SFU running at the same time. The switching of every net comes from a gate-level simulation of that load. The analog supply carries an assumed 10 mA.

These figures are upper bounds. The simulation gives every gate the same 0.2 ns, which produces more glitches than the real circuit has. As a cross-check, the same load was simulated with the extracted delays of the fast corner (`results/ir_em/04c_ir_em_real_delays.log`):

| | Same delay for every gate (signoff gate) | Extracted delays |
|---|---:|---:|
| Power, whole chip | 191 mW | 124 mW |
| Worst IR drop | 23.5 mV (1.20 %) | 12.6 mV (0.65 %) |
| Max EM utilisation | 97.9 % | 67.1 % |

Signoff gates G1–G8 all **PASSED** (`results/signoff/04_signoff.log`): netlist audit, ECO checks (0 antenna, 0 met5 signal shapes), 3-corner extraction, STA, coupling stress on analog nets, IR/EM, gate-level sim (0 errors, no forced signals), DRC + LVS.

## 5.8 Where actual differs from expected, and why

1. **LSB size is ±9 % off the hand estimate – and it doesn't matter.** Extra parasitic capacitance on the post-layout `CBL` node lowers the swing (63.6 vs 69.2 mV); the schematic's VPP cap model gives slightly more (75.1 mV). The CDAC is built from the same unit capacitor with the same total, so its steps scale the same way, and every code stays exact. This is the ratiometric design working as intended.
2. **Global 2× coupling stress fails setup by 2.7 ns.** Doubling coupling on *every* net is very pessimistic and was run for information; the realistic check (2× on the 552 nets that touch the analog bay) passes with +1.23 ns. It remains an open item: a real tape-out would want a proper SI-aware STA.
3. **The analog mode of the NN takes 8,543 cycles on the chip, and the log shows `RTL=10566` next to it.** That reference comes from `cim_soc_top`, which models the ADC with other delays than the bank. The logits are bit-identical. In exact INT8 mode, where both use the same hardware, the cycles agree as well (4,892).
4. **The analog path is slower than the exact digital one** (534 vs 306 cycles per inference). At 16×16 the digital adder trees finish an INT8 product in 10 cycles and the bank needs 194, one bit-plane after the other. The digital path also takes less energy at chip level, about 48 nJ against 416 nJ for a dense product, because the rest of the chip runs about 18 times longer in analog mode. The analog core itself is efficient; to win at chip level it needs a larger array or more bits per step.
5. **SDF simulation warnings.** Icarus Verilog reports 8 `intermodpath` warnings, where it could not insert the delay of an interconnect. OpenSTA includes these delays.
6. **Power comes from gate-level simulation of the routed netlist** with typical-corner libraries; the power of the CPU, DMA and SFU comes from their own layout runs. It is not silicon data. The simulation overestimates glitches (see the cross-check in §5.7), which mostly affects the exact digital path: its 119 mW and 37 nJ per product are upper bounds.
7. **The analog macros were extracted with a Magic version that halves the coupling between neighbouring wires** (8.3.685; versions 8.3.679 to 692 have this fault). The unit capacitor is 1.40 fF, not 0.78 fF. With a corrected extraction, one column takes 14 % more energy (10.4 pJ instead of 9.1 pJ at tt, so about 3.1 instead of 3.56 TOPS/W), its slowest conversion at ss takes 27.5 ns instead of 24.7 ns, and all codes for k = 0…8 stay correct. The chip allows 56 ns. Until the bank and the Monte Carlo are simulated again, §5.2 to §5.4 show the original extraction.
8. **The zero-skip figure comes from a synthetic input** in which every activation is 5. The demo network has no empty bit-planes, so it gains nothing there.

## 5.9 What changed since v2

| | v2 (8 Dec 2026) | v3 (25 Dec 2026) | Why |
|---|---:|---:|---|
| Dense INT8 product, analog | 386 cycles | **194 cycles** | the next bit-plane is prepared while the current one converts |
| Sparse test product | 104 cycles | **50 cycles** | same, and empty planes cost no time |
| NN inference, analog / exact | 1,566 / 812 cycles | **534 / 306 cycles** | SFU and DMA fetch, rescale and store the results without the CPU |
| Logit SQNR vs FP32 | 6.3 dB | **37.9 dB** | the demo network no longer clips its hidden layer |
| Loading a program | not possible from the pins | **boot loader** | copies the program from external memory after reset |
| Byte and halfword loads / stores | wrong results | **correct**, tested at every byte position | byte enables from the CPU to the memories |
| Setup / hold slack, worst corner | +1.227 / +0.143 ns | +1.283 / +0.131 ns | |
| Devices (LVS) | 114,345 | 115,532 | |
| Die, analog macros, clock | 2.6 × 2.6 mm, 28 ns | the same | |

v2 also had two weak spots in its layout flow that v3 closes: the supply check used an assumed activity instead of a real load, and several repairs were made by hand for named nets. The v3 flow runs from the RTL to the signoff gate with one command.

Next: [Spec sheet](SPEC_SHEET.md)
