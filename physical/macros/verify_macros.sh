#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:$PATH"
export LD_LIBRARY_PATH="/foss/tools/klayout:/foss/tools/ngspice/lib:/foss/tools/iverilog/lib:/foss/tools/openems/lib:/foss/tools/kactus2:/foss/tools/gtkwave/lib/x86_64-linux-gnu:/foss/tools/kepler-formal/lib:/foss/tools/libman/lib:${LD_LIBRARY_PATH:-}"

sed -i 's/\r$//' /foss/designs/Digital/cim_risc_tpu/layout/tpu_dma_2d/*.sh /foss/designs/Digital/cim_risc_tpu/layout/tpu_dma_2d/*.yaml /foss/designs/Digital/cim_risc_tpu/layout/tpu_dma_2d/*.cfg
sed -i 's/\r$//' /foss/designs/Digital/cim_risc_tpu/layout/tpu_sfu/*.sh /foss/designs/Digital/cim_risc_tpu/layout/tpu_sfu/*.yaml /foss/designs/Digital/cim_risc_tpu/layout/tpu_sfu/*.cfg
chmod +x /foss/designs/Digital/cim_risc_tpu/layout/tpu_dma_2d/*.sh /foss/designs/Digital/cim_risc_tpu/layout/tpu_sfu/*.sh

cd /foss/designs/Digital/cim_risc_tpu
RTL="rtl/cim_isa_pkg.sv rtl/sky130_sram_1kbyte_1rw1r_32x256_8.v rtl/sky130_sram_2kbyte_1rw1r_32x512_8.v rtl/sram_bank_arb_1rw1r.sv rtl/hw_result_path.sv rtl/word_fifo.sv rtl/cim_icg_cell.sv rtl/cim_col_slice.sv rtl/sar_adc10_col_bank.sv rtl/cim_sram_array.sv ../../Analog/cim_bit_macro/verilog/cim_bit_macro.v rtl/cim_bit_ctrl.sv rtl/regfile.sv rtl/alu.sv rtl/hazard_unit.sv rtl/muldiv.sv rtl/cpu_timer.sv rtl/cim_risc_core.sv rtl/tpu_dma_2d.sv rtl/tpu_sfu.sv rtl/cim_soc_top.sv"

iverilog -g2012 -Wall -o /tmp/tb1.vvp $RTL tb/tb_cim_soc.sv
iverilog -g2012 -Wall -o /tmp/tb2.vvp $RTL tb/tb_tpu_soc.sv
iverilog -g2012 -Wall -o /tmp/tb3.vvp $RTL tb/tb_nn_bench.sv

vvp /tmp/tb1.vvp | tail -n 8
vvp /tmp/tb2.vvp | tail -n 10
vvp /tmp/tb3.vvp | tail -n 8
rm -f /tmp/tb1.vvp /tmp/tb2.vvp /tmp/tb3.vvp

echo "=== EVAL NN VS GPU ==="
python3 tools/eval_nn_vs_gpu.py | tail -n 12

echo "=== YOSYS SYNTH ESTIMATES ==="
sv2v rtl/cim_isa_pkg.sv rtl/word_fifo.sv rtl/tpu_dma_2d.sv > /tmp/dma_est.v
sv2v rtl/cim_isa_pkg.sv rtl/word_fifo.sv rtl/tpu_sfu.sv > /tmp/sfu_est.v
yosys -q -p "read_verilog /tmp/dma_est.v; synth -top tpu_dma_2d; stat" | tail -n 18
yosys -q -p "read_verilog /tmp/sfu_est.v; synth -top tpu_sfu; stat" | tail -n 18
rm -f /tmp/dma_est.v /tmp/sfu_est.v
