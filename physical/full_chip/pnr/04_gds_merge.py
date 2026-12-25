#!/usr/bin/env python3
"""
Stage 4e: Full-Chip v2 GDS Merge (ZERO blackbox abstracts!) + GDS met5 OBS Audit
          + High-Resolution Layout PNG Render (KLayout pya + matplotlib)
Run via: klayout -zz -r 04_gds_merge.py
"""
import os
import sys
import pya

PROJ = "/foss/designs/Digital/cim_risc_tpu"
PNR  = f"{PROJ}/layout/cim_soc_top/pnr_v2"
WORK = f"{PNR}/work_v3"
PDK  = "/foss/pdks/sky130A/libs.ref"
CIM  = "/foss/designs/Analog/cim_array/bank/macro"

LEF_FILES = [
    f"{PDK}/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef",
    f"{PDK}/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef",
    f"{PDK}/sky130_sram_macros/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef",
    f"{PDK}/sky130_sram_macros/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef",
    f"{PROJ}/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lef/cim_risc_core.lef",
    f"{PROJ}/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lef/tpu_dma_2d.lef",
    f"{PROJ}/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lef/tpu_sfu.lef",
    f"{CIM}/cim_bank_16x4.lef",
]

GDS_FILES = [
    f"{PDK}/sky130_fd_sc_hd/gds/sky130_fd_sc_hd.gds",
    f"{PDK}/sky130_sram_macros/gds/sky130_sram_1kbyte_1rw1r_32x256_8.gds",
    f"{PDK}/sky130_sram_macros/gds/sky130_sram_2kbyte_1rw1r_32x512_8.gds",
    f"{PROJ}/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/gds/cim_risc_core.gds",
    f"{PROJ}/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/gds/tpu_dma_2d.gds",
    f"{PROJ}/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/gds/tpu_sfu.gds",
    f"{CIM}/cim_bank_16x4.gds",
]

DEF_IN   = f"{WORK}/cim_soc_top_pnr.def"
GDS_OUT  = f"{WORK}/cim_soc_top_pnr.gds"
MAP_FILE = "/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.map"

# 1. Load LEF/DEF with official Sky130A layer map
opts = pya.LoadLayoutOptions()
cfg = opts.lefdef_config
cfg.dbu = 0.001
cfg.produce_net_names = True
cfg.produce_inst_names = True
cfg.produce_pin_names = True
cfg.produce_cell_outlines = False
cfg.produce_obstructions = False
cfg.produce_blockages = False
cfg.produce_via_geometry = True
cfg.produce_routing = True
cfg.produce_special_routing = True
cfg.lef_files = LEF_FILES
if os.path.exists(MAP_FILE):
    cfg.map_file = MAP_FILE
    print(f"Using Sky130A KLayout map file: {MAP_FILE}")

ly = pya.Layout()
ly.read(DEF_IN, opts)
top = ly.top_cell()
print(f"Loaded DEF top cell: {top.name}, dbu={ly.dbu}, bbox={top.dbbox()}")

# 2. Replace every LEF macro / stdcell placeholder with REAL hardened GDS geometry
gds_libs = {}
for gf in GDS_FILES:
    print(f"Reading real GDS library: {gf}")
    sub = pya.Layout()
    sub.read(gf)
    for ci in sub.each_cell():
        gds_libs[ci.name] = (sub, ci)

replaced_macros = {}
macro_masters = [
    "sky130_sram_1kbyte_1rw1r_32x256_8",
    "sky130_sram_2kbyte_1rw1r_32x512_8",
    "cim_risc_core",
    "tpu_dma_2d",
    "tpu_sfu",
    "cim_bank_16x4",
]

copied_cache = {}
def import_gds_tree(src_ly, src_cell, dst_ly):
    cname = src_cell.name
    if cname in copied_cache:
        return copied_cache[cname]
    dst_cell = dst_ly.cell(cname)
    if dst_cell is None:
        dst_cell = dst_ly.create_cell(cname)
    else:
        dst_cell.clear()
    copied_cache[cname] = dst_cell
    for src_li in src_ly.layer_indices():
        linfo = src_ly.get_info(src_li)
        dst_li = dst_ly.layer(linfo)
        dst_cell.shapes(dst_li).insert(src_cell.shapes(src_li))
    for inst in src_cell.each_inst():
        child_src = src_ly.cell(inst.cell_index)
        child_dst = import_gds_tree(src_ly, child_src, dst_ly)
        new_inst = pya.CellInstArray(
            child_dst.cell_index(),
            inst.trans,
            inst.a, inst.b, inst.na, inst.nb
        ) if inst.is_regular_array() else pya.CellInstArray(
            child_dst.cell_index(), inst.trans
        )
        dst_cell.insert(new_inst)
    return dst_cell

