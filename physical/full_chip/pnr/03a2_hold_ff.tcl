# =============================================================================
# Stage 3a2: Post-GRT min_ff Hold Closure + Clock-Chain Cleanup (CLKFIX 18->6)
#            1. Single-corner min_ff (with apply_sky130_min_rc & apply_openram_ff_derate)
#            2. Idempotent CLKFIX: replaces 18 serial drv_* buffers on two dig_clk
#               branches with 6 balanced clkbuf_16 buffers, then runs DPL + GRT
#            3. Closes FF hold >= 0.14 ns while keeping OpenRAM pins protected
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Single-corner min_ff libraries (SFU v10)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/min_ff_n40C_1v95/cim_risc_core__min_ff_n40C_1v95.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/min_ff_n40C_1v95/tpu_dma_2d__min_ff_n40C_1v95.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/min_ff_n40C_1v95/tpu_sfu__min_ff_n40C_1v95.lib
read_liberty $CIM/lib/cim_bank_16x4_ff_n40C_1v95.lib

read_db $WORK/03_grt.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]

set_dont_use {
    sky130_fd_sc_hd__lpflow_*
    sky130_fd_sc_hd__probe_p_*
    sky130_fd_sc_hd__probec_p_*
    sky130_fd_sc_hd__clkdlybuf*
    sky130_fd_sc_hd__dlygate*
    sky130_fd_sc_hd__dlymetal*
    sky130_fd_sc_hd__*_0
    sky130_fd_sc_hd__buf_1
    sky130_fd_sc_hd__clkbuf_1
    sky130_fd_sc_hd__nor4_1   sky130_fd_sc_hd__nor4_2
    sky130_fd_sc_hd__nor4b_1  sky130_fd_sc_hd__nor4b_2
    sky130_fd_sc_hd__nor4bb_1 sky130_fd_sc_hd__nor4bb_2
    sky130_fd_sc_hd__nor3_1   sky130_fd_sc_hd__nor3b_1
    sky130_fd_sc_hd__o21ai_1  sky130_fd_sc_hd__o22ai_1  sky130_fd_sc_hd__a22oi_1
    sky130_fd_sc_hd__a21boi_1 sky130_fd_sc_hd__o2bb2ai_1
    sky130_fd_sc_hd__a211oi_1 sky130_fd_sc_hd__o211ai_1 sky130_fd_sc_hd__o2111ai_2
    sky130_fd_sc_hd__o31ai_1  sky130_fd_sc_hd__o311ai_1 sky130_fd_sc_hd__o41ai_1
    sky130_fd_sc_hd__a21oi_1  sky130_fd_sc_hd__a31oi_1  sky130_fd_sc_hd__o21bai_1 sky130_fd_sc_hd__a2bb2oi_1
    sky130_fd_sc_hd__a311oi_1 sky130_fd_sc_hd__o2111a_1
    sky130_fd_sc_hd__a2111oi_1 sky130_fd_sc_hd__a2111oi_2
    sky130_fd_sc_hd__o2111ai_1 sky130_fd_sc_hd__a41oi_1 sky130_fd_sc_hd__a41o_1
    sky130_fd_sc_hd__a2111o_1 sky130_fd_sc_hd__or4_1
    sky130_fd_sc_hd__nand4_1  sky130_fd_sc_hd__nand4b_1 sky130_fd_sc_hd__nand4bb_1
    sky130_fd_sc_hd__and4_1   sky130_fd_sc_hd__and4b_1  sky130_fd_sc_hd__and4bb_1
}
foreach pat {*u_pre_root_buf*} {
    set c [get_cells -hier -quiet $pat]
    if {[llength $c] > 0} { set_dont_touch $c }
}

# 2. Calibrated min RC & min_ff OpenRAM PVT derating
source $PNR/pnr_rc_cal.tcl
apply_sky130_min_rc
source $PNR/openram_derate.tcl
apply_openram_ff_derate

proc check_bay_overlaps {} {
    set block [[[ord::get_db] getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set bay_ov 0
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
        set bb [$inst getBBox]
        set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
        set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
        if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} { incr bay_ov }
    }
    return $bay_ov
}

