#!/usr/bin/env bash
# =============================================================================
# Stage 4 Unified Signoff Gate (v2 Zero-Sacrifice Full-Chip 2600 x 2600 um)
# Verifies Stages 3b2, 3f, 3g, 3c, 4a, 4b, 4c, 4d (Func, NN, max_ss & min_ff SDF),
# and 4e (GDS merge, CMP fill, KLayout DRC, Magic DRC, Extraction, Netgen LVS)
# with fresh timestamps and zero banned cells.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$SCRIPT_DIR/work_v3"

python3 - "$SCRIPT_DIR" "$WORK" <<'PY'
import hashlib
import os
import re
import sys

pnr_dir, work = sys.argv[1], sys.argv[2]

def must_exist(path):
    assert os.path.isfile(path) and os.path.getsize(path) > 0, f"Missing or empty: {path}"
    return path

def mtime(path):
    return os.path.getmtime(must_exist(path))

def check_newer(newer_path, older_path, tol=2.0):
    t_new = mtime(newer_path)
    t_old = mtime(older_path)
    assert t_new + tol >= t_old, (
        f"STALE ARTIFACT: {os.path.basename(newer_path)} (mtime={t_new:.1f}) "
        f"older than {os.path.basename(older_path)} (mtime={t_old:.1f})"
    )

# --- G1: Banned cells, tie literals, macro instantiation, and .nl.v SHA-256 ---
synth_sh = open(os.path.join(pnr_dir, "00_synth.sh")).read()
m_ban = re.search(r"^BAN_REGEX='([^']+)'", synth_sh, re.M)
assert m_ban, "Could not locate BAN_REGEX in 00_synth.sh"
expected_ban = (
    r"sky130_fd_sc_hd__(?:lpflow_|probe_p_|probec_p_|clkdlybuf|dlygate|dlymetal|"
    r"nor4_[12]\b|nor4b_[12]\b|nor4bb_[12]\b|nor3_1\b|nor3b_1\b|o21ai_1\b|o22ai_1\b|"
    r"a22oi_1\b|a21boi_1\b|o2bb2ai_1\b|a211oi_1\b|o211ai_1\b|o31ai_1\b|o311ai_1\b|"
    r"o41ai_1\b|a21oi_1\b|a31oi_1\b|o21bai_1\b|a2bb2oi_1\b|a311oi_1\b|o2111a_1\b|"
    r"a2111oi_[12]\b|o2111ai_[12]\b|a41oi_1\b|a41o_1\b|a2111o_1\b|or4_1\b|nand4_1\b|"
    r"nand4b_1\b|nand4bb_1\b|and4_1\b|and4b_1\b|and4bb_1\b|buf_1\b|clkbuf_1\b|\w+_0\b)"
)
assert m_ban.group(1) == expected_ban, "BAN_REGEX mismatch vs 00_synth.sh"
ban_re = re.compile(expected_ban)

nlv = must_exist(os.path.join(work, "cim_soc_top_pnr.nl.v"))
pnlv = must_exist(os.path.join(work, "cim_soc_top_pnr.pnl.v"))

def scan_banned(path):
    hits = []
    with open(path) as f:
        for lno, ln in enumerate(f, 1):
            m = ban_re.search(ln)
            if m:
                hits.append((lno, m.group(0)))
    return hits

assert len(scan_banned(nlv)) == 0, f"Banned cells in .nl.v: {scan_banned(nlv)[:5]}"
assert len(scan_banned(pnlv)) == 0, f"Banned cells in .pnl.v: {scan_banned(pnlv)[:5]}"

