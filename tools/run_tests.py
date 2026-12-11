#!/usr/bin/env python3
"""Build the core with Verilator and check it against the reference model.

For each test program: assemble it, run it on tools/iss.py to get the
expected registers and memory, run it on the RTL, and compare.

    python3 tools/run_tests.py                 # directed tests + 200 random
    python3 tools/run_tests.py --random 1000   # more random programs
    python3 tools/run_tests.py --core rtl/pipelined_core.sv
"""
import argparse
import glob
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import gen_random  # noqa: E402
import iss  # noqa: E402
import rvasm  # noqa: E402

BUILD = os.path.join(ROOT, "build")


def build(core, obj_dir):
    os.makedirs(obj_dir, exist_ok=True)
    core_dir = os.path.dirname(os.path.abspath(core))
    cmd = ["verilator", "--binary", "-j", "0", "-Wno-fatal", "-Wno-lint", "-Wno-style",
           "-Wno-UNOPTFLAT", f"-I{core_dir}", f"-I{os.path.join(ROOT, 'rtl')}",
           "--top-module", "top", os.path.join(ROOT, "tb", "tb_top.sv"),
           "-Mdir", obj_dir, "-o", "sim"]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        print(res.stdout[-4000:], res.stderr[-4000:])
        sys.exit("build failed")
    return os.path.join(obj_dir, "sim")


def parse_dump(path):
    regs, mem, info = {}, {}, {}
    with open(path) as f:
        for line in f:
            t = line.split()
            if not t:
                continue
            if t[0].startswith("x"):
                regs[t[0]] = t[1]
            elif t[0] == "m":
                mem[t[1]] = t[2]
            elif t[0] == "TIMEOUT":
                info["timeout"] = True
            else:
                info[t[0]] = int(t[1])
    return regs, mem, info


def run_one(sim, name, source, work):
    hexf = os.path.join(work, name + ".hex")
    words = rvasm.assemble(source)
    with open(hexf, "w") as f:
        f.write("\n".join(f"{w:08x}" for w in words) + "\n")

    ref = iss.ISS(words)
    if not ref.run():
        return False, "reference model did not finish", None
    exp_regs = {f"x{i}": f"{ref.x[i]:08x}" for i in range(32)}
    exp_mem = {}
    for line in ref.dump():
        t = line.split()
        if t[0] == "m":
            exp_mem[t[1]] = t[2]

    dump = os.path.join(work, name + ".dump")
    if os.path.exists(dump):
        os.remove(dump)
    res = subprocess.run([sim, f"+hex={hexf}", f"+dump={dump}", "+max_cycles=200000"],
                         capture_output=True, text=True, cwd=work)
    if not os.path.exists(dump):
        return False, "simulation produced no dump\n" + res.stdout[-2000:], None
    regs, mem, info = parse_dump(dump)
    if info.get("timeout"):
        return False, "timed out (pipeline hung or never reached TOHOST)", None

    errors = []
    for r in exp_regs:
        if r not in ("x30",) and regs.get(r) != exp_regs[r]:
            errors.append(f"{r}: got {regs.get(r)} expected {exp_regs[r]}")
    for a in exp_mem:
        if mem.get(a) != exp_mem[a]:
            errors.append(f"mem[{a}]: got {mem.get(a)} expected {exp_mem[a]}")
    cpi = info.get("tohost_cycle", 0) / ref.steps if ref.steps else 0
    if errors:
        return False, "; ".join(errors[:6]) + (f" (+{len(errors) - 6} more)" if len(errors) > 6 else ""), cpi
    return True, "", cpi


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--core", default=os.path.join(ROOT, "rtl", "pipelined_core.sv"))
    ap.add_argument("--random", type=int, default=200, help="number of random programs")
    ap.add_argument("--length", type=int, default=300, help="instructions per random program")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    tag = os.path.splitext(os.path.basename(args.core))[0]
    sim = build(args.core, os.path.join(BUILD, f"obj_{tag}"))
    work = os.path.join(BUILD, f"work_{tag}")
    os.makedirs(work, exist_ok=True)

    tests = []
    for path in sorted(glob.glob(os.path.join(ROOT, "tests", "asm", "*.s"))):
        with open(path) as f:
            tests.append((os.path.splitext(os.path.basename(path))[0], f.read()))
    for i in range(args.random):
        seed = args.seed + i
        tests.append((f"random_{seed}", gen_random.Gen(seed).program(args.length)))

    passed, failed, cpis = 0, [], []
    for name, src in tests:
        ok, msg, cpi = run_one(sim, name, src, work)
        if ok:
            passed += 1
            cpis.append((name, cpi))
            if not args.quiet and not name.startswith("random_"):
                print(f"PASS  {name:16s} CPI {cpi:.2f}")
        else:
            failed.append(name)
            print(f"FAIL  {name:16s} {msg}")

    print(f"\n{passed}/{len(tests)} passed")
    rand = [c for n, c in cpis if n.startswith("random_")]
    if rand:
        print(f"random programs: average CPI {sum(rand) / len(rand):.2f}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
