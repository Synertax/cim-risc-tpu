// What the in-memory block does when software or the bus comes at a bad moment. The exact array gives the right results.
#include "cim.h"
#pragma GCC optimize("Os")

static int errors;
static volatile int first_error;
static void check(int id, uint32_t got, uint32_t want) { if (got != want) { if (!errors) first_error = id; errors++; } }
static void same(int id, const int32_t *got, const int32_t *want) { for (int c = 0; c < 16; c++) check(id + c, got[c], want[c]); }

static int8_t w[IMC_INPUTS][16] __attribute__((aligned(4))) EXT_BSS;
static int8_t x[2][IMC_INPUTS] __attribute__((aligned(4)));
static int32_t out[16], bias[16], want[2][16], first[16];

int main(void)
{
    uint32_t seed = 1;
    for (int i = 0; i < IMC_INPUTS; i++) for (int z = 0; z < 4; z++) {
        seed = seed * 1664525 + 1013904223;
        ((uint32_t *)w[i])[z] = seed ^ seed >> 15;
        x[0][i] = seed >> 9;
        x[1][i] = seed >> 17;
    }
    for (int c = 0; c < 16; c++) bias[c] = 1000 * c - 7000;

    for (int k = 0; k < 2; k++) cim_matvec_from(want[k], x[k], w, IMC_INPUTS, bias, 5);
    check(1, imc_calibrate(), 0);
    check(2, imc_load_weights(w, IMC_INPUTS), 0);

    // 1. A start right after the DMA began to load weights. The old ones are gone: zeros
    static const uint32_t zero[4];
    dma_start(IMC_ACT(0), x[1], IMC_INPUTS / 4);
    dma_wait();
    dma_start_2d(IMC_WEIGHTS(0), zero, IMC_INPUTS, 4, 16, 0);
    dma_wait();
    dma_start_2d(IMC_WEIGHTS(0), w, IMC_INPUTS, 4, 16, 16);
    imc_start(5, 0);
    sfu_start(SFU_ADD, out, IMC_RESULT, bias, 16, 0);
    sfu_wait();
    dma_wait();
    same(100, out, want[1]);
    check(120, imc_errors(), 0);

    // 2. The vector unit reads a result while the next product runs. A read of the CPU from the memory with the bias and the output, 0 to 23 cycles
    // later, makes it repeat one of its reads
    for (int d = 0; d < 24; d++) {
        for (int k = 0; k < 2; k++) { dma_start(IMC_ACT(0), x[k], IMC_INPUTS / 4); dma_wait(); imc_start(5, 0); }
        sfu_start(SFU_ADD, first, IMC_RESULT, bias, 16, 0);
        __asm__ volatile("auipc t0, 0; sub t0, t0, %0; jr 104(t0); .rept 23; nop; .endr; lw t0, 0(%1)" :: "r"(4 * d), "r"(bias) : "t0", "memory");
        sfu_wait();
        sfu_start(SFU_ADD, out, IMC_RESULT, bias, 16, 0);
        sfu_wait();
        same(200, first, want[0]);
        same(220, out, want[1]);
    }
    check(520, imc_errors(), 0);

    // 3. Nobody reads the first result: the block says so, and the next product is right again
    for (int k = 0; k < 2; k++) { imc_wait_slot(); imc_start(0, 0); }
    imc_wait();
    check(600, imc_errors(), IMC_LOST);
    check(601, imc_matvec(out, x[0], 0, IMC_INPUTS, bias, 5), 0);
    same(620, out, want[0]);
    return errors ? first_error : 0;
}
