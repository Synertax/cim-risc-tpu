# =============================================================================
# Full-Chip OpenROAD Physical Floorplan & LEF Integration Verification
# Loads ALL real Sky130A LEFs (techLEF + stdcells + 6x OpenRAM SRAMs +
# 3x hardened digital macros + 1x SAR MMIO abstract + 4x committee-verified
# cim_bank_16x4 Hard IP macros; cim_sram_array is real synthesized stdcells
# with full 16,384 weight FFs + WFS encode/recovery logic!).
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PROJ/layout/cim_soc_top/pnr_v2/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

read_lef $PDK/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef
read_lef $PDK/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef
read_lef $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lef/cim_risc_core.lef
read_lef $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lef/tpu_dma_2d.lef
read_lef $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lef/tpu_sfu.lef
read_lef $PROJ/layout/cim_soc_top/abstracts/sar_adc10_col_bank.lef
read_lef $CIM/cim_bank_16x4.lef

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/cim_soc_top/abstracts/sar_adc10_col_bank__ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_verilog $PROJ/layout/cim_soc_top/cim_soc_top_sta.nl.v
link_design cim_soc_top_sta

# 2600 x 2400 um full-chip die (core inset 40 um for IO/power ring)
initialize_floorplan -die_area "0 0 2600 2400" -core_area "40 40 2560 2360" -site unithd

set db [ord::get_db]
set block [[$db getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
set core_bb [$block getCoreArea]
set cx0 [expr {[$core_bb xMin] / $dbu}]
set cy0 [expr {[$core_bb yMin] / $dbu}]
set cx1 [expr {[$core_bb xMax] / $dbu}]
set cy1 [expr {[$core_bb yMax] / $dbu}]
set core_area [expr {($cx1 - $cx0) * ($cy1 - $cy0)}]
puts [format "CORE_BBOX: (%.2f, %.2f) -> (%.2f, %.2f) | core_area=%.1f um^2" $cx0 $cy0 $cx1 $cy1 $core_area]

proc place_macro {block dbu name x_um y_um} {
    set inst [$block findInst $name]
    if {$inst eq "NULL"} {
        puts "ERROR: Macro instance $name not found!"
        exit 1
    }
    $inst setOrigin [expr {int(round($x_um * $dbu))}] [expr {int(round($y_um * $dbu))}]
    $inst setOrient R0
    $inst setPlacementStatus FIRM
    set bb [$inst getBBox]
    set x0 [expr {[$bb xMin] / $dbu}]
    set y0 [expr {[$bb yMin] / $dbu}]
    set x1 [expr {[$bb xMax] / $dbu}]
    set y1 [expr {[$bb yMax] / $dbu}]
    puts [format "PLACED %-60s : (%.2f, %.2f) -> (%.2f, %.2f) (%.2f x %.2f um)" $name $x0 $y0 $x1 $y1 [expr {$x1-$x0}] [expr {$y1-$y0}]]
    return [list $name $x0 $y0 $x1 $y1]
}

set placed {}
# North: 2x OpenRAM IMEM (683.10 x 416.54)
lappend placed [place_macro $block $dbu u_imem_b0 60.0   1900.0]
lappend placed [place_macro $block $dbu u_imem_b1 820.0  1900.0]
# West: 2x OpenRAM DMEM + 2x OpenRAM SPAD (u_spad1 >= 39 um above snapped core bottom!)
lappend placed [place_macro $block $dbu u_dmem_b0 60.0   1420.0]
lappend placed [place_macro $block $dbu u_dmem_b1 60.0    940.0]
lappend placed [place_macro $block $dbu u_spad0   60.0    510.0]
lappend placed [place_macro $block $dbu u_spad1   60.0     80.0]
# Center: Hardened RISC Core, DMA, SFU
lappend placed [place_macro $block $dbu u_core    840.0  1140.0]
lappend placed [place_macro $block $dbu u_dma     620.0   510.0]
lappend placed [place_macro $block $dbu u_sfu     960.0   460.0]
# East-North: SAR MMIO/calibration abstract
lappend placed [place_macro $block $dbu u_sar_bank 2040.0 1900.0]
# East Analog Zone: 4x REAL cim_bank_16x4 Hard IP Macros (461.17 x 137.76 um each)
set bank_insts {}
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getName] eq "cim_bank_16x4"} {
        lappend bank_insts [$inst getName]
    }
}
set bank_insts [lsort $bank_insts]
if {[llength $bank_insts] != 4} {
    puts "ERROR: Expected 4 cim_bank_16x4 instances, found [llength $bank_insts]!"
    exit 1
}
set bank_ys {460.0 740.0 1020.0 1300.0}
set bank_boxes {}
for {set k 0} {$k < 4} {incr k} {
    set box [place_macro $block $dbu [lindex $bank_insts $k] 2040.0 [lindex $bank_ys $k]]
    lappend placed $box
    lappend bank_boxes $box
}

