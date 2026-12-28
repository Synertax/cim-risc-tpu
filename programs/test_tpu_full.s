// =============================================================================
// Program: test_tpu_full.s
// End-to-end TPU Accelerator Test:
//   1. 2D Strided DMA gathers 16x16 weight tile W1 (stride=32B) from EXT_MEM
//      into Ping-Pong SPAD0, then streams SPAD0 -> CIM weights & X1 -> CIM act.
//   2. Background 2D DMA prefetches Tile 2 weights W2 into SPAD1 while
//      CIM.MAC runs Tile 1 concurrently (verifies DMA+CIM overlap).
//   3. Runs Vector SFU: GELU, SiLU, RES_ADD, 3-pass Softmax, 3-pass LayerNorm
//      over the 16-column vector, then DMAs final LayerNorm output back to EXT_MEM.
// =============================================================================

    // Register map:
    //   s0 = 0x40000000 (DMA MMIO base)
    //   s1 = 0x40000100 (SFU MMIO base)
    //   s3 = 0x10000000 (EXT_MEM base)
    //   s4 = 0x20000000 (SPAD0 base)
    //   s5 = 0x20001000 (SPAD1 base)

    li   s0, 0x40000000
    li   s1, 0x40000100
    li   s3, 0x10000000
    li   s4, 0x20000000
    li   s5, 0x20001000

// -----------------------------------------------------------------------------
// 1. 2D Strided DMA: EXT_MEM W1 (stride=32) -> SPAD0 (stride=16)
// -----------------------------------------------------------------------------
    sw   s3, 0(s0)           // DMA_SRC = 0x1000_0000
    sw   s4, 4(s0)           // DMA_DST = 0x2000_0000 (SPAD0)
    li   t0, 0x00100004      // rows=16, row_words=4
    sw   t0, 8(s0)
    addi t0, x0, 32
    sw   t0, 12(s0)          // src_stride = 32 bytes
    addi t0, x0, 16
    sw   t0, 16(s0)          // dst_stride = 16 bytes
    addi t0, x0, 1
    sw   t0, 20(s0)          // start DMA

