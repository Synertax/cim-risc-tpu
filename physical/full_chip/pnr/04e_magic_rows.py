"""Split the merged layout into rows for Magic's design rule check. 04e_magic_drc.sh runs this with KLayout.

Magic needs more than 2.3 GB to hold the whole chip, which is too much to run several at once. The file of a row has
every cell and every wire that touches the row or a margin around it. Nothing is cut through, so no row shows an edge
that the chip does not have. Magic has its own views of the SRAMs and finds them by name, so only their outline is written.

Magic itself checks squares of 314.56 um, and their borders lie at half steps. The rows have the same borders.

Each row also gets one narrow piece of met1 beside the chip. Magic must report it. This shows that the check worked, at
the right place and with the right rules.
"""
import pya

STEP = 314.56
MARGIN = 40.0   # Magic looks 19.66 um around each square for the longest rule
bounds = [-10.0] + [STEP * (k + 0.5) for k in range(8)] + [2610.0]   # The chip is 2600 um high

ly = pya.Layout()
ly.read(gds)
full = ly.top_cell()
name = full.name
full.name = name + "_full"
part = ly.create_cell(name)
options = pya.SaveLayoutOptions()
options.format = "GDS2"
options.select_cell(part.cell_index())
um = 1.0 / ly.dbu
for sram in ("sky130_sram_1kbyte_1rw1r_32x256_8", "sky130_sram_2kbyte_1rw1r_32x512_8"):
    outline = ly.cell(sram).bbox()
    ly.cell(sram).clear()
    ly.cell(sram).shapes(ly.layer(235, 4)).insert(outline)
assert full.dbbox().bottom > -10.0 and full.dbbox().top < 2610.0, full.dbbox()

for i, (y0, y1) in enumerate(zip(bounds, bounds[1:])):
    area = pya.Box(full.bbox().left, round((y0 - MARGIN) * um), full.bbox().right, round((y1 + MARGIN) * um))
    part.clear()
    cells = shapes = 0
    for inst in full.each_touching_inst(area):
        part.insert(inst)
        cells += 1
    for layer in ly.layer_indexes():
        target = part.shapes(layer)
        for shape in full.shapes(layer).each_touching(area):
            target.insert(shape)
            shapes += 1
    y = (y0 + y1) / 2
    part.shapes(ly.layer(68, 20)).insert(pya.DBox(-6.0, y - 0.5, -5.9, y + 0.5))
    ly.write(f"{out}/row_{i}.gds", options)
    print(f"ROW {i} {y0:.2f} {y1:.2f} {y:.2f}  # from, to, planted error; {cells} cells and {shapes} shapes", flush=True)
print("MAGIC_ROWS WRITTEN")
