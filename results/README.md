# Results – raw evidence

These are the logs behind every number in [docs/05_results.md](../docs/05_results.md) and the [spec sheet](../docs/SPEC_SHEET.md). They are copied from the run directories unchanged (except where a file name ends in `_tail`, which is the last lines of a very large log with repeated simulator warnings removed).

| Folder | What's inside | Key line to look for |
|---|---|---|
| `signoff/04_signoff_v2.log` | The 8 full-chip signoff gates | `PNR_V2_FULL_SIGNOFF PASSED!` |
| `signoff/04e_drc_summary.log` | KLayout DRC per region, filled and unfilled | `NON_OPENRAM_DRC_VIOLATIONS=0` |
| `signoff/04e_magic_drc.rpt` | Magic DRC count | `COUNT: 0` |
| `signoff/04e_netgen_lvs_tail.log` | End of Netgen LVS | `Circuits match uniquely.` |
| `sta/` | OpenSTA reports: ss setup, ff hold, 2× Miller stress | `worst slack` |
| `gls/` | Gate-level and RTL simulation logs, LEC logs | `PASSED` |
| `nn/04d_nn_gls.log` | Neural network on the post-route netlist | `Top-1=16/16` |
| `ir_em/` | IR drop and EM for VPWR, VGND, AVDD, AVSS | `IR_SUMMARY`, `EM_SUMMARY` |
| `analog/*.csv` | SPICE measurements extracted by `tools/extract_analog_results.py` | – |
| `dv_audit/audit_summary.log` | Earlier (v1, 26 Nov) DV audit. Its `gls0_nn FAIL` line is a job that did not run (empty log) and is superseded by `nn/04d_nn_gls.log`. | – |

Analog SPICE decks and logs are in [`analog/sim/`](../analog/sim).
