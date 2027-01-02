#!/bin/bash
# Heaviest load the chip can keep up (exact array, DMA and vector unit together) on the gates of the chip top and of the three blocks.
# Records every net of the four netlists. $1 = netlist of the chip top, $2 = name of the result
export PATH=/foss/tools/iverilog/bin:/foss/tools/bin:$PATH LD_LIBRARY_PATH=/foss/tools/iverilog/lib
set -e; NL=$1; T=$2; W=/fp/work_$T; mkdir -p $W; cd $W; V=/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/verilog; L=/foss/designs/Digital/cim_risc_tpu/layout; R=/nv/rtl
sed -e 's/\$dumpvars(1, u_dut);/$dumpvars(1, u_dut, u_dut.u_core, u_dut.u_dma, u_dut.u_sfu);/' /nv/physical/full_chip/pnr/04_tb_power_gls_v2.sv > tb.sv; grep -q u_dut.u_sfu, tb.sv || grep -q "u_dut.u_sfu);" tb.sv
sed -i -e "s/LEAD      = 8/LEAD      = 4/" -e "s/32.h0001_00FA/32'h0004_00B4/" tb.sv; grep -c "LEAD      = 4\|0004_00B4" tb.sv
echo "start $SECONDS"; iverilog -g2012 -DFUNCTIONAL "-DUNIT_DELAY=#(0.1)" "-DVCD_FILE=\"/tmp/$T.vcd\"" -s tb_power_gls_v2 -o /tmp/$T.vvp $V/primitives.v $V/sky130_fd_sc_hd.v \
  $L/cim_risc_core/runs/sky130_core_v12_strict_decode/final/nl/cim_risc_core.nl.v $L/tpu_dma_2d/runs/sky130_dma_v5_stream/final/nl/tpu_dma_2d.nl.v $L/tpu_sfu/runs/sky130_sfu_v12_ln_range/final/nl/tpu_sfu.nl.v \
  $R/sky130_sram_1kbyte_1rw1r_32x256_8.v $R/sky130_sram_2kbyte_1rw1r_32x512_8.v $(find /nv/analog/macro/cim_bit_macro/verilog -name '*.v') $NL /fp/scripts/phys_stubs.v tb.sv
echo "compiled $SECONDS"; vvp -n /tmp/$T.vvp; ls -la /tmp/$T.vcd; echo "SIM_DONE $SECONDS"
