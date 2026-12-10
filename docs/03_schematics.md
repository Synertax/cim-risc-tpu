# 3 · Schematic design

All analog schematics were drawn in **xschem** with SKY130A devices and exported to PNG by `analog/run_sim.py`. Source files are in [`analog/schematics/`](../analog/schematics) (`.sch` / `.sym`, open with `xschem --rcfile analog/schematics/xschemrc`). The pictures below go from the top of the hierarchy down to the transistors.

The digital blocks (CPU, DMA, SFU, controller) have no schematics – they are SystemVerilog in [`rtl/`](../rtl); their block diagram is at the end of this page.

---

## 3.1 `cim_col_adc` – one complete column (top level)

<p align="center"><img src="img/schematics/cim_col_adc.png" alt="cim_col_adc schematic"></p>

The whole analog signal path of one column:

- **`XCOL` (`cim_col16`)** – 16 activation inputs `ACT0..15` and 16 weight inputs `W0..15` produce the summing-line voltage `CBL`.
- **`XCOMP` (`cim_comp_p`)** – compares `CBL` (+) with `VDAC` (−) whenever `CLKB` falls.
- **`XCTRL` (`cim_sar_ctrl`)** – asynchronous SAR logic. It takes the comparator outputs `OUTPB/OUTNB`, produces the comparator clock `CLKB`, the DAC bits `DAC3..0`, the result `Q3..Q0`, and `EOC`. It also generates the non-overlapping `PRE_SW` / `PREB` pair from the single `PRE` input.
- **`XCDAC` (`cim_cdac4`)** – turns `DAC3..0` into `VDAC`.

Only one control input (`PRE`) is needed: `PRE = 1` resets, `PRE = 0` starts a conversion, `EOC = 1` means `Q[3:0]` is valid.

## 3.2 `cim_cell` – the 1-bit compute cell

<p align="center"><img src="img/schematics/cim_cell.png" alt="cim_cell schematic"></p>

`DRV = ACT · W · PREB` drives the bottom plate (`c0`) of an 8-unit MOM capacitor (`cap_vpp_01p8x01p8_m1m2_noshield`, `mult = 8`, 6.27 fF total); the top plate (`c1`) is the shared summing line `CBL`. The bottom plate is the low-impedance side (on li1 + m1 + m2), so the high-impedance `CBL` only touches the cleaner top plate.

## 3.3 `cim_col16` – 16 cells + offset + dummy (208 Cu)

<p align="center"><img src="img/schematics/cim_col16.png" alt="cim_col16 schematic"></p>

- Left and middle boxes: rows 0–7 and 8–15 (64 Cu each).
- Right box: the precharge switch `M_PRE` (grounds `CBL` while `PRE_SW = 1`), the **+½ LSB cap** (4 Cu driven by `PREB`), and **dummy caps** (76 Cu to VSS) so the total is exactly 208 Cu – the same as the DAC.

## 3.4 `cim_cdac4` – matched 4-bit capacitive DAC

<p align="center"><img src="img/schematics/cim_cdac4.png" alt="cim_cdac4 schematic"></p>

Binary-weighted caps 64 / 32 / 16 / 8 Cu, each driven by a NAND2 + inverter gated with `PREB`, plus a dummy and the same precharge switch as the column. Because one DAC LSB (8 Cu) equals one column count (8 Cu per cell) and both totals are 208 Cu, the comparison `V_CBL ≷ V_DAC` is **ratiometric**: parasitics and supply changes affect both sides alike.

## 3.5 `cim_comp_p` – pMOS double-tail comparator

<p align="center"><img src="img/schematics/cim_comp_p.png" alt="cim_comp_p schematic"></p>

- **Stage 1 (pre-amp):** pMOS tail switches `M0/M0B` and input pair `M1/M2` (15/0.45 µm, nf = 6, large for low offset). When `CLKB` falls, the input pair discharges `FN` / `FP` at a rate set by the input difference. pMOS inputs keep the pair in saturation for common-mode inputs down to 0 V, which is where `CBL` lives.
- **Stage 2 (latch):** a self-resetting Miyahara latch (`MP1–MP4`, `MN1–MN4`) amplifies the `FN/FP` race into full-swing `OUTPB/OUTNB`. The two-stage split isolates the latch's kickback from the high-impedance `CBL` node.

## 3.6 `cim_sar_ctrl` – asynchronous SAR controller

<p align="center"><img src="img/schematics/cim_sar_ctrl.png" alt="cim_sar_ctrl schematic"></p>

Four sections, top to bottom:

- **A0 – non-overlapping precharge generator:** `PRE_SW` and `PREB` are derived from `PRE` with a break-before-make delay, so the precharge switch is always off before the bottom plates are driven.
- **A1 – self-timed clock:** `VALID = OUTP XOR OUTN` detects a finished decision; a short delay chain re-arms `CLKB` for the next trial. No external fast clock is needed.
- **B – one-hot sequencer:** a 5-flop shift chain clocked by `VALID` steps through trials `S3 → S2 → S1 → S0 → EOC`.
- **C – capture flops:** each trial's decision is latched into `Q3..Q0`; `DACn = Qn OR Sn` drives the DAC (trial bit high while being tested, then kept or dropped).

## 3.7 `tb_cim_col` – column testbench

<p align="center"><img src="img/schematics/tb_cim_col.png" alt="tb_cim_col testbench"></p>

All 16 weights tied to VDD; activations `ACT0..ACT7` step on one at a time every 50 ns, so conversion *n* sees `k = n`. The output code is sampled on the rising edge of `EOC` and compared with `k`. The scripted version in `run_sim.py` extends this to `k = 0..15` at four PVT corners.

---

## 3.8 Digital system block diagram

<p align="center"><img src="img/architecture.svg" width="900" alt="SoC block diagram"></p>

| Block | RTL | Notes |
|---|---|---|
| RISC-V core | `rtl/cim_risc_core.sv`, `alu.sv`, `regfile.sv`, `hazard_unit.sv` | RV32I, 5 stages, full forwarding, 1-cycle load-use stall |
| CIM controller + weight store | `rtl/cim_sram_array.sv`, `cim_col_slice.sv`, `cim_icg_cell.sv` | 8 weight sub-banks, bit-serial sequencer, WFS, zero-skip |
| Analog wrapper | `rtl/cim_analog_16x16_wrap.sv`, `sar_adc10_col_bank.sv` | instantiates 4 × `cim_bank_16x4`, EOC timeout |
| DMA | `rtl/tpu_dma_2d.sv` | 2D strided transfers, streams into inactive weight banks |
| SFU | `rtl/tpu_sfu.sv` | softmax, LayerNorm, GELU, SiLU, ReLU, requantise |
| Memories | `rtl/sky130_sram_*.v`, `sram_bank_arb_1rw1r.sv` | OpenRAM macros + per-bank arbiters |
| Top | `rtl/cim_soc_top.sv` | memory map in [isa.md](isa.md) |

Next: [4 · Layout](04_layout.md)
