// =============================================================================
// Program: nn_infer.s
// Runs a trained 2-layer MLP (16 -> 16 GELU -> 16) over 16 test samples with
// PRELOADED weight-stationary execution on the 16x16 CIM SRAM array across
// 4 hardware precision modes:
//   Mode 0: Exact INT8 CIM                    -> logits @ 0x1000_1800, cycles @ DMEM[0..1]
//   Mode 1: 6-bit SAR 1b-SRAM Cal             -> logits @ 0x1000_2000, cycles @ DMEM[2..3]
//   Mode 2: 10-bit SAR Lumped Cal             -> logits @ 0x1000_2400, cycles @ DMEM[4..5]
//   Mode 3: 5-bit WFS pMOS SAR + Zero-Skip    -> logits @ 0x1000_2800, cycles @ DMEM[6..7]
//           + 8-Bank Resident W1(B0)/W2(B1)
//
// The CPU never touches a single result. The vector unit reads them from the result window (0x3000_2000) and adds the
// bias. GELU writes the hidden activations as int8 through the packed view of SPAD1 (0x21ss_1000). Products, transfers
// and vector operations overlap; the CPU only starts them.
// =============================================================================

    li   s0, 0x40000000      // DMA MMIO
    li   s1, 0x40000100      // SFU MMIO
    li   s2, 0x40000200      // SAR MMIO

    // Mode 0: Exact CIM (SAR disabled, zero-skip off, single bank 0)
    addi a0, x0, 0
    li   a1, 0x10001800
    addi a2, x0, 0
    addi a4, x0, 0           // cim_cfg = 0
    addi a5, x0, 0           // multi_bank = 0
    jal  ra, run_mlp_mode

    // Also run SFU_SOFTMAX on Mode 0 Sample 0 first 8 class logits (0x1000_1800 -> 0x1000_1C00)
    li   t0, 0x10001800
    sw   t0, 0(s1)
    li   t0, 0x10001C00
    sw   t0, 8(s1)
    addi t0, x0, 8
    sw   t0, 12(s1)          // len = 8 classes
    addi t0, x0, 7           // op=3 (SOFTMAX) << 1 | start=1
    sw   t0, 20(s1)
wait_sm0:
    lw   t1, 20(s1)
    andi t1, t1, 1
    bne  t1, x0, wait_sm0

    // Mode 1: Beginner 6-bit SAR + Uniform 1-bit SRAM+1C (calibrated)
    // Program OFF = +2/-2, GAIN = 244, 268, 248, 264
    addi a3, x0, 2
    jal  ra, prog_sar_cal
    li   a0, 0x0000062F      // adc_bits=6, conv=2, bitsliced_1b=1, mism=1, cal=1, en=1
    li   a1, 0x10002000
    addi a2, x0, 8
    addi a4, x0, 0
    addi a5, x0, 0
    jal  ra, run_mlp_mode

    // Mode 2: 10-bit Lumped SAR (calibrated)
    // Program OFF = +6/-6, GAIN = 244, 268, 248, 264
    addi a3, x0, 6
    jal  ra, prog_sar_cal
    addi a0, x0, 0x0047      // adc_bits=10, conv=4, bitsliced_1b=0, mism=1, cal=1, en=1
    li   a1, 0x10002400
    addi a2, x0, 16
    addi a4, x0, 0
    addi a5, x0, 0
    jal  ra, run_mlp_mode

    // Mode 3: 5-bit WFS pMOS-only SAR + Bit-Plane Zero-Skip + 8-Bank Resident W1(B0)/W2(B1)
    // SAR_CTRL = 0x1519 (wfs=1, adc_bits=5, conv=1 [100 MS/s], bitsliced_1b=1, en=1)
    li   a0, 0x00001519
    li   a1, 0x10002800
    addi a2, x0, 24          // DMEM[6..7]
    addi a4, x0, 0x100       // cim_cfg[8] = 1 (bit-plane zero-skip enabled)
    addi a5, x0, 1           // multi_bank = 1 (preload W1->Bank 0 & W2->Bank 1; zero L2 reload!)
    jal  ra, run_mlp_mode

    sw   x0, 0(s2)
    halt

