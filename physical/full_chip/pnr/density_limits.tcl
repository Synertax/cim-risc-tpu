# =============================================================================
# Placement density limits between the macros, for both global placement steps (02a, 02b2)
# =============================================================================
# The gaps between the macros are 100 to 160 um high and open on one side only. Filled with generic logic they need
# more wires in and out than fit, and the router then pushes nets over the macros. The strip along the bottom edge and
# the three channels above it carry all wires to and from the lower memories, so they need free tracks as well. Limit
# the density there during global placement, and take the limits out again afterwards, because the legalizer treats
# such an area as closed.
proc create_density_limits {} {
    foreach {x0 y0 x1 y1 dens} {
          40 1437  690 1589 12
          40 2217  690 2316 25
        1857 2217 2560 2318 18
        1857 1643 2560 1801 18
        1857 1069 2560 1227 18
        1857  495 2560  653 18
         560   40 2540   69 10
         541   69  729  476 30
        1011   69 1199  476 30
        1681   69 1856  476 30
    } {
        create_blockage -region [list $x0 $y0 $x1 $y1] -max_density $dens
    }
    # The 19 um strip at the right edge is a dead end from both sides, so no logic at all there.
    create_blockage -region {2540.2 40 2560 2316}
}

# Only the keep-out over the analog bay (y >= 2318 um) stays.
proc remove_density_limits {} {
    set keep_y [expr {int(2318.0 * [[ord::get_db_block] getDbUnitsPerMicron])}]
    foreach b [[ord::get_db_block] getBlockages] {
        if {[[$b getBBox] yMin] < $keep_y} { odb::dbBlockage_destroy $b }
    }
    if {[llength [[ord::get_db_block] getBlockages]] != 1} {
        puts "ERROR: Expected only the analog bay placement blockage to remain!"
        exit 1
    }
}
