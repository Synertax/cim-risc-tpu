"""Cocotb randomized RV32IM + CIM.ACT instruction-stream testbench with a golden
Python Instruction Set Simulator (ISS) reference model.

Exercises:
  - ALU R-type (ADD, SUB, AND, OR, XOR, SLT, SLTU, SLL, SRL, SRA)
  - ALUI I-type (ADDI, ANDI, ORI, XORI, SLTI, SLTIU, SLLI, SRLI, SRAI)
  - MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU, also with 0, -1 and -2^31
  - CSRRW / CSRRS / CSRRC and their immediate forms on mscratch
  - LUI, AUIPC
  - LB / LBU / LH / LHU / LW and SB / SH / SW, with immediate load-use hazards
    and RAW/WAR/WAW forwarding chains
  - Taken / untaken conditional branches (BEQ, BNE, BLT, BGE, BLTU, BGEU)
  - JAL / JALR forward jumps
  - Custom CIM.ACT instructions (relu, relu_clamp, clamp_i8, requant_i8, pack4)
  - The same programs once more with a timer interrupt every few dozen cycles. The handler restores what it uses,
    so the result has to be the same as without interrupts
  - Verifies exact architectural register file (x0..x31) and DMEM state vs ISS!
"""
import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, FallingEdge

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

def u32(x: int) -> int:
    return x & 0xFFFFFFFF

def s32(x: int) -> int:
    x &= 0xFFFFFFFF
    return x - 0x100000000 if (x & 0x80000000) else x

def enc_r(f7, rs2, rs1, f3, rd, op):
    return ((f7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def enc_i(imm, rs1, f3, rd, op):
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def enc_s(imm, rs2, rs1, f3, op):
    imm &= 0xFFF
    return (((imm >> 5) & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 0x7) << 12) | ((imm & 0x1F) << 7) | (op & 0x7F)

def enc_u(imm20, rd, op):
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def enc_b(off, rs2, rs1, f3):
    o = off & 0x1FFF
    return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 0x7) << 12) | (((o >> 1) & 0xF) << 8) | (((o >> 11) & 1) << 7) | OP_BRANCH

def enc_j(off, rd):
    o = off & 0x1FFFFF
    return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3FF) << 21) | (((o >> 11) & 1) << 20) | (((o >> 12) & 0xFF) << 12) | ((rd & 0x1F) << 7) | OP_JAL


def load_lanes(word: int, addr: int, f3: int) -> int:
    """Register value for LB/LH/LW/LBU/LHU from a 32-bit little-endian memory word."""
    lane = word >> (8 * (addr & 3))
    if f3 == 0b000:                                   # LB
        return u32((lane & 0xFF) - 0x100) if (lane & 0x80) else (lane & 0xFF)
    if f3 == 0b001:                                   # LH
        return u32((lane & 0xFFFF) - 0x10000) if (lane & 0x8000) else (lane & 0xFFFF)
    if f3 == 0b100:                                   # LBU
        return lane & 0xFF
    if f3 == 0b101:                                   # LHU
        return lane & 0xFFFF
    return word                                       # LW


def store_lanes(word: int, addr: int, data: int, f3: int) -> int:
    """Memory word after SB/SH/SW replaces only its own byte lanes."""
    shift = 8 * (addr & 3)
    mask = u32({0b000: 0xFF, 0b001: 0xFFFF, 0b010: 0xFFFFFFFF}[f3] << shift)
    return (word & ~mask & 0xFFFFFFFF) | ((data << shift) & mask)


def muldiv(f3: int, a: int, b: int) -> int:
    sa, sb = s32(a), s32(b)
    if f3 == 0: return u32(a * b)
    if f3 == 1: return u32((sa * sb) >> 32)
    if f3 == 2: return u32((sa * b) >> 32)
    if f3 == 3: return u32((a * b) >> 32)
    signed = f3 in (4, 6)
    x, y = (sa, sb) if signed else (a, b)
    if y == 0:
        q, rem = -1, x
    else:
        q = abs(x) // abs(y)
        q = -q if (x < 0) != (y < 0) else q
        rem = x - q * y
    return u32(q if f3 in (4, 5) else rem)


