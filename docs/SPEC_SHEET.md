# CIM-RISC TPU — Specification Sheet

**Mixed-signal compute-in-memory AI accelerator SoC · SkyWater SKY130A (130 nm) · Rev. v3 (full-chip signoff, 25 Dec 2026)**

> **Status: pre-silicon.** All values are from post-layout simulation and static analysis of the final extracted design. The design has not been fabricated, has no pad ring, and is delivered as a chip core with pins on the die edge.
>
> **This is the v3 chip.** The RTL of the branch `next-version` has no `cim_bank_16x4` any more, and its register map is in [isa.md](isa.md).

---

## 1. Features

- 32-bit RISC-V (RV32I) CPU, 5-stage in-order pipeline, full forwarding, + 7 custom CIM instructions
- 16 × 16 **charge-domain analog compute-in-memory** array (4 custom analog bank macros × 4 columns = 16 analog columns of 16 rows)
- One 4-bit asynchronous SAR ADC per column; **bit-exact INT8 × INT8** results via bit-serial processing and weight-flip storage
- Precision modes INT8×INT8, INT8×INT4, INT4×INT8, INT4×INT4; bit-plane zero-skipping (3.88× on test data)
- 8 swappable weight sub-banks (2 KB) for double-buffered weight loading
- 2D strided DMA engine; special-function unit (softmax, LayerNorm, GELU, SiLU, ReLU, requantise)
- Hardware result path: SFU and DMA fetch, add, rescale, clamp and pack the array's results without the CPU
- Boot loader: copies the program from external memory into the instruction SRAM after reset
- 4 KB instruction SRAM, 4 KB data SRAM, 2 × 1 KB ping-pong scratchpads (OpenRAM)
- Separate analog supply domain (AVDD / AVSS) with guard ring and met5 keep-outs

## 2. Block diagram

<p align="center"><img src="img/architecture.svg" width="820" alt="Block diagram"></p>

## 3. Recommended operating conditions (verified corners)

| Parameter | Min | Typ | Max | Unit | Notes |
|---|---:|---:|---:|---|---|
| Digital supply VPWR | 1.60 | 1.80 | 1.95 | V | ss / tt / ff signoff corners |
| Analog supply AVDD | 1.60 | 1.80 | 1.95 | V | separate grid, same nominal |
| Junction temperature | −40 | 25 | 100 | °C | |
| Clock frequency `clk` | – | – | 35.71 | MHz | signoff period 28.0 ns |
| Input transition (all inputs) | – | 0.25 | – | ns | SDC assumption |
| Output load | – | 0.05 | – | pF | SDC assumption |

Process: SKY130A, `sky130_fd_sc_hd` standard cells, 5 metal layers. Absolute maximum ratings follow the SKY130 1.8 V device limits; none were characterised for this design.

## 4. Pin description (core boundary, `cim_soc_top_pnr`)

| Pin | Dir | Width | Description |
|---|---|---:|---|
| `clk` | in | 1 | System clock |
| `rst_n` | in | 1 | Active-low reset |
| `ext_csb0`, `ext_web0` | out | 1 + 1 | External memory port 0 chip-select / write-enable (active low) |
| `ext_wmask0` | out | 4 | Port 0 byte write mask |
| `ext_addr0` | out | 12 | Port 0 word address |
| `ext_din0` | out | 32 | Port 0 write data |
| `ext_raw0` | in | 32 | Port 0 read data |
| `ext_csb1`, `ext_addr1` | out | 1 + 12 | External memory port 1 (read-only) |
| `ext_raw1` | in | 32 | Port 1 read data |
| `halted` | out | 1 | CPU executed halt |
| `cim_busy`, `cim_done` | out | 1 + 1 | CIM array status |
| `dma_busy`, `sfu_busy` | out | 1 + 1 | DMA / SFU status |
| `active_bank` | out | 1 | Current ping-pong scratchpad bank |
| `VPWR`, `VGND` | supply | – | Digital power |
| `AVDD`, `AVSS` | supply | – | Analog power (CIM bay) |

## 5. Performance (T = 28 ns, post-route gate-level simulation)

| Parameter | Value | Unit |
|---|---:|---|
| Raw analog array, one 1-bit plane (256 MACs) | 3 cycles / 84 ns | – |
| Raw 1-bit array throughput | 6.10 | GOPS |
| 16×16 INT8×INT8 MVM, dense, analog | 194 cycles / 5.43 µs | – |
| 16×16 INT8×INT8 MVM, sparse (zero-skip, test data) | 50 cycles / 1.40 µs | – |
| Dense / sparse throughput, analog | 94.3 / 365.7 | MOPS |
| 16×16 INT8×INT8 MVM, exact digital mode | 10 cycles / 0.28 µs | – |
| Peak throughput, exact digital mode | 1.83 | GOPS |
| 2-layer 16×16 MLP, analog WFS path | 66,900 | inferences/s |
| 2-layer 16×16 MLP, exact digital mode | 116,800 | inferences/s |
| CPU | RV32I, 1 CPI except 1-cycle load-use stall and branch flush | – |

