# =============================================================================
# Stage 3b2, repairing: make the changes that 03b2_find_slow.tcl chose in the
# routed database and reroute only the nets they touch
#   env IN_DB   routed database without fillers
#   env FIX     list of repairs; without it, only the layout and the netlist
#               are written, for the first measurement
#   env OUT     result: OUT.odb, OUT.def, OUT.nl.v
#   env ROUND   number of this round, keeps the names of the diodes apart
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"
set OUT  $::env(OUT)

set_thread_count [expr {[info exists ::env(THREADS)] ? $::env(THREADS) : 12}]

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

proc write_layout {} {
    global OUT
    write_def $OUT.def
    write_verilog -remove_cells {
        sky130_fd_sc_hd__decap_3
        sky130_fd_sc_hd__tapvpwrvgnd_1
    } $OUT.nl.v
    puts "FIX_SLOW DONE"
}

read_db $::env(IN_DB)
if {![info exists ::env(FIX)]} { write_layout; exit }
set db    [ord::get_db]
set block [[$db getChip] getBlock]
set dbu   [expr {double([$block getDbUnitsPerMicron])}]
source $PNR/route_buffers.tcl

# New diodes are named ANTENNA_1, ANTENNA_2, ... again, so give the present ones other names first
set renamed 0
foreach inst [$block getInsts] {
    set name [$inst getName]
    if {![string match "ANTENNA_*" $name]} { continue }
    set new "PRE_ANT_E$::env(ROUND)_[string range $name 8 end]"
    while {[$block findInst $new] ne "NULL"} { set new "${new}_x" }
    $inst rename $new
    incr renamed
}
puts "RENAMED_EXISTING_ANTENNA_DIODES: $renamed"

read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]
global_connect
set_routing_layers -signal met1-met4 -clock met2-met4
set_macro_extension 0
set_global_routing_layer_adjustment met1 0.15
set_global_routing_layer_adjustment met2 0.04
set_global_routing_layer_adjustment met3 0.00
set_global_routing_layer_adjustment met4 0.00

# 1. The changes, while global routing keeps track of the nets they touch
set fp [open $::env(FIX) r]
set repairs [split [string trim [read $fp]] "\n"]
close $fp
set swapped 0
set buffered 0
set left {}
global_route -start_incremental
foreach line $repairs {
    switch [lindex $line 0] {
        swap {
            lassign $line - inst cell net
            replace_cell $inst $cell
            incr swapped
        }
        buffer {
            lassign $line - name
            set net [find_net $name]
            set n 0
            if {$net ne "NULL" && [$net getSigType] ne "CLOCK"} {
                set len [route_length_um $net]
                set n [buffer_along_route $net [expr {max(300.0, 0.5 * $len)}]]
            }
            if {$n > 0} { incr buffered $n; puts "  $n buffers in $name ([format %.0f $len] um)" } else { lappend left $name }
        }
    }
}
puts "SWAPPED: $swapped cells for stronger ones"
puts "BUFFERED: $buffered new buffers"
if {[llength $left] > 0} {
    puts "LEFT: $left"
    puts "ERROR: no buffer possible in [llength $left] nets"
    exit 1
}
global_connect
detailed_placement
check_placement -verbose
global_route -end_incremental -verbose

# 2. Reroute, then antenna rules as in stage 3b
proc route_changes {} {
    global WORK
    set_routing_layers -signal met1-met4 -clock met2-met4
    detailed_route \
        -output_drc $WORK/drt.drc \
        -drc_report_iter_step 4 \
        -droute_end_iter 64 \
        -or_seed 42 \
        -verbose 1
}
file delete -force $WORK/drt.drc
route_changes
set ant_v [check_antennas -report_file $WORK/antenna.rpt]
puts "POST_FIX_ANTENNA: violating_nets=$ant_v"
for {set i 1} {$i <= 10 && $ant_v > 0} {incr i} {
    repair_antennas sky130_fd_sc_hd__diode_2 -iterations 1 -ratio_margin 10 -allow_congestion
    global_connect
    check_placement -verbose
    route_changes
    set ant_v [check_antennas -report_file $WORK/antenna.rpt]
    puts "POST_FIX_ANTENNA_ITER_$i: violating_nets=$ant_v"
}

# 3. Audit: routing errors, signals on the supply layer, cells in the analog area
set drc 0
if {[file exists $WORK/drt.drc]} {
    set fp [open $WORK/drt.drc r]
    while {[gets $fp line] >= 0} { if {[string match "*violation type:*" $line]} { incr drc } }
    close $fp
}
set met5 0
set dec [odb::new_dbWireDecoder]
foreach net [$block getNets] {
    set wire [$net getWire]
    if {$wire eq "NULL"} { continue }
    $dec begin $wire
    while {1} {
        set op [$dec next]
        if {$op == $::odb::dbWireDecoder_END_DECODE} { break }
        if {$op == $::odb::dbWireDecoder_PATH || $op == $::odb::dbWireDecoder_SHORT || $op == $::odb::dbWireDecoder_VWIRE} {
            set layer [$dec getLayer]
            if {$layer ne "NULL" && [$layer getName] eq "met5"} { incr met5; break }
        }
    }
}
odb::delete_dbWireDecoder $dec
set in_bay 0
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
    set bb [$inst getBBox]
    if {[$bb xMax] / $dbu > 238.0 && [$bb xMin] / $dbu < 2362.0 && [$bb yMax] / $dbu > 2318.0 && [$bb yMin] / $dbu < 2558.0} { incr in_bay }
}
puts "EDGES_AUDIT: routing_errors=$drc antenna_nets=$ant_v met5_signals=$met5 cells_in_analog_area=$in_bay"
if {$drc > 0 || $ant_v > 0 || $met5 > 0 || $in_bay > 0} {
    puts "ERROR: the repaired routing is not clean"
    exit 1
}

write_db $OUT.odb
write_layout
exit
