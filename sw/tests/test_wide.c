// A layer of 124 x 16 weights on both arrays.
// Reports the cycles of one product: exact array with the weights in all 8 banks, in-memory block, exact array with weights from memory. If the
// in-memory block has a fault (tb_sw +FAULT), the results still have to be right, and the last number shows the fault.
#include "cim.h"
#pragma GCC optimize("Os")

static int errors;
static volatile int first_error;
static void check(int id, uint32_t got, uint32_t want) { if (got != want) { if (!errors) first_error = id; errors++; } }
static void same(int id, const int32_t *got, const int32_t *want) { for (int c = 0; c < 16; c++) check(id + c, got[c], want[c]); }

static int8_t w[128][16] __attribute__((aligned(4))) EXT_BSS;       // the last 4 inputs exist for the exact array only, and are 0
static int8_t x[2][128] __attribute__((aligned(4)));
static int32_t out[16], bias[16], want[2][16];

int main(void)
{
    uint32_t seed = 1;
    for (int i = 0; i < IMC_INPUTS; i++) for (int z = 0; z < 4; z++) {
        seed = seed * 1664525 + 1013904223;
        ((uint32_t *)w[i])[z] = seed ^ seed >> 15;
        x[0][i] = seed >> 9;
        x[1][i] = seed >> 17;
    }
    for (int z = 0; z < 16; z++) ((uint32_t *)w[IMC_INPUTS])[z] = 0;
    for (int c = 0; c < 16; c++) bias[c] = 1000 * c - 7000;

    uint32_t start, time[3];
    for (int b = 0; b < 8; b++) cim_load_weights(b, w + 16 * b);
    for (int k = 0; k < 2; k++) { start = csr_read(mcycle); cim_matvec(want[k], x[k], 128, 0, bias, 5); time[0] = csr_read(mcycle) - start; }
    uint32_t fault = imc_calibrate();
    fault |= imc_load_weights(w, IMC_INPUTS) << 16;
    for (int k = 0; k < 2; k++) {
        start = csr_read(mcycle);
        fault |= imc_matvec(out, x[k], 0, IMC_INPUTS, bias, 5) << 16;
        time[1] = csr_read(mcycle) - start;
        if (!fault) same(100 + 20 * k, out, want[k]);
        start = csr_read(mcycle);
        if (fault || k) cim_matvec_from(out, x[k], w, IMC_INPUTS, bias, 5);
        time[2] = csr_read(mcycle) - start;
        same(200 + 20 * k, out, want[k]);
    }
    for (int i = 0; i < 3; i++) report(time[i]);
    if (fault) report(fault);
    return errors ? first_error : 0;
}
