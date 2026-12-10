#!/usr/bin/env python3
"""Render a JSSC-style 2-panel dark-mode layout figure for tpu_dma_2d or tpu_sfu."""

import argparse
from collections import deque
import json
import re
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.patches as patches
from PIL import Image
import pya


METAL_STYLE = {
    (68, 20): ("met1", 0x2563EB, 0x3B82F6, 4),
    (69, 20): ("met2", 0x06B6D4, 0x22D3EE, 4),
    (70, 20): ("met3", 0x10B981, 0x34D399, 5),
    (71, 20): ("met4", 0xF59E0B, 0xFBBF24, 0),
    (72, 20): ("met5", 0xF43F5E, 0xFB7185, 0),
    (68, 16): ("met1.pin", 0xFFFFFF, 0xFFFFFF, 0),
    (69, 16): ("met2.pin", 0xFFFFFF, 0xFFFFFF, 0),
    (70, 16): ("met3.pin", 0xFFFFFF, 0xFFFFFF, 0),
    (71, 16): ("met4.pin", 0xFFFFFF, 0xFFFFFF, 0),
    (72, 16): ("met5.pin", 0xFFFFFF, 0xFFFFFF, 0),
}

FF_PREFIXES = ("dfrtp", "dfstp", "dfxtp", "dlxtp", "dfbbp", "dfsbp")
OUTPUT_PINS = {"Q", "Q_N", "X", "Y", "COUT", "SUM"}


def base_net(name: str) -> str:
    return re.sub(r"\[.*$", "", name.strip().lstrip("\\"))


def classify_macro(nl_path: Path | None, design: str) -> dict[str, str]:
    inst_group: dict[str, str] = {}
    if not nl_path or not nl_path.exists():
        return inst_group

    text = nl_path.read_text(errors="ignore")
    cell_re = re.compile(r"sky130_fd_sc_hd__(\S+)\s+(\\?\S+)\s*\((.*?)\)\s*;", re.S)
    pin_re = re.compile(r"\.([A-Za-z0-9_]+)\s*\(\s*([^)]+?)\s*\)")

    net_driver: dict[str, str] = {}
    inst_inputs: dict[str, list[str]] = {}
    inst_outputs: dict[str, dict[str, str]] = {}
    is_ff: dict[str, bool] = {}

    for m in cell_re.finditer(text):
        cell_type, raw_inst, body = m.group(1), m.group(2).strip(), m.group(3)
        inst = raw_inst.lstrip("\\")
        is_ff[inst] = cell_type.startswith(FF_PREFIXES)
        in_nets, out_pins = [], {}
        for pm in pin_re.finditer(body):
            pname, nname = pm.group(1), pm.group(2).strip()
            if pname in OUTPUT_PINS:
                out_pins[pname] = nname
                net_driver[nname] = inst
            elif pname not in ("CLK", "CLK_N", "RESET_B", "SET_B", "VPWR", "VGND", "VPB", "VNB"):
                in_nets.append(nname)
        inst_inputs[inst] = in_nets
        inst_outputs[inst] = out_pins

    def bwd_cone(seed_nets: list[str], tag: str, max_depth: int = 32):
        q = deque((n, 0) for n in seed_nets)
        seen = set(seed_nets)
        while q:
            net, d = q.popleft()
            if d >= max_depth:
                continue
            drv = net_driver.get(net)
            if not drv or is_ff.get(drv, False):
                continue
            if drv not in inst_group:
                inst_group[drv] = tag
            for inp in inst_inputs.get(drv, []):
                if inp not in seen:
                    seen.add(inp)
                    q.append((inp, d + 1))

    if design == "tpu_dma_2d":
        ff_buckets = {"fsm_ctrl": [], "addr_stride": [], "mmio_cfg": []}
        for inst, ff in is_ff.items():
            if not ff:
                continue
            qb = base_net(inst_outputs[inst].get("Q", ""))
            if qb.startswith(("src_", "dst_", "mem_rd_", "mem_wr_")):
                grp = "addr_stride"
            elif qb.startswith("reg_"):
                grp = "mmio_cfg"
            else:
                grp = "fsm_ctrl"
            inst_group[inst] = grp
            ff_buckets[grp].append(inst)

        addr_seeds = ["mem_wr_we", "cim_dma_valid"] + [
            n for n in net_driver if base_net(n).startswith(("mem_rd_", "mem_wr_", "cim_dma_"))
        ]
        for i in ff_buckets["addr_stride"]:
            addr_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(addr_seeds, "addr_stride", 24)

        fsm_seeds = []
        for i in ff_buckets["fsm_ctrl"]:
            fsm_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(fsm_seeds, "fsm_ctrl", 24)

        cfg_seeds = [n for n in net_driver if base_net(n).startswith("mmio_rdata")]
        for i in ff_buckets["mmio_cfg"]:
            cfg_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(cfg_seeds, "mmio_cfg", 16)
    else:
        # tpu_sfu
        ff_buckets = {"div_sqrt": [], "acc_sm": [], "mult_vec": [], "mmio_cfg": []}
        for inst, ff in is_ff.items():
            if not ff:
                continue
            qb = base_net(inst_outputs[inst].get("Q", ""))
            if qb.startswith(("div_", "sqrt_")):
                grp = "div_sqrt"
            elif qb.startswith(("mul_", "b_reg")):
                grp = "mult_vec"
            elif qb.startswith(("accum64", "sm_", "ln_")):
                grp = "acc_sm"
            else:
                grp = "mmio_cfg"
            inst_group[inst] = grp
            ff_buckets[grp].append(inst)

        mult_seeds = [n for n in net_driver if base_net(n).startswith(("wr_data", "wr_we"))]
        for i in ff_buckets["mult_vec"]:
            mult_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(mult_seeds, "mult_vec", 32)

        acc_seeds = []
        for i in ff_buckets["acc_sm"]:
            acc_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(acc_seeds, "acc_sm", 26)

        ds_seeds = []
        for i in ff_buckets["div_sqrt"]:
            ds_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(ds_seeds, "div_sqrt", 28)

        cfg_seeds = [n for n in net_driver if base_net(n).startswith(("mmio_rdata", "rd_a_", "rd_b_", "wr_addr"))]
        for i in ff_buckets["mmio_cfg"]:
            cfg_seeds.extend(inst_inputs.get(i, []))
        bwd_cone(cfg_seeds, "mmio_cfg", 20)

    return inst_group


