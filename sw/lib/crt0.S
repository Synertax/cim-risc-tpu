# Start-up code: stack, variables, main(). The value main() returns goes to address 0, a marker to address 4, then halt.
    .section .init, "ax"
    .globl _start
_start:
    la   sp, _stack
    la   a0, _data
    la   a1, _edata
    la   a2, _data_from
1:  bgeu a0, a1, 2f
    lw   t0, 0(a2)
    sw   t0, 0(a0)
    addi a0, a0, 4
    addi a2, a2, 4
    j    1b
2:  la   a0, _bss
    la   a1, _ebss
3:  bgeu a0, a1, 4f
    sw   zero, 0(a0)
    addi a0, a0, 4
    j    3b
4:  call main
    .globl _exit
_exit:
    csrci mstatus, 8
    sw   a0, 0(zero)
    li   t0, 0x600D0001
    sw   t0, 4(zero)
    csrw mtvec, zero            # without a trap handler, ecall halts the CPU
    ecall
5:  j    5b