wait_dma1:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma1

    // Swap ping-pong active bank (0 -> 1)
    addi t0, x0, 1
    sw   t0, 24(s0)

    // Stream W1 from SPAD0 -> CIM weights (0x3000_0000, stride=16)
    sw   s4, 0(s0)
    li   t1, 0x30000000
    sw   t1, 4(s0)
    li   t0, 0x00100004
    sw   t0, 8(s0)
    addi t0, x0, 16
    sw   t0, 12(s0)
    sw   t0, 16(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
wait_dma2:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma2

    // Stream X1 from EXT_MEM+0x400 -> CIM activations (0x3000_1000)
    li   t0, 0x10000400
    sw   t0, 0(s0)
    li   t1, 0x30001000
    sw   t1, 4(s0)
    li   t0, 0x00010004      // rows=1, row_words=4
    sw   t0, 8(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
wait_dma3:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma3

// -----------------------------------------------------------------------------
// 2. Concurrent CIM.MAC (Tile 1) + Background 2D DMA Prefetch W2 -> SPAD1
// -----------------------------------------------------------------------------
    cim.cfg x0, x0, 0
    li   t0, 0x10000010      // Tile 2 W2 offset in 32x32 matrix
    sw   t0, 0(s0)
    sw   s5, 4(s0)           // Prefetch into SPAD1
    li   t0, 0x00100004
    sw   t0, 8(s0)
    addi t0, x0, 32
    sw   t0, 12(s0)
    addi t0, x0, 16
    sw   t0, 16(s0)

    addi t0, x0, 1
    cim.mac 0                // Start CIM Tile 1 (10 cycles)
    sw   t0, 20(s0)          // Immediately start 2D DMA prefetch of Tile 2!

wait_dma4:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma4
    cim.sync

    // Store Tile 1 outputs to DMEM[0..15] and scaled Q8.8 to SPAD0+0x300
    addi t2, x0, 0
    addi t3, x0, 16
    addi t4, x0, 0           // DMEM byte ptr
    li   t5, 0x20000300      // SPAD0+0x300 for SFU input A
rd_t1_loop:
    cim.rd t0, t2, 0
    sw     t0, 0(t4)
    srai   t1, t0, 5         // Scale into comfortable Q8.8 dynamic range
    sw     t1, 0(t5)
    addi   t4, t4, 4
    addi   t5, t5, 4
    addi   t2, t2, 1
    bne    t2, t3, rd_t1_loop

// -----------------------------------------------------------------------------
// 3. Vector SFU: GELU, SiLU, RES_ADD, Softmax, LayerNorm + DMA Back to EXT_MEM
// -----------------------------------------------------------------------------
    // Copy bias/residual B[0..15] from EXT_MEM+0x440 to SPAD0+0x340 via DMA
    li   t0, 0x10000440
    sw   t0, 0(s0)
    li   t0, 0x20000340
    sw   t0, 4(s0)
    li   t0, 0x00010010      // rows=1, row_words=16
    sw   t0, 8(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
wait_dma_b:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma_b

    // Common SFU setup
    li   t0, 0x20000300      // src_a = SPAD0+0x300
    sw   t0, 0(s1)
    li   t0, 0x20000340      // src_b = SPAD0+0x340
    sw   t0, 4(s1)
    addi t0, x0, 16
    sw   t0, 12(s1)          // len = 16
    li   t0, 0x00010000      // eps=1, zp=0, shift=0
    sw   t0, 16(s1)

    // 4a: GELU -> SPAD1+0x200 (0x2000_1200)
    li   t0, 0x20001200
    sw   t0, 8(s1)
    addi t0, x0, 1           // op=0 (GELU) << 1 | start=1
    sw   t0, 20(s1)
wait_sfu1:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sfu1

    // 4b: SiLU -> SPAD1+0x240 (0x2000_1240)
    li   t0, 0x20001240
    sw   t0, 8(s1)
    addi t0, x0, 3           // op=1 (SiLU) << 1 | start=1
    sw   t0, 20(s1)
wait_sfu2:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sfu2

    // 4c: RES_ADD(GELU + B) -> SPAD1+0x280 (0x2000_1280)
    li   t0, 0x20001200
    sw   t0, 0(s1)
    li   t0, 0x20001280
    sw   t0, 8(s1)
    addi t0, x0, 5           // op=2 (RES_ADD) << 1 | start=1
    sw   t0, 20(s1)
wait_sfu3:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sfu3

    // 4d: Softmax(SPAD0+0x300) -> SPAD1+0x2C0 (0x2000_12C0)
    li   t0, 0x20000300
    sw   t0, 0(s1)
    li   t0, 0x200012C0
    sw   t0, 8(s1)
    addi t0, x0, 7           // op=3 (SOFTMAX) << 1 | start=1
    sw   t0, 20(s1)
wait_sfu4:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sfu4

    // 4e: LayerNorm(SPAD0+0x300, beta=B) -> SPAD1+0x300 (0x2000_1300)
    li   t0, 0x20001300
    sw   t0, 8(s1)
    addi t0, x0, 9           // op=4 (LAYERNORM) << 1 | start=1
    sw   t0, 20(s1)
wait_sfu5:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sfu5

    // Save SFU_STAT0 (mean) & SFU_STAT1 (inv_std) into DMEM[48], DMEM[49]
    lw   t0, 24(s1)
    sw   t0, 192(x0)         // DMEM[48]
    lw   t0, 28(s1)
    sw   t0, 196(x0)         // DMEM[49]

    // DMA LayerNorm results from SPAD1+0x300 -> EXT_MEM+0x1000
    li   t0, 0x20001300
    sw   t0, 0(s0)
    li   t0, 0x10001000
    sw   t0, 4(s0)
    li   t0, 0x00010010      // rows=1, row_words=16
    sw   t0, 8(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
wait_dma_out:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, wait_dma_out

    halt
