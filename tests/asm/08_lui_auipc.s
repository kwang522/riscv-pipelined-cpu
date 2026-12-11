# LUI/AUIPC must ignore the bits that sit where rs1 would be.
    li   s0, 0x18000
    li   a0, 0x55555555       # make sure rs1-field registers hold junk
    li   a1, 0x0F0F0F0F
    lui  t0, 0xABCDE
    lui  t1, 0xFFFFF
    auipc t2, 0x1
    auipc t3, 0
    sub  t4, t2, t3           # 0x1000 - 4
    sw   t0, 0(s0)
    sw   t1, 4(s0)
    sw   t4, 8(s0)
    li   t6, 0x1FFF0
    sw   x0, 0(t6)
end: j end
