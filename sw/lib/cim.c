#include "cim.h"
#pragma GCC optimize("Os")            // the program memory is small

void cim_load_weights(unsigned bank, const int8_t w[16][16])
{
    dma_wait();
    dma_start_2d(CIM_WEIGHTS(bank), w, 16, 4, 16, 16);
    dma_wait();
}

// Both read the results only when the last product is done
static void take_result(void *out, const int32_t *bias)
{
    if (bias) { sfu_start(SFU_ADD, out, CIM_RESULT, bias, 16, 0); sfu_wait(); }
    else      { dma_start(out, CIM_RESULT, 16); dma_wait(); }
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
    take_result(out, bias);
}

void cim_matvec_from(void *out, const int8_t *x, const int8_t (*w)[16], unsigned inputs, const int32_t *bias, unsigned shift)
{
    static const uint32_t zero[4];
    cim_config(shift, 0);
    dma_wait();
    sfu_wait();
    for (unsigned i = 0; i < inputs; i += 16) {
        unsigned rows = inputs - i < 16 ? inputs - i : 16;
        dma_start_2d(CIM_WEIGHTS(0), w[i], rows, 4, 16, 16);            // waits until the product before is done
        dma_wait();
        if (rows < 16) { dma_start(CIM_ACT, zero, 4); dma_wait(); }     // the inputs that do not exist
        dma_start(CIM_ACT, x + i, rows / 4);
        dma_wait();
        if (i) cim_mac(0, 1); else cim_mac(0, 0);
    }
    take_result(out, bias);
}
