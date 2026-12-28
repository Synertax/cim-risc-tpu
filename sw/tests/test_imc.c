// The in-memory block: calibration, products against plain C, and products back to back.
#include "cim.h"
#pragma GCC optimize("Os")

static int errors;
static volatile int first_error;
static void check(int id, uint32_t got, uint32_t want) { if (got != want) { if (!errors) first_error = id; errors++; } }

static int8_t w[IMC_INPUTS][16] __attribute__((aligned(4))) EXT_BSS;
static int8_t x[2][IMC_INPUTS] __attribute__((aligned(4)));
static int32_t out[16], bias[16], product[2][16];                  // product: the same in plain C
static uint32_t seed = 1;
static int8_t rnd(void) { return (int8_t)((seed = seed * 1103515245 + 12345) >> 16); }

int main(void)
{
    imc_calibrate();

    // 1. Random weights and activations, and the largest values there are
    for (int i = 0; i < IMC_INPUTS; i++) for (int c = 0; c < 16; c++) w[i][c] = c < 14 ? rnd() : c == 14 ? -128 : 127;
    for (int i = 0; i < IMC_INPUTS; i++) { x[0][i] = rnd(); x[1][i] = rnd() & 1 ? -128 : 127; }
    for (int c = 0; c < 16; c++) bias[c] = 1000 * c - 7000;
    for (int i = 0; i < IMC_INPUTS; i++) for (int z = 0; z < 4; z++) {
        int32_t word = ((const int32_t *)w[i])[z];                      // one read of the slow external memory for four weights
        for (int b = 3; b >= 0; b--, word <<= 8) for (int k = 0; k < 2; k++) product[k][4 * z + b] += x[k][i] * (word >> 24);
    }
    imc_load_weights(w, IMC_INPUTS);
    csr_clear(mip, IRQ_CIM);
    for (int k = 0; k < 2; k++) {
        imc_matvec(out, x[k], 0, IMC_INPUTS, bias, 3 * k);
        for (int c = 0; c < 16; c++) check(100 * k + c, out[c], (product[k][c] >> 3 * k) + bias[c]);
    }
    check(300, csr_read(mip) & IRQ_CIM, IRQ_CIM);

    // 2. Two products added up, read by the CPU
    csr_clear(mip, IRQ_CIM);
    for (int k = 0; k < 2; k++) { dma_start(IMC_ACT(0), x[k], IMC_INPUTS / 4); dma_wait(); imc_start(0, k ? IMC_ADD : IMC_MORE); imc_wait(); check(301 + k, csr_read(mip) & IRQ_CIM, k ? IRQ_CIM : 0); }
    for (int c = 0; c < 16; c++) check(320 + c, IMC->result[c], product[0][c] + product[1][c]);
    IMC->clear = 0;

    // 3. Back to back: the DMA loads the next activations while one product runs, and the vector unit takes the results of the one before
    uint32_t start = csr_read(mcycle);
    dma_start(IMC_ACT(0), x[0], IMC_INPUTS / 4);
    for (int k = 0; k < 16; k++) {
        dma_wait();
        imc_wait_slot();
        imc_start(k & 7, 0);
        if (k < 15) dma_start(IMC_ACT(0), x[~k & 1], IMC_INPUTS / 4);
        sfu_wait();
        sfu_start(SFU_ADD, SPAD0 + 16 * k, IMC_RESULT, bias, 16, 0);
    }
    sfu_wait();
    uint32_t cycles = csr_read(mcycle) - start;
    for (int k = 0; k < 16; k++) for (int c = 0; c < 16; c++) check(400 + 16 * k + c, SPAD0[16 * k + c], (product[k & 1][c] >> (k & 7)) + 1000 * c - 7000);

    check(700, IMC->ctrl & (IMC_LOST | IMC_LATE), 0);
    report(cycles / 16);
    return errors ? first_error : 0;
}
