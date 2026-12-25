# =============================================================================
# Helpers of the steps 3a and 3b2: find a net by the name the timer uses, place
# buffers along its route, or give it a stronger driver.
# They need db, block and dbu as global variables.
# =============================================================================
# A locked (dont_touch) cell cannot be reconnected, so its net can only be helped by a stronger driver.
proc has_locked_load {iterms} {
    foreach it $iterms { if {[[$it getInst] isDoNotTouch]} { return 1 } }
    return 0
}

# Clamp candidate buffer coordinates into legal core bounds outside the North Analog Bay.
proc clamp_legal_xy {px_in py_in minx maxx miny maxy dbu} {
    set px [expr {int(round($px_in))}]
    set py [expr {int(round($py_in))}]
    if {$px < $minx} { set px [expr {int(round($minx))}] }
    if {$px > $maxx} { set px [expr {int(round($maxx))}] }
    if {$py < $miny} { set py [expr {int(round($miny))}] }
    if {$py > $maxy} { set py [expr {int(round($maxy))}] }
    set bay_x0 [expr {int(round(238.0 * $dbu))}]
    set bay_x1 [expr {int(round(2362.0 * $dbu))}]
    set bay_y0 [expr {int(round(2315.0 * $dbu))}]
    if {$px > $bay_x0 && $px < $bay_x1 && $py > $bay_y0} {
        set py [expr {int(round(2313.12 * $dbu))}]
    }
    set block [ord::get_db_block]
    set best_x $px
    set best_y $py
    set best_dist 1.0e18
    set iminx [expr {int(round($minx))}]
    set imaxx [expr {int(round($maxx))}]
    set iminy [expr {int(round($miny))}]
    set imaxy [expr {int(round($maxy))}]
    foreach r [$block getRows] {
        set bb [$r getBBox]
        set rx0 [$bb xMin]
        set rx1 [$bb xMax]
        set ry0 [$bb yMin]
        if {$ry0 < $iminy || $ry0 > $imaxy} { continue }
        set sub_segs {}
        if {$ry0 > $bay_y0} {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {min($rx1 - 6000, $bay_x0 - 6000)}]]
            lappend sub_segs [list [expr {max($rx0 + 920, $bay_x1 + 920)}] [expr {$rx1 - 6000}]]
        } else {
            lappend sub_segs [list [expr {$rx0 + 920}] [expr {$rx1 - 6000}]]
        }
        foreach seg $sub_segs {
            set sx0 [lindex $seg 0]
            set sx1 [lindex $seg 1]
            if {$sx0 < $iminx} { set sx0 $iminx }
            if {$sx1 > $imaxx} { set sx1 $imaxx }
            if {$sx1 < $sx0} { continue }
            set cx $px
            if {$cx < $sx0} { set cx $sx0 }
            if {$cx > $sx1} { set cx $sx1 }
            set dist [expr {abs($cx - $px) + abs($ry0 - $py)}]
            if {$dist < $best_dist} {
                set best_dist $dist
                set best_x $cx
                set best_y $ry0
            }
        }
    }
    return [list $best_x $best_y]
}

# The database escapes brackets in names of flattened nets, the timer does not. findNet alone misses those nets.
proc find_net {name} {
    global block net_by_name
    set net [$block findNet $name]
    if {$net ne "NULL"} { return $net }
    if {![info exists net_by_name]} {
        foreach n [$block getNets] { set net_by_name([string map [list [format %c 92] {}] [$n getName]]) $n }
    }
    return [expr {[info exists net_by_name($name)] ? $net_by_name($name) : "NULL"}]
}

proc route_length_um {net} {
    global dbu
    set len 0
    foreach gd [$net getGuides] {
        set b [$gd getBox]
        set len [expr {$len + abs(([$b xMax] - [$b xMin]) - ([$b yMax] - [$b yMin]))}]
    }
    return [expr {$len / $dbu}]
}

# The routed grid cell closest to a pin. Legalizing can move a cell a little off its route, diodes above all.
proc nearest_route_cell {adj_name cell} {
    upvar 1 $adj_name adj
    if {[info exists adj($cell)]} { return $cell }
    lassign [split $cell ,] cx cy
    set best ""; set best_d 1e9
    foreach c [array names adj] {
        lassign [split $c ,] x y
        set d [expr {abs($x - $cx) + abs($y - $cy)}]
        if {$d < $best_d} { set best_d $d; set best $c }
    }
    return [expr {$best_d <= 6 ? $best : ""}]
}

