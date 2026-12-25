#!/usr/bin/env python3
"""Add up the reports of Magic's design rule check, one per row, into 04e_magic_drc.log and .rpt.

Each row has one planted error beside the chip (see 04e_magic_rows.py). A row whose report lacks it was not checked.
"""
import os
import re
import sys

PNR = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(PNR, "work_v3")
ROWS = os.path.join(WORK, "magic_rows")
SRAM_LEF = "/foss/pdks/sky130A/libs.ref/sky130_sram_macros/lef"
SRAMS = ("sky130_sram_1kbyte_1rw1r_32x256_8", "sky130_sram_2kbyte_1rw1r_32x512_8")


def sram_boxes():
    """The places of the six SRAMs in um."""
    sizes = {}
    for name in SRAMS:
        with open(f"{SRAM_LEF}/{name}.lef") as f:
            m = re.search(r"^\s*SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;", f.read(), re.M)
        sizes[name] = (float(m.group(1)), float(m.group(2)))
    boxes = []
    with open(os.path.join(WORK, "cim_soc_top_pnr.def")) as f:
        text = f.read()
    dbu = float(re.search(r"^\s*UNITS\s+DISTANCE\s+MICRONS\s+(\d+)\s*;", text, re.M).group(1))
    for m in re.finditer(r"^\s*-\s+\S+\s+(sky130_sram_\S+)\s+\+\s+(?:FIXED|PLACED)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s+(\S+)", text, re.M):
        x, y = int(m.group(2)) / dbu, int(m.group(3)) / dbu
        w, h = sizes[m.group(1)]
        if m.group(4) in ("E", "W", "FE", "FW"):
            w, h = h, w
        boxes.append((x, y, x + w, y + h))
    assert len(boxes) == 6, f"Expected 6 SRAMs, found {len(boxes)}"
    return boxes


def main():
    with open(os.path.join(ROWS, "rows.txt")) as f:
        rows = [line.split() for line in f if line.startswith("ROW ")]
    assert [int(r[1]) for r in rows] == list(range(9)), rows
    srams = sram_boxes()
    found, log, unchecked = {}, [], 0
    for _, i, y0, y1, planted, *_ in rows:
        with open(os.path.join(ROWS, f"row_{i}.rpt")) as f:
            lines = f.read().splitlines()
        assert lines.pop() == "ROW_CHECKED", f"The report of row {i} is not complete"
        control = 0
        for line in lines:
            *place, rule = line.split(maxsplit=4)
            box = tuple(float(v) for v in place)
            if box[2] < -5.0 and abs((box[1] + box[3]) / 2 - float(planted)) < 1.0:
                control += "met1.1" in rule
            else:
                found.setdefault(rule, []).append(box)
        unchecked += control == 0
        log.append(f"  Row {i}: y={y0}um..{y1}um, planted error {'found' if control else 'NOT FOUND'}")

    inside = outside = 0
    with open(os.path.join(WORK, "04e_magic_drc.rpt"), "w") as f:
        f.write("cim_soc_top_pnr\n" + "-" * 40 + "\n")
        for rule, boxes in found.items():
            f.write(f"{rule}\n" + "-" * 40 + "\n")
            for b in boxes:
                f.write(" " + " ".join(f"{v:.3f}um" for v in b) + "\n")
                x, y = (b[0] + b[2]) / 2, (b[1] + b[3]) / 2
                if any(s[0] < x < s[2] and s[1] < y < s[3] for s in srams):
                    inside += 1
                else:
                    outside += 1
            f.write("-" * 40 + "\n")
        f.write(f"[INFO] COUNT: {inside + outside}\n")

    log.append(f"MAGIC_DRC_RAW_COUNT: {inside + outside}")
    log.append(f"MAGIC_DRC_SUMMARY: non_openram={outside} openram_interior={inside}")
    log += [f"  RULE {rule}: {len(boxes)}, first at {boxes[0]}" for rule, boxes in found.items()]
    passed = outside == 0 and unchecked == 0
    log.append(f"MAGIC_DRC_CHECK {'PASSED' if passed else 'FAILED'}!")
    with open(os.path.join(WORK, "04e_magic_drc.log"), "w") as f:
        f.write("\n".join(log) + "\n")
    print("\n".join(log))
    sys.exit(0 if passed else 1)


if __name__ == "__main__":
    main()
