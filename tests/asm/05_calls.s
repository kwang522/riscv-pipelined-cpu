# jal/jalr, a recursive function (fib) with a stack, and auipc.
    li   sp, 0x1FF00
    li   s0, 0x18000
    addi a0, x0, 12
    call fib
    sw   a0, 0(s0)            # fib(12) = 144
    auipc t0, 0
    sw   t0, 4(s0)
    la   t1, func_table
    lw   t2, 4(t1)
    jalr ra, 0(t2)            # indirect call
    sw   a1, 8(s0)
    j    done
fib:
    addi t0, x0, 2
    blt  a0, t0, fib_base
    addi sp, sp, -12
    sw   ra, 0(sp)
    sw   a0, 4(sp)
    addi a0, a0, -1
    call fib
    sw   a0, 8(sp)
    lw   a0, 4(sp)
    addi a0, a0, -2
    call fib
    lw   t1, 8(sp)
    add  a0, a0, t1
    lw   ra, 0(sp)
    addi sp, sp, 12
fib_base:
    ret
f0: addi a1, x0, 10
    ret
f1: addi a1, x0, 20
    ret
func_table:
    .word f0
    .word f1
done:
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
