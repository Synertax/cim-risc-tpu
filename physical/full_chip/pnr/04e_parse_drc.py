#!/usr/bin/env python3
"""Parse the KLayout DRC reports (.lyrdb) of the unfilled and the filled layout and classify items by ownership."""

import os
import re
import sys
import klayout.db as db
import klayout.rdb as rdb

PNR_V2_DIR = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(PNR_V2_DIR, "work_v3")
PROJ = "/foss/designs/Digital/cim_risc_tpu"
PDK = "/foss/pdks/sky130A/libs.ref"

MACRO_LEFS = {
    "cim_bank_16x4": "/foss/designs/Analog/cim_array/bank/macro/cim_bank_16x4.lef",
    "cim_risc_core": f"{PROJ}/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lef/cim_risc_core.lef",
    "tpu_dma_2d": f"{PROJ}/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lef/tpu_dma_2d.lef",
    "tpu_sfu": f"{PROJ}/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lef/tpu_sfu.lef",
    "sky130_sram_1kbyte_1rw1r_32x256_8": f"{PDK}/sky130_sram_macros/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef",
    "sky130_sram_2kbyte_1rw1r_32x512_8": f"{PDK}/sky130_sram_macros/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef",
}

MACRO_BUCKET = {
    "cim_bank_16x4": "Custom_Macro_Analog",
    "cim_risc_core": "Custom_Macro_Digital",
    "tpu_dma_2d": "Custom_Macro_Digital",
    "tpu_sfu": "Custom_Macro_Digital",
    "sky130_sram_1kbyte_1rw1r_32x256_8": "OpenRAM_SRAM",
    "sky130_sram_2kbyte_1rw1r_32x512_8": "OpenRAM_SRAM",
}

GUARD_RING_BBOX = (238.0, 2318.0, 2362.0, 2558.0)

# Each layout is checked in five independent runs. Together they must have checked every rule of the PDK's deck.
DRC_PARTS = ("feol", "li", "ct", "m1", "wires")
DECK = "/foss/pdks/sky130A/libs.tech/klayout/drc/sky130A_mr.drc"

ALL_BUCKETS = [
    "Top_Route_PDN_Fill",
    "Analog_Bay_Guard_Ring",
    "Custom_Macro_Analog",
    "Custom_Macro_Digital",
    "StdCell_Interior",
    "OpenRAM_SRAM",
]


def parse_lef_sizes():
    sizes = {}
    for macro, path in MACRO_LEFS.items():
        with open(path) as f:
            txt = f.read()
        m = re.search(r"^\s*SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;", txt, re.M)
        if not m:
            raise RuntimeError(f"Could not find SIZE in {path}")
        sizes[macro] = (float(m.group(1)), float(m.group(2)))
    return sizes


def parse_def_macro_bboxes(def_path, sizes):
    bboxes = []
    dbu_per_um = 1000.0
    in_comp = False
    macro_names = set(sizes.keys())
    with open(def_path) as f:
        for ln in f:
            m_u = re.match(r"^\s*UNITS\s+DISTANCE\s+MICRONS\s+(\d+)\s*;", ln)
            if m_u:
                dbu_per_um = float(m_u.group(1))
            if ln.strip().startswith("COMPONENTS "):
                in_comp = True
                continue
            if in_comp and ln.strip().startswith("END COMPONENTS"):
                break
            if not in_comp:
                continue
            # Single-line DEF component entry for macros
            if any(mn in ln for mn in macro_names):
                m = re.match(
                    r"^\s*-\s+(\S+)\s+(\S+)\s+\+\s+(?:FIXED|PLACED)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s+(\S+)",
                    ln,
                )
                if m and m.group(2) in sizes:
                    inst, cell, x_i, y_i, orient = (
                        m.group(1),
                        m.group(2),
                        int(m.group(3)),
                        int(m.group(4)),
                        m.group(5),
                    )
                    x = x_i / dbu_per_um
                    y = y_i / dbu_per_um
                    w, h = sizes[cell]
                    if orient in ("E", "W", "FE", "FW"):
                        w, h = h, w
                    bboxes.append((inst, cell, (x, y, x + w, y + h)))
    if len(bboxes) != 13:
        raise RuntimeError(f"Expected 13 macros in DEF, found {len(bboxes)}: {bboxes}")
    return bboxes


def value_bbox_um(val):
    if val.is_box():
        return val.box().bbox()
    if val.is_edge_pair():
        return val.edge_pair().bbox()
    if val.is_polygon():
        return val.polygon().bbox()
    if val.is_edge():
        return val.edge().bbox()
    if val.is_path():
        return val.path().bbox()
    return None


def rects_overlap(a, b, tol=0.0):
    return (
        a[0] <= b[2] + tol
        and a[2] >= b[0] - tol
        and a[1] <= b[3] + tol
        and a[3] >= b[1] - tol
    )