proc find_gcell_idx {coords val} {
    set n [llength $coords]
    for {set i 0} {$i < $n - 2} {incr i} {
        if {$val < [lindex $coords [expr {$i + 1}]]} { return $i }
    }
    return [expr {$n - 2}]
}

proc tighten_detoured_openram_guides {} {
    set db [ord::get_db]
    set tech [$db getTech]
    set block [[$db getChip] getBlock]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set grid [$block getGCellGrid]
    set gx_list [$grid getGridX]
    set gy_list [$grid getGridY]
    set l_met4 [$tech findLayer met4]
    set l_met3 [$tech findLayer met3]
    set l_met2 [$tech findLayer met2]
    set l_met1 [$tech findLayer met1]
    set l_li1  [$tech findLayer li1]

    set tightened 0
    foreach m {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1} {
        set minst [$block findInst $m]
        if {$minst eq "NULL"} { continue }
        for {set b 0} {$b < 32} {incr b} {
            set it [$minst findITerm "dout1\[$b\]"]
            set dbn [$it getNet]
            if {$dbn eq "NULL"} { continue }
            set loads {}
            foreach lit [$dbn getITerms] {
                if {[$lit isInputSignal]} { lappend loads $lit }
            }
            if {[llength $loads] != 1} { continue }
            set lit0 [lindex $loads 0]
            set pbb [$it getBBox]
            set lbb [$lit0 getBBox]
            set px [expr {int(round(([$pbb xMin] + [$pbb xMax]) / 2.0))}]
            set py [expr {int(round(([$pbb yMin] + [$pbb yMax]) / 2.0))}]
            set bx [expr {int(round(([$lbb xMin] + [$lbb xMax]) / 2.0))}]
            set by [expr {int(round(([$lbb yMin] + [$lbb yMax]) / 2.0))}]
            if {(abs($bx - $px) + abs($by - $py)) > (35.0 * $dbu)} { continue }

            set gx0 2000000000; set gx1 -2000000000
            foreach gd [$dbn getGuides] {
                set gb [$gd getBox]
                if {[$gb xMin] < $gx0} { set gx0 [$gb xMin] }
                if {[$gb xMax] > $gx1} { set gx1 [$gb xMax] }
            }
            if {($gx1 - $gx0) <= (30.0 * $dbu)} { continue }

            set pgx [find_gcell_idx $gx_list $px]
            set pgy [find_gcell_idx $gy_list $py]
            set bgx [find_gcell_idx $gx_list $bx]
            set bgy [find_gcell_idx $gy_list $by]
            set p0x [lindex $gx_list $pgx]; set p1x [lindex $gx_list [expr {$pgx + 1}]]
            set p0y [lindex $gy_list $pgy]; set p1y [lindex $gy_list [expr {$pgy + 1}]]
            set b0x [lindex $gx_list $bgx]; set b1x [lindex $gx_list [expr {$bgx + 1}]]
            set b0y [lindex $gy_list $bgy]; set b1y [lindex $gy_list [expr {$bgy + 1}]]
            set vy0 [expr {min($p0y, $b0y)}]
            set vy1 [expr {max($p1y, $b1y)}]

            $dbn clearGuides
            set r4 [odb::new_Rect $p0x $vy0 $p1x $vy1]
            set g4 [odb::dbGuide_create $dbn $l_met4 $l_met3 $r4 0]
            $g4 setIsConnectedToTerm 1
            odb::delete_Rect $r4

            if {$pgx != $bgx} {
                set hx0 [expr {min($p0x, $b0x)}]
                set hx1 [expr {max($p1x, $b1x)}]
                set rh [odb::new_Rect $hx0 $b0y $hx1 $b1y]
                odb::dbGuide_create $dbn $l_met3 $l_met3 $rh 0
                odb::delete_Rect $rh
            }
            foreach {lay vlay conn} [list $l_met3 $l_met2 0 $l_met2 $l_met1 0 $l_met1 $l_met1 0 $l_li1 $l_met1 1] {
                set rb [odb::new_Rect $b0x $b0y $b1x $b1y]
                set gb [odb::dbGuide_create $dbn $lay $vlay $rb 0]
                if {$conn} { $gb setIsConnectedToTerm 1 }
                odb::delete_Rect $rb
            }
            incr tightened
        }
    }
    puts "TIGHTENED_DETOURED_OPENRAM_GUIDES: $tightened"
    return $tightened
}

