#!/usr/bin/env python3
"""Assembler for the custom 32-bit CIM-RISC ISA.

Supports base scalar RV32I-style instructions, pseudo-instructions (NOP, MV, LI, J, RET),
CSR reads, HALT, and custom charge-domain CIM instructions (CIM.*).

Usage:
    python tools/asm.py programs/test_pipeline_and_cim.s -o sim/prog.hex
"""
import argparse
import os
import re
import sys

REG_ALIASES = {
    'zero': 0, 'ra': 1, 'sp': 2, 'gp': 3, 'tp': 4,
    't0': 5, 't1': 6, 't2': 7,
    's0': 8, 'fp': 8, 's1': 9,
    'a0': 10, 'a1': 11, 'a2': 12, 'a3': 13, 'a4': 14, 'a5': 15, 'a6': 16, 'a7': 17,
    's2': 18, 's3': 19, 's4': 20, 's5': 21, 's6': 22, 's7': 23,
    's8': 24, 's9': 25, 's10': 26, 's11': 27,
    't3': 28, 't4': 29, 't5': 30, 't6': 31,
}
for i in range(32):
    REG_ALIASES[f'x{i}'] = i
    REG_ALIASES[f'r{i}'] = i

CSR_MAP = {
    'cycle': 0xC00,
    'instret': 0xC02,
    'cim_status': 0xCC0,
    'cim_cfg': 0xCC1,
}

OP_ALU    = 0b0110011
OP_ALUI   = 0b0010011
OP_LUI    = 0b0110111
OP_AUIPC  = 0b0010111
OP_LOAD   = 0b0000011
OP_STORE  = 0b0100011
OP_BRANCH = 0b1100011
OP_JAL    = 0b1101111
OP_JALR   = 0b1100111
OP_SYS    = 0b1110011
OP_CIM    = 0b0001011

R_FUNCT = {
    'add':  (0b000, 0x00), 'sub':  (0b000, 0x20),
    'sll':  (0b001, 0x00), 'slt':  (0b010, 0x00),
    'sltu': (0b011, 0x00), 'xor':  (0b100, 0x00),
    'srl':  (0b101, 0x00), 'sra':  (0b101, 0x20),
    'or':   (0b110, 0x00), 'and':  (0b111, 0x00),
}

I_FUNCT = {
    'addi': 0b000, 'slti': 0b010, 'sltiu': 0b011,
    'xori': 0b100, 'ori':  0b110, 'andi':  0b111,
}

SHIFT_I_FUNCT = {
    'slli': (0b001, 0x00), 'srli': (0b101, 0x00), 'srai': (0b101, 0x20),
}

LOAD_FUNCT  = {'lb': 0b000, 'lh': 0b001, 'lw': 0b010, 'lbu': 0b100, 'lhu': 0b101}
STORE_FUNCT = {'sb': 0b000, 'sh': 0b001, 'sw': 0b010}

B_FUNCT = {
    'beq': 0b000, 'bne': 0b001, 'blt': 0b100,
    'bge': 0b101, 'bltu': 0b110, 'bgeu': 0b111,
}

ACT_FUNCT = {
    'cim.act.relu':       (0, False),
    'cim.act.relu_clamp': (1, True),
    'cim.act.clamp_i8':   (2, False),
    'cim.act.requant_i8': (3, True),
    'cim.act.pack4':      (4, True),
}


def parse_reg(tok: str) -> int:
    t = tok.strip().lower()
    if t not in REG_ALIASES:
        raise ValueError(f"Unknown register '{tok}'")
    return REG_ALIASES[t]


def parse_imm(tok: str, labels=None, pc=0) -> int:
    t = tok.strip()
    if labels is not None and t in labels:
        return labels[t] - pc
    if t.lower() in CSR_MAP:
        return CSR_MAP[t.lower()]
    return int(t, 0)


def in_range(v: int, lo: int, hi: int, what: str, step: int = 1) -> int:
    """The value itself. A value that does not fit is an error, not a different value."""
    if not lo <= v <= hi:
        raise ValueError(f"{what} {v} is outside {lo}..{hi}")
    if v % step:
        raise ValueError(f"{what} {v} is not a multiple of {step}")
    return v


def parse_mem(tok: str):
    m = re.match(r'^\s*([^\(\s]*)\s*\(\s*([^\)\s]+)\s*\)\s*$', tok)
    if not m:
        raise ValueError(f"Expected imm(reg) operand, got '{tok}'")
    return parse_imm(m.group(1) or '0'), parse_reg(m.group(2))


def enc_r(funct7, rs2, rs1, funct3, rd, opcode):
    return (((funct7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) |
            ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F))


def enc_i(imm, rs1, funct3, rd, opcode):
    in_range(imm, -2048, 0xFFF if opcode in (OP_SYS, OP_CIM) else 2047, 'immediate')
    return (((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) |
            ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F))


