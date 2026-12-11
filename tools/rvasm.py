#!/usr/bin/env python3
"""Small RV32I assembler for the test programs.

Supports every RV32I base instruction the core implements, labels,
comments (# or //), .word, and the pseudo-instructions nop, li, la, mv,
not, neg, j, jr, ret, call, beqz, bnez, bltz, bgez, blez, bgtz, bgt, ble,
bgtu, bleu.

    python3 tools/rvasm.py prog.s prog.hex
"""
import re
import sys

BASE = 0x0001_0000

ABI = ["zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1",
       "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7",
       "s2", "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11",
       "t3", "t4", "t5", "t6"]
REGS = {n: i for i, n in enumerate(ABI)}
REGS.update({f"x{i}": i for i in range(32)})
REGS["fp"] = 8

R_OPS = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7)}
I_OPS = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
SHIFT_I = {"slli": (0x00, 1), "srli": (0x00, 5), "srai": (0x20, 5)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}


class AsmError(Exception):
    pass


def reg(tok):
    tok = tok.strip()
    if tok not in REGS:
        raise AsmError(f"bad register '{tok}'")
    return REGS[tok]


def num(tok, labels=None):
    tok = tok.strip()
    if labels is not None and tok in labels:
        return labels[tok]
    try:
        return int(tok, 0)
    except ValueError:
        raise AsmError(f"bad number or unknown label '{tok}'")


def check_range(v, bits, signed=True, what="immediate"):
    lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    if not lo <= v <= hi:
        raise AsmError(f"{what} {v} out of range for {bits} bits")


def r_type(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def i_type(imm, rs1, f3, rd, op):
    check_range(imm, 12)
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def s_type(imm, rs2, rs1, f3, op):
    check_range(imm, 12)
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def b_type(off, rs2, rs1, f3):
    check_range(off, 13, what="branch offset")
    if off & 1:
        raise AsmError("branch offset must be even")
    o = off & 0x1FFF
    return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | \
        (f3 << 12) | (((o >> 1) & 0xF) << 8) | (((o >> 11) & 1) << 7) | 0x63


def u_type(imm20, rd, op):
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op


def j_type(off, rd):
    check_range(off, 21, what="jump offset")
    o = off & 0x1FFFFF
    return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3FF) << 21) | (((o >> 11) & 1) << 20) | \
        (((o >> 12) & 0xFF) << 12) | (rd << 7) | 0x6F


def hi_lo(value):
    """Split a 32-bit value into (upper20, lower12) for lui+addi."""
    value &= 0xFFFFFFFF
    lo = value & 0xFFF
    if lo >= 0x800:
        lo -= 0x1000
    hi = ((value - lo) >> 12) & 0xFFFFF
    return hi, lo


def split_operands(rest):
    return [t.strip() for t in rest.split(",")] if rest.strip() else []


def mem_operand(tok):
    m = re.fullmatch(r"\s*(-?\w*)\s*\(\s*(\w+)\s*\)\s*", tok)
    if not m:
        raise AsmError(f"bad memory operand '{tok}'")
    return (int(m.group(1), 0) if m.group(1) else 0), reg(m.group(2))


def expand(mn, ops):
    """Expand pseudo-instructions. Returns list of (mnemonic, operands)."""
    if mn == "nop":
        return [("addi", ["x0", "x0", "0"])]
    if mn == "mv":
        return [("addi", [ops[0], ops[1], "0"])]
    if mn == "not":
        return [("xori", [ops[0], ops[1], "-1"])]
    if mn == "neg":
        return [("sub", [ops[0], "x0", ops[1]])]
    if mn == "j":
        return [("jal", ["x0", ops[0]])]
    if mn == "jr":
        return [("jalr", ["x0", ops[0], "0"])]
    if mn == "ret":
        return [("jalr", ["x0", "ra", "0"])]
    if mn == "call":
        return [("jal", ["ra", ops[0]])]
    if mn == "li" or mn == "la":
        return [("__li", ops)]  # always two words so label addresses stay stable
    zb = {"beqz": "beq", "bnez": "bne", "bltz": "blt", "bgez": "bge"}
    if mn in zb:
        return [(zb[mn], [ops[0], "x0", ops[1]])]
    if mn == "blez":
        return [("bge", ["x0", ops[0], ops[1]])]
    if mn == "bgtz":
        return [("blt", ["x0", ops[0], ops[1]])]
    swap = {"bgt": "blt", "ble": "bge", "bgtu": "bltu", "bleu": "bgeu"}
    if mn in swap:
        return [(swap[mn], [ops[1], ops[0], ops[2]])]
    return [(mn, ops)]