proc apply_clean_padding {} {
    set_placement_padding -global -left 1 -right 1
    set_placement_padding -masters {
        sky130_fd_sc_hd__buf_2 sky130_fd_sc_hd__mux2_1 sky130_fd_sc_hd__mux2_2
        sky130_fd_sc_hd__mux2i_1 sky130_fd_sc_hd__a32oi_1 sky130_fd_sc_hd__a22o_1
        sky130_fd_sc_hd__a221oi_1 sky130_fd_sc_hd__a221oi_2
    } -left 2 -right 2
    set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
}

proc run_clean_dpl_grt {work_dir} {
    global_connect
    apply_clean_padding
    detailed_placement
    check_placement -verbose

    set_routing_layers -signal met1-met4 -clock met2-met4
    set_macro_extension 0
    set_global_routing_layer_adjustment met1 0.15
    set_global_routing_layer_adjustment met2 0.04
    set_global_routing_layer_adjustment met3 0.00
    set_global_routing_layer_adjustment met4 0.00
    catch {est::set_parasitics_src "placement"}
    catch {grt::clear_route_guides}
    global_route -congestion_iterations 80 -congestion_report_file $work_dir/grt_congestion.rpt -verbose
    tighten_detoured_openram_guides
}

set check_only [expr {[info exists ::env(CHECK_ONLY)] && $::env(CHECK_ONLY) eq "1"}]
set db    [ord::get_db]
set block [[$db getChip] getBlock]
set dbu   [expr {double([$block getDbUnitsPerMicron])}]