nl_txt = open(nlv).read()
one_zero = len(re.findall(r"\b1'b[01]\b", nl_txt))
assert one_zero == 0, f"Found {one_zero} 1'b0/1'b1 literals in .nl.v"
req_insts = {
    "cim_bank_16x4 ": 4,
    "sky130_sram_1kbyte_1rw1r_32x256_8 ": 2,
    "sky130_sram_2kbyte_1rw1r_32x512_8 ": 4,
    "cim_risc_core ": 1,
    "tpu_dma_2d ": 1,
    "tpu_sfu ": 1,
}
counts = {k.strip(): nl_txt.count(k) for k in req_insts}
for k, exp in req_insts.items():
    assert counts[k.strip()] == exp, f"Expected {exp} {k.strip()}, got {counts[k.strip()]}"
conb_cnt = nl_txt.count("sky130_fd_sc_hd__conb_1 ")
assert conb_cnt > 0, "Expected sky130_fd_sc_hd__conb_1 tie cells"

nl_sha_now = hashlib.sha256(open(nlv, "rb").read()).hexdigest()
print(f"[G1] Netlist & Banned-Cell Gate PASSED (banned=0, one_zero=0, conb_1={conb_cnt}, nl_sha256={nl_sha_now[:12]}...)")

# --- G2: Stages 3b2, 3f and 3g: slow nets, well taps, supply contacts ---
log3e = open(must_exist(os.path.join(work, "03b2_slow_edges.log"))).read()
m_rounds = re.search(r"^PNR_STAGE3B2_SLOW_EDGES PASSED after (\d+) rounds of repair!$", log3e, re.M)
assert m_rounds, "Stage 3b2 did not pass"
audits = re.findall(r"^EDGES_AUDIT: (.*)$", log3e, re.M)
assert len(audits) == int(m_rounds.group(1)) and all(
    a == "routing_errors=0 antenna_nets=0 met5_signals=0 cells_in_analog_area=0" for a in audits
), f"Stage 3b2 left errors: {audits}"
log3f = open(must_exist(os.path.join(work, "03f_sliver_welltap_eco.log"))).read()
for pat in (
    r"SLIVER_TAPS_INSERTED:\s*1261\b",
    r"TAPLESS_ROW_SEGMENTS:\s*0\b",
    r"DRT_MET5_SIGNAL_SHAPES:\s*0\b",
    r"DRT_DRC_VIOLATIONS:\s*0\b",
    r"POST_FILLER_ANTENNA_NETS:\s*0\b",
    r"POST_DRT_ANTENNA_RPT_VIOL_LINES:\s*0\b",
    r"BAY_CELL_OVERLAPS:\s*0\b",
    r"UNCONNECTED_PG_CELLS:\s*0\b",
    r"PNR_STAGE3F_SLIVER_WELLTAP_ECO PASSED!",
):
    assert re.search(pat, log3f), f"Stage 3f missing {pat}"
log3g_p = os.path.join(work, "03g_macro_via4.log")
log3g = open(must_exist(log3g_p)).read()
m_pairs = re.search(r"^MACRO_VIA4_PAIRS: ([1-9]\d*) .*, single: 0$", log3g, re.M)
assert m_pairs, "Stage 3g left single contacts on the macros"
for net in ("VPWR", "VGND", "AVDD", "AVSS"):
    assert f"All shapes on net {net} are connected." in log3g, f"Stage 3g: supply {net} not connected everywhere"
assert "PNR_STAGE3G_MACRO_VIA4 PASSED!" in log3g
def_path = must_exist(os.path.join(work, "cim_soc_top_pnr.def"))
must_exist(os.path.join(work, "03_routed.odb"))
check_newer(def_path, os.path.join(pnr_dir, "03f_sliver_welltap_eco.tcl"))
check_newer(def_path, os.path.join(pnr_dir, "03g_macro_via4.tcl"))
check_newer(log3g_p, os.path.join(pnr_dir, "03g_macro_via4.tcl"))
print(f"[G2] Stage 3b2 + 3f + 3g Gate PASSED (repair_rounds={m_rounds.group(1)}, taps=1261, tapless=0, contact_pairs={m_pairs.group(1)}, ant=0, met5_sig=0)")