def run_iss(imem: list[int], max_steps: int = 5000):
    """Golden architectural RV32IM + CIM.ACT reference simulator. It knows no interrupts."""
    regs = [0] * 32
    dmem = [0] * 1024
    mscratch = 0
    pc = 0
    for _ in range(max_steps):
        ins = imem[(pc >> 2) & 0x3FF]
        op = ins & 0x7F
        rd = (ins >> 7) & 0x1F
        f3 = (ins >> 12) & 0x7
        rs1 = (ins >> 15) & 0x1F
        rs2 = (ins >> 20) & 0x1F
        f7 = (ins >> 25) & 0x7F

        imm_i = s32(((ins >> 20) & 0xFFF) | (0xFFFFF000 if (ins & 0x80000000) else 0))
        imm_s_raw = ((ins >> 25) << 5) | ((ins >> 7) & 0x1F)
        imm_s = s32(imm_s_raw | (0xFFFFF000 if (imm_s_raw & 0x800) else 0))
        imm_b_raw = (((ins >> 31) & 1) << 12) | (((ins >> 7) & 1) << 11) | (((ins >> 25) & 0x3F) << 5) | (((ins >> 8) & 0xF) << 1)
        imm_b = s32(imm_b_raw | (0xFFFFE000 if (imm_b_raw & 0x1000) else 0))
        imm_u = ins & 0xFFFFF000
        imm_j_raw = (((ins >> 31) & 1) << 20) | (((ins >> 12) & 0xFF) << 12) | (((ins >> 20) & 1) << 11) | (((ins >> 21) & 0x3FF) << 1)
        imm_j = s32(imm_j_raw | (0xFFE00000 if (imm_j_raw & 0x100000) else 0))

        next_pc = u32(pc + 4)
        a, b = regs[rs1], regs[rs2]

        if op == OP_ALU:
            if f7 == 1:   res = muldiv(f3, a, b)
            elif f3 == 0: res = u32(a - b) if (f7 & 0x20) else u32(a + b)
            elif f3 == 1: res = u32(a << (b & 31))
            elif f3 == 2: res = 1 if s32(a) < s32(b) else 0
            elif f3 == 3: res = 1 if a < b else 0
            elif f3 == 4: res = u32(a ^ b)
            elif f3 == 5: res = u32(s32(a) >> (b & 31)) if (f7 & 0x20) else u32(a >> (b & 31))
            elif f3 == 6: res = u32(a | b)
            else:         res = u32(a & b)
            if rd: regs[rd] = res
        elif op == OP_ALUI:
            bi = u32(imm_i)
            if f3 == 0:   res = u32(a + bi)
            elif f3 == 1: res = u32(a << (bi & 31))
            elif f3 == 2: res = 1 if s32(a) < s32(bi) else 0
            elif f3 == 3: res = 1 if a < bi else 0
            elif f3 == 4: res = u32(a ^ bi)
            elif f3 == 5: res = u32(s32(a) >> (bi & 31)) if (f7 & 0x20) else u32(a >> (bi & 31))
            elif f3 == 6: res = u32(a | bi)
            else:         res = u32(a & bi)
            if rd: regs[rd] = res
        elif op == OP_LUI:
            if rd: regs[rd] = u32(imm_u)
        elif op == OP_AUIPC:
            if rd: regs[rd] = u32(pc + imm_u)
        elif op == OP_LOAD:
            addr = u32(a + imm_i)
            if rd: regs[rd] = load_lanes(dmem[(addr >> 2) & 0x3FF], addr, f3)
        elif op == OP_STORE:
            addr = u32(a + imm_s)
            slot = (addr >> 2) & 0x3FF
            if addr < 0x40000000: dmem[slot] = store_lanes(dmem[slot], addr, b, f3)
        elif op == OP_BRANCH:
            taken = (
                (f3 == 0 and a == b) or
                (f3 == 1 and a != b) or
                (f3 == 4 and s32(a) < s32(b)) or
                (f3 == 5 and s32(a) >= s32(b)) or
                (f3 == 6 and a < b) or
                (f3 == 7 and a >= b)
            )
            if taken:
                next_pc = u32(pc + imm_b)
        elif op == OP_JAL:
            if rd: regs[rd] = u32(pc + 4)
            next_pc = u32(pc + imm_j)
        elif op == OP_JALR:
            if rd: regs[rd] = u32(pc + 4)
            next_pc = u32(a + imm_i) & 0xFFFFFFFE
        elif op == OP_CIM and f3 == 0b101:
            af = f7 & 0x7
            sa, sb = s32(a), s32(b)
            if af == 0:   res = 0 if sa < 0 else a
            elif af == 1: res = 0 if sa < 0 else (b if sa > sb else a)
            elif af == 2: res = 127 if sa > 127 else (u32(-128) if sa < -128 else a)
            elif af == 3:
                sh = sa >> (b & 31)
                res = 127 if sh > 127 else (u32(-128) if sh < -128 else u32(sh))
            elif af == 4: res = u32(((a & 0xFFFFFF) << 8) | (b & 0xFF))
            else:         res = a
            if rd: regs[rd] = res
        elif op == OP_CIM and f3 in (0b001, 0b010, 0b011, 0b110):
            # CIM_LDW (001), CIM_LDA (010), CIM_MAC (011), CIM_SYNC (110): no GPR/DMEM side-effect
            pass
        elif op == OP_SYS and f3 & 3:
            if (ins >> 20) == 0x340:
                src = rs1 if f3 & 4 else a
                old, mscratch = mscratch, {1: src, 2: mscratch | src, 3: mscratch & ~src}[f3 & 3]
                if rd: regs[rd] = old
        elif op == OP_SYS and f3 == 0:
            return regs, dmem
        pc = next_pc
    raise AssertionError(f"ISS did not halt within {max_steps} steps (last pc=0x{pc:x})!")


HANDLER, SAVE = 960, 0x700      # word address of the handler, DMEM bytes it may use

def csr(addr, rs1, f3, rd=0):
    return enc_i(addr, rs1, f3, rd, OP_SYS)

