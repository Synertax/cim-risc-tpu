#!/bin/bash
# Floor plan of the chip with the in-memory block, from synthesis to the checks along a trial route. About 45 minutes with 10 threads, 3 GB.
# Needs this folder as /fp/scripts, the repo as /nv, the working copy as /foss/designs, analog/macro/cim_bit_supply as /fp/cap, and /fp/out
set -e; export THR=${THR:-10}; S=/fp/scripts; cd /fp/out
step() { echo "$(date +%T) $1"; shift; "$@"; }
step synthesis bash $S/synth.sh > synth_run.log 2>&1
klayout -b -r $S/corridor.py                         # entries of the supplies in the block's LEF
mkdir -p /fp/cap/out; cp /fp/cap/*.lef /fp/cap/out/
step "floor plan" openroad -exit $S/floor.tcl > floor.log 2>&1
step placement env OPT=-timing_driven IN=floor.odb TAG=place DENS=0.50 openroad -exit $S/place.tcl > place.log 2>&1
step "clock tree and repairs" env IN=place_gpl.odb TAG=flow openroad -exit $S/flow.tcl > flow.log 2>&1
step "hold, fast corner" env CRN=ff_n40C_1v95 RC=min MODE=hold MARGIN=0.12 IN=flow.odb TAG=hold openroad -exit $S/last.tcl > hold.log 2>&1
step "setup, slow corner" env MODE=setup MARGIN=0.7 IN=hold.odb TAG=chip openroad -exit $S/last.tcl > setup.log 2>&1
step checks bash $S/final.sh chip.odb
grep -h "^RESULT\|^RULE" fin_*_*.log
