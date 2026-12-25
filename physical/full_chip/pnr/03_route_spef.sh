#!/usr/bin/env bash
# =============================================================================
# Stage 3a Orchestrator: global routing and timing closure on the routed state.
# Each step runs in a fresh OpenROAD process and hands its database, routes
# included, to the next one in work_v3/03_grt_step.odb.
#   1. pass1_drv      first global route, drive strengths, macro pin shields
#   2. align_openram  buffers of the OpenRAM read ports right above their pins
#   3. close          repair, rerouting only the nets that change
#   4. antenna        jumpers and diodes for the antenna rules
#   5. close          again: slow corner (setup, hold, slow edges, overloads),
#                     then fast corner (hold), until neither has anything to do
#   6. final_ant, verify_final   gates -> work_v3/03_grt.odb
# Optional RESUME_FROM_STEP=1 starts at step 3 from an existing 03_grt_step.odb.
# =============================================================================
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:/usr/local/bin:/usr/bin:/bin:${PATH}"

PROJ="/foss/designs/Digital/cim_risc_tpu"
PNR="$PROJ/layout/cim_soc_top/pnr_v2"
WORK="$PNR/work_v3"
LOG="$WORK/03a_grt.log"

cd "$PNR"
mkdir -p "$WORK"

# run_step <title> <NAME=value ...>
run_step() {
    echo "=== $1 ===" | tee -a "$LOG"
    shift
    env "$@" openroad -no_init -exit 03_route_spef.tcl 2>&1 | tee -a "$LOG"
}
# The result line of the last close step, e.g. "STAGE3A_CLOSE(max_ss): best=3c off_target=0.000"
last_close() { grep '^STAGE3A_CLOSE(' "$LOG" | tail -n 1; }

if [ "${RESUME_FROM_STEP:-0}" -ne 1 ]; then
    : > "$LOG"
    run_step "[3a.1] FIRST GLOBAL ROUTE + DRIVE STRENGTHS & MACRO NEAR-PIN SHIELDS" STAGE=pass1_drv
    run_step "[3a.2] OPENRAM DOUT1 BUFFER ALIGNMENT" STAGE=align_openram
else
    [ -f "$WORK/03_grt_step.odb" ] || { echo "ERROR: RESUME_FROM_STEP=1 requires $WORK/03_grt_step.odb"; exit 1; }
    echo "=== [3a.RESUME] RESUMING FROM EXISTING $WORK/03_grt_step.odb ===" | tee -a "$LOG"
fi

run_step "[3a.3] CLOSE: SLOW CORNER" STAGE=close CORNER=max_ss
run_step "[3a.4] ANTENNA JUMPERS & DIODES" STAGE=antenna

# The hold buffers of the fast corner cost a little setup in the slow one, so go around until both pass untouched.
closed=0
for pass in 1 2 3 4; do
    run_step "[3a.5] CLOSE PASS $pass: SLOW CORNER" STAGE=close CORNER=max_ss
    ss="$(last_close)"
    run_step "[3a.5] CLOSE PASS $pass: FAST CORNER (HOLD)" STAGE=close CORNER=min_ff
    ff="$(last_close)"
    if [[ "$ss" == *"off_target=0.000" && "$ff" == *"best=0 off_target=0.000" ]]; then closed=1; break; fi
done
[ "$closed" -eq 1 ] || echo "Not all targets met after $pass passes; the gates below decide." | tee -a "$LOG"

run_step "[3a.6] POST_GRT_FINAL GATE" STAGE=final_ant
run_step "[3a.7] FINAL VERIFICATION" STAGE=verify_final

grep -q "PNR_STAGE3A_GRT PASSED" "$LOG"
echo "STAGE 3A ORCHESTRATOR COMPLETE!" | tee -a "$LOG"
