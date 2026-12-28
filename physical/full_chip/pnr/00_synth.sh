#!/usr/bin/env bash
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
PNR_DIR="$PROJ/layout/cim_soc_top/pnr_v2"
WORK="$PNR_DIR/work_v3"
CIM_BIT_LIB="${CIM_BIT_LIB:-/foss/designs/Analog/cim_bit_macro/out/macro/lib}"
# Newer iic-osic-tools images ship the PDK timing libraries as .lib.gz only. The tools here read both.
pdk_lib() { if [ -f "$1" ]; then echo "$1"; else echo "$1.gz"; fi; }
LIB_SS="$(pdk_lib /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib)"
PDK_SRAM="/foss/pdks/sky130A/libs.ref/sky130_sram_macros/lib"
LIB_SRAM_1K="$(pdk_lib $PDK_SRAM/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib)"
LIB_SRAM_2K="$(pdk_lib $PDK_SRAM/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib)"

CORE_RUN="${CORE_RUN:-layout/cim_risc_core/runs/sky130_core_v10_muldiv_irq}"
DMA_RUN="${DMA_RUN:-layout/tpu_dma_2d/runs/sky130_dma_v4_openram}"
SFU_RUN="${SFU_RUN:-layout/tpu_sfu/runs/sky130_sfu_v10_openram}"

mkdir -p "$WORK"
cd "$PNR_DIR"

# Strict dont_use filter (excludes lpflow_*, *_0, clkdlybuf*, dlygate*, dlymetal*, weak 1x & 4-stack _1/_2 cells)
BAN_REGEX='sky130_fd_sc_hd__(?:lpflow_|probe_p_|probec_p_|clkdlybuf|dlygate|dlymetal|nor4_[12]\b|nor4b_[12]\b|nor4bb_[12]\b|nor3_1\b|nor3b_1\b|o21ai_1\b|o22ai_1\b|a22oi_1\b|a21boi_1\b|o2bb2ai_1\b|a211oi_1\b|o211ai_1\b|o31ai_1\b|o311ai_1\b|o41ai_1\b|a21oi_1\b|a31oi_1\b|o21bai_1\b|a2bb2oi_1\b|a311oi_1\b|o2111a_1\b|a2111oi_[12]\b|o2111ai_[12]\b|a41oi_1\b|a41o_1\b|a2111o_1\b|or4_1\b|nand4_1\b|nand4b_1\b|nand4bb_1\b|and4_1\b|and4b_1\b|and4bb_1\b|buf_1\b|clkbuf_1\b|\w+_0\b)'

python3 - "$LIB_SS" /tmp/sky130_pnr_ss.lib "$BAN_REGEX" <<'PY'
import gzip, re, sys
txt = (gzip.open if sys.argv[1].endswith('.gz') else open)(sys.argv[1], 'rt').read()
ban = re.compile(sys.argv[3])
def mark_dont_use(m):
    hdr = m.group(0)
    if ban.search(m.group(1)):
        return hdr + "\n    dont_use : true;"
    return hdr
out = re.sub(r'cell\s*\(\s*"?([^"\s\)]+)"?\s*\)\s*\{', mark_dont_use, txt)
open(sys.argv[2], "w").write(out)
PY

# The other scripts of this folder still describe the v3 layout with the old analog banks. The next floor plan needs the LEF of cim_bit_macro: rules in
# analog/macro/cim_bit_macro/README.md
sv2v -DSYNTHESIS \
  "$PROJ/rtl/cim_isa_pkg.sv" \
  "$PROJ/rtl/sram_bank_arb_1rw1r.sv" \
  "$PROJ/rtl/hw_result_path.sv" \
  "$PROJ/rtl/cpu_timer.sv" \
  "$PROJ/rtl/cim_icg_cell.sv" \
  "$PROJ/rtl/cim_col_slice.sv" \
  "$PROJ/rtl/cim_sram_array.sv" \
  "$PROJ/rtl/cim_bit_ctrl.sv" \
  "$PNR_DIR/cim_soc_top_pnr.sv" > /tmp/cim_soc_top_pnr_v2_sv2v.v