// -----------------------------------------------------------------------------
// prog_sar_cal(a3 = abs_offset_trim): programs 16 col offset & gain trims
// -----------------------------------------------------------------------------
prog_sar_cal:
    addi t2, x0, 0
    addi t3, x0, 16
    sub  t6, x0, a3          // -abs_offset_trim
pcal_loop:
    slli t4, t2, 2
    add  t5, s2, t4
    andi t0, t2, 1
    beq  t0, x0, pcal_pos
    sw   t6, 0x40(t5)
    j    pcal_gain
pcal_pos:
    sw   a3, 0x40(t5)
pcal_gain:
    andi t0, t2, 3
    addi t1, x0, 244
    beq  t0, x0, pcal_gd
    addi t4, x0, 1
    addi t1, x0, 268
    beq  t0, t4, pcal_gd
    addi t4, x0, 2
    addi t1, x0, 248
    beq  t0, t4, pcal_gd
    addi t1, x0, 264
pcal_gd:
    sw   t1, 0x80(t5)
    addi t2, t2, 1
    bne  t2, t3, pcal_loop
    ret

// -----------------------------------------------------------------------------
// run_mlp_mode(a0 = SAR_CTRL, a1 = EXT_OUT_BASE, a2 = DMEM_CYC_OFF,
//              a4 = CIM_CFG, a5 = MULTI_BANK_EN)
// -----------------------------------------------------------------------------
run_mlp_mode:
    sw   a0, 0(s2)           // set SAR_CTRL
    cim.cfg x0, a4, 0        // configure exact/zero-skip mode

    // Preload W1 (0x1000_0000 -> CIM weights Bank 0 @ 0x3000_0000, 16 rows x 4 words)
    li   t0, 0x10000000
    sw   t0, 0(s0)
    li   t0, 0x30000000
    sw   t0, 4(s0)
    li   t0, 0x00100004
    sw   t0, 8(s0)
    addi t0, x0, 16
    sw   t0, 12(s0)
    sw   t0, 16(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
w_dma_w1:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, w_dma_w1

    // If multi_bank==1, also preload W2 into Bank 1 (0x3000_0100) up front (zero reload between layers!)
    beq  a5, x0, skip_preload_w2_b1
    li   t0, 0x10000140
    sw   t0, 0(s0)
    li   t0, 0x30000100      // CIM Sub-Bank 1!
    sw   t0, 4(s0)
    li   t0, 0x00100004
    sw   t0, 8(s0)
    addi t0, x0, 16
    sw   t0, 12(s0)
    sw   t0, 16(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
w_dma_w2_b1:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, w_dma_w2_b1
skip_preload_w2_b1:

    // Copy b1 (0x1000_0100 -> SPAD0+0x040, 16 words)
    li   t0, 0x10000100
    sw   t0, 0(s0)
    li   t0, 0x20000040
    sw   t0, 4(s0)
    li   t0, 0x00010010
    sw   t0, 8(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
w_dma_b1:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, w_dma_b1

    // Settings that stay the same for both layers
    li   s8, 0x30002000      // result window: acc[c] >>> shift in cim_cfg
    li   s9, 0x20000080      // hidden values before GELU (SPAD0)
    li   t0, 0x20000040
    sw   t0, 4(s1)           // vector unit: B = bias
    addi t0, x0, 16
    sw   t0, 12(s1)          //              16 values
    li   t0, 0x00010000
    sw   t0, 16(s1)
    addi t1, x0, 1           // start (GELU, or a DMA transfer)
    addi t2, x0, 5           // start RES_ADD

    // === TIMED LAYER 1 (WEIGHTS PRELOADED) ===
    csrr s6, cycle
    cim.cfg x0, a4, 5        // results >>> 5
    li   t0, 0x30001000
    sw   t0, 4(s0)           // DMA: 4 words into the activation buffer
    li   t0, 0x00010004
    sw   t0, 8(s0)
    addi s3, x0, 16          // samples to go
    li   s5, 0x10000400      // X_test[s] ptr
    li   s7, 0x21041000      // H_packed[s] in SPAD1: packed view, >>> 4 (hidden scale 1/16, no clipping)

    sw   s5, 0(s0)
    sw   t1, 20(s0)
w_dma_x0:
    lw   t0, 20(s0)
    andi t0, t0, 1
    bne  t0, x0, w_dma_x0
    cim.mac 0, 0

l1_sample_loop:
    addi s3, s3, -1
    sw   s8, 0(s1)           // result + b1 -> hidden values; waits for the product by itself
    sw   s9, 8(s1)
    sw   t2, 20(s1)
    beq  s3, x0, w_sfu_add1
    addi s5, s5, 16
    sw   s5, 0(s0)           // next activations; the DMA waits for the product as well
    sw   t1, 20(s0)
w_sfu_add1:
    lw   t0, 20(s1)
    andi t0, t0, 1
    bne  t0, x0, w_sfu_add1
    beq  s3, x0, l1_gelu
w_dma_x1:
    lw   t0, 20(s0)
    andi t0, t0, 1
    bne  t0, x0, w_dma_x1
    cim.mac 0, 0             // the next product runs while GELU works on this one

l1_gelu:
    sw   s9, 0(s1)
    sw   s7, 8(s1)
    sw   t1, 20(s1)
    addi s7, s7, 64
w_sfu_gelu:
    lw   t0, 20(s1)
    andi t0, t0, 1
    bne  t0, x0, w_sfu_gelu
    bne  s3, x0, l1_sample_loop

    csrr t0, cycle
    sub  t0, t0, s6
    sw   t0, 0(a2)           // save L1 preloaded cycles (16 samples)

    // Preload W2 into Bank 0 ONLY when multi_bank==0 (when multi_bank==1, W2 is already resident in Bank 1!)
    bne  a5, x0, skip_dma_w2
    li   t0, 0x10000140
    sw   t0, 0(s0)
    li   t0, 0x30000000
    sw   t0, 4(s0)
    li   t0, 0x00100004
    sw   t0, 8(s0)
    addi t0, x0, 16
    sw   t0, 12(s0)
    sw   t0, 16(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
w_dma_w2:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, w_dma_w2
skip_dma_w2:

    // Copy b2 (0x1000_0240 -> SPAD0+0x040)
    li   t0, 0x10000240
    sw   t0, 0(s0)
    li   t0, 0x20000040
    sw   t0, 4(s0)
    li   t0, 0x00010010
    sw   t0, 8(s0)
    addi t0, x0, 1
    sw   t0, 20(s0)
w_dma_b2:
    lw   t1, 20(s0)
    andi t1, t1, 1
    bne  t1, x0, w_dma_b2

    // === TIMED LAYER 2 (WEIGHTS PRELOADED) ===
    csrr s6, cycle
    cim.cfg x0, a4, 3        // results >>> 3
    li   t0, 0x30001000
    sw   t0, 4(s0)           // DMA: 4 words into the activation buffer
    li   t0, 0x00010004
    sw   t0, 8(s0)
    addi t1, x0, 1
    addi s3, x0, 16          // samples to go
    li   s7, 0x20001000      // H_packed[s]
    mv   s10, a1             // logits (EXT_MEM)
    sw   s8, 0(s1)           // vector unit: A = result window

    sw   s7, 0(s0)
    sw   t1, 20(s0)
w_dma_h0:
    lw   t0, 20(s0)
    andi t0, t0, 1
    bne  t0, x0, w_dma_h0
    j    l2_mac

l2_sample_loop:
    sw   s10, 8(s1)          // result + b2 -> logits; waits for the product by itself
    sw   t2, 20(s1)
    addi s10, s10, 64
    beq  s3, x0, w_sfu_add2
    addi s7, s7, 16
    sw   s7, 0(s0)
    sw   t1, 20(s0)
w_sfu_add2:
    lw   t0, 20(s1)
    andi t0, t0, 1
    bne  t0, x0, w_sfu_add2
    beq  s3, x0, l2_done
w_dma_h:
    lw   t0, 20(s0)
    andi t0, t0, 1
    bne  t0, x0, w_dma_h
l2_mac:
    addi s3, s3, -1
    bne  a5, x0, l2_mac_b1
    cim.mac 0, 0
    j    l2_sample_loop
l2_mac_b1:
    cim.mac 0, 1
    j    l2_sample_loop
l2_done:

    csrr t0, cycle
    sub  t0, t0, s6
    sw   t0, 4(a2)           // save L2 preloaded cycles (16 samples)
    ret
