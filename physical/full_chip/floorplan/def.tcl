# DEF of a finished floor plan for the pictures. IN
source /fp/scripts/common.tcl
read_db $O/$::env(IN); write_def $O/chip.def; puts DEF_DONE; exit