cat > /tmp/synth_pnr_v2.ys <<EOF
read_liberty -lib /tmp/sky130_pnr_ss.lib
read_liberty -lib $LIB_SRAM_1K
read_liberty -lib $LIB_SRAM_2K
read_liberty -lib $PROJ/$CORE_RUN/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty -lib $PROJ/$DMA_RUN/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty -lib $PROJ/$SFU_RUN/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty -lib $CIM_BIT_LIB/cim_bit_macro_ss_100C_1v60.lib
read_verilog /tmp/cim_soc_top_pnr_v2_sv2v.v
synth -top cim_soc_top_pnr
dfflibmap -liberty /tmp/sky130_pnr_ss.lib
abc -liberty /tmp/sky130_pnr_ss.lib -D 4500 -script "+strash;balance;rewrite;refactor;balance;rewrite;rewrite,-z;balance;refactor,-z;rewrite,-z;balance;dch,-f;map,-D,4500;topo;buffer,-c,-N,12;upsize,-D,4500;dnsize,-D,4500"
flatten
opt_clean -purge
hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
write_verilog -noattr "$WORK/00_synth.nl.v"
EOF

yosys -s /tmp/synth_pnr_v2.ys > "$WORK/00_synth.log" 2>&1
sed -i 's/\bwire signed\b/wire/g' "$WORK/00_synth.nl.v"
rm -f /tmp/synth_pnr_v2.ys /tmp/sky130_pnr_ss.lib /tmp/cim_soc_top_pnr_v2_sv2v.v

# Hard Synthesis Integrity Gates
if grep -Eqi "multiple conflicting drivers|Drivers conflicting" "$WORK/00_synth.log"; then
  echo "ERROR: Conflicting drivers detected in 00_synth.log!"
  exit 1
fi

python3 - "$WORK/00_synth.nl.v" "$BAN_REGEX" <<'PY'
import re, sys
txt = open(sys.argv[1]).read()
ban = re.compile(sys.argv[2])
hits = sorted(set(ban.findall(txt)))
latches = re.findall(r"\bsky130_fd_sc_hd__dl[xrs][td][pn][A-Za-z0-9_]*\b", txt)
dlclkp_cnt = len(re.findall(r"\bsky130_fd_sc_hd__dlclkp_4\b", txt))
ff_cnt = len(re.findall(r"\bsky130_fd_sc_hd__df[a-z0-9_]+\b", txt))
conb_cnt = len(re.findall(r"\bsky130_fd_sc_hd__conb_1\b", txt))
imc_cnt = len(re.findall(r"\bcim_bit_macro\b", txt))
# The one place for delay cells: cim_bit_gap in the controller of the in-memory block
gap = re.findall(r"\bsky130_fd_sc_hd__dlygate4sd3_1 \\?\S*u_gap\S*u_d[12]\b", txt)
if len(gap) == 2 and len(re.findall(r"\bsky130_fd_sc_hd__dlygate", txt)) == 2:
    hits = [h for h in hits if "dlygate" not in h]
else:
    hits.append(f"delay cells: {len(gap)} in cim_bit_gap instead of 2, or others elsewhere")
print(f"PNR_SYNTH_GATE: ffs={ff_cnt} dlclkp_4={dlclkp_cnt} latches={len(latches)} conb_1={conb_cnt} cim_bit_macro={imc_cnt} banned_hits={len(hits)}")
if hits or latches or dlclkp_cnt != 1024 or ff_cnt < 17000 or conb_cnt == 0 or imc_cnt != 1:
    print(f"ERROR: Synthesis gate failed! hits={hits} latches={len(latches)} dlclkp_4={dlclkp_cnt}")
    sys.exit(1)
print("PNR_STAGE0_SYNTH PASSED!")
PY
