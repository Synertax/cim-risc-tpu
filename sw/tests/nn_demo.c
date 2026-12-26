// The demo network of programs/nn_infer.s in C: 16 -> 16 GELU -> 16, 16 samples, exact digital products.
// It uses the same overlap: while the vector unit works on one sample, the DMA loads the next.
#include "cim.h"

// sim/nn_ext.hex, words 0..319: weights 1, bias 1, weights 2, bias 2, padding, samples (tools/train_nn_model.py)
extern const int8_t nn_w1[16][16], nn_w2[16][16], nn_x[16][16];
extern const int32_t nn_b1[16], nn_b2[16], nn_expected[16][16];

static int32_t logits[16][16] EXT_BSS;
#define HIDDEN   (SPAD0 + 32)       // before GELU
#define BIAS     (SPAD0 + 16)
#define ACT(s)   ((int8_t *)SPAD1 + 16 * (s))

// One layer over all samples. post: what follows the bias
static void layer(const int8_t *x, unsigned bank, unsigned shift, int gelu)
{
    cim_config(shift, 0);
    dma_start(CIM_ACT, x, 4);
    dma_wait();
    cim_mac(bank, 0);
    for (int s = 0; s < 16; s++) {
        sfu_start(SFU_ADD, gelu ? HIDDEN : logits[s], CIM_RESULT, BIAS, 16, 0);
        if (s < 15) dma_start(CIM_ACT, x + 16 * (s + 1), 4);
        sfu_wait();
        if (s < 15) { dma_wait(); cim_mac(bank, 0); }
        if (gelu) { sfu_start(SFU_GELU, PACKED(SPAD1, 16 * s, 4), HIDDEN, 0, 16, 0); sfu_wait(); }
    }
}

int main(void)
{
    cim_load_weights(0, nn_w1);
    cim_load_weights(1, nn_w2);
    uint32_t start = csr_read(mcycle);
    dma_start(BIAS, nn_b1, 16); dma_wait();
    layer(nn_x[0], 0, 5, 1);
    dma_start(BIAS, nn_b2, 16); dma_wait();
    layer(ACT(0), 1, 3, 0);
    report(csr_read(mcycle) - start);
    int errors = 0;
    for (int s = 0; s < 16; s++) for (int c = 0; c < 16; c++) errors += logits[s][c] != nn_expected[s][c];
    return errors;
}
