#!/usr/bin/env bash
# =============================================================================
# Stage 3b2: slow edges and overloaded drivers after detailed routing
# Global routing only predicts the load of each wire. A few nets come out up to
# a third slower than predicted, and only the finished wires show which ones.
# Each round
#   1. measures every net as signoff does: OpenRCX extraction, crosstalk
#      counted twice on the lines of the analog banks, slow corner
#   2. picks a stronger driver for each net that is too slow, or a buffer on
#      the way if there is no stronger one (03b2_find_slow.tcl)
#   3. makes these changes and reroutes only the nets they touch
#      (03b2_fix_slow.tcl)
# In:   work_v3/03_drt_clean.odb of stage 3b
# Out:  work_v3/03_drt_edges.odb for stage 3f, lists and logs in work_v3/edges
# =============================================================================
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:/usr/local/bin:/usr/bin:/bin:${PATH}"

PNR="/foss/designs/Digital/cim_risc_tpu/layout/cim_soc_top/pnr_v2"
WORK="$PNR/work_v3"
E="$WORK/edges"
ROUNDS="${ROUNDS:-3}"
OPENROAD="openroad -no_init -no_splash -exit"
cd "$PNR"
mkdir -p "$E"
TMP_SPEF="$(mktemp -d)"
trap 'rm -f "$TMP_SPEF"/*.spef; rmdir "$TMP_SPEF"' EXIT

db="$WORK/03_drt_clean.odb"
IN_DB="$db" OUT="$E/routed" $OPENROAD 03b2_fix_slow.tcl > "$E/fix_0.log" 2>&1   # no repairs yet, only layout and netlist
grep -q "FIX_SLOW DONE" "$E/fix_0.log"
for ((round = 0; round <= ROUNDS; round++)); do
    echo "=== ROUND $round: MEASURE $(basename "$db") ==="
    CORNER=max_cc IN_DEF="$E/routed.def" OUT_SPEF="$TMP_SPEF/cc.spef" $OPENROAD 03c_rcx_spef.tcl > "$E/rcx_$round.log" 2>&1
    python3 04b_coupling_miller.py "$TMP_SPEF/cc.spef" "$TMP_SPEF/analog2x.spef" "$TMP_SPEF/all2x.spef" "$E/coupling_$round.log" > /dev/null
    NETLIST="$E/routed.nl.v" SPEF="$TMP_SPEF/analog2x.spef" OUT="$E/fix_$round.txt" sta -no_splash -exit 03b2_find_slow.tcl 2>&1 | tee "$E/find_$round.log"
    grep -q "FIND_SLOW DONE" "$E/find_$round.log"
    if [ ! -s "$E/fix_$round.txt" ]; then
        cp "$db" "$WORK/03_drt_edges.odb"
        echo "PNR_STAGE3B2_SLOW_EDGES PASSED after $round rounds of repair!"
        exit 0
    fi
    [ "$round" -lt "$ROUNDS" ] || break
    echo "=== ROUND $((round + 1)): REPAIR ==="
    IN_DB="$db" FIX="$E/fix_$round.txt" OUT="$E/routed" ROUND="$((round + 1))" $OPENROAD 03b2_fix_slow.tcl > "$E/fix_$((round + 1)).log" 2>&1 \
        || { grep -E "ERROR|rror:" "$E/fix_$((round + 1)).log" | tail -n 5; exit 1; }
    grep -E "^(SWAPPED|BUFFERED|LEFT|EDGES_|POST_FIX)" "$E/fix_$((round + 1)).log"
    grep -q "FIX_SLOW DONE" "$E/fix_$((round + 1)).log"
    db="$E/routed.odb"
done
echo "ERROR: still slow or overloaded nets after $ROUNDS rounds, see $E/fix_$ROUNDS.txt"
exit 1
