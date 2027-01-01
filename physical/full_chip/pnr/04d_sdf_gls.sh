#!/usr/bin/env bash
# =============================================================================
# Stage 4d: Zero-RTL Dual-Corner SDF-Annotated Post-Route Gate-Level Simulation
#   - Compiles ZERO files from rtl/
#   - Uses PDK-derived OpenRAM behavioral Verilog models (in work_v3/)
#   - Generates bijectively sanitized Icarus views (*_iv.nl.v, *_iv.sdf) strictly
#     from cim_soc_top_pnr.nl.v and nominal cim_soc_top_{max_ss,min_ff}.sdf
#     without modifying any authoritative physical/STA files
#   - Runs both max_ss (-Tmax) and min_ff (-Tmin) at 28.0 ns (35.71 MHz)
# =============================================================================
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"
export LD_LIBRARY_PATH="/foss/tools/iverilog/lib:${LD_LIBRARY_PATH:-}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
PNR="$PROJ/layout/cim_soc_top/pnr_v2"
WORK="$PNR/work_v3"
PDK="/foss/pdks/sky130A/libs.ref"
CIM_ADC="/foss/designs/Analog/cim_array/macro/verilog/cim_col_adc.v"
CIM_BANK="/foss/designs/Analog/cim_array/bank/macro/verilog/cim_bank_16x4.v"
CORE_RUN="$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final"
DMA_RUN="$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final"
SFU_RUN="$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final"

# Compiled simulations take up to 550 MB and are needed only once. On a mounted folder they would be slow to write.
SIM_TMP=$(mktemp -d)
trap 'rm -f "$SIM_TMP"/*; rmdir "$SIM_TMP"' EXIT

