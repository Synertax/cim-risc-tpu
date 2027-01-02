# `cim_bit_supply`: supplies of the in-memory block

The drawn neighbours of `cim_bit_macro`. They turn the supply rules of its README into layout.

| Cell | Size | Place | Content |
|---|---|---|---|
| `cim_bit_supply` | 130 × 1350.29 µm | At the right edge of the block | Capacitor of the main supply (6,327 pfet fingers of 10 × 2 µm, 916 pF, `VDDM` to `VSSM`) and the 0.25 V source `VCM`: five resistors (three in series to `VDDQ`, two in parallel to `VSSQ`) and 201 pF of MIM capacitor |
| `cim_bit_qcap` | 572.23 × 36 µm | Above and below the block | Capacitor of the quiet supply (747 fingers each, 216 pF for both, `VDDQ` to `VSSQ`). Signals can cross it on metals 2 to 4 between its four rails |

| File | Content |
|---|---|
| `supply.py` | Draws both cells in KLayout. `resistor.gds` is one `res_high_po_2p85` from Magic |
| `lef.py` | Writes the two LEF files |
| `corridors.txt` | Supply rows of the block at its edges: net, layer, edge, x and y range |
| `check.sh` | Design rules in KLayout and Magic, extraction. `net.py` counts the extracted devices per net |

The scripts expect this folder as `/fp/cap` and `corridors.txt` in `/fp/out`. The layout file (52 MB) is not stored: `draw.sh` writes it again in a few seconds.

## Results

- No design rule violations in KLayout and in Magic. A planted spacing error and a planted short are both found.
- The extracted devices and nets are the intended ones.
- SPICE of the block with these values, each with its worst pattern: the right code in all 10 cases (slow −40 °C and 100 °C, fast −40 °C). The last decision of the converter moves by at most 0.02 counts.
- At the heaviest load the rest of the chip draws 1.25 nC per cycle at 1.60 V. On a shared supply the block would see dips of about 470 mV. It therefore has pins of its own (`VDDM`, `VSSM`, `VDDQ`, `VSSQ`) at the right edge of the chip.
