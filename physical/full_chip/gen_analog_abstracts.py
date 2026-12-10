#!/usr/bin/env python3
"""Generate preliminary LEF 5.8 and Liberty (.lib) black-box abstracts for the
mixed-signal macros (cim_sram_array and sar_adc10_col_bank) so top-level
floorplanning and inter-macro OpenSTA can link cim_soc_top."""
from pathlib import Path

OUT_DIR = Path(__file__).resolve().parent / "abstracts"
OUT_DIR.mkdir(parents=True, exist_ok=True)


def bus_pins(name: str, msb: int, lsb: int = 0) -> list[str]:
    return [f"{name}[{i}]" for i in range(lsb, msb + 1)]


CIM_PORTS = [
    ("clk", "input", 1, True),
    ("rst_n", "input", 1, False),
    ("cmd_valid", "input", 1, False),
    ("cmd_op", "input", 3, False),
    ("cmd_bank", "input", 3, False),
    ("cmd_row", "input", 4, False),
    ("cmd_grp", "input", 2, False),
    ("cmd_col", "input", 4, False),
    ("cmd_accum", "input", 1, False),
    ("cmd_rd_quant", "input", 1, False),
    ("cmd_wdata", "input", 32, False),
    ("cfg_reg", "input", 32, False),
    ("dma_cmd_valid", "input", 1, False),
    ("dma_cmd_op", "input", 3, False),
    ("dma_cmd_bank", "input", 3, False),
    ("dma_cmd_row", "input", 4, False),
    ("dma_cmd_grp", "input", 2, False),
    ("dma_cmd_wdata", "input", 32, False),
    ("dma_cmd_gnt", "output", 1, False),
    ("sar_enable", "input", 1, False),
    ("bitsliced_1b", "input", 1, False),
    ("wfs_enable", "input", 1, False),
    ("sar_all_eoc", "input", 1, False),
    ("sar_cal_flat", "input", 512, False),
    ("sar_start", "output", 1, False),
    ("bl_charge_flat", "output", 512, False),
    ("cim_busy", "output", 1, False),
    ("cim_done", "output", 1, False),
    ("rd_data", "output", 32, False),
]

SAR_PORTS = [
    ("clk", "input", 1, True),
    ("rst_n", "input", 1, False),
    ("sar_start", "input", 1, False),
    ("bl_charge_flat", "input", 512, False),
    ("sar_enable", "output", 1, False),
    ("bitsliced_1b", "output", 1, False),
    ("wfs_enable", "output", 1, False),
    ("sar_eoc", "output", 16, False),
    ("sar_all_eoc", "output", 1, False),
    ("sar_cal_flat", "output", 512, False),
    ("mmio_we", "input", 1, False),
    ("mmio_addr", "input", 8, False),
    ("mmio_wdata", "input", 32, False),
    ("mmio_rdata", "output", 32, False),
]


