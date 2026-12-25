#!/usr/bin/env bash
# Magic's design rule check of the merged layout, in rows that can be checked side by side.
#
#   04e_magic_drc.sh cut       write the layout of each row (see 04e_magic_rows.py)
#   04e_magic_drc.sh row <i>   check one row, 0 to 8
#   04e_magic_drc.sh report    add up all rows
#
# The SRAMs come from the PDK. Their memory cells break the normal rules on purpose, so Magic gets the abstract views.
set -euo pipefail
export PATH="/foss/tools/bin:/foss/tools/klayout:/usr/local/bin:/usr/bin:/bin:${PATH}"

PNR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$PNR/work_v3"
ROWS="$WORK/magic_rows"
PDK="/foss/pdks/sky130A"
SRAM_DIR="$PDK/libs.ref/sky130_sram_macros"
HD_DIR="$PDK/libs.ref/sky130_fd_sc_hd"

case "${1:-}" in
cut)
    rm -rf "$ROWS"
    mkdir -p "$ROWS"
    klayout -zz -r "$PNR/04e_magic_rows.py" -rd gds="$WORK/cim_soc_top_pnr.gds" -rd out="$ROWS" | tee "$ROWS/rows.txt"
    grep -q "MAGIC_ROWS WRITTEN" "$ROWS/rows.txt"
    ;;
row)
    read -r _ i y0 y1 _ < <(grep "^ROW $2 " "$ROWS/rows.txt")
    rpt="$ROWS/row_$i.rpt"
    rm -f "$rpt"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    cp "$ROWS/row_$i.gds" "$tmp/row.gds"   # Magic reads in small pieces, which is slow from a mounted folder
    # "drc listall why" checks the area and lists what it finds. A "drc check" before it would only do the same work twice.
    cat > "$tmp/row.tcl" <<TCL
crashbackups disable
locking disable
units internal
drc off
lef read $HD_DIR/techlef/sky130_fd_sc_hd__nom.tlef
foreach sram {sky130_sram_1kbyte_1rw1r_32x256_8 sky130_sram_2kbyte_1rw1r_32x512_8} {
    lef read $SRAM_DIR/lef/\$sram.lef
    load \$sram
    if {[property LEFview] ne "TRUE"} { puts "ERROR: no abstract view of \$sram"; quit -noprompt }
}
gds noduplicates true
gds readonly true
gds maskhints true
gds read $tmp/row.gds
load cim_soc_top_pnr
drc euclidean on
drc style drc(full)
box -10um ${y0}um 2610um ${y1}um
set found [drc listall why]
set scale [cif scale out]
set f [open "$tmp/row.rpt" w]
foreach {rule places} \$found {
    foreach place \$places {
        foreach c \$place { puts -nonewline \$f [format "%.3f " [expr {\$scale * \$c}]] }
        puts \$f \$rule
    }
}
puts \$f "ROW_CHECKED"
close \$f
quit -noprompt
TCL
    magic -dnull -noconsole -rcfile "$PDK/libs.tech/magic/sky130A.magicrc" "$tmp/row.tcl"
    grep -q "ROW_CHECKED" "$tmp/row.rpt"
    cp "$tmp/row.rpt" "$rpt"
    echo "MAGIC_ROW_$i CHECKED: $(($(wc -l < "$rpt") - 1)) entries"
    ;;
report)
    python3 "$PNR/04e_magic_report.py"
    ;;
*)
    echo "Usage: $0 cut | row <0-8> | report" >&2
    exit 2
    ;;
esac
