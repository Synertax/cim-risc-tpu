#!/usr/bin/env bash
set -euo pipefail

export PATH="/foss/tools/bin:/foss/tools/sak:/foss/tools/klayout:/usr/local/bin:/usr/bin:/bin:${PATH}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$SCRIPT_DIR/work_v3"
PROJ="/foss/designs/Digital/cim_risc_tpu"
PDK="/foss/pdks/sky130A"
MAGICRC="$PDK/libs.tech/magic/sky130A.magicrc"
NETGEN_SETUP="$PDK/libs.tech/netgen/sky130A_setup.tcl"

GDS="$WORK/cim_soc_top_pnr.gds"
DEF="$WORK/cim_soc_top_pnr.def"
PNL="$WORK/cim_soc_top_pnr.pnl.v"

CORE_FINAL="$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final"
DMA_FINAL="$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final"
SFU_FINAL="$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final"
BANK_LEF="/foss/designs/Analog/cim_array/bank/macro/cim_bank_16x4.lef"
BANK_SPICE="/foss/designs/Analog/cim_array/bank/work/cim_bank_16x4_ref_lvs.spice"

SRAM_DIR="$PDK/libs.ref/sky130_sram_macros"
HD_DIR="$PDK/libs.ref/sky130_fd_sc_hd"

MODE="${1:-all}"
case "$MODE" in
    all)
        RUN_DRC=1
        RUN_EXT=1
        RUN_LVS=1
        ;;
    ext-lvs)
        RUN_DRC=0
        RUN_EXT=1
        RUN_LVS=1
        ;;
    lvs-only)
        RUN_DRC=0
        RUN_EXT=0
        RUN_LVS=1
        ;;
    drc)
        RUN_DRC=1
        RUN_EXT=0
        RUN_LVS=0
        ;;
    *)
        echo "Usage: $0 [all|ext-lvs|lvs-only|drc]" >&2
        exit 2
        ;;
esac

MAGIC_DRC_TILES="${MAGIC_DRC_TILES:-1}"
mkdir -p "$WORK/lvs_ext"

if [ "$RUN_DRC" -eq 1 ]; then
echo "=== [1/3] Magic DRC on cim_soc_top_pnr.gds (OpenRAM maglef blackboxed, tiles=$MAGIC_DRC_TILES) ==="
if [ "$MAGIC_DRC_TILES" -le 1 ]; then
cat > "$WORK/04e_magic_drc.tcl" <<EOF
crashbackups disable
locking disable
units internal

load $SRAM_DIR/maglef/sky130_sram_1kbyte_1rw1r_32x256_8.mag
load $SRAM_DIR/maglef/sky130_sram_2kbyte_1rw1r_32x512_8.mag

gds noduplicates true
gds readonly true
gds maskhints true
gds read $GDS

load cim_soc_top_pnr
select top cell
drc euclidean on
drc style drc(full)
drc on
drc check
drc catchup

set drcresult [drc listall why]
set oscale [cif scale out]
set fout [open "$WORK/04e_magic_drc.rpt" w]
set count 0
puts \$fout "cim_soc_top_pnr"
puts \$fout "----------------------------------------"
foreach {errtype coordlist} \$drcresult {
    puts \$fout \$errtype
    puts \$fout "----------------------------------------"
    foreach coord \$coordlist {
        set bllx [expr {\$oscale * [lindex \$coord 0]}]
        set blly [expr {\$oscale * [lindex \$coord 1]}]
        set burx [expr {\$oscale * [lindex \$coord 2]}]
        set bury [expr {\$oscale * [lindex \$coord 3]}]
        puts \$fout [format " %.3fum %.3fum %.3fum %.3fum" \$bllx \$blly \$burx \$bury]
        incr count
    }
    puts \$fout "----------------------------------------"
}
puts \$fout "\[INFO\] COUNT: \$count"
close \$fout
puts stdout "MAGIC_DRC_RAW_COUNT: \$count"
flush stdout
quit -noprompt
EOF

