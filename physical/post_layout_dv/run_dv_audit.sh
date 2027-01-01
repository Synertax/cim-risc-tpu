#!/usr/bin/env bash
# =============================================================================
# run_dv_audit.sh  --  Pre/post-layout DV audit for cim_risc_tpu
# Run INSIDE the iic-osic-tools container:
#   bash /foss/designs/Digital/cim_risc_tpu/layout/post_layout_dv/run_dv_audit.sh
# Every section logs to layout/post_layout_dv/logs/audit_*.log and keeps going
# on failure; a PASS/FAIL table is printed at the end.
# =============================================================================
set -uo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"
export LD_LIBRARY_PATH="/foss/tools/iverilog/lib:/foss/tools/kepler-formal/lib:${LD_LIBRARY_PATH:-}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
DV="$PROJ/layout/post_layout_dv"
LOG="$DV/logs"; mkdir -p "$LOG"
TMP="$(mktemp -d)"
cd "$PROJ"

PDK="${PDK_ROOT:-/foss/pdks}/sky130A"
SKY_PRIM="$PDK/libs.ref/sky130_fd_sc_hd/verilog/primitives.v"
SKY_CELLS="$PDK/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v"
# Newer iic-osic-tools images ship the PDK timing libraries as .lib.gz only. The tools here read both.
pdk_lib() { if [ -f "$1" ]; then echo "$1"; else echo "$1.gz"; fi; }
LIB_TT="$(pdk_lib "$PDK/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib")"

# Signed-off runs (override via env if auditing another run)
CORE_RUN="${CORE_RUN:-layout/cim_risc_core/runs/sky130_core_v10_muldiv_irq}"
DMA_RUN="${DMA_RUN:-layout/tpu_dma_2d/runs/sky130_dma_v4_openram}"
SFU_RUN="${SFU_RUN:-layout/tpu_sfu/runs/sky130_sfu_v10_openram}"

PKG="rtl/cim_isa_pkg.sv"
OPENRAM="rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v rtl/sky130_sram_2kbyte_1rw1r_32x512_8.v rtl/sram_bank_arb_1rw1r.sv rtl/hw_result_path.sv rtl/word_fifo.sv"
BEHAV="$PKG $OPENRAM rtl/cim_icg_cell.sv rtl/cim_col_slice.sv rtl/cim_sram_array.sv ../../Analog/cim_bit_macro/verilog/cim_bit_macro.v rtl/cim_bit_ctrl.sv"
FULL_RTL="$BEHAV rtl/regfile.sv rtl/alu.sv rtl/hazard_unit.sv rtl/muldiv.sv rtl/cpu_timer.sv rtl/cim_risc_core.sv rtl/tpu_dma_2d.sv rtl/tpu_sfu.sv rtl/cim_soc_top.sv"
NL_FINAL="$CORE_RUN/final/nl/cim_risc_core.nl.v $DMA_RUN/final/nl/tpu_dma_2d.nl.v $SFU_RUN/final/nl/tpu_sfu.nl.v"

declare -A RES
record() { RES["$1"]="$2"; printf '  -> %-45s %s\n' "$1" "$2"; }

run_sim() {   # name vvp pass_regex [plusargs...]
  local name="$1" vvp="$2" pat="$3"; shift 3
  local lf="$LOG/audit_${name}.log"
  # Capture stdout and stderr separately before combining so Icarus VPI/SDF messages
  # never interleave mid-line with simulation output.
  timeout 3600 vvp -n "$vvp" "$@" > "$lf.out" 2> "$lf.err"
  cat "$lf.out" "$lf.err" > "$lf"
  rm -f "$lf.out" "$lf.err"
  if grep -Eq "$pat" "$lf" && ! grep -Eq "(^|[^A-Za-z])(FAIL|ERROR)([^A-Za-z]|$)|^Error:|VPI error|[Tt]iming violation" "$lf"; then
    record "$name" PASS
  else
    record "$name" "FAIL (see $lf)"
    grep -E "(^|[^A-Za-z])(FAIL|ERROR)([^A-Za-z]|$)|^Error:|VPI error|[Tt]iming violation" "$lf" | sort | uniq -c | head -5
  fi
}