def point_in(cx, cy, b, tol=0.0):
    return (b[0] - tol <= cx <= b[2] + tol) and (b[1] - tol <= cy <= b[3] + tol)


def classify_item(cell_name, bbox_um, macro_bboxes):
    if cell_name.startswith("sky130_sram_"):
        return "OpenRAM_SRAM"
    if cell_name == "cim_bank_16x4":
        return "Custom_Macro_Analog"
    if cell_name in ("cim_risc_core", "tpu_dma_2d", "tpu_sfu"):
        return "Custom_Macro_Digital"
    if cell_name == "ANALOG_BAY_DOUBLE_GUARD_RING":
        return "Analog_Bay_Guard_Ring"
    if cell_name.startswith("sky130_fd_sc_hd__"):
        return "StdCell_Interior"

    if bbox_um is not None:
        cx = 0.5 * (bbox_um[0] + bbox_um[2])
        cy = 0.5 * (bbox_um[1] + bbox_um[3])
        # Strictly inside macro bbox (-0.01um inset to leave boundary spacing errors in Top_Route_PDN_Fill)
        for _, cell, mbox in macro_bboxes:
            if point_in(cx, cy, mbox, tol=-0.01):
                return MACRO_BUCKET[cell]
        if point_in(cx, cy, GUARD_RING_BBOX, tol=0.0):
            return "Analog_Bay_Guard_Ring"
    return "Top_Route_PDN_Fill"


def rules_of_deck():
    """The names of all rules in the PDK's deck, without the two groups that are off: seal ring and floating metal."""
    kept, block = [], None
    with open(DECK, encoding="utf-8") as f:
        for ln in f:
            indent = ln[: len(ln) - len(ln.lstrip())]
            if block is None and ln.strip() in ("if SEAL", "if FLOATING_MET"):
                block = indent
            elif block is not None and ln.rstrip() in (block + "end", block + "else"):
                block = None
            elif block is None and not ln.lstrip().startswith("#"):
                kept.append(ln)
    return set(re.findall(r'\.output\(\s*"([^"]+)"', "".join(kept)))


def check_log_complete(log_path):
    if not os.path.isfile(log_path):
        raise RuntimeError(f"Missing KLayout DRC log: {log_path}")
    with open(log_path) as f:
        txt = f.read()
    if "Total elapsed:" not in txt:
        raise RuntimeError(f"KLayout DRC log incomplete: {log_path}")
    if "ERROR:" in txt or "RuntimeError" in txt:
        raise RuntimeError(f"KLayout DRC log reported runtime error: {log_path}")


def load_cell_bboxes(gds_path):
    ly = db.Layout()
    ly.read(gds_path)
    top = ly.top_cell()
    res = {}

    def walk(cell, trans):
        cname = cell.name
        if cname != top.name:
            b = cell.bbox()
            if not b.empty():
                tb = b.transformed(trans)
                res.setdefault(cname, []).append(
                    (tb.left * ly.dbu, tb.bottom * ly.dbu, tb.right * ly.dbu, tb.top * ly.dbu)
                )
        for inst in cell.each_inst():
            walk(inst.cell, trans * inst.trans)

    walk(top, db.Trans())
    return res


def analyze_report(label, gds_path, macro_bboxes):
    """The results of the runs on one layout, added up."""
    total, tops = 0, set()
    buckets = {k: 0 for k in ALL_BUCKETS}
    cat_counts = {}
    samples = {k: [] for k in ALL_BUCKETS}
    checked = set()
    for part in DRC_PARTS:
        base = os.path.join(WORK, f"04e_klayout_drc_{label}_{part}")
        check_log_complete(base + ".log")
        items, top_name, part_buckets, part_cats, part_samples, rules = analyze_part(part, base + ".lyrdb", gds_path, macro_bboxes)
        checked |= rules
        total += items
        tops.add(top_name)
        for k in ALL_BUCKETS:
            buckets[k] += part_buckets[k]
            samples[k] = (samples[k] + part_samples[k])[:5]
        for k, cnt in part_cats.items():
            cat_counts[k] = cat_counts.get(k, 0) + cnt
    if len(tops) != 1:
        raise RuntimeError(f"The runs checked different layouts: {sorted(tops)}")
    if checked != rules_of_deck():
        raise RuntimeError(f"{label}: rules not checked, or unknown: {sorted(checked ^ rules_of_deck())}")
    return total, tops.pop(), buckets, cat_counts, samples


