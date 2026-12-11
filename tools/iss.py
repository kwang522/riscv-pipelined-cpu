#!/usr/bin/env python3
"""RV32I instruction-set simulator used as the reference model.

Runs a .hex program from 0x0001_0000 until it stores to TOHOST, then writes
the same dump format as the testbench (registers + data region).

    python3 tools/iss.py prog.hex expected.txt
"""
import sys

BASE = 0x0001_0000
WORDS = 16384
TOHOST = 0x0001_FFF0
DATA_BASE = 0x0001_8000
DATA_WORDS = 256
MASK = 0xFFFFFFFF


def sx(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def s32(v):
    return sx(v, 32)


class ISS:
    def __init__(self, words):
        self.mem = bytearray(WORDS * 4)
        for i in range(WORDS):
            self.mem[4 * i:4 * i + 4] = (0x13).to_bytes(4, "little")
        for i, w in enumerate(words):
            self.mem[4 * i:4 * i + 4] = w.to_bytes(4, "little")
        self.x = [0] * 32
        self.pc = BASE
        self.steps = 0

    def load(self, addr, n):
        o = addr - BASE
        if not 0 <= o <= len(self.mem) - n:
            return 0
        return int.from_bytes(self.mem[o:o + n], "little")

    def store(self, addr, n, v):
        o = addr - BASE
        if 0 <= o <= len(self.mem) - n:
            self.mem[o:o + n] = (v & ((1 << (8 * n)) - 1)).to_bytes(n, "little")

    def step(self):
        """Execute one instruction. Returns True when TOHOST was written."""
        i = self.load(self.pc, 4)
        op, rd, f3 = i & 0x7F, (i >> 7) & 0x1F, (i >> 12) & 7
        rs1, rs2, f7 = (i >> 15) & 0x1F, (i >> 20) & 0x1F, i >> 25
        a, b = self.x[rs1], self.x[rs2]
        imm_i = sx(i >> 20, 12)
        imm_s = sx(((i >> 25) << 5) | ((i >> 7) & 0x1F), 12)
        imm_b = sx((((i >> 31) & 1) << 12) | (((i >> 7) & 1) << 11) |
                   (((i >> 25) & 0x3F) << 5) | (((i >> 8) & 0xF) << 1), 13)
        imm_u = i & 0xFFFFF000
        imm_j = sx((((i >> 31) & 1) << 20) | (((i >> 12) & 0xFF) << 12) |
                   (((i >> 20) & 1) << 11) | (((i >> 21) & 0x3FF) << 1), 21)
        next_pc = (self.pc + 4) & MASK
        result = None
        done = False

        def alu(x, y, f3, alt):
            sh = y & 0x1F
            if f3 == 0:
                return (x - y if alt else x + y) & MASK
            if f3 == 1:
                return (x << sh) & MASK
            if f3 == 2:
                return int(s32(x) < s32(y))
            if f3 == 3:
                return int(x < y)
            if f3 == 4:
                return x ^ y
            if f3 == 5:
                return (s32(x) >> sh) & MASK if alt else x >> sh
            if f3 == 6:
                return x | y
            return x & y

        if op == 0x37:
            result = imm_u
        elif op == 0x17:
            result = (self.pc + imm_u) & MASK
        elif op == 0x6F:
            result, next_pc = (self.pc + 4) & MASK, (self.pc + imm_j) & MASK
        elif op == 0x67:
            result, next_pc = (self.pc + 4) & MASK, (a + imm_i) & MASK & ~1
        elif op == 0x63:
            taken = {0: a == b, 1: a != b, 4: s32(a) < s32(b), 5: s32(a) >= s32(b),
                     6: a < b, 7: a >= b}.get(f3, False)
            if taken:
                next_pc = (self.pc + imm_b) & MASK
        elif op == 0x03:
            addr = (a + imm_i) & MASK
            result = {0: lambda: sx(self.load(addr, 1), 8) & MASK,
                      1: lambda: sx(self.load(addr, 2), 16) & MASK,
                      2: lambda: self.load(addr, 4),
                      4: lambda: self.load(addr, 1),
                      5: lambda: self.load(addr, 2)}[f3]()
        elif op == 0x23:
            addr = (a + imm_s) & MASK
            self.store(addr, {0: 1, 1: 2, 2: 4}[f3], b)
            done = addr == TOHOST
        elif op == 0x13:
            result = alu(a, imm_i & MASK, f3, f3 == 5 and (f7 >> 5) & 1)
        elif op == 0x33:
            result = alu(a, b, f3, (f7 >> 5) & 1)
        else:
            raise RuntimeError(f"unsupported instruction {i:08x} at {self.pc:08x}")

        if result is not None and rd != 0:
            self.x[rd] = result & MASK
        self.pc = next_pc
        self.steps += 1
        return done

    def run(self, max_steps=1_000_000):
        while self.steps < max_steps:
            if self.step():
                return True
        return False

    def dump(self):
        out = [f"x{r} {self.x[r]:08x}" for r in range(32)]
        out += [f"m {DATA_BASE + 4 * w:08x} {self.load(DATA_BASE + 4 * w, 4):08x}"
                for w in range(DATA_WORDS)]
        return out


def read_hex(path):
    with open(path) as f:
        return [int(t, 16) for t in f.read().split()]


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: iss.py prog.hex expected.txt")
    iss = ISS(read_hex(sys.argv[1]))
    if not iss.run():
        sys.exit("ISS: program did not reach TOHOST")
    with open(sys.argv[2], "w") as f:
        f.write("\n".join(iss.dump() + [f"retired {iss.steps}"]) + "\n")


if __name__ == "__main__":
    main()