magic -dnull -noconsole -rcfile "$MAGICRC" "$WORK/04e_magic_drc.tcl" > "$WORK/04e_magic_drc.log" 2>&1
grep -q "MAGIC_DRC_RAW_COUNT:" "$WORK/04e_magic_drc.log" || { tail -n 30 "$WORK/04e_magic_drc.log"; exit 1; }
else
rm -f "$WORK/lvs_ext"/drc_tile_*
python3 - "$MAGIC_DRC_TILES" <<'PY' > "$WORK/lvs_ext/drc_tiles.txt"
import sys
n = int(sys.argv[1])
y_lo, y_hi, ov = -10, 2610, 30
span = y_hi - y_lo
for i in range(n):
    b0 = y_lo + (i * span) // n
    b1 = y_lo + ((i + 1) * span) // n
    ty0 = y_lo if i == 0 else b0 - ov
    ty1 = y_hi if i == n - 1 else b1 + ov
    print(f"{i} {ty0} {ty1}")
PY

: > "$WORK/04e_magic_drc.log"
echo "MAGIC_DRC_TILES=$MAGIC_DRC_TILES (60um Y-overlap across [-10..2610] x [-10..2610])" >> "$WORK/04e_magic_drc.log"
pids=()
tids=()
while read -r tid ty0 ty1; do
    tile_tcl="$WORK/lvs_ext/drc_tile_${tid}.tcl"
    tile_rpt="$WORK/lvs_ext/drc_tile_${tid}.rpt"
    tile_log="$WORK/lvs_ext/drc_tile_${tid}.log"
    echo "  Tile $tid: x=[-10um..2610um] y=[${ty0}um..${ty1}um]" >> "$WORK/04e_magic_drc.log"
    cat > "$tile_tcl" <<EOF
crashbackups disable
locking disable
units internal
drc off

load $SRAM_DIR/maglef/sky130_sram_1kbyte_1rw1r_32x256_8.mag
load $SRAM_DIR/maglef/sky130_sram_2kbyte_1rw1r_32x512_8.mag

gds noduplicates true
gds readonly true
gds maskhints true
gds read $GDS

load cim_soc_top_pnr
drc euclidean on
drc style drc(full)
box -10um ${ty0}um 2610um ${ty1}um
drc on
drc check
drc catchup

set drcresult [drc listall why]
set oscale [cif scale out]
set fout [open "$tile_rpt" w]
set count 0
puts \$fout "cim_soc_top_pnr"
puts \$fout "----------------------------------------"
foreach {errtype coordlist} \$drcresult {
    puts \$fout \$errtype
    puts \$fout "----------------------------------------"
    foreach coord \$coordlist {
        set bllx [expr {\$oscale * [lindex \$coord 0]}]
        set blly [expr {\$oscale * [lindex \$coord 1]}]
        set burx [expr {\$oscale * [lindex \$coord 2]}]
        set bury [expr {\$oscale * [lindex \$coord 3]}]
        puts \$fout [format " %.3fum %.3fum %.3fum %.3fum" \$bllx \$blly \$burx \$bury]
        incr count
    }
    puts \$fout "----------------------------------------"
}
puts \$fout "\[INFO\] COUNT: \$count"
close \$fout
puts stdout "TILE_DRC_DONE ${tid} count=\$count"
flush stdout
quit -noprompt
EOF
    magic -dnull -noconsole -rcfile "$MAGICRC" "$tile_tcl" > "$tile_log" 2>&1 &
    pids+=($!)
    tids+=("$tid")
done < "$WORK/lvs_ext/drc_tiles.txt"

tile_fail=0
for idx in "${!pids[@]}"; do
    pid="${pids[$idx]}"
    tid="${tids[$idx]}"
    if ! wait "$pid"; then
        echo "ERROR: Magic DRC tile $tid (PID $pid) failed!" >&2
        tile_fail=1
    fi
    if ! grep -q "TILE_DRC_DONE ${tid} " "$WORK/lvs_ext/drc_tile_${tid}.log"; then
        echo "ERROR: Magic DRC tile $tid missing TILE_DRC_DONE!" >&2
        tail -n 30 "$WORK/lvs_ext/drc_tile_${tid}.log" >&2 || true
        tile_fail=1
    fi
    grep "TILE_DRC_DONE " "$WORK/lvs_ext/drc_tile_${tid}.log" >> "$WORK/04e_magic_drc.log" || true
done
if [ "$tile_fail" -ne 0 ]; then
    exit 1
fi

python3 - "$WORK/04e_magic_drc.rpt" "$WORK/lvs_ext"/drc_tile_*.rpt <<'PY' >> "$WORK/04e_magic_drc.log"
import collections, re, sys

