#!/usr/bin/env python3
"""
Hard IP Macro Packager for Analog/cim_array (cim_col_adc — Sky130A 16-Row CIM + 4-Bit pMOS WFS SAR ADC).
Committee-Hardened Release (All P0/P1/P2 Closed):
  1. cim_col_adc.gds              (Re-originated cleanly to (0.000, 0.000) -> (111.000, 114.960) via KLayout;
                                   leaves signed-off layout/work/cim_col_adc.gds 100% untouched!)
  2. cim_col_adc.lef              (LEF 5.7 with ORIGIN 0.000 0.000 / FOREIGN 0.000 0.000, zero double-shift,
                                   zero exposed internal met2/met3/met4 metal in OBS, MOM/comp met5 keepout)
  3. lib/cim_col_adc_{ss_100C_1v60,tt_025C_1v80,ff_n40C_1v95}.lib
                                  (Full-conversion hold_falling on unlatched ACT/W, no spurious falling_edge
                                   cell_fall, true Cycle-1 Q3..Q0 & k=0 EOC fast-corner min-delays, zero ss slew double-count)
  4. verilog/cim_col_adc_bb.v     (Yosys/OpenROAD synthesis & PnR blackbox stub with USE_POWER_PINS)
  5. verilog/cim_col_adc.v        (Timing-accurate behavioral model with live mid-conversion ACT/W X-corruption detector)
  6. verilog/tb_cim_col_adc_macro.v (Tests k=0..8 WFS, k=13..15 stall, mid-conv ACT/W violation, PRE reset)
  7. README.md                    (Datasheet with explicit ACT/W hold, met4/via4 pad-widening, timeout & fill-keepout rules)
"""
import json
import os
import klayout.db as db

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(BASE, "layout", "work")
MACRO = os.path.join(BASE, "macro")
LIB_DIR = os.path.join(MACRO, "lib")
VER_DIR = os.path.join(MACRO, "verilog")
for d in (MACRO, LIB_DIR, VER_DIR):
    os.makedirs(d, exist_ok=True)

IN_PINS = ["PRE"] + [f"ACT{i}" for i in range(16)] + [f"W{i}" for i in range(16)]
OUT_PINS = ["Q3", "Q2", "Q1", "Q0", "EOC"]

# Raw GDS bbox of layout/work/cim_col_adc.gds is (-0.070, -1.200) -> (110.930, 113.760) = 111.000 x 114.960 um.
# Translate packaged macro GDS by (+OX, +OY) so macro GDS sits at exact (0.000, 0.000) -> (W, H) with ORIGIN 0 0!
OX, OY = 0.070, 1.200
W, H = 111.000, 114.960


def build_reorigined_gds():
    """Translate layout/work/cim_col_adc.gds cleanly to (0.000, 0.000) in macro/cim_col_adc.gds (source untouched)."""
    src = os.path.join(WORK, "cim_col_adc.gds")
    dst = os.path.join(MACRO, "cim_col_adc.gds")
    ly = db.Layout()
    ly.read(src)
    top = ly.top_cell()
    dx_dbu = int(round(OX / ly.dbu))
    dy_dbu = int(round(OY / ly.dbu))
    top.transform(db.Trans(dx_dbu, dy_dbu))
    bb = top.dbbox()
    assert abs(bb.left) < 1e-4 and abs(bb.bottom) < 1e-4, f"Unexpected re-origin bbox: {bb}"
    assert abs(bb.width() - W) < 1e-3 and abs(bb.height() - H) < 1e-3, f"Unexpected re-origin size: {bb}"
    ly.write(dst)
    print(f"Wrote re-originated GDS (0,0)->({bb.right:.3f},{bb.top:.3f}): {dst} ({os.path.getsize(dst):,} B)")


