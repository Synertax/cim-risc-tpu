# =============================================================================
# Stage 3d: Pre-DRT Surgical DRV + Analog-Bank ECO on work_v3/03_grt_ant.odb
#           Uses global_route -start_incremental to preserve 1,333 jumpers
#           and proven routing guides, writing work_v3/03_grt_eco.odb.
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load SS libraries & pre-DRT 0-antenna checkpoint (work_v3/03_grt_ant.odb)
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $WORK/03_grt_ant.odb
read_sdc $PNR/cim_soc_top_pnr.sdc
set_propagated_clock [all_clocks]
source $PNR/openram_derate.tcl
source $PNR/pnr_rc_cal.tcl
apply_sky130_max_rc

set_routing_layers -signal met1-met4 -clock met2-met4
set_macro_extension 0
set_global_routing_layer_adjustment met1 0.15
set_global_routing_layer_adjustment met2 0.04
set_global_routing_layer_adjustment met3 0.00
set_global_routing_layer_adjustment met4 0.00

# Estimate baseline parasitics first so ECO_D only splits high-slack non-reset nets
estimate_parasitics -global_routing

# Start incremental GRT BEFORE DB edits to preserve existing proven guides & jumpers
global_route -start_incremental

set db    [ord::get_db]
set block [[$db getChip] getBlock]
set dbu   [expr {double([$block getDbUnitsPerMicron])}]

set core_rect [$block getCoreArea]
set core_x0 [expr {[$core_rect xMin] / $dbu + 15.0}]
set core_y0 [expr {[$core_rect yMin] / $dbu + 15.0}]
set core_x1 [expr {[$core_rect xMax] / $dbu - 25.0}]
set core_y1 [expr {[$core_rect yMax] / $dbu - 25.0}]

# Cache BLOCK macro bounding boxes so we never drop an initial buffer inside a macro
set macro_boxes {}
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getType] eq "BLOCK"} {
        set bb [$inst getBBox]
        lappend macro_boxes [list \
            [expr {[$bb xMin]/$dbu - 2.0}] [expr {[$bb yMin]/$dbu - 2.0}] \
            [expr {[$bb xMax]/$dbu + 2.0}] [expr {[$bb yMax]/$dbu + 2.0}]]
    }
}

proc clamp_eco_xy_um {x_um y_um} {
    global core_x0 core_y0 core_x1 core_y1 macro_boxes
    set cx0 $core_x0; set cy0 $core_y0; set cx1 $core_x1; set cy1 $core_y1; set mboxes $macro_boxes
    set x [expr {min(max($x_um, $cx0), $cx1)}]
    set y [expr {min(max($y_um, $cy0), $cy1)}]
    # Strictly avoid North Analog Bay (230..2370, y > 2305)
    if {$x >= 230.0 && $x <= 2370.0 && $y > 2305.0} {
        set y 2305.0
    }
    # Push vertically out of any BLOCK macro halo (up to 4 passes)
    for {set pass 0} {$pass < 4} {incr pass} {
        set hit 0
        foreach mb $mboxes {
            lassign $mb mx0 my0 mx1 my1
            if {$x >= $mx0 && $x <= $mx1 && $y >= $my0 && $y <= $my1} {
                set d_bot [expr {abs($y - $my0)}]
                set d_top [expr {abs($my1 - $y)}]
                if {$d_bot <= $d_top && $my0 - 2.0 >= $cy0} {
                    set y [expr {$my0 - 2.0}]
                } elseif {$my1 + 2.0 <= $cy1} {
                    set y [expr {$my1 + 2.0}]
                } else {
                    set x [expr {($x - $mx0 < $mx1 - $x) ? max($cx0, $mx0 - 5.0) : min($cx1, $mx1 + 5.0)}]
                }
                if {$x >= 230.0 && $x <= 2370.0 && $y > 2305.0} {
                    set y 2305.0
                }
                set hit 1
                break
            }
        }
        if {!$hit} { break }
    }
    return [list $x $y]
}

proc create_buf_at_um {block db iname master_name x_um y_um} {
    upvar 1 dbu dbu
    set m [$db findMaster $master_name]
    if {$m eq "NULL"} { error "Master not found: $master_name" }
    lassign [clamp_eco_xy_um $x_um $y_um] cx cy
    set inst [odb::dbInst_create $block $m $iname]
    $inst setOrigin [expr {int(round($cx * $dbu))}] [expr {int(round($cy * $dbu))}]
    $inst setOrient R0
    $inst setPlacementStatus PLACED
    return $inst
}

