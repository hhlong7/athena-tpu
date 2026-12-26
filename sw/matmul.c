// Runs quantized matrix multiplies Y = requant(X*W + bias) on chilliTPU through
// chilliTPU's own driver, checks every byte against the Python golden model, and
// runs the same work in C on Athena for comparison.
#include <string.h>
#include "console.h"
#include "dnn_driver.h"
#include "dnn_regs.h"
#include "vectors.h"

#define ROWS 12u
#define COLS 12u
#define GUARD 0x5A5A5A5Au

static uint32_t bus_cycles;     // part of the load spent in register writes
static uint32_t buf[1024];      // packed words for one buffer load
static int8_t y[512];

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

static void send(unsigned cmd, const uint32_t *words, uint32_t count, unsigned per_word) {
    uint32_t t = cycles();
    dnn_load(0, cmd, 0, words, count, per_word);
    bus_cycles += cycles() - t;
}

static uint32_t tiles(uint32_t v) { return (v + 11u) / 12u; }

// One 12-byte buffer word from up to 12 bytes, zero padded.
static void pack(int8_t *dst, const int8_t *src, uint32_t have) {
    for (uint32_t i = 0; i < 12u; i++) dst[i] = i < have ? src[i] : 0;
}
static uint32_t left(uint32_t total, uint32_t used) { return total > used ? total - used : 0; }

// X word t*M+m: row m, columns 12t..12t+11.  W word (q*KT+t)*12+r: row 12t+r,
// columns 12q..12q+11.  Bias word q: columns 12q..12q+11.
static void load(const case_t *c) {
    uint32_t kt = tiles(c->k), nt = tiles(c->n);
    int8_t *p = (int8_t *)buf;
    for (uint32_t t = 0; t < kt; t++)
        for (uint32_t m = 0; m < c->m; m++, p += 12)
            pack(p, c->x + m * c->k + t * ROWS, left(c->k, t * ROWS));
    send(DNN_BUF_CMD_STORE_X_SHIFT, buf, kt * c->m, 3);

    p = (int8_t *)buf;
    for (uint32_t q = 0; q < nt; q++)
        for (uint32_t k = 0; k < kt * ROWS; k++, p += 12)
            pack(p, c->w + k * c->n + q * COLS, k < c->k ? left(c->n, q * COLS) : 0);
    send(DNN_BUF_CMD_STORE_W_SHIFT, buf, nt * kt * ROWS, 3);

    for (uint32_t i = 0; i < nt * COLS; i++) buf[i] = i < c->n ? (uint32_t)c->bias[i] : 0;
    send(DNN_BUF_CMD_STORE_BIAS_SHIFT, buf, nt, 12);
}

static int run(const case_t *c, uint32_t *tpu_cycles) {
    dnn_layer_t L = {.m = c->m, .kt = tiles(c->k), .nt = tiles(c->n), .n = c->n,
                     .y_base = 1, .scale = c->scale, .shift = c->shift, .relu = c->relu, .work = 1};
    uint32_t cyc[3];
    dnn_list_clear(0);
    dnn_list_push(0, &L);
    dnn_setup(0, 1, 0);
    dnn_setup(1, 0, 0);
    int rc = dnn_run(cyc);
    *tpu_cycles = cyc[0];
    return rc;
}

static void read_y(const case_t *c) {
    uint32_t nt = tiles(c->n), w[3];
    for (uint32_t m = 0; m < c->m; m++)
        for (uint32_t q = 0; q < nt; q++) {
            dnn_fetch_y(0, 1 + m * nt + q, w);
            uint32_t have = left(c->n, q * COLS);
            const int8_t *b = (const int8_t *)w;
            for (uint32_t i = 0; i < 12u && i < have; i++) y[m * c->n + q * COLS + i] = b[i];
        }
}

static uint32_t wrong(const case_t *c) {
    uint32_t bad = 0;
    for (uint32_t i = 0; i < c->m * c->n; i++) bad += y[i] != c->y[i];
    return bad;
}

// The guard words before and after Y must be untouched.
static uint32_t guards(const case_t *c) {
    uint32_t a[3], b[3], bad = 0;
    dnn_fetch_y(0, 0, a);
    dnn_fetch_y(0, 1 + c->m * tiles(c->n), b);
    for (int i = 0; i < 3; i++) bad += (a[i] != GUARD) + (b[i] != GUARD);
    return bad;
}

// Same arithmetic as chilliTPU sw/py/golden.py. Loop order keeps W sequential.
static void software(const case_t *c) {
    static int32_t acc[64];
    for (uint32_t m = 0; m < c->m; m++) {
        for (uint32_t n = 0; n < c->n; n++) acc[n] = 0;
        const int8_t *w = c->w;
        for (uint32_t k = 0; k < c->k; k++) {
            int32_t x = c->x[m * c->k + k];
            for (uint32_t n = 0; n < c->n; n++) acc[n] += x * *w++;
        }
        for (uint32_t n = 0; n < c->n; n++) {
            int64_t s = (int64_t)acc[n] + c->bias[n];
            if (c->relu && s < 0) s = 0;
            s *= (int64_t)c->scale;
            if (c->shift) s = (s + ((int64_t)1 << (c->shift - 1))) >> c->shift;
            y[m * c->n + n] = (int8_t)(s > 127 ? 127 : s < -128 ? -128 : s);
        }
    }
}

int main(void) {
    int variant = dnn_variant(), fails = 0;
    put_s("Athena + chilliTPU, variant ");
    put_u((uint32_t)variant);
    put_c('\n');
    if (variant < 0) finish(0);
    dnn_set_mode(0, 1);

    for (int i = 0; i < CASES; i++) {
        const case_t *c = &cases[i];
        uint32_t tpu, t0, t1, t2, t3, t4, bad, bad_sw;

        dnn_fill_y(0, 0, c->m * tiles(c->n) + 2, GUARD);
        for (uint32_t j = 0; j < sizeof y; j++) y[j] = 0x55;
        bus_cycles = 0;
        t0 = cycles();
        load(c);
        t1 = cycles();
        int rc = run(c, &tpu);
        t2 = cycles();
        read_y(c);
        t3 = cycles();
        bad = wrong(c) + guards(c);
        for (uint32_t j = 0; j < sizeof y; j++) y[j] = 0x55;
        t4 = cycles();
        software(c);
        t4 = cycles() - t4;
        bad_sw = wrong(c);

        put_s(rc == 0 && bad == 0 ? "PASS " : "FAIL ");
        put_s(c->name);
        put_kv(" ", c->m); put_kv("x", c->k); put_kv("x", c->n);
        put_kv(" wrong=", bad); put_kv(" sw_wrong=", bad_sw);
        put_kv(" | pack=", t1 - t0 - bus_cycles); put_kv(" load=", bus_cycles); put_kv(" run=", t2 - t1); put_kv(" (array ", tpu);
        put_kv(") read=", t3 - t2); put_kv(" total=", t3 - t0); put_kv(" | software=", t4);
        put_c('\n');
        fails += rc != 0 || bad != 0 || bad_sw != 0;
    }

    // The check itself must be able to fail: change one input and rerun.
    const case_t *c = &cases[0];
    uint32_t tpu, w[3] = {0x7F7F7F7Fu, 0x7F7F7F7Fu, 0x7F7F7F7Fu};
    load(c);
    dnn_load(0, DNN_BUF_CMD_STORE_X_SHIFT, 0, w, 1, 3);
    run(c, &tpu);
    read_y(c);
    put_kv("changed one input row: wrong=", wrong(c));
    put_c('\n');
    fails += wrong(c) == 0;

    finish(fails == 0);
}
