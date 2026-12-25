# =============================================================================
# Stage 1: Compact Caravel-Compatible Full-Chip Mixed-Signal Floorplan (2600 x 2600 um)
#          - 13 REAL Hardened GDS Macros placed cleanly around the perimeter
#          - TRUE SPLIT POWER DOMAINS:
#              * CORE   (VPWR / VGND) : Digital Core + 9 Digital/SRAM Macros
#              * ANALOG (AVDD / AVSS) : Isolated North Analog Bay + 4x cim_bank_16x4
#          - Hard digital placement blockage across North Analog Bay + guard moat
#          - Inter-bank AVDD/AVSS met4 feeders + dual-sided met5+via4 strapping
#            with 0 met5 OBS overlaps and 0 pairwise macro/halo overlaps
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

# 1. Load tech LEF, stdcell LEF, and ALL 13 REAL hardened macro LEFs (v10 SFU!)
read_lef $PDK/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef
read_lef $PDK/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef
read_lef $PDK/sky130_sram_macros/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef
read_lef $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lef/cim_risc_core.lef
read_lef $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lef/tpu_dma_2d.lef
read_lef $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lef/tpu_sfu.lef
read_lef $CIM/cim_bank_16x4.lef

# 2. Load SS corner timing libraries
read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

# 3. Link Stage-0 synthesized netlist & SDC
read_verilog $WORK/00_synth.nl.v
link_design cim_soc_top_pnr
read_sdc $PNR/cim_soc_top_pnr.sdc

# 4. Initialize 2600 x 2600 um (6.76 mm^2) full-chip die (core inset 40 um)
initialize_floorplan -die_area "0 0 2600 2600" -core_area "40 40 2560 2560" -site unithd

# Official Sky130A sky130_fd_sc_hd routing tracks
make_tracks li1  -x_offset 0.23 -x_pitch 0.46 -y_offset 0.17 -y_pitch 0.34
make_tracks met1 -x_offset 0.17 -x_pitch 0.34 -y_offset 0.17 -y_pitch 0.34
make_tracks met2 -x_offset 0.23 -x_pitch 0.46 -y_offset 0.23 -y_pitch 0.46
make_tracks met3 -x_offset 0.34 -x_pitch 0.68 -y_offset 0.34 -y_pitch 0.68
make_tracks met4 -x_offset 0.46 -x_pitch 0.92 -y_offset 0.46 -y_pitch 0.92
make_tracks met5 -x_offset 1.70 -x_pitch 3.40 -y_offset 1.70 -y_pitch 3.40

