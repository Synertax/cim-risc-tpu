# 4 · Physical layout

Every picture on this page is rendered from the real GDS (KLayout / custom renderers in `physical/`), not drawn by hand. They go from the full chip down to the capacitor array.

---

## 4.1 Full chip – 2.6 mm × 2.6 mm

<p align="center"><img src="img/layout/chip_full_gds.png" width="720" alt="Full-chip GDS"></p>

<p align="center"><img src="img/floorplan.svg" width="900" alt="Annotated floorplan"></p>

| Region | Contents |
|---|---|
| Top edge | **Analog bay**: 4 × `cim_bank_16x4` behind a p+/n+ guard ring, on its own AVDD/AVSS grid |
| Right | 6 OpenRAM SRAM macros (4 KB instruction, 4 KB data, 2 × 1 KB ping-pong scratchpads) |
| Left | `cim_risc_core` (CPU) and `tpu_sfu` hard macros |
| Bottom | `tpu_dma_2d` hard macro and scratchpad arbiters |
| Centre | standard-cell glue: CIM controller, 2 KB weight store, MMIO, clock tree |

Design choices visible in the layout:

- **Split power:** the analog bay has a dedicated met5 AVDD/AVSS mesh, separate from the digital VPWR/VGND grid, so digital switching noise does not reach the comparators.
- **met5 keep-outs** over the comparators and MOM capacitor arrays (declared in the bank LEF as obstructions).
- **Guard ring** around the bay to collect substrate noise.

## 4.2 Analog bay – four CIM banks

<p align="center"><img src="img/layout/chip_analog_bay_gds.png" alt="Analog bay"></p>

## 4.3 One `cim_bank_16x4` macro (461 × 138 µm)

<p align="center"><img src="img/layout/cim_bank_16x4_layout.png" alt="cim_bank_16x4 layout"></p>

Four identical `cim_col_adc` columns on a 114.08 µm pitch. In each column: **top** – two capacitor arrays (left = 16-row compute column, right = CDAC); **middle** – the comparator inside its guard ring; **bottom** – the SAR logic strip. The 16 shared activation lines enter along the bottom edge and fan out to all 4 columns (each line carries an N+ antenna diode).

Close-up as placed in the chip:

<p align="center"><img src="img/layout/chip_bank0_zoom_gds.png" alt="Bank 0 in the chip"></p>

## 4.4 One column `cim_col_adc` (111 × 115 µm)

<p align="center"><img src="img/layout/cim_col_adc_layout.png" width="720" alt="cim_col_adc layout"></p>

Signed off on its own: 0 Magic DRC, 0 KLayout DRC, 0 antenna, Netgen LVS match 407/407 devices (352 unit capacitors).

## 4.5 Capacitor pair – compute column + DAC

<p align="center"><img src="img/layout/cim_cap_pair_layout.png" alt="Matched capacitor arrays"></p>

Left: the 16-row compute array, `CBL` collected at the bottom. Right: the CDAC, with the binary bit groups `DRV_B0..B3` brought out at the bottom. Both use the **same unit capacitor, the same array size, and dummy columns on both edges**, which is what makes the comparison ratiometric (see [theory §1.4](01_theory.md#14-reading-the-answer-the-sar-adc)). The precharge switches sit between the arrays on a short shared `PRE_SW` line.

## 4.6 Comparator `cim_comp_p`

<p align="center"><img src="img/layout/cim_comp_p_layout.png" width="640" alt="Comparator layout"></p>

Symmetric layout of the pre-amp (top) and latch (bottom), mirrored about the vertical centre line so `INP`/`INN` see the same parasitics.

## 4.7 Digital hard macros

| `cim_risc_core` (613 × 624 µm) |
|---|
| <img src="img/layout/cim_risc_core_pretty.png" alt="CPU macro"> |

| `tpu_sfu` (578 × 589 µm) | `tpu_dma_2d` (280 × 280 µm) |
|---|---|
| <img src="img/layout/tpu_sfu_pretty.png" alt="SFU macro"> | <img src="img/layout/tpu_dma_2d_pretty.png" alt="DMA macro"> |

## 4.8 Standard-cell detail (60 × 30 µm)

<p align="center"><img src="img/layout/chip_stdcell_zoom_gds.png" alt="Standard-cell close-up"></p>

---

### Getting the full GDS

The merged, filled full-chip GDS (`cim_soc_top_pnr_filled.gds`) is about 270 MB, over GitHub's 100 MB file limit, so it is not committed. Regenerate it with `physical/full_chip/pnr/04_gds_merge.py` + `04e_cmp_fill.py`, or attach it to a GitHub Release. The analog macros' GDS (≈1 MB each) *are* committed under [`analog/macro/`](../analog/macro).

Next: [5 · Results – expected vs. actual](05_results.md)