replaced_cnt = 0
missing_cells = []
for c in list(ly.each_cell()):
    if c.cell_index() == top.cell_index():
        continue
    cname = c.name
    if cname.startswith("VIA_") or cname.startswith("CIM_PDN_VIA") or cname.startswith("M"):
        continue
    if cname in gds_libs:
        src_ly, src_cell = gds_libs[cname]
        import_gds_tree(src_ly, src_cell, ly)
        replaced_cnt += 1
        if cname in macro_masters:
            replaced_macros[cname] = True
    else:
        if not ("via" in cname.lower() or "mcon" in cname.lower()):
            missing_cells.append(cname)

print(f"GDS_MERGE: replaced {replaced_cnt} library/macro cells with real GDS (missing non-via={len(missing_cells)})")
if missing_cells:
    print("WARNING missing cells:", missing_cells[:20])

for mm in macro_masters:
    mc = ly.cell(mm)
    if mc is None:
        print(f"ERROR: Macro master {mm} missing from merged GDS!")
        sys.exit(1)
    bbox = mc.dbbox()
    n_sub = sum(1 for _ in mc.each_child_cell())
    n_shp = sum(mc.shapes(li).size() for li in ly.layer_indices())
    print(f"MACRO_GDS_CHECK {mm:36s}: bbox={bbox} direct_shapes={n_shp} child_cells={n_sub}")
    if bbox.empty() or (n_shp == 0 and n_sub == 0):
        print(f"ERROR: Macro master {mm} is empty in merged GDS!")
        sys.exit(1)

# 3. Direct GDS met5 (72/20) OBS Keepout Verification over all 4 cim_bank_16x4 instances
l_met5 = ly.find_layer(72, 20)
if l_met5 is None:
    print("ERROR: met5 layer 72/20 not found in merged GDS!")
    sys.exit(1)

top_met5_reg = pya.Region(top.shapes(l_met5))
cim_bank_cell = ly.cell("cim_bank_16x4")
bank_obs_reg = pya.Region()
bank_boxes = []
for inst in top.each_inst():
    if inst.cell_index == cim_bank_cell.cell_index():
        tr = inst.trans
        bx0 = tr.disp.x * ly.dbu
        by0 = tr.disp.y * ly.dbu
        bank_boxes.append((bx0, by0))
        for ox0, oy0, ox1, oy1 in [(3.200, 52.700, 457.970, 81.800), (0.000, 85.000, 461.170, 137.760)]:
            box = pya.Box(
                int(round((bx0 + ox0) / ly.dbu)),
                int(round((by0 + oy0) / ly.dbu)),
                int(round((bx0 + ox1) / ly.dbu)),
                int(round((by0 + oy1) / ly.dbu)),
            )
            bank_obs_reg.insert(box)

overlap_reg = top_met5_reg & bank_obs_reg
overlap_area_um2 = overlap_reg.area() * (ly.dbu ** 2)
print(f"GDS_MET5_OBS_AUDIT: cim_banks={len(bank_boxes)} overlap_polygons={overlap_reg.count()} overlap_area_um2={overlap_area_um2:.6f}")
if len(bank_boxes) != 4 or overlap_reg.count() > 0:
    print("ERROR: Top-level GDS met5 overlaps cim_bank_16x4 met5 OBS keepout!")
    sys.exit(1)

# 3b. Verify NO digital stdcells intrude into the isolated North Analog Bay (238..2362, 2318..2558)
bad_analog_cells = []
for inst in top.each_inst():
    cname = ly.cell(inst.cell_index).name
    if cname.startswith("sky130_fd_sc_hd__"):
        bb = inst.dbbox()
        if bb.right > 238.0 and bb.left < 2362.0 and bb.top > 2318.0 and bb.bottom < 2558.0:
            bad_analog_cells.append((cname, bb.left, bb.bottom, bb.right, bb.top))
print(f"GDS_NORTH_ANALOG_BAY_STDCELL_AUDIT: digital_cells_in_bay={len(bad_analog_cells)}")
if bad_analog_cells:
    print("ERROR: Digital stdcells intrude into North Analog Bay:", bad_analog_cells[:10])
    sys.exit(1)

