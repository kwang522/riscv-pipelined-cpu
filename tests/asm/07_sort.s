# Bubble sort of 16 words: loads, stores and branches all mixed together.
    li   s0, 0x18000
    la   t0, init
    addi t1, x0, 16
copy:
    lw   t2, 0(t0)
    sw   t2, 0(s0)
    addi t0, t0, 4
    addi s0, s0, 4
    addi t1, t1, -1
    bnez t1, copy
    li   s0, 0x18000
    addi s1, x0, 15           # outer passes
outer:
    mv   t0, s0
    mv   t1, s1
inner:
    lw   t2, 0(t0)
    lw   t3, 4(t0)
    ble  t2, t3, noswap
    sw   t3, 0(t0)
    sw   t2, 4(t0)
noswap:
    addi t0, t0, 4
    addi t1, t1, -1
    bnez t1, inner
    addi s1, s1, -1
    bnez s1, outer
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
init:
    .word 9
    .word -3
    .word 100
    .word 7
    .word 0
    .word -50
    .word 64
    .word 1
    .word 1
    .word 0x7FFFFFFF
    .word 0x80000000
    .word 12
    .word -1
    .word 33
    .word 5
    .word 2