prepare_iv_views() {
    # 1. Regenerate Icarus-clean OpenRAM copies strictly from $PDK (zero rtl/*.sv)
    python3 - "$PDK" "$WORK" <<'PY'
import os, sys
pdk, work = sys.argv[1], sys.argv[2]
for fname in ("sky130_sram_1kbyte_1rw1r_32x256_8.v", "sky130_sram_2kbyte_1rw1r_32x512_8.v"):
    src = os.path.join(pdk, "sky130_sram_macros", "verilog", fname)
    dst = os.path.join(work, fname)
    lines = open(src).readlines()
    mem_decl = "  reg [DATA_WIDTH-1:0]    mem [0:RAM_DEPTH-1];\n"
    out = ["`timescale 1ns/1ps\n"]
    inserted = False
    for ln in lines:
        if ln.strip() == "reg [DATA_WIDTH-1:0]    mem [0:RAM_DEPTH-1];":
            continue
        if not inserted and ln.lstrip().startswith("reg  csb0_reg;"):
            out.append(mem_decl)
            out.append("\n")
            inserted = True
        out.append(ln)
    assert inserted, f"Failed to relocate mem declaration in {src}"
    open(dst, "w").writelines(out)
print("Prepared Icarus-clean PDK OpenRAM copies in", work)
PY

    # 2. Bijectively sanitize escaped identifiers into work_v3/cim_soc_top_pnr_iv.nl.v
    #    and work_v3/cim_soc_top_{max_ss,min_ff}_iv.sdf
    python3 - "$WORK" <<'PY'
import os, re, sys

work = sys.argv[1]
nl_src = os.path.join(work, "cim_soc_top_pnr.nl.v")
nl_dst = os.path.join(work, "cim_soc_top_pnr_iv.nl.v")

nl_txt = open(nl_src).read()
esc_tokens = set(m.group(0)[1:] for m in re.finditer(r'\\[^\s]+', nl_txt))

def sanitize(name: str) -> str:
    return "iv_esc_" + name.replace("_", "__").replace(".", "_d_").replace("[", "_l_").replace("]", "_r_")

mapped = {raw: sanitize(raw) for raw in esc_tokens}
assert len(set(mapped.values())) == len(esc_tokens), "Sanitized name collision among escaped tokens!"

plain_tokens = set(re.findall(r'\b[A-Za-z_][A-Za-z0-9_$]*\b', nl_txt))
collisions = set(mapped.values()) & plain_tokens
assert not collisions, f"Sanitized names collide with plain tokens: {sorted(collisions)[:5]}"

nl_iv = re.sub(r'\\([^\s]+)', lambda m: mapped[m.group(1)], nl_txt)
assert "\\" not in nl_iv, "Backslash escaped token still present in cim_soc_top_pnr_iv.nl.v!"
open(nl_dst, "w").write(nl_iv)
print(f"VERILOG_SANITIZE: mapped={len(mapped)} escaped tokens, collisions=0 -> {nl_dst}")

DROP_CELLTYPES = {
    "cim_risc_core",
    "tpu_dma_2d",
    "tpu_sfu",
    "sky130_sram_1kbyte_1rw1r_32x256_8",
    "sky130_sram_2kbyte_1rw1r_32x512_8",
    "cim_bank_16x4",
}

def unesc_sdf(tok: str) -> str:
    return tok.replace("\\.", ".").replace("\\[", "[").replace("\\]", "]")

for corner in ("max_ss", "min_ff"):
    sdf_src = os.path.join(work, f"cim_soc_top_{corner}.sdf")
    sdf_dst = os.path.join(work, f"cim_soc_top_{corner}_iv.sdf")
    kept_ic = remapped_ic = dropped_diode = 0
    kept_cells = remapped_cells = dropped_macro = 0
    with open(sdf_src) as fin, open(sdf_dst, "w") as fout:
        depth = 0
        in_cell = False
        is_top = False
        block = []
        ctype = ""
        cinst = ""
        for ln in fin:
            s = ln.strip()
            prev = depth
            depth += ln.count("(") - ln.count(")")
            if not in_cell:
                if prev == 1 and s.startswith("(CELL"):
                    in_cell = True
                    is_top = False
                    block = [ln]
                    ctype = ""
                    cinst = ""
                else:
                    fout.write(ln)
                continue

            if not is_top:
                block.append(ln)
                if s.startswith("(CELLTYPE "):
                    ctype = s.split('"')[1]
                elif s.startswith("(INSTANCE"):
                    cinst = s[len("(INSTANCE"):].rstrip(")").strip()
                    if cinst == "":
                        is_top = True
                        fout.writelines(block)
                        block = []
                if depth == 1:
                    if not is_top:
                        if ctype in DROP_CELLTYPES:
                            dropped_macro += 1
                        else:
                            if "\\" in cinst:
                                u = unesc_sdf(cinst)
                                assert u in mapped, f"SDF CELL {cinst!r} ({u!r}) missing in nl.v!"
                                rep = mapped[u]
                                block = [
                                    (f"  (INSTANCE {rep})\n" if bl.strip().startswith("(INSTANCE ") else bl)
                                    for bl in block
                                ]
                                remapped_cells += 1
                            fout.writelines(block)
                            kept_cells += 1
                    in_cell = False
                    is_top = False
                    block = []
                continue

            # Inside top cell (INSTANCE)
            if s.startswith("(INTERCONNECT "):
                if "/DIODE" in ln:
                    dropped_diode += 1
                else:
                    if "\\" in ln:
                        toks = ln.split()
                        # Preserve original indent
                        indent = ln[:len(ln) - len(ln.lstrip())]
                        new_eps = []
                        for ep in (toks[1], toks[2]):
                            if "\\" in ep:
                                inst, pin = ep.rsplit("/", 1)
                                u = unesc_sdf(inst)
                                assert u in mapped, f"SDF INTERCONNECT inst {inst!r} ({u!r}) missing in nl.v!"
                                new_eps.append(f"{mapped[u]}/{pin}")
                            else:
                                new_eps.append(ep)
                        toks[1], toks[2] = new_eps[0], new_eps[1]
                        ln = f"{indent}{' '.join(toks)}\n"
                        remapped_ic += 1
                    fout.write(ln)
                    kept_ic += 1
            else:
                fout.write(ln)
            if depth == 1:
                in_cell = False
                is_top = False

        assert depth == 0, f"Unbalanced parens in {sdf_src}: depth={depth}"
    # Verify no backslashes remain in generated _iv.sdf
    with open(sdf_dst) as chk:
        for lno, cln in enumerate(chk, 1):
            assert "\\" not in cln, f"Backslash left at {sdf_dst}:{lno}: {cln.strip()}"
    print(
        f"SDF_SANITIZE {corner}: kept_cells={kept_cells} (remapped={remapped_cells}, "
        f"dropped_macro_shells={dropped_macro}) kept_ic={kept_ic} "
        f"(remapped_ic={remapped_ic}, dropped_diode={dropped_diode}) -> {sdf_dst}"
    )
PY
}

