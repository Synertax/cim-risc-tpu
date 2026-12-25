#!/usr/bin/env python3
"""
Stage 4b: Analog-Boundary Coupling Audit & 2x Miller Coupling-to-Grounded SPEF Generator.

Single-pass parser of work_v3/cim_soc_top_max_cc.spef (OpenRCX -coupling_threshold 0.05 fF):
1. Resolves *NAME_MAP entries and uses each *D_NET's *CONN node set so both lower-ID and
   higher-ID coupling pairs always attach the doubled coupling capacitance to the active
   *D_NET's own local node (zero STA Warning 1653).
2. Audits >= 400 physical analog-boundary nets (instances of cim_bank_16x4 / u_bank or nets
   matching u_phys_cim|u_bank|u_sar_ctrl|phys_eval|PRE_CIM|sar_|bl_charge|cim_done|cim_busy|cim_active)
   plus broader CIM/analog nets, writing work_v3/04b_coupling_audit.log.
3. Writes:
   - work_v3/cim_soc_top_max_analog_miller2x.spef : 2x C_cc on all physical analog-boundary nets
                                                 (>= 550 nets), 1x grounded C_cc on digital core.
   - work_v3/cim_soc_top_max_miller2x.spef        : 2x C_cc across all 113k+ nets (global stress).
"""
import collections
import os
import re
import sys

WORK = "/foss/designs/Digital/cim_risc_tpu/layout/cim_soc_top/pnr_v2/work_v3"
if not os.path.isdir(WORK):
    WORK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "work_v3")

IN_SPEF = sys.argv[1] if len(sys.argv) > 1 else os.path.join(WORK, "cim_soc_top_max_cc.spef")
OUT_ANALOG_SPEF = sys.argv[2] if len(sys.argv) > 2 else os.path.join(WORK, "cim_soc_top_max_analog_miller2x.spef")
OUT_GLOBAL_SPEF = sys.argv[3] if len(sys.argv) > 3 else os.path.join(WORK, "cim_soc_top_max_miller2x.spef")
OUT_LOG = sys.argv[4] if len(sys.argv) > 4 else os.path.join(WORK, "04b_coupling_audit.log")

PHYS_ANALOG_RE = re.compile(
    r"(u_phys_cim|u_bank|u_sar_ctrl|phys_eval|PRE_CIM|sar_|bl_charge|cim_done|cim_busy|cim_active)",
    re.IGNORECASE,
)
BROAD_CIM_RE = re.compile(
    r"(u_cim_array|u_phys_cim|u_bank|u_sar_ctrl|cim_|_wl|_bl|adc|sar|cal|PRE_CIM|phys_eval)",
    re.IGNORECASE,
)


def resolve_tok(tok: str, name_map: dict) -> str:
    if ":" in tok:
        head, tail = tok.split(":", 1)
        return f"{name_map.get(head, head)}:{tail}"
    return name_map.get(tok, tok)


