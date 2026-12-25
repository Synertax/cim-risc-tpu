#!/usr/bin/env bash
# =============================================================================
# Stage 3a Orchestrator: Runs each GRT/DRV/Timing/Alignment/Antenna step in a
# fresh OpenROAD process so EstimateParasitics/Resizer never hits EST-0104.
# Optional RESUME_FROM_STEP=1 skips 3a.1-3a.3 when work_v3/03_grt_step.odb exists.
# =============================================================================
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:/usr/local/bin:/usr/bin:/bin:${PATH}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
PNR="$PROJ/layout/cim_soc_top/pnr_v2"
WORK="$PNR/work_v3"
LOG="$WORK/03a_grt.log"

cd "$PNR"
mkdir -p "$WORK"

if [ "${RESUME_TAIL:-0}" -eq 1 ]; then
    [ -f "$WORK/03_grt_step.odb" ] || { echo "ERROR: RESUME_TAIL=1 requires $WORK/03_grt_step.odb"; exit 1; }
    echo "=== [3a.3d] TAIL CLOSE (RETAP + 1.15ns SLEW GUARD + TIMING) ===" | tee -a "$LOG"
    for t in 1 2 3; do
        tmp_tc="/tmp/v2_tail_close_${t}.log"
        STAGE=tail_close ITER="tc_${t}" openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG" | tee "$tmp_tc"
        if grep -q "STAGE3A_TAIL_CLOSE_CONVERGED=1" "$tmp_tc"; then
            rm -f "$tmp_tc"
            break
        fi
        rm -f "$tmp_tc"
    done
elif [ "${RESUME_FROM_STEP:-0}" -ne 1 ]; then
    : > "$LOG"
    echo "=== [3a.1] PASS1 GRT + INITIAL DRV & MACRO NEAR-PIN SHIELD ===" | tee -a "$LOG"
    STAGE=pass1_drv openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"

    echo "=== [3a.1b] PRE-TIMING OPENRAM DOUT1 BUFFER ALIGNMENT ===" | tee -a "$LOG"
    STAGE=align_openram openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"

    echo "=== [3a.2] WAVE 1 TRUE-GRT SETUP & HOLD CLOSURE ===" | tee -a "$LOG"
    STAGE=timing_opt ITER=w1 SETUP_TGT=0.15 SETUP_MARGIN=0.30 HOLD_TGT=0.10 HOLD_MARGIN=0.14 \
        openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"

    for iter in 1 2 3; do
        echo "=== [3a.3] WAVE 2 ITER $iter: DRV/SHIELD CHECK & POLISH ===" | tee -a "$LOG"
        tmp_drv="/tmp/v2_drv_w2_${iter}.log"
        STAGE=drv_opt ITER="w2_${iter}" openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG" | tee "$tmp_drv"
        if grep -q "STAGE3A_CONVERGED=1" "$tmp_drv"; then
            rm -f "$tmp_drv"
            echo "Stage 3a converged early at Wave 2 iter $iter!" | tee -a "$LOG"
            break
        fi
        rm -f "$tmp_drv"
        echo "=== [3a.3] WAVE 2 ITER $iter: TIMING OPT ===" | tee -a "$LOG"
        STAGE=timing_opt ITER="w2_${iter}" SETUP_TGT=0.05 SETUP_MARGIN=0.25 HOLD_TGT=0.05 HOLD_MARGIN=0.12 \
            openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
    done
else
    [ -f "$WORK/03_grt_step.odb" ] || { echo "ERROR: RESUME_FROM_STEP=1 requires $WORK/03_grt_step.odb"; exit 1; }
    echo "=== [3a.RESUME] RESUMING FROM EXISTING $WORK/03_grt_step.odb ===" | tee -a "$LOG"
fi

if [ "${RESUME_TAIL:-0}" -ne 1 ]; then
    echo "=== [3a.3b] TAP-SAFE OPENRAM DOUT1 BUFFER ALIGNMENT & VERTICAL GUIDE TIGHTEN ===" | tee -a "$LOG"
    STAGE=align_openram openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"

    echo "=== [3a.3c] POST-ALIGN DRV & SETUP/HOLD CONVERGENCE CHECK ===" | tee -a "$LOG"
    STAGE=drv_opt ITER=post_align openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
    STAGE=timing_opt ITER=post_align SETUP_TGT=0.05 SETUP_MARGIN=0.25 HOLD_TGT=0.05 HOLD_MARGIN=0.14 \
        openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
    STAGE=drv_opt ITER=post_t openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
fi

echo "=== [3a.4] POST_GRT_FINAL GATE + PRE-DRT ANTENNA REPAIR ===" | tee -a "$LOG"
STAGE=final_ant openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"

echo "=== [3a.5] POST-ANTENNA VERIFICATION + TOUCHUP GUARD ===" | tee -a "$LOG"
set +e
STAGE=verify_final openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
vrc=${PIPESTATUS[0]}
set -e
if [ "$vrc" -eq 2 ]; then
    echo "=== [3a.5b] RUNNING POST-ANTENNA TOUCHUP RETRY ===" | tee -a "$LOG"
    STAGE=tail_close ITER=pa_1 openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
    STAGE=tail_close ITER=pa_2 openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
    STAGE=verify_final openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
elif [ "$vrc" -ne 0 ]; then
    exit "$vrc"
fi

grep -q "PNR_STAGE3A_GRT PASSED" "$LOG"
echo "STAGE 3A ORCHESTRATOR COMPLETE!" | tee -a "$LOG"