def handler_code() -> list[int]:
    """Counts the interrupts, sets the next one to a varying time, and puts back every register it uses."""
    return [
        enc_s(SAVE, 17, 0, 2, OP_STORE), enc_s(SAVE + 4, 18, 0, 2, OP_STORE), enc_s(SAVE + 8, 19, 0, 2, OP_STORE),
        enc_i(SAVE + 12, 0, 2, 18, OP_LOAD), enc_i(1, 18, 0, 18, OP_ALUI), enc_s(SAVE + 12, 18, 0, 2, OP_STORE),
        enc_i(13, 0, 0, 17, OP_ALUI), enc_r(1, 17, 18, 0, 18, OP_ALU), enc_i(63, 18, 7, 18, OP_ALUI),     # count * 13 & 63
        enc_u(0x40000, 19, OP_LUI), enc_i(0x400, 19, 2, 17, OP_LOAD), enc_r(0, 17, 18, 0, 18, OP_ALU),    # + mtime
        enc_i(20, 18, 0, 18, OP_ALUI), enc_s(0x408, 18, 19, 2, OP_STORE),
        csr(0x344, 0, 5),                                                                                # clear CIM event
        enc_i(SAVE, 0, 2, 17, OP_LOAD), enc_i(SAVE + 4, 0, 2, 18, OP_LOAD), enc_i(SAVE + 8, 0, 2, 19, OP_LOAD),
        0x30200073,                                                                                      # mret
    ]