# 5. Place ALL 13 REAL hardened GDS macros around the perimeter
set db [ord::get_db]
set tech [$db getTech]
set block [[$db getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]

proc snap_place_macro {block dbu name x_um y_um} {
    set inst [$block findInst $name]
    if {$inst eq "NULL"} {
        puts "ERROR: Macro instance $name not found!"
        exit 1
    }
    set sx [expr {round($x_um / 0.46) * 0.46}]
    set sy [expr {round($y_um / 2.72) * 2.72}]
    $inst setOrigin [expr {int(round($sx * $dbu))}] [expr {int(round($sy * $dbu))}]
    $inst setOrient R0
    $inst setPlacementStatus FIRM
    set bb [$inst getBBox]
    puts [format "PLACED %-58s : (%.2f, %.2f) -> (%.2f, %.2f)" \
        $name [expr {[$bb xMin]/$dbu}] [expr {[$bb yMin]/$dbu}] [expr {[$bb xMax]/$dbu}] [expr {[$bb yMax]/$dbu}]]
}

# North Isolated Analog Bay (x=264..2336, y=2348..2534): 4x REAL cim_bank_16x4 Hard IP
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
set bank_xs {304.52 814.66 1324.80 1834.94}
for {set k 0} {$k < 4} {incr k} {
    snap_place_macro $block $dbu [lindex $bank_insts $k] [lindex $bank_xs $k] 2360.96
}

# East Perimeter (4x 2KB OpenRAM, 683.10 x 416.54 um)
snap_place_macro $block $dbu u_imem_b0 1857.02 1800.64
snap_place_macro $block $dbu u_imem_b1 1857.02 1226.72
snap_place_macro $block $dbu u_dmem_b0 1857.02  652.80
snap_place_macro $block $dbu u_dmem_b1 1857.02   78.88

# West Perimeter (core, SFU v10, spad0)
snap_place_macro $block $dbu u_core    59.80 1591.20
snap_place_macro $block $dbu u_sfu     59.80  845.92
snap_place_macro $block $dbu u_spad0   59.80   78.88

# South Perimeter (dma, spad1)
snap_place_macro $block $dbu u_dma    729.56   78.88
snap_place_macro $block $dbu u_spad1 1200.14   78.88

# Explicit pairwise macro overlap + 10 um halo clearance check across all 13 BLOCK instances
set macros {}
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getType] eq "BLOCK"} {
        set bb [$inst getBBox]
        lappend macros [list [$inst getName] [expr {[$bb xMin]/$dbu}] [expr {[$bb yMin]/$dbu}] [expr {[$bb xMax]/$dbu}] [expr {[$bb yMax]/$dbu}]]
    }
}
if {[llength $macros] != 13} {
    puts "ERROR: Expected 13 macro blocks, found [llength $macros]"
    exit 1
}
set macro_overlaps 0
for {set i 0} {$i < [llength $macros]} {incr i} {
    lassign [lindex $macros $i] n1 x10 y10 x11 y11
    for {set j [expr {$i + 1}]} {$j < [llength $macros]} {incr j} {
        lassign [lindex $macros $j] n2 x20 y20 x21 y21
        set dx [expr {max(0.0, max($x10 - $x21, $x20 - $x11))}]
        set dy [expr {max(0.0, max($y10 - $y21, $y20 - $y11))}]
        if {$dx < 10.0 && $dy < 10.0} {
            puts [format "ERROR: Macro pair %s vs %s violates 10 um halo/overlap (dx=%.2f dy=%.2f)!" $n1 $n2 $dx $dy]
            incr macro_overlaps
        }
    }
}
puts "PAIRWISE_MACRO_HALO_OVERLAPS: $macro_overlaps"
if {$macro_overlaps > 0} {
    exit 1
}

# 6. Cut stdcell rows around macros (10 um halo) AND isolate North Analog Bay (y > 2318.0)
cut_rows -halo_width_x 10.0 -halo_width_y 10.0

set analog_blk [odb::dbBlockage_create $block \
    [expr {int(round(238.0 * $dbu))}]  [expr {int(round(2318.0 * $dbu))}] \
    [expr {int(round(2362.0 * $dbu))}] [expr {int(round(2558.0 * $dbu))}]]
puts "CREATED_DIGITAL_PLACEMENT_BLOCKAGE_NORTH_ANALOG_BAY: (238.0, 2318.0) -> (2362.0, 2558.0)"

# Restore NW (x=40.02..224.02, 400 sites) and NE (x=2371.76..2559.44, 408 sites) corner row segments
set north_rows [dict create]
set to_destroy {}
foreach row [$block getRows] {
    set rbb [$row getBBox]
    set ry1 [expr {[$rbb yMax]/$dbu}]
    if {$ry1 > 2318.0} {
        set y0_db [$rbb yMin]
        if {![dict exists $north_rows $y0_db]} {
            dict set north_rows $y0_db [list [$row getOrient] [$row getSite] [$row getSpacing]]
        }
        lappend to_destroy $row
    }
}
foreach row $to_destroy {
    odb::dbRow_destroy $row
}
set nw_x0_db [expr {int(round(40.02 * $dbu))}]
set ne_x0_db [expr {int(round(2371.76 * $dbu))}]
set north_idx 0
foreach y0_db [lsort -integer [dict keys $north_rows]] {
    lassign [dict get $north_rows $y0_db] ori site spacing
    incr north_idx
    odb::dbRow_create $block "ROW_NORTH_${north_idx}_NW" $site $nw_x0_db $y0_db $ori "HORIZONTAL" 400 $spacing
    odb::dbRow_create $block "ROW_NORTH_${north_idx}_NE" $site $ne_x0_db $y0_db $ori "HORIZONTAL" 408 $spacing
}
puts "RESTORED_NORTH_CORNER_ROWS: count=${north_idx}x2 (NW x=40.02..224.02, NE x=2371.76..2559.44, max_y_db=[lindex [lsort -integer [dict keys $north_rows]] end])"

