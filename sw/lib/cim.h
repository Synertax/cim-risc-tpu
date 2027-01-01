// C access to the CIM array, the DMA, the vector unit (SFU), the timer and the interrupts of the chip.
#ifndef CIM_H
#define CIM_H
#include <stdint.h>

// ---------------------------------------------------------------- memory map
#define EXT_BSS     __attribute__((section(".ext_bss")))    // big buffers: external memory, not cleared at start
#define SPAD0       ((int32_t *)0x20000000)                 // 256 words each
#define SPAD1       ((int32_t *)0x20001000)
#define CIM_WEIGHTS(bank)   ((void *)(0x30000000 + ((bank) << 8)))
#define CIM_ACT             ((void *)0x30001000)            // 16 int8 activations
#define CIM_RESULT          ((const int32_t *)0x30002000)   // 16 results >> shift, for the DMA and the SFU only
// DMA and SFU destination: word i becomes byte i of the scratchpad, shifted and clamped to int8
#define PACKED(spad, byte, shift)  ((void *)(0x21000000 + ((shift) << 16) + ((uint32_t)(spad) & 0x1000) + 4 * (byte)))

typedef volatile struct { uint32_t src, dst, size, src_stride, dst_stride, ctrl, swap; } dma_regs;
typedef volatile struct { uint32_t a, b, dst, len, param, ctrl; int32_t stat0, stat1; } sfu_regs;
typedef volatile struct { uint32_t time, timeh, cmp, cmph; } timer_regs;
#define DMA         ((dma_regs *)0x40000000)
#define SFU         ((sfu_regs *)0x40000100)
#define TIMER       ((timer_regs *)0x40000400)

// ---------------------------------------------------------------- control registers and interrupts
#define csr_read(name)        ({ uint32_t v_; __asm__ volatile("csrr %0, " #name : "=r"(v_) :: "memory"); v_; })
#define csr_write(name, x)    __asm__ volatile("csrw " #name ", %0" :: "rK"((uint32_t)(x)) : "memory")
#define csr_set(name, x)      __asm__ volatile("csrs " #name ", %0" :: "rK"((uint32_t)(x)) : "memory")
#define csr_clear(name, x)    __asm__ volatile("csrc " #name ", %0" :: "rK"((uint32_t)(x)) : "memory")

#define IRQ_TIMER   (1u << 7)       // on while TIMER->time >= TIMER->cmp
#define IRQ_CIM     (1u << 16)      // these three stay on until cleared: csr_clear(mip, IRQ_DMA)
#define IRQ_DMA     (1u << 17)
#define IRQ_SFU     (1u << 18)

static inline void irq_handler(void (*handler)(void)) { csr_write(mtvec, handler); }   // void __attribute__((interrupt)) f(void)
static inline void irq_on(void)     { csr_set(mstatus, 8); }
static inline void irq_off(void)    { csr_clear(mstatus, 8); }
static inline void cpu_sleep(void)  { __asm__ volatile("wfi" ::: "memory"); }   // until an interrupt enabled in mie is on

// Sleeps until the block is idle. Interrupts are off between the look at the busy bit and the sleep: otherwise a handler could take
// the event away in that moment, and nothing would wake the CPU up. It wakes up with interrupts off, the handler runs right after.
// irq is enabled for the sleep only, so a program without a handler for it gets no call.
#define WAIT_IDLE(busy, irq)  do { while (busy) {                                                                                  \
        uint32_t on_, enabled_;                                                                                                    \
        __asm__ volatile("csrrci %0, mstatus, 8" : "=r"(on_) :: "memory");                                                         \
        __asm__ volatile("csrrs %0, mie, %1" : "=r"(enabled_) : "r"(irq) : "memory");                                              \
        if (busy) cpu_sleep();                                                                                                     \
        csr_write(mie, enabled_);                                                                                                  \
        csr_set(mstatus, on_ & 8);                                                                                                 \
    } } while (0)

// A number for the testbench, which prints it (address 8; 0 and 4 are written when main() returns)
static inline void report(uint32_t x)      { __asm__ volatile("sw %0, 8(zero)" :: "r"(x) : "memory"); }