def enc_s(imm, rs2, rs1, funct3, opcode):
    in_range(imm, -2048, 2047, 'offset')
    u = imm & 0xFFF
    return ((((u >> 5) & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) |
            ((funct3 & 0x7) << 12) | ((u & 0x1F) << 7) | (opcode & 0x7F))


def enc_b(imm, rs2, rs1, funct3, opcode):
    in_range(imm, -4096, 4094, 'branch distance', 4)
    u = imm & 0x1FFF
    b12   = (u >> 12) & 0x1
    b10_5 = (u >> 5) & 0x3F
    b4_1  = (u >> 1) & 0xF
    b11   = (u >> 11) & 0x1
    return ((b12 << 31) | (b10_5 << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) |
            ((funct3 & 0x7) << 12) | (b4_1 << 8) | (b11 << 7) | (opcode & 0x7F))


def enc_u(imm20, rd, opcode):
    in_range(imm20, -0x80000, 0xFFFFF, 'upper immediate')
    return (((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F))


def enc_j(imm, rd, opcode):
    in_range(imm, -0x100000, 0xFFFFE, 'jump distance', 4)
    u = imm & 0x1FFFFF
    b20    = (u >> 20) & 0x1
    b10_1  = (u >> 1) & 0x3FF
    b11    = (u >> 11) & 0x1
    b19_12 = (u >> 12) & 0xFF
    return ((b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) |
            ((rd & 0x1F) << 7) | (opcode & 0x7F))


def split_line(line: str):
    # Strip comments (# or //)
    for mark in ('#', '//'):
        if mark in line:
            line = line[:line.index(mark)]
    return line.strip()


def expand_pseudo(op, args):
    if op == 'nop':
        return [('addi', ['x0', 'x0', '0'])]
    if op == 'mv':
        return [('addi', [args[0], args[1], '0'])]
    if op == 'j':
        return [('jal', ['x0', args[0]])]
    if op == 'ret':
        return [('jalr', ['x0', 'x1', '0'])]
    if op == 'li':
        rd, val = args[0], parse_imm(args[1]) & 0xFFFFFFFF
        sval = val - 0x100000000 if (val & 0x80000000) else val
        if -2048 <= sval <= 2047:
            return [('addi', [rd, 'x0', str(sval)])]
        lo = val & 0xFFF
        hi = (val >> 12) & 0xFFFFF
        if lo & 0x800:
            hi = (hi + 1) & 0xFFFFF
            lo = lo - 0x1000
        return [('lui', [rd, hex(hi)]), ('addi', [rd, rd, str(lo)])]
    return [(op, args)]


def assemble(src_text: str):
    # Pass 1: parse labels and expand pseudo-instructions
    items = []
    labels = {}
    pc = 0
    for lineno, raw in enumerate(src_text.splitlines(), 1):
        s = split_line(raw)
        while ':' in s:
            lbl, rest = s.split(':', 1)
            lbl = lbl.strip()
            if not lbl:
                raise ValueError(f"Line {lineno}: empty label")
            if lbl in labels:
                raise ValueError(f"Line {lineno}: duplicate label '{lbl}'")
            labels[lbl] = pc
            s = rest.strip()
        if not s:
            continue
        parts = s.split(None, 1)
        op = parts[0].lower()
        args = [a.strip() for a in parts[1].split(',')] if len(parts) > 1 else []
        for eop, eargs in expand_pseudo(op, args):
            items.append((lineno, pc, eop, eargs))
            pc += 4

    # Pass 2: encode instructions
    words = []
    for lineno, pc, op, args in items:
        try:
            if op in R_FUNCT:
                f3, f7 = R_FUNCT[op]
                w = enc_r(f7, parse_reg(args[2]), parse_reg(args[1]), f3, parse_reg(args[0]), OP_ALU)
            elif op in I_FUNCT:
                w = enc_i(parse_imm(args[2], labels, pc), parse_reg(args[1]), I_FUNCT[op], parse_reg(args[0]), OP_ALUI)
            elif op in SHIFT_I_FUNCT:
                f3, f7 = SHIFT_I_FUNCT[op]
                shamt = in_range(parse_imm(args[2]), 0, 31, 'shift')
                w = enc_i((f7 << 5) | shamt, parse_reg(args[1]), f3, parse_reg(args[0]), OP_ALUI)
            elif op == 'lui':
                w = enc_u(parse_imm(args[1]), parse_reg(args[0]), OP_LUI)
            elif op == 'auipc':
                w = enc_u(parse_imm(args[1]), parse_reg(args[0]), OP_AUIPC)
            elif op in LOAD_FUNCT:
                imm, rs1 = parse_mem(args[1]) if len(args) == 2 else (parse_imm(args[2]), parse_reg(args[1]))
                w = enc_i(imm, rs1, LOAD_FUNCT[op], parse_reg(args[0]), OP_LOAD)
            elif op in STORE_FUNCT:
                imm, rs1 = parse_mem(args[1]) if len(args) == 2 else (parse_imm(args[2]), parse_reg(args[1]))
                w = enc_s(imm, parse_reg(args[0]), rs1, STORE_FUNCT[op], OP_STORE)
            elif op in B_FUNCT:
                off = parse_imm(args[2], labels, pc)
                w = enc_b(off, parse_reg(args[1]), parse_reg(args[0]), B_FUNCT[op], OP_BRANCH)
            elif op == 'jal':
                if len(args) == 1:
                    rd, off = 1, parse_imm(args[0], labels, pc)
                else:
                    rd, off = parse_reg(args[0]), parse_imm(args[1], labels, pc)
                w = enc_j(off, rd, OP_JAL)
            elif op == 'jalr':
                if len(args) == 2:
                    imm, rs1 = parse_mem(args[1])
                else:
                    rs1, imm = parse_reg(args[1]), parse_imm(args[2])
                w = enc_i(imm, rs1, 0b000, parse_reg(args[0]), OP_JALR)
            elif op == 'halt':
                w = enc_i(0, 0, 0b000, 0, OP_SYS)
            elif op == 'csrr':
                w = enc_i(parse_imm(args[1]), 0, 0b010, parse_reg(args[0]), OP_SYS)
            elif op == 'cim.cfg':
                if len(args) == 2:
                    rd, rs1, imm = 0, parse_reg(args[0]), parse_imm(args[1])
                else:
                    rd, rs1, imm = parse_reg(args[0]), parse_reg(args[1]), parse_imm(args[2])
                w = enc_i(imm, rs1, 0b000, rd, OP_CIM)
            elif op == 'cim.ldw':
                grp = in_range(parse_imm(args[2]), 0, 3, 'group')
                bank = in_range(parse_imm(args[3]), 0, 7, 'bank') if len(args) >= 4 else 0
                w = enc_s((bank << 2) | grp, parse_reg(args[1]), parse_reg(args[0]), 0b001, OP_CIM)
            elif op == 'cim.lda':
                w = enc_s(parse_imm(args[2]), parse_reg(args[1]), parse_reg(args[0]), 0b010, OP_CIM)
            elif op == 'cim.mac':
                acc = parse_imm(args[0]) if len(args) >= 1 else 0
                bank = in_range(parse_imm(args[1]), 0, 7, 'bank') if len(args) >= 2 else 0
                w = enc_i((bank << 1) | (acc & 0x1), 0, 0b011, 0, OP_CIM)
            elif op == 'cim.rd':
                if len(args) == 4:
                    imm = ((parse_imm(args[3]) & 0x1) << 5) | (parse_imm(args[2]) & 0xF)
                else:
                    imm = parse_imm(args[2])
                w = enc_i(imm, parse_reg(args[1]), 0b100, parse_reg(args[0]), OP_CIM)
            elif op in ACT_FUNCT:
                f7, has_rs2 = ACT_FUNCT[op]
                rs2 = parse_reg(args[2]) if has_rs2 else 0
                w = enc_r(f7, rs2, parse_reg(args[1]), 0b101, parse_reg(args[0]), OP_CIM)
            elif op == 'cim.sync':
                w = enc_i(0, 0, 0b110, 0, OP_CIM)
            else:
                raise ValueError(f"Unknown instruction '{op}'")
        except Exception as exc:
            raise ValueError(f"Line {lineno} (PC=0x{pc:04x}, '{op} {args}'): {exc}") from exc
        words.append(w & 0xFFFFFFFF)
    return words


def main():
    ap = argparse.ArgumentParser(description='Assemble CIM-RISC assembly to Verilog hex')
    ap.add_argument('input', help='Input .s assembly file')
    ap.add_argument('-o', '--output', required=True, help='Output .hex file')
    ap.add_argument('--pad', type=int, default=1024, help='Pad output image with NOPs to N words')
    args = ap.parse_args()

    src = open(args.input, 'r', encoding='utf-8').read()
    words = assemble(src)
    n_inst = len(words)
    if n_inst > 1024:
        raise SystemExit(f'{args.input}: {n_inst} instructions do not fit into the program memory (1024)')
    if args.pad > len(words):
        words.extend([0x00000013] * (args.pad - len(words)))
    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    with open(args.output, 'w', encoding='utf-8') as f:
        for w in words:
            f.write(f'{w:08x}\n')
    print(f'Assembled {n_inst} instructions (padded to {len(words)}) -> {args.output}')


if __name__ == '__main__':
    main()