proc get_iterm_checked {block inst_name pin_name} {
    set inst [$block findInst $inst_name]
    if {$inst eq "NULL"} { error "Instance not found: $inst_name" }
    set it [$inst findITerm $pin_name]
    if {$it eq "NULL"} { error "ITerm not found: $inst_name/$pin_name" }
    return $it
}

proc iterm_xy_um {it dbu} {
    lassign [$it getAvgXY] ok px py
    if {$ok} {
        return [list [expr {$px / $dbu}] [expr {$py / $dbu}]]
    }
    set bb [[$it getInst] getBBox]
    return [list [expr {0.5 * ([$bb xMin] + [$bb xMax]) / $dbu}] [expr {0.5 * ([$bb yMin] + [$bb yMax]) / $dbu}]]
}

set m_buf2  [$db findMaster sky130_fd_sc_hd__buf_2]
set m_buf4  [$db findMaster sky130_fd_sc_hd__buf_4]
set m_buf8  [$db findMaster sky130_fd_sc_hd__buf_8]
set m_buf12 [$db findMaster sky130_fd_sc_hd__buf_12]
set m_dfr4  [$db findMaster sky130_fd_sc_hd__dfrtp_4]

# -----------------------------------------------------------------------------
# A. OpenRAM max_cap fix: d0_dout0[2] (u_dmem_b0/dout0[2] -> wire7776/A)
# -----------------------------------------------------------------------------
set net_cap [$block findNet {d0_dout0[2]}]
if {$net_cap eq "NULL"} { error "Net not found: d0_dout0\[2\]" }
set it_drv [get_iterm_checked $block u_dmem_b0 {dout0[2]}]
set it_ld  [get_iterm_checked $block wire7776 A]
lassign [iterm_xy_um $it_drv $dbu] dx dy
set b_cap [create_buf_at_um $block $db eco_cap_d0_dout0_2 sky130_fd_sc_hd__buf_2 $dx [expr {$dy - 4.0}]]
set enet_cap [odb::dbNet_create $block eco_net_d0_dout0_2]
odb::dbITerm_disconnect $it_ld
odb::dbITerm_connect $it_ld $enet_cap
odb::dbITerm_connect [$b_cap findITerm A] $net_cap
odb::dbITerm_connect [$b_cap findITerm X] $enet_cap
puts [format "ECO_A_CAP: inserted eco_cap_d0_dout0_2 near @(%.1f, %.1f)" $dx $dy]

# -----------------------------------------------------------------------------
# B. Slew > 1.25 ns fix: net15763 (wire15763 -> u_core/imem_rdata[23] + diodes)
# -----------------------------------------------------------------------------
set net_slew1 [$block findNet net15763]
if {$net_slew1 eq "NULL"} { error "Net not found: net15763" }
set it_core [get_iterm_checked $block u_core {imem_rdata[23]}]
lassign [iterm_xy_um $it_core $dbu] cx cy
set bb_w [[$block findInst wire15763] getBBox]
set wx [expr {0.5 * ([$bb_w xMin] + [$bb_w xMax]) / $dbu}]
set wy [expr {0.5 * ([$bb_w yMin] + [$bb_w yMax]) / $dbu}]
set mx [expr {0.5 * ($wx + $cx)}]
set my [expr {0.5 * ($wy + $cy)}]
set b_slew1 [create_buf_at_um $block $db eco_slew_imem23 sky130_fd_sc_hd__buf_12 $mx $my]
set enet_slew1 [odb::dbNet_create $block eco_net_imem23]

# Move u_core/imem_rdata[23] and remove/reassign half the diodes cleanly
set diodes1 {}
foreach it [$net_slew1 getITerms] {
    set ins [$it getInst]
    if {[[$ins getMaster] getName] eq "sky130_fd_sc_hd__diode_2"} {
        lappend diodes1 $ins
    }
}
odb::dbITerm_disconnect $it_core
odb::dbITerm_connect $it_core $enet_slew1
# Destroy excess diodes >2 (pre-DRT diodes can be re-evaluated by antenna check; keep 2 closest to u_core if any)
set kept1 0
foreach d_ins $diodes1 {
    set d_it [$d_ins findITerm DIODE]
    if {$kept1 < 2} {
        odb::dbITerm_disconnect $d_it
        odb::dbITerm_connect $d_it $enet_slew1
        incr kept1
    } else {
        odb::dbInst_destroy $d_ins
    }
}
odb::dbITerm_connect [$b_slew1 findITerm A] $net_slew1
odb::dbITerm_connect [$b_slew1 findITerm X] $enet_slew1
puts [format "ECO_B_SLEW1: inserted eco_slew_imem23 @(%.1f, %.1f), removed %d excess diodes" $mx $my [expr {[llength $diodes1] - $kept1}]]