// ---------------------------------------------------------------- DMA
static inline void dma_wait(void) { WAIT_IDLE(DMA->ctrl & 1, IRQ_DMA); }
// rows x words, strides in bytes. The DMA must be idle.
static inline void dma_start_2d(void *dst, const void *src, unsigned rows, unsigned words, int dst_stride, int src_stride)
{
    csr_clear(mip, IRQ_DMA);
    DMA->src = (uint32_t)src;
    DMA->dst = (uint32_t)dst;
    DMA->size = (rows << 16) | words;
    DMA->src_stride = src_stride;
    DMA->dst_stride = dst_stride;
    __asm__ volatile("" ::: "memory");
    DMA->ctrl = 1;
}
static inline void dma_start(void *dst, const void *src, unsigned words) { dma_start_2d(dst, src, 1, words, 0, 0); }

// ---------------------------------------------------------------- vector unit
enum sfu_op { SFU_GELU, SFU_SILU, SFU_ADD, SFU_SOFTMAX, SFU_LAYERNORM, SFU_REQUANT };
static inline void sfu_wait(void) { WAIT_IDLE(SFU->ctrl & 1, IRQ_SFU); }
static inline void sfu_start(enum sfu_op op, void *dst, const void *a, const void *b, unsigned len, uint32_t param)
{
    csr_clear(mip, IRQ_SFU);
    SFU->a = (uint32_t)a;
    SFU->b = (uint32_t)b;
    SFU->dst = (uint32_t)dst;
    SFU->len = len;
    SFU->param = param;
    __asm__ volatile("" ::: "memory");
    SFU->ctrl = (op << 1) | 1;
}

// ---------------------------------------------------------------- CIM array: 16 results = 16 activations x 16x16 weights
// flags: [5] unsigned activations, [8] skip empty bit planes, [10:9] 0 int8 x int8, 1 int4 x int4, 2 int8 x int4, 3 int4 x int8
static inline void cim_config(unsigned shift, unsigned flags) { __asm__ volatile(".insn i 0x0b, 0, x0, %0, 0" :: "r"(shift | flags)); }
static inline void cim_sync(void) { __asm__ volatile(".insn i 0x0b, 6, x0, x0, 0" ::: "memory"); }
// Result of one column, not shifted. Waits for the product.
static inline int32_t cim_result(unsigned col) { int32_t v; __asm__ volatile(".insn i 0x0b, 4, %0, %1, 0" : "=r"(v) : "r"(col) : "memory"); return v; }
// Starts a product with a weight bank, 0..7. add = 1: on top of the last results. The bank is part of the instruction.
#define CIM_MAC_(bank, add) __asm__ volatile(".insn i 0x0b, 3, x0, x0, %0" :: "i"(((bank) << 1) | (add)) : "memory")
static inline __attribute__((always_inline)) void cim_mac(unsigned bank, unsigned add)
{
    switch ((bank << 1) | add) {
        case  0: CIM_MAC_(0, 0); break;  case  1: CIM_MAC_(0, 1); break;  case  2: CIM_MAC_(1, 0); break;  case  3: CIM_MAC_(1, 1); break;
        case  4: CIM_MAC_(2, 0); break;  case  5: CIM_MAC_(2, 1); break;  case  6: CIM_MAC_(3, 0); break;  case  7: CIM_MAC_(3, 1); break;
        case  8: CIM_MAC_(4, 0); break;  case  9: CIM_MAC_(4, 1); break;  case 10: CIM_MAC_(5, 0); break;  case 11: CIM_MAC_(5, 1); break;
        case 12: CIM_MAC_(6, 0); break;  case 13: CIM_MAC_(6, 1); break;  case 14: CIM_MAC_(7, 0); break;  default: CIM_MAC_(7, 1); break;
    }
}

// Weights of one bank: w[row][column], word aligned. Waits until they are loaded.
void cim_load_weights(unsigned bank, const int8_t w[16][16]);