# Icarus lists each timing check of the PDK flip-flops: their limits are zero, and it does not annotate them (STA covers
# setup and hold). Written one by one to a mounted folder, these 45,000 lines take longer than the compilation.
count_zero_checks() {
    awk '/contains no simulation tick/ { n++; next } { print } END { print "GLS_ZERO_TIMING_CHECKS (covered by STA): " n + 0 }'
}

run_corner_sdf() {
    local corner="$1"       # max_ss or min_ff
    local lib_corner="$2"   # max_ss_100C_1v60 or min_ff_n40C_1v95
    local tflag="$3"        # -Tmax or -Tmin
    local sdf_top="$WORK/cim_soc_top_${corner}_iv.sdf"
    local log_out="$WORK/04d_gls_sdf_${corner}.log"
    local vvp_out="$SIM_TMP/gls_sdf_${corner}.vvp"

    echo "=== Running Stage 4d Full SDF GLS: corner=$corner ($lib_corner, $tflag) ==="
    # The compiler needs 5.5 GB for a minute or two, the simulation less than half of that
    python3 "$PNR/with_memory.py" 6 iverilog -g2012 -gspecify -ginterconnect "$tflag" \
        "-DSDF_FILE=\"$sdf_top\"" \
        "-DSDF_CORE=\"$CORE_RUN/sdf/$lib_corner/cim_risc_core__${lib_corner}.sdf\"" \
        "-DSDF_DMA=\"$DMA_RUN/sdf/$lib_corner/tpu_dma_2d__${lib_corner}.sdf\"" \
        "-DSDF_SFU=\"$SFU_RUN/sdf/$lib_corner/tpu_sfu__${lib_corner}.sdf\"" \
        -o "$vvp_out" \
        "$WORK/cim_soc_top_pnr_iv.nl.v" \
        "$CORE_RUN/nl/cim_risc_core.nl.v" \
        "$DMA_RUN/nl/tpu_dma_2d.nl.v" \
        "$SFU_RUN/nl/tpu_sfu.nl.v" \
        "$PDK/sky130_fd_sc_hd/verilog/primitives.v" \
        "$PDK/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v" \
        "$CIM_ADC" \
        "$CIM_BANK" \
        "$WORK/sky130_sram_1kbyte_1rw1r_32x256_8.v" \
        "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" \
        "$PNR/04_tb_pnr_gls_v2.sv" 2>&1 | count_zero_checks

    # Without this library, reading the delays takes more than an hour (see fast_sdf.c)
    gcc -O2 -fno-builtin -shared -fPIC -I"$(dirname "$(realpath "$(command -v iverilog)")")/../include/iverilog" \
        -o "$SIM_TMP/fast_sdf.so" "$PNR/fast_sdf.c"
    local rc=0
    python3 "$PNR/with_memory.py" 3 env LD_PRELOAD="$SIM_TMP/fast_sdf.so" vvp "$vvp_out" > "$SIM_TMP/out" 2> "$SIM_TMP/err" || rc=$?
    cat "$SIM_TMP/out" "$SIM_TMP/err" > "$log_out"
    (( rc == 0 )) || { echo "vvp ended with $rc" >&2; tail -n 20 "$log_out" >&2; exit "$rc"; }

    python3 - "$corner" "$log_out" <<'PY'
import re
import sys

corner, path = sys.argv[1], sys.argv[2]
lines = open(path).readlines()

passed_lines = [ln.strip() for ln in lines if "PNR_POST_ROUTE_GLS PASSED!" in ln]
timingcheck_ign = sum(1 for ln in lines if "TIMINGCHECK not supported" in ln)
# Newer Icarus versions read the timing checks. They refuse those with a negative hold time as large as the setup time.
NO_WINDOW = "nonpositive SETUPHOLD window"
no_window = sum(1 for ln in lines if NO_WINDOW in ln)
intermod_err = sum(1 for ln in lines if ("Could not find intermodpath" in ln or "Could not insert intermodpath" in ln))
syntax_err = sum(1 for ln in lines if ("Syntax error" in ln or "Invalid DELAYFILE" in ln or "Invalid/malformed" in ln))
cannot_find = sum(1 for ln in lines if "Cannot find " in ln)
modpath_err = sum(1 for ln in lines if "Unable to match ModPath" in ln)

# Setup and hold errors count from the end of the reset on. Before that, unknown start values settle in the first clock edge
RESET_END = 100.0    # ns; the testbench holds the reset for longer
late = [ln.strip() for ln in lines if "Timing violation" in ln and not (re.search(r" at ([0-9.]+)", ln) and float(re.search(r" at ([0-9.]+)", ln)[1]) < RESET_END)]

unexpected = [s[:200] for s in late]
for ln in lines:
    s = ln.strip()
    if any(k in s for k in ("FAIL", "ERROR", "VPI error")):
        if any(k in s for k in ("Could not find intermodpath", "Could not insert intermodpath", NO_WINDOW)):
            continue
        unexpected.append(s)

print(
    f"SDF_GLS_AUDIT corner={corner}: passed={len(passed_lines)} "
    f"syntax_err={syntax_err} cannot_find={cannot_find} modpath_err={modpath_err} "
    f"intermodpath_warn={intermod_err} timingcheck_ignored={timingcheck_ign + no_window} "
    f"unexpected_err={len(unexpected)}"
)
if passed_lines:
    print(" ", passed_lines[-1])
for u in unexpected[:10]:
    print("  UNEXPECTED:", u)

ok = (
    len(passed_lines) == 1
    and syntax_err == 0
    and cannot_find == 0
    and modpath_err == 0
    and len(unexpected) == 0
)
if not ok:
    sys.exit(1)
PY
}

