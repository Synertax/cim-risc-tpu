// C on the chip: traps, interrupts from the timer, the CIM array, the DMA and the vector unit, sleep, and the CIM library.
#include "cim.h"

static int errors;
static volatile int first_error;
static void check(int id, uint32_t got, uint32_t want) { if (got != want) { if (!errors) first_error = id; errors++; } }

static int32_t big[64] EXT_BSS;

static volatile uint32_t trap_cause, trap_count, count_timer, count_dma, count_sfu, count_cim;
static void __attribute__((interrupt, aligned(4))) on_trap(void)
{
    uint32_t cause = csr_read(mcause);
    if (!(cause >> 31)) {                               // ecall, ebreak, unknown instruction: note it and go on behind it
        trap_cause = cause;
        trap_count++;
        csr_write(mepc, csr_read(mepc) + 4);
    } else switch (cause & 31) {
        case 7:  count_timer++; TIMER->cmp = TIMER->cmp + 500; break;
        case 16: count_cim++;   csr_clear(mip, IRQ_CIM); break;
        case 17: count_dma++;   csr_clear(mip, IRQ_DMA); break;
        case 18: count_sfu++;   csr_clear(mip, IRQ_SFU); break;
    }
}

static int8_t w[2][16][16] EXT_BSS;
static int8_t x[32] __attribute__((aligned(4)));

int main(void)
{
    // 1. Traps
    irq_handler(on_trap);
    __asm__ volatile("ecall");                      check(300, trap_cause, 11);
    __asm__ volatile(".option push; .option norvc; ebreak; .option pop"); check(301, trap_cause, 3);
    __asm__ volatile(".word 0xffffffff");           check(302, trap_cause, 2);
    check(303, trap_count, 3);

    // 2. The library against plain C, 32 inputs, with interrupts from the timer and all three blocks
    csr_write(mie, IRQ_TIMER | IRQ_CIM | IRQ_DMA | IRQ_SFU);
    TIMER->cmph = 0;
    TIMER->cmp = TIMER->time + 500;
    irq_on();
    uint32_t seed = 1;
    for (int b = 0; b < 2; b++)
        for (int i = 0; i < 16; i++)
            for (int c = 0; c < 16; c++) w[b][i][c] = (int8_t)((seed = seed * 1103515245 + 12345) >> 16);
    for (int i = 0; i < 32; i++) x[i] = (int8_t)((seed = seed * 1103515245 + 12345) >> 16);
    int32_t bias[16], want[16];
    for (int c = 0; c < 16; c++) bias[c] = 1000 * c - 7000;
    cim_load_weights(3, w[0]);
    cim_load_weights(4, w[1]);
    for (int c = 0; c < 16; c++) {
        int32_t sum = 0;
        for (int i = 0; i < 32; i++) sum += x[i] * w[i / 16][i % 16][c];
        want[c] = sum;
    }
    cim_matvec(big, x, 32, 3, bias, 2);
    for (int c = 0; c < 16; c++) check(400 + c, big[c], (want[c] >> 2) + bias[c]);
    for (int c = 0; c < 16; c++) check(420 + c, cim_result(c), want[c]);
    cim_matvec(big + 16, x, 32, 3, 0, 0);
    for (int c = 0; c < 16; c++) check(440 + c, big[16 + c], want[c]);

    // 3. Every event arrived once. The timer: about once per 500 cycles
    irq_off();
    check(500, count_cim, 4);
    check(501, count_dma, 7);
    check(502, count_sfu, 1);
    if (count_timer < 5) check(503, count_timer, 5);

    // 4. WFI wakes up on a timer with interrupts switched off, and no handler runs
    uint32_t before = count_timer, start = TIMER->time;
    csr_write(mie, IRQ_TIMER);
    TIMER->cmp = start + 1000;
    cpu_sleep();
    check(600, TIMER->time - start >= 1000 && TIMER->time - start < 1030, 1);
    check(601, count_timer, before);

    // 5. The end of a transfer may fall on any instruction of the wait loop, and the handler takes the event away. No timer here
    TIMER->cmph = ~0u;
    csr_clear(mip, IRQ_DMA);
    count_dma = 0;
    csr_write(mie, IRQ_DMA);
    irq_on();
    for (int words = 1; words <= 40; words++) { dma_start(big, w, words); dma_wait(); }
    check(700, count_dma, 40);

    // 6. Waiting must not switch on an interrupt that the program did not ask for
    csr_write(mie, 0);
    for (int words = 1; words <= 12; words++) { dma_start(big, w, words); dma_wait(); }
    check(701, count_dma, 40);
    check(702, csr_read(mie), 0);
    irq_off();
    return errors ? first_error : 0;
}
