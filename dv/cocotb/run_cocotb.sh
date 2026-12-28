#!/usr/bin/env bash
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"
export LD_LIBRARY_PATH="/foss/tools/iverilog/lib:${LD_LIBRARY_PATH:-}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
COCOTB_DIR="$PROJ/dv/cocotb"
BUILD="$COCOTB_DIR/sim_build"
mkdir -p "$BUILD"
export PYTHONPATH="$COCOTB_DIR:${PYTHONPATH:-}"

cd "$COCOTB_DIR"
python3 - <<'PY'
import os
from pathlib import Path
from cocotb_tools.runner import get_runner

proj = Path("/foss/designs/Digital/cim_risc_tpu")
sources = [
    proj / "rtl" / "cim_isa_pkg.sv",
    proj / "rtl" / "sky130_sram_1kbyte_1rw1r_32x256_8.v",
    proj / "rtl" / "sky130_sram_2kbyte_1rw1r_32x512_8.v",
    proj / "rtl" / "sram_bank_arb_1rw1r.sv",
    proj / "rtl" / "hw_result_path.sv",
    proj / "rtl" / "word_fifo.sv",
    proj / "rtl" / "regfile.sv",
    proj / "rtl" / "alu.sv",
    proj / "rtl" / "hazard_unit.sv",
    proj / "rtl" / "muldiv.sv",
    proj / "rtl" / "cpu_timer.sv",
    proj / "rtl" / "tpu_dma_2d.sv",
    proj / "rtl" / "tpu_sfu.sv",
    proj / "rtl" / "sar_adc10_col_bank.sv",
    proj / "rtl" / "cim_icg_cell.sv",
    proj / "rtl" / "cim_col_slice.sv",
    proj / "rtl" / "cim_sram_array.sv",
    proj.parents[1] / "Analog" / "cim_bit_macro" / "verilog" / "cim_bit_macro.v",
    proj / "rtl" / "cim_bit_ctrl.sv",
    proj / "rtl" / "cim_risc_core.sv",
    proj / "rtl" / "cim_soc_top.sv",
]
runner = get_runner("icarus")
runner.build(
    sources=sources,
    hdl_toplevel="cim_soc_top",
    build_dir=proj / "dv" / "cocotb" / "sim_build",
    always=True,
)
runner.test(
    hdl_toplevel="cim_soc_top",
    test_module="test_random_isa",
    build_dir=proj / "dv" / "cocotb" / "sim_build",
)
PY