out_rpt = sys.argv[1]
tile_rpts = sorted(sys.argv[2:])
by_rule = collections.OrderedDict()
seen = set()

for rp in tile_rpts:
    cur = None
    for ln in open(rp):
        s = ln.strip()
        if not s or s.startswith("---") or s.startswith("[INFO]") or s == "cim_soc_top_pnr":
            continue
        m = re.match(r"^([0-9.-]+um\s+[0-9.-]+um\s+[0-9.-]+um\s+[0-9.-]+um)$", s)
        if m and cur is not None:
            key = (cur, m.group(1))
            if key not in seen:
                seen.add(key)
                by_rule[cur].append(m.group(1))
        else:
            cur = s
            if cur not in by_rule:
                by_rule[cur] = []

tot = sum(len(v) for v in by_rule.values())
with open(out_rpt, "w") as f:
    f.write("cim_soc_top_pnr\n")
    f.write("----------------------------------------\n")
    for r, coords in by_rule.items():
        if not coords:
            continue
        f.write(f"{r}\n----------------------------------------\n")
        for c in coords:
            f.write(f" {c}\n")
        f.write("----------------------------------------\n")
    f.write(f"[INFO] COUNT: {tot}\n")

print(f"MAGIC_DRC_RAW_COUNT: {tot}")
PY
rm -f "$WORK/lvs_ext"/drc_tile_*.tcl "$WORK/lvs_ext"/drc_tile_*.rpt
fi

python3 - "$WORK/04e_magic_drc.rpt" "$DEF" "$SRAM_DIR" <<'PY' 2>&1 | tee -a "$WORK/04e_magic_drc.log"
import re, sys

rpt_path, def_path, sram_dir = sys.argv[1:4]
sizes = {}
for mname in ("sky130_sram_1kbyte_1rw1r_32x256_8", "sky130_sram_2kbyte_1rw1r_32x512_8"):
    txt = open(f"{sram_dir}/lef/{mname}.lef").read()
    m = re.search(r"^\s*SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;", txt, re.M)
    sizes[mname] = (float(m.group(1)), float(m.group(2)))

sram_boxes = []
dbu = 1000.0
in_comp = False
with open(def_path) as f:
    for ln in f:
        mu = re.match(r"^\s*UNITS\s+DISTANCE\s+MICRONS\s+(\d+)\s*;", ln)
        if mu:
            dbu = float(mu.group(1))
        if ln.strip().startswith("COMPONENTS "):
            in_comp = True
            continue
        if in_comp and ln.strip().startswith("END COMPONENTS"):
            break
        if in_comp and "sky130_sram_" in ln:
            m = re.match(r"^\s*-\s+(\S+)\s+(\S+)\s+\+\s+(?:FIXED|PLACED)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s+(\S+)", ln)
            if m and m.group(2) in sizes:
                x, y = int(m.group(3)) / dbu, int(m.group(4)) / dbu
                w, h = sizes[m.group(2)]
                if m.group(5) in ("E", "W", "FE", "FW"):
                    w, h = h, w
                sram_boxes.append((m.group(1), (x, y, x + w, y + h)))

assert len(sram_boxes) == 6, f"Expected 6 SRAM boxes, got {len(sram_boxes)}"

def in_sram_interior(cx, cy):
    for _, b in sram_boxes:
        if (b[0] + 0.01 <= cx <= b[2] - 0.01) and (b[1] + 0.01 <= cy <= b[3] - 0.01):
            return True
    return False

cur_rule = None
openram_cnt = 0
non_openram_cnt = 0
by_rule = {}
samples = []

for ln in open(rpt_path):
    s = ln.strip()
    if not s or s.startswith("---") or s.startswith("[INFO]") or s == "cim_soc_top_pnr":
        continue
    m = re.match(r"^([0-9.-]+)um\s+([0-9.-]+)um\s+([0-9.-]+)um\s+([0-9.-]+)um$", s)
    if m:
        x0, y0, x1, y1 = map(float, m.groups())
        cx, cy = 0.5 * (x0 + x1), 0.5 * (y0 + y1)
        if in_sram_interior(cx, cy):
            openram_cnt += 1
        else:
            non_openram_cnt += 1
            by_rule[cur_rule] = by_rule.get(cur_rule, 0) + 1
            if len(samples) < 20:
                samples.append((cur_rule, (x0, y0, x1, y1)))
    else:
        cur_rule = s