def gen_random_program(seed: int, n_insns: int = 160, interrupts: bool = False) -> list[int]:
    rng = random.Random(seed)
    imem = [0x00000013] * 1024
    # Seed registers x1..x15 with interesting corner-case / random values;
    # keep x30 = 0x800 (DMEM Bank 1 base, word 512) and x31 = 0
    pc = 0
    if interrupts:
        for k, ins in enumerate(handler_code()):
            imem[HANDLER + k] = ins
        for ins in (enc_u(1, 1, OP_LUI), enc_i(HANDLER * 4 - 4096, 1, 0, 1, OP_ALUI), csr(0x305, 1, 1),   # mtvec
                    enc_u(0x40000, 2, OP_LUI), enc_s(0x40C, 0, 2, 2, OP_STORE), enc_s(0x408, 0, 2, 2, OP_STORE),
                    enc_u(0x10, 1, OP_LUI), enc_i(0x80, 1, 0, 1, OP_ALUI), csr(0x304, 1, 1),                # timer, CIM
                    csr(0x300, 8, 6)):                                                                    # go
            imem[pc] = ins; pc += 1
    imem[pc] = enc_i(0x400, 0, 0, 30, OP_ALUI); pc += 1
    imem[pc] = enc_r(0, 30, 30, 0, 30, OP_ALU); pc += 1
    for r in range(1, 16):
        hi = rng.randint(0, 0xFFFFF)
        lo = rng.randint(-2048, 2047)
        imem[pc] = enc_u(hi, r, OP_LUI); pc += 1
        imem[pc] = enc_i(lo, r, 0, r, OP_ALUI); pc += 1

    # Small working register pool encourages dense EX/MEM & MEM/WB forwarding + load-use hazards
    pool = [0, 1, 2, 3, 4, 5, 6, 7, 8]
    jump_targets: set[int] = set()
    for _ in range(n_insns):
        if pc >= 850:
            break
        kind = rng.choices(
            ["alu", "alui", "lui", "auipc", "store", "load_use", "load_br", "load_b2b",
             "load_sw", "load_jalr", "branch_fwd", "jal_fwd", "jalr_fwd", "cim_act", "cim_stall_fwd",
             "sub_store", "sub_load", "md", "csr"],
            weights=[18, 15, 4, 4, 10, 8, 6, 6, 6, 4, 8, 4, 4, 9, 8, 16, 16, 20, 5],
        )[0]
        if kind in ("jalr_fwd", "load_jalr") and any((pc + d) in jump_targets for d in range(1, 5)):
            kind = "jal_fwd"
        rd = rng.choice(pool)
        rs1 = rng.choice(pool)
        rs2 = rng.choice(pool)
        dmem_base = 30 if rng.random() < 0.4 else 0  # exercise both DMEM Bank 0 and Bank 1

        if kind == "alu":
            f3 = rng.randint(0, 7)
            f7 = 0x20 if (f3 in (0, 5) and rng.random() < 0.5) else 0x00
            imem[pc] = enc_r(f7, rs2, rs1, f3, rd, OP_ALU); pc += 1
        elif kind == "md":
            if rng.random() < 0.3:      # corner cases as operand
                imem[pc] = rng.choice([enc_i(-1, 0, 0, 7, OP_ALUI), enc_u(0x80000, 7, OP_LUI), enc_i(0, 0, 0, 7, OP_ALUI)]); pc += 1
                rs2 = 7
            imem[pc] = enc_r(1, rs2, rs1, rng.randint(0, 7), rd, OP_ALU); pc += 1
        elif kind == "csr":
            imem[pc] = csr(0x340, rs1, rng.choice([1, 2, 3, 5, 6, 7]), rd); pc += 1
        elif kind == "alui":
            f3 = rng.randint(0, 7)
            if f3 in (1, 5):
                shamt = rng.randint(0, 31)
                imm = (0x400 | shamt) if (f3 == 5 and rng.random() < 0.5) else shamt
            else:
                imm = rng.randint(-2048, 2047)
            imem[pc] = enc_i(imm, rs1, f3, rd, OP_ALUI); pc += 1
        elif kind == "lui":
            imem[pc] = enc_u(rng.randint(0, 0xFFFFF), rd, OP_LUI); pc += 1
        elif kind == "auipc":
            imem[pc] = enc_u(rng.randint(0, 0xFFFFF), rd, OP_AUIPC); pc += 1
        elif kind == "store":
            slot = rng.randint(0, 31) * 4
            imem[pc] = enc_s(slot, rs2, dmem_base, 0b010, OP_STORE); pc += 1
        elif kind == "sub_store":
            f3 = rng.choice([0b000, 0b001])  # SB, SH (SH stays halfword-aligned)
            off = rng.randint(0, 31) * 4 + (rng.randint(0, 3) if f3 == 0b000 else rng.choice([0, 2]))
            imem[pc] = enc_s(off, rs2, dmem_base, f3, OP_STORE); pc += 1
        elif kind == "sub_load":
            f3 = rng.choice([0b000, 0b001, 0b100, 0b101])  # LB, LH, LBU, LHU
            off = rng.randint(0, 31) * 4 + (rng.randint(0, 3) if f3 in (0b000, 0b100) else rng.choice([0, 2]))
            ld_rd = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            imem[pc] = enc_i(off, dmem_base, f3, ld_rd, OP_LOAD); pc += 1
            if rng.random() < 0.6:  # often consume the loaded value straight away
                imem[pc] = enc_r(0, rng.choice(pool), ld_rd, rng.choice([0, 4, 6, 7]), rng.choice(pool), OP_ALU); pc += 1
        elif kind == "load_use":
            slot = rng.randint(0, 31) * 4
            ld_rd = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            imem[pc] = enc_i(slot, dmem_base, 0b010, ld_rd, OP_LOAD); pc += 1
            # Immediately consume ld_rd to stress 1-cycle load-use interlock!
            imem[pc] = enc_r(0, rng.choice(pool), ld_rd, rng.choice([0, 4, 6, 7]), rng.choice(pool), OP_ALU); pc += 1
        elif kind == "load_br":
            slot = rng.randint(0, 31) * 4
            ld_rd = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            f3 = rng.choice([0, 1, 4, 5, 6, 7])
            skip = rng.randint(1, 3)
            imem[pc] = enc_i(slot, dmem_base, 0b010, ld_rd, OP_LOAD); pc += 1
            jump_targets.add(pc + skip)
            imem[pc] = enc_b(skip * 4, rs2, ld_rd, f3); pc += 1
        elif kind == "load_b2b":
            slot1 = rng.randint(0, 31) * 4
            slot2 = rng.randint(0, 31) * 4
            r1 = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            r2 = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            b2 = 30 if rng.random() < 0.4 else 0
            imem[pc] = enc_i(slot1, dmem_base, 0b010, r1, OP_LOAD); pc += 1
            imem[pc] = enc_i(slot2, b2,        0b010, r2, OP_LOAD); pc += 1
        elif kind == "load_sw":
            slot1 = rng.randint(0, 31) * 4
            slot2 = rng.randint(0, 31) * 4
            ld_rd = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            b2 = 30 if rng.random() < 0.4 else 0
            imem[pc] = enc_i(slot1, dmem_base, 0b010, ld_rd, OP_LOAD); pc += 1
            imem[pc] = enc_s(slot2, ld_rd, b2, 0b010, OP_STORE); pc += 1
        elif kind == "load_jalr":
            # Compute forward target, spill to DMEM, reload into x17, immediate JALR x17 (LW -> JALR!)
            slot = rng.randint(0, 31) * 4
            skip = rng.randint(1, 2)
            jump_targets.add(pc + 4 + skip)
            imem[pc] = enc_u(0, 16, OP_AUIPC); pc += 1
            imem[pc] = enc_i((4 + skip) * 4, 16, 0, 16, OP_ALUI); pc += 1
            imem[pc] = enc_s(slot, 16, dmem_base, 0b010, OP_STORE); pc += 1
            imem[pc] = enc_i(slot, dmem_base, 0b010, 17, OP_LOAD); pc += 1
            imem[pc] = enc_i(0, 17, 0, rd, OP_JALR); pc += 1
        elif kind == "branch_fwd":
            f3 = rng.choice([0, 1, 4, 5, 6, 7])
            skip = rng.randint(1, 3)  # forward-only so guaranteed termination
            jump_targets.add(pc + skip)
            imem[pc] = enc_b(skip * 4, rs2, rs1, f3); pc += 1
        elif kind == "jal_fwd":
            skip = rng.randint(1, 3)
            jump_targets.add(pc + skip)
            imem[pc] = enc_j(skip * 4, rd); pc += 1
        elif kind == "jalr_fwd":
            # AUIPC x16, 0 -> x16 = byte_pc; JALR rd, (skip+1)*4(x16) always jumps strictly forward
            skip = rng.randint(1, 3)
            jump_targets.add(pc + 1 + skip)
            imem[pc] = enc_u(0, 16, OP_AUIPC); pc += 1
            imem[pc] = enc_i((skip + 1) * 4, 16, 0, rd, OP_JALR); pc += 1
        elif kind == "cim_act":
            af = rng.randint(0, 4)
            imem[pc] = enc_r(af, rs2, rs1, 0b101, rd, OP_CIM); pc += 1
        elif kind == "cim_stall_fwd":
            # Stress MEM/WB -> EX forwarding across cim_stall (CIM_MAC + producer + CIM_SYNC/LDW + consumer)
            prod_r = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            cons_r = rng.choice([1, 2, 3, 4, 5, 6, 7, 8])
            imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1  # CIM_MAC (sets cim_busy)
            if rng.random() < 0.5:
                imem[pc] = enc_i(rng.randint(-512, 511), rs1, 0, prod_r, OP_ALUI); pc += 1
            else:
                slot = rng.randint(0, 31) * 4
                imem[pc] = enc_i(slot, dmem_base, 0b010, prod_r, OP_LOAD); pc += 1
            if rng.random() < 0.7:
                imem[pc] = enc_i(0, 0, 0b110, 0, OP_CIM); pc += 1  # CIM_SYNC (stalls in MEM)
            else:
                imem[pc] = enc_s(0, rs2, 0, 0b001, OP_CIM); pc += 1  # CIM_LDW (stalls in MEM)
            if rng.random() < 0.5:
                imem[pc] = enc_r(0, rs2, prod_r, 0, cons_r, OP_ALU); pc += 1  # rs1 forwarded
            else:
                imem[pc] = enc_r(0, prod_r, rs1, 0, cons_r, OP_ALU); pc += 1  # rs2 forwarded

    pc += 3     # NOPs, so that the last jump cannot skip what follows
    if interrupts:
        imem[pc] = csr(0x300, 8, 7); pc += 1    # interrupts off
        imem[pc] = csr(0x305, 0, 5); pc += 1    # no handler: ECALL halts again
    # Dump all 32 registers to DMEM[256..287] so testbench can check architectural state cleanly
    for r in range(32):
        imem[pc] = enc_s(1024 + r * 4, r, 0, 0b010, OP_STORE); pc += 1
    # HALT (followed immediately by a trap store to verify zero HALT shadow execution!)
    imem[pc] = 0x00000073; pc += 1
    imem[pc] = enc_s(1024, 1, 0, 0b010, OP_STORE); pc += 1
    return imem


