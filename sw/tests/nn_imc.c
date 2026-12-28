// The demo network on the in-memory block. Both layers are in the array at the same time: layer 1 on inputs 0..15, layer 2 on inputs 16..31.
#include "cim.h"

extern const int8_t nn_w1[16][16], nn_w2[16][16], nn_x[16][16];
extern const int32_t nn_b1[16], nn_b2[16], nn_expected[16][16];

static int8_t w[32][16] __attribute__((aligned(4)));
static int32_t logits[16];

int main(void)
{
    int errors = 0;
    imc_calibrate();
    for (int i = 0; i < 16; i++) for (int c = 0; c < 16; c++) { w[i][c] = nn_w1[i][c]; w[16 + i][c] = nn_w2[i][c]; }
    imc_load_weights(w, 32);
    uint32_t cycles = 0;
    for (int s = 0; s < 16; s++) {
        uint32_t start = csr_read(mcycle);
        imc_matvec(SPAD0, nn_x[s], 0, 16, nn_b1, 5);
        sfu_start(SFU_GELU, PACKED(SPAD1, 0, 4), SPAD0, 0, 16, 0);
        sfu_wait();
        imc_matvec(logits, (int8_t *)SPAD1, 16, 16, nn_b2, 3);
        cycles += csr_read(mcycle) - start;
        for (int c = 0; c < 16; c++) errors += logits[c] != nn_expected[s][c];
    }
    report(cycles);
    if (IMC->ctrl & (IMC_LOST | IMC_LATE)) errors += 1000;
    return errors;
}