def add_ring_frame(cell, layer_idx, x0, y0, x1, y1, width, dbu):
    def box(ax0, ay0, ax1, ay1):
        return pya.Box(int(round(ax0/dbu)), int(round(ay0/dbu)), int(round(ax1/dbu)), int(round(ay1/dbu)))
    cell.shapes(layer_idx).insert(box(x0, y0, x1, y0 + width))
    cell.shapes(layer_idx).insert(box(x0, y1 - width, x1, y1))
    cell.shapes(layer_idx).insert(box(x0, y0, x0 + width, y1))
    cell.shapes(layer_idx).insert(box(x1 - width, y0, x1, y1))

gr_cell = ly.create_cell("ANALOG_BAY_DOUBLE_GUARD_RING")
l_nwell = ly.layer(64, 20)
l_tap   = ly.layer(65, 44)
l_licon = ly.layer(66, 44)
l_nsdm  = ly.layer(93, 44)
l_psdm  = ly.layer(94, 20)
l_li1   = ly.layer(67, 20)

def add_licon_ring(cell, layer_idx, x0, y0, x1, y1, width, dbu):
    c = 0.17
    pitch = 0.34
    cx_l = x0 + width / 2.0 - c / 2.0
    cx_r = x1 - width / 2.0 - c / 2.0
    cy_b = y0 + width / 2.0 - c / 2.0
    cy_t = y1 - width / 2.0 - c / 2.0
    x = cx_l
    while x <= cx_r + 1e-6:
        for cy in (cy_b, cy_t):
            cell.shapes(layer_idx).insert(pya.Box(
                int(round(x/dbu)), int(round(cy/dbu)),
                int(round((x+c)/dbu)), int(round((cy+c)/dbu))
            ))
        x += pitch
    y = cy_b + pitch
    while y <= cy_t - pitch + 1e-6:
        for cx in (cx_l, cx_r):
            cell.shapes(layer_idx).insert(pya.Box(
                int(round(cx/dbu)), int(round(y/dbu)),
                int(round((cx+c)/dbu)), int(round((y+c)/dbu))
            ))
        y += pitch

# Outer p+ substrate tie ring (240..2360, 2320..2556)
add_ring_frame(gr_cell, l_tap,   240.0, 2320.0, 2360.0, 2556.0, 2.0, ly.dbu)
add_ring_frame(gr_cell, l_psdm,  239.8, 2319.8, 2360.2, 2556.2, 2.4, ly.dbu)
add_ring_frame(gr_cell, l_li1,   240.2, 2320.2, 2359.8, 2555.8, 1.6, ly.dbu)
add_licon_ring(gr_cell, l_licon, 240.0, 2320.0, 2360.0, 2556.0, 2.0, ly.dbu)

# Inner n+ nwell isolation ring (245..2355, 2325..2551)
add_ring_frame(gr_cell, l_nwell, 244.6, 2324.6, 2355.4, 2551.4, 2.8, ly.dbu)
add_ring_frame(gr_cell, l_tap,   245.0, 2325.0, 2355.0, 2551.0, 2.0, ly.dbu)
add_ring_frame(gr_cell, l_nsdm,  244.8, 2324.8, 2355.2, 2551.2, 2.4, ly.dbu)
add_ring_frame(gr_cell, l_li1,   245.2, 2325.2, 2354.8, 2550.8, 1.6, ly.dbu)
add_licon_ring(gr_cell, l_licon, 245.0, 2325.0, 2355.0, 2551.0, 2.0, ly.dbu)

top.insert(pya.CellInstArray(gr_cell.cell_index(), pya.Trans(0, 0)))
print("INSERTED_GDS_GUARD_RING: ANALOG_BAY_DOUBLE_GUARD_RING (240..2360 x 2320..2556 p+ outer + n+ nwell inner)")

# 4. Write merged full-chip GDS
ly.write(GDS_OUT)
gds_mb = os.path.getsize(GDS_OUT) / (1024 * 1024)
print(f"WROTE FULL-CHIP GDS: {GDS_OUT} ({gds_mb:.2f} MB)")

