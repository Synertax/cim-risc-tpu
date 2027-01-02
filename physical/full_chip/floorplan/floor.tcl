# Floor plan and supply grid. Result: floor.odb
source /fp/scripts/common.tcl
set_thread_count 4
load_lefs; foreach m {cim_bit_supply cim_bit_qcap} { read_lef /fp/cap/out/$m.lef }; load_libs
read_verilog $O/synth.v
link_design cim_soc_top_pnr
set W 2920; set H 2800
initialize_floorplan -die_area "0 0 $W $H" -core_area "40 40 [expr $W-40] [expr $H-40]" -site unithd
foreach {l x px y py} {li1 .23 .46 .17 .34 met1 .17 .34 .17 .34 met2 .23 .46 .23 .46 met3 .34 .68 .34 .68 met4 .46 .92 .46 .92 met5 1.7 3.4 1.7 3.4} {
    make_tracks $l -x_offset $x -x_pitch $px -y_offset $y -y_pitch $py }
set block [ord::get_db_block]; set tech [ord::get_db_tech]; set D [$block getDbUnitsPerMicron]
proc u {x} { global D; expr {int(round($x*$D))} }
# ---- blocks: lower left corner of the outline, on the track grid, and the orientation
set place {
    u_imc    2157.86 1240.0 R0
    u_core    890.10 1838.0 MX
    u_sfu    1010.16   54.0 MX
    u_dma      96.14   60.0 R180
    u_imem_b1  76.36 2310.0 MX
    u_imem_b0  76.36 1810.0 R0
    u_dmem_b0  76.36 1290.0 MY
    u_dmem_b1  76.36  770.0 MY
    u_spad0  1830.34   82.0 MX
    u_spad1  2390.16   82.0 MX
}
foreach {n x y o} $place {
    set i [$block findInst $n]; $i setOrient $o
    $i setLocation [u [expr {round($x/.46)*.46}]] [u [expr {round($y/.34)*.34}]]; $i setPlacementStatus FIRM
}
set boxes {}
foreach {n x y o} $place { set b [[$block findInst $n] getBBox]; lappend boxes [list $n [expr 1.*[$b xMin]/$D] [expr 1.*[$b yMin]/$D] [expr 1.*[$b xMax]/$D] [expr 1.*[$b yMax]/$D]] }
set fp [open $O/blocks.txt w]; foreach b $boxes { puts $fp $b }; close $fp
set bad 0
for {set i 0} {$i<[llength $boxes]} {incr i} { lassign [lindex $boxes $i] a ax ay aX aY
    if {$ax<50||$ay<50||$aX>$W-40||$aY>$H-40} { puts "ERROR too close to the edge: $a"; incr bad }
    for {set j [expr $i+1]} {$j<[llength $boxes]} {incr j} { lassign [lindex $boxes $j] b bx by bX bY
        set dx [expr {max($ax-$bX,$bx-$aX)}]; set dy [expr {max($ay-$bY,$by-$aY)}]
        if {max($dx,$dy)<40} { puts "ERROR closer than 40 um: $a $b"; incr bad } } }
if {$bad} { exit 1 }
# ---- area around the in-memory block that belongs to its own supplies: no rows and no grid of the logic there
lassign [lindex $boxes 0] _ ix iy iX iY
set K [list [expr $ix-38] [expr $iy-52] [expr $W-40] [expr $iY+52]]
cut_rows -halo_width_x 10 -halo_width_y 10
lassign $K kx ky kX kY; set n 0; set new {}
foreach r [$block getRows] { set b [$r getBBox]
    if {[$b yMax]<=[u $ky]||[$b yMin]>=[u $kY]||[$b xMax]<=[u $kx]} continue
    set s [$r getSite]; set w [$r getSpacing]
    if {[$b xMin]<[u $kx]} { lappend new [list $s [$b xMin] [$b yMin] [$r getOrient] [expr ([u $kx]-[$b xMin])/$w] $w] }
    odb::dbRow_destroy $r; incr n }