# -----------------------------------------------------------------------------
# Pass 1: Idempotent 18 -> 6 dig_clk chain cleanup (if drv_grt_a_b72 exists)
# -----------------------------------------------------------------------------
if {[$block findInst "drv_grt_a_b72"] ne "NULL"} {
    if {$check_only} {
        puts "ERROR: CHECK_ONLY=1 failed because legacy drv_grt_a_b72 clock chain still exists!"
        exit 1
    }
    puts "=== APPLYING IDEMPOTENT 18 -> 6 CLOCK-CHAIN FIX (CLKFIX) ==="

    set c1_insts {drv_grt_a_b72 drv_drv_w2_1_b10 drv_drv_w2_2_b9 drv_drv_w2_3_b8 drv_drv_post_align_b4 drv_drv_post_t_b7 drv_drv_tail1_b5 drv_drv_tail2_b9 drv_drv_tail1_b11 drv_drv_tail2_b12 drv_drv_tail_s2_b1 drv_drv_tail_s2_b5 drv_drv_tail_s3_b2}
    set c1_nets  {drv_grt_a_n72 drv_drv_w2_1_n10 drv_drv_w2_2_n9 drv_drv_w2_3_n8 drv_drv_post_align_n4 drv_drv_post_t_n7 drv_drv_tail1_n5 drv_drv_tail2_n9 drv_drv_tail1_n11 drv_drv_tail2_n12 drv_drv_tail_s2_n1 drv_drv_tail_s2_n5 drv_drv_tail_s3_n2}
    set c2_insts {drv_drv_w2_1_b5 drv_drv_w2_2_b8 drv_drv_tail2_b4 drv_drv_tail1_b9 drv_drv_tail_s1_b2}
    set c2_nets  {drv_drv_w2_1_n5 drv_drv_w2_2_n8 drv_drv_tail2_n4 drv_drv_tail1_n9 drv_drv_tail_s1_n2}

    foreach iname [concat $c1_insts $c2_insts] {
        set inst [$block findInst $iname]
        if {$inst ne "NULL"} {
            foreach it [$inst getITerms] {
                if {[$it getNet] ne "NULL"} { odb::dbITerm_disconnect $it }
            }
            odb::dbInst_destroy $inst
        }
    }
    foreach nname [concat $c1_nets $c2_nets] {
        set net [$block findNet $nname]
        if {$net ne "NULL"} {
            foreach it [$net getITerms] { odb::dbITerm_disconnect $it }
            odb::dbNet_destroy $net
        }
    }

    set clkbuf16 [$db findMaster "sky130_fd_sc_hd__clkbuf_16"]
    if {$clkbuf16 eq "NULL"} {
        puts "ERROR: sky130_fd_sc_hd__clkbuf_16 master not found in DB!"
        exit 1
    }

    proc add_clkfix_buf {block db clkbuf16 dbu name x_um y_um in_net_name out_net_name sink_specs} {
        set in_net [$block findNet $in_net_name]
        if {$in_net eq "NULL"} {
            error "Input clock net $in_net_name not found!"
        }
        set out_net [$block findNet $out_net_name]
        if {$out_net eq "NULL"} {
            set out_net [odb::dbNet_create $block $out_net_name]
        }
        $out_net setSigType CLOCK
        set inst [odb::dbInst_create $block $clkbuf16 $name]
        $inst setLocation [expr {int(round($x_um * $dbu))}] [expr {int(round($y_um * $dbu))}]
        $inst setPlacementStatus PLACED
        odb::dbITerm_connect [$inst findITerm A] $in_net
        odb::dbITerm_connect [$inst findITerm X] $out_net
        foreach sspec $sink_specs {
            lassign [split $sspec /] sinst spin
            set si [$block findInst $sinst]
            set sit [$si findITerm $spin]
            if {[$sit getNet] ne "NULL"} { odb::dbITerm_disconnect $sit }
            odb::dbITerm_connect $sit $out_net
        }
    }

    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_l1a  1780.0 1350.0 clknet_1_1_0_dig_clk  clkfix_l1a_n  {}
    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_l1b  2060.0 1700.0 clkfix_l1a_n          clkfix_l1b_n  {clkbuf_leaf_1_dig_clk/A}
    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_l2   1820.0 1090.0 clknet_1_1_0_dig_clk  clkfix_l2_n   {clkbuf_leaf_2_dig_clk/A}
    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_l3   1450.0  520.0 clknet_1_1_0_dig_clk  clkfix_l3_n   {clkbuf_leaf_3_dig_clk/A}
    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_dma  1100.0  120.0 clknet_leaf_3_dig_clk clkfix_dma_n  {u_dma/clk}
    add_clkfix_buf $block $db $clkbuf16 $dbu clkfix_sram 1720.0  150.0 clknet_leaf_3_dig_clk clkfix_sram_n {u_dmem_b1/clk0 u_spad1/clk1}

    puts "CLKFIX_18_TO_6_APPLIED"
    run_clean_dpl_grt $WORK

    estimate_parasitics -global_routing
    set hold_ff [sta::worst_slack -min]
    set bay_ov [check_bay_overlaps]
    puts [format "STAGE3A2_POST_CLKFIX: hold_ff=%.4f ns bay_ov=%d" $hold_ff $bay_ov]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a2 CLKFIX placed cells inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $WORK/03_grt.odb
    puts "STAGE3A2_CLKFIX_SAVED_03_GRT_ODB"
    exit 0
}

# -----------------------------------------------------------------------------
# Pass 2+: Measure min_ff hold & run repair_timing if hold < 0.14 ns
# -----------------------------------------------------------------------------
estimate_parasitics -global_routing
set hold_ff [sta::worst_slack -min]
set cap_v [sta::max_capacitance_violation_count]
set fan_v [sta::max_fanout_violation_count]
set bay_ov [check_bay_overlaps]
puts [format "STAGE3A2_FF_HOLD_PRE: hold_ff=%.4f ns cap_v=%d fan_v=%d bay_ov=%d" \
    $hold_ff $cap_v $fan_v $bay_ov]