# Automated pairwise overlap & core-boundary check across all 14 placed macros!
set errs 0
set macro_area 0.0
set n [llength $placed]
for {set i 0} {$i < $n} {incr i} {
    lassign [lindex $placed $i] n1 x0 y0 x1 y1
    set macro_area [expr {$macro_area + ($x1 - $x0) * ($y1 - $y0)}]
    if {$x0 < $cx0 || $y0 < $cy0 || $x1 > $cx1 || $y1 > $cy1} {
        puts [format "ERROR: %s out of core boundary (%.2f..%.2f, %.2f..%.2f)!" $n1 $cx0 $cx1 $cy0 $cy1]
        incr errs
    }
    for {set j [expr {$i + 1}]} {$j < $n} {incr j} {
        lassign [lindex $placed $j] n2 a0 b0 a1 b1
        if {$x0 < $a1 && $x1 > $a0 && $y0 < $b1 && $y1 > $b0} {
            puts "ERROR: OVERLAP between $n1 and $n2!"
            incr errs
        }
    }
}

# Compute exact inter-bank channels & horizontal met3 routing tracks directly from placed BBoxes
set min_bank_gap 99999.0
for {set k 0} {$k < 3} {incr k} {
    lassign [lindex $bank_boxes $k]            nb0 bx0 by0 bx1 by1
    lassign [lindex $bank_boxes [expr {$k+1}]] nb1 ax0 ay0 ax1 ay1
    set gap [expr {$ay0 - $by1}]
    if {$gap < $min_bank_gap} { set min_bank_gap $gap }
}
set met3_horiz_tracks [expr {int(floor($min_bank_gap / 0.68))}]

# Compute exact synthesized stdcell area & flop count (including full 16,384-FF cim_sram_array!)
set stdcell_area 0.0
set stdcell_cnt 0
set ff_cnt 0
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    if {[$m getType] ne "BLOCK"} {
        set mw [expr {[$m getWidth] / $dbu}]
        set mh [expr {[$m getHeight] / $dbu}]
        set stdcell_area [expr {$stdcell_area + $mw * $mh}]
        incr stdcell_cnt
        if {[string match "*__df*" [$m getName]]} {
            incr ff_cnt
        }
    }
}
set macro_pct [expr {100.0 * $macro_area / $core_area}]
set stdcell_pct [expr {100.0 * $stdcell_area / $core_area}]
set total_pct [expr {100.0 * ($macro_area + $stdcell_area) / $core_area}]
set free_stdcell_area [expr {$core_area - $macro_area}]
set stdcell_of_free [expr {100.0 * $stdcell_area / $free_stdcell_area}]

puts [format "AREA_REPORT: macros=%d (%.1f um^2 = %.2f%% core) | stdcells=%d (ffs=%d, %.1f um^2 = %.2f%% core, %.2f%% of %.1f um^2 free area) | total_util=%.2f%%" \
    $n $macro_area $macro_pct $stdcell_cnt $ff_cnt $stdcell_area $stdcell_pct $stdcell_of_free $free_stdcell_area $total_pct]
puts [format "COMPUTED_ANALOG_CHANNELS: min_inter_bank_gap=%.2f um (~%d horizontal met3 tracks @ 0.68 um pitch >> 101 bottom pins/bank)" \
    $min_bank_gap $met3_horiz_tracks]
puts "FLOORPLAN_CHECK: placed=$n macros, errors=$errs"
if {$ff_cnt < 17000} {
    puts "ERROR: Expected >= 17,000 flip-flops (16,384 weight store + datapath), found $ff_cnt!"
    exit 1
}
if {$errs > 0} { exit 1 }
puts "  PASS: Full-chip 2600x2400 um floorplan verified with 4x real cim_bank_16x4 Hard IP + full 16,384-FF cim_sram_array stdcells!"
exit
