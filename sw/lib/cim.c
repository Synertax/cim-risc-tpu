#include "cim.h"

void cim_load_weights(unsigned bank, const int8_t w[16][16])
{
    dma_wait();
    dma_start_2d(CIM_WEIGHTS(bank), w, 16, 4, 16, 16);
    dma_wait();
}

void cim_matvec(void *out, const int8_t *x, unsigned inputs, unsigned first_bank, const int32_t *bias, unsigned shift)
{
    unsigned blocks = inputs / 16;
    cim_config(shift, 0);
    dma_wait();
    sfu_wait();
    dma_start(CIM_ACT, x, 4);
    for (unsigned b = 0; b < blocks; b++) {
        dma_wait();                                     // the activations are in the array
        cim_mac(first_bank + b, b != 0);
        if (b + 1 < blocks) dma_start(CIM_ACT, x + 16 * (b + 1), 4);    // they wait until the product is done
    }
    // Both read the results only when the last product is done
    if (bias) { sfu_start(SFU_ADD, out, CIM_RESULT, bias, 16, 0); sfu_wait(); }
    else      { dma_start(out, CIM_RESULT, 16); dma_wait(); }
}
