// LeNet-5 with tpu_dma: the engine moves all data in and out of chilliTPU, and Athena
// prepares the inputs and does the max pooling. sw/lenet.c is the same network with
// Athena moving every word. Every byte of every layer is checked against chilliTPU's
// Python golden model.
//
// A digit goes through six steps, in turn on Athena and on the engine:
//     arrange   conv1   pool1   conv2   pool2   fc1 fc2 fc3
//     Athena    engine  Athena  engine  Athena  engine
// First one digit at a time. Then overlapped, so that the engine never waits: while it
// runs one step of a digit, Athena does a step of the digit before or after it.
//
// The engine moves whole words, but a 5x5 patch starts at any byte. So Athena arranges
// each input such that every patch is made of whole words:
//   conv1  down[y][x] holds pixels (y..y+3, x), across[y][x] holds (y, x..x+3). A patch
//          is six words of down (the last with weight 0) and three of across.
//   conv2  the 6-byte pixels one after another, and a second copy that starts 2 bytes
//          later, for patches at odd x.
// make_lenet.py puts the weights in the same order. Output pixels are computed in an
// order that lets the engine read long runs of words: see at1() and at2().
#include <stddef.h>
#include "tpu_job.h"
#include "dnn_driver.h"
#include "lenet_dma_data.h"

#define STREAM 16u                      // digits in the overlapped run
#define PITCH 32u                       // words from row to row of down and across
#define FEAT_ROW 72u                    // bytes of a row of 12 pixels with 6 channels
#define FEAT_COPY 896u                  // bytes from the first copy to the second

#define SHARED(type, name, count) static type name[count] __attribute__((section(".xmem.rw"), aligned(32))) = {1}
SHARED(uint32_t, down, 24u * PITCH);
SHARED(uint32_t, across, 24u * PITCH);          // rows 4 to 27
SHARED(uint32_t, feat, (2u * FEAT_COPY) / 4);
SHARED(uint32_t, vec, 264 / 4);                 // pixel, channel order
SHARED(uint32_t, out1, 576u * 3u);
SHARED(uint32_t, out2, 128u * 3u);
SHARED(uint32_t, out3, 32);
SHARED(uint32_t, out4, 24);
SHARED(uint32_t, out5, 8);
static tpu_cmd_t weights_job[11] __attribute__((section(".xmem.rw"))) = {{{1}}};
static tpu_cmd_t conv1_job[16] __attribute__((section(".xmem.rw"))) = {{{1}}};
static tpu_cmd_t conv2_job[24] __attribute__((section(".xmem.rw"))) = {{{1}}};
static tpu_cmd_t fc_job[24] __attribute__((section(".xmem.rw"))) = {{{1}}};

static uint32_t *const y_of[LAYERS] = {out1, out2, out3, out4, out5};
static uint32_t bad[LAYERS];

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

// Which row of X and Y holds the output pixel (y, x) of a convolution.
static inline uint32_t at1(uint32_t y, uint32_t x) { return y * 24u + (x % 3u) * 8u + x / 3u; }
static inline uint32_t at2(uint32_t y, uint32_t x) { return y * 8u + (x % 2u) * 4u + x / 2u; }

