#!/usr/bin/env bash
# =============================================================================
# run_sta_28ns.sh -- Re-time every hardened macro at the REAL SoC clock (28 ns)
# with OpenSTA, all 9 OpenLane corners, post-route SPEF.
# Run INSIDE iic-osic-tools:
#   bash /foss/designs/Digital/cim_risc_tpu/layout/post_layout_dv/run_sta_28ns.sh [period_ns]
# IO budget: 20 % of period in / 20 % out (same rule OpenLane used).
# Ports with their own arrival time in the macro constraints (CPU memory data) keep it at 28 ns. The memories launch
# this data on the falling clock edge, so at another period it moves by half of the difference.
# =============================================================================
set -uo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/usr/local/bin:/usr/bin:/bin:${PATH}"
PERIOD="${1:-28.0}"
IO=$(python3 -c "print(round(0.2*$PERIOD,4))")
half_shift() { python3 -c "print(f'{$1 + ($PERIOD - 28) / 2:.4f}')"; }

PROJ="/foss/designs/Digital/cim_risc_tpu"
LOG="$PROJ/layout/post_layout_dv/logs/sta_${PERIOD}ns"; mkdir -p "$LOG"
LIBDIR="${PDK_ROOT:-/foss/pdks}/sky130A/libs.ref/sky130_fd_sc_hd/lib"
# Newer iic-osic-tools images ship the PDK timing libraries as .lib.gz only. The tools here read both.
pdk_lib() { if [ -f "$1" ]; then echo "$1"; else echo "$1.gz"; fi; }
STA_BIN="$(command -v sta || command -v openroad)"
[ -z "$STA_BIN" ] && { echo "OpenSTA (sta) / openroad not found"; exit 1; }

declare -A RUN=( [cim_risc_core]="${CORE_RUN:-layout/cim_risc_core/runs/sky130_core_v9_byte_enable}"
                 [tpu_dma_2d]="${DMA_RUN:-layout/tpu_dma_2d/runs/sky130_dma_v4_openram}"
                 [tpu_sfu]="${SFU_RUN:-layout/tpu_sfu/runs/sky130_sfu_v10_openram}" )
CORNERS="nom_tt_025C_1v80 nom_ss_100C_1v60 nom_ff_n40C_1v95 min_tt_025C_1v80 min_ss_100C_1v60 min_ff_n40C_1v95 max_tt_025C_1v80 max_ss_100C_1v60 max_ff_n40C_1v95"

SUMMARY="$LOG/summary.txt"
printf "%-14s %-18s %10s %10s %8s %10s %8s %6s %6s\n" macro corner setup_WNS setup_TNS s_vios hold_WNS h_vios slew cap > "$SUMMARY"
STA_JOBS="${STA_JOBS:-8}"

run_sta_one() {
  local m="$1" c="$2" r="$3"
  local rc="${c%%_*}" pvt="${c#*_}"
  local tcl="$LOG/${m}_${c}.tcl" out="$LOG/${m}_${c}.rpt" row="$LOG/${m}_${c}.row"
  cat > "$tcl" <<EOF
read_liberty $(pdk_lib "$LIBDIR/sky130_fd_sc_hd__${pvt}.lib")
read_verilog $r/nl/$m.nl.v
link_design $m
read_spef $r/spef/$rc/$m.$rc.spef
read_sdc $LOG/$m.sdc
set_propagated_clock [all_clocks]
puts "SETUP_WNS [sta::format_time [sta::worst_slack_cmd max] 4]"
puts "SETUP_TNS [sta::format_time [sta::total_negative_slack_cmd max] 4]"
puts "HOLD_WNS  [sta::format_time [sta::worst_slack_cmd min] 4]"
puts "SETUP_VIOS [llength [find_timing_paths -path_delay max -slack_max 0 -group_path_count 100000]]"
puts "HOLD_VIOS  [llength [find_timing_paths -path_delay min -slack_max 0 -group_path_count 100000]]"
report_check_types -max_slew -violators > $LOG/${m}_${c}_slew.rpt
report_check_types -max_capacitance -violators > $LOG/${m}_${c}_cap.rpt
puts "SLEW_VIOS [exec sh -c "grep -c VIOLATED $LOG/${m}_${c}_slew.rpt || true"]"
puts "CAP_VIOS  [exec sh -c "grep -c VIOLATED $LOG/${m}_${c}_cap.rpt || true"]"
report_checks -path_delay max -group_path_count 3 -format full_clock_expanded -digits 3
report_checks -path_delay min -group_path_count 3 -digits 3
exit
EOF
  timeout 900 "$STA_BIN" -no_init -exit "$tcl" > "$out" 2>&1 || timeout 900 "$STA_BIN" "$tcl" > "$out" 2>&1
  g() { grep -m1 "^$1" "$out" | awk '{print $2}'; }
  printf "%-14s %-18s %10s %10s %8s %10s %8s %6s %6s\n" "$m" "$c" \
    "$(g SETUP_WNS)" "$(g SETUP_TNS)" "$(g SETUP_VIOS)" "$(g HOLD_WNS)" "$(g HOLD_VIOS)" "$(g SLEW_VIOS)" "$(g CAP_VIOS)" > "$row"
}

for m in cim_risc_core tpu_dma_2d tpu_sfu; do
  r="$PROJ/${RUN[$m]}/final"
  sed -E -e "s/-period [0-9.]+/-period $PERIOD/" \
         -e "s/(set_(input|output)_delay )5\.6000 /\1$IO /" \
         -e "s/(set_input_delay )23\.4000 /\1$(half_shift 23.4) /; s/(set_input_delay )17\.6000 /\1$(half_shift 17.6) /" \
         "$r/sdc/$m.sdc" > "$LOG/$m.sdc"
  for c in $CORNERS; do
    while [ "$(jobs -rp | wc -l)" -ge "$STA_JOBS" ]; do sleep 0.5; done
    run_sta_one "$m" "$c" "$r" &
  done
done
wait
for m in cim_risc_core tpu_dma_2d tpu_sfu; do
  for c in $CORNERS; do
    cat "$LOG/${m}_${c}.row" >> "$SUMMARY"
    rm -f "$LOG/${m}_${c}.row"
  done
done
echo; echo "=========== STA @ ${PERIOD} ns (IO budget ${IO} ns in/out) ==========="
cat "$SUMMARY"
echo
echo "Negative setup_WNS / hold_WNS = timing FAIL at this clock. Full paths: $LOG/<macro>_<corner>.rpt"
echo "NOTE: inter-macro paths through the behavioral SRAM/ADC models in cim_soc_top are NOT"
echo "      covered (no liberty for those blocks); see docs/soc_integration_plan.md and layout/cim_soc_top/."
