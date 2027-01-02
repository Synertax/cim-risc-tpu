# The output registers of the data and scratchpad memories go right beside the memory pins and stay there: the memory answers
# 10.2 ns after the falling clock edge, which leaves about 3 ns for wires and the register
set cap_row {}; foreach r [$block getRows] { set b [$r getBBox]; lappend cap_row [list [$b yMin] [$b xMin] [$b xMax] [$r getOrient]] }
array unset occ
foreach i [$block getInsts] { if {[[$i getMaster] isBlock] || ![$i isPlaced]} continue; set b [$i getBBox]; lappend occ([$b yMin]) [list [$b xMin] [$b xMax]] }
proc put_near {i px py} { global cap_row occ reach
    set w [[$i getMaster] getWidth]; set best {}
    foreach r $cap_row { lassign $r y x0 x1 o; set dy [expr abs($y-$py)]; if {$dy>$reach || $x1<$px-$reach || $x0>$px+$reach} continue
        for {set k -60} {$k<=60} {incr k 2} { set x [expr int(round(($px-$x0)/460.))*460+$x0+$k*460]; if {$x<$x0+920 || $x+$w>$x1-920} continue
            set c [expr $dy*2+abs($x+$w/2-$px)]; if {$best ne "" && $c>=[lindex $best 0]} continue
            set ok 1; if {[info exists occ($y)]} { foreach q $occ($y) { if {$x-920<[lindex $q 1] && $x+$w+920>[lindex $q 0]} { set ok 0; break } } }
            if {$ok} { set best [list $c $x $y $o] } } }
    if {$best eq ""} { puts "ERROR no place for [$i getName]"; return 0 }
    lassign $best c x y o; $i setOrient $o; $i setLocation $x $y; $i setPlacementStatus FIRM; lappend occ($y) [list $x [expr $x+$w]]; return [expr $c/1000.] }
set nc 0; set far 0; set reach 60000
foreach n {u_imem_b0 u_dmem_b0 u_dmem_b1 u_spad0 u_spad1} { set m [$block findInst $n]
    foreach t [$m getITerms] { if {![string match dout* [[$t getMTerm] getName]] || [$t getNet] eq "NULL"} continue
        set b [$t getBBox]; set px [expr ([$b xMin]+[$b xMax])/2]; set py [expr ([$b yMin]+[$b yMax])/2]; set net [$t getNet]
        # the two program memories face each other and share a gate and a register per bit: in the middle of the gap
        if {$n eq "u_imem_b0"} { if {![string match dout1* [[$t getMTerm] getName]]} continue; set py [expr $py+42000] }
        for {set d 0} {$d<2} {incr d} { set next ""
            foreach s [$net getITerms] { set i [$s getInst]; if {![$s isInputSignal] || [[$i getMaster] isBlock]} continue
                if {![$i isPlaced]} { set far [expr max($far,[put_near $i $px $py])]; incr nc }
                if {![string match *__df* [[$i getMaster] getName]]} { foreach q [$i getITerms] { if {[$q isOutputSignal]} { set next [$q getNet] } } } }
            if {$next eq ""} break; set net $next } } }
puts "capture registers and their gates placed: $nc, farthest (weighted) $far um"
# Buffers of the PRE pins, buffers and diodes of the TD pins of the in-memory block: right at the pins (rules 1 and 2 of cim_bit_macro)
set m [$block findInst u_imc]; set nc 0; set far 0; set reach 110000
foreach {pin cells} {PRE {clkbuf} TD {diode buf_4}} { foreach kind $cells { foreach t [$m getITerms] { if {![string match "${pin}*" [[$t getMTerm] getName]]} continue
    set b [$t getBBox]; foreach s [[$t getNet] getITerms] { set i [$s getInst]; if {![string match *$kind* [[$i getMaster] getName]] || [[$i getMaster] isBlock]} continue
        set far [expr max($far,[put_near $i [expr ([$b xMin]+[$b xMax])/2] [expr ([$b yMin]+[$b yMax])/2]])]; incr nc } } } }
puts "cells at the PRE and TD pins placed: $nc, farthest (weighted) $far um"; if {$nc!=272} { puts "ERROR 272 cells expected at the PRE and TD pins" }