## 6. Accuracy

| Parameter | Value |
|---|---|
| INT8×INT8 result vs exact integer math | bit-exact (k ≤ 8 guaranteed by WFS) |
| NN top-1 agreement with FP32 (post-route, 16 samples) | 100 % |
| Logit cosine similarity / SQNR vs FP32 (INT8 quantisation) | 0.9999 / 37.9 dB |
| SFU softmax MAE | < 0.0001 |

## 7. Analog CIM macro characteristics

### 7.1 `cim_col_adc` (one column)

| Parameter | Min | Typ | Max | Unit | Conditions |
|---|---:|---:|---:|---|---|
| Rows per column | | 16 | | – | |
| Cell capacitor | | 6.27 | | fF | 8 unit MOM caps |
| Total column / DAC capacitance | | 163 | | fF | 208 Cu each |
| ADC resolution | | 4 | | bit | asynchronous SAR |
| Valid input count k (WFS) | 0 | | 8 | – | k ≥ 12 does not raise EOC |
| LSB at summing line, post-layout | | 63.6 | | mV | tt, 1.80 V |
| INL (k = 0…8) | | 0.011 | 0.014 | LSB | schematic + post-layout |
| Comparator offset σ (post-layout MC) | | 4.5 | 4.9 | mV | N = 800 |
| Offset margin to ½ LSB | 5.6 | 6.7 | | σ | |
| Conversion time t_EOC (k = 0…8) | | | 26.9 | ns | ss 100 °C 1.60 V, 1 ns PRE edge, +5σ |
| `PRE` high (precharge) min pulse | 4.50 | | | ns | ss Liberty `min_pulse_width_high` |
| ACT / W hold after PRE falls | 27.40 | | | ns | must be stable for whole conversion |
| Size | | 111.0 × 114.96 | | µm | |

### 7.2 `cim_bank_16x4` (4 columns, as used ×4 on chip)

| Parameter | ss 100 °C 1.60 V | tt 25 °C 1.80 V | ff −40 °C 1.95 V |
|---|---:|---:|---:|
| Worst conversion time t_EOC | 26.38 ns | 14.44 ns | 9.60 ns |
| Supply droop / ground bounce (2 pF local decap, 0.5 nH package) | 15.4 / 15.2 mV | 30.3 / 30.3 mV | 51.8 / 50.5 mV |
| Energy per conversion cycle, 4 columns | 29.2 pJ | 35.9 pJ | 41.2 pJ |
| Conversions passing (2-cycle worst-case patterns) | 16/16 | 16/16 | 16/16 |
| Size | 461.17 × 137.76 µm (0.0635 mm²) | | |
| Pins | 103 (17 shared ACT/PRE, 64 W, 16 Q, 4 EOC, VDD/VSS on met5) | | |

## 8. Power

| Scope | Value | Notes |
|---|---:|---|
| Analog core energy per 1-bit plane (4 banks) | 117 / 144 / 165 pJ | ss / tt / ff, post-layout SPICE |
| **Analog core efficiency (1-bit ops)** | **4.38 / 3.56 TOPS/W** | ss / tt |
| Analog core efficiency, dense INT8 | 68 GOPS/W | 64 planes per INT8 MAC set |
| Array logic, memories and clock tree, idle | 27.1 mW | tt 25 °C 1.80 V, 28 ns, gate-level simulation of the routed netlist |
| Same, dense analog products | 37.8 mW | same |
| Same, exact digital products | 119 mW | same; upper bound, the simulation overestimates glitches |
| CPU + DMA + SFU | 38.3 mW | at 1.80 V, from their own layout runs, assumed activity |
| Energy per dense 16×16 INT8 MVM, analog | 207 nJ, ≈ 416 nJ with CPU + DMA + SFU | 195 cycles per product; includes the analog banks |
| Energy per dense 16×16 INT8 MVM, exact digital | 37 nJ, ≈ 48 nJ with CPU + DMA + SFU | 11 cycles per product, one after the other |
| Whole-chip efficiency, dense INT8 | ≈ 1.2 GOPS/W analog · 10.6 GOPS/W digital | dominated by digital overhead at 16×16 |
| Heaviest load, every unit busy | 191 mW (124 mW with extracted delays) | ff −40 °C 1.95 V; the higher figure is used for the supply check |
| of which hard macros | CPU 14.7 mW · SFU 26.3 mW · DMA 4.0 mW | from their own layout runs, scaled to 1.95 V |

## 9. Timing (post-route, OpenRCX parasitics, OpenSTA)

| Corner | Setup WNS | Hold WNS | f_max |
|---|---:|---:|---:|
| ss 100 °C 1.60 V | +1.283 ns | +0.131 ns | 37.43 MHz |
| ss + 2× coupling, 552 analog-boundary nets | +1.234 ns | +0.126 ns | 37.36 MHz |
| ff −40 °C 1.95 V | +9.622 ns | +0.156 ns | 54.41 MHz |