tapcell \
    -distance 13 \
    -tapcell_master sky130_fd_sc_hd__tapvpwrvgnd_1 \
    -endcap_master  sky130_fd_sc_hd__decap_3

# 7. Place top-level chip IO pins ONLY on open macro-free perimeter segments
place_pin -pin_name clk   -layer met2 -location {1105.0 0.0} -force_to_die_boundary
place_pin -pin_name rst_n -layer met2 -location {1115.0 0.0} -force_to_die_boundary
place_pins -hor_layers met3 -ver_layers met2 \
    -exclude top:230-2370 \
    -exclude left:0-485 \
    -exclude left:835-2225 \
    -exclude right:70-2225 \
    -exclude bottom:0-550 \
    -exclude bottom:720-1020 \
    -exclude bottom:1190-1690 \
    -exclude bottom:1845-2600

# 8. TRUE SPLIT-DOMAIN GLOBAL POWER/GROUND CONNECTIVITY
add_global_connection -net VPWR -pin_pattern {^VPWR$}  -power
add_global_connection -net VPWR -pin_pattern {^VPB$}   -power
add_global_connection -net VPWR -pin_pattern {^vccd1$} -power
add_global_connection -net VGND -pin_pattern {^VGND$}  -ground
add_global_connection -net VGND -pin_pattern {^VNB$}   -ground
add_global_connection -net VGND -pin_pattern {^vssd1$} -ground

add_global_connection -net AVDD -inst_pattern {.*u_bank$} -pin_pattern {^VDD$} -power
add_global_connection -net AVSS -inst_pattern {.*u_bank$} -pin_pattern {^VSS$} -ground
global_connect

set analog_reg [odb::dbRegion_create $block "ANALOG_BAY"]
odb::dbBox_create $analog_reg \
    [expr {int(round(264.0 * $dbu))}]  [expr {int(round(2348.0 * $dbu))}] \
    [expr {int(round(2336.0 * $dbu))}] [expr {int(round(2534.0 * $dbu))}]

set_voltage_domain -name CORE   -power VPWR -ground VGND
set_voltage_domain -name ANALOG -power AVDD -ground AVSS -region ANALOG_BAY

# 9. Full-Chip Digital PDN (CORE: VPWR/VGND)
define_pdn_grid -name core_grid -voltage_domains CORE
add_pdn_ring -grid core_grid -layers {met4 met5} -widths {3.2 3.2} -spacings {1.8 1.8} -core_offsets {6.0 6.0}
add_pdn_stripe -grid core_grid -layer met1 -width 0.48 -followpins
add_pdn_stripe -grid core_grid -layer met4 -width 1.60 -pitch 60.0 -offset 15.0 -spacing 2.0 -extend_to_core_ring
add_pdn_stripe -grid core_grid -layer met5 -width 1.60 -pitch 70.0 -offset 25.0 -spacing 2.0 -extend_to_core_ring
add_pdn_connect -grid core_grid -layers {met1 met4}
add_pdn_connect -grid core_grid -layers {met4 met5}

define_pdn_grid -macro -name digital_sram_grid -voltage_domains CORE \
    -instances {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1 u_core u_dma u_sfu} \
    -halo {5.0 5.0}
add_pdn_connect -grid digital_sram_grid -layers {met4 met5}

define_pdn_grid -name analog_grid -voltage_domains ANALOG
add_pdn_ring -grid analog_grid -layers {met4 met5} -widths {4.0 4.0} -spacings {2.0 2.0} -core_offsets {2.0 2.0}
add_pdn_connect -grid analog_grid -layers {met4 met5}

pdngen