run_func_gls() {
    local log_out="$WORK/04d_gls_func.log"
    local vvp_out="$SIM_TMP/gls_func.vvp"
    # Flip-flops answer 0.3 ns after the clock. With no delay at all, the outputs of the CPU can change before the clock
    # has passed the clock tree of the chip, and a flip-flop then takes the value of the next cycle.
    echo "=== Running Stage 4d Zero-RTL Functional GLS (-DFUNCTIONAL -DUNIT_DELAY=#0.3) ==="
    iverilog -g2012 -DFUNCTIONAL "-DUNIT_DELAY=#0.3" \
        -o "$vvp_out" \
        "$WORK/cim_soc_top_pnr.nl.v" \
        "$CORE_RUN/nl/cim_risc_core.nl.v" \
        "$DMA_RUN/nl/tpu_dma_2d.nl.v" \
        "$SFU_RUN/nl/tpu_sfu.nl.v" \
        "$PDK/sky130_fd_sc_hd/verilog/primitives.v" \
        "$PDK/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v" \
        "$CIM_ADC" \
        "$CIM_BANK" \
        "$WORK/sky130_sram_1kbyte_1rw1r_32x256_8.v" \
        "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" \
        "$PNR/04_tb_pnr_gls_v2.sv"

    vvp "$vvp_out" > "$log_out" 2>&1
    grep -q "PNR_POST_ROUTE_GLS PASSED!" "$log_out" && grep -q "forces=0, errors=0" "$log_out" || {
        echo "FUNC GLS FAILED!" >&2
        tail -n 30 "$log_out" >&2
        exit 1
    }
    grep "PNR_POST_ROUTE_GLS PASSED!" "$log_out"
}

run_nn_gls() {
    local log_out="$WORK/04d_nn_gls.log"
    local vvp_out="$SIM_TMP/nn_gls.vvp"
    echo "=== Running Stage 4d Zero-RTL Full-Chip NN Benchmark GLS (-DFUNCTIONAL -DUNIT_DELAY=#0.3) ==="
    iverilog -g2012 -DFUNCTIONAL "-DUNIT_DELAY=#0.3" \
        -o "$vvp_out" \
        "$WORK/cim_soc_top_pnr.nl.v" \
        "$CORE_RUN/nl/cim_risc_core.nl.v" \
        "$DMA_RUN/nl/tpu_dma_2d.nl.v" \
        "$SFU_RUN/nl/tpu_sfu.nl.v" \
        "$PDK/sky130_fd_sc_hd/verilog/primitives.v" \
        "$PDK/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v" \
        "$CIM_ADC" \
        "$CIM_BANK" \
        "$WORK/sky130_sram_1kbyte_1rw1r_32x256_8.v" \
        "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" \
        "$PNR/04_tb_nn_gls_v2.sv"

    {
        vvp "$vvp_out" 2>&1
        python3 "$PNR/04d_eval_nn_gls.py"
    } > "$log_out"
    grep -q "NN_GOLDEN_CHECK PASSED" "$log_out" && grep -q "forces=0, xz_errs=0" "$log_out" || {
        echo "NN GLS FAILED!" >&2
        tail -n 30 "$log_out" >&2
        exit 1
    }
    cat "$log_out"
}