def load_openram_imem_and_clear_dmem(dut, imem: list[int]):
    """Populate 2x2KB OpenRAM IMEM banks and zero 2x2KB OpenRAM DMEM banks."""
    for idx in range(512):
        dut.u_imem_b0.mem[idx].value = imem[idx]
        dut.u_imem_b1.mem[idx].value = imem[512 + idx]
        dut.u_dmem_b0.mem[idx].value = 0
        dut.u_dmem_b1.mem[idx].value = 0


def read_openram_dmem(dut, word_idx: int) -> int:
    if word_idx < 512:
        return int(dut.u_dmem_b0.mem[word_idx].value)
    return int(dut.u_dmem_b1.mem[word_idx - 512].value)


@cocotb.test()
async def test_halt_no_shadow(dut):
    """Directed regression proving HALT has zero 1-instruction shadow/delay-slot execution."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())

    # Subcase A: SW immediately after HALT must NOT write DMEM[0]; instret must be exact (=3)
    # Subcase B: ADDI immediately after HALT must NOT write x4; instret must be exact (=2)
    # Subcase C: JAL immediately after HALT must NOT redirect PC or write x5
    cases = [
        ("halt_shadow_sw", [
            enc_i(0x222, 0, 0, 2, OP_ALUI),       # addi x2, x0, 0x222
            enc_i(0x111, 0, 0, 1, OP_ALUI),       # addi x1, x0, 0x111
            0x00000073,                           # HALT (instret=3)
            enc_s(0, 2, 0, 0b010, OP_STORE),      # shadow SW x2, 0(x0) -- MUST NOT EXECUTE
            enc_i(0x444, 0, 0, 4, OP_ALUI),       # shadow ADDI -- MUST NOT EXECUTE
        ], 3),
        ("halt_shadow_addi", [
            enc_i(0x111, 0, 0, 1, OP_ALUI),       # addi x1, x0, 0x111
            0x00000073,                           # HALT (instret=2)
            enc_i(0x444, 0, 0, 4, OP_ALUI),       # shadow ADDI x4, x0, 0x444 -- MUST NOT EXECUTE
        ], 2),
        ("halt_shadow_jal", [
            enc_i(0x111, 0, 0, 1, OP_ALUI),       # addi x1, x0, 0x111
            0x00000073,                           # HALT (instret=2)
            enc_j(16, 5),                         # shadow JAL x5, +16 -- MUST NOT EXECUTE
            enc_s(0, 1, 0, 0b010, OP_STORE),
        ], 2),
    ]

    for name, prog, exp_instret in cases:
        imem = [0x00000013] * 1024
        for idx, ins in enumerate(prog):
            imem[idx] = ins

        dut.rst_n.value = 0
        await FallingEdge(dut.clk)
        load_openram_imem_and_clear_dmem(dut, imem)
        for _ in range(4):
            await FallingEdge(dut.clk)
        dut.rst_n.value = 1

        for _ in range(100):
            await RisingEdge(dut.clk)
            if int(dut.halted.value) == 1:
                break
        else:
            raise AssertionError(f"{name}: DUT did not halt!")

        for _ in range(10):
            await RisingEdge(dut.clk)

        got_dmem0 = read_openram_dmem(dut, 0)
        got_x4 = int(dut.u_core.u_regfile.regs[4].value)
        got_x5 = int(dut.u_core.u_regfile.regs[5].value)
        got_instret = int(dut.u_core.csr_instret.value)
        assert got_dmem0 == 0, f"{name}: shadow SW corrupted DMEM[0]=0x{got_dmem0:08x}"
        assert got_x4 == 0, f"{name}: shadow ADDI mutated x4=0x{got_x4:08x}"
        assert got_x5 == 0, f"{name}: shadow JAL mutated x5=0x{got_x5:08x}"
        assert got_instret == exp_instret, f"{name}: instret={got_instret} != exp={exp_instret}"
    dut._log.info("Directed HALT no-shadow test PASS (SW, ADDI, JAL all squashed)")


@cocotb.test()
async def test_byte_lanes(dut):
    """Directed: every load type from every byte position, with positive and negative data, and every SB / SH position.
    Each load is checked twice: as written to the register file, and as forwarded to the next instruction."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())

    words = [0x80FF7F01, 0x017F80FF, 0xFE0182C0, 0x7E3C0F55]
    loads = [(name, f3, 1, off) for name, f3 in (("lb", 0b000), ("lbu", 0b100)) for off in range(4)]
    loads += [(name, f3, 2, off) for name, f3 in (("lh", 0b001), ("lhu", 0b101)) for off in (0, 2)]
    stores = [("sb", 0b000, 1, off) for off in range(4)] + [("sh", 0b001, 2, off) for off in (0, 2)]

    prog, expect, out = [], [], 0x100                                       # results from byte address 0x100
    def li(rd, value):
        prog.append(enc_u((value + 0x800) >> 12, rd, OP_LUI))
        prog.append(enc_i(value, rd, 0, rd, OP_ALUI))
    def sw(rs, addr):
        prog.append(enc_s(addr, rs, 0, 0b010, OP_STORE))

    for i, word in enumerate(words):
        li(1, word)
        sw(1, 4 * i)
        for name, f3, size, off in loads:
            prog.append(enc_i(4 * i + off, 0, f3, 2, OP_LOAD))
            prog.append(enc_r(0, 0, 2, 0, 3, OP_ALU))                       # add x3, x2, x0 uses the load at once
            sw(2, out)
            sw(3, out + 4)
            want = u32(int.from_bytes(word.to_bytes(4, "little")[off:off + size], "little", signed=name in ("lb", "lh")))
            expect += [(out, want, f"{name} byte {off} of 0x{word:08x}"), (out + 4, want, f"{name} byte {off} of 0x{word:08x}, forwarded")]
            out += 8

    background, data = 0x11223344, 0xA5C3F09E
    for name, f3, size, off in stores:
        li(1, background)
        sw(1, out)
        li(2, data)
        prog.append(enc_s(out + off, 2, 0, f3, OP_STORE))
        lanes = bytearray(background.to_bytes(4, "little"))
        lanes[off:off + size] = data.to_bytes(4, "little")[:size]
        expect.append((out, int.from_bytes(lanes, "little"), f"{name} to byte {off}"))
        out += 4
    prog.append(0x00000073)                                                 # HALT

    dut.rst_n.value = 0
    await FallingEdge(dut.clk)
    load_openram_imem_and_clear_dmem(dut, prog + [0x00000013] * (1024 - len(prog)))
    for _ in range(4):
        await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    for _ in range(2000):
        await RisingEdge(dut.clk)
        if int(dut.halted.value) == 1:
            break
    else:
        raise AssertionError("byte-lane test did not halt!")
    for _ in range(2):
        await RisingEdge(dut.clk)

    bad = [f"{what}: got 0x{got:08x}, want 0x{want:08x}" for addr, want, what in expect if (got := read_openram_dmem(dut, addr >> 2)) != want]
    assert not bad, f"{len(bad)} of {len(expect)} wrong: " + "; ".join(bad[:6])
    dut._log.info(f"Directed byte-lane test PASS ({len(expect)} results)")


