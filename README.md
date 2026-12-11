# RV32I 5-Stage Pipelined CPU (SystemVerilog)

A 5-stage pipelined RISC-V (RV32I) core built in a computer architecture course, plus the earlier lab checkpoints that led up to it, and a test setup that checks the core against a reference instruction-set simulator.

```
 fetch ──► decode / regfile ──► execute ──► memory ──► writeback
   ▲              ▲  stall         │ ▲         │            │
   │              └── flush ───────┤ └ forward ┴────────────┘
   └────────── redirect (branch / jump) ─┘
```

## Core (`rtl/lab6.sv`)

- **Full RV32I base integer set:** ALU, LUI and AUIPC, every branch, JAL and JALR, and byte, halfword and word loads and stores, signed and unsigned.
- **Forwarding** into execute from EX/MEM (distance 1) and from writeback (distance 2). The register file forwards a same-cycle write into decode (distance 3).
- **Load-use hazard:** a one-cycle stall plus a bubble.
- **Control hazards:** fetch predicts PC+4. Branches and jumps resolve in execute, and a mispredict flushes the wrong-path instructions and redirects fetch (2-cycle penalty). Execute also keeps the architectural PC and drops any instruction that isn't on the correct path.

## Verification

`tools/run_tests.py` builds the core with Verilator. Each test program is assembled, run on a Python reference simulator (`tools/iss.py`), and run on the RTL. The test then compares all 32 registers and the data memory region.

- **8 directed tests:** ALU edge cases, forwarding chains, load-use cases (including into branches, JALR and store data), every branch type, recursive calls (fib), byte and halfword access at every offset, bubble sort, and LUI/AUIPC.
- **Random programs:** a small register pool so most instructions depend on recent ones. They mix ALU ops, loads and stores of every size, forward branches, JAL, JALR and counted loops.

| Run | Result |
|---|---|
| Directed + 200 random (`make test`) | 208 / 208 pass |
| 3,000 random × 1,000 instructions (`make soak`) | 3,008 / 3,008 pass |
| Average CPI, random programs | ≈ 1.19 |

To check that the tests can catch real bugs, known hazard bugs were put back into the core one at a time:
- Reversed forwarding priority
- No load-use stall
- No register-file write-first forwarding
- No operand refresh during a stall
- ADDI treated as SUB when immediate bit 30 is set

Every one fails the suite.

```
make test     # needs verilator and python3
make soak
```

## Repository layout

```
rtl/lab6.sv          the pipelined core
rtl/riscv.sv         RV32I decode / execute / memory helper package
rtl/base.sv, memory_io.sv, memory.sv
tb/top.sv            testbench
tools/rvasm.py       small RV32I assembler
tools/iss.py         reference instruction-set simulator
tools/gen_random.py  random program generator
tools/run_tests.py   build + compare runner
tests/asm/           directed test programs
labs/                earlier lab checkpoints
```

## Notes

- **Support files are my own.** The course provided `riscv.sv`, `base.sv`, `memory_io.sv`, `memory.sv` and a test harness, which aren't included here. The versions in `rtl/` were written from the RISC-V spec to match the interfaces the core uses.
- **Lab history.** `labs/` holds the earlier checkpoints as they were submitted. They depend on the course files, so this repo doesn't build them.
  - lab 1: instruction disassembler
  - labs 2–4: multicycle cores: ALU ops (lab 2), then loads/stores and LUI/AUIPC (lab 3), then branches and jumps (lab 4)
  - lab 5: first pipeline attempt
- **Commit history.** The first commit has the original lab 6. The fix commit lists every bug that was found and corrected.
