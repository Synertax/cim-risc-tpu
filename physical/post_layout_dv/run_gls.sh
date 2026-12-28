#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin"
export LD_LIBRARY_PATH="/foss/tools/iverilog/lib:${LD_LIBRARY_PATH:-}"

PROJ_DIR="/foss/designs/Digital/cim_risc_tpu"
DV_DIR="$PROJ_DIR/layout/post_layout_dv"
LOG_DIR="$DV_DIR/logs"
mkdir -p "$LOG_DIR"

SKY_PRIM="/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/verilog/primitives.v"
SKY_CELLS="/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v"

CORE_RUN="${CORE_RUN:-layout/cim_risc_core/runs/sky130_core_v10_muldiv_irq}"
DMA_RUN="${DMA_RUN:-layout/tpu_dma_2d/runs/sky130_dma_v4_openram}"
SFU_RUN="${SFU_RUN:-layout/tpu_sfu/runs/sky130_sfu_v10_openram}"

CORE_NL="$PROJ_DIR/$CORE_RUN/final/nl/cim_risc_core.nl.v"
DMA_NL="$PROJ_DIR/$DMA_RUN/final/nl/tpu_dma_2d.nl.v"
SFU_NL="$PROJ_DIR/$SFU_RUN/final/nl/tpu_sfu.nl.v"

BEHAV_RTL="rtl/cim_isa_pkg.sv rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v rtl/sky130_sram_2kbyte_1rw1r_32x512_8.v rtl/sram_bank_arb_1rw1r.sv rtl/hw_result_path.sv rtl/word_fifo.sv rtl/cim_icg_cell.sv rtl/cim_col_slice.sv rtl/cim_analog_16x16_wrap.sv ../../Analog/cim_array/bank/macro/verilog/cim_bank_16x4.v ../../Analog/cim_array/macro/verilog/cim_col_adc.v rtl/sar_adc10_col_bank.sv rtl/cim_sram_array.sv ../../Analog/cim_bit_macro/verilog/cim_bit_macro.v rtl/cim_bit_ctrl.sv"
MACROS_NL="$CORE_NL $DMA_NL $SFU_NL"
FULL_RTL="$BEHAV_RTL rtl/regfile.sv rtl/alu.sv rtl/hazard_unit.sv rtl/muldiv.sv rtl/cpu_timer.sv rtl/cim_risc_core.sv rtl/tpu_dma_2d.sv rtl/tpu_sfu.sv rtl/cim_soc_top.sv"

cd "$PROJ_DIR"

# Verify cim_soc_top_gls.sv is strictly in sync with rtl/cim_soc_top.sv
python3 "$DV_DIR/check_gls_top_sync.py"

echo "====================================================================="
echo "SUITE A: FULL-SOC ZERO-DELAY FUNCTIONAL GLS (ALL 3 MACROS)"
echo "====================================================================="

iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY="#1" -o /tmp/gls_cim.vvp \
  $SKY_PRIM $SKY_CELLS $BEHAV_RTL $MACROS_NL "$DV_DIR/cim_soc_top_gls.sv" "$DV_DIR/tb_cim_soc_gls.sv"
vvp -n /tmp/gls_cim.vvp 2>&1 | tee "$LOG_DIR/gls_func_cim.log"
grep -q "GLS_CIM_SOC PASSED" "$LOG_DIR/gls_func_cim.log"

iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY="#1" -o /tmp/gls_tpu.vvp \
  $SKY_PRIM $SKY_CELLS $BEHAV_RTL $MACROS_NL "$DV_DIR/cim_soc_top_gls.sv" "$DV_DIR/tb_tpu_soc_gls.sv"
vvp -n /tmp/gls_tpu.vvp 2>&1 | tee "$LOG_DIR/gls_func_tpu.log"
grep -q "GLS_TPU_SOC PASSED" "$LOG_DIR/gls_func_tpu.log"

# Run RTL reference first to capture golden logits, L1/L2 cycles, AND total_cycles
iverilog -g2012 -o /tmp/rtl_nn.vvp $FULL_RTL tb/tb_nn_bench.sv
vvp -n /tmp/rtl_nn.vvp > /dev/null
cp -f sim/nn_rtl_out.json /tmp/nn_rtl_ref.json

iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY="#1" -o /tmp/gls_nn.vvp \
  $SKY_PRIM $SKY_CELLS $BEHAV_RTL $MACROS_NL "$DV_DIR/cim_soc_top_gls.sv" tb/tb_nn_bench.sv
vvp -n /tmp/gls_nn.vvp 2>&1 | tee "$LOG_DIR/gls_func_nn.log"

python3 - <<'PY'
import json
ref = json.load(open("/tmp/nn_rtl_ref.json"))
gls = json.load(open("sim/nn_rtl_out.json"))
for key in ("total_cycles", "wfs_sar_starts", "cycles", "exact_logits", "sar5_wfs_logits", "sar6_logits", "sar10_logits", "rtl_softmax_s0"):
    assert ref[key] == gls[key], f"Mismatch in {key}: RTL={ref[key]} != GLS={gls[key]}"
print(f"GLS_NN_BIT_EXACT_MATCH_RTL: total_cycles={gls['total_cycles']}, logits & L1+L2 cycles identical!")
PY

python3 tools/eval_nn_vs_gpu.py --check | tee "$LOG_DIR/gls_func_nn_acc.log"
rm -f /tmp/gls_cim.vvp /tmp/gls_tpu.vvp /tmp/gls_nn.vvp /tmp/rtl_nn.vvp /tmp/nn_rtl_ref.json

iverilog -g2012 -DFUNCTIONAL '-DUNIT_DELAY=#(0.1)' -o /tmp/gls_v2_features.vvp \
  $SKY_PRIM $SKY_CELLS $BEHAV_RTL $MACROS_NL "$DV_DIR/cim_soc_top_gls.sv" tb/tb_cim_v2_features.sv
vvp -n /tmp/gls_v2_features.vvp 2>&1 | tee "$LOG_DIR/gls_func_v2_features.log"
rm -f /tmp/gls_v2_features.vvp
grep -q "CIM_V2_FEATURES PASSED! errors=0" "$LOG_DIR/gls_func_v2_features.log"

echo "ALL SUITE A ZERO-DELAY GLS CHECKS PASSED!"

if [ "${RUN_SDF:-0}" = "1" ]; then
  echo "====================================================================="
  echo "SUITE B: SDF-ANNOTATED TIMING GLS (-gspecify -ginterconnect, NO -DFUNCTIONAL)"
  echo "====================================================================="
  SDF_CORNER="${SDF_CORNER:-max_ss_100C_1v60}"
  CLK_NS="${CLK_NS:-28.0}"
  SC="$PROJ_DIR/$CORE_RUN/final/sdf/$SDF_CORNER/cim_risc_core__${SDF_CORNER}.sdf"
  SD="$PROJ_DIR/$DMA_RUN/final/sdf/$SDF_CORNER/tpu_dma_2d__${SDF_CORNER}.sdf"
  SS="$PROJ_DIR/$SFU_RUN/final/sdf/$SDF_CORNER/tpu_sfu__${SDF_CORNER}.sdf"

  for tb in cim tpu; do
    PAT="GLS_$(echo "$tb" | tr a-z A-Z)_SOC PASSED"
    TFLAG="-Tmax"
    case "$SDF_CORNER" in
      min_*) TFLAG="-Tmin" ;;
    esac
    iverilog -g2012 -gspecify -ginterconnect "$TFLAG" -DSDF_TIMING \
      "-DSDF_CORE=\"$SC\"" "-DSDF_DMA=\"$SD\"" "-DSDF_SFU=\"$SS\"" \
      -o "/tmp/gls_sdf_${tb}.vvp" \
      $SKY_PRIM $SKY_CELLS $BEHAV_RTL $MACROS_NL "$DV_DIR/cim_soc_top_gls.sv" "$DV_DIR/tb_${tb}_soc_gls.sv"
    vvp -n "/tmp/gls_sdf_${tb}.vvp" "+CLK_PERIOD=$CLK_NS" 2>&1 | tee "$LOG_DIR/gls_sdf_${tb}_${SDF_CORNER}.log"
    grep -q "$PAT" "$LOG_DIR/gls_sdf_${tb}_${SDF_CORNER}.log"
    ! grep -q "Chosen value not defined" "$LOG_DIR/gls_sdf_${tb}_${SDF_CORNER}.log"
    rm -f "/tmp/gls_sdf_${tb}.vvp"
  done
  echo "ALL SUITE B SDF-ANNOTATED GLS CHECKS PASSED!"
fi
