# =============================================================================
# Stage 2a-1: Timing-Driven + Routability-Driven Global Placement (from 01_pdn.odb)
#             + Fast Fanout-Tree Split -> work_v3/02_pre_cts.odb
# =============================================================================
set PROJ "/foss/designs/Digital/cim_risc_tpu"
set PNR  "$PROJ/layout/cim_soc_top/pnr_v2"
set WORK "$PNR/work_v3"
set PDK  "/foss/pdks/sky130A/libs.ref"
source $PNR/pdk_lib.tcl
set CIM  "/foss/designs/Analog/cim_array/bank/macro"

set_thread_count 12

read_liberty [pdk_lib $PDK/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__ss_100C_1v60.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib]
read_liberty [pdk_lib $PDK/sky130_sram_macros/lib/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
read_liberty $PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final/lib/max_ss_100C_1v60/cim_risc_core__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final/lib/max_ss_100C_1v60/tpu_dma_2d__max_ss_100C_1v60.lib
read_liberty $PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final/lib/max_ss_100C_1v60/tpu_sfu__max_ss_100C_1v60.lib
read_liberty $CIM/lib/cim_bank_16x4_ss_100C_1v60.lib

read_db $WORK/01_pdn.odb

# The gaps between the macros are 100 to 160 um high and open on one side only. Filled with generic logic they need
# more wires in and out than fit, and the router then pushes nets over the macros. The strip along the bottom edge and
# the three channels above it carry all wires to and from the lower memories, so they need free tracks as well. Limit
# the density there during global placement. The limits are removed again below, because the legalizer treats such an
# area as closed.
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
read_sdc $PNR/cim_soc_top_pnr.sdc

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

proc safe_repair_design {args} {
    set oram_pins [get_pins -of_objects [get_cells {u_imem* u_dmem* u_spad*}] -filter {name =~ addr* || name =~ wmask*}]
    set oram_nets [get_nets -of_objects $oram_pins]
    set_dont_touch $oram_nets
    set rc [catch {repair_design {*}$args} err]
    unset_dont_touch $oram_nets
    if {$rc != 0} {
        puts "ERROR: safe_repair_design failed: $err"
        exit 1
    }
}

source $PNR/pnr_rc_cal.tcl
apply_sky130_max_rc
source $PNR/openram_derate.tcl
apply_openram_ss_derate

# Protect high-fanout async rst_sync_n net during timing-driven GPL so GPL's internal
# resizer optimizes synchronous data paths in seconds instead of Steiner-splitting rst_sync_n!
set rst_net [get_nets -quiet rst_sync_n]
if {[llength $rst_net] > 0} {
    set_dont_touch $rst_net
    puts "DONT_TOUCH_GPL_NET: rst_sync_n"
}

puts "=== ROUTABILITY-DRIVEN GLOBAL PLACEMENT (2600x2600, density=0.48, pad=2) ==="
global_placement -density 0.48 -pad_left 2 -pad_right 2 -routability_driven -routability_target_rc_metric 1.00 -routability_inflation_ratio_coef 2.5
if {[llength $rst_net] > 0} {
    unset_dont_touch $rst_net
}
set keep_y [expr {int(2318.0 * [[ord::get_db_block] getDbUnitsPerMicron])}]
foreach b [[ord::get_db_block] getBlockages] {
    # the analog bay keep-out (y >= 2318 um) stays
    if {[[$b getBBox] yMin] < $keep_y} { odb::dbBlockage_destroy $b }
}
if {[llength [[ord::get_db_block] getBlockages]] != 1} {
    puts "ERROR: Expected only the analog bay placement blockage to remain!"
    exit 1
}
# u_pre_root_buf is where the precharge clock starts, and nothing may be inserted in front of it. Keep the gate that drives
# it right beside it. The long wires are then on the gate's inputs, which repair_design can buffer.
set pre_gate "NULL"; set pre_root "NULL"
foreach inst [[ord::get_db_block] getInsts] {
    set iname [$inst getName]
    if {[string match "*u_pre_gate" $iname]} { set pre_gate $inst }
    if {[string match "*u_pre_root_buf" $iname]} { set pre_root $inst }
}
if {$pre_gate eq "NULL" || $pre_root eq "NULL"} {
    puts "ERROR: u_pre_gate or u_pre_root_buf not found!"
    exit 1
}
$pre_gate setOrigin {*}[$pre_root getOrigin]
puts "PRE_GATE_MOVED: next to u_pre_root_buf"
write_db $WORK/02_gpl.odb

# Fast initial fanout-tree split using calibrated max RC (breaks rst_sync_n & cim_active_bank[0..2] cleanly)
estimate_parasitics -placement
safe_repair_design -max_wire_length 2000 -slew_margin 10 -cap_margin 20
set_placement_padding -global -left 1 -right 1
set_placement_padding -masters {sky130_fd_sc_hd__diode_2 sky130_fd_sc_hd__tapvpwrvgnd_1} -left 0 -right 0
detailed_placement
check_placement -verbose

# Report peak 50x50 um local stdcell density to confirm uniform spreading
set block [ord::get_db_block]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
array set barea {}
array set bcnt {}
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    if {[$m getType] eq "BLOCK"} { continue }
    set bb [$inst getBBox]
    set a [expr {([$bb xMax]-[$bb xMin])/$dbu * ([$bb yMax]-[$bb yMin])/$dbu}]
    set cx [expr {int(([$bb xMin]+[$bb xMax])/(2.0*$dbu*50.0))}]
    set cy [expr {int(([$bb yMin]+[$bb yMax])/(2.0*$dbu*50.0))}]
    set k "${cx}_${cy}"
    if {![info exists barea($k)]} { set barea($k) 0.0; set bcnt($k) 0 }
    set barea($k) [expr {$barea($k) + $a}]
    incr bcnt($k)
}
set drows {}
foreach k [array names barea] {
    lappend drows [list [expr {100.0 * $barea($k) / 2500.0}] $bcnt($k) $k]
}
set drows [lsort -real -decreasing -index 0 $drows]
puts "PRE_CTS_TOP5_50UM_BINS:"
foreach r [lrange $drows 0 4] {
    lassign $r pct cnt k
    lassign [split $k "_"] bx by
    puts [format "  dens=%5.1f%% cells=%4d box=(%d,%d)-(%d,%d)" $pct $cnt [expr {$bx*50}] [expr {$by*50}] [expr {($bx+1)*50}] [expr {($by+1)*50}]]
}

write_db $WORK/02_pre_cts.odb
puts "PNR_STAGE2A1_TD_GPL PASSED (saved $WORK/02_pre_cts.odb)!"
exit