def size_of(mn):
    return 8 if mn == "__li" else 4


def encode(mn, ops, pc, labels):
    if mn == "__li":
        rd = reg(ops[0])
        hi, lo = hi_lo(num(ops[1], labels))
        return [u_type(hi, rd, 0x37), i_type(lo, rd, 0, rd, 0x13)]
    if mn == ".word":
        return [num(ops[0], labels) & 0xFFFFFFFF]
    if mn in R_OPS:
        f7, f3 = R_OPS[mn]
        return [r_type(f7, reg(ops[2]), reg(ops[1]), f3, reg(ops[0]), 0x33)]
    if mn in I_OPS:
        return [i_type(num(ops[2], labels), reg(ops[1]), I_OPS[mn], reg(ops[0]), 0x13)]
    if mn in SHIFT_I:
        f7, f3 = SHIFT_I[mn]
        sh = num(ops[2])
        check_range(sh, 5, signed=False, what="shift amount")
        return [r_type(f7, sh, reg(ops[1]), f3, reg(ops[0]), 0x13)]
    if mn in LOADS:
        off, rs1 = mem_operand(ops[1])
        return [i_type(off, rs1, LOADS[mn], reg(ops[0]), 0x03)]
    if mn in STORES:
        off, rs1 = mem_operand(ops[1])
        return [s_type(off, reg(ops[0]), rs1, STORES[mn], 0x23)]
    if mn in BRANCHES:
        return [b_type(num(ops[2], labels) - pc, reg(ops[1]), reg(ops[0]), BRANCHES[mn])]
    if mn == "lui":
        return [u_type(num(ops[1]), reg(ops[0]), 0x37)]
    if mn == "auipc":
        return [u_type(num(ops[1]), reg(ops[0]), 0x17)]
    if mn == "jal":
        if len(ops) == 1:
            ops = ["ra"] + ops
        return [j_type(num(ops[1], labels) - pc, reg(ops[0]))]
    if mn == "jalr":
        if len(ops) == 1:
            return [i_type(0, reg(ops[0]), 0, 1, 0x67)]
        if len(ops) == 2 and "(" in ops[1]:
            off, rs1 = mem_operand(ops[1])
            return [i_type(off, rs1, 0, reg(ops[0]), 0x67)]
        return [i_type(num(ops[2], labels), reg(ops[1]), 0, reg(ops[0]), 0x67)]
    raise AsmError(f"unknown instruction '{mn}'")


def assemble(text):
    lines = []
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = re.split(r"#|//", raw, maxsplit=1)[0].strip()
        while True:
            m = re.match(r"^([A-Za-z_.][\w.]*)\s*:\s*(.*)$", line)
            if not m:
                break
            lines.append((lineno, "label", m.group(1)))
            line = m.group(2).strip()
        if line:
            parts = line.split(None, 1)
            mn = parts[0].lower()
            ops = split_operands(parts[1] if len(parts) > 1 else "")
            for emn, eops in expand(mn, ops):
                lines.append((lineno, emn, eops))

    labels, pc = {}, BASE
    for lineno, kind, arg in lines:
        if kind == "label":
            if arg in labels:
                raise AsmError(f"line {lineno}: duplicate label '{arg}'")
            labels[arg] = pc
        else:
            pc += size_of(kind)

    words, pc = [], BASE
    for lineno, kind, arg in lines:
        if kind == "label":
            continue
        try:
            enc = encode(kind, arg, pc, labels)
        except (AsmError, IndexError) as e:
            raise AsmError(f"line {lineno}: {e}") from None
        words.extend(enc)
        pc += 4 * len(enc)
    return words


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: rvasm.py prog.s prog.hex")
    with open(sys.argv[1]) as f:
        words = assemble(f.read())
    with open(sys.argv[2], "w") as f:
        f.write("\n".join(f"{w:08x}" for w in words) + "\n")


if __name__ == "__main__":
    main()