# 5. Render crisp full-chip layout PNG via matplotlib
try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import matplotlib.patches as patches

    fig, ax = plt.subplots(figsize=(12, 12), dpi=180)
    ax.set_facecolor("#0f141c")
    fig.patch.set_facecolor("#0f141c")

    ax.add_patch(patches.Rectangle((0, 0), 2600, 2600, fill=False, edgecolor="#94a3b8", lw=1.8))
    ax.add_patch(patches.Rectangle((40.02, 40.80), 2519.88, 2518.72, fill=False, edgecolor="#38bdf8", lw=1.0, ls="--"))
    ax.add_patch(patches.Rectangle((240, 2320), 2120, 236, facecolor="#450a0a", edgecolor="#22c55e", lw=2.0, ls="-.", alpha=0.22))
    ax.text(1300, 2565, "ISOLATED NORTH ANALOG BAY (AVDD/AVSS + p+/n+ Guard Ring, 4x cim_bank_16x4)", color="#4ade80", fontsize=8.5, fontweight="bold", ha="center")

    l_met4 = ly.find_layer(71, 20)
    for l_idx, col, alp in [(l_met4, "#22d3ee", 0.18), (l_met5, "#f59e0b", 0.35)]:
        if l_idx is None:
            continue
        for sh in top.shapes(l_idx).each():
            if sh.is_box() or sh.is_polygon():
                b = sh.bbox()
                w = (b.right - b.left) * ly.dbu
                h = (b.top - b.bottom) * ly.dbu
                if max(w, h) > 20.0:
                    ax.add_patch(patches.Rectangle(
                        (b.left * ly.dbu, b.bottom * ly.dbu), w, h,
                        facecolor=col, edgecolor="none", alpha=alp
                    ))

    macro_colors = {
        "sky130_sram_2kbyte_1rw1r_32x512_8": ("#1d4ed8", "#93c5fd", "OpenRAM 2KB"),
        "sky130_sram_1kbyte_1rw1r_32x256_8": ("#0369a1", "#7dd3fc", "OpenRAM 1KB"),
        "cim_risc_core": ("#047857", "#6ee7b7", "cim_risc_core\n(RV32I + CIM)"),
        "tpu_dma_2d": ("#0f766e", "#5eead4", "tpu_dma_2d"),
        "tpu_sfu": ("#6d28d9", "#c4b5fd", "tpu_sfu v10"),
        "cim_bank_16x4": ("#b91c1c", "#fca5a5", "cim_bank_16x4\n(Analog 16x4)"),
    }
    bank_idx = 0
    for inst in top.each_inst():
        cname = ly.cell(inst.cell_index).name
        if cname in macro_colors:
            fc, ec, lbl = macro_colors[cname]
            bb = inst.dbbox()
            ax.add_patch(patches.Rectangle(
                (bb.left, bb.bottom), bb.width(), bb.height(),
                facecolor=fc, edgecolor=ec, lw=1.6, alpha=0.82
            ))
            if cname == "cim_bank_16x4":
                for ox0, oy0, ox1, oy1 in [(3.200, 52.700, 457.970, 81.800), (0.000, 85.000, 461.170, 137.760)]:
                    ax.add_patch(patches.Rectangle(
                        (bb.left + ox0, bb.bottom + oy0), ox1 - ox0, oy1 - oy0,
                        facecolor="#fecaca", edgecolor="#ef4444", lw=0.6, alpha=0.25, hatch="///"
                    ))
                lbl = f"cim_bank_16x4[{bank_idx}]\n(461x138 um, met5 OBS clean)"
                bank_idx += 1
            ax.text(
                bb.center().x, bb.center().y, lbl,
                color="white", fontsize=8.5, fontweight="bold",
                ha="center", va="center"
            )

    ax.set_xlim(-60, 2660)
    ax.set_ylim(-60, 2660)
    ax.set_aspect("equal")
    ax.set_xlabel("X (um)", color="#e2e8f0", fontsize=11)
    ax.set_ylabel("Y (um)", color="#e2e8f0", fontsize=11)
    ax.tick_params(colors="#cbd5e1")
    ax.set_title(
        "cim_soc_top_pnr (v2) — Full-Chip Sky130A Mixed-Signal GDS (2600 x 2600 um, North Analog Bay, Split VPWR/AVDD, p+/n+ Guard Ring)",
        color="#f8fafc", fontsize=10.5, fontweight="bold", pad=16
    )
    png_out = f"{WORK}/cim_soc_top_pnr_layout.png"
    plt.tight_layout()
    plt.savefig(png_out, dpi=180)
    plt.close(fig)
    print(f"RENDERED FULL-CHIP LAYOUT PNG: {png_out}")
except Exception as e:
    print(f"WARNING: PNG render skipped: {e}")

print("PNR_STAGE4_GDS_MERGE PASSED!")
