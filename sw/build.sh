#!/usr/bin/env bash
# =============================================================================
# Builds one C program for the chip. Usage: sw/build.sh <output name> <source files...>
# Writes sim/sw/<name>.elf, .lst, _imem.hex (program memory) and _ext.hex (external memory with constants and boot image).
# Needs the RISC-V compiler (in the iic-osic-tools container) and python3.
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/foss/tools/riscv-gnu-toolchain/bin:$PATH"
X=riscv64-unknown-elf-
OUT=sim/sw/$1; shift; mkdir -p sim/sw
${X}gcc -march=rv32im_zicsr -mabi=ilp32 -mstrict-align -O2 -Wall -Wextra -ffreestanding -ffunction-sections -fdata-sections \
    -fno-tree-loop-distribute-patterns -nostdlib -nostartfiles -Isw/lib -Isim/sw -T sw/lib/link.ld \
    -Wl,--gc-sections -Wl,--no-check-sections -Wl,--no-warn-rwx-segments -o "$OUT.elf" sw/lib/crt0.S sw/lib/cim.c sw/lib/imc.c "$@" -lgcc
${X}objdump -d "$OUT.elf" > "$OUT.lst"
${X}objcopy -O binary "$OUT.elf" "$OUT.bin"             # by load address: everything lies in EXT_MEM
python3 - "$OUT" <<'PY'
import sys
out = sys.argv[1]
data = open(out + ".bin", "rb").read()
assert data[:4] == b"1MIC", "the image does not start at the beginning of EXT_MEM"
assert len(data) <= 16384, f"image of {len(data)} bytes does not fit into EXT_MEM"
data = data.ljust(16384, b"\0")
words = [int.from_bytes(data[i:i + 4], "little") for i in range(0, 16384, 4)]
open(out + "_ext.hex", "w").write("".join(f"{w:08x}\n" for w in words))
open(out + "_imem.hex", "w").write("".join(f"{w:08x}\n" for w in words[3072:]))
PY
${X}size -A "$OUT.elf" | awk '$1 ~ /^\.(text|rodata|data|bss|ext_bss)$/ { printf "%s %s bytes  ", $1, $2 } END { print "" }'