# --- G3: Stage 3c 3-Corner OpenRCX ---
for c in ("max", "min", "max_cc"):
    rlog = open(must_exist(os.path.join(work, f"03c_rcx_{c}.log"))).read()
    assert f"OPENRCX_{c}_CALIBRE_LEF_RES PASSED" in rlog, f"RCX failed for {c}"
    spef = os.path.join(work, f"cim_soc_top_{c}.spef")
    check_newer(spef, def_path)
print("[G3] Stage 3c 3-Corner OpenRCX Gate PASSED (max, min, max_cc fresh)")

# --- G4: Stage 4a Dual-Corner OpenSTA ---
for corner, spef_name, min_hold in (
    ("max_ss", "cim_soc_top_max.spef", 0.0),
    ("min_ff", "cim_soc_top_min.spef", 0.12),
):
    slog_p = os.path.join(work, f"04_sta_{corner}.log")
    check_newer(slog_p, os.path.join(work, spef_name))
    stxt = open(slog_p).read()
    assert f"POST_ROUTE_SPEF_STA_{corner} PASSED!" in stxt
    ms = re.search(
        rf"SPEF_STA_SUMMARY corner={corner} wns_setup=([0-9.-]+) wns_hold=([0-9.-]+) "
        r"real_slew_gt1p25=(\d+) raw_slew_v=\d+ cap_v=(\d+) fan_v=(\d+) mpw_v=(\d+) "
        r"worst_all_slew=([0-9.-]+) \([^)]+\) worst_bank_slew=([0-9.-]+)",
        stxt,
    )
    assert ms, f"Missing SPEF_STA_SUMMARY for {corner}"
    ws, wh = float(ms.group(1)), float(ms.group(2))
    rslew, capv, fanv, mpwv = int(ms.group(3)), int(ms.group(4)), int(ms.group(5)), int(ms.group(6))
    bslew = float(ms.group(8))
    assert ws >= 0.0 and wh >= min_hold and rslew == 0 and capv == 0 and fanv == 0 and mpwv == 0 and bslew <= 1.25
    assert re.search(r"^tns max 0\.00$", stxt, re.M), f"Non-zero setup TNS in {corner}"
    print(f"[G4] Stage 4a {corner} STA PASSED (setup={ws:+.4f}ns, hold={wh:+.4f}ns, real_slew_v=0, cap/fan/mpw=0)")

# --- G5: Stage 4b Analog Coupling & 2x Miller ---
clog = open(must_exist(os.path.join(work, "04b_coupling_audit.log"))).read()
check_newer(os.path.join(work, "04b_coupling_audit.log"), os.path.join(work, "cim_soc_top_max_cc.spef"))
mc = re.search(r"ANALOG_COUPLING_AUDIT PASSED: audited_nets=(\d+)", clog)
assert mc and int(mc.group(1)) >= 400
m2txt = open(must_exist(os.path.join(work, "04_sta_miller2x.log"))).read()
assert "POST_ROUTE_SPEF_STA_max_ss PASSED!" in m2txt
mm = re.search(
    r"SPEF_STA_SUMMARY corner=max_ss wns_setup=([0-9.-]+) wns_hold=([0-9.-]+) "
    r"real_slew_gt1p25=(\d+) raw_slew_v=\d+ cap_v=(\d+) fan_v=(\d+) mpw_v=(\d+) "
    r"worst_all_slew=[0-9.-]+ \([^)]+\) worst_bank_slew=([0-9.-]+)",
    m2txt,
)
assert mm and float(mm.group(1)) >= 0.0 and float(mm.group(2)) >= 0.0
assert tuple(int(mm.group(i)) for i in (3, 4, 5, 6)) == (0, 0, 0, 0) and float(mm.group(7)) <= 1.25
gm_p = os.path.join(work, "04b_global_miller_stress.log")
check_newer(gm_p, os.path.join(work, "cim_soc_top_max_miller2x.spef"))
check_newer(gm_p, os.path.join(work, "cim_soc_top_min.spef"))
gmtxt = open(must_exist(gm_p)).read()
for hdr in ("=== GLOBAL_MILLER_2X_MAX_SS ===", "=== GLOBAL_MILLER_0X_MAXCC_MIN_FF ===", "=== GLOBAL_MILLER_0X_MIN_MIN_FF ==="):
    assert hdr in gmtxt, f"Missing {hdr} in {gm_p}"