# Ensure zero digital VPWR/VGND met4 stripes intrude into North ANALOG_BAY clearance zone (248..2352, 2332..2556)
foreach net_name {VPWR VGND} {
    set snet [$block findNet $net_name]
    set trimmed 0
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            if {[[$sbox getTechLayer] getName] ne "met4"} { continue }
            set sx0 [expr {[$sbox xMin]/$dbu}]
            set sy0 [expr {[$sbox yMin]/$dbu}]
            set sx1 [expr {[$sbox xMax]/$dbu}]
            set sy1 [expr {[$sbox yMax]/$dbu}]
            if {$sx1 > 248.0 && $sx0 < 2352.0 && $sy1 > 2332.0} {
                if {$sy0 < 2330.0} {
                    set x0_db [$sbox xMin]; set y0_db [$sbox yMin]; set x1_db [$sbox xMax]
                    odb::dbSBox_destroy $sbox
                    odb::dbSBox_create $swire [$tech findLayer met4] $x0_db $y0_db $x1_db [expr {int(round(2330.0*$dbu))}] STRIPE
                    incr trimmed
                } elseif {$sy0 >= 2332.0 && $sy0 < 2538.0} {
                    odb::dbSBox_destroy $sbox
                    incr trimmed
                }
            }
        }
    }
    if {$trimmed > 0} {
        puts "TRIMMED_DIGITAL_MET4_ABOVE_2330 $net_name: $trimmed segments"
    }
}

# 10. Inter-Bank Vertical AVDD/AVSS met4 Feeder Rails + Dual-Sided AVDD/AVSS met5+via4 Strapping
set l_met4 [$tech findLayer met4]
set l_met5 [$tech findLayer met5]
set l_via4 [$tech findLayer via4]

set via4_2x2 [odb::dbVia_create $block "CIM_ANALOG_VIA4_2x2"]
odb::dbBox_create $via4_2x2 $l_met4 [expr {int(-1.40*$dbu)}] [expr {int(-1.40*$dbu)}] [expr {int(1.40*$dbu)}] [expr {int(1.40*$dbu)}]
odb::dbBox_create $via4_2x2 $l_met5 [expr {int(-1.52*$dbu)}] [expr {int(-1.52*$dbu)}] [expr {int(1.52*$dbu)}] [expr {int(1.52*$dbu)}]
foreach vx {-0.80 0.80} {
    foreach vy {-0.80 0.80} {
        odb::dbBox_create $via4_2x2 $l_via4 \
            [expr {int(($vx-0.40)*$dbu)}] [expr {int(($vy-0.40)*$dbu)}] \
            [expr {int(($vx+0.40)*$dbu)}] [expr {int(($vy+0.40)*$dbu)}]
    }
}

proc find_north_south_analog_ring_met5 {block dbu net_name} {
    set snet [$block findNet $net_name]
    set south {}
    set north {}
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            if {[[$sbox getTechLayer] getName] ne "met5"} { continue }
            set sy0 [expr {[$sbox yMin]/$dbu}]
            set sy1 [expr {[$sbox yMax]/$dbu}]
            if {$sy0 >= 2334.0 && $sy1 <= 2348.0} { set south [list $sy0 $sy1] }
            if {$sy0 >= 2534.0 && $sy1 <= 2548.0} { set north [list $sy0 $sy1] }
        }
    }
    return [list $south $north]
}

array set ring_y {}
foreach net_name {AVDD AVSS} {
    set sn [find_north_south_analog_ring_met5 $block $dbu $net_name]
    if {[lindex $sn 0] eq "" || [lindex $sn 1] eq ""} {
        puts "ERROR: Could not locate South/North met5 ring for $net_name in ANALOG_BAY ($sn)!"
        exit 1
    }
    set ring_y($net_name) $sn
    puts "ANALOG_RING_MET5 $net_name: south=[lindex $sn 0] north=[lindex $sn 1]"
}

set bank_coords {}
foreach bname $bank_insts {
    set bbb [[$block findInst $bname] getBBox]
    lappend bank_coords [list [expr {[$bbb xMin]/$dbu}] [expr {[$bbb xMax]/$dbu}] $bname]
}
set bank_coords [lsort -real -index 0 $bank_coords]
set bank_insts {}
foreach bc $bank_coords { lappend bank_insts [lindex $bc 2] }