# Icarus messages about the SDF file itself, which must not count as failures. Older versions ignore every
# TIMINGCHECK. Newer ones check setup, recovery and pulse width, and raise negative hold limits to zero
# (stricter than the library), printing "SDF ERROR ... negative HOLD must be zero" for each.
sdf_notes() { # logfile -> the log without those messages
  sed -E \
    -e 's/SDF WARNING: [^:]+:[0-9]+: TIMINGCHECK not supported\.//g' \
    -e 's/SDF ERROR: [^:]+:[0-9]+: Could not find intermodpath!//g' \
    -e 's/SDF ERROR: [^:]+:[0-9]+: nonpositive SETUPHOLD window in [^;]+; negative HOLD must be zero\.//g' \
    -e 's/VPI error: Could not insert intermodpath!//g' "$1"
}

run_sdf_sim() { # name vvp pass_regex [plusargs...]
  # NOTE: 9-corner post-route OpenSTA is the authoritative timing signoff engine.
  # We check functional PASS, zero FAIL/Timing violations, zero Chosen-value errors,
  # and report what sdf_notes() leaves out, so nothing is silently masked.
  local name="$1" vvp="$2" pat="$3"; shift 3
  local lf="$LOG/audit_${name}.log"
  # Capture stdout and stderr separately before combining so Icarus VPI/SDF messages
  # never interleave mid-line with simulation output.
  timeout 3600 vvp -n "$vvp" "$@" > "$lf.out" 2> "$lf.err"
  cat "$lf.out" "$lf.err" > "$lf"
  rm -f "$lf.out" "$lf.err"
  local n_sdf_val n_intermod n_tchk n_hold0 n_bad
  n_sdf_val=$(grep -c "Chosen value not defined" "$lf" || true)
  n_intermod=$(grep -c "Could not find intermodpath" "$lf" || true)
  n_tchk=$(grep -c "TIMINGCHECK not supported" "$lf" || true)
  n_hold0=$(grep -c "negative HOLD must be zero" "$lf" || true)
  n_bad=$(sdf_notes "$lf" \
    | grep -Ec "(^|[^A-Za-z])(FAIL|ERROR)([^A-Za-z]|$)|^Error:|VPI error|[Tt]iming violation" || true)
  if grep -Eq "$pat" "$lf" && [ "$n_sdf_val" = "0" ] && [ "$n_bad" = "0" ]; then
    record "$name" "PASS (intermodpath_warn=$n_intermod, timingcheck_ignored=$n_tchk, neg_hold_as_zero=$n_hold0)"
  else
    record "$name" "FAIL (bad=$n_bad, sdf_val=$n_sdf_val, see $lf)"
    sdf_notes "$lf" \
      | grep -E "(^|[^A-Za-z])(FAIL|ERROR)([^A-Za-z]|$)|^Error:|VPI error|[Tt]iming violation" | sort | uniq -c | head -5
  fi
}

echo "================ 1. RTL LINT + LATCH SCAN + GLS TOP SYNC ================"
verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --top-module cim_soc_top $FULL_RTL > "$LOG/audit_lint.log" 2>&1
grep -Eq "%Error|LATCH|COMBDLY|MULTIDRIVEN|WIDTH|CASEINCOMPLETE" "$LOG/audit_lint.log" \
  && record lint "FAIL (see audit_lint.log)" || record lint PASS

python3 "$DV/check_gls_top_sync.py" > "$LOG/audit_gls_sync.log" 2>&1 \
  && record gls_top_sync PASS || record gls_top_sync "FAIL (see audit_gls_sync.log)"

