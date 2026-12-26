// =============================================================================
// Program: test_result_rules.s
// Two rules of the control registers and the result window:
//   1. The window keeps the shift the product started with, even if cim.cfg changes it while the DMA reads.
//   2. sb and sh do not change a control register.
// tb_result_rules.sv checks DMEM 0x100..0x128.
// =============================================================================
    li   s0, 0x40000000      // DMA
    li   s1, 0x40000100      // SFU

    li   t0, 0x281E140A      // weights 10, 20, 30, 40 in row 0
    cim.ldw x0, t0, 0
    addi t0, x0, 100         // activation 100 in row 0
    cim.lda x0, t0, 0

    li   t0, 0x30002000      // DMA: 4 results -> DMEM 0x100
    sw   t0, 0(s0)
    addi t0, x0, 0x100
    sw   t0, 4(s0)
    li   t0, 0x00010004
    sw   t0, 8(s0)
    addi t1, x0, 1
    cim.cfg x0, x0, 3        // results >>> 3
    cim.mac 0, 0
    sw   t1, 20(s0)
    cim.cfg x0, x0, 0        // the next product would use no shift
wait_dma:
    lw   t0, 20(s0)
    andi t0, t0, 1
    bne  t0, x0, wait_dma

    addi t0, x0, 16
    sw   t0, 12(s1)          // length 16
    addi t0, x0, 3
    sb   t0, 12(s1)
    sh   t0, 12(s1)
    lw   t0, 12(s1)
    sw   t0, 0x120(x0)       // still 16
    addi t0, x0, 5
    sw   t0, 12(s1)
    lw   t0, 12(s1)
    sw   t0, 0x124(x0)       // now 5
    halt
