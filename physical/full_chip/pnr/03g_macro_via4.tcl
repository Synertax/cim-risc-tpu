# =============================================================================
# Stage 3g: a second contact wherever a supply stripe on met5 feeds a stripe of
# a hard macro
#   The stripes are 1.6 um wide, so pdngen places a single via4 at each
#   crossing. It may carry 2.49 mA at 90 C. The outermost stripes of a macro
#   also feed everything behind them, and with all units busy one contact
#   there gets up to 3.2 mA (04c_ir_em.tcl). The macro's stripe runs on, so a
#   second via4 fits 1.6 um beside the first one. met5 is widened to cover it.
#   met5 carries nothing but supplies, and met4 stays as it is.
#   (03g_south_ring_via4_em_eco.tcl was the hand-made version for one layout.)
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count [expr {[info exists ::env(THREADS)] ? $::env(THREADS) : 12}]

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $WORK/03_routed.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

set db    [ord::get_db]
set block [[$db getChip] getBlock]
set met5  [[$db getTech] findLayer met5]
if {[$block getDbUnitsPerMicron] != 1000} { puts "ERROR: expected 1000 database units per um"; exit 1 }
set PITCH 1600   ;# cut 0.8 um, space 0.8 um
set SPACE 1600   ;# least distance between met5 shapes (rule m5.2)

# 1. The two-cut via that pdngen already uses at the core ring: cuts 0.8 um above and below its center
set pair_name via5_6_1600_3200_2_1_1600_1600
set pair [$block findVia $pair_name]
if {$pair eq "NULL"} { puts "ERROR: via $pair_name not found"; exit 1 }
set cuts {}
foreach box [$pair getBoxes] {
    if {[[$box getTechLayer] getName] eq "via4"} { lappend cuts [list [$box xMin] [$box yMin] [$box xMax] [$box yMax]] }
}
if {[lsort $cuts] ne [lsort {{-400 400 400 1200} {-400 -1200 400 -400}}]} { puts "ERROR: unexpected cuts in $pair_name: $cuts"; exit 1 }

# 2. Everything on met5, and the supply stripes of the three macros on met4, as {owner x0 y0 x1 y1}
proc chip_box {inst shape} {
    if {[$inst getOrient] ne "R0"} { puts "ERROR: [$inst getName] is turned, this step expects R0"; exit 1 }
    lassign [$inst getLocation] x y
    return [list [expr {$x + [$shape xMin]}] [expr {$y + [$shape yMin]}] [expr {$x + [$shape xMax]}] [expr {$y + [$shape yMax]}]]
}
set on_met5 {}
array set stripes {}   ;# met4 of the macros, by supply
array set feeds {}     ;# met5 of the chip itself, by supply
foreach net [$block getNets] {
    foreach swire [$net getSWires] {
        foreach box [$swire getWires] {
            if {[$box isVia] || [[$box getTechLayer] getName] ne "met5"} { continue }
            lappend on_met5 [list [$net getName] [$box xMin] [$box yMin] [$box xMax] [$box yMax]]
            lappend feeds([$net getName]) [lrange [lindex $on_met5 end] 1 end]
        }
    }
}
foreach inst [$block getInsts] {
    set master [$inst getMaster]
    if {[$master getType] ne "BLOCK"} { continue }
    set name [$inst getName]
    foreach obs [$master getObstructions] {
        if {[[$obs getTechLayer] getName] eq "met5"} { lappend on_met5 [concat [list "metal of $name"] [chip_box $inst $obs]] }
    }
    foreach iterm [$inst getITerms] {
        set net [$iterm getNet]
        set owner [expr {$net eq "NULL" ? "pin of $name" : [$net getName]}]
        foreach mpin [[$iterm getMTerm] getMPins] {
            foreach shape [$mpin getGeometry] {
                set layer [[$shape getTechLayer] getName]
                if {$layer eq "met5"} { lappend on_met5 [concat [list $owner] [chip_box $inst $shape]] }
                if {$layer eq "met4" && $name in {u_core u_dma u_sfu} && $owner in {VPWR VGND}} {
                    lappend stripes($owner) [concat [list $name] [chip_box $inst $shape]]
                }
            }
        }
    }
}
puts "MET5_SHAPES: [llength $on_met5]  MACRO_STRIPES: VPWR [llength $stripes(VPWR)], VGND [llength $stripes(VGND)]"