@cocotb.test()
async def test_cim_stall_forwarding(dut):
    """Directed regression for MEM/WB -> EX forwarding across cim_stall (rs1, rs2, lw, cim.ldw)."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())

    imem = [0x00000013] * 1024
    pc = 0
    # Store 0x123400AA into DMEM[0] for load-producer test
    imem[pc] = enc_u(0x12340, 1, OP_LUI); pc += 1
    imem[pc] = enc_i(0x0AA, 1, 0, 1, OP_ALUI); pc += 1
    imem[pc] = enc_s(0, 1, 0, 0b010, OP_STORE); pc += 1

    # Case 1: ALU producer -> rs1 forwarded across CIM_SYNC stall
    imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1          # CIM_MAC
    imem[pc] = enc_i(0x055, 0, 0, 5, OP_ALUI); pc += 1         # addi x5, x0, 0x55
    imem[pc] = enc_i(0, 0, 0b110, 0, OP_CIM); pc += 1          # CIM_SYNC
    imem[pc] = enc_r(0, 0, 5, 0, 6, OP_ALU); pc += 1           # add x6, x5, x0 -> expect 0x55

    # Case 2: ALU producer -> rs2 forwarded across CIM_SYNC stall
    imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1          # CIM_MAC
    imem[pc] = enc_i(0x077, 0, 0, 5, OP_ALUI); pc += 1         # addi x5, x0, 0x77
    imem[pc] = enc_i(0, 0, 0b110, 0, OP_CIM); pc += 1          # CIM_SYNC
    imem[pc] = enc_r(0, 5, 0, 0, 7, OP_ALU); pc += 1           # add x7, x0, x5 -> expect 0x77

    # Case 3: LW producer -> rs1 forwarded across CIM_SYNC stall
    imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1          # CIM_MAC
    imem[pc] = enc_i(0, 0, 0b010, 5, OP_LOAD); pc += 1         # lw x5, 0(x0) -> 0x123400AA
    imem[pc] = enc_i(0, 0, 0b110, 0, OP_CIM); pc += 1          # CIM_SYNC
    imem[pc] = enc_r(0, 0, 5, 0, 8, OP_ALU); pc += 1           # add x8, x5, x0 -> expect 0x123400AA

    # Case 4: ALU producer -> both rs1 & rs2 forwarded across CIM_LDW stall
    imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1          # CIM_MAC
    imem[pc] = enc_i(0x033, 0, 0, 5, OP_ALUI); pc += 1         # addi x5, x0, 0x33
    imem[pc] = enc_s(0, 0, 0, 0b001, OP_CIM); pc += 1          # CIM_LDW (stalls while busy)
    imem[pc] = enc_r(0, 5, 5, 0, 9, OP_ALU); pc += 1           # add x9, x5, x5 -> expect 0x66

    # Sync and dump x6..x9 to DMEM[10..13]
    imem[pc] = enc_i(0, 0, 0b110, 0, OP_CIM); pc += 1
    imem[pc] = enc_s(40, 6, 0, 0b010, OP_STORE); pc += 1
    imem[pc] = enc_s(44, 7, 0, 0b010, OP_STORE); pc += 1
    imem[pc] = enc_s(48, 8, 0, 0b010, OP_STORE); pc += 1
    imem[pc] = enc_s(52, 9, 0, 0b010, OP_STORE); pc += 1
    imem[pc] = 0x00000073; pc += 1                             # HALT

    exp_regs, _ = run_iss(imem)

    dut.rst_n.value = 0
    await FallingEdge(dut.clk)
    load_openram_imem_and_clear_dmem(dut, imem)
    for _ in range(4):
        await FallingEdge(dut.clk)
    dut.rst_n.value = 1

    for cyc in range(500):
        await RisingEdge(dut.clk)
        if int(dut.halted.value) == 1:
            break
    else:
        raise AssertionError("Directed cim_stall forwarding test did not halt!")
    for _ in range(2):
        await RisingEdge(dut.clk)

    checks = [(10, 6, 0x55), (11, 7, 0x77), (12, 8, 0x123400AA), (13, 9, 0x66)]
    for slot, reg, exp in checks:
        got = read_openram_dmem(dut, slot)
        assert exp_regs[reg] == exp
        assert got == exp, f"cim_stall forwarding x{reg}: got=0x{got:08x} != exp=0x{exp:08x}"
    dut._log.info(f"Directed cim_stall forwarding test PASS ({cyc} cycles)")


@cocotb.test()
async def test_cim_rd_and_backward_loop(dut):
    """Directed test for backward-branch loop + CIM.RD load-use interlock + CIM.RD behind cim_stall."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())

    imem = [0x00000013] * 1024
    pc = 0
    # 1. Backward-branch loop: sum i = 1..10 into x2 (= 55)
    imem[pc] = enc_i(10, 0, 0, 1, OP_ALUI); pc += 1            # x1 = 10
    imem[pc] = enc_i(0,  0, 0, 2, OP_ALUI); pc += 1            # x2 = 0
    loop_pc = pc
    imem[pc] = enc_r(0, 1, 2, 0, 2, OP_ALU); pc += 1           # x2 = x2 + x1
    imem[pc] = enc_i(-1, 1, 0, 1, OP_ALUI); pc += 1            # x1 = x1 - 1
    imem[pc] = enc_b((loop_pc - pc) * 4, 0, 1, 1); pc += 1     # bne x1, x0, loop_pc
    imem[pc] = enc_s(0, 2, 0, 0b010, OP_STORE); pc += 1        # DMEM[0] = 55

    # 2. Load row 0 weights = [1, 2, 3, 4] (packed 0x04030201) & activation x[0] = 5 (0x00000005),
    #    run CIM_MAC, stall on CIM_RD (tests cim_stall + CIM_RD load-use interlock!)
    imem[pc] = enc_u(0x04030, 3, OP_LUI); pc += 1
    imem[pc] = enc_i(0x201, 3, 0, 3, OP_ALUI); pc += 1         # x3 = 0x04030201 (cols 0..3 = 1,2,3,4)
    imem[pc] = enc_i(5, 0, 0, 4, OP_ALUI); pc += 1             # x4 = 0x00000005 (row 0 act = 5)
    imem[pc] = enc_s(0, 3, 0, 0b001, OP_CIM); pc += 1          # CIM_LDW row=0, grp=0, wdata=x3
    imem[pc] = enc_s(0, 4, 0, 0b010, OP_CIM); pc += 1          # CIM_LDA grp=0, wdata=x4
    imem[pc] = enc_i(0, 0, 0b011, 0, OP_CIM); pc += 1          # CIM_MAC (exact mode)
    # Consumer right after CIM_RD stresses BOTH cim_stall (on CIM_RD) and 1-cycle CIM_RD load-use interlock!
    imem[pc] = enc_i(1, 0, 0b100, 5, OP_CIM); pc += 1          # CIM_RD x5, col=1 (expect 2*5 = 10)
    imem[pc] = enc_i(100, 5, 0, 6, OP_ALUI); pc += 1           # addi x6, x5, 100 (expect 110)
    imem[pc] = enc_i(3, 0, 0b100, 7, OP_CIM); pc += 1          # CIM_RD x7, col=3 (expect 4*5 = 20)
    imem[pc] = enc_r(0, 7, 6, 0, 8, OP_ALU); pc += 1           # add x8, x6, x7 (expect 130)
    imem[pc] = enc_s(4, 5, 0, 0b010, OP_STORE); pc += 1        # DMEM[1] = 10
    imem[pc] = enc_s(8, 6, 0, 0b010, OP_STORE); pc += 1        # DMEM[2] = 110
    imem[pc] = enc_s(12, 8, 0, 0b010, OP_STORE); pc += 1       # DMEM[3] = 130
    imem[pc] = 0x00000073; pc += 1                             # HALT

    dut.rst_n.value = 0
    await FallingEdge(dut.clk)
    load_openram_imem_and_clear_dmem(dut, imem)
    for _ in range(4):
        await FallingEdge(dut.clk)
    dut.rst_n.value = 1

    for cyc in range(500):
        await RisingEdge(dut.clk)
        if int(dut.halted.value) == 1:
            break
    else:
        raise AssertionError("Backward loop + CIM.RD test did not halt!")
    for _ in range(2):
        await RisingEdge(dut.clk)

    for slot, exp, label in [(0, 55, "loop_sum"), (1, 10, "cim_rd_col1"), (2, 110, "cim_rd_load_use"), (3, 130, "cim_rd_col3_add")]:
        got = read_openram_dmem(dut, slot)
        assert got == exp, f"{label}: got={got} != exp={exp}"
    dut._log.info(f"Backward-branch loop + CIM.RD load-use test PASS ({cyc} cycles)")


