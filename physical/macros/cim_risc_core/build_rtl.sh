#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:$PATH"
export LD_LIBRARY_PATH="/foss/tools/klayout:/foss/tools/ngspice/lib:/foss/tools/iverilog/lib:/foss/tools/openems/lib:/foss/tools/kactus2:/foss/tools/gtkwave/lib/x86_64-linux-gnu:/foss/tools/kepler-formal/lib:/foss/tools/libman/lib:${LD_LIBRARY_PATH:-}"

PROJ_DIR="/foss/designs/Digital/cim_risc_tpu"
LAYOUT_DIR="$PROJ_DIR/layout/cim_risc_core"

cd "$PROJ_DIR"
mkdir -p "$LAYOUT_DIR/src"

sv2v \
  rtl/cim_isa_pkg.sv \
  rtl/regfile.sv \
  rtl/alu.sv \
  rtl/hazard_unit.sv \
  rtl/muldiv.sv \
  rtl/cim_risc_core.sv \
  > "$LAYOUT_DIR/src/cim_risc_core.v"

iverilog -g2012 -Wall -o /tmp/cim_soc_sv2v.vvp \
  rtl/cim_isa_pkg.sv \
  rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v \
  rtl/sky130_sram_2kbyte_1rw1r_32x512_8.v \
  rtl/sram_bank_arb_1rw1r.sv \
  rtl/hw_result_path.sv \
  rtl/word_fifo.sv \
  rtl/cim_icg_cell.sv \
  rtl/cim_col_slice.sv \
  rtl/sar_adc10_col_bank.sv \
  rtl/cim_sram_array.sv \
  ../../Analog/cim_bit_macro/verilog/cim_bit_macro.v \
  rtl/cim_bit_ctrl.sv \
  rtl/tpu_dma_2d.sv \
  rtl/tpu_sfu.sv \
  "$LAYOUT_DIR/src/cim_risc_core.v" \
  rtl/cpu_timer.sv \
  rtl/cim_soc_top.sv \
  tb/tb_cim_soc.sv

SIM_OUT="$(vvp /tmp/cim_soc_sv2v.vvp)"
echo "$SIM_OUT"
rm -f /tmp/cim_soc_sv2v.vvp

echo "$SIM_OUT" | grep -q "ALL TESTS PASSED! Cycles=2256, Instret=1982, CIM-Overlap=10 cycles"
echo "SV2V EQUIVALENCE VERIFIED"