# Distance from a box to the nearest met5 of any other owner, looking no farther than a few um
proc met5_clearance {owner x0 y0 x1 y1} {
    global on_met5
    set best 1e9
    foreach s $on_met5 {
        lassign $s o a0 b0 a1 b1
        if {$o eq $owner} { continue }
        set dx [expr {max(0, max($x0 - $a1, $a0 - $x1))}]
        set dy [expr {max(0, max($y0 - $b1, $b0 - $y1))}]
        if {$dx > 20000 || $dy > 20000} { continue }
        set best [expr {min($best, hypot($dx, $dy))}]
    }
    return $best
}

# u_dma and part of u_core have met5 of their own, with contacts that carry no current from the chip. Those stay.
proc on_feed {net_name x y} {
    global feeds
    foreach s $feeds($net_name) {
        lassign $s x0 y0 x1 y1
        if {$x >= $x0 && $x <= $x1 && $y >= $y0 && $y <= $y1} { return 1 }
    }
    return 0
}

# 3. Replace each single contact on these stripes by a pair, on the side where met5 has the most room
set n_pairs 0
set n_single 0
set tightest 1e9
array set per_macro {u_core 0 u_dma 0 u_sfu 0}
foreach net_name {VPWR VGND} {
    foreach swire [[$block findNet $net_name] getSWires] {
        foreach box [list {*}[$swire getWires]] {
            if {![$box isVia]} { continue }
            set via [$box getBlockVia]
            if {$via eq "NULL"} { continue }
            set n 0
            foreach vb [$via getBoxes] { if {[[$vb getTechLayer] getName] eq "via4"} { incr n } }
            if {$n != 1} { continue }
            lassign [$box getViaXY] x y
            set macro ""
            foreach s $stripes($net_name) {
                lassign $s m x0 y0 x1 y1
                if {$x - 800 >= $x0 && $x + 800 <= $x1 && $y >= $y0 && $y <= $y1} { set macro $m; break }
            }
            if {$macro eq "" || ![on_feed $net_name $x $y]} { continue }
            set best 0
            foreach dir {1 -1} {
                set y2 [expr {$y + $dir * $PITCH}]
                if {$y2 - 590 < $y0 || $y2 + 590 > $y1} { continue }
                set room [met5_clearance $net_name [expr {$x - 800}] [expr {min($y, $y2) - 800}] [expr {$x + 800}] [expr {max($y, $y2) + 800}]]
                if {$room >= $SPACE && $room > $best} { set best $room; set up $dir }
            }
            if {$best == 0} {
                puts [format "SINGLE: %s contact at (%.2f, %.2f) on %s has no room for a second one" $net_name [expr {$x / 1000.0}] [expr {$y / 1000.0}] $macro]
                incr n_single
                continue
            }
            set type [$box getWireShapeType]
            odb::dbSBox_destroy $box
            set a [odb::dbSBox_create $swire $pair $x [expr {$y + $up * $PITCH / 2}] $type]
            set b [odb::dbSBox_create $swire $met5 [expr {$x - 800}] [expr {min($y, $y + $up * $PITCH) - 800}] \
                                                  [expr {$x + 800}] [expr {max($y, $y + $up * $PITCH) + 800}] $type]
            if {$a eq "NULL" || $b eq "NULL"} { puts "ERROR: could not create the contact pair at ($x, $y)"; exit 1 }
            incr n_pairs
            incr per_macro($macro)
            if {$best < $tightest} { set tightest $best }
        }
    }
}
puts "MACRO_VIA4_PAIRS: $n_pairs (u_core $per_macro(u_core), u_dma $per_macro(u_dma), u_sfu $per_macro(u_sfu)), single: $n_single"
puts [format "MET5_CLEARANCE: %s um at least (rule: 1.60 um)" [expr {$tightest >= 1e9 ? "over 20" : [format %.2f [expr {$tightest / 1000.0}]]}]]
if {$n_pairs == 0} { puts "ERROR: no contact found on the stripes of the macros"; exit 1 }

# 4. All four supplies must still reach every cell
check_power_grid -net VPWR
check_power_grid -net VGND

write_db $WORK/03_routed.odb.tmp
write_def $WORK/cim_soc_top_pnr.def.tmp

# In memory only: the routing blockage over the analog banks would hide their supply ring from the check
foreach obs [$block getObstructions] { $obs setExceptPGNetsObstruction }
check_power_grid -net AVDD
check_power_grid -net AVSS

# The netlists of stage 3f stay valid, because no cell and no signal changed
foreach f {03_routed.odb cim_soc_top_pnr.def} { file rename -force "$WORK/${f}.tmp" "$WORK/$f" }
puts "PNR_STAGE3G_MACRO_VIA4 PASSED!"
exit
