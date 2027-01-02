# Floor plan of the chip with the in-memory block

Floor plan, placement, clock tree and repairs along a trial route for `cim_soc_top_pnr`, with the CPU v12, DMA v5 and vector unit v12 layouts, the repaired SRAMs and `cim_bit_macro`. The detailed route, filling and signoff are not part of it. The scripts in `../pnr` belong to the finished v3 chip, apart from `cim_soc_top_pnr.sv`, `00_synth.sh` and `pnr_rc_cal.tcl`, which are used here too.

`run.sh` runs everything. The chip in the results was made with the same commands, started one by one; `run.sh` as a whole has not been run yet. 2.92 × 2.80 mm, clock 28 ns.

| File | Content |
|---|---|
| `floor.tcl`, `own_supply.tcl` | Blocks, rows, supply grid, pins. The in-memory block has its own supplies with `analog/macro/cim_bit_supply` |
| `place.tcl`, `capture.tcl` | Placement. First the output registers of the memories go beside their pins, and the cells at the `PRE` and `TD` pins beside the in-memory block |
| `flow.tcl`, `gated.tcl` | Trial route, repairs, clock tree, buffers for the 1,024 weight clocks |
| `last.tcl` | Last repair at one corner |
| `final.tcl`, `final.sh` | All corners and the rules of the in-memory block, each along a fresh trial route |
| `cons.tcl`, `common.tcl`, `dont_use.tcl` | Constraints, files, cells left out |
| `gate_sim.sh`, `power_sim.sh`, `power.tcl` | Gates of the chip and of the three blocks: random products, heaviest load, power |
| `where.py`, `nets.py` | Map of crowded places in a route, and the nets in them |
| `merge.py`, `pictures.py` | Real layouts of all cells in one file, pictures from KLayout |
| `rtl_check/` | The exact array before and after the timing changes, side by side. Takes 5 to 25 minutes |

## What to know before changing something

- **Repair along real routes only.** With straight lines the tool puts buffers on top of blocks. They end up in the gaps beside them and block the wires there.
- **Trust a fresh route only.** The same placement routed twice differs by up to 1.5 ns on single paths.
- **More reserve is not better.** With a margin of 1.6 ns the extra buffers crowded the chip, and the missing tracks went from 1,000 to 13,000.
- **No wires where no cells fit.** Behind the in-memory block and above the CPU, signal wires are closed off. Buffers for such wires landed up to 0.7 mm away.
- **The corridor between CPU and in-memory block needs 370 µm.** With 310 µm about 1,500 tracks were missing.
- **About 775 missing tracks at the top and bottom edge of the in-memory block come from the router's grid.** The pins lie at the edge, in cells that are partly blocked. An earlier detailed route of block and controller had no violations.
- **The address pins of the memories have a slew limit of 0.04 ns in their models**, which no buffer reaches. They are left out of the repair.
