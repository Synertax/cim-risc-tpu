#!/usr/bin/env bash
# Builds and simulates the C programs on the RTL of the SoC and on the chip top, which loads them through its boot loader.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p sim/sw; rm -f sim/sw/*.log
gcc -O1 -fwrapv -DHOST -x c -o sim/sw/arith_host sw/tests/arith.h && sim/sw/arith_host > sim/sw/expected.h
python3 - <<'PY'                                        # weights, samples and expected results of the demo network
import json
w = [int(l, 16) for l in open("sim/nn_ext.hex").read().split()]
g = json.load(open("sim/nn_golden.json"))
def arr(name, words): return f".globl {name}\n{name}: .word " + ", ".join(f"0x{x & 0xffffffff:08x}" for x in words) + "\n"
open("sim/sw/nn_data.S", "w").write(".section .rodata\n.balign 4\n" + arr("nn_w1", w[0:64]) + arr("nn_b1", w[64:80]) + arr("nn_w2", w[80:144])
    + arr("nn_b2", w[144:160]) + arr("nn_x", w[256:320]) + arr("nn_expected", [x for s in g["int8_logits"] for x in s]))
PY
bash sw/build.sh test_arith sw/tests/test_arith.c
bash sw/build.sh test_cim sw/tests/test_cim.c
bash sw/build.sh nn_demo sw/tests/nn_demo.c sim/sw/nn_data.S
bash sw/build.sh test_imc sw/tests/test_imc.c
bash sw/build.sh nn_imc sw/tests/nn_imc.c sim/sw/nn_data.S
CHIP="physical/full_chip/pnr/cim_sar_mmio_ctrl.sv physical/full_chip/pnr/cim_soc_top_pnr.sv"
[ -d physical ] || CHIP="${CHIP//physical\/full_chip\/pnr/layout\/cim_soc_top\/pnr_v2}"     # layout of the working copy
for p in test_arith test_cim nn_demo test_imc nn_imc; do
    iverilog -g2012 -Ptb_sw.IMEM="\"sim/sw/${p}_imem.hex\"" -Ptb_sw.EXT="\"sim/sw/${p}_ext.hex\"" -o sim/sw/$p.vvp -f rtl_files.f tb/tb_sw.sv
    iverilog -g2012 -DCHIP_TOP -Ptb_sw.IMEM="\"sim/sw/${p}_imem.hex\"" -Ptb_sw.EXT="\"sim/sw/${p}_ext.hex\"" -o sim/sw/${p}_chip.vvp -f rtl_files.f $CHIP tb/tb_sw.sv
done
for p in {test_arith,test_cim,nn_demo,test_imc,nn_imc}{,_chip}; do vvp -n sim/sw/$p.vvp > sim/sw/$p.log & done; wait
grep -h "TB_SW" sim/sw/*.log
[ "$(cat sim/sw/*.log | grep -c 'TB_SW PASSED')" = 10 ] && echo "C TESTS PASSED" || { echo "C TESTS FAILED"; exit 1; }