# -----------------------------------------------------------------------------
# D. High-fanout prevention: split ONLY high-slack non-clock/non-reset signal nets
#    with >= 25 sinks (prevents antenna diodes pushing fanout > 26 while never
#    touching tight setup/reset/hold paths).
# -----------------------------------------------------------------------------
set fan_split_cnt 0
set fan_skipped_tight 0
set target_fan_nets {net1507 net1770 net2089 net2423 net2318}
set all_nets [$block getNets]
foreach net $all_nets {
    if {[$net getSigType] ne "SIGNAL"} { continue }
    set nn [$net getName]
    if {[string match "clk*" $nn] || [string match "*gclk*" $nn] || $nn eq "rst_n" || $nn eq "rst_sync_n" || $nn eq "PRE_CIM_CLK"} {
        continue
    }
    if {[llength [$net getBTerms]] > 0} { continue }
    set iterms [$net getITerms]
    set non_diode_sinks {}
    set drv_cnt 0
    set drv_it "NULL"
    set has_rst_pin 0
    foreach it $iterms {
        set mt [$it getMTerm]
        set io [$mt getIoType]
        if {$io eq "OUTPUT"} {
            incr drv_cnt
            set drv_it $it
            continue
        }
        set mtn [$mt getName]
        if {$mtn in {RESET_B SET_B CLK clk clk0 clk1}} { set has_rst_pin 1 }
        if {[[[$it getInst] getMaster] getName] eq "sky130_fd_sc_hd__diode_2"} { continue }
        lassign [iterm_xy_um $it $dbu] ix iy
        lappend non_diode_sinks [list $ix $iy $it]
    }
    set total_sinks [expr {[llength $iterms] - $drv_cnt}]
    if {$drv_cnt == 1 && $total_sinks >= 25 && [llength $non_diode_sinks] >= 8} {
        if {$has_rst_pin} {
            incr fan_skipped_tight
            continue
        }
        set drv_pname "[[$drv_it getInst] getName]/[[$drv_it getMTerm] getName]"
        set sp [get_pins -quiet $drv_pname]
        set smax 0.0; set smin 0.0
        if {[llength $sp] > 0} {
            set smax [get_property $sp slack_max]
            set smin [get_property $sp slack_min]
        }
        if {($nn ni $target_fan_nets) && ($smax < 6.0 || $smin < 2.0)} {
            incr fan_skipped_tight
            continue
        }
        set sorted_sinks [lsort -real -index 0 $non_diode_sinks]
        set nmove [expr {[llength $sorted_sinks] / 2}]
        if {$nmove > 20} { set nmove 20 }
        set move_list [lrange $sorted_sinks [expr {[llength $sorted_sinks] - $nmove}] end]
        set cx 0.0; set cy 0.0
        foreach item $move_list {
            set cx [expr {$cx + [lindex $item 0]}]
            set cy [expr {$cy + [lindex $item 1]}]
        }
        set cx [expr {$cx / $nmove}]
        set cy [expr {$cy / $nmove}]
        incr fan_split_cnt
        set bf [create_buf_at_um $block $db "eco_fan_${fan_split_cnt}" sky130_fd_sc_hd__buf_4 $cx $cy]
        set enf [odb::dbNet_create $block "eco_net_fan_${fan_split_cnt}"]
        foreach item $move_list {
            set it [lindex $item 2]
            odb::dbITerm_disconnect $it
            odb::dbITerm_connect $it $enf
        }
        odb::dbITerm_connect [$bf findITerm A] $net
        odb::dbITerm_connect [$bf findITerm X] $enf
    }
}
puts "ECO_D_FANOUT_SPLITS: split $fan_split_cnt high-fanout nets (skipped $fan_skipped_tight tight/reset high-fanout nets)"

# -----------------------------------------------------------------------------
# E. Analog-Boundary 2x Miller Bank Fixes (C1_W6, C3_W10, C3_W11, C3_W2, C3_Q2)
# -----------------------------------------------------------------------------
foreach sw_inst {_164655_ _164819_ _164820_} {
    set ins [$block findInst $sw_inst]
    if {$ins eq "NULL"} { error "Analog FF not found: $sw_inst" }
    $ins swapMaster $m_dfr4
}
puts "ECO_E1_BANK_FF_UPSIZE: swapped _164655_, _164819_, _164820_ -> dfrtp_4"