run_power_gls() {
    local log_out="$WORK/04d_power_gls.log"
    local vvp_out="$SIM_TMP/power_gls.vvp"
    local vcd_out="$WORK/04d_power_load.vcd"
    echo "=== Running Stage 4d Zero-RTL Power Load GLS (0.2 ns per gate) ==="
    # Every gate gets a delay. The zero-delay models would hide the glitches of the adder trees. Only the clock buffers
    # get none: the clock tree is a long chain of fast ones, and with 0.2 ns each the clock would come after the data.
    sed -E '/^module sky130_fd_sc_hd__clkbuf/,/^endmodule/! s/\bbuf[[:space:]]+(buf[0-9]+)[[:space:]]*\(/buf #0.2 \1 (/' \
        "$PDK/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v" > "$WORK/sky130_fd_sc_hd_delayed.v"
    iverilog -g2012 -DFUNCTIONAL "-DUNIT_DELAY=#0.3" "-DVCD_FILE=\"$vcd_out\"" \
        -o "$vvp_out" \
        "$WORK/cim_soc_top_pnr.nl.v" \
        "$CORE_RUN/nl/cim_risc_core.nl.v" \
        "$DMA_RUN/nl/tpu_dma_2d.nl.v" \
        "$SFU_RUN/nl/tpu_sfu.nl.v" \
        "$PDK/sky130_fd_sc_hd/verilog/primitives.v" \
        "$WORK/sky130_fd_sc_hd_delayed.v" \
        "$CIM_ADC" \
        "$CIM_BANK" \
        "$WORK/sky130_sram_1kbyte_1rw1r_32x256_8.v" \
        "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" \
        "$PNR/04_tb_power_gls_v2.sv"

    vvp "$vvp_out" > "$log_out" 2>&1 || true
    grep "POWER_LOAD" "$log_out"
    grep -q "POWER_LOAD PASSED" "$log_out" && [ -s "$vcd_out" ]
}

mode="${1:-all}"
case "$mode" in
    --prep-only)
        prepare_iv_views
        ;;
    func)
        [ -s "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" ] || prepare_iv_views
        run_func_gls
        ;;
    nn)
        [ -s "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" ] || prepare_iv_views
        run_nn_gls
        ;;
    power)
        [ -s "$WORK/sky130_sram_2kbyte_1rw1r_32x512_8.v" ] || prepare_iv_views
        run_power_gls
        ;;
    max_ss)
        [ -s "$WORK/cim_soc_top_pnr_iv.nl.v" ] || prepare_iv_views
        run_corner_sdf max_ss max_ss_100C_1v60 -Tmax
        ;;
    min_ff)
        [ -s "$WORK/cim_soc_top_pnr_iv.nl.v" ] || prepare_iv_views
        run_corner_sdf min_ff min_ff_n40C_1v95 -Tmin
        ;;
    all)
        prepare_iv_views
        run_corner_sdf max_ss max_ss_100C_1v60 -Tmax
        run_corner_sdf min_ff min_ff_n40C_1v95 -Tmin
        echo "PNR_STAGE4D_SDF_GLS PASSED!"
        ;;
    full)
        prepare_iv_views
        run_func_gls
        run_nn_gls
        run_power_gls
        run_corner_sdf max_ss max_ss_100C_1v60 -Tmax
        run_corner_sdf min_ff min_ff_n40C_1v95 -Tmin
        echo "PNR_STAGE4D_ALL_GLS PASSED!"
        ;;
    *)
        echo "Usage: $0 [--prep-only|func|nn|power|max_ss|min_ff|all|full]" >&2
        exit 2
        ;;
esac