maxcc_blk = re.search(r"=== GLOBAL_MILLER_0X_MAXCC_MIN_FF ===.*?=== GLOBAL_MILLER_0X_MIN_MIN_FF ===", gmtxt, re.S)
assert maxcc_blk
mg = re.search(r"GLOBAL_0X_MAXCC_WNS_HOLD:\s*([0-9.-]+)", maxcc_blk.group(0))
assert mg and float(mg.group(1)) >= 0.0 and re.search(r"^tns min 0\.00$", maxcc_blk.group(0), re.M)
m_g2s = re.search(r"GLOBAL_2X_WNS_SETUP:\s*([0-9.-]+)", gmtxt)
m_g0m = re.search(r"GLOBAL_0X_MIN_WNS_HOLD:\s*([0-9.-]+)", gmtxt)
assert m_g2s and m_g0m
print(
    f"[G5] Stage 4b 2x Miller Coupling Gate PASSED (audited={mc.group(1)}, "
    f"analog_miller2x_setup=+{float(mm.group(1)):.4f}ns, analog_miller2x_hold=+{float(mm.group(2)):.4f}ns; "
    f"global_stress_info: 2x_setup={float(m_g2s.group(1)):+.4f}ns, 0x_maxcc_hold={float(mg.group(1)):+.4f}ns, 0x_min_hold={float(m_g0m.group(1)):+.4f}ns)"
)

# --- G6: Stage 4c 4-Domain IR-Drop & Sky130A 90C DC EM ---
ir_p = os.path.join(work, "04c_ir_em.log")
check_newer(ir_p, os.path.join(work, "cim_soc_top_max.spef"))
check_newer(ir_p, os.path.join(pnr_dir, "04c_ir_em.tcl"))
irtxt = open(ir_p).read()
assert "SKY130A_EM_LIMITS_90C:" in irtxt, "Missing official Sky130A EM limits in 04c_ir_em.log"
assert "PNR_STAGE4C_IR_EM PASSED!" in irtxt
# The current must come from the simulated load of this netlist, and it must include the three hard macros
check_newer(ir_p, os.path.join(work, "04d_power_load.vcd"))
assert re.search(r"^SWITCHING_FROM_SIMULATION: pins=[1-9]\d+ without=\d+$", irtxt, re.M), "IR/EM did not use the simulated load"
assert len(re.findall(r"^MACRO_POWER: u_(?:core|dma|sfu) ", irtxt, re.M)) == 3, "IR/EM lacks the power of the hard macros"
em_utils = {}
for net in ("VPWR", "VGND", "AVDD", "AVSS"):
    mi = re.search(rf"IR_SUMMARY net={net}\s+nodes=(\d+) nan=(\d+) min_v=[0-9.-]+ max_v=[0-9.-]+ worst_drop_v=([0-9.-]+)", irtxt)
    assert mi and int(mi.group(1)) > 0 and int(mi.group(2)) == 0 and float(mi.group(3)) < 0.080, f"IR failed on {net}"
    me = re.search(
        rf"EM_SUMMARY net={net}\s+segs=(\d+) nan=(\d+) viols=(\d+) max_abs_current_A=[0-9.eE+-]+ max_util_pct=([0-9.]+)%",
        irtxt,
    )
    assert me and int(me.group(1)) > 0 and int(me.group(2)) == 0 and int(me.group(3)) == 0 and float(me.group(4)) < 100.0, (
        f"EM failed on {net}"
    )
    em_utils[net] = float(me.group(4))
