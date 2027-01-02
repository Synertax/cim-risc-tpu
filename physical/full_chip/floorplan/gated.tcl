# The 16 flip-flops behind a weight clock gate can sit far apart: one buffer at the gate, and one per group of 4 or 8 in their middle
proc halves {p k a} { if {$k<2||[llength $p]<2} { return [list $p] }; set s [lsort -integer -index $a $p]; set m [expr [llength $s]/2]; concat [halves [lrange $s 0 $m-1] [expr $k/2] [expr 1-$a]] [halves [lrange $s $m end] [expr $k/2] [expr 1-$a]] }
# Middle of a group, or the flip-flop nearest to it when the middle lies on a block
proc middle {q} { global block; set x 0; set y 0; foreach e $q { incr x [lindex $e 0]; incr y [lindex $e 1] }; set x [expr $x/[llength $q]]; set y [expr $y/[llength $q]]
    foreach b $::block_boxes {
        if {$x>[$b xMin]-10000 && $x<[$b xMax]+10000 && $y>[$b yMin]-10000 && $y<[$b yMax]+10000} { set m 1e18; foreach e $q { set d [expr abs([lindex $e 0]-$x)+abs([lindex $e 1]-$y)]; if {$d<$m} { set m $d; set r [lrange $e 0 1] } }; return $r } }
    return [list $x $y] }
proc gated_buffers {} { global block; set ::block_boxes {}; foreach i [$block getInsts] { if {[[$i getMaster] isBlock]} { lappend ::block_boxes [$i getBBox] } }; set d [ord::get_db]; set nb 0; set ng 0
    proc gbuf {m n x y in} { global block; set i [odb::dbInst_create $block [[ord::get_db] findMaster $m] $n]; $i setOrigin $x $y; $i setPlacementStatus PLACED; [$i findITerm A] connect $in
        set o [odb::dbNet_create $block ${n}_o]; $o setSigType CLOCK; [$i findITerm X] connect $o; return $o }
    foreach i [$block getInsts] { if {![string match *u_w_icg* [$i getName]]} continue
        set net [[$i findITerm GCLK] getNet]; set b [$net getTermBBox]; set s [expr ([$b xMax]-[$b xMin]+[$b yMax]-[$b yMin])/1000.]; if {$s<300} continue
        set p {}; foreach t [$net getITerms] { if {[$t isInputSignal]} { set b [$t getBBox]; lappend p [list [$b xMin] [$b yMin] $t] } }
        incr ng; set g [$i getBBox]; if {$s>500} { set net [gbuf sky130_fd_sc_hd__clkbuf_16 wgate_${ng}_r [$g xMax] [$g yMin] $net]; incr nb }
        set c 0; foreach q [halves $p [expr {$s>600?4:2}] 0] { lassign [middle $q] mx my
            foreach e $q { [lindex $e 2] disconnect }; set o [gbuf sky130_fd_sc_hd__clkbuf_8 wgate_${ng}_[incr c] $mx $my $net]; foreach e $q { [lindex $e 2] connect $o }; incr nb } }
    puts "WEIGHT CLOCKS: $ng of 1024 nets divided with $nb buffers" }
