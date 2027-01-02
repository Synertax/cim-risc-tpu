# Supplies of the in-memory block: capacitor strip at its right edge, bands above and below, feeders at its left edge, pins at the right edge of the chip.
# VDDQ and VSSQ get 1.9 ohm each on the way to their pins (two straps of metal 4, 5 um wide and 400 um long, in parallel)
set bx [lindex [lindex $boxes 0] 1]; set by [lindex [lindex $boxes 0] 2]; set HB 1246.29; set WB 572.23; set xs [expr $bx+$WB]; set xe [expr $xs+130]
foreach n {VDDM VSSM VDDQ VSSQ VCM} { [$block findNet $n] setSpecial }
proc own_inst {m n x y o} { global block D
    set i [odb::dbInst_create $block [[ord::get_db] findMaster $m] $n]; $i setOrient $o; $i setLocation [u $x] [u $y]; $i setPlacementStatus FIRM
    foreach t [$i getITerms] { set net [[$t getMTerm] getName]; $t connect [$block findNet $net] } }
own_inst cim_bit_supply u_own_cap   $xs [expr $by-52] R0
own_inst cim_bit_qcap   u_quiet_bot $bx [expr $by-36] R0
own_inst cim_bit_qcap   u_quiet_top $bx [expr $by+$HB] MX
foreach n {VDDM VSSM VDDQ VSSQ VCM} { set SW($n) [odb::dbSWire_create [$block findNet $n] ROUTED] }
proc strap {n l x0 y0 x1 y1} { global SW tech; odb::dbSBox_create $SW($n) [$tech findLayer $l] [u $x0] [u $y0] [u $x1] [u $y1] STRIPE }
set nv 0
proc via45 {n x0 y0 x1 y1} { global SW tech block nv
    # all 0.8 um cuts that fit, one via per area
    set w [expr $x1-$x0]; set h [expr $y1-$y0]; set nx [expr int(($w-.62+.8+1e-6)/1.6)]; set ny [expr int(($h-.62+.8+1e-6)/1.6)]; set v [odb::dbVia_create $block OWN_V45_[incr nv]]
    foreach l {met4 met5} { odb::dbBox_create $v [$tech findLayer $l] [u [expr -$w/2]] [u [expr -$h/2]] [u [expr $w/2]] [u [expr $h/2]] }
    for {set i 0} {$i<$nx} {incr i} { for {set j 0} {$j<$ny} {incr j} { set x [expr ($i-($nx-1)/2.)*1.6]; set y [expr ($j-($ny-1)/2.)*1.6]
        odb::dbBox_create $v [$tech findLayer via4] [u [expr $x-.4]] [u [expr $y-.4]] [u [expr $x+.4]] [u [expr $y+.4]] } }
    odb::dbSBox_create $SW($n) $v [u [expr ($x0+$x1)/2]] [u [expr ($y0+$y1)/2]] STRIPE }
set pins {}
set f [open $O/corridors.txt]; set C [split [string trim [read $f]] \n]; close $f
foreach {n a b fx lx} {VDDQ 3 15 16 2.7 VSSQ 18 30 32 10.7} {
    # fx: feeder at the left, lx: damping strap at the right
    set d [expr {$n eq "VDDQ" ? 385 : 365}]; set f0 [expr $bx-$fx]; set f1 [expr $f0+12]; strap $n met4 $f0 [expr $by-$b] $f1 [expr $by+$HB+$b]
    foreach {y0 y1 yp} [list [expr $by-$b] [expr $by-$a] [expr $by+$d] [expr $by+$HB+$a] [expr $by+$HB+$b] [expr $by+$HB-$d]] {
        strap $n met5 $f0 $y0 [expr $bx+1] $y1; via45 $n $f0 $y0 $f1 $y1
        set l0 [expr $xe+$lx]; set l1 [expr $l0+5]; strap $n met5 [expr $xe-1] $y0 $l1 $y1; via45 $n $l0 $y0 $l1 $y1
        set p0 [expr $yp-6]; set p1 [expr $yp+6]; strap $n met4 $l0 [expr min($y0,$p0)] $l1 [expr max($y1,$p1)]; via45 $n $l0 $p0 $l1 $p1; strap $n met5 $l0 $p0 $W $p1; lappend pins [list $n $p0 $p1] }
}
foreach c $C { lassign $c p l s x0 y0 x1 y1
    if {$l eq "met5" && $s eq "W"} { set f0 [expr {$p eq "VDDQ" ? $bx-16 : $bx-32}]; strap $p met5 $f0 [expr $by+$y0] [expr $bx+$x1+.5] [expr $by+$y1]; via45 $p $f0 [expr $by+$y0] [expr $f0+12] [expr $by+$y1] }
    if {$l eq "met5" && $s eq "E"} { set n [expr {$p eq "VPWR" ? "VDDM" : "VSSM"}]; strap $n met5 [expr $bx+$x0-.5] [expr $by+$y0] [expr $xs+.5] [expr $by+$y1]; strap $n met5 [expr $xe-.5] [expr $by+$y0] $W [expr $by+$y1]; lappend pins [list $n [expr $by+$y0] [expr $by+$y1]] } }
strap VCM met4 [expr $bx+570.23] [expr $by+410] [expr $xs+1] [expr $by+836]
foreach p $pins { lassign $p n y0 y1; set t [$block findBTerm $n]; if {$t eq "NULL"} { set t [odb::dbBTerm_create [$block findNet $n] $n]; $t setSigType [expr {$n in {VDDM VDDQ} ? "POWER" : "GROUND"}]; $t setIoType INOUT }
    set b [odb::dbBPin_create $t]; $b setPlacementStatus FIRM; odb::dbBox_create $b [$tech findLayer met5] [u [expr $W-2]] [u $y0] [u $W] [u $y1] }
foreach n {VDDM VSSM VDDQ VSSQ VCM} { puts "own supply $n"; check_power_grid -net $n -error_file $O/grid_$n.txt -dont_require_terminals }