for {set g 0} {$g < 3} {incr g} {
    set left_x1  [lindex [lindex $bank_coords $g] 1]
    set right_x0 [lindex [lindex $bank_coords [expr {$g + 1}]] 0]
    set x_mid [expr {0.5 * ($left_x1 + $right_x0)}]
    foreach {net_name dx} {AVSS -6.0 AVDD +6.0} {
        set fx [expr {$x_mid + $dx}]
        set fx0 [expr {$fx - 2.0}]
        set fx1 [expr {$fx + 2.0}]
        set south [lindex $ring_y($net_name) 0]
        set north [lindex $ring_y($net_name) 1]
        set sy0 [lindex $south 0]; set sy_mid [expr {0.5 * ([lindex $south 0] + [lindex $south 1])}]
        set ny1 [lindex $north 1]; set ny_mid [expr {0.5 * ([lindex $north 0] + [lindex $north 1])}]
        set snet [$block findNet $net_name]
        set swire [odb::dbSWire_create $snet ROUTED]
        odb::dbSBox_create $swire $l_met4 \
            [expr {int(round($fx0*$dbu))}] [expr {int(round($sy0*$dbu))}] \
            [expr {int(round($fx1*$dbu))}] [expr {int(round($ny1*$dbu))}] STRIPE
        odb::dbSBox_create $swire $via4_2x2 [expr {int(round($fx*$dbu))}] [expr {int(round($sy_mid*$dbu))}] STRIPE
        odb::dbSBox_create $swire $via4_2x2 [expr {int(round($fx*$dbu))}] [expr {int(round($ny_mid*$dbu))}] STRIPE
        puts [format "ANALOG_FEEDER_GAP%d %-4s x=%.2f..%.2f y=%.2f..%.2f" $g $net_name $fx0 $fx1 $sy0 $ny1]
    }
}

proc find_analog_ring_met4 {block dbu net_name x_left x_right y_mid} {
    set snet [$block findNet $net_name]
    set best_west {}
    set best_east {}
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            if {[[$sbox getTechLayer] getName] ne "met4"} { continue }
            set sx0 [expr {[$sbox xMin]/$dbu}]
            set sy0 [expr {[$sbox yMin]/$dbu}]
            set sx1 [expr {[$sbox xMax]/$dbu}]
            set sy1 [expr {[$sbox yMax]/$dbu}]
            if {$sy0 > $y_mid - 2.0 || $sy1 < $y_mid + 2.0} { continue }
            if {$sx1 < $x_left - 0.5} {
                if {$best_west eq "" || $sx1 > [lindex $best_west 1]} { set best_west [list $sx0 $sx1] }
            }
            if {$sx0 > $x_right + 0.5} {
                if {$best_east eq "" || $sx0 < [lindex $best_east 0]} { set best_east [list $sx0 $sx1] }
            }
        }
    }
    return [list $best_west $best_east]
}

foreach bname $bank_insts {
    set binst [$block findInst $bname]
    set bbb [$binst getBBox]
    set bx0 [expr {[$bbb xMin]/$dbu}]
    set by0 [expr {[$bbb yMin]/$dbu}]
    set bx1 [expr {[$bbb xMax]/$dbu}]
    foreach {net_name y_lo_rel y_hi_rel} {
        AVSS 44.400 47.600
        AVDD 49.500 52.700
        AVDD 81.800 85.000
    } {
        set y0 [expr {$by0 + $y_lo_rel}]
        set y1 [expr {$by0 + $y_hi_rel}]
        set ym [expr {0.5 * ($y0 + $y1)}]
        set flanks [find_analog_ring_met4 $block $dbu $net_name $bx0 $bx1 $ym]
        set west [lindex $flanks 0]
        set east [lindex $flanks 1]
        if {$west eq "" || $east eq ""} {
            puts "ERROR: Could not find flanking analog met4 rail for $bname $net_name at y=$ym (west=$west east=$east)"
            exit 1
        }
        set snet [$block findNet $net_name]
        set swire [odb::dbSWire_create $snet ROUTED]
        set wx0 [lindex $west 0]; set wx1 [lindex $west 1]; set wxm [expr {0.5*($wx0+$wx1)}]
        odb::dbSBox_create $swire $l_met5 \
            [expr {int(round($wx0*$dbu))}] [expr {int(round($y0*$dbu))}] \
            [expr {int(round(($bx0 + 0.5)*$dbu))}] [expr {int(round($y1*$dbu))}] STRIPE
        odb::dbSBox_create $swire $via4_2x2 [expr {int(round($wxm*$dbu))}] [expr {int(round($ym*$dbu))}] STRIPE
        set ex0 [lindex $east 0]; set ex1 [lindex $east 1]; set exm [expr {0.5*($ex0+$ex1)}]
        odb::dbSBox_create $swire $l_met5 \
            [expr {int(round(($bx1 - 0.5)*$dbu))}] [expr {int(round($y0*$dbu))}] \
            [expr {int(round($ex1*$dbu))}] [expr {int(round($y1*$dbu))}] STRIPE
        odb::dbSBox_create $swire $via4_2x2 [expr {int(round($exm*$dbu))}] [expr {int(round($ym*$dbu))}] STRIPE
        puts [format "ANALOG_STRAPPED %-56s %s y=%.2f..%.2f west_m4=%.2f..%.2f east_m4=%.2f..%.2f" \
            $bname $net_name $y0 $y1 $wx0 $wx1 $ex0 $ex1]
    }
}

