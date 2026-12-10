#!/usr/bin/env python3
"""Render true-GDS images of cim_soc_top_pnr (v2) for the project README.

Run inside the iic-osic-tools container:
  klayout -zz -r render_readme_gds.py
Writes PNGs to /foss/designs/Digital/cim_risc_tpu/docs/img/.
"""
import os
import pya

ROOT = "/foss/designs/Digital/cim_risc_tpu"
GDS = f"{ROOT}/layout/cim_soc_top/pnr_v2/work/cim_soc_top_pnr.gds"
LYP = "/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.lyp"
OUT = f"{ROOT}/docs/img"
os.makedirs(OUT, exist_ok=True)

view = pya.LayoutView()
view.set_config("background-color", "#0d1117")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
view.set_config("cell-box-visible", "false")
cv_idx = view.load_layout(GDS, True)
view.load_layer_props(LYP)
view.max_hier()


def render(name, box_um, w, h, hide=()):
    it = view.begin_layers()
    while not it.at_end():
        lp = it.current()
        lp.visible = not any(tok in lp.name for tok in hide) if lp.name else True
        view.set_layer_properties(it, lp)
        it.next()
    view.zoom_box(pya.DBox(*box_um))
    path = f"{OUT}/{name}"
    view.save_image(path, w, h)
    print("WROTE", path)


# Close-up of one analog bank & std-cells use the PDK palette
render("chip_bank0_zoom_gds.png", (295, 2350, 775, 2510), 2400, 800)
# Std-cell sea close-up (digital core: cim_sram_array weight store)
render("chip_stdcell_zoom_gds.png", (1100, 1300, 1160, 1330), 2000, 1000)

# Chip-scale views: custom metal-only palette (readable at 2.6 mm scale)
CUSTOM = [  # (layer, dt, name, fill, frame, dither, transparent)
    (235, 4, "boundary", 0x8B949E, 0xC9D1D9, 1, True),
    (65, 20, "diff", 0x1F2937, 0x1F2937, 0, False),
    (68, 20, "met1", 0x1E3A8A, 0x1E3A8A, 2, False),
    (69, 20, "met2", 0x0E7490, 0x0E7490, 2, False),
    (70, 20, "met3", 0x059669, 0x10B981, 3, False),
    (71, 20, "met4", 0xD97706, 0xF59E0B, 5, False),
    (72, 20, "met5", 0xE11D48, 0xFB7185, 9, False),
]
view.clear_layers()
for ly, dt, nm, fill, frame, dith, transp in CUSTOM:
    lp = pya.LayerPropertiesNode()
    lp.source = f"{ly}/{dt}@1"
    lp.name = nm
    lp.fill_color = fill
    lp.frame_color = frame
    lp.dither_pattern = dith
    lp.transparent = transp
    view.insert_layer(view.end_layers(), lp)
# Full chip (2600 x 2600 um)
render("chip_full_gds.png", (-20, -20, 2620, 2620), 2000, 2000)
# North analog bay: 4x cim_bank_16x4 + guard ring
render("chip_analog_bay_gds.png", (230, 2300, 2370, 2570), 2400, 300)
