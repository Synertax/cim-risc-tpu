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
PNL="$WORK/cim_soc_top_pnr.pnl.v"

CORE_FINAL="$PROJ/layout/cim_risc_core/runs/sky130_core_v9_byte_enable/final"
DMA_FINAL="$PROJ/layout/tpu_dma_2d/runs/sky130_dma_v4_openram/final"
SFU_FINAL="$PROJ/layout/tpu_sfu/runs/sky130_sfu_v10_openram/final"
BANK_LEF="/foss/designs/Analog/cim_array/bank/macro/cim_bank_16x4.lef"
BANK_SPICE="/foss/designs/Analog/cim_array/bank/work/cim_bank_16x4_ref_lvs.spice"

SRAM_DIR="$PDK/libs.ref/sky130_sram_macros"
HD_DIR="$PDK/libs.ref/sky130_fd_sc_hd"

# Extraction with Magic, then layout versus netlist with Netgen. "lvs-only" uses the extraction that is there.
RUN_EXT=1
case "${1:-}" in
    "") ;;
    lvs-only) RUN_EXT=0 ;;
    *) echo "Usage: $0 [lvs-only]" >&2; exit 2 ;;
esac

mkdir -p "$WORK/lvs_ext"

echo "=== Generate deduplicated macro SPICE & Verilog vector blackbox headers ==="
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

if [ "$RUN_EXT" -eq 1 ]; then
echo "=== Run Magic GDS extraction ==="

# Magic reads and writes in small pieces, which is slow in a mounted folder. So it works in a temporary one.
TMP_EXT="$(mktemp -d)"
trap 'rm -rf "$TMP_EXT"' EXIT
cp "$GDS" "$TMP_EXT/chip.gds"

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
gds read $TMP_EXT/chip.gds

load cim_soc_top_pnr -dereference
select top cell
select area labels
port makeall

cd $TMP_EXT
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
ext2spice -p . -o extracted.spice cim_soc_top_pnr.ext
puts "MAGIC_EXT_DONE"
quit -noprompt
EOF

magic -dnull -noconsole -rcfile "$MAGICRC" "$WORK/04e_magic_ext.tcl" > "$WORK/04e_magic_ext.log" 2>&1
grep -q "MAGIC_EXT_DONE" "$WORK/04e_magic_ext.log" || { tail -n 30 "$WORK/04e_magic_ext.log"; exit 1; }
cp "$TMP_EXT/extracted.spice" "$WORK/04e_magic_extracted.spice"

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

echo "=== Netgen Hierarchical LVS ==="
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
