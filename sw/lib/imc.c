// The in-memory block (rtl/cim_bit_ctrl.sv).
#include "cim.h"
#pragma GCC optimize("Os")            // the program memory is small

static const uint32_t ones[4] = { ~0u, ~0u, ~0u, ~0u };

// Known counts: all weights -1, and 0, 8 .. 56 activations of -1 set the same number of ones in every column and every step. Four rows are always on.
// The codes of all four trim settings, about a quarter count apart, are added up. A trim lowers the code. In quarters of a count this sum s, rounded up, is
// the offset minus 1. So the whole counts to subtract n and the best trim t follow from s + 1 = 4 n + t.
// The ADC counts from 0 to 69 and a column holds 4 to 66 ones, so n has to be -4..3. A column that always gives the same code can have the right sum:
// a conversion without activations, 4 ones in every step, finds it.
uint32_t imc_calibrate(void)
{
    enum { STEPS = 8, CONVERSIONS = 8 * STEPS, KNOWN = 4 * 8 * (4 * STEPS + 8 * (STEPS - 1) * STEPS / 2) };
    uint32_t trim[2][4], offset[16], bad = 0;
    for (int z = 0; z < 4; z++) trim[0][z] = trim[1][z] = 0;
    for (int c = 0; c < 16; c++) offset[c] = 0;
    dma_wait();
    imc_wait();
    IMC->clear = 0;
    for (int z = 0; z < 4; z++) IMC->flip[z] = 0;
    dma_start_2d(IMC_WEIGHTS(0), ones, 128, 4, 16, 0);
    dma_wait();
    for (int bit = 0; bit < 8; bit++) {
        for (int t = 0; t < 4; t++) {
            imc_wait();                                             // registers take no writes while the block is busy
            for (int z = 0; z < 4; z++) { IMC->trim[0][z] = -(t & 1); IMC->trim[1][z] = -(t >> 1); }
            for (int k = 0; k < STEPS; k++) {
                if (k) { dma_start_2d(IMC_ACT(0), ones, 2 * k, 1, 4, 0); dma_wait(); }
                imc_wait_slot();
                imc_start(0, IMC_CAL(bit) | IMC_MORE | (t + k ? IMC_ADD : 0));
            }
        }
        imc_wait();
        int32_t level[16];
        for (int c = 0; c < 16; c++) {
            int s = ((IMC->result[c] - KNOWN + CONVERSIONS * 1025 - 1) >> 6) - 1024;       // divided by CONVERSIONS and rounded up
            int t = (s + 1) & 3, n = (s + 1) >> 2, column = 8 * c + bit;
            trim[0][column / 32] |= (uint32_t)(t & 1) << (column % 32);
            trim[1][column / 32] |= (uint32_t)(t >> 1) << (column % 32);
            offset[c] |= (uint32_t)(n & 15) << (4 * bit);
            level[c] = 8 * (4 + n);
            if (n < -4 || n > 3) bad |= 1u << c;
        }
        imc_start(0, IMC_CAL(bit) | IMC_MORE);                         // with IMC_MORE no result waits for a reader
        imc_wait();
        for (int c = 0; c < 16; c++) if ((uint32_t)(IMC->result[c] - level[c] + 16) > 32) bad |= 1u << c;      // more than 2 counts off
    }
    for (int z = 0; z < 4; z++) { IMC->trim[0][z] = trim[0][z]; IMC->trim[1][z] = trim[1][z]; }
    for (int c = 0; c < 16; c++) IMC->offset[c] = offset[c];
    return imc_errors() ? 0xFFFF : bad;
}

unsigned imc_load_weights(const int8_t (*w)[16], unsigned inputs)
{
    const uint32_t *word = (const uint32_t *)w;
    dma_wait();
    imc_wait();
    IMC->clear = 0;                                                 // forget results, activations and half a row that nobody needs any more
    for (int z = 0; z < 4; z++) {                                   // columns with more than 62 ones are stored inverted
        uint32_t n[7];                                              // 32 counters: n[k] holds bit k of each
        for (int k = 0; k < 7; k++) n[k] = 0;
        for (unsigned i = 0; i < inputs; i++) {
            uint32_t carry = word[4 * i + z];
            for (int k = 0; carry; k++) { uint32_t both = n[k] & carry; n[k] ^= carry; carry = both; }
        }
        IMC->flip[z] = n[6] | (n[5] & n[4] & n[3] & n[2] & n[1] & n[0]);
    }
    dma_start_2d(IMC_WEIGHTS(0), w, inputs, 4, 16, 16);
    dma_wait();
    dma_start_2d(IMC_WEIGHTS(IMC_INPUTS), w, 4, 4, 16, 0);          // the rows that are always on store ones, whatever is written
    dma_wait();
    return imc_errors();
}

unsigned imc_matvec(void *out, const int8_t *x, unsigned first, unsigned inputs, const int32_t *bias, unsigned shift)
{
    dma_wait();
    sfu_wait();
    imc_wait();
    IMC->clear = 0;
    dma_start(IMC_ACT(first), x, inputs / 4);
    imc_start(shift, 0);                                            // waits for the end of the transfer
    if (bias) { sfu_start(SFU_ADD, out, IMC_RESULT, bias, 16, 0); sfu_wait(); }
    else      { dma_wait(); dma_start(out, IMC_RESULT, 16); dma_wait(); }
    return imc_errors();
}
