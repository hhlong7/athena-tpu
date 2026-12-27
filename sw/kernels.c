// How long one kernel takes on each side of the SoC: Y = requant(X * W + bias), INT8,
// with everything in external memory. This is the table that a scheduler needs: the
// time of the kernel on Athena, its time on chilliTPU through the DMA engine (moving
// X, W and bias in and Y out), and the memory words each one moves.
#include <stddef.h>
#include "tpu_job.h"
#include "dnn_driver.h"

#define MAX_M 96u
#define MAX_KN 96u

static int8_t x[MAX_M * MAX_KN] __attribute__((section(".xmem"), aligned(32))) = {1};
static int8_t w[MAX_KN * MAX_KN] __attribute__((section(".xmem"), aligned(32))) = {1};
static int32_t bias[MAX_KN] __attribute__((section(".xmem"), aligned(32))) = {1};
static int8_t y_cpu[MAX_M * MAX_KN] __attribute__((section(".xmem"), aligned(32))) = {1};
static volatile int8_t y_tpu[MAX_M * MAX_KN] __attribute__((section(".xmem"), aligned(32))) = {1};
static tpu_cmd_t list[TPU_GEMM_COMMANDS + 1u] __attribute__((section(".xmem"))) = {{{1}}};

void *memcpy(void *d, const void *s, size_t n) {
    uint8_t *a = d; const uint8_t *b = s;
    while (n--) *a++ = *b++;
    return d;
}
void *memset(void *d, int v, size_t n) {
    uint8_t *a = d;
    while (n--) *a++ = (uint8_t)v;
    return d;
}

// Four columns at a time: their sums stay in registers, so the inner loop only loads.
// The strip of W is copied to on-chip memory first. It and one row of X fit in the
// 512-byte data cache, so each byte of W is fetched from external memory once.
static void on_athena(const tpu_gemm_t *g) {
    static int8_t strip[MAX_KN * 4u] __attribute__((aligned(32)));
    for (uint32_t n = 0; n < g->n; n += 4) {
        const int8_t *from = w + n, *end = strip + g->k * 4u;
        for (int8_t *c = strip; c != end; c += 4, from += g->w_row) *(uint32_t *)c = *(const uint32_t *)from;
        for (uint32_t m = 0; m < g->m; m++) {
            int32_t a0 = bias[n], a1 = bias[n + 1], a2 = bias[n + 2], a3 = bias[n + 3];
            const int8_t *a = x + m * g->x_row;
            for (const int8_t *c = strip; c != end; c += 4) {
                int32_t v = *a++;
                a0 += v * c[0]; a1 += v * c[1]; a2 += v * c[2]; a3 += v * c[3];
            }
            int32_t acc[4] = {a0, a1, a2, a3};
            for (uint32_t i = 0; i < 4; i++) {
                int64_t s = (int64_t)acc[i] * (int64_t)g->scale;
                s = (s + ((int64_t)1 << (g->shift - 1))) >> g->shift;
                y_cpu[m * g->n + n + i] = (int8_t)(s > 127 ? 127 : s < -128 ? -128 : s);
            }
        }
    }
}

int main(void) {
    static const uint8_t sizes[][3] = {{1, 12, 12}, {4, 12, 12}, {12, 12, 12}, {12, 24, 24}, {24, 24, 24}, {1, 96, 96},
                                       {48, 48, 48}, {96, 48, 48}, {48, 96, 96}};
    uint32_t r = 1, bad = 0;
    if (dnn_variant() < 0) finish(0);
    dnn_set_mode(0, 1);
    dnn_setup(0, 1, 0);
    dnn_setup(1, 0, 0);
    for (uint32_t i = 0; i < sizeof x; i++) { r = r * 1664525u + 1013904223u; x[i] = (int8_t)(r >> 24); w[i] = (int8_t)(r >> 16); }
    for (uint32_t i = 0; i < MAX_KN; i++) bias[i] = (int32_t)i * 7 - 300;

    put_s("kernel m k n | Athena cycles words | chilliTPU cycles (array run) words, no weights | wrong\n");
    for (uint32_t i = 0; i < sizeof sizes / sizeof sizes[0]; i++) {
        tpu_gemm_t g = {.x = x, .w = w, .bias = bias, .y = y_tpu, .m = sizes[i][0], .k = sizes[i][1], .n = sizes[i][2],
                        .scale = 1, .shift = 9};
        g.x_row = g.k; g.w_row = g.n;           // all sizes are multiples of 12
        uint32_t words = DMA_CPU_READS + DMA_CPU_WRITES, t = cycles();
        on_athena(&g);
        __asm__ volatile("fence");
        t = cycles() - t;
        words = DMA_CPU_READS + DMA_CPU_WRITES - words;
        put_kv("kernel ", g.m); put_kv(" ", g.k); put_kv(" ", g.n); put_kv(" | ", t); put_kv(" ", words);

        words = DMA_READS + DMA_WRITES;
        tpu_end(tpu_gemm(list, &g));
        tpu_start(list);
        bad += tpu_wait() != DMA_DONE;
        words = DMA_READS + DMA_WRITES - words;
        put_kv(" | ", DMA_CYCLES); put_kv(" (", DMA_RUN); put_kv(") ", words);
        uint32_t wrong = 0;
        for (uint32_t j = 0; j < g.m * g.n; j++) wrong += y_tpu[j] != y_cpu[j];

        g.w = 0;                                // W and bias are still in chilliTPU
        tpu_end(tpu_gemm(list, &g));
        tpu_start(list);
        tpu_wait();
        put_kv(", ", DMA_CYCLES);
        put_kv(" | ", wrong); put_c('\n');
        bad += wrong;
    }
    finish(bad == 0);
}
