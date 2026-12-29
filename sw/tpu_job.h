// Jobs for the DMA engine that feeds chilliTPU (rtl/tpu_dma.sv). A job is a list of
// commands in external memory; the engine runs it while Athena does something else.
#ifndef TPU_JOB_H
#define TPU_JOB_H
#include <stdint.h>
#include "console.h"
#include "dnn_regs.h"

#define DMA_BASE       0x12001000u
#define DMA_HEAD       MMIO32(DMA_BASE + 0x00u)
#define DMA_STATUS     MMIO32(DMA_BASE + 0x04u)
#define DMA_CONTROL    MMIO32(DMA_BASE + 0x08u)
#define DMA_CYCLES     MMIO32(DMA_BASE + 0x0Cu)
#define DMA_RUN        MMIO32(DMA_BASE + 0x10u)
#define DMA_READS      MMIO32(DMA_BASE + 0x14u)
#define DMA_WRITES     MMIO32(DMA_BASE + 0x18u)
#define DMA_CPU_READS  MMIO32(DMA_BASE + 0x1Cu)
#define DMA_CPU_WRITES MMIO32(DMA_BASE + 0x20u)
#define DMA_CPU_WAIT   MMIO32(DMA_BASE + 0x24u)
enum { DMA_BUSY = 1, DMA_DONE = 2, DMA_OVERFLOW = 4, DMA_BAD_COMMAND = 8 };

typedef struct { uint32_t w[8]; } __attribute__((aligned(32))) tpu_cmd_t;

// The address at which the engine finds *p. On Athena it is the same address. Under an
// operating system with virtual memory, define TPU_BUS_ADDR before this file.
#ifndef TPU_BUS_ADDR
#define TPU_BUS_ADDR(p) ((uint32_t)(uintptr_t)(p))
#endif
static inline uint32_t tpu_addr(const volatile void *p) { return TPU_BUS_ADDR(p); }

// Each of these writes one command and returns the place of the next.
static inline tpu_cmd_t *tpu_end(tpu_cmd_t *c) { c->w[0] = 0; return c + 1; }
static inline tpu_cmd_t *tpu_load(tpu_cmd_t *c, unsigned cmd_lsb, uint32_t buf, const volatile void *src, uint32_t row_words,
                                  uint32_t rows, uint32_t row_bytes, uint32_t repeats, uint32_t repeat_bytes) {
    c->w[0] = 1u | (cmd_lsb == DNN_BUF_CMD_STORE_BIAS_SHIFT ? 12u : 3u) << 8;
    c->w[1] = 1u << cmd_lsb;
    c->w[2] = buf;
    c->w[3] = tpu_addr(src);
    c->w[4] = rows << 16 | row_words;
    c->w[5] = row_bytes;
    c->w[6] = repeats;
    c->w[7] = repeat_bytes;
    return c + 1;
}
static inline tpu_cmd_t *tpu_store(tpu_cmd_t *c, uint32_t buf, volatile void *dst, uint32_t buf_words) {
    c->w[0] = 2u;
    c->w[1] = 1u << DNN_BUF_CMD_FETCH_Y_SHIFT;
    c->w[2] = buf;
    c->w[3] = tpu_addr(dst);
    c->w[4] = buf_words;
    return c + 1;
}
static inline tpu_cmd_t *tpu_write(tpu_cmd_t *c, uint32_t reg, const uint32_t *v, uint32_t n) {   // n is 1 to 6
    c->w[0] = 3u | n << 8;
    c->w[1] = reg;
    for (uint32_t i = 0; i < n; i++) c->w[2 + i] = v[i];
    return c + 1;
}
static inline tpu_cmd_t *tpu_run(tpu_cmd_t *c) { c->w[0] = 4u; return c + 1; }

// Y = requant(X * W + bias), INT8. In memory: X is m rows of k bytes, x_row bytes
// apart; W is k rows of n bytes, w_row bytes apart; k and n are rounded up to a
// multiple of 12, with zeros in X and W there and in the W rows after k. bias has
// n words, rounded up the same way. Y is m rows of n bytes, rounded up to 12;
// the bytes after n may be left from an older job (chilliTPU docs/m4-design.md).
// W and bias stay in chilliTPU: with w = 0 a job uses those of the job before.
typedef struct {
    const volatile int8_t *x, *w;
    const volatile int32_t *bias;
    volatile int8_t *y;
    uint32_t m, k, n, x_row, w_row;
    uint32_t x_buf, w_buf, bias_buf, y_buf;     // first words in chilliTPU's buffers
    uint32_t scale, shift, relu;
} tpu_gemm_t;
#define TPU_GEMM_COMMANDS 9u

// The array's run and the store of Y, for X, W and bias that are in the buffers.
static inline tpu_cmd_t *tpu_layer(tpu_cmd_t *c, const tpu_gemm_t *g) {
    uint32_t kt = (g->k + 11u) / 12u, nt = (g->n + 11u) / 12u;
    uint32_t clear = 1u << DNN_T0_LIST_CLEAR_SHIFT, push = 1u << DNN_T0_LIST_PUSH_SHIFT;
    uint32_t layer[10] = {g->m, kt, nt, g->n, g->x_buf, g->w_buf, g->bias_buf, g->y_buf,
        g->scale << DNN_T0_QUANT_SCALE_SHIFT | g->shift << DNN_T0_QUANT_SHIFT_SHIFT | g->relu << DNN_T0_QUANT_RELU_SHIFT, 1u};
    c = tpu_write(c, DNN_T0_LIST_ADDR, &clear, 1);
    c = tpu_write(c, DNN_T0_LAYER_M_ADDR, layer, 6);
    c = tpu_write(c, DNN_T0_LAYER_M_ADDR + 24u, layer + 6, 4);
    c = tpu_write(c, DNN_T0_LIST_ADDR, &push, 1);
    c = tpu_run(c);
    return tpu_store(c, g->y_buf, g->y, g->m * nt);
}
static inline tpu_cmd_t *tpu_gemm(tpu_cmd_t *c, const tpu_gemm_t *g) {
    uint32_t kt = (g->k + 11u) / 12u, nt = (g->n + 11u) / 12u;
    c = tpu_load(c, DNN_BUF_CMD_STORE_X_SHIFT, g->x_buf, g->x, 3, g->m, g->x_row, kt, 12);
    if (g->w) {
        c = tpu_load(c, DNN_BUF_CMD_STORE_W_SHIFT, g->w_buf, g->w, 3, kt * 12u, g->w_row, nt, 12);
        c = tpu_load(c, DNN_BUF_CMD_STORE_BIAS_SHIFT, g->bias_buf, g->bias, nt * 12u, 1, 0, 1, 0);
    }
    return tpu_layer(c, g);
}

// Stores leave the core in order, so the list and its data are ahead of this one.
static inline void tpu_start(const tpu_cmd_t *list) {
    __asm__ volatile("" ::: "memory");
    DMA_HEAD = tpu_addr(list);
}
static inline uint32_t tpu_wait(void) {
    uint32_t s;
    do s = DMA_STATUS; while (!(s & DMA_DONE));
    __asm__ volatile("" ::: "memory");
    return s;
}
#endif