Clock uncertainty 0.50 ns setup / 0.25 ns hold. 0 max-slew, max-cap, max-fanout and min-pulse-width violations. The CIM precharge (`PRE`) is a generated clock with multicycle constraints (see `physical/full_chip/pnr/cim_soc_top_pnr.sdc`).

## 10. Physical

| Parameter | Value |
|---|---|
| Die size | 2.6 mm × 2.6 mm = 6.76 mm² |
| Core area | 6.35 mm² |
| Utilisation (before fill) | 53.7 % |
| Instances (LVS) | 115,532, incl. 13 hard macros |
| Hard macros | 1 CPU (613 × 624 µm), 1 SFU (578 × 589 µm), 1 DMA (280 × 280 µm), 4 CIM banks (461 × 138 µm), 6 SRAMs |
| Analog CIM area | 0.254 mm² (3.8 % of die) |
| Metal stack | met1–met5; met5 for power only (0 signal shapes) |

### Power integrity (ff, 1.95 V, every unit busy)

| Net | Worst IR drop | Max EM utilisation | EM violations |
|---|---:|---:|---:|
| VPWR | 23.2 mV (1.19 %) | 90.4 % | 0 |
| VGND | 23.5 mV (1.20 %) | 97.9 % | 0 |
| AVDD | 0.81 mV (0.04 %) | 24.3 % | 0 |
| AVSS | 5.15 mV (0.26 %) | 25.7 % | 0 |

552,070 power-grid segments checked against SKY130 EM rules at 90 °C. These are upper bounds: with extracted delays the same load gives 0.65 % drop and 67 % EM utilisation.

## 11. Programming model

### Custom instructions (opcode `0001011`)

| Instruction | Function |
|---|---|
| `cim.cfg rd, rs1, imm` | Set shift, signedness, ADC mode, zero-skip, precision mode; returns old config |
| `cim.ldw rs1, rs2, grp[, bank]` | Load 4 packed INT8 weights into sub-bank 0–7 |
| `cim.lda rs1, rs2, imm` | Load 4 packed INT8 activations |
| `cim.mac [accum[, bank]]` | Start non-blocking 16×16 MAC on a weight sub-bank |
| `cim.rd rd, rs1, imm` | Read accumulator (auto-stall while busy), optional requantise / clamp |
| `cim.act.<relu\|relu_clamp\|clamp_i8\|requant_i8\|pack4>` | 1-cycle activation functions |
| `cim.sync` | Wait until the array is idle |

### Memory map

| Base | Block |
|---|---|
| `0x0000_0000` | DMEM, 4 KB |
| `0x1000_0000` | External memory window |
| `0x2000_0000` / `0x2000_1000` | Scratchpad 0 / 1, 1 KB each |
| `0x2100_0000` | Packed view of the scratchpads: rescales and clamps to INT8 (write only, DMA and SFU) |
| `0x3000_0000` | CIM direct weight / activation stream |
| `0x3000_2000` | CIM result window (read only, DMA and SFU) |
| `0x4000_0000` | 2D DMA registers |
| `0x4000_0100` | SFU registers |
| `0x4000_0200` | SAR / ADC control and calibration |
| `0x4000_0300` | Physical CIM status |

Full encoding and register fields: [isa.md](isa.md).

## 12. Verification status

| Check | Tool | Result |
|---|---|---|
| RTL directed tests (SoC, TPU, NN, arbiter) | Icarus Verilog | pass |
| Random-ISA vs ISS | cocotb | pass |
| Hazard unit formal proof | SymbiYosys | pass |
| Macro LEC (CPU, DMA, SFU) | Yosys / EQY | pass |
| Analog column: 4 corners, schematic + post-layout | ngspice | all in-range codes exact |
| Analog Monte Carlo (comparator 800, column 336) | ngspice | 336 / 336, ≥ 5.6 σ |
| Bank worst-case SPICE (package L, droop) | ngspice | 48 / 48 |
| Full-chip STA (2 corners + coupling) | OpenSTA | 0 violations |
| Gate-level sim with SDF (ss, ff) + NN | Icarus Verilog | 0 errors, no forces |
| IR / EM (4 nets) | OpenROAD PSM | 0 violations |
| DRC | KLayout + Magic | 0 |
| LVS | Netgen | circuits match uniquely |

## 13. Known limitations

- Not fabricated; no pad ring or ESD.
- Global 2× coupling on every net gives −2.7 ns setup (information-only stress test, open item).
- Power is simulated, not measured. The CPU, DMA and SFU use the power numbers of their own layout runs.
- In INT8 mode the analog path is slower than the exact digital path and takes more energy at chip level (see [results §5.8](05_results.md#58-where-actual-differs-from-expected-and-why)).
- OpenRAM timing models are typical-corner only and extrapolated in slew.
- The figures in §7 and the analog core energy use an extraction that underestimates the coupling capacitance. Corrected: about 14 % more energy (about 3.1 TOPS/W at tt) and 27.5 ns per conversion at ss, all codes still exact (see [results §5.8](05_results.md#58-where-actual-differs-from-expected-and-why)).
- At 16×16 the digital overhead dominates whole-chip efficiency; the analog core scales, the rest does not shrink with it.