def parse_def(def_path: Path, inst_group: dict[str, str], design: str):
    lines = def_path.read_text(errors="ignore").splitlines()
    units = 1000.0
    die_bbox = [0.0, 0.0, 260.0, 260.0]
    cats: dict[str, list[tuple[float, float]]] = {}
    pins = {"N": [], "W": [], "S": [], "E": []}

    section = None
    cur_pin = None
    for raw in lines:
        s = raw.strip()
        if not s:
            continue
        if s.startswith("UNITS DISTANCE MICRONS"):
            units = float(s.split()[-2])
        elif s.startswith("DIEAREA"):
            nums = [int(x) for x in re.findall(r"-?\d+", s)]
            if len(nums) >= 4:
                die_bbox = [n / units for n in nums[:4]]
        elif s.startswith("COMPONENTS"):
            section = "COMPONENTS"
        elif s.startswith("END COMPONENTS"):
            section = None
        elif s.startswith("PINS"):
            section = "PINS"
        elif s.startswith("END PINS"):
            section = None
        elif section == "COMPONENTS" and s.startswith("- "):
            m = re.match(r"-\s+(\S+)\s+(\S+).*?\(\s*(-?\d+)\s+(-?\d+)\s*\)", s)
            if not m:
                continue
            inst, master, xs, ys = m.groups()
            ic = inst.lstrip("\\")
            x, y = int(xs) / units, int(ys) / units
            if any(k in master for k in ("fill_", "tapvpwrvgnd", "decap", "diode")):
                continue
            if ic.startswith(("clkbuf", "clkinv")) or "clkbuf" in master or "clkinv" in master:
                grp = "clock_tree"
            elif ic in inst_group:
                grp = inst_group[ic]
            else:
                grp = "misc_buf"
            cats.setdefault(grp, []).append((x, y))
        elif section == "PINS":
            if s.startswith("- "):
                cur_pin = s.split()[1]
            elif "+ PLACED" in s and cur_pin:
                m = re.search(r"\(\s*(-?\d+)\s+(-?\d+)\s*\)", s)
                if m and cur_pin not in ("VPWR", "VGND"):
                    px, py = int(m.group(1)) / units, int(m.group(2)) / units
                    if design == "tpu_dma_2d":
                        if cur_pin in ("clk", "rst_n", "dma_busy", "dma_done", "active_bank"):
                            pins["N"].append((px, py))
                        elif cur_pin.startswith(("mem_rd_", "mem_wr_")):
                            pins["W"].append((px, py))
                        elif cur_pin.startswith("mmio_"):
                            pins["S"].append((px, py))
                        else:
                            pins["E"].append((px, py))
                    else:
                        if cur_pin in ("clk", "rst_n", "sfu_busy", "sfu_done"):
                            pins["N"].append((px, py))
                        elif cur_pin.startswith(("rd_a_", "rd_b_")):
                            pins["W"].append((px, py))
                        elif cur_pin.startswith("mmio_"):
                            pins["S"].append((px, py))
                        else:
                            pins["E"].append((px, py))
                cur_pin = None
    return die_bbox, cats, pins