def main() -> int:
    name_map = {}
    in_name_map = False
    audited_phys = []
    broad_cim_cnt = 0
    total_dnets = 0
    total_cc_entries = 0
    total_cc_cap_pf = 0.0
    total_gnd_cap_pf = 0.0
    analog_cc_cap_pf = 0.0

    with open(IN_SPEF, "r", encoding="utf-8", errors="replace") as fin, \
         open(OUT_ANALOG_SPEF, "w", encoding="utf-8", newline="\n") as fanalog, \
         open(OUT_GLOBAL_SPEF, "w", encoding="utf-8", newline="\n") as fglobal:

        cur_net_tok = None
        cur_net_name = None
        in_conn = False
        in_cap = False
        is_phys_analog = False
        conn_nodes = set()
        conn_lines = []
        abuf = []
        gbuf = []
        dnet_gnd = 0.0
        dnet_cc = 0.0
        atot = 0.0
        gtot = 0.0
        aggr_caps = collections.Counter()

        def is_local(node: str) -> bool:
            if node in conn_nodes:
                return True
            return node.split(":", 1)[0] == cur_net_tok

        def flush_dnet():
            nonlocal cur_net_tok, cur_net_name, in_conn, in_cap, is_phys_analog
            nonlocal conn_nodes, conn_lines, abuf, gbuf
            nonlocal dnet_gnd, dnet_cc, atot, gtot, aggr_caps
            nonlocal total_dnets, total_gnd_cap_pf, total_cc_cap_pf
            nonlocal broad_cim_cnt, analog_cc_cap_pf
            if cur_net_tok is None:
                return
            total_dnets += 1
            total_gnd_cap_pf += dnet_gnd
            total_cc_cap_pf += dnet_cc
            abuf[0] = f"*D_NET {cur_net_tok} {atot:.6g}\n"
            gbuf[0] = f"*D_NET {cur_net_tok} {gtot:.6g}\n"
            fanalog.writelines(abuf)
            fglobal.writelines(gbuf)

            if BROAD_CIM_RE.search(cur_net_name):
                broad_cim_cnt += 1
            if is_phys_analog:
                analog_cc_cap_pf += dnet_cc
                c_tot = dnet_gnd + dnet_cc
                cc_ratio = (dnet_cc / c_tot) if c_tot > 0.0 else 0.0
                worst_agg, worst_c = aggr_caps.most_common(1)[0] if aggr_caps else ("NONE", 0.0)
                audited_phys.append(
                    (dnet_cc, cc_ratio, cur_net_name, dnet_gnd, c_tot, worst_agg, worst_c)
                )

            cur_net_tok = None
            cur_net_name = None
            in_conn = False
            in_cap = False
            is_phys_analog = False
            conn_nodes = set()
            conn_lines = []
            abuf = []
            gbuf = []
            dnet_gnd = 0.0
            dnet_cc = 0.0
            atot = 0.0
            gtot = 0.0
            aggr_caps = collections.Counter()

        for line in fin:
            s = line.strip()
            if cur_net_tok is None:
                if s == "*NAME_MAP":
                    in_name_map = True
                    fanalog.write(line)
                    fglobal.write(line)
                    continue
                if in_name_map:
                    if s.startswith("*") and len(s.split()) >= 2 and not s.startswith("*D_NET") and not s.startswith("*PORTS"):
                        tok, mapped = s.split(None, 1)
                        name_map[tok] = mapped.strip()
                        fanalog.write(line)
                        fglobal.write(line)
                        continue
                    elif s == "" or s.startswith("*"):
                        in_name_map = False
                if s.startswith("*D_NET "):
                    parts = s.split()
                    cur_net_tok = parts[1]
                    cur_net_name = name_map.get(cur_net_tok, cur_net_tok)
                    abuf = [line]
                    gbuf = [line]
                    in_conn = False
                    in_cap = False
                    is_phys_analog = False
                    conn_nodes = set()
                    conn_lines = []
                    dnet_gnd = 0.0
                    dnet_cc = 0.0
                    atot = 0.0
                    gtot = 0.0
                    aggr_caps = collections.Counter()
                    continue
                fanalog.write(line)
                fglobal.write(line)
            else:
                if s == "*CONN":
                    in_conn = True
                    in_cap = False
                    abuf.append(line)
                    gbuf.append(line)
                elif s == "*CAP":
                    in_conn = False
                    in_cap = True
                    is_phys_analog = bool(PHYS_ANALOG_RE.search(cur_net_name)) or any(
                        "cim_bank_16x4" in cl or "u_bank" in cl for cl in conn_lines
                    )
                    abuf.append(line)
                    gbuf.append(line)
                elif s.startswith("*RES") or s.startswith("*END"):
                    in_conn = False
                    in_cap = False
                    abuf.append(line)
                    gbuf.append(line)
                    if s.startswith("*END"):
                        flush_dnet()
                elif in_conn and (s.startswith("*I ") or s.startswith("*P ")):
                    cparts = s.split()
                    if len(cparts) >= 2:
                        conn_nodes.add(cparts[1])
                    conn_lines.append(s)
                    abuf.append(line)
                    gbuf.append(line)
                elif in_cap and s and not s.startswith("*"):
                    parts = s.split()
                    if len(parts) == 3:
                        idx, node, val_s = parts
                        val = float(val_s)
                        dnet_gnd += val
                        atot += val
                        gtot += val
                        abuf.append(line)
                        gbuf.append(line)
                    elif len(parts) == 4:
                        idx, n1, n2, cc_s = parts
                        cc = float(cc_s)
                        if is_local(n1):
                            local_n, other_n = n1, n2
                        elif is_local(n2):
                            local_n, other_n = n2, n1
                        else:
                            raise RuntimeError(
                                f"Neither endpoint belongs to {cur_net_tok} ({cur_net_name}): {s}"
                            )
                        total_cc_entries += 1
                        dnet_cc += cc
                        c_a = (2.0 * cc) if is_phys_analog else cc
                        c_g = 2.0 * cc
                        atot += c_a
                        gtot += c_g
                        abuf.append(f"{idx} {local_n} {c_a:.6g}\n")
                        gbuf.append(f"{idx} {local_n} {c_g:.6g}\n")
                        agg_key = resolve_tok(other_n, name_map).split(":", 1)[0]
                        aggr_caps[agg_key] += cc
                    else:
                        abuf.append(line)
                        gbuf.append(line)
                else:
                    abuf.append(line)
                    gbuf.append(line)

        flush_dnet()

    audited_phys.sort(key=lambda x: x[0], reverse=True)
    n_phys = len(audited_phys)
    max_cc_pf = audited_phys[0][0] if audited_phys else 0.0
    max_ratio = max((x[1] for x in audited_phys), default=0.0)

    report = []
    report.append("=== STAGE 4b: ANALOG-BOUNDARY COUPLING AUDIT & 2x MILLER SUMMARY ===")
    report.append(f"Input SPEF                  : {IN_SPEF}")
    report.append(f"Analog-Boundary 2x SPEF     : {OUT_ANALOG_SPEF}")
    report.append(f"Global All-Net 2x SPEF      : {OUT_GLOBAL_SPEF}")
    report.append(f"Total *D_NET blocks         : {total_dnets}")
    report.append(f"Total *C entries            : {total_cc_entries}")
    report.append(f"Total grounded cap          : {total_gnd_cap_pf:.3f} pF")
    report.append(f"Total coupling cap          : {total_cc_cap_pf:.3f} pF")
    report.append(f"Physical analog-boundary    : {n_phys} nets (threshold >= 400; 2x C_cc sum={analog_cc_cap_pf:.3f} pF)")
    report.append(f"Broader CIM-array/boundary  : {broad_cim_cnt} nets")
    report.append(f"Worst analog C_cc           : {max_cc_pf:.6f} pF ({audited_phys[0][2] if audited_phys else 'NONE'})")
    report.append(f"Worst analog cc/tot         : {max_ratio:.4f}")
    report.append("")
    report.append("--- Top 30 Coupled Physical Analog-Boundary Nets (by C_cc pF) ---")
    report.append(f"{'Net':<55} {'C_gnd(pF)':>10} {'C_cc(pF)':>10} {'C_tot(pF)':>10} {'cc/tot':>7} {'WorstAgg(pF)':>12} {'Aggressor'}")
    for c_cc, ratio, nname, c_gnd, c_tot, wagg, wcap in audited_phys[:30]:
        report.append(
            f"{nname[:55]:<55} {c_gnd:10.5f} {c_cc:10.5f} {c_tot:10.5f} {ratio:7.3f} {wcap:12.6f} {wagg}"
        )

    if n_phys < 400:
        report.append(f"ERROR: Only {n_phys} physical analog-boundary nets audited (< 400 required)!")
        with open(OUT_LOG, "w", encoding="utf-8") as flog:
            flog.write("\n".join(report) + "\n")
        print("\n".join(report))
        return 1

    report.append("")
    report.append(f"ANALOG_COUPLING_AUDIT PASSED: audited_nets={n_phys} (broad_cim_nets={broad_cim_cnt})")
    text = "\n".join(report) + "\n"
    with open(OUT_LOG, "w", encoding="utf-8") as flog:
        flog.write(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
