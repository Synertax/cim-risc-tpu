#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin"
export LD_LIBRARY_PATH="/foss/tools/kepler-formal/lib:${LD_LIBRARY_PATH:-}"

PROJ_DIR="/foss/designs/Digital/cim_risc_tpu"
DV_DIR="$PROJ_DIR/layout/post_layout_dv"
LOG_DIR="$DV_DIR/logs"
mkdir -p "$LOG_DIR"

# Newer iic-osic-tools images ship the PDK timing libraries as .lib.gz only. The tools here read both.
pdk_lib() { if [ -f "$1" ]; then echo "$1"; else echo "$1.gz"; fi; }
LIB_TT="$(pdk_lib /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib)"

run_lec() {
  local macro="$1"
  local synth_tag="$2"
  local final_tag="$3"
  local synth_nl
  synth_nl="$(ls "$PROJ_DIR/layout/$macro/runs/$synth_tag"/*-yosys-synthesis/"${macro}.nl.v" | head -1)"
  local gate_nl="$PROJ_DIR/layout/$macro/runs/$final_tag/final/nl/${macro}.nl.v"
  local nophys_nl="/tmp/${macro}_nophys.nl.v"
  local log_f="$LOG_DIR/lec_${macro}.log"

  python3 - "$gate_nl" "$nophys_nl" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
txt = open(src, "r").read()
pat = re.compile(r'\bsky130_fd_sc_hd__(?:fill|decap|tapvpwrvgnd|diode)_[A-Za-z0-9_]+\s+[^;]+;')
cleaned, n = pat.subn("", txt)
open(dst, "w").write(cleaned)
print(f"Stripped {n} zero-logic physical cells from {src} -> {dst}")
PY

  echo "=== Running Kepler-Formal LEC: $macro (synth=$synth_tag vs final=$final_tag) ==="
  timeout 240 kepler-formal -verilog \
    --design1 "$synth_nl" \
    --design2 "$nophys_nl" \
    --liberty "$LIB_TT" \
    > "$log_f" 2>&1
  local rc=$?
  rm -f "$nophys_nl"
  echo "kepler-formal exit=$rc"
  tail -n 12 "$log_f"
  # The tool also exits with 0 when it finds a difference, so its verdict has to be read from the log
  if [ "$rc" -ne 0 ] || ! grep -q "No difference was found" "$log_f"; then
    echo "ERROR: Formal LEC failed for $macro"
    return 1
  fi
}

run_lec "tpu_dma_2d"    "sky130_dma_v4_openram"  "sky130_dma_v4_openram"
run_lec "tpu_sfu"       "sky130_sfu_v10_openram" "sky130_sfu_v10_openram"
run_lec "cim_risc_core" "sky130_core_v10_muldiv_irq" "sky130_core_v10_muldiv_irq"

echo "ALL 3 KEPLER-FORMAL LEC CHECKS PASSED!"
