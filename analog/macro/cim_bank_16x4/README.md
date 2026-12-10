# `cim_bank_16x4` — Sky130A 4-Column Tiled 16×4 Charge-Domain CIM Bank Macro

Modular 16-row × 4-column tiled Compute-in-Memory Hard IP Macro instantiating `4×` committee-verified `cim_col_adc` columns unmodified by reference (`PITCH_X = 114.08 µm`, exact `248 × 0.46 µm` OpenROAD grid, `3.08 µm` inter-column isolation gap). Four `cim_bank_16x4` macros tile cleanly into a full `16×16` array matching `Digital/cim_risc_tpu`.

## Physical & Verification Summary
- **Dimensions:** `461.170 × 137.760 µm` — re-originated cleanly to `(0.000, 0.000)` (`ORIGIN 0.000 0.000`, `FOREIGN 0.000 0.000`, `63,530.8 µm²`)
- **Physical Signoff:** `0` Magic `drc(full)`, `0` Magic `antennacheck` (16 N+ plasma antenna diodes on shared `ACT[15:0]` bus), `0` KLayout `sky130A_mr.drc (feol+beol+offgrid)` on both `work/` and re-originated `macro/` GDS
- **LVS:** Netgen LVS match (`20/20` top devices = `4× cim_col_adc` + `16× sky130_fd_pr__diode_pw2nd_05v5`, `103/103` bank nets, `407/407` devices inside `cim_col_adc` with `352` `cim_ucap`)
- **PDN & Routing Keepouts:** Continuous `met4` rail stitching + 3-trunk `3.20 µm` `met5` mesh (`VSS`, digital `VDD`, dedicated analog comparator `VDD` at `y_lef = 81.8..85.0 µm`) strapped by `60×` `via4` cuts; LEF `OBS` shields `100%` of internal `met2`/`met3`/`met4` AND blocks chip-level `met5` over both comparators (`52.7..81.8 µm`) and MOM capacitor arrays (`85.0..137.76 µm`).
- **Interface (`103` pins):** Shared `PRE`, `ACT0..ACT15` (`17`, fed from Col 2 bottom edge with `228/114 µm` bus arms), per-column `C0..C3_W0..15` (`64`), `C0..C3_Q3..Q0` (`16`), `C0..C3_EOC` (`4`) on bottom-edge `met2`, plus `VDD`/`VSS` on `met5`.

## Integration Rules
1. **STA Corner Usage:** Use `ss_100C_1v60.lib` for **max/setup** signoff (`min_pulse_width_high = 4.50 ns`, matching the `4.45 ns` 50%–50% pulse verified at `ss`) and `ff_n40C_1v95.lib` for **min/hold** signoff (`Q3` Cycle-1 `1.30 ns`, `k=0` `EOC` `8.05 ns`). Do not run setup on `ff` or hold on `ss`.
2. **Unlatched `ACT0..15` & `C*_W0..15` Stability:** All `ACT*` and `W*` inputs MUST remain stable throughout the entire `PRE = 0` conversion window (`hold_falling = 28.10 ns` at `ss`).
3. **RTL `EOC` Timeout & Local Decap:** Valid WFS range is `k = 0..8`; `k = 13..15` stalls `EOC = 0` and requires a `28–30 ns` digital timeout wrapper. Place `≥ 2 pF` local standard-cell filler decap adjacent to the bank `met5` power rails to match the validated `≤ 52 mV` worst-case `ff` droop envelope.
4. **2-Cycle Distributed-RC + `L_pkg` Simultaneous Switching SPICE (`sim_bank.py`, Magic-extracted caps + analytical TCR-scaled bus/PDN R + `2 pF` flank decap):**
   - **48/48 conversions PASS** (`bank/sim/tb_bank2_*.log`): all `1,390` Magic-extracted bank caps (`505.56 fF` → `1,807` distributed elements) & `16` N+ antenna diodes placed on driven distributed RC nodes (zero caps on `0 Ω` sources), single-ended Col-0 flank PDN + `L_pkg = 0.5 nH` + BEOL TCR (`+25%` at `100 °C`), dynamic `ACT` switching, and back-to-back `k=8 → t_PRE_hi → k=0` recovery:
     - `ss 100 °C 1.60 V (1 ns PRE, t_PRE_hi = 4.0 ns)`: `16/16` PASS, `max t_EOC = 26.384 ns` (`k=8 skew = 60.2 ps`), `VDD droop = 15.39 mV`, `VSS bounce = 15.20 mV`, `E_c2 = 29.24 pJ`
     - `tt 25 °C 1.80 V (100 ps PRE, t_PRE_hi = 2.0 ns)`: `16/16` PASS, `max t_EOC = 14.444 ns` (`k=8 skew = 53.4 ps`), `VDD droop = 30.30 mV`, `VSS bounce = 30.27 mV`, `E_c2 = 35.95 pJ`
     - `ff -40 °C 1.95 V (50 ps PRE, t_PRE_hi = 1.2 ns)`: `16/16` PASS, `max t_EOC = 9.599 ns` (`k=0 min = 8.082 ns`, `t_Q3 = 2.68 ns`, `k=8 skew = 39.7 ps`), `VDD droop = 51.83 mV`, `VSS bounce = 50.54 mV`, `E_c2 = 41.19 pJ`
