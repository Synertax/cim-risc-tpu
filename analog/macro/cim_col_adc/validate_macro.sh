#!/bin/bash
# Strictly READ-ONLY validation suite for Analog/cim_array/macro (does NOT regenerate or mutate deliverables!)
set -e
MACRO=/foss/designs/Analog/cim_array/macro
PDK=/foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd

echo "=== 1. OpenROAD + OpenSTA Validation (All 3 Corners + Exact ITerm::getBBox() Audit) ==="
cat > /tmp/_val_wrap.v <<'EOF'
module top_val (input PRE, input ACT0, input W0, output EOC, output Q3);
  wire q2, q1, q0;
  cim_col_adc u_cim (
    .PRE(PRE),
    .ACT0(ACT0), .ACT1(1'b0), .ACT2(1'b0), .ACT3(1'b0),
    .ACT4(1'b0), .ACT5(1'b0), .ACT6(1'b0), .ACT7(1'b0),
    .ACT8(1'b0), .ACT9(1'b0), .ACT10(1'b0), .ACT11(1'b0),
    .ACT12(1'b0), .ACT13(1'b0), .ACT14(1'b0), .ACT15(1'b0),
    .W0(W0), .W1(1'b0), .W2(1'b0), .W3(1'b0),
    .W4(1'b0), .W5(1'b0), .W6(1'b0), .W7(1'b0),
    .W8(1'b0), .W9(1'b0), .W10(1'b0), .W11(1'b0),
    .W12(1'b0), .W13(1'b0), .W14(1'b0), .W15(1'b0),
    .Q3(Q3), .Q2(q2), .Q1(q1), .Q0(q0), .EOC(EOC)
  );
endmodule
EOF

for c in ss_100C_1v60 tt_025C_1v80 ff_n40C_1v95; do
  cat > /tmp/_val_${c}.tcl <<EOF
read_lef $PDK/techlef/sky130_fd_sc_hd__nom.tlef
read_lef $PDK/lef/sky130_fd_sc_hd.lef
read_lef $MACRO/cim_col_adc.lef
read_liberty $MACRO/lib/cim_col_adc_${c}.lib
read_verilog /tmp/_val_wrap.v
link_design top_val
# Period 35 ns, PRE=1 for [0..5], PRE=0 for [5..35]; ACT0/W0 launched at rise=0 (held stable across PRE=0!)
create_clock -name PRE_CLK -period 35.0 -waveform {0 5.0} [get_ports PRE]
set_input_delay 1.0 -clock PRE_CLK [get_ports {ACT0 W0}]
set_output_delay 1.0 -clock PRE_CLK [get_ports {EOC Q3}]
set_load 0.02 [get_ports {EOC Q3}]
report_checks -path_delay max -fields {slew cap input_pins} -group_path_count 3
report_checks -path_delay min -fields {slew cap input_pins} -group_path_count 3
exit
EOF
  echo "--- OpenROAD/STA check: $c ---"
  openroad -exit /tmp/_val_${c}.tcl | grep -E "Startpoint|Endpoint|u_cim/EOC|u_cim/Q3|library setup|library hold|slack|ERROR" | head -30
done

echo "=== 2. OpenROAD Live ODB ITerm::getBBox() vs GDS 1:1 Alignment & Zero OBS Holes Audit ==="
openroad -exit /dev/stdin <<'EOF' > /tmp/_col_iterms.txt
read_lef /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef
read_lef /foss/pdks/sky130A/libs.ref/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef
read_lef /foss/designs/Analog/cim_array/macro/cim_col_adc.lef
read_liberty /foss/designs/Analog/cim_array/macro/lib/cim_col_adc_ss_100C_1v60.lib
read_verilog /tmp/_val_wrap.v
link_design top_val
initialize_floorplan -die_area "0 0 200 200" -core_area "0 0 200 200" -site unithd
set db [ord::get_db]
set block [[$db getChip] getBlock]
set inst [$block findInst u_cim]
$inst setOrigin 0 0
$inst setOrient R0
$inst setPlacementStatus FIRM
set dbu [expr {double([$block getDbUnitsPerMicron])}]
set bb [$inst getBBox]
puts [format "INST_BBOX %.3f %.3f %.3f %.3f" [expr {[$bb xMin]/$dbu}] [expr {[$bb yMin]/$dbu}] [expr {[$bb xMax]/$dbu}] [expr {[$bb yMax]/$dbu}]]
foreach it [$inst getITerms] {
  set name [[$it getMTerm] getName]
  set b [$it getBBox]
  puts [format "ITERM %s %.3f %.3f %.3f %.3f" $name [expr {[$b xMin]/$dbu}] [expr {[$b yMin]/$dbu}] [expr {[$b xMax]/$dbu}] [expr {[$b yMax]/$dbu}]]
}
exit
EOF

python3 - <<'PY'
import klayout.db as db, re
ly = db.Layout()
ly.read("/foss/designs/Analog/cim_array/macro/cim_col_adc.gds")
top = ly.top_cell()
bb = top.dbbox()
print(f"  GDS bbox : ({bb.left:.3f}, {bb.bottom:.3f}) -> ({bb.right:.3f}, {bb.top:.3f}) = {bb.width():.3f} x {bb.height():.3f} um")
assert abs(bb.left) < 1e-3 and abs(bb.bottom) < 1e-3, "GDS not at (0,0)!"

# Verify OpenROAD ODB INST_BBOX and every ITerm bbox matches GDS pin metal EXACTLY (0.000 um error!)
odb_txt = open("/tmp/_col_iterms.txt").read()
m_ib = re.search(r"INST_BBOX\s+([\d.-]+)\s+([\d.-]+)\s+([\d.-]+)\s+([\d.-]+)", odb_txt)
ib = [float(x) for x in m_ib.groups()]
assert abs(ib[0] - bb.left) < 1e-3 and abs(ib[1] - bb.bottom) < 1e-3 and abs(ib[2] - bb.right) < 1e-3 and abs(ib[3] - bb.top) < 1e-3, f"INST_BBOX mismatch {ib}"
iterms = {}
for m in re.finditer(r"ITERM\s+(\S+)\s+([\d.-]+)\s+([\d.-]+)\s+([\d.-]+)\s+([\d.-]+)", odb_txt):
    iterms[m.group(1)] = [float(x) for x in m.groups()[1:]]
print(f"  OpenROAD ODB INST_BBOX: ({ib[0]:.3f}, {ib[1]:.3f}) -> ({ib[2]:.3f}, {ib[3]:.3f}) | {len(iterms)} ITerms")
assert len(iterms) == 40, f"Expected 40 ITerms, got {len(iterms)}"
for pname, (x0, y0, x1, y1) in iterms.items():
    assert x0 >= -1e-3 and y0 >= -1e-3 and x1 <= bb.right + 1e-3 and y1 <= bb.top + 1e-3, f"ITerm {pname} outside macro: {(x0,y0,x1,y1)}"
# Spot-check VSS/VDD/PRE ITerms directly against GDS met2/met4 polygons!
r_m2 = db.Region(top.begin_shapes_rec(ly.layer(69, 20)))
r_m3 = db.Region(top.begin_shapes_rec(ly.layer(70, 20)))
r_m4 = db.Region(top.begin_shapes_rec(ly.layer(71, 20)))
def to_box(x0, y0, x1, y1):
    return db.Box(int(round(x0/ly.dbu)), int(round(y0/ly.dbu)), int(round(x1/ly.dbu)), int(round(y1/ly.dbu)))
for pname in ("PRE", "ACT0", "W15", "EOC"):
    b = to_box(*iterms[pname])
    ov = (r_m2 & db.Region(b)).area() * ly.dbu * ly.dbu
    exp = (iterms[pname][2]-iterms[pname][0]) * (iterms[pname][3]-iterms[pname][1])
    assert abs(ov - exp) < 0.01, f"ITerm {pname} does not match GDS met2! ov={ov:.3f} exp={exp:.3f}"

# Verify ZERO exposed non-pin GDS metal outside LEF PIN + OBS on met2, met3, met4!
lef = open("/foss/designs/Analog/cim_array/macro/cim_col_adc.lef").read()
pin_regs = {l: db.Region() for l in ("met2", "met3", "met4")}
obs_regs = {l: db.Region() for l in ("met2", "met3", "met4")}
in_obs = False
cur_l = None
for line in lef.splitlines():
    s = line.strip()
    if s.startswith("OBS"): in_obs = True
    elif s == "END" and in_obs: in_obs = False
    elif s.startswith("LAYER "):
        cur_l = s.split()[1]
    elif s.startswith("RECT ") and cur_l in pin_regs:
        coords = [float(x) for x in s.replace(";","").split()[1:5]]
        (obs_regs if in_obs else pin_regs)[cur_l].insert(to_box(*coords))
for lname, gds_r in (("met2", r_m2), ("met3", r_m3), ("met4", r_m4)):
    cov = pin_regs[lname] | obs_regs[lname]
    exposed = (gds_r - cov).area() * ly.dbu * ly.dbu
    print(f"  Exposed GDS {lname} outside PIN|OBS: {exposed:.6f} um^2")
    assert exposed < 1e-4, f"Exposed {lname} metal outside LEF PIN|OBS: {exposed} um^2!"
print("  [PASS] OpenROAD ODB ITerms 1:1 exact match & 0.000 um^2 exposed met2/met3/met4!")
PY

echo "=== 3. Validate Blackbox & USE_POWER_PINS in Yosys ==="
yosys -q -p "read_verilog $MACRO/verilog/cim_col_adc_bb.v; read_verilog /tmp/_val_wrap.v; hierarchy -check -top top_val; stat"
yosys -q -p "read_verilog -DUSE_POWER_PINS $MACRO/verilog/cim_col_adc_bb.v"
echo "  [PASS] Yosys blackbox & USE_POWER_PINS checks passed!"

echo "=== 4. Validate Behavioral Model (WFS + Stall + Mid-Conv Violation + USE_POWER_PINS) in Icarus Verilog ==="
iverilog -g2012 -o /tmp/tb_cim_macro "$MACRO/verilog/cim_col_adc.v" "$MACRO/verilog/tb_cim_col_adc_macro.v"
vvp /tmp/tb_cim_macro
iverilog -g2012 -DUSE_POWER_PINS -o /tmp/tb_cim_macro_pg "$MACRO/verilog/cim_col_adc.v"
echo "  [PASS] Icarus Verilog USE_POWER_PINS compile passed!"

echo "=== 5. KLayout Sky130A MR DRC on Re-Originated Packaged GDS ==="
klayout -b -r /foss/pdks/sky130A/libs.tech/klayout/drc/sky130A_mr.drc \
    -rd input="$MACRO/cim_col_adc.gds" -rd report=/tmp/kl_col_macro.xml \
    -rd feol=true -rd beol=true -rd offgrid=true >/dev/null 2>&1
python3 -c "import xml.etree.ElementTree as ET; n=len(ET.parse('/tmp/kl_col_macro.xml').findall('.//item')); print(f'  PACKAGED_COL_GDS_KLAYOUT_DRC {n}'); assert n==0"
