# Back-to-back dependencies at distance 1, 2 and 3, writes to x0,
# and the same register written twice in a row (newest value must win).
    li   s0, 0x18000
    addi t0, x0, 1
    addi t0, t0, 1            # dist 1
    addi t0, t0, 1
    addi t1, t0, 10           # dist 1
    nop
    addi t2, t0, 20           # dist 2
    nop
    nop
    addi t3, t0, 30           # dist 3
    addi a0, x0, 5
    addi a0, x0, 7            # two writes in a row to a0
    add  a1, a0, a0           # must see 7, not 5
    addi x0, x0, 99           # write to x0 is ignored
    add  a2, x0, a0
    addi a3, x0, 1
    add  a3, a3, a3
    add  a3, a3, a3
    add  a3, a3, a3           # 8
    sub  a4, a3, a1
    add  a5, a4, a3           # both operands forwarded
    sw   a5, 0(s0)
    sw   a1, 4(s0)            # store data forwarded at dist 1
    addi a6, a1, 1
    sw   a6, 8(s0)
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