def build_lef():
    """Generate LEF 5.7 abstract with ORIGIN 0 0 matching re-originated macro/cim_col_adc.gds 1:1 (zero OBS holes!)."""
    ports = [p for p in json.load(open(os.path.join(WORK, "top_ports.json"))) if p[4]]
    port_by_name = {p[0]: p for p in ports}

    def sx(x): return x + OX
    def sy(y): return y + OY

    lines = [
        "VERSION 5.7 ;",
        'BUSBITCHARS "[]" ;',
        'DIVIDERCHAR "/" ;',
        "",
        "MACRO cim_col_adc",
        "  CLASS BLOCK ;",
        "  FOREIGN cim_col_adc 0.000 0.000 ;",
        "  ORIGIN 0.000 0.000 ;",
        f"  SIZE {W:.3f} BY {H:.3f} ;",
        "  SYMMETRY X Y ;",
    ]

    # 38 bottom-edge met2 signal pins: exact match to translated GDS met2 stubs [px-0.16..px+0.16] x [0.000..1.700]
    for pname in IN_PINS + OUT_PINS:
        _, _, px, _, _ = port_by_name[pname]
        direction = "INPUT" if pname in IN_PINS else "OUTPUT"
        x0, x1 = sx(px - 0.160), sx(px + 0.160)
        y0, y1 = sy(-1.200), sy(0.500)  # 0.000 .. 1.700
        lines += [
            f"  PIN {pname}",
            f"    DIRECTION {direction} ;",
            "    USE SIGNAL ;",
            "    PORT",
            "      LAYER met2 ;",
            f"        RECT {x0:.3f} {y0:.3f} {x1:.3f} {y1:.3f} ;",
            "    END",
            f"  END {pname}",
        ]

    # Power pins (exact match to translated GDS met4 trunks + outer met3 risers)
    # Note: met4 stripes are 1.04 um tall; see README for via4 pad-widening requirement (1.18 um min m4 for via4)
    lines += [
        "  PIN VSS",
        "    DIRECTION INOUT ;",
        "    USE GROUND ;",
        "    SHAPE ABUTMENT ;",
        "    PORT",
        "      LAYER met4 ;",
        f"        RECT {sx(-0.070):.3f} {sy(22.680):.3f} {sx(109.430):.3f} {sy(23.720):.3f} ;",
        "      LAYER met3 ;",
        f"        RECT {sx(-0.030):.3f} {sy(22.720):.3f} {sx(0.930):.3f} {sy(113.760):.3f} ;",
        "    END",
        "  END VSS",
        "  PIN VDD",
        "    DIRECTION INOUT ;",
        "    USE POWER ;",
        "    SHAPE ABUTMENT ;",
        "    PORT",
        "      LAYER met4 ;",
        f"        RECT {sx(1.430):.3f} {sy(24.080):.3f} {sx(110.930):.3f} {sy(25.120):.3f} ;",
        "      LAYER met3 ;",
        f"        RECT {sx(109.930):.3f} {sy(24.120):.3f} {sx(110.890):.3f} {sy(59.810):.3f} ;",
        "    END",
        "  END VDD",
        # Zero-leak OBS: covers 100% of internal GDS metal on li1..met4 flush against pin boundaries,
        # plus met5 keepout over both cim_comp_p and the dual MOM capacitor arrays!
        "  OBS",
        "    LAYER li1 ;",
        f"      RECT 0.000 0.000 {W:.3f} {H:.3f} ;",
        "    LAYER met1 ;",
        f"      RECT 0.000 0.000 {W:.3f} {H:.3f} ;",
        "    LAYER met2 ;",
        f"      RECT 0.000 {sy(0.500):.3f} {W:.3f} {H:.3f} ;",
        "    LAYER met3 ;",
        # Center body between VSS met3 port (right=1.000) and VDD met3 port (left=110.000)
        f"      RECT {sx(0.930):.3f} 0.000 {sx(109.930):.3f} {H:.3f} ;",
        # Left strip outside/below VSS met3 port (covers via3_2x2 left edge + cim_dig met3 at y=20.99..21.49!)
        f"      RECT 0.000 0.000 {sx(0.930):.3f} {sy(22.720):.3f} ;",
        f"      RECT 0.000 {sy(22.720):.3f} {sx(-0.030):.3f} {H:.3f} ;",
        # Right strip outside/below/above VDD met3 port (covers via3_2x2 right edge + MOM cap met3 at y=110.28..114.96!)
        f"      RECT {sx(109.930):.3f} 0.000 {W:.3f} {sy(24.120):.3f} ;",
        f"      RECT {sx(109.930):.3f} {sy(59.810):.3f} {W:.3f} {H:.3f} ;",
        f"      RECT {sx(110.890):.3f} {sy(24.120):.3f} {W:.3f} {sy(59.810):.3f} ;",
        "    LAYER met4 ;",
        f"      RECT 0.000 0.000 {W:.3f} {sy(22.680):.3f} ;",
        f"      RECT 0.000 {sy(25.120):.3f} {W:.3f} {H:.3f} ;",
        "    LAYER met5 ;",
        # Protect cim_comp_p and dual MOM cap arrays from chip-level met5 over-routing / fill
        f"      RECT {sx(45.000):.3f} {sy(25.500):.3f} {sx(66.500):.3f} {sy(63.000):.3f} ;",
        f"      RECT 0.000 {sy(72.000):.3f} {W:.3f} {H:.3f} ;",
        "  END",
        "END cim_col_adc",
        "",
        "END LIBRARY",
    ]
    lef_path = os.path.join(MACRO, "cim_col_adc.lef")
    with open(lef_path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote LEF: {lef_path} ({os.path.getsize(lef_path):,} B, 40 pins, ORIGIN 0 0)")


def build_libs():
    """Generate committee-hardened 3-corner NLDM Liberty (.lib) libraries from verified True RC-PEX."""
    # Notes on physical accuracy:
    #  1) ACT0..15 and W0..15 are UNLATCHED combinational inputs (DRV = AND3(ACT, W, PREB)).
    #     They MUST remain stable for the entire conversion window -> hold_falling = t_eoc_max + 0.5 ns!
    #  2) On PRE falling_edge, Q3..Q0 and EOC ONLY rise (already cleared to 0 during PRE=1).
    #     Spurious cell_fall on falling_edge removed; cell_fall lives ONLY on timing_type: clear (PRE rising)!
    #  3) Fast corner (ff_n40C_1v95) uses TRUE minimum rise times (Q3 Cycle-1 = 1.25 ns, Q2 = 3.0 ns,
    #     Q1 = 4.8 ns, Q0 = 6.6 ns, EOC k=0 = 7.90 ns) so downstream hold STA is physically conservative!
    #  4) Slow corner (ss_100C_1v60) puts 50 ps slew base at index_1=0.050 and 1.0 ns +5sigma (26.91 ns) at index_1=1.000
    #     (zero slew double-counting!).
    corners = [
        # name, proc, vdd, temp,
        # q_rise_50ps_dict (Q3,Q2,Q1,Q0,EOC), dslew_ns, reset_fall_ns, setup_ns, hold_full_ns, min_pre_hi_ns, e_pj, leak_nw, tr_out
        ("ss_100C_1v60", 1.0, 1.60, 100.0,
         {"Q3": 25.30, "Q2": 25.30, "Q1": 25.30, "Q0": 25.30, "EOC": 26.63},
         0.28, 1.80, 1.00, 27.40, 4.50, 7.42, 45.0, 0.35),
        ("tt_025C_1v80", 1.0, 1.80,  25.0,
         {"Q3": 13.40, "Q2": 13.40, "Q1": 13.40, "Q0": 13.40, "EOC": 14.03},
         0.18, 0.90, 0.50, 14.50, 2.00, 9.14,  8.0, 0.18),
        ("ff_n40C_1v95", 1.0, 1.95, -40.0,
         {"Q3":  1.25, "Q2":  3.00, "Q1":  4.80, "Q0":  6.60, "EOC":  7.90},
         0.10, 0.50, 0.30,  9.90, 1.20, 10.42, 2.0, 0.10),
    ]

    for cname, proc, vdd, temp, out_r, dslew, t_rst, t_su, t_hd_full, t_pw, e_pj, leak_nw, tr_out in corners:
        def tbl2x2(base, ds=0.20, dl=0.15):
            r0 = f"{base:.3f}, {base + dl:.3f}"
            r1 = f"{base + ds:.3f}, {base + ds + dl:.3f}"
            return f'("{r0}", "{r1}")'

        out_str = [
            f'library (cim_col_adc_{cname}) {{',
            '  delay_model : table_lookup;',
            '  time_unit : "1ns";',
            '  voltage_unit : "1V";',
            '  current_unit : "1mA";',
            '  capacitive_load_unit (1, pf);',
            '  pulling_resistance_unit : "1kohm";',
            '  leakage_power_unit : "1nW";',
            f'  nom_process : {proc:.3f};',
            f'  nom_voltage : {vdd:.3f};',
            f'  nom_temperature : {temp:.1f};',
            '  input_threshold_pct_rise : 50;',
            '  input_threshold_pct_fall : 50;',
            '  output_threshold_pct_rise : 50;',
            '  output_threshold_pct_fall : 50;',
            '  slew_lower_threshold_pct_rise : 20;',
            '  slew_upper_threshold_pct_rise : 80;',
            '  slew_lower_threshold_pct_fall : 20;',
            '  slew_upper_threshold_pct_fall : 80;',
            f'  operating_conditions ("{cname}") {{',
            f'    process : {proc:.3f};',
            f'    voltage : {vdd:.3f};',
            f'    temperature : {temp:.1f};',
            '  }',
            f'  default_operating_conditions : "{cname}";',
            '  lu_table_template (cim_delay_2x2) {',
            '    variable_1 : input_net_transition;',
            '    variable_2 : total_output_net_capacitance;',
            '    index_1 ("0.050, 1.000");',
            '    index_2 ("0.005, 0.050");',
            '  }',
            '  lu_table_template (cim_const_2x2) {',
            '    variable_1 : constrained_pin_transition;',
            '    variable_2 : related_pin_transition;',
            '    index_1 ("0.050, 1.000");',
            '    index_2 ("0.050, 1.000");',
            '  }',
            '  power_lut_template (cim_pwr_1x1) {',
            '    variable_1 : input_transition_time;',
            '    index_1 ("0.500");',
            '  }',
            '',
            '  cell (cim_col_adc) {',
            f'    area : {W * H:.2f};',
            '    dont_touch : true;',
            '    dont_use : true;',
            '    is_macro_cell : true;',
            f'    cell_leakage_power : {leak_nw:.2f};',
            '    pg_pin (VDD) { pg_type : primary_power; voltage_name : VDD; }',
            '    pg_pin (VSS) { pg_type : primary_ground; voltage_name : VSS; }',
            '    pin (PRE) {',
            '      direction : input;',
            '      clock : true;',
            '      capacitance : 0.0120;',
            '      related_power_pin : VDD;',
            '      related_ground_pin : VSS;',
            '      max_transition : 1.000;',
            f'      min_pulse_width_high : {t_pw:.3f};',
            f'      min_pulse_width_low : {t_hd_full + 0.60:.3f};',
            '      internal_power () {',
            f'        fall_power (cim_pwr_1x1) {{ values ("{e_pj:.3f}"); }}',
            f'        rise_power (cim_pwr_1x1) {{ values ("{e_pj * 0.15:.3f}"); }}',
            '      }',
            '    }',
        ]

        # ACT0..15 and W0..15: UNLATCHED combinational inputs -> MUST remain stable for ENTIRE conversion window!
        for pname in IN_PINS[1:]:
            out_str += [
                f'    pin ({pname}) {{',
                '      direction : input;',
                '      capacitance : 0.0030;',
                '      related_power_pin : VDD;',
                '      related_ground_pin : VSS;',
                '      timing () {',
                '        related_pin : "PRE";',
                '        timing_type : setup_falling;',
                f'        rise_constraint (cim_const_2x2) {{ values {tbl2x2(t_su, 0.10, 0.10)}; }}',
                f'        fall_constraint (cim_const_2x2) {{ values {tbl2x2(t_su, 0.10, 0.10)}; }}',
                '      }',
                '      timing () {',
                '        related_pin : "PRE";',
                '        timing_type : hold_falling;',
                f'        rise_constraint (cim_const_2x2) {{ values {tbl2x2(t_hd_full, 0.10, 0.10)}; }}',
                f'        fall_constraint (cim_const_2x2) {{ values {tbl2x2(t_hd_full, 0.10, 0.10)}; }}',
                '      }',
                '    }',
            ]

        # Outputs Q3..Q0, EOC: rise ONLY on PRE falling_edge; fall ONLY on PRE rising clear!
        for pname in OUT_PINS:
            tr = out_r[pname]
            out_str += [
                f'    pin ({pname}) {{',
                '      direction : output;',
                '      max_capacitance : 0.060;',
                '      related_power_pin : VDD;',
                '      related_ground_pin : VSS;',
                '      timing () {',
                '        related_pin : "PRE";',
                '        timing_type : falling_edge;',
                '        timing_sense : negative_unate;',
                f'        cell_rise (cim_delay_2x2) {{ values {tbl2x2(tr, dslew, 0.16)}; }}',
                f'        rise_transition (cim_delay_2x2) {{ values {tbl2x2(tr_out, 0.04, 0.16)}; }}',
                '      }',
                '      timing () {',
                '        related_pin : "PRE";',
                '        timing_type : clear;',
                '        timing_sense : negative_unate;',
                f'        cell_fall (cim_delay_2x2) {{ values {tbl2x2(t_rst, 0.10, 0.12)}; }}',
                f'        fall_transition (cim_delay_2x2) {{ values {tbl2x2(tr_out, 0.04, 0.16)}; }}',
                '      }',
                '    }',
            ]
        out_str += ['  }', '}']
        lib_path = os.path.join(LIB_DIR, f"cim_col_adc_{cname}.lib")
        with open(lib_path, "w", newline="\n") as f:
            f.write("\n".join(out_str) + "\n")
        print(f"Wrote LIB: {lib_path} ({os.path.getsize(lib_path):,} B)")


def build_verilog():
    sig_ports = IN_PINS + OUT_PINS

    # 1) Blackbox stub
    bb = [
        "// Synthesis & PnR Blackbox Stub for Sky130A Hard Analog/Mixed-Signal Macro cim_col_adc",
        "// Physical size: 111.00 x 114.96 um (ORIGIN 0 0) | 0 DRC, 0 Antenna, Netgen LVS match",
        "(* blackbox *)",
        "module cim_col_adc (",
        "`ifdef USE_POWER_PINS",
        "  inout wire VDD,",
        "  inout wire VSS,",
        "`endif",
    ]
    for idx, p in enumerate(sig_ports):
        d = "input  wire" if p in IN_PINS else "output wire"
        comma = "," if idx < len(sig_ports) - 1 else ""
        bb.append(f"  {d} {p}{comma}")
    bb += [");", "endmodule", ""]
    with open(os.path.join(VER_DIR, "cim_col_adc_bb.v"), "w", newline="\n") as f:
        f.write("\n".join(bb))

    # 2) Behavioral + timing-accurate co-sim model WITH live mid-conversion ACT/W stability violation detection!
    beh = [
        "`timescale 1ns / 1ps",
        "// Behavioral & Timing-Accurate Co-Simulation Model for cim_col_adc (Sky130A Hard Macro)",
        "// Silicon-accurate rules enforced:",
        "//   - PRE=1: precharge & async reset (Q3..Q0 = 0, EOC = 0)",
        "//   - ACT0..15 & W0..15 are UNLATCHED combinational inputs: changing ACT or W while PRE=0",
        "//     corrupts CBL mid-conversion -> model immediately drives Q/EOC to X and flags $error!",
        "//   - WFS verified operating range (k=0..8): exact Q[3:0]=k, EOC rises at T_CONV_BASE_NS + k*T_CONV_STEP_NS",
        "//   - Extended range (k=9..12): outside verified WFS RC-PEX spec -> outputs X (requires WFS encoding!)",
        "//   - Headroom saturation (k=13..15): pMOS comparator stalls -> EOC stays 0 (requires RTL timeout!)",
        "module cim_col_adc #(",
        "  parameter real T_CONV_BASE_NS = 22.40,",
        "  parameter real T_CONV_STEP_NS = 0.426,",
        "  parameter real T_RESET_NS     = 1.20,",
        "  parameter integer SILENCE_VIOL_MSG = 0",
        ") (",
        "`ifdef USE_POWER_PINS",
        "  inout wire VDD,",
        "  inout wire VSS,",
        "`endif",
    ]
    for idx, p in enumerate(sig_ports):
        d = "input  wire" if p in IN_PINS else "output reg "
        comma = "," if idx < len(sig_ports) - 1 else ""
        beh.append(f"  {d} {p}{comma}")
    beh += [
        ");",
        "  wire [15:0] act_vec = {ACT15,ACT14,ACT13,ACT12,ACT11,ACT10,ACT9,ACT8,ACT7,ACT6,ACT5,ACT4,ACT3,ACT2,ACT1,ACT0};",
        "  wire [15:0] w_vec   = {W15,W14,W13,W12,W11,W10,W9,W8,W7,W6,W5,W4,W3,W2,W1,W0};",
        "  integer i;",
        "  integer popcnt;",
        "  real    t_dly;",
        "  reg [3:0] q_latched;",
        "  reg     conv_active;",
        "  reg     input_corrupted;",
        "  event   conv_abort;",
        "",
        "  initial begin",
        "    {Q3, Q2, Q1, Q0, EOC} = 5'b00000;",
        "    conv_active = 1'b0;",
        "    input_corrupted = 1'b0;",
        "  end",
        "",
        "  // Live mid-conversion stability monitor: ACT/W MUST stay stable while PRE=0!",
        "  always @(act_vec or w_vec) begin",
        "    if (PRE === 1'b0 && conv_active) begin",
        "      input_corrupted = 1'b1;",
        "      -> conv_abort;",
        "      {Q3, Q2, Q1, Q0, EOC} <= 5'bxxxxx;",
        '      if (!SILENCE_VIOL_MSG) $display("ERROR [%0t] cim_col_adc: ACT/W toggled while PRE=0 (unlatched bitcell CBL corruption!)", $time);',
        "    end",
        "  end",
        "",
        "  always @(posedge PRE) begin",
        "    conv_active = 1'b0;",
        "    input_corrupted = 1'b0;",
        "    -> conv_abort;",
        "    #(T_RESET_NS);",
        "    if (PRE === 1'b1) begin",
        "      {Q3, Q2, Q1, Q0, EOC} <= 5'b00000;",
        "    end",
        "  end",
        "",
        "  always @(negedge PRE) begin : conv_blk",
        "    conv_active = 1'b1;",
        "    input_corrupted = 1'b0;",
        "    popcnt = 0;",
        "    for (i = 0; i < 16; i = i + 1)",
        "      popcnt = popcnt + ((act_vec[i] === 1'b1 && w_vec[i] === 1'b1) ? 1 : 0);",
        "    if (popcnt <= 8) begin",
        "      t_dly = T_CONV_BASE_NS + popcnt * T_CONV_STEP_NS;",
        "      q_latched = popcnt[3:0];",
        "      fork : wait_or_abort",
        "        begin",
        "          #(t_dly);",
        "          if (PRE === 1'b0 && !input_corrupted) begin",
        "            {Q3, Q2, Q1, Q0} <= q_latched;",
        "            EOC <= 1'b1;",
        "          end",
        "          conv_active = 1'b0;",
        "          disable wait_or_abort;",
        "        end",
        "        begin",
        "          @(conv_abort);",
        "          conv_active = 1'b0;",
        "          disable wait_or_abort;",
        "        end",
        "      join",
        "    end else if (popcnt <= 12) begin",
        "      // Outside verified WFS [0..8] RC-PEX operating range -> uncharacterized (abortable on PRE=1)",
        "      fork : wait_ext",
        "        begin",
        "          #(T_CONV_BASE_NS + 8.0 * T_CONV_STEP_NS);",
        "          if (PRE === 1'b0 && !input_corrupted) {Q3, Q2, Q1, Q0, EOC} <= 5'bxxxxx;",
        "          conv_active = 1'b0;",
        "          disable wait_ext;",
        "        end",
        "        begin",
        "          @(conv_abort);",
        "          conv_active = 1'b0;",
        "          disable wait_ext;",
        "        end",
        "      join",
        "    end",
        "    // k=13..15: exceeds pMOS comparator headroom -> EOC remains 0 (matches SPICE!)",
        "  end",
        "endmodule",
        "",
    ]
    with open(os.path.join(VER_DIR, "cim_col_adc.v"), "w", newline="\n") as f:
        f.write("\n".join(beh))

    # 3) Self-checking testbench (WFS k=0..8, headroom stall k=13..15, mid-conv ACT toggle X-detection, PRE reset!)
    tb = [
        "`timescale 1ns / 1ps",
        "module tb_cim_col_adc_macro;",
        "  reg PRE;",
        "  reg [15:0] act_vec, w_vec;",
        "  wire Q3, Q2, Q1, Q0, EOC;",
        "  wire [3:0] q_bus = {Q3, Q2, Q1, Q0};",
        "  integer k, pass_wfs, fail_cnt;",
        "  real t_start, t_eoc;",
        "",
        "  cim_col_adc #(.SILENCE_VIOL_MSG(1)) dut (",
        "    .PRE(PRE),",
        "    " + ", ".join(f".ACT{i}(act_vec[{i}])" for i in range(16)) + ",",
        "    " + ", ".join(f".W{i}(w_vec[{i}])" for i in range(16)) + ",",
        "    .Q3(Q3), .Q2(Q2), .Q1(Q1), .Q0(Q0), .EOC(EOC)",
        "  );",
        "",
        "  initial begin",
        "    PRE = 1'b1; w_vec = 16'hFFFF; act_vec = 16'h0000;",
        "    pass_wfs = 0; fail_cnt = 0;",
        "    #10;",
        "    for (k = 0; k <= 15; k = k + 1) begin",
        "      if (k >= 9 && k <= 12) continue;",
        "      PRE = 1'b1;",
        "      act_vec = (k == 0) ? 16'h0000 : ((16'h0001 << k) - 16'h0001);",
        "      #10;",
        "      if (EOC !== 1'b0 || q_bus !== 4'd0) begin",
        '        $display("FAIL reset before k=%0d", k); fail_cnt = fail_cnt + 1;',
        "      end",
        "      t_start = $realtime; PRE = 1'b0;",
        "      fork : wait_eoc",
        "        begin @(posedge EOC); t_eoc = $realtime - t_start; disable wait_eoc; end",
        "        begin #35; t_eoc = -1.0; disable wait_eoc; end",
        "      join",
        "      if (k <= 8) begin",
        "        if (EOC === 1'b1 && q_bus === k[3:0] && t_eoc < 28.0) begin",
        "          pass_wfs = pass_wfs + 1;",
        '          $display("PASS WFS k=%2d -> Q=%2d, t_EOC=%6.2f ns", k, q_bus, t_eoc);',
        "        end else begin",
        '          $display("FAIL WFS k=%2d -> EOC=%b Q=%0d t=%.2f", k, EOC, q_bus, t_eoc); fail_cnt = fail_cnt + 1;',
        "        end",
        "      end else begin",
        "        if (EOC === 1'b0) $display(\"PASS SAT k=%2d -> EOC=0 (headroom stall)\", k);",
        "        else begin $display(\"FAIL SAT k=%2d\", k); fail_cnt = fail_cnt + 1; end",
        "      end",
        "    end",
        "    // Mid-conversion ACT toggle test -> MUST drive X!",
        "    PRE = 1'b1; act_vec = 16'h000F; #10;",
        "    PRE = 1'b0; #5; act_vec = 16'h00FF; #1;",
        "    if (EOC === 1'bx && q_bus === 4'bxxxx) $display(\"PASS VIOL mid-conversion ACT toggle -> X-corrupted\");",
        "    else begin $display(\"FAIL VIOL expected X got EOC=%b Q=%b\", EOC, q_bus); fail_cnt = fail_cnt + 1; end",
        "    PRE = 1'b1; #5;",
        "    if (EOC === 1'b0 && q_bus === 4'b0000) $display(\"PASS RECOV PRE=1 clears X-corruption\");",
        "    else begin $display(\"FAIL RECOV after PRE=1\"); fail_cnt = fail_cnt + 1; end",
        '    $display("MACRO_TB_SUMMARY: WFS=%0d/9 fails=%0d", pass_wfs, fail_cnt);',
        "    if (pass_wfs == 9 && fail_cnt == 0) $finish; else $fatal(1);",
        "  end",
        "endmodule",
        "",
    ]
    with open(os.path.join(VER_DIR, "tb_cim_col_adc_macro.v"), "w", newline="\n") as f:
        f.write("\n".join(tb))
    print(f"Wrote Verilog deliverables in {VER_DIR}")


def build_readme():
    md = """# `cim_col_adc` — Sky130A Hard Analog/Mixed-Signal IP Macro

16-Row Charge-Domain Compute-In-Memory (CIM) Column + 4-Bit pMOS-Only WFS SAR ADC (`0` Magic DRC, `0` Antenna, `0` KLayout MR DRC, Netgen LVS match `407/407` with `352` `cim_ucap`, `-0.47%` cap-conserved True Connected RC-PEX, `5.59–6.88σ` comparator MC, `28/28` `ff_mm` settling MC `> 11σ`).

## Package Contents
- `cim_col_adc.gds` — Re-originated signoff GDSII: `(0.000, 0.000) → (111.000, 114.960) µm` (exact match to `ORIGIN 0 0` LEF)
- `cim_col_adc.lef` — LEF 5.7 abstract (`CLASS BLOCK`, `ORIGIN 0.000 0.000`, `SIZE 111.000 BY 114.960`, 38 bottom-edge `met2` pins, full-coverage `OBS` on `li1..met4` + `met5` keepout over `cim_comp_p` and MOM arrays)
- `lib/cim_col_adc_{ss_100C_1v60,tt_025C_1v80,ff_n40C_1v95}.lib` — 3-corner NLDM Liberty (full-conversion `hold_falling` on unlatched `ACT`/`W`, true Cycle-1 `Q3..Q0` & `k=0` `EOC` fast-corner min-delays, `clear`-only output fall arcs)
- `verilog/{cim_col_adc_bb.v,cim_col_adc.v,tb_cim_col_adc_macro.v}` — Blackbox stub (`USE_POWER_PINS`), behavioral co-sim model with live mid-conversion `ACT`/`W` violation detection, and self-checking testbench

## Integration Requirements (Chip-Level)
1. **STA Corner Usage:** Use `ss_100C_1v60.lib` for **max/setup** signoff (`t_EOC ≤ 26.91 ns` at `1.0 ns` slew, `min_pulse_width_high = 4.50 ns`) and `ff_n40C_1v95.lib` for **min/hold** signoff (`Q3` Cycle-1 `1.25 ns`, `k=0` `EOC` `7.90 ns`). Do not run setup on `ff` or hold on `ss`.
2. **Unlatched `ACT0..15` & `W0..15` Stability:** Bitcells drive `DRV = AND3(ACT, W, PREB)` with **no input latch**. All `ACT*` and `W*` inputs MUST remain stable throughout the entire `PRE = 0` conversion window (`hold_falling = 27.40 ns` at `ss`).
3. **RTL `EOC` Timeout / Clamping:** Valid WFS range is `k = 0..8` (`t_EOC ≤ 25.81 ns` nom / `26.91 ns` `+5σ` at `ss 100 °C 1.60 V, 1.0 ns PRE`). Out-of-range codes `k = 13..15` stall `EOC = 0`; wrap with a `28–30 ns` digital timeout.
4. **Power Strapping (`met4`/`met3`):** Internal `met4` `VDD`/`VSS` stripes are `1.04 µm` tall (below Sky130A `1.18 µm` `via4.1 + 2×via4.4` minimum), and LEF `OBS met4` sits flush against them. In a LEF-based PnR flow, connect chip power on the exposed `met4`/`met3` pins at the macro edges (for `met5`/`via4` strapping, use `cim_bank_16x4`, which widens `met4` locally at the layout level).
5. **Metal Fill Keepout:** Exclude or apply strictly L/R-symmetric dummy fill over the dual MOM cap arrays (`y = 72..115 µm`) and `cim_comp_p` (`x = 45..66.5 µm, y = 25.5..63 µm`).
"""
    with open(os.path.join(MACRO, "README.md"), "w", newline="\n") as f:
        f.write(md)


if __name__ == "__main__":
    build_reorigined_gds()
    build_lef()
    build_libs()
    build_verilog()
    build_readme()
    print("=== Hard IP Macro Packaging Complete ===")