# 11. Create top-level BTerms & multi-side BPins for ALL FOUR isolated power/ground nets
#     so analyze_power_grid models realistic multi-side ring/bump power delivery!
foreach {pg_net sig_type} {VPWR POWER VGND GROUND AVDD POWER AVSS GROUND} {
    set snet [$block findNet $pg_net]
    set bterm [$block findBTerm $pg_net]
    if {$bterm eq "NULL"} {
        set bterm [odb::dbBTerm_create $snet $pg_net]
        $bterm setSigType $sig_type
        $bterm setIoType INOUT
    }
    set bpin [odb::dbBPin_create $bterm]
    $bpin setPlacementStatus FIRM
    set added 0
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            set layer [$sbox getTechLayer]
            set lname [$layer getName]
            set bx0_u [expr {[$sbox xMin]/$dbu}]; set by0_u [expr {[$sbox yMin]/$dbu}]
            set bx1_u [expr {[$sbox xMax]/$dbu}]; set by1_u [expr {[$sbox yMax]/$dbu}]
            set w [expr {$bx1_u - $bx0_u}]; set h [expr {$by1_u - $by0_u}]
            if {$pg_net eq "VPWR" || $pg_net eq "VGND"} {
                # Ring horizontal met5 segments (y < 40 or y > 2560, wide) + vertical met4/met5 ring segments (x < 40 or x > 2560, tall)
                if {($lname eq "met5" && ($by1_u < 40.0 || $by0_u > 2560.0) && $w > 2000.0) ||
                    (($lname eq "met4" || $lname eq "met5") && ($bx1_u < 40.0 || $bx0_u > 2560.0) && $h > 2000.0)} {
                    odb::dbBox_create $bpin $layer [$sbox xMin] [$sbox yMin] [$sbox xMax] [$sbox yMax]
                    incr added
                }
            } else {
                # AVDD / AVSS North & South analog met5 ring horizontal segments (w > 1800) + vertical met4 side rings (h > 180)
                if {($lname eq "met5" && $w > 1800.0) || ($lname eq "met4" && $h > 180.0)} {
                    odb::dbBox_create $bpin $layer [$sbox xMin] [$sbox yMin] [$sbox xMax] [$sbox yMax]
                    incr added
                }
            }
        }
    }
    puts "CREATED_PG_BTERM $pg_net (perimeter_shapes=$added)"
    if {$added == 0} {
        puts "ERROR: Zero perimeter BPin shapes created for $pg_net!"
        exit 1
    }
}

# 12. Verify electrical connectivity of ALL FOUR independent power/ground domains!
check_power_grid -net VPWR
check_power_grid -net VGND
check_power_grid -net AVDD
check_power_grid -net AVSS

