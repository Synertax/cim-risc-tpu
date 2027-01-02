#!/bin/bash
# Exact array before and after the timing changes, side by side. The old version comes from git (commit 441b893).
# run.sh [bad]: bad = with a planted mistake (activations stored one more cycle late), which has to fail
set -e; cd "$(dirname "$0")/../../../.."; T=$(mktemp -d); H=$PWD/physical/full_chip/floorplan/rtl_check; f=rtl/cim_sram_array.sv
git show 441b893:rtl/cim_sram_array.sv | sed 's/module cim_sram_array/module cim_sram_array_old/;s/endmodule : .*/endmodule/;s/cim_col_slice u_col/cim_col_slice_old u_col/' > $T/old.sv
git show 441b893:rtl/cim_col_slice.sv  | sed 's/module cim_col_slice/module cim_col_slice_old/;s/endmodule : .*/endmodule/' > $T/old_col.sv
if [ "$1" = bad ]; then sed "s/if (lda_q) begin/if (lda_q2) begin/;s/^    logic        ldw_q, lda_q;/    logic ldw_q, lda_q, lda_q2; always_ff @(posedge clk) lda_q2 <= lda_q;/" $f > $T/bad.sv; f=$T/bad.sv; fi
iverilog -g2012 -s tb_eq -o $T/eq.vvp rtl/cim_isa_pkg.sv rtl/cim_icg_cell.sv rtl/cim_col_slice.sv $T/old.sv $T/old_col.sv $f $H/tb_eq.sv; vvp -n $T/eq.vvp | grep EQ