# Buffers along the route of one net. Many nets lie across a macro, so the router leads them around it, several times
# the straight distance. The placer and repair_design only see the straight line, and a buffer halfway along that would
# sit on the macro or on its wrong side. So follow the route guides from the driver to the farthest load and place a
# buffer every seg_um. Returns the number of buffers.
set route_buf_idx 0
proc buffer_along_route {net seg_um} {
    global db block dbu route_buf_idx
    if {[llength [$net getBTerms]] > 0} { return 0 }
    set is_clk [expr {[$net getSigType] eq "CLOCK"}]
    set master [$db findMaster [expr {$is_clk ? "sky130_fd_sc_hd__clkbuf_16" : "sky130_fd_sc_hd__buf_8"}]]
    set guides [$net getGuides]
    set drv "NULL"; set loads {}
    foreach it [$net getITerms] {
        if {[$it isOutputSignal]} { set drv $it } elseif {[$it isInputSignal]} { lappend loads $it }
    }
    if {[llength $guides] == 0 || $drv eq "NULL" || [llength $loads] == 0 || [has_locked_load $loads]} { return 0 }
    if {[string match "*u_pre_root_buf*" [[$drv getInst] getName]]} { return 0 }

    # The route as a graph of routing-grid cells
    set g [expr {int(6.9 * $dbu)}]
    foreach gd $guides {
        set b [$gd getBox]
        set x0 [expr {[$b xMin] / $g}]; set x1 [expr {([$b xMax] - 1) / $g}]
        set y0 [expr {[$b yMin] / $g}]; set y1 [expr {([$b yMax] - 1) / $g}]
        for {set x $x0} {$x <= $x1} {incr x} {
            for {set y $y0} {$y <= $y1} {incr y} {
                if {![info exists adj($x,$y)]} { set adj($x,$y) {} }
                if {$x < $x1} { lappend adj($x,$y) [expr {$x + 1}],$y; lappend adj([expr {$x + 1}],$y) $x,$y }
                if {$y < $y1} { lappend adj($x,$y) $x,[expr {$y + 1}]; lappend adj($x,[expr {$y + 1}]) $x,$y }
            }
        }
    }
    set cells {}
    foreach it [concat [list $drv] $loads] {
        set b [$it getBBox]
        set c [nearest_route_cell adj "[expr {([$b xMin] + [$b xMax]) / 2 / $g}],[expr {([$b yMin] + [$b yMax]) / 2 / $g}]"]
        if {$c eq ""} { return 0 }
        lappend cells $c
    }
    set root [lindex $cells 0]
    set par($root) ""; set dist($root) 0; set q [list $root]
    for {set qi 0} {$qi < [llength $q]} {incr qi} {
        set u [lindex $q $qi]
        foreach v $adj($u) {
            if {![info exists dist($v)]} { set dist($v) [expr {$dist($u) + 1}]; set par($v) $u; lappend q $v }
        }
    }
    set far ""; set fd -1
    foreach c [lrange $cells 1 end] {
        if {![info exists dist($c)]} { return 0 }
        if {$dist($c) > $fd} { set fd $dist($c); set far $c }
    }
    set path {}
    for {set u $far} {$u ne ""} {set u $par($u)} { set path [linsert $path 0 $u] }
    set k 0
    foreach u $path { set on($u) $k; incr k }

    # Where along the main path? A weak driver gets its first buffer nearby.
    set weak [expr {![regexp {_(8|12|16)$} [[[$drv getInst] getMaster] getName]]}]
    set at {}
    set d [expr {$weak ? min(150.0, 0.5 * $seg_um) : $seg_um}]
    while {$d < $fd * 6.9 - 0.35 * $seg_um} { lappend at [expr {int($d / 6.9)}]; set d [expr {$d + $seg_um}] }
    if {[llength $at] == 0} { return 0 }

    # Each load hangs on the segment of the main path it branches off from
    set leave {}
    foreach c [lrange $cells 1 end] {
        set u $c
        while {![info exists on($u)]} { set u $par($u) }
        lappend leave $on($u)
    }
    set seg_nets [list $net]
    set prev $net
    foreach a $at {
        lassign [split [lindex $path $a] ,] cx cy
        lassign [clamp_legal_xy [expr {($cx + 0.5) * $g}] [expr {($cy + 0.5) * $g}] \
            [expr {60.0 * $dbu}] [expr {2540.0 * $dbu}] [expr {42.0 * $dbu}] [expr {2540.0 * $dbu}] $dbu] px py
        incr route_buf_idx
        while {[$block findInst "route_b${route_buf_idx}"] ne "NULL" || [$block findNet "route_n${route_buf_idx}"] ne "NULL"} { incr route_buf_idx }
        set nn [odb::dbNet_create $block "route_n${route_buf_idx}"]
        if {$is_clk} { $nn setSigType CLOCK }
        set bi [odb::dbInst_create $block $master "route_b${route_buf_idx}"]
        $bi setOrigin $px $py; $bi setOrient R0; $bi setPlacementStatus PLACED
        [$bi findITerm A] connect $prev
        [$bi findITerm X] connect $nn
        lappend seg_nets $nn
        set prev $nn
    }
    foreach it $loads lv $leave {
        set n 0
        foreach a $at { if {$a <= $lv} { incr n } }
        if {$n > 0} { $it disconnect; $it connect [lindex $seg_nets $n] }
    }
    return [llength $at]
}

# Next larger size for the driver of a net. Returns 1 if there was one.
proc upsize_driver {net} {
    global db
    foreach it [$net getITerms] {
        if {![$it isOutputSignal]} { continue }
        set inst [$it getInst]
        if {[$inst isDoNotTouch]} { return 0 }
        if {![regexp {^(sky130_fd_sc_hd__\w+)_([0-9]+)$} [[$inst getMaster] getName] -> base size]} { return 0 }
        foreach bigger {2 4 8 16} {
            if {$bigger > $size && $bigger >= 4 && [$db findMaster "${base}_$bigger"] ne "NULL"} {
                replace_cell [$inst getName] "${base}_$bigger"
                return 1
            }
        }
    }
    return 0
}