# 13. Verify ZERO met5 OBS overlaps & ZERO digital PG/cells in North Analog Bay
set obs_overlaps 0
set dig_in_analog 0
foreach net_name {VPWR VGND AVDD AVSS} {
    set snet [$block findNet $net_name]
    foreach swire [$snet getSWires] {
        foreach sbox [$swire getWires] {
            if {[$sbox isVia]} { continue }
            set lname [[$sbox getTechLayer] getName]
            set sx0 [expr {[$sbox xMin]/$dbu}]
            set sy0 [expr {[$sbox yMin]/$dbu}]
            set sx1 [expr {[$sbox xMax]/$dbu}]
            set sy1 [expr {[$sbox yMax]/$dbu}]
            if {($net_name eq "VPWR" || $net_name eq "VGND") && $sx1 > 248.0 && $sx0 < 2352.0 && $sy1 > 2332.0 && $sy0 < 2556.0} {
                puts [format "ERROR: Digital %s (%s) (%.2f,%.2f)-(%.2f,%.2f) intrudes into North Analog Bay!" \
                    $net_name $lname $sx0 $sy0 $sx1 $sy1]
                incr dig_in_analog
            }
            if {$lname ne "met5"} { continue }
            foreach bname $bank_insts {
                set binst [$block findInst $bname]
                set bbb [$binst getBBox]
                set bx0 [expr {[$bbb xMin]/$dbu}]
                set by0 [expr {[$bbb yMin]/$dbu}]
                foreach obs {{3.200 52.700 457.970 81.800} {0.000 85.000 461.170 137.760}} {
                    set ox0 [expr {$bx0 + [lindex $obs 0]}]
                    set oy0 [expr {$by0 + [lindex $obs 1]}]
                    set ox1 [expr {$bx0 + [lindex $obs 2]}]
                    set oy1 [expr {$by0 + [lindex $obs 3]}]
                    set ix0 [expr {max($sx0, $ox0)}]
                    set iy0 [expr {max($sy0, $oy0)}]
                    set ix1 [expr {min($sx1, $ox1)}]
                    set iy1 [expr {min($sy1, $oy1)}]
                    if {$ix1 > $ix0 + 1e-4 && $iy1 > $iy0 + 1e-4} {
                        puts [format "ERROR: PDN %s met5 (%.2f,%.2f)-(%.2f,%.2f) overlaps %s met5 OBS (%.2f,%.2f)-(%.2f,%.2f)" \
                            $net_name $sx0 $sy0 $sx1 $sy1 $bname $ox0 $oy0 $ox1 $oy1]
                        incr obs_overlaps
                    }
                }
            }
        }
    }
}

set max_row_ymax 0.0
foreach row [$block getRows] {
    set ry1 [expr {[[$row getBBox] yMax]/$dbu}]
    if {$ry1 > $max_row_ymax} { set max_row_ymax $ry1 }
}
set bay_cell_ov 0
foreach inst [$block getInsts] {
    if {[[$inst getMaster] getType] eq "BLOCK"} { continue }
    set bb [$inst getBBox]
    set cx0 [expr {[$bb xMin]/$dbu}]; set cy0 [expr {[$bb yMin]/$dbu}]
    set cx1 [expr {[$bb xMax]/$dbu}]; set cy1 [expr {[$bb yMax]/$dbu}]
    if {$cx1 > 238.0 && $cx0 < 2362.0 && $cy1 > 2318.0 && $cy0 < 2558.0} {
        incr bay_cell_ov
    }
}
puts [format "MAX_ROW_YMAX: %.2f um | BAY_CELL_OVERLAPS: %d" $max_row_ymax $bay_cell_ov]
puts "CIM_BANK_MET5_OBS_OVERLAPS: $obs_overlaps"
puts "DIGITAL_PG_IN_ANALOG_BAY:   $dig_in_analog"
if {$obs_overlaps > 0 || $dig_in_analog > 0 || $max_row_ymax < 2555.0 || $bay_cell_ov > 0} {
    puts "ERROR: Analog isolation, row-grid height, or met5 OBS check failed!"
    exit 1
}

write_db $WORK/01_pdn.odb
puts "PNR_STAGE1_SPLIT_DOMAIN_FLOORPLAN_PDN PASSED (saved $WORK/01_pdn.odb)!"
exit