// ---- the engine's jobs, written once
static tpu_cmd_t *layer(tpu_cmd_t *c, int l) {
    const layer_t *L = &net[l];
    tpu_gemm_t g = {.y = (volatile int8_t *)y_of[l], .m = L->m, .k = L->kt * 12u, .n = L->n, .w_buf = L->w_base,
                    .bias_buf = L->b_base, .scale = L->scale, .shift = L->shift, .relu = L->relu};
    return tpu_layer(c, &g);
}
static void write_jobs(void) {
    const unsigned X = DNN_BUF_CMD_STORE_X_SHIFT;
    tpu_cmd_t *c = weights_job;
    for (int l = 0; l < LAYERS; l++) {
        const layer_t *L = &net[l];
        c = tpu_load(c, DNN_BUF_CMD_STORE_W_SHIFT, L->w_base, L->w_tpu, 3u * 12u * L->kt, L->nt, 3u * 48u * L->kt, 1, 0);
        c = tpu_load(c, DNN_BUF_CMD_STORE_BIAS_SHIFT, L->b_base, L->bias, L->nt * 12u, 1, 0, 1, 0);
    }
    tpu_end(c);

    // Patches at x, x+3, x+6, ... lie one after another in memory: 8 patches in a row.
    c = conv1_job;
    c = tpu_load(c, X, 0, down, 24, 3, 4, 24, PITCH * 4);
    c = tpu_load(c, X, 576, down + 3, 24, 3, 4, 24, PITCH * 4);
    c = tpu_load(c, X, 1152, across, 24, 3, 4, 24, PITCH * 4);
    tpu_end(layer(c, 0));

    // Here those at x, x+2, x+4, x+6 do.
    c = conv2_job;
    for (uint32_t t = 0; t < 15; t++)
        c = tpu_load(c, X, t * 64, (uint8_t *)feat + t / 3 * FEAT_ROW + t % 3 * 12, 12, 2, FEAT_COPY + 4, 8, FEAT_ROW);
    tpu_end(layer(c, 1));

    // Each Y of a fully connected layer is the next one's X as it is.
    c = fc_job;
    c = layer(tpu_load(c, X, 0, vec, net[2].kt * 3, 1, 0, 1, 0), 2);
    c = layer(tpu_load(c, X, 0, out3, net[3].kt * 3, 1, 0, 1, 0), 3);
    c = layer(tpu_load(c, X, 0, out4, net[4].kt * 3, 1, 0, 1, 0), 4);
    tpu_end(c);
}
static void wait_ok(void) {
    if (tpu_wait() != DMA_DONE) { put_s("FAIL the engine reports an error\n"); finish(0); }
}

// ---- Athena's steps
static void arrange(uint32_t digit) {
    const uint32_t *in = (const uint32_t *)images + digit * (784 / 4);
    static uint32_t img[28 * 7];                // on-chip: read by columns below
    for (uint32_t i = 0; i < 28 * 7; i += 7)
        for (uint32_t j = 0; j < 7; j++) img[i + j] = in[i + j];

    uint32_t *a = across;
    for (const uint32_t *p = img + 4 * 7; p != img + 28 * 7; p += 7, a += PITCH) {
        uint32_t w = p[0];
        for (uint32_t j = 0; j < 7; j++) {
            uint32_t next = j < 6 ? p[j + 1] : 0;
            a[4 * j] = w;
            a[4 * j + 1] = w >> 8 | next << 24;
            a[4 * j + 2] = w >> 16 | next << 16;
            a[4 * j + 3] = w >> 24 | next << 8;
            w = next;
        }
    }
    for (uint32_t j = 0; j < 7; j++) {          // four columns, moving down
        uint32_t c0 = 0, c1 = 0, c2 = 0, c3 = 0, *d = down + 4 * j;
        const uint32_t *p = img + j;
        for (uint32_t y = 0; y < 28; y++, p += 7) {
            uint32_t w = *p;
            c0 = c0 >> 8 | w << 24;
            c1 = c1 >> 8 | (w >> 8) << 24;
            c2 = c2 >> 8 | (w >> 16) << 24;
            c3 = c3 >> 8 | (w >> 24) << 24;
            if (y >= 3 && y < 27) { d[0] = c0; d[1] = c1; d[2] = c2; d[3] = c3; d += PITCH; }
        }
    }
}

