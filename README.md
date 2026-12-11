# RV32I 5-Stage Pipelined CPU (SystemVerilog)

A 5-stage pipelined RISC-V (RV32I) core built in a computer architecture course, plus the earlier lab checkpoints that led up to it, and a test setup that checks the core against a reference instruction-set simulator.

```
 fetch ──► decode / regfile ──► execute ──► memory ──► writeback
   ▲              ▲  stall         │ ▲         │            │
   │              └── flush ───────┤ └ forward ┴────────────┘
   └────────── redirect (branch / jump) ─┘
```

## Core (`rtl/pipelined_core.sv`)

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
rtl/pipelined_core.sv  the pipelined core (final lab)
rtl/riscv_pkg.sv       RV32I decode / execute / memory helper package
rtl/base.sv            shared types and macros
rtl/memory_io.sv       memory request/response structs
rtl/sim_memory.sv      two-port simulation memory
tb/tb_top.sv           testbench
tools/rvasm.py         small RV32I assembler
tools/iss.py           reference instruction-set simulator
tools/gen_random.py    random program generator
tools/run_tests.py     build + compare runner
tests/asm/             directed test programs
labs/                  earlier lab checkpoints (see below)
```

## Notes

- **Support files are my own.** The course provided `riscv.sv`, `base.sv`, `memory_io.sv`, `memory.sv` and a test harness, which aren't included here. The replacements in `rtl/` (`riscv_pkg.sv`, `base.sv`, `memory_io.sv`, `sim_memory.sv`) were written from the RISC-V spec to match the interfaces the core uses.
- **Lab history.** `labs/` holds the earlier checkpoints as they were submitted. They depend on the course files, so this repo doesn't build them.
  - `01_disassembler.sv`: instruction decoder / disassembler
  - `02_multicycle_alu.sv`: multicycle core with R- and I-type ALU ops
  - `03_multicycle_load_store.sv`: adds loads, stores, LUI and AUIPC
  - `04_multicycle_branch_jump.sv`: adds branches, JAL and JALR
  - `05_pipeline_first_attempt.sv`: first 5-stage pipeline
  - the final lab is `rtl/pipelined_core.sv`
- **Commit history.** The first commit has the original final lab (then named `lab6.sv`). The fix commit lists every bug that was found and corrected.
