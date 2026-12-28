#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:$PATH"
export LD_LIBRARY_PATH="/foss/tools/klayout:/foss/tools/ngspice/lib:/foss/tools/iverilog/lib:/foss/tools/openems/lib:/foss/tools/kactus2:/foss/tools/gtkwave/lib/x86_64-linux-gnu:/foss/tools/kepler-formal/lib:/foss/tools/libman/lib:${LD_LIBRARY_PATH:-}"
unset PDK STD_CELL_LIBRARY
export PDK_ROOT="/foss/pdks"

PROJ_DIR="/foss/designs/Digital/cim_risc_tpu"
LAYOUT_DIR="$PROJ_DIR/layout/tpu_sfu"

cd "$PROJ_DIR"
mkdir -p "$LAYOUT_DIR/src"

sv2v -DSYNTHESIS rtl/cim_isa_pkg.sv rtl/word_fifo.sv rtl/tpu_sfu.sv > "$LAYOUT_DIR/src/tpu_sfu.v"

iverilog -g2012 -Wall -o /tmp/tpu_sfu_sv2v.vvp \
  rtl/cim_isa_pkg.sv \
  rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v \
  rtl/sky130_sram_2kbyte_1rw1r_32x512_8.v \
  rtl/sram_bank_arb_1rw1r.sv \
  rtl/hw_result_path.sv \
  rtl/word_fifo.sv \
  rtl/cim_icg_cell.sv \
  rtl/cim_col_slice.sv \
  rtl/cim_analog_16x16_wrap.sv \
  ../../Analog/cim_array/bank/macro/verilog/cim_bank_16x4.v \
  ../../Analog/cim_array/macro/verilog/cim_col_adc.v \
  rtl/sar_adc10_col_bank.sv \
  rtl/cim_sram_array.sv \
  ../../Analog/cim_bit_macro/verilog/cim_bit_macro.v \
  rtl/cim_bit_ctrl.sv \
  rtl/regfile.sv \
  rtl/alu.sv \
  rtl/hazard_unit.sv \
  rtl/muldiv.sv \
  rtl/cim_risc_core.sv \
  rtl/tpu_dma_2d.sv \
  "$LAYOUT_DIR/src/tpu_sfu.v" \
  rtl/cpu_timer.sv \
  rtl/cim_soc_top.sv \
  tb/tb_tpu_soc.sv

SIM_OUT="$(vvp /tmp/tpu_sfu_sv2v.vvp)"
echo "$SIM_OUT"
rm -f /tmp/tpu_sfu_sv2v.vvp
echo "$SIM_OUT" | grep -q "ALL TPU TESTS PASSED!"
echo "SFU SV2V EQUIVALENCE VERIFIED"

RUN_TAG="${RUN_TAG:-sky130_sfu_v10_openram}"
cd "$LAYOUT_DIR"
librelane \
  --manual-pdk \
  --pdk-root /foss/pdks \
  -p sky130A \
  -s sky130_fd_sc_hd \
  --run-tag "$RUN_TAG" \
  --overwrite \
  --condensed \
  --hide-progress-bar \
  config.yaml
