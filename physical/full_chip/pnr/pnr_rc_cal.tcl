# =============================================================================
# Sky130A Empirically Calibrated OpenRCX .calibre Layer/Wire RC Helper
#
# OpenSTA units in Sky130A: distance=um, resistance=kohm, capacitance=pF.
# Matched directly to measured OpenRCX rules.openrcx.sky130A.{max,min}.calibre
# -lef_res extraction on cim_soc_top_pnr (+5% guardband on max corner):
#   - Measured max _051536_ (2402 um): 0.211 fF/um, 0.88 ohm/um
#   - Measured max clk      (4307 um): 0.208 fF/um, 0.56 ohm/um
#   - Measured max rst_n    (3670 um): 0.204 fF/um, 1.06 ohm/um
# =============================================================================
proc apply_sky130_max_rc {} {
    set_layer_rc -layer met1 -resistance 1.08e-3 -capacitance 2.25e-4
    set_layer_rc -layer met2 -resistance 1.08e-3 -capacitance 2.20e-4
    set_layer_rc -layer met3 -resistance 2.20e-4 -capacitance 2.20e-4
    set_layer_rc -layer met4 -resistance 2.20e-4 -capacitance 2.15e-4
    set_layer_rc -layer met5 -resistance 3.00e-5 -capacitance 2.00e-4
    set_wire_rc -signal -resistance 7.50e-4 -capacitance 2.20e-4
    set_wire_rc -clock  -resistance 4.80e-4 -capacitance 2.15e-4
    puts "APPLIED_CALIBRATED_SKY130_MAX_RC (signal: 0.75 ohm/um, 0.220 fF/um; clock: 0.48 ohm/um, 0.215 fF/um)"
}

proc apply_sky130_min_rc {} {
    set_layer_rc -layer met1 -resistance 6.50e-4 -capacitance 1.75e-4
    set_layer_rc -layer met2 -resistance 6.50e-4 -capacitance 1.70e-4
    set_layer_rc -layer met3 -resistance 1.40e-4 -capacitance 1.65e-4
    set_layer_rc -layer met4 -resistance 1.40e-4 -capacitance 1.60e-4
    set_layer_rc -layer met5 -resistance 2.00e-5 -capacitance 1.50e-4
    set_wire_rc -signal -resistance 5.00e-4 -capacitance 1.70e-4
    set_wire_rc -clock  -resistance 3.00e-4 -capacitance 1.65e-4
    puts "APPLIED_CALIBRATED_SKY130_MIN_RC (signal: 0.50 ohm/um, 0.170 fF/um; clock: 0.30 ohm/um, 0.165 fF/um)"
}