set k 0; foreach r $new { lassign $r s x y o c w; if {$c>20} { odb::dbRow_create $block ROW_K_[incr k] $s $x $y $o HORIZONTAL $c $w } }
puts "rows changed $n, kept in part $k"
tapcell -distance 13 -tapcell_master sky130_fd_sc_hd__tapvpwrvgnd_1 -endcap_master sky130_fd_sc_hd__decap_3
# ---- supplies. The in-memory block has nets of its own: VDDM, VSSM for its logic, VDDQ, VSSQ for cells and DACs, VCM 0.25 V
foreach {n p} {VPWR {^(VPWR|VPB|vccd1)$} VGND {^(VGND|VNB|vssd1)$}} {
    foreach i {.*} { add_global_connection -net $n -inst_pattern {^(?!u_imc$).*} -pin_pattern $p [expr {$n eq "VPWR" ? "-power" : "-ground"}] } }
foreach {n p f} {VDDM VPWR -power VSSM VGND -ground VDDQ VDDQ -power VSSQ VSSQ -ground VCM VCM -power} { add_global_connection -net $n -inst_pattern {^u_imc$} -pin_pattern ^$p\$ $f }
global_connect
set_voltage_domain -name CORE -power VPWR -ground VGND
set obs {}; foreach l {met4 met5} { lappend obs [odb::dbObstruction_create $block [$tech findLayer $l] [u $kx] [u $ky] [u [expr {$l eq "met5" ? $W : $kX}]] [u $kY]] }
define_pdn_grid -name core_grid -voltage_domains CORE
add_pdn_ring -grid core_grid -layers {met4 met5} -widths {3.2 3.2} -spacings {1.8 1.8} -core_offsets {6.0 6.0}
add_pdn_stripe -grid core_grid -layer met1 -width 0.48 -followpins
add_pdn_stripe -grid core_grid -layer met4 -width 1.60 -pitch 60.0 -offset 15.0 -spacing 2.0 -extend_to_core_ring
add_pdn_stripe -grid core_grid -layer met5 -width 1.60 -pitch 70.0 -offset 25.0 -spacing 2.0 -extend_to_core_ring
add_pdn_connect -grid core_grid -layers {met1 met4}
add_pdn_connect -grid core_grid -layers {met4 met5}
define_pdn_grid -macro -name blocks -voltage_domains CORE -instances {u_imem_b0 u_imem_b1 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1 u_core u_dma u_sfu} -halo {5.0 5.0}
add_pdn_connect -grid blocks -layers {met4 met5}
pdngen
foreach o $obs { odb::dbObstruction_destroy $o }
source /fp/scripts/own_supply.tcl
# ---- pins on the open parts of the edge
foreach {n x} {clk 1710 rst_n 1720} { place_pin -pin_name $n -layer met2 -location "$x 0" -force_to_die_boundary }
place_pins -hor_layers met3 -ver_layers met2 -exclude top:* -exclude right:* -exclude left:* -exclude bottom:0-500 -exclude bottom:960-2920
foreach n {VPWR VGND} { puts "grid $n"; check_power_grid -net $n -error_file $O/grid_$n.txt -dont_require_terminals }
# Dead strips: no signal wires behind the in-memory block (right edge) and above the CPU. Blocks have no pins there and no cell fits, so a
# buffer for a wire there would end up as much as 0.7 mm away
set b [[$block findInst u_own_cap] getBBox]; set c [[$block findInst u_core] getBBox]
foreach l {met1 met2 met3 met4} {
    odb::dbObstruction_create $block [$tech findLayer $l] [$b xMax] [$b yMin] [u $W] [$b yMax]
    odb::dbObstruction_create $block [$tech findLayer $l] [$c xMin] [$c yMax] [$c xMax] [u $H] }
write_db $O/floor.odb
set a 0.; foreach r [$block getRows] { set b [$r getBBox]; set a [expr {$a+1.*([$b xMax]-[$b xMin])*([$b yMax]-[$b yMin])/$D/$D}] }; puts [format "row area %.3f mm2" [expr $a/1e6]]
report_design_area
puts FLOOR_DONE
exit