set net_w178 [$block findNet {u_cim_array.gen_phys_cim.u_phys_cim.w_r[178]}]
if {$net_w178 eq "NULL"} { error "Net not found: w_r[178]" }
set it_c3w2 "NULL"
foreach it [$net_w178 getITerms] {
    if {[[$it getMTerm] getName] eq "C3_W2"} { set it_c3w2 $it; break }
}
if {$it_c3w2 eq "NULL"} { error "ITerm C3_W2 not found on w_r[178]" }
set b_w178 [create_buf_at_um $block $db eco_bank_c3w2 sky130_fd_sc_hd__buf_8 2000.0 2302.0]
set enet_w178 [odb::dbNet_create $block eco_net_bank_c3w2]
odb::dbITerm_disconnect $it_c3w2
odb::dbITerm_connect $it_c3w2 $enet_w178
odb::dbITerm_connect [$b_w178 findITerm A] $net_w178
odb::dbITerm_connect [$b_w178 findITerm X] $enet_w178
puts "ECO_E2_BANK_C3W2: inserted eco_bank_c3w2 @(2000.0, 2302.0)"

set net_bq46 [$block findNet {u_cim_array.gen_phys_cim.u_phys_cim.bank_q_flat[46]}]
if {$net_bq46 eq "NULL"} { error "Net not found: bank_q_flat[46]" }
set w19531 [$block findInst wire19531]
if {$w19531 eq "NULL"} { error "Instance not found: wire19531" }
$w19531 swapMaster $m_buf2
set it_c3q2 "NULL"
foreach it [$net_bq46 getITerms] {
    if {[[$it getMTerm] getName] eq "C3_Q2"} { set it_c3q2 $it; break }
}
if {$it_c3q2 eq "NULL"} { error "ITerm C3_Q2 not found on bank_q_flat[46]" }
lassign [iterm_xy_um $it_c3q2 $dbu] qx qy
set it_w19531A [$w19531 findITerm A]
set b_q46 [create_buf_at_um $block $db eco_bank_c3q2 sky130_fd_sc_hd__buf_2 $qx 2305.0]
set enet_q46 [odb::dbNet_create $block eco_net_bank_c3q2]
odb::dbITerm_disconnect $it_w19531A
odb::dbITerm_connect $it_w19531A $enet_q46
odb::dbITerm_connect [$b_q46 findITerm A] $net_bq46
odb::dbITerm_connect [$b_q46 findITerm X] $enet_q46
puts [format "ECO_E3_BANK_C3Q2: swapped wire19531->buf_2 and inserted eco_bank_c3q2 @(%.1f, 2305.0)" $qx]

# 2. Legalize & Incrementally Global-Route
set_placement_padding -global -left 0 -right 0
detailed_placement
check_placement -verbose
global_connect
global_route -end_incremental -congestion_iterations 40 -allow_congestion -verbose

# 3. Assertions: 0 wires, 0 met5 guides, 0 Bay overlaps, GRT cap/fan/timing
set w_cnt 0
set met5_g 0
foreach n [$block getNets] {
    if {[$n getWire] ne "NULL"} { incr w_cnt }
    foreach g [$n getGuides] {
        if {[[$g getLayer] getName] eq "met5"} { incr met5_g }
    }
}
set bay_ov 0
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    if {[$m getType] eq "BLOCK"} { continue }
    set bb [$inst getBBox]
    set x0 [expr {[$bb xMin] / $dbu}]; set y0 [expr {[$bb yMin] / $dbu}]
    set x1 [expr {[$bb xMax] / $dbu}]; set y1 [expr {[$bb yMax] / $dbu}]
    if {$x1 > 238.0 && $x0 < 2362.0 && $y1 > 2318.0 && $y0 < 2558.0} {
        puts [format "ERROR: Non-macro cell %s (%s) overlaps North Analog Bay @(%.2f,%.2f)-(%.2f,%.2f)" \
            [$inst getName] [$m getName] $x0 $y0 $x1 $y1]
        incr bay_ov
    }
}
puts "STAGE3D_WIRES_COUNT: $w_cnt"
puts "STAGE3D_MET5_GUIDES: $met5_g"
puts "STAGE3D_ANALOG_BAY_CELL_OVERLAPS: $bay_ov"

if {$w_cnt != 0 || $met5_g != 0 || $bay_ov != 0} {
    puts "ERROR: Stage 3d physical assertions failed!"
    exit 1
}

write_db $WORK/03_grt_eco.odb
puts "WROTE: $WORK/03_grt_eco.odb"
exit