def analyze_part(label, lyrdb_path, gds_path, macro_bboxes):
    if not os.path.isfile(lyrdb_path) or os.path.getsize(lyrdb_path) == 0:
        raise RuntimeError(f"Missing or empty .lyrdb: {lyrdb_path}")

    rdb_obj = rdb.ReportDatabase(label)
    rdb_obj.load(lyrdb_path)
    top_name = rdb_obj.top_cell_name

    buckets = {k: 0 for k in ALL_BUCKETS}
    cat_counts = {}
    samples = {k: [] for k in ALL_BUCKETS}

    # Check if any non-top items exist requiring cell-bbox mapping
    need_cell_map = False
    if rdb_obj.num_items() > 0:
        for it in rdb_obj.each_item():
            cname = rdb_obj.cell_by_id(it.cell_id()).name()
            if cname != top_name:
                need_cell_map = True
                break
    cell_inst_boxes = load_cell_bboxes(gds_path) if need_cell_map else {}

    for it in rdb_obj.each_item():
        cat = rdb_obj.category_by_id(it.category_id()).name()
        cname = rdb_obj.cell_by_id(it.cell_id()).name()
        bbox_um = None
        for v in it.each_value():
            b = value_bbox_um(v)
            if b is not None and not b.empty():
                bbox_um = (b.left, b.bottom, b.right, b.top)
                break
        if cname != top_name and bbox_um is None and cname in cell_inst_boxes:
            bbox_um = cell_inst_boxes[cname][0]

        bucket = classify_item(cname, bbox_um, macro_bboxes)
        buckets[bucket] += 1
        cat_counts[(bucket, cat)] = cat_counts.get((bucket, cat), 0) + 1
        if len(samples[bucket]) < 5:
            samples[bucket].append((cat, cname, bbox_um))

    rules = {c.name() for c in rdb_obj.each_category()}
    return rdb_obj.num_items(), top_name, buckets, cat_counts, samples, rules


def main():
    sizes = parse_lef_sizes()
    macro_bboxes = parse_def_macro_bboxes(os.path.join(WORK, "cim_soc_top_pnr.def"), sizes)

    unfilled = analyze_report(
        "unfilled",
        os.path.join(WORK, "cim_soc_top_pnr.gds"),
        macro_bboxes,
    )
    filled = analyze_report(
        "filled",
        os.path.join(WORK, "cim_soc_top_pnr_filled.gds"),
        macro_bboxes,
    )

    lines = []
    lines.append("=== KLayout sky130A_mr.drc (FEOL + BEOL + OFFGRID) Summary ===")
    lines.append(f"Macro bboxes loaded from DEF+LEF: {len(macro_bboxes)}")
    for inst, cell, b in macro_bboxes:
        lines.append(f"  {cell:36s} ({b[0]:7.3f}, {b[1]:7.3f})..({b[2]:7.3f}, {b[3]:7.3f}) [{inst}]")

    for name, res in [("UNFILLED", unfilled), ("FILLED", filled)]:
        total, top_name, buckets, cat_counts, samples = res
        lines.append(f"\n--- {name} (top_cell={top_name}, total_items={total}) ---")
        for k in ALL_BUCKETS:
            lines.append(f"  {k:24s}: {buckets[k]}")
        if cat_counts:
            lines.append("  By (bucket, rule):")
            for (b, cat), cnt in sorted(cat_counts.items()):
                lines.append(f"    {b:24s} | {cat:20s} : {cnt}")
        for k in ALL_BUCKETS:
            if samples[k]:
                lines.append(f"  Samples [{k}]: {samples[k]}")

    u_total, _, u_b, u_cats, _ = unfilled
    f_total, _, f_b, f_cats, _ = filled
    lines.append(f"\n--- CMP Fill Delta (FILLED - UNFILLED) ---")
    lines.append(f"  Total delta: {f_total - u_total}")
    for k in ALL_BUCKETS:
        lines.append(f"  Delta {k:24s}: {f_b[k] - u_b[k]}")

    top_errs = sum(
        b[k]
        for _, _, b, _, _ in (unfilled, filled)
        for k in (
            "Top_Route_PDN_Fill",
            "Analog_Bay_Guard_Ring",
            "Custom_Macro_Analog",
            "Custom_Macro_Digital",
            "StdCell_Interior",
        )
    )
    delta = f_total - u_total
    lines.append(
        f"\nNON_OPENRAM_DRC_VIOLATIONS={top_errs} FILLED_DELTA={delta} "
        f"OPENRAM_UNFILLED={u_b['OpenRAM_SRAM']} OPENRAM_FILLED={f_b['OpenRAM_SRAM']}"
    )

    passed = (top_errs == 0) and (delta <= 0)
    if passed:
        lines.append("PNR_STAGE4E_KLAYOUT_DRC PASSED!")
    else:
        lines.append("PNR_STAGE4E_KLAYOUT_DRC FAILED!")

    report_txt = "\n".join(lines) + "\n"
    out_log = os.path.join(WORK, "04e_drc_summary.log")
    with open(out_log, "w") as f:
        f.write(report_txt)
    print(report_txt, end="")
    sys.exit(0 if passed else 1)


if __name__ == "__main__":
    main()
