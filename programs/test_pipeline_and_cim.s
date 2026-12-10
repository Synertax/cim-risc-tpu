// =============================================================================
// Program: test_pipeline_and_cim.s
// Exercises:
//   1. 5-stage scalar pipeline hazards (EX/MEM & MEM/WB forwarding, LW load-use,
//      taken/untaken branches, JAL/JALR subroutine call, CSRs).
//   2. Loading 16x16 signed int8 weights (W1) and 16 activations (X1) into the
//      16x16 charge-domain CIM SRAM array.
//   3. Non-blocking CIM.MAC overlapped with scalar loop work in parallel.
//   4. CIM.RD readout (exact int32), CIM.ACT ReLU + requantize + pack4.
//   5. 2-tile accumulation (W2*X2 accumulated onto W1*X1 via CIM.MAC 1).
//   6. 10-bit SAR ADC quantization mode (CIM.CFG 0x40 -> CIM.MAC 0).
// =============================================================================

// -----------------------------------------------------------------------------
// Section 1: Scalar pipeline forwarding, load-use, branches, JAL/JALR
// -----------------------------------------------------------------------------
    addi x1, x0, 10
    addi x2, x0, 20
    add  x3, x1, x2          // EX/MEM forward x1, x2 -> x3 = 30
    sub  x4, x3, x1          // EX/MEM forward x3 -> x4 = 20
    xor  x5, x4, x2          // x5 = 0
    bne  x5, x0, fail        // untaken branch
    beq  x5, x0, branch_ok   // taken branch
    j    fail

branch_ok:
    sw   x3, 256(x0)         // scratch DMEM[64] = 30
    lw   x6, 256(x0)         // load-use producer
    addi x7, x6, 12          // immediate dependent -> triggers 1-cycle load-use stall; x7 = 42
    addi x8, x0, 42
    bne  x7, x8, fail

    jal  x1, add_sub_fn      // JAL test -> returns x10 = 100
    addi x11, x0, 100
    bne  x10, x11, fail

    li   x12, 0xCAFEC1A0     // scalar test PASS signature
    sw   x12, 0(x0)          // DMEM[0] = 0xCAFEC1A0
    j    cim_setup

add_sub_fn:
    addi x10, x0, 55
    addi x10, x10, 45
    ret                      // JALR x0, x1, 0

fail:
    li   x12, 0xDEAD0001
    sw   x12, 0(x0)
    halt

// -----------------------------------------------------------------------------
// Section 2: Load 16x16 weights W1[r][c] = int8((13*r + 29*c + 0xA5) & 0xFF)
// -----------------------------------------------------------------------------
cim_setup:
    cim.cfg x0, x0, 0        // exact mode (adc_mode=00), signed activations, shift=0
    addi s0, x0, 0           // r = 0..15
    addi s1, x0, 16          // limit = 16

w1_row_loop:
    // base = 13*r + 0xA5 (pack col3..col0 so col0 sits at [7:0])
    slli t0, s0, 3
    slli t1, s0, 2
    add  t0, t0, t1
    add  t0, t0, s0
    addi t0, t0, 0xA5        // col0 val

    // grp = 0 (cols 3,2,1,0 packed so col0 at [7:0])
    addi t1, t0, 87          // col3
    addi t2, t0, 58          // col2
    addi t3, t0, 29          // col1
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 0

    // grp = 1 (cols 7,6,5,4)
    addi t0, t0, 116         // col4
    addi t1, t0, 87
    addi t2, t0, 58
    addi t3, t0, 29
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 1

    // grp = 2 (cols 11,10,9,8)
    addi t0, t0, 116         // col8
    addi t1, t0, 87
    addi t2, t0, 58
    addi t3, t0, 29
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 2

    // grp = 3 (cols 15,14,13,12)
    addi t0, t0, 116         // col12
    addi t1, t0, 87
    addi t2, t0, 58
    addi t3, t0, 29
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 3

    addi s0, s0, 1
    bne  s0, s1, w1_row_loop

    // Load activation vector X1[r] = int8((17*r + 0xB3) & 0xFF)
    // Helper: s2 holds grp = 0..3, s3 holds base r = 0,4,8,12
    addi s2, x0, 0
    addi s3, x0, 0
    addi s1, x0, 4
lda1_loop:
    slli t0, s3, 4
    add  t0, t0, s3
    addi t0, t0, 0xB3        // 17*r + 0xB3
    addi t1, t0, 51          // +3*17
    addi t2, t0, 34          // +2*17
    addi t3, t0, 17          // +1*17
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.lda s2, t4, 0
    addi s2, s2, 1
    addi s3, s3, 4
    bne  s2, s1, lda1_loop

// -----------------------------------------------------------------------------
// Section 3: Non-blocking CIM.MAC overlapped with scalar work
// -----------------------------------------------------------------------------
    csrr s4, cycle           // cycle before MAC
    sw   s4, 4(x0)           // DMEM[1]
    cim.mac 0                // clear accumulators, start 10-cycle charge-domain MAC

    // Execute independent scalar arithmetic concurrently while cim_busy == 1
    addi t0, x0, 0
    addi t1, x0, 1
    addi t2, x0, 6
overlap_loop:
    add  t0, t0, t1
    addi t1, t1, 1
    bne  t1, t2, overlap_loop
    sw   t0, 12(x0)          // DMEM[3] = 1+2+3+4+5 = 15

    cim.sync                 // wait for CIM MAC completion (only if still busy)
    csrr s5, cycle
    sw   s5, 8(x0)           // DMEM[2] = cycle after sync