// The larger of each of four bytes, all 0 to 127.
static inline uint32_t max4(uint32_t a, uint32_t b) {
    uint32_t h = ((a | 0x80808080u) - b) & 0x80808080u;     // where a >= b
    return b ^ ((a ^ b) & (h - (h >> 7)));
}
static void pool1(void) {
    uint32_t *f = feat, *f2 = feat + FEAT_COPY / 4;
    for (uint32_t y = 0; y < 12; y++) {
        uint32_t lo[13], hi[12];                // channels 0 to 3, and 4 and 5
        const uint32_t *p = out1 + 3 * at1(2 * y, 0), *q = p + 3 * 24;
        const uint32_t s1 = 3 * 8, s2 = 3 * 16;
        for (uint32_t x = 0; x < 12; x += 3, p += 6, q += 6)
            for (uint32_t i = 0; i < 2; i++) {
                uint32_t *o = i ? hi + x : lo + x;
                o[0] = max4(max4(p[i], p[s1 + i]), max4(q[i], q[s1 + i]));
                o[1] = max4(max4(p[s2 + i], p[3 + i]), max4(q[s2 + i], q[3 + i]));
                o[2] = max4(max4(p[s1 + 3 + i], p[s2 + 3 + i]), max4(q[s1 + 3 + i], q[s2 + 3 + i]));
            }
        lo[12] = 0;
        // There are 6 channels. The bytes of outputs 6 and 7 are left from another layer.
        for (uint32_t x = 0; x < 12; x++) hi[x] &= 0xFFFFu;
        for (uint32_t x = 0; x < 12; x += 2, f += 3, f2 += 3) {
            f[0] = lo[x];
            f[1] = hi[x] | lo[x + 1] << 16;
            f[2] = lo[x + 1] >> 16 | hi[x + 1] << 16;
            f2[0] = lo[x] >> 16 | hi[x] << 16;
            f2[1] = lo[x + 1];
            f2[2] = hi[x + 1] | lo[x + 2] << 16;
        }
    }
}
static void pool2(void) {
    uint32_t *o = vec;
    for (uint32_t y = 0; y < 4; y++) {
        const uint32_t *p = out2 + 6 * at2(2 * y, 0), *q = p + 6 * 8;
        for (uint32_t x = 0; x < 4; x++, p += 6, q += 6)
            for (uint32_t i = 0; i < 4; i++)
                *o++ = max4(max4(p[i], p[24 + i]), max4(q[i], q[24 + i]));
    }
}

// ---- checks
static void check(int l, uint32_t digit) {
    const layer_t *L = &net[l];
    const int8_t *want = L->y + digit * L->m * L->n;
    for (uint32_t m = 0; m < L->m; m++) {
        uint32_t row = l == 0 ? at1(m / 24, m % 24) : l == 1 ? at2(m / 8, m % 8) : m;
        const int8_t *y = (const int8_t *)y_of[l] + row * L->nt * 12u;
        for (uint32_t n = 0; n < L->n; n++) bad[l] += y[n] != *want++;
    }
}
static uint32_t answer(void) {
    const int8_t *y = (const int8_t *)out5;
    uint32_t best = 0;
    for (uint32_t n = 1; n < 10; n++) if (y[n] > y[best]) best = n;
    return best;
}

// ---- one digit at a time
enum { ARRANGE, CONV1, POOL1, CONV2, POOL2, FC, STEPS };
static const char *const step_name[STEPS] = {"arrange", "conv1", "pool1", "conv2", "pool2", "fc1-3"};
static uint32_t step_t[STEPS], step_run[STEPS];

static void engine_step(int step, const tpu_cmd_t *job) {
    uint32_t t = cycles();
    tpu_start(job);
    wait_ok();
    step_t[step] += cycles() - t;
    step_run[step] += DMA_RUN;
}
#define ATHENA_STEP(step, work) do { uint32_t t_ = cycles(); work; __asm__ volatile("fence"); step_t[step] += cycles() - t_; } while (0)
static uint32_t one_digit(uint32_t digit) {
    ATHENA_STEP(ARRANGE, arrange(digit));
    engine_step(CONV1, conv1_job);
    ATHENA_STEP(POOL1, pool1());
    check(0, digit);
    engine_step(CONV2, conv2_job);
    ATHENA_STEP(POOL2, pool2());
    check(1, digit);
    engine_step(FC, fc_job);
    for (int l = 2; l < LAYERS; l++) check(l, digit);
    return answer();
}

