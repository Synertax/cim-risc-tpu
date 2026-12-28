# `openram_repaired`: the two SRAMs of the chip with a repaired read path

The 1 KB and 2 KB OpenRAM memories of the PDK (`sky130_sram_1kbyte_1rw1r_32x256_8`, `sky130_sram_2kbyte_1rw1r_32x512_8`) give wrong data at low voltage and in the cold. In simulation of their layout this starts below 1.8 V at 25 °C in the slow corner, and at −40 °C it happens up to 1.95 V.

**Cause.** The column selector consists of NMOS transistors only. It passes at most the supply minus one threshold, 0.9 V at 1.6 V and −40 °C. That is too low for the PMOS input of the sense amplifier, which then keeps its old value.

**Repair.** Three PMOS per output bit and port (0.55 / 0.15 µm) charge the two inputs of the sense amplifier to the full supply before every read, together with the bit lines. They sit in free N-well beside the amplifier. 192 transistors per memory, nothing else changes: same size, same pins, same cell names. The LEF and the Verilog model of the PDK stay valid.

| File | Content |
|---|---|
| `sky130_sram_*.gds.gz` | Repaired layouts. **The cell names are those of the PDK, so take care that a chip gets these and not the PDK's** |
| `lib/` | Timing from the simulated layout at four corners. They replace the PDK's file and `openram_derate.tcl` |
| `add_precharge.py` | Draws the repair into the layouts of the PDK |
| `make_lib.py`, `timing.json` | Write the timing files |

## Timing

| Simulated from the layout, ns | slow, 1.60 V, −40 °C | slow, 1.60 V, 100 °C | typical, 1.80 V, 25 °C | fast, 1.95 V, −40 °C |
|---|---|---|---|---|
| Read after the falling clock edge, 2 KB | 10.75 | 9.63 | 5.15 | 3.12 |
| Read after the falling clock edge, 1 KB | 10.36 | 9.10 | 4.96 | 2.99 |
| Output stays valid after the rising edge, at least | 3.2 | 2.6 | 1.4 | 0.9 |
| Inputs must stay after the rising edge | 0.7 | 0.6 | 0.4 | 0.2 |

The PDK's file says 0.4 ns for the read and −0.06 ns for the hold time of the inputs. The hold time is longer because the clock passes a buffer inside the memory before it reaches the input flip-flops.

## Checked

- KLayout sign-off rules on both whole memories, and Magic rules on the changed cells: 0 violations.
- Transistors extracted with Magic and compared with the original: 192 more, three for each bit and port, everything else the same circuit.
- All new metal lies inside the blockages of the PDK's LEF.
- 76 of 76 reads right, simulated from the extracted layouts. 2 KB port 1: five corners × −40, 25, 100 °C × 1.60, 1.80, 1.95 V; the other ports at 9 to 11 of these points. 9 of 9 writes right; in the 1 KB memory they are as fast as before the repair.

## Not covered

- Mismatch between the two sides of a sense amplifier. It sees 0.8 V or more when it switches.
- Resistance of the wires inside the memory. With 1.5 times the wire capacitance the slowest read takes 13.1 ns instead of 10.7.
- The setup times and the output slopes are still the PDK's.