print(f"MAGIC_DRC_SUMMARY: non_openram={non_openram_cnt} openram_interior={openram_cnt}")
for r, c in sorted(by_rule.items()):
    print(f"  NON_OPENRAM_RULE {r}: {c}")
for smp in samples:
    print(f"  SAMPLE {smp}")

if non_openram_cnt > 0:
    print("MAGIC_DRC_CHECK FAILED!")
    sys.exit(1)
print("MAGIC_DRC_CHECK PASSED!")
PY
fi

if [ "$RUN_EXT" -eq 1 ] || [ "$RUN_LVS" -eq 1 ]; then
echo "=== [2a] Generate deduplicated macro SPICE & Verilog vector blackbox headers ==="
python3 - "$WORK/lvs_ext/macro_headers.spice" "$WORK/lvs_ext/macro_headers.v" \
    "cim_bank_16x4:$BANK_SPICE" \
    "cim_risc_core:$CORE_FINAL/spice/cim_risc_core.spice" \
    "tpu_dma_2d:$DMA_FINAL/spice/tpu_dma_2d.spice" \
    "tpu_sfu:$SFU_FINAL/spice/tpu_sfu.spice" \
    "sky130_sram_1kbyte_1rw1r_32x256_8:$SRAM_DIR/spice/sky130_sram_1kbyte_1rw1r_32x256_8.spice" \
    "sky130_sram_2kbyte_1rw1r_32x512_8:$SRAM_DIR/spice/sky130_sram_2kbyte_1rw1r_32x512_8.spice" <<'PY'
import collections, re, sys

sp_out, v_out = sys.argv[1], sys.argv[2]
sp_lines = ["* Deduplicated macro interface headers from authoritative SPICE netlists\n"]
v_lines = ["// Auto-generated blackbox Verilog vector headers from authoritative SPICE subckts\n"]

for spec in sys.argv[3:]:
    name, sp_path = spec.split(":", 1)
    with open(sp_path) as f:
        lines = f.readlines()
    matched = False
    for i, ln in enumerate(lines):
        toks = ln.strip().split()
        if len(toks) >= 2 and toks[0].lower() == ".subckt" and toks[1] == name:
            sp_lines.append(ln)
            pins = toks[2:]
            j = i + 1
            while j < len(lines) and lines[j].lstrip().startswith("+"):
                sp_lines.append(lines[j])
                pins.extend(lines[j].lstrip("+ \t").split())
                j += 1
            sp_lines.append(".ends\n\n")
            buses = collections.OrderedDict()
            scalars = []
            for p in pins:
                m = re.match(r"^(.+)\[(\d+)\]$", p)
                if m:
                    buses.setdefault(m.group(1), []).append(int(m.group(2)))
                else:
                    scalars.append(p)
            ports = scalars + list(buses.keys())
            v_lines.append(f"module {name} (\n    " + ",\n    ".join(ports) + "\n);\n")
            for sc in scalars:
                v_lines.append(f"  inout {sc};\n")
            for b, idxs in buses.items():
                hi, lo = max(idxs), min(idxs)
                assert len(set(idxs)) == (hi - lo + 1), f"Non-contiguous bus {name}.{b}: {sorted(idxs)}"
                v_lines.append(f"  inout [{hi}:{lo}] {b};\n")
            v_lines.append("endmodule\n\n")
            matched = True
            break
    if not matched:
        raise RuntimeError(f"Could not find .subckt {name} in {sp_path}")

with open(sp_out, "w") as f:
    f.writelines(sp_lines)
with open(v_out, "w") as f:
    f.writelines(v_lines)
print(f"Wrote {sp_out} and {v_out} ({len(sys.argv)-3} macro subckts)")
PY
fi

if [ "$RUN_EXT" -eq 1 ]; then
echo "=== [2b] Run Magic GDS extraction ==="

rm -rf "$WORK/lvs_ext/ext_run"
mkdir -p "$WORK/lvs_ext/ext_run"

cat > "$WORK/04e_magic_ext.tcl" <<EOF
drc off
crashbackups disable
locking disable

