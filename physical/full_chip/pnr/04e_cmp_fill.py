#!/usr/bin/env python3
"""Stage 4e: Analog-Keepout CMP Dummy Metal Fill (met1-met5) with KLayout, in areas that run side by side.

Reads work_v3/cim_soc_top_pnr.gds, adds unclipped DRC-clean dummy fill tiles on
met1-met5 strictly outside the North Analog Bay keepout (230, 2310)-(2370, 2566)
and at conservative spacing from all existing metal (all hierarchy levels),
and writes work_v3/cim_soc_top_pnr_filled.gds + work_v3/04e_cmp_fill.log.
"""
import os
import pya

PNR = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(PNR, "work_v3")
IN_GDS = os.path.join(WORK, "cim_soc_top_pnr.gds")
OUT_GDS = os.path.join(WORK, "cim_soc_top_pnr_filled.gds")

# Die 2600 x 2600 um, keepout = North Analog Bay (230, 2310)-(2370, 2566) um
DIE_MARGIN_UM = 15.0
DIE_UM = 2600.0
KEEPOUT_UM = (230.0, 2310.0, 2370.0, 2566.0)

# Layer specs: (name, gds_layer, gds_dtype, tile_um, pitch_um, clearance_um, target_max_pct)
# Sky130A min rules:
#   met1/2: w>=0.14, s>=0.14 (wide>=0.28), area>=0.083
#   met3/4: w>=0.30, s>=0.30 (wide>=0.40), area>=0.240
#   met5:   w>=1.60, s>=1.60,              area>=4.000
LAYERS = [
    ("met1", 68, 20, 1.60, 3.20, 2.00, 48.0),
    ("met2", 69, 20, 1.60, 3.20, 2.00, 48.0),
    ("met3", 70, 20, 1.60, 3.20, 2.00, 45.0),
    ("met4", 71, 20, 1.60, 3.20, 2.00, 45.0),
    ("met5", 72, 20, 2.40, 4.80, 3.20, 35.0),
]


# Every area is a whole number of pitches (3.2 and 4.8 um), so its border never cuts through a fill tile.
AREA_UM = 240.0
BORDER_UM = 10.0  # Each area sees the metal this far around it, more than the largest clearance


def um(v_um: float, dbu: float) -> int:
    return int(round(v_um / dbu))