def render_klayout_dark_metals(gds_path: Path, out_png: Path, resolution: int = 1400):
    lyp_path = "/foss/pdks/sky130A/libs.tech/klayout/tech/sky130A.lyp"
    lv = pya.LayoutView()
    lv.set_config("grid-visible", "false")
    lv.set_config("grid-show-ruler", "false")
    lv.set_config("text-visible", "false")
    lv.set_config("background-color", "#0b1020")
    lv.load_layout(str(gds_path))
    lv.max_hier()
    lv.zoom_fit()
    lv.load_layer_props(lyp_path)
    it = lv.begin_layers()
    while not it.at_end():
        lp = it.current()
        key = (lp.source_layer, lp.source_datatype)
        if key in METAL_STYLE:
            _, fill_c, frame_c, dither = METAL_STYLE[key]
            lp.visible = True
            lp.fill_color = fill_c
            lp.frame_color = frame_c
            lp.dither_pattern = dither
            lp.width = 1
        else:
            lp.visible = False
        it.next()
    top_bbox = lv.active_cellview().layout().top_cell().dbbox()
    w = resolution
    h = int(round(w / (top_bbox.width() / top_bbox.height())))
    lv.save_image_with_options(str(out_png), w, h, oversampling=0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--design", required=True, choices=["tpu_dma_2d", "tpu_sfu"])
    ap.add_argument("--run-dir", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    run_dir = Path(args.run_dir)
    final_dir = run_dir / "final"
    metrics = json.loads((final_dir / "metrics.json").read_text())
    gds_path = final_dir / "gds" / f"{args.design}.gds"
    def_path = final_dir / "def" / f"{args.design}.def"
    nl_path = run_dir / "06-yosys-synthesis" / f"{args.design}.nl.v"

    tmp_metal = Path(f"/tmp/{args.design}_metals_dark.png")
    render_klayout_dark_metals(gds_path, tmp_metal)
    inst_group = classify_macro(nl_path, args.design)
    die_bbox, cats, pins = parse_def(def_path, inst_group, args.design)
    x0, y0, x1, y1 = die_bbox
    die_w, die_h = x1 - x0, y1 - y0

    area_um2 = metrics.get("design__die__area", die_w * die_h)
    stdcells = int(metrics.get("design__instance__count__stdcell", 0))
    util_pct = float(metrics.get("design__instance__utilization", 0.0)) * 100.0
    wl_mm = float(metrics.get("route__wirelength", 0.0)) / 1000.0
    pwr_mw = float(metrics.get("power__total", 0.0)) * 1000.0
    drc_cnt = int(metrics.get("magic__drc_error__count", 0)) + int(metrics.get("klayout__drc_error__count", 0))
    lvs_cnt = int(metrics.get("design__lvs_error__count", 0))
    ant_cnt = int(metrics.get("route__antenna_violation__count", 0))

    sdc_path = final_dir / "sdc" / f"{args.design}.sdc"
    clk_per = 28.0
    if sdc_path.exists():
        m_clk = re.search(r"-period\s+([0-9.]+)", sdc_path.read_text())
        if m_clk:
            clk_per = float(m_clk.group(1))
    tt_slack = float(metrics.get("timing__setup__ws__corner:max_tt_025C_1v80", 0.0))
    ss_slack = float(metrics.get("timing__setup__ws__corner:max_ss_100C_1v60", 0.0))
    fmax_tt = 1000.0 / max(clk_per - tt_slack, 0.1)
    fmax_ss = 1000.0 / max(clk_per - ss_slack, 0.1)

    fig = plt.figure(figsize=(15.4, 8.8), dpi=180, facecolor="#090d16")
    gs = fig.add_gridspec(1, 2, width_ratios=[1.0, 1.0], wspace=0.14,
                          left=0.055, right=0.96, top=0.84, bottom=0.16)

    fig.suptitle(
        f"{args.design} — Sky130A 130nm Physical Layout & Sub-Block Map",
        color="#f8fafc", fontsize=15.5, fontweight="bold", y=0.955
    )
    fig.text(
        0.5, 0.912,
        f"Die: {die_w:.1f} × {die_h:.1f} µm ({area_um2/1e6:.4f} mm²)   |   "
        f"{stdcells:,} stdcells ({util_pct:.1f}% util)   |   "
        f"Wire: {wl_mm:.1f} mm   |   Power: {pwr_mw:.2f} mW   |   "
        f"Fmax: {fmax_tt:.1f} MHz TT / {fmax_ss:.1f} MHz SS   |   "
        f"DRC: {drc_cnt}  LVS: {lvs_cnt}  Ant: {ant_cnt}",
        ha="center", va="center", color="#94a3b8", fontsize=10.0, family="monospace"
    )

    ax1 = fig.add_subplot(gs[0, 0], facecolor="#0b1020")
    ax1.imshow(Image.open(tmp_metal), extent=[x0, x1, y0, y1], origin="upper")
    ax1.set_title("A. Physical Metal Stack (met1–met5 + Pins, Filler Hidden)",
                  color="#e2e8f0", fontsize=11.5, fontweight="bold", pad=10)
    ax1.set_ylabel("Y (µm)", color="#94a3b8", fontsize=9.5)

    sb_len = 50.0
    sb_x, sb_y = x1 - sb_len - 14, y0 + 12
    ax1.add_patch(patches.Rectangle((sb_x - 4, sb_y - 4), sb_len + 8, 20,
                                    facecolor="#090d16", edgecolor="#334155", alpha=0.88, lw=0.8, zorder=10))
    ax1.plot([sb_x, sb_x + sb_len], [sb_y + 3, sb_y + 3], color="#f8fafc", lw=2.5, zorder=11)
    ax1.text(sb_x + sb_len / 2, sb_y + 8, f"{int(sb_len)} µm", color="#f8fafc", fontsize=8.5,
             fontweight="bold", ha="center", va="bottom", zorder=11)

    metal_handles = [
        patches.Patch(color="#2563eb", label="met1 (local)"),
        patches.Patch(color="#06b6d4", label="met2 (vertical)"),
        patches.Patch(color="#10b981", label="met3 (horizontal)"),
        patches.Patch(color="#f59e0b", label="met4 (bus/PDN)"),
        patches.Patch(color="#f43f5e", label="met5 (top PDN)"),
    ]
    ax1.legend(handles=metal_handles, loc="upper center", bbox_to_anchor=(0.5, -0.095),
               ncol=3, frameon=True, facecolor="#0f172a", edgecolor="#1e293b",
               labelcolor="#cbd5e1", fontsize=8.2)

    ax2 = fig.add_subplot(gs[0, 1], facecolor="#0b1020")
    ax2.add_patch(patches.Rectangle((x0, y0), die_w, die_h, fill=False,
                                    edgecolor="#475569", lw=1.2, zorder=1))

    if args.design == "tpu_dma_2d":
        specs = [
            ("misc_buf",    "#334155", 7.0, 0.48, "Buffers / Glue"),
            ("mmio_cfg",    "#8b5cf6", 12.0, 0.85, "MMIO Registers (0x00–0x18)"),
            ("fsm_ctrl",    "#f59e0b", 13.0, 0.90, "2D Loop FSM & Counters"),
            ("addr_stride", "#10b981", 13.0, 0.92, "Stride Adders & CIM Stream"),
            ("clock_tree",  "#f8fafc", 14.0, 0.92, "Clock Tree (CTS)"),
        ]
        edge_txt = {
            "N": "N: clk · rst_n · dma_busy/done · bank",
            "W": "W: Mem Rd/Wr (129b)",
            "S": "S: MMIO Config (71b)",
            "E": "E: CIM Stream (43b)",
        }
    else:
        specs = [
            ("misc_buf",   "#334155", 4.5, 0.42, "Buffers / Glue"),
            ("mmio_cfg",   "#8b5cf6", 7.5, 0.82, "MMIO & Vector Addr Gen"),
            ("acc_sm",     "#38bdf8", 8.5, 0.88, "Softmax ROM & LN Accum"),
            ("div_sqrt",   "#f59e0b", 9.0, 0.90, "64b Restoring Div & Sqrt FSM"),
            ("mult_vec",   "#10b981", 9.5, 0.92, "Radix-4 Seq Mult & GELU/SiLU"),
            ("clock_tree", "#f8fafc", 10.0, 0.90, "Clock Tree (CTS)"),
        ]
        edge_txt = {
            "N": "N: clk · rst_n · sfu_busy/done",
            "W": "W: Dual Vector Read (128b)",
            "S": "S: MMIO Config (71b)",
            "E": "E: Vector Write (65b)",
        }

    leg_handles = []
    for key, col, sz, al, lbl in specs:
        pts = cats.get(key, [])
        if not pts:
            continue
        ax2.scatter([p[0] for p in pts], [p[1] for p in pts],
                    s=sz, c=col, alpha=al, linewidths=0, marker="s", zorder=3)
        leg_handles.append(patches.Patch(color=col, label=f"{lbl} ({len(pts):,})"))

    for px, py in pins["N"]:
        ax2.scatter([px], [py], s=32, c="#fef08a", marker="v", zorder=8)
    for px, py in pins["W"]:
        ax2.scatter([px], [py], s=14, c="#38bdf8", marker=">", zorder=7)
    for px, py in pins["S"]:
        ax2.scatter([px], [py], s=14, c="#c084fc", marker="^", zorder=7)
    for px, py in pins["E"]:
        ax2.scatter([px], [py], s=14, c="#fb7185", marker="<", zorder=7)

    ax2.set_title("B. Sub-Block Placement (Netlist Cone-Traced) & Interface Pins",
                  color="#e2e8f0", fontsize=11.5, fontweight="bold", pad=10)

    pad = max(die_w, die_h) * 0.055
    for ax in (ax1, ax2):
        for (px, py, txt, col, rot) in [
            (x0 + die_w * 0.5, y1 + pad * 0.52, edge_txt["N"], "#fef08a", 0),
            (x0 - pad * 0.52, y0 + die_h * 0.5, edge_txt["W"], "#38bdf8", 90),
            (x0 + die_w * 0.5, y0 - pad * 0.52, edge_txt["S"], "#c084fc", 0),
            (x1 + pad * 0.52, y0 + die_h * 0.5, edge_txt["E"], "#fb7185", 270),
        ]:
            ax.text(px, py, txt, color=col, fontsize=8.2, fontweight="bold",
                    rotation=rot, ha="center", va="center",
                    bbox=dict(boxstyle="round,pad=0.20", fc="#090d16", ec=col, lw=0.9, alpha=0.92),
                    zorder=12)
        ax.set_xlim(x0 - pad, x1 + pad)
        ax.set_ylim(y0 - pad, y1 + pad)
        ax.set_aspect("equal")
        ax.set_xlabel("X (µm)", color="#94a3b8", fontsize=9.5)
        ax.tick_params(colors="#64748b", labelsize=8.5)
        for sp in ax.spines.values():
            sp.set_edgecolor("#1e293b")

    ax2.legend(handles=leg_handles, loc="upper center", bbox_to_anchor=(0.5, -0.085),
               ncol=2, frameon=True, facecolor="#0f172a", edgecolor="#1e293b",
               labelcolor="#cbd5e1", fontsize=8.0)

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=180, facecolor="#090d16")
    plt.close(fig)
    print(f"Saved {args.design} pretty PNG -> {out_path}")


if __name__ == "__main__":
    main()
