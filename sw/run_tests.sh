#!/usr/bin/env bash
# Builds and simulates the C programs on the RTL of the SoC and on the chip top, which loads them through its boot loader.
# test_wide also runs with three different faults in the in-memory block. JOBS=<n> runs n simulations at a time (default 6).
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
PROGRAMS="test_arith test_cim nn_demo test_imc nn_imc test_wide test_busy"
for p in $PROGRAMS; do case $p in nn_*) data=sim/sw/nn_data.S;; *) data=;; esac; bash sw/build.sh $p sw/tests/$p.c $data; done
CHIP="physical/full_chip/pnr/cim_soc_top_pnr.sv"
[ -d physical ] || CHIP="${CHIP//physical\/full_chip\/pnr/layout\/cim_soc_top\/pnr_v2}"     # layout of the working copy
iverilog -g2012 -s tb_sw -o sim/sw/soc.vvp -f rtl_files.f tb/tb_sw.sv
iverilog -g2012 -s tb_sw -DCHIP_TOP -o sim/sw/chip.vvp -f rtl_files.f $CHIP tb/tb_sw.sv
{ for p in $PROGRAMS; do echo "$p soc"; echo "$p chip"; done; for f in late offset stuck; do echo "test_wide soc $f"; done; } > sim/sw/runs
xargs -P "${JOBS:-6}" -L 1 bash -c 'vvp -n sim/sw/$1.vvp +IMEM=sim/sw/$0_imem.hex +EXT=sim/sw/$0_ext.hex ${2:++FAULT=$2} > sim/sw/$0_$1$2.log' < sim/sw/runs || true    # a failed run is found below
grep "TB_SW" sim/sw/*.log
[ "$(cat sim/sw/*.log | grep -c 'TB_SW PASSED')" = "$(wc -l < sim/sw/runs)" ] && echo "C TESTS PASSED" || { echo "C TESTS FAILED"; exit 1; }