// ---- overlapped. The engine's order is conv1 of digit i, the fc layers of digit i-1,
// conv2 of digit i. Beside them Athena pools digit i-1 (for its fc layers), pools digit
// i (for its conv2) and arranges digit i+1. Each buffer is free again when it is written.
// With checking on, the checks are done in the same places, and the time means nothing.
static uint32_t stream(uint32_t count, int checking, uint32_t *wrong_answers) {
    uint32_t t = cycles();
    arrange(0);
    for (uint32_t i = 0; i <= count; i++) {
        uint32_t digit = i % IMAGES, before = (i + IMAGES - 1) % IMAGES;
        if (i < count) tpu_start(conv1_job);
        if (i > 0) { pool2(); if (checking) check(1, before); }
        if (i < count) wait_ok();
        if (i > 0) tpu_start(fc_job);
        if (i < count) { pool1(); if (checking) check(0, digit); }
        if (i > 0) {
            wait_ok();
            *wrong_answers += answer() != golden_digit[before];
            if (checking) for (int l = 2; l < LAYERS; l++) check(l, before);
        }
        if (i < count) {
            tpu_start(conv2_job);
            if (i + 1 < count) arrange((i + 1) % IMAGES);
            wait_ok();
        }
    }
    return cycles() - t;
}

int main(void) {
    uint32_t fails = 0, total = 0, t;
    if (dnn_variant() < 0) finish(0);
    put_s("LeNet-5: Athena + chilliTPU with tpu_dma\n");
    dnn_set_mode(0, 1);
    dnn_setup(0, 1, 0);
    dnn_setup(1, 0, 0);
    write_jobs();
    t = cycles();
    tpu_start(weights_job);
    wait_ok();
    t = cycles() - t;

    for (uint32_t i = 0; i < IMAGES; i++) {
        uint32_t d = one_digit(i);
        put_kv("digit ", labels[i]); put_kv(": with tpu_dma ", d); put_c('\n');
        fails += d != golden_digit[i];
    }
    put_s("average cycles per digit, one at a time\n");
    for (int s = 0; s < STEPS; s++) {
        put_s("step "); put_s(step_name[s]); put_kv(" | ", step_t[s] / IMAGES); put_kv(" (run ", step_run[s] / IMAGES); put_s(")\n");
        total += step_t[s] / IMAGES;
    }
    put_kv("total one at a time ", total); put_kv("; weights sent once: ", t); put_c('\n');

    uint32_t wrong_answers = 0;
    t = stream(STREAM, 0, &wrong_answers);
    put_kv("overlapped: ", STREAM); put_kv(" digits in ", t); put_kv(" cycles, per digit ", t / STREAM);
    put_kv(", wrong answers ", wrong_answers); put_c('\n');
    stream(STREAM, 1, &wrong_answers);
    put_s("wrong bytes, both ways");
    for (int l = 0; l < LAYERS; l++) { put_c(' '); put_u(bad[l]); fails += bad[l]; }
    put_c('\n');
    fails += wrong_answers;

    // The check must be able to fail: change one weight word of the first layer.
    uint32_t junk[3] = {0x7F7F7F7Fu, 0x7F7F7F7Fu, 0x7F7F7F7Fu}, caught = 0;
    dnn_load(0, DNN_BUF_CMD_STORE_W_SHIFT, 0, junk, 1, 3);
    for (int l = 0; l < LAYERS; l++) bad[l] = 0;
    one_digit(0);
    for (int l = 0; l < LAYERS; l++) caught += bad[l] != 0;
    put_kv("with one weight word changed, layers that differ: ", caught); put_c('\n');
    fails += caught == 0;
    finish(fails == 0);
}
