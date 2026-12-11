# Load followed immediately by a use (needs a stall), loads into
# branch/jalr/store operands, and loads at distance 2 and 3.
    li   s0, 0x18000
    addi t0, x0, 42
    sw   t0, 0(s0)
    addi t0, x0, -3
    sw   t0, 4(s0)
    la   t0, target
    sw   t0, 8(s0)
    lw   a0, 0(s0)
    addi a1, a0, 1            # load-use, rs1
    lw   a2, 4(s0)
    add  a3, a1, a2           # load-use, rs2
    lw   a4, 0(s0)
    sw   a4, 12(s0)           # load -> store data
    lw   a5, 0(s0)
    nop
    addi a6, a5, 2            # dist 2
    lw   a7, 4(s0)
    nop
    nop
    addi s1, a7, 3            # dist 3
    lw   s2, 0(s0)
    bne  s2, a0, fail         # load -> branch
    lw   s3, 8(s0)
    jalr ra, 0(s3)            # load -> jalr
    addi s4, x0, 111          # skipped by jalr? no: target returns here
    j    after
target:
    addi s5, x0, 55
    jalr x0, 0(ra)
after:
    lw   t1, 0(s0)
    lw   t2, 4(s0)            # two loads back to back
    add  t3, t1, t2
    sw   t3, 16(s0)
    j    done
fail:
    addi s6, x0, -1
done:
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
