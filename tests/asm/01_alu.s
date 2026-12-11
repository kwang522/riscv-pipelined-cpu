# Every R-type and I-type ALU op, with signed/unsigned edge cases.
    li   s0, 0x18000          # data base
    li   a0, 0x7FFFFFFF
    li   a1, -5
    li   a2, 3
    add  t0, a0, a2           # overflow wraps
    sub  t1, a1, a2
    sll  t2, a1, a2
    slt  t3, a1, a2
    sltu t4, a1, a2
    xor  t5, a0, a1
    srl  s1, a1, a2
    sra  s2, a1, a2
    or   s3, a0, a1
    and  s4, a0, a1
    addi s5, a1, -2048
    slti s6, a1, -4
    sltiu s7, a2, -1          # 3 < 0xFFFFFFFF unsigned
    xori s8, a1, 0x7FF
    ori  s9, a2, -16
    andi s10, a1, 0x0F0
    slli s11, a2, 31
    srli a3, a1, 28
    srai a4, a1, 1
    addi a5, x0, 0x400        # bit 30 of imm clear, ADDI must not become SUB
    addi a6, a5, 0x7FF
    sw   t0, 0(s0)
    sw   t1, 4(s0)
    sw   t2, 8(s0)
    sw   s2, 12(s0)
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
