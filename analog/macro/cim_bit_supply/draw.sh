# Draws both supply cells and writes their LEF files to /fp/cap/out. draw.sh [space|short] plants an error for check.sh
mkdir -p /fp/cap/out
klayout -b -r /fp/cap/supply.py -rd res=/fp/cap/resistor.gds -rd out=/fp/cap/out ${1:+-rd plant=$1} 2>&1 | tail -6
[ -n "$1" ] || klayout -b -r /fp/cap/lef.py | tail -1
