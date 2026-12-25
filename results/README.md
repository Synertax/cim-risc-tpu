# Results – raw evidence

These are the logs behind every number in [docs/05_results.md](../docs/05_results.md) and the [spec sheet](../docs/SPEC_SHEET.md). They belong to the v3 chip (25 Dec 2026); the logs of the previous chip are at the tag `v2-signoff`. They are copied from the run directories unchanged (except where a file name ends in `_tail`, which is the last lines of a very large log with repeated simulator warnings removed).

| Folder | What's inside | Key line to look for |
|---|---|---|
| `signoff/04_signoff.log` | The 8 full-chip signoff gates | `PNR_V2_FULL_SIGNOFF PASSED!` |
| `signoff/04e_drc_summary.log` | KLayout DRC per region, filled and unfilled | `NON_OPENRAM_DRC_VIOLATIONS=0` |
| `signoff/04e_magic_drc.rpt` | Magic DRC count | `COUNT: 0` |
| `signoff/04e_netgen_lvs_tail.log` | End of Netgen LVS | `Circuits match uniquely.` |
| `sta/` | OpenSTA reports: ss setup, ff hold, 2× Miller stress | `worst slack` |
| `gls/` | Gate-level and RTL simulation logs, LEC logs, `04d_power_gls.log` (the load for the supply check) | `PASSED` |
| `power/` | Power and cycles of single products on the routed netlist (tt 1.80 V) | – |
| `nn/04d_nn_gls.log` | Neural network on the post-route netlist | `Top-1=16/16` |
| `ir_em/` | IR drop and EM for VPWR, VGND, AVDD, AVSS. `04c_ir_em_real_delays.log` is a cross-check with extracted delays | `IR_SUMMARY`, `EM_SUMMARY` |
| `analog/*.csv` | SPICE measurements extracted by `tools/extract_analog_results.py` | – |
| `dv_audit/audit_summary.log` | Audit of the RTL and the three hard macros, with the CPU of this chip | every line `PASS` |

Analog SPICE decks and logs are in [`analog/sim/`](../analog/sim).
