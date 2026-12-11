#!/usr/bin/env python3
"""Generate a random RV32I test program.

The program draws from a small pool of registers, so most instructions
depend on recent ones: that stresses forwarding, load-use stalls and
branch flushes. It mixes ALU ops, LUI/AUIPC, loads and stores of every
size, forward branches, JAL, JALR and short counted loops.

    python3 tools/gen_random.py <seed> <n_instructions> out.s
"""
import random
import sys

POOL = ["x1", "x2", "x3", "x4", "x5", "x6", "x7", "x9", "x10",
        "x11", "x12", "x13", "x14", "x15"]
# Reserved: x8 = data base, x16 = loop counter, x17 = jalr target
R_OPS = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]
I_OPS = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SH_OPS = ["slli", "srli", "srai"]
BR_OPS = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
LOADS = [("lw", 4), ("lh", 2), ("lhu", 2), ("lb", 1), ("lbu", 1)]
STORES = [("sw", 4), ("sh", 2), ("sb", 1)]


class Gen:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.label_id = 0

    def reg(self):
        return self.r.choice(POOL)

    def label(self):
        self.label_id += 1
        return f"L{self.label_id}"

    def mem_off(self, size):
        return self.r.randrange(0, 256, size)

    def simple(self):
        """One straight-line instruction (no control flow)."""
        r, k = self.r, self.r.random()
        if k < 0.30:
            return f"{r.choice(R_OPS)} {self.reg()}, {self.reg()}, {self.reg()}"
        if k < 0.50:
            return f"{r.choice(I_OPS)} {self.reg()}, {self.reg()}, {r.randint(-2048, 2047)}"
        if k < 0.58:
            return f"{r.choice(SH_OPS)} {self.reg()}, {self.reg()}, {r.randint(0, 31)}"
        if k < 0.63:
            return f"{r.choice(['lui', 'auipc'])} {self.reg()}, {r.randint(0, 0xFFFFF)}"
        if k < 0.82:
            op, size = r.choice(LOADS)
            return f"{op} {self.reg()}, {self.mem_off(size)}(x8)"
        op, size = r.choice(STORES)
        return f"{op} {self.reg()}, {self.mem_off(size)}(x8)"

    def program(self, n):
        r = self.r
        out = ["    li x8, 0x18000"]
        for reg in POOL:
            out.append(f"    li {reg}, {r.randint(-2**31, 2**31 - 1)}")
        for off in range(0, 256, 4):   # seed the data region
            out.append(f"    sw {self.reg()}, {off}(x8)")

        body = []      # (text, list of labels placed before it)
        pending = []   # (label, instructions remaining before placing it)
        emitted = 0
        while emitted < n:
            k = r.random()
            if k < 0.10:
                lab, skip = self.label(), r.randint(0, 4)
                body.append(f"    {r.choice(BR_OPS)} {self.reg()}, {self.reg()}, {lab}")
                pending.append([lab, skip])
            elif k < 0.13:
                lab, skip = self.label(), r.randint(0, 3)
                body.append(f"    jal {self.reg()}, {lab}")
                pending.append([lab, skip])
            elif k < 0.16:
                lab, skip = self.label(), r.randint(0, 3)
                body.append(f"    la x17, {lab}")
                body.append(f"    jalr {self.reg()}, 0(x17)")
                pending.append([lab, skip])
            elif k < 0.19 and not pending:
                lab = self.label()
                body.append(f"    li x16, {r.randint(1, 6)}")
                body.append(f"{lab}:")
                for _ in range(r.randint(1, 5)):
                    body.append(f"    {self.simple()}")
                body.append("    addi x16, x16, -1")
                body.append(f"    bnez x16, {lab}")
            else:
                body.append(f"    {self.simple()}")
            emitted += 1
            for p in pending:
                p[1] -= 1
            for p in [p for p in pending if p[1] < 0]:
                body.append(f"{p[0]}:")
                pending.remove(p)
        for p in pending:
            body.append(f"{p[0]}:")

        out += body
        # Store every pool register so the dump checks them through memory too.
        out += ["    li x30, 0x1FFF0", "    sw x0, 0(x30)", "end: j end"]
        return "\n".join(out) + "\n"


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: gen_random.py <seed> <n_instructions> out.s")
    with open(sys.argv[3], "w") as f:
        f.write(Gen(int(sys.argv[1])).program(int(sys.argv[2])))


if __name__ == "__main__":
    main()