lef read $HD_DIR/techlef/sky130_fd_sc_hd__nom.tlef
lef read $HD_DIR/lef/sky130_fd_sc_hd.lef
lef read $BANK_LEF
lef read $CORE_FINAL/lef/cim_risc_core.lef
lef read $DMA_FINAL/lef/tpu_dma_2d.lef
lef read $SFU_FINAL/lef/tpu_sfu.lef
lef read $SRAM_DIR/lef/sky130_sram_1kbyte_1rw1r_32x256_8.lef
lef read $SRAM_DIR/lef/sky130_sram_2kbyte_1rw1r_32x512_8.lef

readspice $HD_DIR/spice/sky130_fd_sc_hd.spice
readspice $WORK/lvs_ext/macro_headers.spice

gds noduplicates true
gds readonly true
gds rescale false
gds flatglob VIA_*
gds flatglob ANALOG_BAY_DOUBLE_GUARD_RING
gds read $GDS

load cim_soc_top_pnr -dereference
select top cell
select area labels
port makeall

cd $WORK/lvs_ext/ext_run
extract path .
extract do local
extract no capacitance
extract no coupling
extract no resistance
extract no adjust
extract unique all
extract
ext2spice lvs
ext2spice subcircuit top on
ext2spice -p . -o $WORK/04e_magic_extracted.spice cim_soc_top_pnr.ext
puts "MAGIC_EXT_DONE"
quit -noprompt
EOF

magic -dnull -noconsole -rcfile "$MAGICRC" "$WORK/04e_magic_ext.tcl" > "$WORK/04e_magic_ext.log" 2>&1
grep -q "MAGIC_EXT_DONE" "$WORK/04e_magic_ext.log" || { tail -n 30 "$WORK/04e_magic_ext.log"; exit 1; }

python3 - "$WORK/04e_magic_extracted.spice" <<'PY' | tee -a "$WORK/04e_magic_ext.log"
import sys

sp = sys.argv[1]
lines = open(sp).readlines()
pins = []
for i, ln in enumerate(lines):
    toks = ln.strip().split()
    if len(toks) >= 2 and toks[0].lower() == ".subckt" and toks[1] == "cim_soc_top_pnr":
        hdr = [ln]
        j = i + 1
        while j < len(lines) and lines[j].lstrip().startswith("+"):
            hdr.append(lines[j])
            j += 1
        pins = " ".join(x.lstrip("+ ") for x in hdr).split()[2:]
        break

assert pins, "No .subckt cim_soc_top_pnr found in extracted spice!"
pg_present = [p for p in ("VPWR", "VGND", "AVDD", "AVSS") if p in pins]
print(f"EXTRACTED_TOP_PINS: count={len(pins)} unique={len(set(pins))} pg={pg_present}")
assert len(pg_present) == 4, f"Missing PG pin(s) or shorted PG rails! Found {pg_present} in {pins[:20]}"
assert len(pins) >= 135, f"Too few top pins extracted: {len(pins)}"
PY
fi

if [ "$RUN_LVS" -eq 1 ]; then
echo "=== [3/3] Netgen Hierarchical LVS ==="
cat > "$WORK/04e_lvs.tcl" <<EOF
set circuit1 [readnet spice $WORK/04e_magic_extracted.spice]
set circuit2 [readnet verilog /dev/null]
readnet spice $HD_DIR/spice/sky130_fd_sc_hd.spice \$circuit2
readnet verilog $WORK/lvs_ext/macro_headers.v \$circuit2
readnet verilog $PNL \$circuit2
lvs "\$circuit1 cim_soc_top_pnr" "\$circuit2 cim_soc_top_pnr" $NETGEN_SETUP $WORK/04e_netgen_lvs.rpt -blackbox -json
EOF

MAGIC_EXT_USE_GDS=0 netgen -batch source "$WORK/04e_lvs.tcl" > "$WORK/04e_netgen_lvs.log" 2>&1

grep -q "Circuits match uniquely\." "$WORK/04e_netgen_lvs.rpt" || {
    echo "NETGEN LVS FAILED!"
    tail -n 60 "$WORK/04e_netgen_lvs.rpt"
    exit 1
}

echo "=== Netgen LVS tail ==="
tail -n 20 "$WORK/04e_netgen_lvs.rpt"
echo "PNR_STAGE4E_MAGIC_LVS PASSED!"
fi