def main():
    assert os.path.exists(IN_GDS), f"Missing {IN_GDS}"
    ly = pya.Layout()
    ly.read(IN_GDS)
    top = ly.top_cell()
    dbu = ly.dbu
    die_area = (DIE_UM * DIE_UM) / (dbu * dbu)

    fill_cell = ly.create_cell("CMP_DUMMY_FILL")
    top.insert(pya.CellInstArray(fill_cell.cell_index(), pya.Trans()))

    fill_bounds = pya.Box(
        um(DIE_MARGIN_UM, dbu),
        um(DIE_MARGIN_UM, dbu),
        um(DIE_UM - DIE_MARGIN_UM, dbu),
        um(DIE_UM - DIE_MARGIN_UM, dbu),
    )
    keepout_box = pya.Box(
        um(KEEPOUT_UM[0], dbu),
        um(KEEPOUT_UM[1], dbu),
        um(KEEPOUT_UM[2], dbu),
        um(KEEPOUT_UM[3], dbu),
    )
    # Also exclude bounding boxes of all 13 hard macros from met1-met4 dummy fill
    # so macro internal routing / PDN / OpenRAM cells never receive external fill overlap.
    macro_prefixes = ("sky130_sram_", "cim_risc_core", "tpu_dma_2d", "tpu_sfu", "cim_bank_16x4")
    macro_excl = pya.Region()
    for inst in top.each_inst():
        cname = inst.cell.name
        if cname.startswith(macro_prefixes):
            macro_excl.insert(inst.bbox().enlarged(um(2.0, dbu)))
    macro_excl.merge()

    print("=== STAGE 4E ANALOG-KEEPOUT CMP DUMMY FILL (met1-met5) ===")
    print(f"Input:  {IN_GDS} (dbu={dbu} um, top={top.name})")
    print(f"Analog Keepout: {KEEPOUT_UM} um")

    x0_b = fill_bounds.left
    y0_b = fill_bounds.bottom
    x1_b = fill_bounds.right
    y1_b = fill_bounds.top

    for lname, glay, gdt, tile_um, pitch_um, clr_um, _ in LAYERS:
        li = ly.find_layer(glay, gdt)
        if li is None:
            li = ly.layer(glay, gdt)
        closed = pya.Region(keepout_box.enlarged(um(clr_um, dbu)))
        if lname != "met5":
            closed += macro_excl

        # Generate coarse candidate grid inside fill_bounds excluding keepout quickly
        tile_dbu = um(tile_um, dbu)
        pitch_dbu = um(pitch_um, dbu)
        cand = pya.Region()
        kx0, ky0, kx1, ky1 = keepout_box.left, keepout_box.bottom, keepout_box.right, keepout_box.top
        y = y0_b
        row_idx = 0
        while y + tile_dbu <= y1_b:
            x_off = (pitch_dbu // 2) if (row_idx % 2 == 1) else 0
            x = x0_b + x_off
            while x + tile_dbu <= x1_b:
                # Quick skip inside analog keepout
                if not (x + tile_dbu > kx0 and x < kx1 and y + tile_dbu > ky0 and y < ky1):
                    cand.insert(pya.Box(x, y, x + tile_dbu, y + tile_dbu))
                x += pitch_dbu
            y += pitch_dbu
            row_idx += 1

        # Keep only complete, unclipped tiles that do not touch a closed area or the surroundings of any metal
        kept, metal = pya.Region(), pya.Region()
        tp = pya.TilingProcessor()
        tp.threads = int(os.environ.get("THREADS", "4"))
        tp.dbu = dbu
        tp.tile_origin(DIE_MARGIN_UM, DIE_MARGIN_UM)
        tp.tile_size(AREA_UM, AREA_UM)
        tp.tile_border(BORDER_UM, BORDER_UM)
        n = -int(-(DIE_UM - 2 * DIE_MARGIN_UM) // AREA_UM)
        tp.tiles(n, n)
        tp.input("metal", ly, top.cell_index(), li)
        tp.input("cand", cand)
        tp.input("closed", closed)
        tp.var("clearance", um(clr_um, dbu))
        tp.output("kept", kept)
        tp.queue("_output(kept, cand.not_interacting(metal.sized(clearance) + closed))")
        tp.execute(lname)

        # The metal area, for the density. The pieces of the areas do not overlap, so their areas add up.
        tp = pya.TilingProcessor()
        tp.threads = int(os.environ.get("THREADS", "4"))
        tp.dbu = dbu
        tp.tile_size(AREA_UM, AREA_UM)
        tp.input("metal", ly, top.cell_index(), li)
        tp.output("metal_out", metal)
        tp.queue("_output(metal_out, metal.merged)")
        tp.execute(lname + " area")
        metal.merged_semantics = False
        pre_area = metal.area()
        pre_pct = 100.0 * pre_area / die_area
        # Double-check zero overlap with keepout
        bay_hits = kept.interacting(pya.Region(keepout_box)).count()
        assert bay_hits == 0, f"ERROR: {bay_hits} fill tiles on {lname} touched Analog Bay keepout!"

        fill_cell.shapes(li).insert(kept)
        fill_cnt = kept.count()
        fill_area = kept.area()
        post_pct = 100.0 * (pre_area + fill_area) / die_area
        print(
            f"  {lname:4s} ({glay}/{gdt}): pre={pre_pct:5.2f}% -> post={post_pct:5.2f}% "
            f"(+{post_pct - pre_pct:5.2f}%, tiles={fill_cnt}, tile={tile_um}um, pitch={pitch_um}um, clr={clr_um}um, keepout_hits={bay_hits})"
        )

    ly.write(OUT_GDS)
    print(f"Wrote {OUT_GDS}")
    print("PNR_STAGE4E_CMP_FILL PASSED!")


if __name__ == "__main__":
    main()