for r in $CORE_RUN $DMA_RUN $SFU_RUN; do
  n=$(grep -c "dlxtp\|dlxtn\|dlxbn\|dlxbp\|dlrtp\|dlrtn\|dlrbn\|dlrbp\|dlclkp" "$r"/final/nl/*.nl.v || true)
  [ "$n" = "0" ] && record "latch_cells:$(basename $r)" "PASS (0)" || record "latch_cells:$(basename $r)" "FAIL ($n latch/ICG cells)"
done

echo "================ 2. PRE-LAYOUT RTL REGRESSION + ARBITRATION + FORMAL + COCOTB ================"
compile_and_sim() { # name pass_regex iverilog_args...
  local name="$1" pat="$2"; shift 2
  local vvp="$TMP/${name}.vvp"
  if iverilog -g2012 -o "$vvp" "$@" > "$LOG/audit_${name}_build.log" 2>&1; then
    run_sim "$name" "$vvp" "$pat"
  else
    record "$name" "FAIL (compile; see $LOG/audit_${name}_build.log)"
  fi
}
compile_and_sim rtl_cim "PASS"                 $FULL_RTL tb/tb_cim_soc.sv
compile_and_sim rtl_tpu "PASS"                 $FULL_RTL tb/tb_tpu_soc.sv
compile_and_sim rtl_arb "ARB_COLLISION PASSED" $FULL_RTL tb/tb_arb_collision.sv
python3 tools/asm.py programs/test_result_rules.s -o sim/prog_rules.hex > /dev/null
compile_and_sim rtl_rules "RESULT_RULES PASSED" $FULL_RTL tb/tb_result_rules.sv
compile_and_sim rtl_masks "ARB_MASKED PASSED" $FULL_RTL tb/tb_arb_masked_writes.sv
compile_and_sim rtl_cim_v2 "CIM_V2_FEATURES PASSED" $FULL_RTL tb/tb_cim_v2_features.sv
compile_and_sim rtl_range "RANGE_AND_TRAPS PASSED" $FULL_RTL tb/tb_range_and_traps.sv
compile_and_sim rtl_bit_ctrl "TB_BIT_CTRL PASSED" $FULL_RTL tb/tb_cim_bit_ctrl.sv
compile_and_sim rtl_stream "STREAM_BLOCKS PASSED" $PKG rtl/word_fifo.sv rtl/tpu_dma_2d.sv rtl/tpu_sfu.sv tb/tb_stream_blocks.sv
rm -f sim/nn_rtl_out.json "$TMP/nn_rtl_ref.json"
compile_and_sim rtl_nn  "NN BENCH DONE"        $FULL_RTL tb/tb_nn_bench.sv
if [ -f sim/nn_rtl_out.json ]; then
  cp -f sim/nn_rtl_out.json "$TMP/nn_rtl_ref.json"
  python3 tools/eval_nn_vs_gpu.py --check > "$LOG/audit_nn_golden.log" 2>&1 \
    && record rtl_nn_golden PASS || record rtl_nn_golden "FAIL (see audit_nn_golden.log)"
else
  record rtl_nn_golden "FAIL (missing sim/nn_rtl_out.json)"
fi

( cd "$PROJ/dv/formal" && PYTHONPATH="/foss/tools/yosys/share/yosys/python3:${PYTHONPATH:-}" timeout 600 sby -f hazard_unit.sby ) > "$LOG/audit_sby_hazard.log" 2>&1 \
  && grep -q "DONE (PASS" "$LOG/audit_sby_hazard.log" \
  && record formal_sby:hazard_unit PASS || record formal_sby:hazard_unit "FAIL (see audit_sby_hazard.log)"

bash "$PROJ/sw/run_tests.sh" > "$LOG/audit_c_programs.log" 2>&1 && grep -q "^C TESTS PASSED" "$LOG/audit_c_programs.log" \
  && record sw:c_programs PASS || record sw:c_programs "FAIL (see audit_c_programs.log)"
bash "$PROJ/dv/cocotb/run_cocotb.sh" > "$LOG/audit_cocotb_isa.log" 2>&1 \
  && grep -Eq "PASS=[1-9][0-9]* FAIL=0" "$LOG/audit_cocotb_isa.log" \
  && record cocotb:random_isa_vs_iss PASS || record cocotb:random_isa_vs_iss "FAIL (see audit_cocotb_isa.log)"

echo "================ 3. LEC (synth vs final, SAME run) ================"
lec() {  # macro final_run [synth_run]
  local m="$1" r="$2" sr="${3:-$2}" nophys="$TMP/${1}_nophys.nl.v"
  python3 - "$r/final/nl/$m.nl.v" "$nophys" <<'PY'
import re,sys
t=open(sys.argv[1]).read()
t=re.sub(r'\bsky130_fd_sc_hd__(?:fill|decap|tapvpwrvgnd|diode)_\w+\s+[^;]+;','',t)
open(sys.argv[2],'w').write(t)
PY
  timeout 600 kepler-formal -verilog --design1 "$(ls $sr/*-yosys-synthesis/$m.nl.v | head -1)" \
     --design2 "$nophys" --liberty "$LIB_TT" > "$LOG/audit_lec_$m.log" 2>&1
  grep -q "No difference was found" "$LOG/audit_lec_$m.log" && record "lec:$m" PASS || record "lec:$m" "FAIL"
}
lec cim_risc_core "$CORE_RUN"
lec tpu_dma_2d    "$DMA_RUN"
lec tpu_sfu       "$SFU_RUN"

echo "================ 4. RTL vs LAYOUT-SRC equivalence ================"
# 4a. Core split Yosys proof (regfile standalone + rest of core with u_regfile.regs* cut)
#     From Yosys 0.71, slang writes async-reset flops as $aldff, and equiv_make -inames pairs up unrelated
#     auto-generated names. So cut both flop types and match on real signal names only.
cat > "$TMP/rf_equiv.ys" <<EOF
read_verilog -sv $PROJ/rtl/regfile.sv
hierarchy -top regfile
proc; memory_map; opt_clean
rename regfile gold
design -stash gold
read_verilog -sv $PROJ/layout/cim_risc_core/src/cim_risc_core.v
hierarchy -top regfile
proc; memory_map; opt_clean
rename regfile gate
design -stash gate
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
async2sync
equiv_make gold gate eq
hierarchy -top eq
equiv_simple -seq 2
equiv_induct -seq 2
equiv_status -assert
EOF
timeout 600 yosys -s "$TMP/rf_equiv.ys" > "$LOG/audit_yosys_regfile.log" 2>&1
if [ $? -eq 0 ] && grep -q "Equivalence successfully proven!" "$LOG/audit_yosys_regfile.log"; then
  rf_n=$(grep -oE "Found [0-9]+ \\\$equiv cells" "$LOG/audit_yosys_regfile.log" | tail -1 | awk '{print $2}')
  record "equiv_rtl_vs_src:regfile" "PASS (${rf_n:-?} points)"
else
  record "equiv_rtl_vs_src:regfile" "FAIL (see audit_yosys_regfile.log)"
fi

cat > "$TMP/core_cut.ys" <<EOF
plugin -i slang
read_slang $PROJ/$PKG $PROJ/rtl/regfile.sv $PROJ/rtl/alu.sv $PROJ/rtl/hazard_unit.sv $PROJ/rtl/muldiv.sv $PROJ/rtl/cim_risc_core.sv --top cim_risc_core
hierarchy -top cim_risc_core
proc; flatten -noscopeinfo; opt_clean
rename cim_risc_core gold
design -stash gold
read_verilog -sv $PROJ/layout/cim_risc_core/src/cim_risc_core.v
hierarchy -top cim_risc_core
proc; flatten -noscopeinfo; opt_clean
rename cim_risc_core gate
design -stash gate
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
select -set rf w:*u_regfile.regs* %ci:+\$dff,\$adff,\$aldff
delete @rf
setundef -undriven -anyseq
async2sync
equiv_make gold gate eq
hierarchy -top eq
equiv_simple -seq 3
equiv_induct -seq 3
equiv_status
EOF
timeout 1800 yosys -m slang -s "$TMP/core_cut.ys" > "$LOG/audit_yosys_core.log" 2>&1
python3 - "$LOG/audit_yosys_core.log" <<'PY'
import re, sys
txt = open(sys.argv[1]).read()
m = re.search(r"Found (\d+) \$equiv cells in eq:\s*\n\s*Of those (?:cells|\d+ cells) (\d+) are proven and (\d+) are unproven", txt)
if not m:
    print("PARSE_FAIL"); sys.exit(1)
total, proven, unproven = map(int, m.groups())
unp_names = re.findall(r"Unproven \$equiv .*?: \\([^\s]+)_gold", txt)
non_rf = [n for n in unp_names if not re.match(r"(u_regfile\.)?(id_)?rs[12]_data", n)]      # only the read ports of the register file, not id_ex_rs1_data behind them
if non_rf or unproven != len(unp_names):
    print(f"FAIL total={total} proven={proven} unproven={unproven} non_rf={non_rf[:5]}")
    sys.exit(1)
print(f"PASS ({proven}/{total} proven; {unproven} cut-point regfile rs1/rs2 outputs covered by regfile proof)")
PY
CORE_EQ_OUT=$?
if [ "$CORE_EQ_OUT" -eq 0 ]; then
  CORE_EQ_MSG=$(python3 -c '
import re, sys
txt = open(sys.argv[1]).read()
m = re.search(r"Found (\d+) \$equiv cells in eq:\s*\n\s*Of those (?:cells|\d+ cells) (\d+) are proven and (\d+) are unproven", txt)
print(f"PASS ({m.group(2)}/{m.group(1)} + regfile cut)")
' "$LOG/audit_yosys_core.log")
  record "equiv_rtl_vs_src:cim_risc_core" "$CORE_EQ_MSG"
else
  record "equiv_rtl_vs_src:cim_risc_core" "FAIL (see audit_yosys_core.log)"
fi

# 4b. eqy for DMA and SFU
eqy_one() {  # tag top gold_files gate_file
  local tag="$1" top="$2" gold="$3" gate="$4"
  cat > "$TMP/eq_$tag.eqy" <<EOF
[gold]
plugin -i slang
read_slang $gold --top $top
prep -top $top -flatten
memory_map
opt_clean

[gate]
read_verilog -sv $gate
prep -top $top -flatten
memory_map
opt_clean

[strategy sat]
use sat
depth 8

[strategy sby]
use sby
depth 8
engine smtbmc yices
EOF
  ( cd "$TMP" && timeout 1200 eqy -f -d "eqy_$tag" "eq_$tag.eqy" ) > "$LOG/audit_eqy_$tag.log" 2>&1
  local np=$(grep -c "Proved equivalence of partition" "$LOG/audit_eqy_$tag.log" || true)
  if grep -q "Successfully proved designs equivalent" "$LOG/audit_eqy_$tag.log"; then
    record "eqy_rtl_vs_src:$tag" "PASS ($np partitions)"
  else
    local un=$(grep -o "Could not prove equivalence of partition '[^']*'" "$LOG/audit_eqy_$tag.log" | sort -u | tr '\n' ' ')
    record "eqy_rtl_vs_src:$tag" "UNPROVEN ($np proved; open: ${un:-timeout})"
  fi
}
eqy_one tpu_dma_2d tpu_dma_2d "$PROJ/$PKG $PROJ/rtl/word_fifo.sv $PROJ/rtl/tpu_dma_2d.sv" "$PROJ/layout/tpu_dma_2d/src/tpu_dma_2d.v"
eqy_one tpu_sfu    tpu_sfu    "$PROJ/$PKG $PROJ/rtl/word_fifo.sv $PROJ/rtl/tpu_sfu.sv"    "$PROJ/layout/tpu_sfu/src/tpu_sfu.v"

echo "================ 5. ZERO-DELAY GLS (final netlists) ================"
GLS_F="-DFUNCTIONAL -DUNIT_DELAY=#1"
compile_and_sim gls0_cim "GLS_CIM_SOC PASSED" $GLS_F $SKY_PRIM $SKY_CELLS $BEHAV $NL_FINAL $DV/cim_soc_top_gls.sv $DV/tb_cim_soc_gls.sv
compile_and_sim gls0_tpu "GLS_TPU_SOC PASSED" $GLS_F $SKY_PRIM $SKY_CELLS $BEHAV $NL_FINAL $DV/cim_soc_top_gls.sv $DV/tb_tpu_soc_gls.sv
rm -f sim/nn_rtl_out.json
compile_and_sim gls0_nn  "NN BENCH DONE"      $GLS_F $SKY_PRIM $SKY_CELLS $BEHAV $NL_FINAL $DV/cim_soc_top_gls.sv tb/tb_nn_bench.sv
if [ -f "$TMP/nn_rtl_ref.json" ] && [ -f sim/nn_rtl_out.json ]; then
  python3 - "$TMP/nn_rtl_ref.json" "sim/nn_rtl_out.json" <<'PY' > "$LOG/audit_gls0_nn_cmp.log" 2>&1
import json, sys
ref = json.load(open(sys.argv[1]))
gls = json.load(open(sys.argv[2]))
for k in ("total_cycles", "cycles", "exact_logits", "banks_logits", "rtl_softmax_s0"):
    assert ref[k] == gls[k], f"Mismatch in {k}: RTL={ref[k]} != GLS={gls[k]}"
print(f"MATCH total_cycles={gls['total_cycles']}")
PY
  [ $? -eq 0 ] && record gls0_nn_bit_exact PASS || record gls0_nn_bit_exact "FAIL (see audit_gls0_nn_cmp.log)"
else
  record gls0_nn_bit_exact "FAIL (missing RTL or GLS nn_rtl_out.json)"
fi

echo "================ 6. SDF-ANNOTATED DELAY GLS (OpenSTA is timing signoff) ================"
sdf_worker() {  # corner tb clk_ns pass_regex
  local c="$1" tb="$2" clk="$3" pat="$4" tag="sdf_${2}_${1}_${3}ns"
  local SC="$PROJ/$CORE_RUN/final/sdf/$c/cim_risc_core__$c.sdf"
  local SD="$PROJ/$DMA_RUN/final/sdf/$c/tpu_dma_2d__$c.sdf"
  local SS="$PROJ/$SFU_RUN/final/sdf/$c/tpu_sfu__$c.sdf"
  local tflag="-Tmax"
  case "$c" in
    min_*) tflag="-Tmin" ;;
    *)     tflag="-Tmax" ;;
  esac
  if ! iverilog -g2012 -gspecify -ginterconnect "$tflag" -DSDF_TIMING \
    "-DSDF_CORE=\"$SC\"" "-DSDF_DMA=\"$SD\"" "-DSDF_SFU=\"$SS\"" \
    -o "$TMP/$tag.vvp" $SKY_PRIM $SKY_CELLS $BEHAV $NL_FINAL \
    $DV/cim_soc_top_gls.sv $DV/tb_${tb}_soc_gls.sv > "$LOG/audit_${tag}_build.log" 2>&1; then
    printf '%s\t%s\n' "$tag" "FAIL (compile)" > "$TMP/sdf_res_${tag}.txt"
    return
  fi
  local lf="$LOG/audit_${tag}.log"
  # newer Icarus versions need up to an hour just to load the SDF files
  timeout "${SDF_TIMEOUT:-10800}" vvp -n "$TMP/$tag.vvp" "+CLK_PERIOD=$clk" > "$lf.out" 2> "$lf.err"
  cat "$lf.out" "$lf.err" > "$lf"
  rm -f "$lf.out" "$lf.err"
  local n_sdf_val n_intermod n_tchk n_hold0 n_bad
  n_sdf_val=$(grep -c "Chosen value not defined" "$lf" || true)
  n_intermod=$(grep -c "Could not find intermodpath" "$lf" || true)
  n_tchk=$(grep -c "TIMINGCHECK not supported" "$lf" || true)
  n_hold0=$(grep -c "negative HOLD must be zero" "$lf" || true)
  n_bad=$(sdf_notes "$lf" \
    | grep -Ec "(^|[^A-Za-z])(FAIL|ERROR)([^A-Za-z]|$)|^Error:|VPI error|[Tt]iming violation" || true)
  if grep -Eq "$pat" "$lf" && [ "$n_sdf_val" = "0" ] && [ "$n_bad" = "0" ]; then
    printf '%s\t%s\n' "$tag" "PASS (intermodpath_warn=$n_intermod, timingcheck_ignored=$n_tchk, neg_hold_as_zero=$n_hold0)" > "$TMP/sdf_res_${tag}.txt"
  else
    printf '%s\t%s\n' "$tag" "FAIL (bad=$n_bad, sdf_val=$n_sdf_val, see $lf)" > "$TMP/sdf_res_${tag}.txt"
  fi
}
CORNERS="${SDF_CORNERS-nom_tt_025C_1v80:28.0 max_ss_100C_1v60:28.0 min_ff_n40C_1v95:28.0}"
TBS="${SDF_TBS-cim tpu}"
SDF_JOBS="${SDF_JOBS:-6}"
if [ -n "$TBS" ] && [ -n "$CORNERS" ]; then
  echo "  Launching up to $SDF_JOBS parallel SDF workers..."
  SDF_TAGS=()
  for tb in $TBS; do
    P="GLS_$(echo $tb | tr a-z A-Z)_SOC PASSED"
    for cc in $CORNERS; do
      c="${cc%%:*}"; clk="${cc##*:}"; tag="sdf_${tb}_${c}_${clk}ns"
      SDF_TAGS+=("$tag")
      while [ "$(jobs -rp | wc -l)" -ge "$SDF_JOBS" ]; do sleep 1; done
      sdf_worker "$c" "$tb" "$clk" "$P" &
    done
  done
  wait
  for tag in "${SDF_TAGS[@]}"; do
    IFS=$'\t' read -r k v < "$TMP/sdf_res_${tag}.txt"
    record "$k" "$v"
  done
else
  echo "  SDF stage skipped (SDF_TBS/SDF_CORNERS empty)"
fi

echo "================ 7. STA @ 28 ns (all 9 corners) ================"
CORE_RUN="$CORE_RUN" DMA_RUN="$DMA_RUN" SFU_RUN="$SFU_RUN" bash "$DV/run_sta_28ns.sh" 28.0 | tee "$LOG/audit_sta28.log"

echo "================ 8. SIGNOFF PHYSICAL + TIMING/DRV GATE ================"
python3 - "$PROJ" "$LOG/sta_28.0ns" "$TMP/signoff_res.tsv" \
  "cim_risc_core:$CORE_RUN" "tpu_dma_2d:$DMA_RUN" "tpu_sfu:$SFU_RUN" <<'PY' | tee "$LOG/audit_signoff.log"
import glob, json, os, re, sys

proj, sta_dir, out_tsv = sys.argv[1], sys.argv[2], sys.argv[3]
pairs = [arg.split(":", 1) for arg in sys.argv[4:]]

phys_keys = [
    "magic__drc_error__count", "klayout__drc_error__count", "design__lvs_error__count",
    "design__xor_difference__count", "antenna__violating__nets", "route__drc_errors",
    "design__disconnected_pin__count",
]
info_keys = [
    "timing__setup__ws", "timing__setup_vio__count", "timing__hold__ws", "timing__hold_vio__count",
    "design__max_slew_violation__count", "design__max_cap_violation__count",
    "design__max_fanout_violation__count",
]

# Parse 9-corner OpenSTA summary.txt
sta_rows = {}
with open(os.path.join(sta_dir, "summary.txt")) as f:
    for line in f:
        parts = line.split()
        if len(parts) == 9 and parts[0] != "macro":
            sta_rows.setdefault(parts[0], []).append({
                "corner": parts[1],
                "setup_wns": float(parts[2]), "setup_vios": int(parts[4]),
                "hold_wns": float(parts[5]), "hold_vios": int(parts[6]),
                "slew_vios": int(parts[7]), "cap_vios": int(parts[8]),
            })

rows_out = []
for macro, run_rel in pairs:
    m = json.load(open(os.path.join(proj, run_rel, "final/metrics.json")))
    print(f"== {macro} ({run_rel})")
    phys_fails = []
    for k in phys_keys:
        v = m.get(k, "n/a")
        bad = (not isinstance(v, (int, float))) or (v != 0)
        if bad:
            phys_fails.append(f"{k}={v}")
        print(f"   {'FAIL' if bad else 'ok  '} {k:40s} {v}")
    for k in info_keys:
        v = m.get(k, "n/a")
        flag = "info"
        if k in ("timing__setup_vio__count", "timing__hold_vio__count", "design__max_cap_violation__count") and isinstance(v, (int, float)) and v > 0:
            flag = "FAIL"
        elif k.endswith("__ws") and isinstance(v, (int, float)) and v < 0:
            flag = "FAIL"
        print(f"   {flag:4s} {k:40s} {v}")

    # Physical signoff verdict
    if not phys_fails:
        rows_out.append((f"signoff_phys:{macro}", "PASS (0 DRC/LVS/XOR/ant/disconn)"))
    else:
        rows_out.append((f"signoff_phys:{macro}", f"FAIL ({', '.join(phys_fails)})"))

    # Timing + Liberty-limit (1.50 ns) slew + max_cap signoff gate across all 9 corners
    corners = sta_rows.get(macro, [])
    slew_rpts = sorted(glob.glob(os.path.join(sta_dir, f"{macro}_*_slew.rpt")))
    worst_slew = 0.0
    over_1p5 = 0
    parse_errs = 0
    for rpt in slew_rpts:
        for line in open(rpt):
            if "VIOLATED" in line:
                toks = line.split()
                # format: Pin  Limit  Slew  Slack  (VIOLATED)
                try:
                    val = float(toks[2])
                    if val > worst_slew:
                        worst_slew = val
                    if val > 1.50:
                        over_1p5 += 1
                except (IndexError, ValueError):
                    parse_errs += 1

    t_fails = []
    if len(corners) != 9:
        t_fails.append(f"corners={len(corners)}!=9")
    if len(slew_rpts) != 9:
        t_fails.append(f"slew_rpts={len(slew_rpts)}!=9")
    if parse_errs > 0:
        t_fails.append(f"slew_parse_errs={parse_errs}")
    for mk in ("timing__setup_vio__count", "timing__hold_vio__count", "design__max_cap_violation__count"):
        mv = m.get(mk, 1)
        if not isinstance(mv, (int, float)) or mv != 0:
            t_fails.append(f"metrics:{mk}={mv}")
    bad_setup = [c["corner"] for c in corners if c["setup_wns"] < 0 or c["setup_vios"] > 0]
    bad_hold  = [c["corner"] for c in corners if c["hold_wns"] < 0 or c["hold_vios"] > 0]
    bad_cap   = [f"{c['corner']}:{c['cap_vios']}" for c in corners if c["cap_vios"] > 0]
    if bad_setup:
        t_fails.append(f"setup={bad_setup}")
    if bad_hold:
        t_fails.append(f"hold={bad_hold}")
    if bad_cap:
        t_fails.append(f"cap={bad_cap}")
    if over_1p5 > 0:
        t_fails.append(f"slew>1.50ns:{over_1p5}(worst={worst_slew:.3f}ns)")

    print(f"   {'FAIL' if over_1p5 else 'ok  '} {'liberty_slew_gt_1p50ns__count':40s} {over_1p5} (worst={worst_slew:.3f} ns)")
    if not t_fails:
        min_setup = min(c["setup_wns"] for c in corners)
        min_hold  = min(c["hold_wns"] for c in corners)
        rows_out.append((f"signoff_timing_drv:{macro}", f"PASS (9/9, setup>={min_setup:.3f}ns, hold>={min_hold:.3f}ns, slew={worst_slew:.3f}ns<=1.50ns, 0 cap)"))
    else:
        rows_out.append((f"signoff_timing_drv:{macro}", f"FAIL ({'; '.join(t_fails)})"))

with open(out_tsv, "w") as f:
    for k, v in rows_out:
        f.write(f"{k}\t{v}\n")
PY
while IFS=$'\t' read -r k v; do
  [ -n "$k" ] && record "$k" "$v"
done < "$TMP/signoff_res.tsv"

echo
echo "======================= AUDIT SUMMARY ======================="
for k in $(printf '%s\n' "${!RES[@]}" | sort); do
  printf '%-48s %s\n' "$k" "${RES[$k]}"
done | tee "$LOG/audit_summary.log"
rm -rf "$TMP"
TOTAL_CNT=$(wc -l < "$LOG/audit_summary.log")
FAIL_CNT=$(grep -Ec "^[^[:space:]]+[[:space:]]+(FAIL|UNPROVEN)" "$LOG/audit_summary.log" || true)
EXPECTED_MIN="${EXPECTED_MIN_CHECKS:-35}"
if [ -z "$TBS" ] || [ -z "$CORNERS" ]; then
  EXPECTED_MIN=29
fi
if [ "$FAIL_CNT" -gt 0 ] || [ "$TOTAL_CNT" -lt "$EXPECTED_MIN" ]; then
  echo "AUDIT FAILED (fails=$FAIL_CNT, recorded=$TOTAL_CNT < expected=$EXPECTED_MIN)"
  exit 1
fi