def write_lib(cell: str, ports, area: float, corner: str, volt: float, temp: float,
              clk2q: float, setup_t: float, hold_t: float):
    lines = [
        f"library ({cell}_{corner}) {{",
        "  delay_model : table_lookup;",
        '  time_unit : "1ns";',
        '  voltage_unit : "1V";',
        '  current_unit : "1mA";',
        '  capacitive_load_unit (1, pf);',
        '  pulling_resistance_unit : "1kohm";',
        f"  nom_process : 1.0;",
        f"  nom_voltage : {volt};",
        f"  nom_temperature : {temp};",
        "  default_max_transition : 1.50;",
        "  slew_lower_threshold_pct_rise : 20;",
        "  slew_upper_threshold_pct_rise : 80;",
        "  slew_lower_threshold_pct_fall : 20;",
        "  slew_upper_threshold_pct_fall : 80;",
        "  input_threshold_pct_rise : 50;",
        "  input_threshold_pct_fall : 50;",
        "  output_threshold_pct_rise : 50;",
        "  output_threshold_pct_fall : 50;",
        "  lu_table_template (delay_1x1) {",
        "    variable_1 : input_net_transition;",
        "    variable_2 : total_output_net_capacitance;",
        '    index_1 ("0.5");',
        '    index_2 ("0.05");',
        "  }",
        "  lu_table_template (constraint_1x1) {",
        "    variable_1 : constrained_pin_transition;",
        "    variable_2 : related_pin_transition;",
        '    index_1 ("0.5");',
        '    index_2 ("0.5");',
        "  }",
    ]
    # Emit bus types
    seen_w = sorted({w for _, _, w, _ in ports if w > 1})
    for w in seen_w:
        lines += [
            f"  type (bus_{w}) {{",
            "    base_type : array;",
            "    data_type : bit;",
            f"    bit_width : {w};",
            f"    bit_from : {w - 1};",
            "    bit_to : 0;",
            "    downto : true;",
            "  }",
        ]
    lines += [
        f"  cell ({cell}) {{",
        f"    area : {area:.2f};",
        "    dont_touch : true;",
        "    dont_use : true;",
    ]
    for name, direction, width, is_clk in ports:
        if width == 1:
            lines.append(f"    pin ({name}) {{")
            lines.append(f"      direction : {direction};")
            if is_clk:
                lines.append("      clock : true;")
                lines.append("      capacitance : 0.05;")
            elif direction == "input":
                lines.append("      capacitance : 0.02;")
                lines += [
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : setup_rising;",
                    f'        rise_constraint (constraint_1x1) {{ values ("{setup_t:.3f}"); }}',
                    f'        fall_constraint (constraint_1x1) {{ values ("{setup_t:.3f}"); }}',
                    "      }",
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : hold_rising;",
                    f'        rise_constraint (constraint_1x1) {{ values ("{hold_t:.3f}"); }}',
                    f'        fall_constraint (constraint_1x1) {{ values ("{hold_t:.3f}"); }}',
                    "      }",
                ]
            else:
                lines.append("      max_capacitance : 0.25;")
                lines += [
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : rising_edge;",
                    f'        cell_rise (delay_1x1) {{ values ("{clk2q:.3f}"); }}',
                    f'        cell_fall (delay_1x1) {{ values ("{clk2q:.3f}"); }}',
                    '        rise_transition (delay_1x1) { values ("0.300"); }',
                    '        fall_transition (delay_1x1) { values ("0.300"); }',
                    "      }",
                ]
                if cell == "cim_sram_array" and name == "dma_cmd_gnt":
                    comb_d = 0.800 if volt < 1.7 else (0.250 if volt > 1.9 else 0.400)
                    lines += [
                        "      timing () {",
                        '        related_pin : "cmd_valid";',
                        "        timing_sense : negative_unate;",
                        f'        cell_rise (delay_1x1) {{ values ("{comb_d:.3f}"); }}',
                        f'        cell_fall (delay_1x1) {{ values ("{comb_d:.3f}"); }}',
                        '        rise_transition (delay_1x1) { values ("0.300"); }',
                        '        fall_transition (delay_1x1) { values ("0.300"); }',
                        "      }",
                    ]
            lines.append("    }")
        else:
            lines.append(f"    bus ({name}) {{")
            lines.append(f"      bus_type : bus_{width};")
            lines.append(f"      direction : {direction};")
            if direction == "input":
                lines.append("      capacitance : 0.02;")
                lines += [
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : setup_rising;",
                    f'        rise_constraint (constraint_1x1) {{ values ("{setup_t:.3f}"); }}',
                    f'        fall_constraint (constraint_1x1) {{ values ("{setup_t:.3f}"); }}',
                    "      }",
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : hold_rising;",
                    f'        rise_constraint (constraint_1x1) {{ values ("{hold_t:.3f}"); }}',
                    f'        fall_constraint (constraint_1x1) {{ values ("{hold_t:.3f}"); }}',
                    "      }",
                ]
            else:
                lines.append("      max_capacitance : 0.25;")
                lines += [
                    "      timing () {",
                    '        related_pin : "clk";',
                    "        timing_type : rising_edge;",
                    f'        cell_rise (delay_1x1) {{ values ("{clk2q:.3f}"); }}',
                    f'        cell_fall (delay_1x1) {{ values ("{clk2q:.3f}"); }}',
                    '        rise_transition (delay_1x1) { values ("0.300"); }',
                    '        fall_transition (delay_1x1) { values ("0.300"); }',
                    "      }",
                ]
                if cell == "cim_sram_array" and name == "dma_cmd_gnt":
                    comb_d = 0.800 if volt < 1.7 else (0.250 if volt > 1.9 else 0.400)
                    lines += [
                        "      timing () {",
                        '        related_pin : "cmd_valid";',
                        "        timing_sense : negative_unate;",
                        f'        cell_rise (delay_1x1) {{ values ("{comb_d:.3f}"); }}',
                        f'        cell_fall (delay_1x1) {{ values ("{comb_d:.3f}"); }}',
                        '        rise_transition (delay_1x1) { values ("0.300"); }',
                        '        fall_transition (delay_1x1) { values ("0.300"); }',
                        "      }",
                    ]
            lines.append("    }")
    lines += ["  }", "}", ""]
    out = OUT_DIR / f"{cell}__{corner}.lib"
    out.write_text("\n".join(lines), encoding="utf-8")
    print(f"Wrote {out}")