for anet in ("AVDD", "AVSS"):
    ma = re.search(
        rf"ANALOG_GRID_10MA net={anet}\s+load_mW=19\.5 load_mA=10\.0 worst_drop_v=([0-9.]+) pct=[0-9.]+% R_eff=([0-9.]+)_Ohm",
        irtxt,
    )
    assert ma and 0.0 < float(ma.group(1)) < 0.080 and float(ma.group(2)) > 0.0, f"Analog 10mA IR failed on {anet}"
print(
    f"[G6] Stage 4c 4-Domain IR/EM Gate PASSED (nan=0, viols=0, "
    f"max_em_util: VPWR={em_utils['VPWR']:.2f}%, VGND={em_utils['VGND']:.2f}%, AVDD={em_utils['AVDD']:.2f}%, AVSS={em_utils['AVSS']:.2f}%)"
)

# --- G7: Stage 4d Zero-RTL Func + NN + Dual-Corner SDF GLS ---
for fn in ("04d_sdf_gls.sh", "04_tb_pnr_gls_v2.sv", "04_tb_nn_gls_v2.sv", "04_tb_power_gls_v2.sv"):
    for idx, ln in enumerate(open(os.path.join(pnr_dir, fn)), 1):
        code = ln.split("#", 1)[0] if fn.endswith(".sh") else re.sub(r"//.*", "", ln)
        assert not re.search(r"rtl/\S*\.sv", code), f"RTL reference in {fn}:{idx}: {ln.strip()}"

flog_p = os.path.join(work, "04d_gls_func.log")
nlog_p = os.path.join(work, "04d_nn_gls.log")
plog_p = os.path.join(work, "04d_power_gls.log")
check_newer(plog_p, nlv)
check_newer(plog_p, os.path.join(pnr_dir, "04_tb_power_gls_v2.sv"))
assert "POWER_LOAD PASSED" in open(plog_p).read()
check_newer(flog_p, nlv)
check_newer(flog_p, os.path.join(pnr_dir, "04_tb_pnr_gls_v2.sv"))
check_newer(nlog_p, nlv)
check_newer(nlog_p, os.path.join(pnr_dir, "04_tb_nn_gls_v2.sv"))
flog = open(must_exist(flog_p)).read()
assert "PNR_POST_ROUTE_GLS PASSED!" in flog and "forces=0, errors=0" in flog
nlog = open(must_exist(nlog_p)).read()
assert "NN_GOLDEN_CHECK PASSED" in nlog and "forces=0, xz_errs=0" in nlog

for corner in ("max_ss", "min_ff"):
    glog_p = os.path.join(work, f"04d_gls_sdf_{corner}.log")
    check_newer(glog_p, os.path.join(work, f"cim_soc_top_{corner}.sdf"))
    lines = open(glog_p, errors="replace").readlines()
    passed = [ln.strip() for ln in lines if "PNR_POST_ROUTE_GLS PASSED!" in ln]
    syntax_err = sum(1 for ln in lines if any(k in ln for k in ("Syntax error", "Invalid DELAYFILE", "Invalid/malformed")))
    cannot_find = sum(1 for ln in lines if "Cannot find " in ln)
    modpath_err = sum(1 for ln in lines if "Unable to match ModPath" in ln)
    unexpected = [
        ln.strip() for ln in lines
        if any(k in ln for k in ("FAIL", "ERROR", "VPI error"))
        and "Could not find intermodpath" not in ln
        and "Could not insert intermodpath" not in ln
        and "nonpositive SETUPHOLD window" not in ln  # a check that Icarus cannot do; STA covers it
    ]
    assert len(passed) == 1 and syntax_err == 0 and cannot_find == 0 and modpath_err == 0 and not unexpected, (
        f"SDF GLS audit failed for {corner}: passed={len(passed)} syn={syntax_err} cf={cannot_find} mp={modpath_err} unexp={unexpected[:3]}"
    )
print("[G7] Stage 4d Zero-RTL Func, NN, & Dual-Corner SDF GLS PASSED (max_ss & min_ff fresh, 0 errors)")