@cocotb.test()
async def test_random_isa_vs_iss(dut):
    """Run 40 independent randomized RV32I+CIM programs and compare vs Python ISS."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())

    await compare_programs(dut, range(1, 41), interrupts=False)


@cocotb.test()
async def test_random_isa_with_interrupts(dut):
    """The same comparison while a timer and the CIM array interrupt the programs at varying places."""
    cocotb.start_soon(Clock(dut.clk, 28, unit="ns").start())
    await compare_programs(dut, range(41, 71), interrupts=True)


async def compare_programs(dut, seeds, interrupts):
    taken = 0
    for seed in seeds:
        imem = gen_random_program(seed=100 + seed, n_insns=160, interrupts=interrupts)
        exp_regs, exp_dmem = run_iss(imem)

        dut.rst_n.value = 0
        await FallingEdge(dut.clk)
        load_openram_imem_and_clear_dmem(dut, imem)
        for _ in range(4):
            await FallingEdge(dut.clk)
        dut.rst_n.value = 1

        # Wait until halted
        for cyc in range(20000):
            await RisingEdge(dut.clk)
            if int(dut.halted.value) == 1:
                break
        else:
            raise AssertionError(f"Seed {seed}: DUT did not halt within 20000 cycles!")

        for _ in range(2):
            await RisingEdge(dut.clk)

        # Verify all 32 architectural registers (dumped to DMEM[256..287])
        for r in range(32):
            got = read_openram_dmem(dut, 256 + r)
            assert got == exp_regs[r], (
                f"Seed {seed} reg x{r}: RTL=0x{got:08x} != ISS=0x{exp_regs[r]:08x}"
            )

        # Verify DMEM working slots in BOTH Bank 0 [0..31] and Bank 1 [512..543]
        for slot in list(range(32)) + list(range(512, 544)):
            got = read_openram_dmem(dut, slot)
            assert got == exp_dmem[slot], (
                f"Seed {seed} DMEM[{slot}]: RTL=0x{got:08x} != ISS=0x{exp_dmem[slot]:08x}"
            )
        dut._log.info(f"Seed {seed}: PASS (halted in {cyc} cycles; 32 regs + 64 DMEM slots across Bank0/Bank1 bit-exact vs ISS)")
        if interrupts:
            n = read_openram_dmem(dut, (SAVE + 12) >> 2)
            assert n > 10, f"Seed {seed}: only {n} interrupts"
            taken += n
    if interrupts:
        dut._log.info(f"{taken} interrupts taken, results as without interrupts")