def write_lef(cell: str, ports, w_um: float, h_um: float):
    lines = [
        "VERSION 5.8 ;",
        'BUSBITCHARS "[]" ;',
        'DIVIDERCHAR "/" ;',
        f"MACRO {cell}",
        "  CLASS BLOCK ;",
        "  ORIGIN 0.0 0.0 ;",
        f"  FOREIGN {cell} 0.0 0.0 ;",
        f"  SIZE {w_um:.3f} BY {h_um:.3f} ;",
        "  SYMMETRY X Y R90 ;",
    ]
    # Place scalar + bus bit pins evenly around the perimeter (west/south/east/north)
    all_pins = []
    for name, direction, width, _ in ports:
        d = "INPUT" if direction == "input" else "OUTPUT"
        if width == 1:
            all_pins.append((name, d))
        else:
            for b in range(width):
                all_pins.append((f"{name}[{b}]", d))
    pitch = max(0.46, min(1.38, (2.0 * (w_um + h_um) - 40.0) / max(1, len(all_pins))))
    # Distribute on West (x=0), South (y=0), East (x=w), North (y=h)
    per_edge = (len(all_pins) + 3) // 4
    for idx, (pname, pdir) in enumerate(all_pins):
        edge = idx // per_edge
        pos = 10.0 + (idx % per_edge) * ((h_um - 20.0) / max(1, per_edge))
        pos_x = 10.0 + (idx % per_edge) * ((w_um - 20.0) / max(1, per_edge))
        if edge == 0:
            layer, rect = "met3", f"0.000 {pos:.3f} 0.600 {pos + 0.300:.3f}"
        elif edge == 1:
            layer, rect = "met2", f"{pos_x:.3f} 0.000 {pos_x + 0.300:.3f} 0.600"
        elif edge == 2:
            layer, rect = "met3", f"{w_um - 0.600:.3f} {pos:.3f} {w_um:.3f} {pos + 0.300:.3f}"
        else:
            layer, rect = "met2", f"{pos_x:.3f} {h_um - 0.600:.3f} {pos_x + 0.300:.3f} {h_um:.3f}"
        lines += [
            f"  PIN {pname}",
            f"    DIRECTION {pdir} ;",
            "    USE SIGNAL ;",
            "    PORT",
            f"      LAYER {layer} ;",
            f"        RECT {rect} ;",
            "    END",
            f"  END {pname}",
        ]
    # Power pins on met4
    lines += [
        "  PIN VPWR",
        "    DIRECTION INOUT ;",
        "    USE POWER ;",
        "    SHAPE ABUTMENT ;",
        "    PORT",
        "      LAYER met4 ;",
        f"        RECT 10.000 10.000 13.000 {h_um - 10.000:.3f} ;",
        "    END",
        "  END VPWR",
        "  PIN VGND",
        "    DIRECTION INOUT ;",
        "    USE GROUND ;",
        "    SHAPE ABUTMENT ;",
        "    PORT",
        "      LAYER met4 ;",
        f"        RECT {w_um - 13.000:.3f} 10.000 {w_um - 10.000:.3f} {h_um - 10.000:.3f} ;",
        "    END",
        "  END VGND",
        "  OBS",
        "    LAYER li1 ;",
        f"      RECT 1.000 1.000 {w_um - 1.000:.3f} {h_um - 1.000:.3f} ;",
        "    LAYER met1 ;",
        f"      RECT 1.000 1.000 {w_um - 1.000:.3f} {h_um - 1.000:.3f} ;",
        "    LAYER met2 ;",
        f"      RECT 1.000 1.000 {w_um - 1.000:.3f} {h_um - 1.000:.3f} ;",
        "    LAYER met3 ;",
        f"      RECT 1.000 1.000 {w_um - 1.000:.3f} {h_um - 1.000:.3f} ;",
        "  END",
        f"END {cell}",
        "END LIBRARY",
        "",
    ]
    out = OUT_DIR / f"{cell}.lef"
    out.write_text("\n".join(lines), encoding="utf-8")
    print(f"Wrote {out}")


if __name__ == "__main__":
    write_lef("cim_sram_array", CIM_PORTS, 320.0, 320.0)
    write_lef("sar_adc10_col_bank", SAR_PORTS, 320.0, 220.0)
    # Conservative SS (100C, 1.60V), TT (25C, 1.80V), and FF (-40C, 1.95V) timing abstracts
    write_lib("cim_sram_array", CIM_PORTS, 102400.0, "ss_100C_1v60", 1.60, 100.0, clk2q=4.50, setup_t=1.20, hold_t=0.20)
    write_lib("cim_sram_array", CIM_PORTS, 102400.0, "tt_025C_1v80", 1.80, 25.0,  clk2q=2.50, setup_t=0.70, hold_t=0.10)
    write_lib("cim_sram_array", CIM_PORTS, 102400.0, "ff_n40C_1v95", 1.95, -40.0, clk2q=1.80, setup_t=0.50, hold_t=0.10)
    write_lib("sar_adc10_col_bank", SAR_PORTS, 70400.0, "ss_100C_1v60", 1.60, 100.0, clk2q=4.50, setup_t=1.20, hold_t=0.20)
    write_lib("sar_adc10_col_bank", SAR_PORTS, 70400.0, "tt_025C_1v80", 1.80, 25.0,  clk2q=2.50, setup_t=0.70, hold_t=0.10)
    write_lib("sar_adc10_col_bank", SAR_PORTS, 70400.0, "ff_n40C_1v95", 1.95, -40.0, clk2q=1.80, setup_t=0.50, hold_t=0.10)