# --- G8: Stage 4e GDS Merge, CMP Fill, KLayout DRC, Magic DRC, Extraction, Netgen LVS ---
gds = os.path.join(work, "cim_soc_top_pnr.gds")
fgds = os.path.join(work, "cim_soc_top_pnr_filled.gds")
check_newer(gds, def_path)
check_newer(fgds, gds)

gmlog = open(must_exist(os.path.join(work, "04_gds_merge.log"))).read()
assert "PNR_STAGE4_GDS_MERGE PASSED!" in gmlog
assert "missing non-via=0" in gmlog
assert "overlap_polygons=0 overlap_area_um2=0.000000" in gmlog
assert "digital_cells_in_bay=0" in gmlog

cflog = open(must_exist(os.path.join(work, "04e_cmp_fill.log"))).read()
assert "PNR_STAGE4E_CMP_FILL PASSED!" in cflog
assert len(re.findall(r"keepout_hits=0\b", cflog)) == 5

kdlog = open(must_exist(os.path.join(work, "04e_drc_summary.log"))).read()
check_newer(os.path.join(work, "04e_drc_summary.log"), fgds)
assert "NON_OPENRAM_DRC_VIOLATIONS=0 FILLED_DELTA=0" in kdlog and "PNR_STAGE4E_KLAYOUT_DRC PASSED!" in kdlog

mdlog = open(must_exist(os.path.join(work, "04e_magic_drc.log"))).read()
check_newer(os.path.join(work, "04e_magic_drc.log"), gds)
assert "MAGIC_DRC_RAW_COUNT: 0" in mdlog
assert "MAGIC_DRC_SUMMARY: non_openram=0 openram_interior=0" in mdlog
assert "MAGIC_DRC_CHECK PASSED!" in mdlog
for row in range(9):
    check_newer(os.path.join(work, "magic_rows", f"row_{row}.rpt"), gds)
    assert re.search(rf"Row {row}: .*planted error found", mdlog), f"Magic did not check row {row}"

extlog = open(must_exist(os.path.join(work, "04e_magic_ext.log"))).read()
extsp = os.path.join(work, "04e_magic_extracted.spice")
check_newer(extsp, gds)
assert "MAGIC_EXT_DONE" in extlog
mp = re.search(r"EXTRACTED_TOP_PINS: count=(\d+) unique=(\d+) pg=\[([^\]]+)\]", extlog)
assert mp and int(mp.group(1)) >= 135 and mp.group(1) == mp.group(2)
for pg in ("VPWR", "VGND", "AVDD", "AVSS"):
    assert f"'{pg}'" in mp.group(3), f"Missing PG pin {pg} in {mp.group(3)}"

lvsrpt_p = os.path.join(work, "04e_netgen_lvs.rpt")
check_newer(lvsrpt_p, extsp)
lvsrpt = open(lvsrpt_p).read()
lvslog = open(must_exist(os.path.join(work, "04e_netgen_lvs.log"))).read()
assert "Circuits match uniquely." in lvsrpt
# The last pair of counts in the report is the chip itself. Both sides must agree, and it must be a whole chip.
for what in ("devices", "nets"):
    pairs = re.findall(rf"Number of {what}:\s+(\d+)[^|\n]*\|Number of {what}:\s+(\d+)", lvsrpt)
    assert pairs and pairs[-1][0] == pairs[-1][1] and int(pairs[-1][0]) >= 100000, f"LVS {what} differ or too few: {pairs[-1:]}"
assert "Device classes cim_soc_top_pnr and cim_soc_top_pnr are equivalent." in lvsrpt
assert not re.search(r"bus width|Implicit pin cim_", lvslog), "Macro bus mismatch warning in Netgen LVS"
print(f"[G8] Stage 4e GDS, CMP Fill, KLayout DRC=0, Magic DRC=0, Magic Ext ({mp.group(1)} pins), & Netgen LVS PASSED")
PY

echo "PNR_V2_FULL_SIGNOFF PASSED!"