// out[c] = (sum over i of x[i] * w[i][c]) >> shift, plus bias[c] if bias is not 0, for inputs = 16, 32 .. 128.
// The weights of inputs 16*b .. 16*b+15 are in bank first_bank + b. x word aligned. out: any memory but the packed view, or the
// packed view for int8 results. Returns when the results are written.
void cim_matvec(void *out, const int8_t *x, unsigned inputs, unsigned first_bank, const int32_t *bias, unsigned shift);

// The same with weights that stay in memory: w[input][output], word aligned, any multiple of 4 inputs. It loads bank 0 again for every 16 inputs,
// so it is slow, but it needs no preparation. For a layer that the in-memory block could not compute.
void cim_matvec_from(void *out, const int8_t *x, const int8_t (*w)[16], unsigned inputs, const int32_t *bias, unsigned shift);

// ---------------------------------------------------------------- in-memory block: 16 results = up to 124 activations x 124x16 weights, int8
// The weights stay in the array that computes with them. It works with charge, so single counts can be off by one; the array above stays exact.
// All three functions tell if something went wrong. The exact array can take over then:
//     if (bad || imc_matvec(out, x, 0, inputs, bias, shift)) cim_matvec_from(out, x, w, inputs, bias, shift);
typedef volatile struct { uint32_t ctrl, clear, unused[2], flip[4], trim[2][4], offset[16]; int32_t result[16]; } imc_regs;
#define IMC                 ((imc_regs *)0x40000500)
#define IMC_WEIGHTS(input)  ((void *)(0x31000000 + 16 * (input)))   // the DMA writes here, whole rows of 16 weights
#define IMC_ACT(input)      ((void *)(0x31001000 + (input)))        // activations, input a multiple of 4
#define IMC_RESULT          ((const int32_t *)0x31002000)           // 16 results >> shift, for the DMA and the SFU only
#define IMC_INPUTS  124
#define IMC_BUSY    1u              // IMC->ctrl: something runs or waits, weights are being stored
#define IMC_WAITS   2u              // a start waits for the product before it. No second one can
#define IMC_LOST    8u              // a result was overwritten before it was read, a start came while another one waited or in the middle of a row
                                    // of weights, or flip, trim or offset were written while the block was busy
#define IMC_LATE    16u             // an ADC did not finish in time
#define IMC_ADD     2u              // flags of a start: add to the last result
#define IMC_MORE    4u              // more products are added to this one: no result and no interrupt yet
#define IMC_CAL(b)  (8u | (b) << 4) // sum of the plain codes of weight bit b instead of a product

// Starts a product with the activations written since the last start; those not written are 0. The start may follow dma_start() at once: it waits for
// a transfer into the block that is running. The next activations can be written while this product runs, and the next product started. Results come in
// the order of the starts. IMC->clear = 0 takes back the flags, activations that no product has used, and half a row of weights.
static inline void imc_start(unsigned shift, unsigned flags) { __asm__ volatile("" ::: "memory"); IMC->ctrl = 1 | flags | shift << 8; }
static inline void imc_wait(void)       { while (IMC->ctrl & IMC_BUSY); }
static inline void imc_wait_slot(void)  { while (IMC->ctrl & IMC_WAITS); }
static inline unsigned imc_errors(void) { return IMC->ctrl & (IMC_LOST | IMC_LATE); }   // since the last IMC->clear = 0

// Measures the offsets of the 128 comparators and sets the trims. Once after power-up and after large changes of temperature, before the weights are loaded: it overwrites them.
// Returns one bit for every output c that must not be used: the offset of one of its columns is too large, or a column does not count. 0: all are good.
uint32_t imc_calibrate(void);

// w[input][output], word aligned, for inputs 0 .. inputs-1, at most 124. All weights at once: the array holds no others afterwards.
// Returns 0, or IMC_LOST.
unsigned imc_load_weights(const int8_t (*w)[16], unsigned inputs);

// out[c] = (sum over i of x[i] * w[first+i][c]) >> shift, plus bias[c] if bias is not 0. first and inputs are multiples of 4, x is word aligned.
// The other inputs count as 0, so several layers can share the array.
// Returns 0, or IMC_LOST and IMC_LATE: then the results are wrong.
unsigned imc_matvec(void *out, const int8_t *x, unsigned first, unsigned inputs, const int32_t *bias, unsigned shift);

#endif
