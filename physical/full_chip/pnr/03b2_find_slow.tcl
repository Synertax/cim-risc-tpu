# =============================================================================
# Stage 3b2, measuring: which nets are too slow or overloaded on the finished
# wires, and what helps each of them (OpenSTA, slow corner)
#   env NETLIST, SPEF   the routed netlist and its wires
#   env OUT             the repairs, one per line; empty if none is needed:
#                         swap <cell> <new type> <net> <edge before> <edge after>
#                         buffer <net> <edge before>
# A stronger cell is tried out here on the real wires, so the choice does not
# rest on a rule of thumb.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_verilog $::env(NETLIST)
link_design cim_soc_top_pnr
read_spef $::env(SPEF)
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

# Signoff fails a net above limit. From near on, a net gets a stronger driver too, because routing moves wires a little.
set limit [expr {[info exists ::env(LIMIT)] ? $::env(LIMIT) : 1.25}]
set near  [expr {0.96 * $limit}]
set goal  [expr {0.80 * $limit}]

proc pin_edge {pin} {
    set r [get_property $pin slew_max_rise]
    set f [get_property $pin slew_max_fall]
    if {$r eq "" || $f eq ""} { return 0.0 }
    return [expr {max($r, $f)}]
}
proc net_edge {net} {
    set worst 0.0
    foreach pin [get_pins -quiet -of_objects $net] { set worst [expr {max($worst, [pin_edge $pin])}] }
    return $worst
}
# The drivers with more load than their cell allows
proc overloaded_drivers {} {
    set rpt "/tmp/overloaded_[pid].rpt"
    report_check_types -max_capacitance -violators > $rpt
    set fp [open $rpt r]
    set out {}
    while {[gets $fp line] >= 0} {
        if {[regexp {^\s*(\S+)\s+[0-9.]+\s+[0-9.]+\s+-[0-9.]+\s+\(VIOLATED\)} $line -> pin]} { lappend out $pin }
    }
    close $fp
    file delete -force $rpt
    return $out
}
# Larger versions of a cell, smallest first
proc larger_cells {ref} {
    if {![regexp {^(sky130_fd_sc_hd__\w+)_([0-9]+)$} $ref -> base size]} { return {} }
    set out {}
    foreach cell [get_lib_cells -quiet "*/${base}_*"] {
        set name [get_name $cell]
        if {[regexp "^${base}_(\[0-9\]+)\$" $name -> s] && $s > $size} { lappend out [list $s $name] }
    }
    set names {}
    foreach pair [lsort -integer -index 0 $out] { lappend names [lindex $pair 1] }
    return $names
}

# 1. All nets that are slow or overloaded, worst first. Not every net can be found again by its name, so keep the nets.
array set edge {}
array set net_of {}
foreach pin [get_pins -hier *] {
    set e [pin_edge $pin]
    if {$e <= $near} { continue }
    set net [get_nets -quiet -of_objects $pin]
    if {[llength $net] == 0} { continue }
    set name [get_full_name $net]
    if {![info exists edge($name)] || $e > $edge($name)} { set edge($name) $e; set net_of($name) $net }
}
set over {}
foreach pin [overloaded_drivers] {
    set net [get_nets -quiet -of_objects [get_pins -quiet $pin]]
    set name [get_full_name $net]
    lappend over $name
    if {![info exists edge($name)]} { set edge($name) [net_edge $net]; set net_of($name) $net }
}
set todo {}
set n_slow 0
set worst 0.0
foreach name [array names edge] {
    lappend todo [list $name $edge($name)]
    if {$edge($name) > $limit} { incr n_slow }
    if {$edge($name) > $worst} { set worst $edge($name) }
}
set todo [lsort -real -decreasing -index 1 $todo]
puts [format "SLOW_NETS: %d above %.2f ns (worst %.4f), %d overloaded, %d more above %.2f ns" \
    $n_slow $limit $worst [llength $over] [expr {[llength $todo] - $n_slow}] $near]

# 2. Try stronger drivers on the real wires. The first that brings the edge to the goal is taken, or else the strongest.
set f [open $::env(OUT) w]
if {$n_slow > 0 || [llength $over] > 0} {
    foreach item $todo {
        lassign $item name before
        set net $net_of($name)
        set drv ""
        foreach pin [get_pins -quiet -of_objects $net] {
            if {[get_property $pin direction] eq "output"} { set drv $pin }
        }
        set must [expr {$before > $limit || $name in $over}]
        if {$drv eq ""} {
            if {$must} { puts "ERROR: net $name is slow and has no driving cell"; exit 1 }
            continue
        }
        set inst [get_cells -of_objects $drv]
        set ref [get_property $inst ref_name]
        set chosen ""
        set after $before
        foreach cell [larger_cells $ref] {
            replace_cell $inst $cell
            set chosen $cell
            set after [net_edge $net]
            if {$after <= $goal && !($name in $over && [get_full_name $drv] in [overloaded_drivers])} { break }
        }
        if {$chosen ne "" && $after <= $near} {
            puts $f "swap [get_full_name $inst] $chosen $name [format {%.4f %.4f} $before $after]"
            puts [format "  %.4f -> %.4f ns  %s  %s -> %s" $before $after $name $ref $chosen]
        } else {
            if {$chosen ne ""} { replace_cell $inst $ref }
            if {!$must} { continue }
            puts $f "buffer $name [format %.4f $before]"
            puts [format "  %.4f ns  %s  driver %s cannot be made stronger, needs a buffer" $before $name $ref]
        }
    }
}
close $f
puts "FIND_SLOW DONE"
exit
