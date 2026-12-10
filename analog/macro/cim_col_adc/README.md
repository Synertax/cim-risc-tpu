# `cim_col_adc` — Sky130A Hard Analog/Mixed-Signal IP Macro

16-Row Charge-Domain Compute-In-Memory (CIM) Column + 4-Bit pMOS-Only WFS SAR ADC (`0` Magic DRC, `0` Antenna, `0` KLayout MR DRC, Netgen LVS match `407/407` with `352` `cim_ucap`, `-0.47%` cap-conserved True Connected RC-PEX, `5.59–6.88σ` comparator MC, `28/28` `ff_mm` settling MC `> 11σ`).

## Package Contents
- `cim_col_adc.gds` — Re-originated signoff GDSII: `(0.000, 0.000) → (111.000, 114.960) µm` (exact match to `ORIGIN 0 0` LEF)
- `cim_col_adc.lef` — LEF 5.7 abstract (`CLASS BLOCK`, `ORIGIN 0.000 0.000`, `SIZE 111.000 BY 114.960`, 38 bottom-edge `met2` pins, full-coverage `OBS` on `li1..met4` + `met5` keepout over `cim_comp_p` and MOM arrays)
- `lib/cim_col_adc_{ss_100C_1v60,tt_025C_1v80,ff_n40C_1v95}.lib` — 3-corner NLDM Liberty (full-conversion `hold_falling` on unlatched `ACT`/`W`, true Cycle-1 `Q3..Q0` & `k=0` `EOC` fast-corner min-delays, `clear`-only output fall arcs)
- `verilog/{cim_col_adc_bb.v,cim_col_adc.v,tb_cim_col_adc_macro.v}` — Blackbox stub (`USE_POWER_PINS`), behavioral co-sim model with live mid-conversion `ACT`/`W` violation detection, and self-checking testbench

## Integration Requirements (Chip-Level)
1. **STA Corner Usage:** Use `ss_100C_1v60.lib` for **max/setup** signoff (`t_EOC ≤ 26.91 ns` at `1.0 ns` slew, `min_pulse_width_high = 4.50 ns`) and `ff_n40C_1v95.lib` for **min/hold** signoff (`Q3` Cycle-1 `1.25 ns`, `k=0` `EOC` `7.90 ns`). Do not run setup on `ff` or hold on `ss`.
2. **Unlatched `ACT0..15` & `W0..15` Stability:** Bitcells drive `DRV = AND3(ACT, W, PREB)` with **no input latch**. All `ACT*` and `W*` inputs MUST remain stable throughout the entire `PRE = 0` conversion window (`hold_falling = 27.40 ns` at `ss`).
3. **RTL `EOC` Timeout / Clamping:** Valid WFS range is `k = 0..8` (`t_EOC ≤ 25.81 ns` nom / `26.91 ns` `+5σ` at `ss 100 °C 1.60 V, 1.0 ns PRE`). Out-of-range codes `k = 13..15` stall `EOC = 0`; wrap with a `28–30 ns` digital timeout.
4. **Power Strapping (`met4`/`met3`):** Internal `met4` `VDD`/`VSS` stripes are `1.04 µm` tall (below Sky130A `1.18 µm` `via4.1 + 2×via4.4` minimum), and LEF `OBS met4` sits flush against them. In a LEF-based PnR flow, connect chip power on the exposed `met4`/`met3` pins at the macro edges (for `met5`/`via4` strapping, use `cim_bank_16x4`, which widens `met4` locally at the layout level).
5. **Metal Fill Keepout:** Exclude or apply strictly L/R-symmetric dummy fill over the dual MOM cap arrays (`y = 72..115 µm`) and `cim_comp_p` (`x = 45..66.5 µm, y = 25.5..63 µm`).
