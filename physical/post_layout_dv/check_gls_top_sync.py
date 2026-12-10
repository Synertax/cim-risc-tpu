#!/usr/bin/env python3
"""Verify that layout/post_layout_dv/cim_soc_top_gls.sv stays strictly in sync
with rtl/cim_soc_top.sv (differing only in the SDF_TIMING #2.5 delay wrappers)."""
import difflib
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[2]
rtl_path = root / "rtl" / "cim_soc_top.sv"
gls_path = root / "layout" / "post_layout_dv" / "cim_soc_top_gls.sv"

def normalize(text: str) -> list[str]:
    # Strip line comments first so `ifdef inside comments is ignored
    lines = [re.sub(r"//.*", "", ln) for ln in text.splitlines()]
    text = "\n".join(lines)
    # Strip `ifdef SDF_TIMING ... `endif block
    text = re.sub(r"`ifdef\s+SDF_TIMING.*?`endif", "", text, flags=re.S)
    out = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        # Drop pure *_raw declaration lines (e.g. logic cim_busy_raw, cim_done_raw;)
        if re.fullmatch(r"logic\s+(?:\w+_raw\s*,\s*)*\w+_raw\s*;", line):
            continue
        # Normalize *_raw helper wires back to canonical names
        line = re.sub(r",\s*\w+_raw\b", "", line)
        line = re.sub(r"\b(\w+)_raw\b", r"\1", line)
        line = re.sub(r"\s+", " ", line)
        out.append(line)
    return out

rtl_lines = normalize(rtl_path.read_text(encoding="utf-8"))
gls_lines = normalize(gls_path.read_text(encoding="utf-8"))

if rtl_lines != gls_lines:
    print("FAIL: cim_soc_top_gls.sv has drifted from rtl/cim_soc_top.sv!")
    for d in difflib.unified_diff(rtl_lines, gls_lines, fromfile="rtl/cim_soc_top.sv", tofile="cim_soc_top_gls.sv", n=2):
        print(" ", d)
    sys.exit(1)

print("GLS_TOP_SYNC PASSED: cim_soc_top_gls.sv matches rtl/cim_soc_top.sv")