// -----------------------------------------------------------------------------
// Section 4: Read exact int32 outputs (DMEM[4..19]) & ReLU+Requant+Pack4 (DMEM[20..23])
// -----------------------------------------------------------------------------
    addi s0, x0, 0
    addi s1, x0, 16
    addi s2, x0, 16          // DMEM byte offset for acc (word 4)
    addi t5, x0, 5           // shift = 5 for requant_i8
rd1_loop:
    cim.rd t0, s0, 0         // raw signed int32 acc[col]
    sw     t0, 0(s2)
    addi   s2, s2, 4
    addi   s0, s0, 1
    bne    s0, s1, rd1_loop

    // Pack ReLU(requant_i8(acc[col], 5)) for cols 0..15 into DMEM[20..23]
    addi s2, x0, 80          // byte offset for DMEM[20]
    addi s0, x0, 0           // group start col = 0,4,8,12
act_grp_loop:
    addi t1, s0, 3
    cim.rd t0, t1, 0
    cim.act.requant_i8 t0, t0, t5
    cim.act.relu       t0, t0
    addi   t4, x0, 0
    cim.act.pack4      t4, t4, t0

    addi t1, s0, 2
    cim.rd t0, t1, 0
    cim.act.requant_i8 t0, t0, t5
    cim.act.relu       t0, t0
    cim.act.pack4      t4, t4, t0

    addi t1, s0, 1
    cim.rd t0, t1, 0
    cim.act.requant_i8 t0, t0, t5
    cim.act.relu       t0, t0
    cim.act.pack4      t4, t4, t0

    cim.rd t0, s0, 0
    cim.act.requant_i8 t0, t0, t5
    cim.act.relu       t0, t0
    cim.act.pack4      t4, t4, t0

    sw     t4, 0(s2)
    addi   s2, s2, 4
    addi   s0, s0, 4
    bne    s0, s1, act_grp_loop

// -----------------------------------------------------------------------------
// Section 5: 2-Tile Accumulation (W2*X2 accumulated onto W1*X1 via CIM.MAC 1)
//            W2[r][c] = int8((7*r + 19*c + 0x33) & 0xFF)
//            X2[r]    = int8((23*r + 0x41) & 0xFF)
// -----------------------------------------------------------------------------
    addi s0, x0, 0
    addi s1, x0, 16
w2_row_loop:
    // 7*r + 0x33
    slli t0, s0, 3
    sub  t0, t0, s0
    addi t0, t0, 0x33

    // grp = 0
    addi t1, t0, 57
    addi t2, t0, 38
    addi t3, t0, 19
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 0

    // grp = 1
    addi t0, t0, 76
    addi t1, t0, 57
    addi t2, t0, 38
    addi t3, t0, 19
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 1

    // grp = 2
    addi t0, t0, 76
    addi t1, t0, 57
    addi t2, t0, 38
    addi t3, t0, 19
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 2

    // grp = 3
    addi t0, t0, 76
    addi t1, t0, 57
    addi t2, t0, 38
    addi t3, t0, 19
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.ldw s0, t4, 3

    addi s0, s0, 1
    bne  s0, s1, w2_row_loop

    // X2[r] = int8((23*r + 0x41) & 0xFF) -> 23*r = 16*r + 8*r - r
    addi s2, x0, 0
    addi s3, x0, 0
    addi s1, x0, 4
lda2_loop:
    slli t0, s3, 4
    slli t1, s3, 3
    add  t0, t0, t1
    sub  t0, t0, s3
    addi t0, t0, 0x41
    addi t1, t0, 69
    addi t2, t0, 46
    addi t3, t0, 23
    addi t4, x0, 0
    cim.act.pack4 t4, t4, t1
    cim.act.pack4 t4, t4, t2
    cim.act.pack4 t4, t4, t3
    cim.act.pack4 t4, t4, t0
    cim.lda s2, t4, 0
    addi s2, s2, 1
    addi s3, s3, 4
    bne  s2, s1, lda2_loop

    cim.mac 1                // accumulate onto existing W1*X1 results!
    cim.sync

    addi s0, x0, 0
    addi s1, x0, 16
    addi s2, x0, 96          // byte offset for DMEM[24]
rd2_loop:
    cim.rd t0, s0, 0
    sw     t0, 0(s2)
    addi   s2, s2, 4
    addi   s0, s0, 1
    bne    s0, s1, rd2_loop

// -----------------------------------------------------------------------------
// Section 6: 10-bit SAR ADC quantization mode (adc_mode=01 -> cfg=0x40) on W2*X2
// -----------------------------------------------------------------------------
    cim.cfg x0, x0, 0x40     // adc_mode = 01 (10-bit SAR quantization)
    cim.mac 0
    cim.sync

    addi s0, x0, 0
    addi s1, x0, 16
    addi s2, x0, 160         // byte offset for DMEM[40]
rd3_loop:
    cim.rd t0, s0, 0
    sw     t0, 0(s2)
    addi   s2, s2, 4
    addi   s0, s0, 1
    bne    s0, s1, rd3_loop

    csrr s6, cim_status
    sw   s6, 224(x0)         // DMEM[56] = 0x2 (cim_done=1, cim_busy=0)
    halt