if {!$check_only && [$block findInst "drv_grt_a_b72"] eq "NULL" && [$block findInst "drv_addr_fix_b0"] eq "NULL" && $hold_ff >= 0.14} {
    puts "=== APPLYING IDEMPOTENT INCREMENTAL ADDR1[1] SPLIT (drv_addr_fix_b0) ==="
    set_routing_layers -signal met1-met4 -clock met2-met4
    set_macro_extension 0
    set_global_routing_layer_adjustment met1 0.15
    set_global_routing_layer_adjustment met2 0.04
    set_global_routing_layer_adjustment met3 0.00
    set_global_routing_layer_adjustment met4 0.00
    global_route -start_incremental

    set buf8 [$db findMaster "sky130_fd_sc_hd__buf_8"]
    set dm1 [$block findInst u_dmem_b1]
    set pin [$dm1 findITerm {addr1[1]}]
    set net [$pin getNet]
    set nnet [odb::dbNet_create $block drv_addr_fix_n0]
    set binst [odb::dbInst_create $block $buf8 drv_addr_fix_b0]
    $binst setLocation [expr {int(round(2150.0 * $dbu))}] [expr {int(round(512.0 * $dbu))}]
    $binst setPlacementStatus PLACED
    odb::dbITerm_disconnect $pin
    odb::dbITerm_connect [$binst findITerm A] $net
    odb::dbITerm_connect [$binst findITerm X] $nnet
    odb::dbITerm_connect $pin $nnet

    global_connect
    apply_clean_padding
    detailed_placement
    check_placement -verbose

    global_route -end_incremental -congestion_iterations 40 -allow_congestion -congestion_report_file $WORK/grt_congestion.rpt -verbose
    tighten_detoured_openram_guides

    set bay_ov [check_bay_overlaps]
    if {$bay_ov > 0} {
        puts "ERROR: Stage 3a2 drv_addr_fix_b0 placed inside North Analog Bay ($bay_ov)!"
        exit 1
    }
    write_db $WORK/03_grt.odb
    puts "STAGE3A2_ADDR_FIX_SAVED_03_GRT_ODB"
    exit 0
}

if {$hold_ff >= 0.14 && $cap_v == 0 && $fan_v == 0 && $bay_ov == 0} {
    puts [format "STAGE3A2_FF_HOLD_FINAL: %.4f ns" $hold_ff]
    puts "STAGE3A2_BAY_CELL_OVERLAPS: $bay_ov"
    puts "STAGE3A2_CONVERGED=1"
    puts "PNR_STAGE3A2_HOLD_FF PASSED!"
    exit 0
}

if {$check_only} {
    report_checks -path_delay min -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5
    puts "ERROR: Stage 3a2 min_ff hold/DRV/bay gate failed (hold_ff=$hold_ff cap_v=$cap_v fan_v=$fan_v bay_ov=$bay_ov)!"
    exit 1
}

report_checks -path_delay min -fields {slew cap input_pins} -digits 4 -endpoint_path_count 5

puts "=== RUNNING STAGE 3A2 MIN_FF HOLD CLOSURE PASS ==="
set rams [get_cells {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1}]
set oram_pins [get_pins -of_objects $rams -filter {name =~ addr* || name =~ wmask* || name =~ dout*}]
set oram_nets [get_nets -of_objects $oram_pins]
set clkfix_cells [get_cells -hier -quiet clkfix_*]
set_dont_touch $oram_nets
if {[llength $clkfix_cells] > 0} { set_dont_touch $clkfix_cells }

set_max_transition 1.15 [current_design]
repair_timing -hold -hold_margin 0.16 -max_buffer_percent 15

if {[llength $clkfix_cells] > 0} { unset_dont_touch $clkfix_cells }
unset_dont_touch $oram_nets

run_clean_dpl_grt $WORK

set bay_ov [check_bay_overlaps]
puts "STAGE3A2_BAY_CELL_OVERLAPS: $bay_ov"
if {$bay_ov > 0} {
    puts "ERROR: Stage 3a2 hold repair placed cells inside North Analog Bay ($bay_ov)!"
    exit 1
}

estimate_parasitics -global_routing
set hold_post [sta::worst_slack -min]
puts [format "STAGE3A2_FF_HOLD_POST: %.4f ns" $hold_post]
write_db $WORK/03_grt.odb
puts "STAGE3A2_HOLD_PASS_SAVED_03_GRT_ODB"
exit 0
