# Every branch type taken and not taken, and a loop summing 1..100.
    li   s0, 0x18000
    li   a0, -1
    li   a1, 1
    addi s1, x0, 0            # bit mask of which branches were taken
    beq  a0, a0, b1
    ori  s1, s1, 0x1          # should be skipped
b1: bne  a0, a0, b2
    ori  s1, s1, 0x2          # should run
b2: blt  a0, a1, b3           # -1 < 1 signed: taken
    ori  s1, s1, 0x4
b3: bge  a0, a1, b4           # not taken
    ori  s1, s1, 0x8
b4: bltu a0, a1, b5           # 0xFFFFFFFF < 1 unsigned: not taken
    ori  s1, s1, 0x10
b5: bgeu a0, a1, b6           # taken
    ori  s1, s1, 0x20
b6: addi t0, x0, 0
    addi t1, x0, 100
    addi t2, x0, 0
loop:
    addi t0, t0, 1
    add  t2, t2, t0
    blt  t0, t1, loop         # backward branch
    sw   t2, 0(s0)            # 5050
    sw   s1, 4(s0)
    # branch right after the instruction that sets its operand
    addi t3, x0, 7
    addi t4, x0, 7
    beq  t3, t4, eq_ok
    addi s2, x0, -1
eq_ok:
    addi s3, x0, 1
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
