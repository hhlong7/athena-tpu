// LeNet-5 on MNIST digits, twice: with chilliTPU doing the matrix multiplies,
// and entirely in C on Athena. Every byte of every layer is checked against
// chilliTPU's Python golden model.
//
// With chilliTPU, Athena does the rest of each layer: it gathers the image
// patches (im2col), sends them, starts the array, reads the result back and
// does the max pooling. Weights are sent once and stay in chilliTPU's buffers.
//
// Data: weights, digits and expected outputs in external memory; the feature
// maps of the layer in progress in on-chip memory.
#include "console.h"
#include "dnn_driver.h"
#include "dnn_regs.h"
#include "lenet_data.h"

#define A 12u               // array rows and columns
#define MAX_K 256u
#define MAX_Y (576u * 12u)

// Direct register access for the inner loops; the driver does everything else.
#define TPU ((volatile uint32_t *)DNN_BASEADDR)
#define BUF_ADDR  TPU[DNN_BUF_ADDR_ADDR / 4]
#define BUF_CMD   TPU[DNN_BUF_CMD_ADDR / 4]
#define BUF_DATA(i) TPU[DNN_BUF_DATA0_ADDR / 4 + (i)]

static uint32_t y_words[MAX_Y / 4];     // layer output, rows of nt*12 bytes
static uint8_t feat[2][28 * 28];        // layer input: height, width, channel order
static uint16_t gather[2][152];         // im2col: patch byte k is base[gather[k]]

typedef struct { uint32_t send, run, array, read, pool; } times_t;
static times_t tpu_t[LAYERS], sw_t[LAYERS];

static void build_gather(void) {
    for (int l = 0; l < 2; l++) {
        const layer_t *L = &net[l];
        uint32_t k = 0;
        for (uint32_t c = 0; c < L->in_c; c++)
            for (uint32_t i = 0; i < 5; i++)
                for (uint32_t j = 0; j < 5; j++) gather[l][k++] = (uint16_t)((i * L->in_w + j) * L->in_c + c);
    }
}

static void load_weights(void) {
    for (int l = 0; l < LAYERS; l++) {
        const layer_t *L = &net[l];
        dnn_load(0, DNN_BUF_CMD_STORE_W_SHIFT, L->w_base, L->w_tpu, L->nt * L->kt * A, 3);
        dnn_load(0, DNN_BUF_CMD_STORE_BIAS_SHIFT, L->b_base, (const uint32_t *)L->bias, L->nt, 12);
    }
}

// X word t*M+m holds bytes 12t..12t+11 of row m. BUF_ADDR steps by itself.
// Every row of a tile uses the same twelve offsets, so they stay in registers.
static void send_conv(const layer_t *L, const uint8_t *in, const uint16_t *g) {
    const uint32_t ch = L->in_c, out_w = L->in_w - 4, out_h = L->in_h - 4, row = L->in_w * ch;
    BUF_ADDR = 0;
    for (uint32_t t = 0; t < L->kt; t++, g += A) {
        uint32_t have = L->k - t * A;
        const uint32_t g0 = g[0], g1 = g[1], g2 = g[2], g3 = g[3], g4 = g[4], g5 = g[5];
        const uint32_t g6 = g[6], g7 = g[7], g8 = g[8], g9 = g[9], g10 = g[10], g11 = g[11];
        for (uint32_t oy = 0; oy < out_h; oy++) {
            const uint8_t *p = in + oy * row, *end = p + out_w * ch;
            for (; p != end; p += ch) {
                if (have >= A) {
                    BUF_DATA(0) = p[g0] | (uint32_t)p[g1] << 8 | (uint32_t)p[g2] << 16 | (uint32_t)p[g3] << 24;
                    BUF_DATA(1) = p[g4] | (uint32_t)p[g5] << 8 | (uint32_t)p[g6] << 16 | (uint32_t)p[g7] << 24;
                    BUF_DATA(2) = p[g8] | (uint32_t)p[g9] << 8 | (uint32_t)p[g10] << 16 | (uint32_t)p[g11] << 24;
                } else {                                // last tile: unused lanes are 0
                    uint32_t w[3] = {0, 0, 0};
                    for (uint32_t k = 0; k < have; k++) w[k / 4] |= (uint32_t)p[g[k]] << (8 * (k % 4));
                    BUF_DATA(0) = w[0];
                    BUF_DATA(1) = w[1];
                    BUF_DATA(2) = w[2];
                }
                BUF_CMD = 1u << DNN_BUF_CMD_STORE_X_SHIFT;
            }
        }
    }
}

static uint32_t run(const layer_t *L) {
    dnn_layer_t d = {.m = L->m, .kt = L->kt, .nt = L->nt, .n = L->n, .w_base = L->w_base, .b_base = L->b_base,
                     .scale = L->scale, .shift = L->shift, .relu = L->relu, .work = 1};
    uint32_t cyc[3];
    dnn_list_clear(0);
    dnn_list_push(0, &d);
    if (dnn_run(cyc) != 0) { put_s("FAIL accumulator overflow or timeout\n"); finish(0); }
    return cyc[0];
}

static void read_y(const layer_t *L) {
    uint32_t *y = y_words;
    uint32_t n_words = L->n <= 4 ? 1 : L->n <= 8 ? 2 : 3;   // skip lanes that are always 0
    BUF_ADDR = 0;
    for (uint32_t i = 0; i < L->m * L->nt; i++, y += 3) {
        BUF_CMD = 1u << DNN_BUF_CMD_FETCH_Y_SHIFT;
        y[0] = BUF_DATA(0);
        if (n_words > 1) y[1] = BUF_DATA(1);
        if (n_words > 2) y[2] = BUF_DATA(2);
    }
}

// The same layer in C. The weights are stored one output after another, which
// was the fastest plain C order tried (see README).
static inline int8_t requant(const layer_t *L, int32_t acc) {
    int64_t s = acc;
    if (L->relu && s < 0) s = 0;
    s = (s * (int32_t)L->scale + ((int64_t)1 << (L->shift - 1))) >> L->shift;
    return (int8_t)(s > 127 ? 127 : s < -128 ? -128 : s);
}
__attribute__((optimize("O3,unroll-loops")))
static void c_row(const layer_t *L, const int8_t *restrict x, int8_t *restrict y) {
    const int8_t *restrict w = L->w_c;
    uint32_t k_end = L->k;
    for (uint32_t n = 0; n < L->n; n++) {
        int32_t acc = L->bias[n];
        for (uint32_t k = 0; k < k_end; k++) acc += x[k] * w[k];
        w += k_end;
        y[n] = requant(L, acc);
    }
}
static void c_conv(const layer_t *L, const uint8_t *in, const uint16_t *g) {
    uint32_t out_w = L->in_w - 4, out_h = L->in_h - 4;
    int8_t x[152], *y = (int8_t *)y_words;
    for (uint32_t oy = 0; oy < out_h; oy++) {
        const uint8_t *p = in + oy * L->in_w * L->in_c;
        for (uint32_t ox = 0; ox < out_w; ox++, p += L->in_c, y += L->nt * A) {
            for (uint32_t k = 0; k < L->k; k++) x[k] = (int8_t)p[g[k]];
            c_row(L, x, y);
        }
    }
}

// 2x2 max pooling. Input rows are nt*12 bytes per pixel, output n bytes.
static void pool(const layer_t *L, uint8_t *out) {
    uint32_t w = L->in_w - 4, h = L->in_h - 4, px = L->nt * A;
    const int8_t *y = (const int8_t *)y_words;
    for (uint32_t oy = 0; oy < h; oy += 2)
        for (uint32_t ox = 0; ox < w; ox += 2) {
            const int8_t *p = y + (oy * w + ox) * px, *q = p + w * px;
            for (uint32_t c = 0; c < L->n; c++) {
                int8_t a = p[c] > p[c + px] ? p[c] : p[c + px], b = q[c] > q[c + px] ? q[c] : q[c + px];
                *out++ = (uint8_t)(a > b ? a : b);
            }
        }
}

static uint32_t wrong_bytes(const layer_t *L, int image) {
    const int8_t *want = L->y + (uint32_t)image * L->m * L->n, *y = (const int8_t *)y_words;
    uint32_t bad = 0;
    for (uint32_t m = 0; m < L->m; m++, y += L->nt * A)
        for (uint32_t n = 0; n < L->n; n++) bad += y[n] != *want++;
    return bad;
}

// Runs one digit. Returns the digit found; adds wrong bytes per layer to bad[].
static uint32_t lenet(int image, int use_tpu, times_t *t, uint32_t *bad) {
    static uint32_t vec[(MAX_K + 12) / 4];      // fully connected layers' input
    const uint8_t *in = (const uint8_t *)images + image * 784;
    for (int l = 0; l < LAYERS; l++) {
        const layer_t *L = &net[l];
        uint32_t t0 = cycles(), t1, t2, t3, t4;
        if (use_tpu) {
            if (L->conv) send_conv(L, in, gather[l]);
            else dnn_load(0, DNN_BUF_CMD_STORE_X_SHIFT, 0, vec, L->kt, 3);
            t1 = cycles();
            t[l].array += run(L);
            t2 = cycles();
            read_y(L);
            t3 = cycles();
        } else {
            t1 = t0;
            if (L->conv) c_conv(L, in, gather[l]);
            else c_row(L, (const int8_t *)vec, (int8_t *)y_words);
            t2 = t3 = cycles();
        }
        // Next layer's input.
        uint8_t *v = (uint8_t *)vec;
        if (L->conv) {
            pool(L, feat[l]);
            in = feat[l];
            if (l == 1)                                   // flatten: channel, row, column
                for (uint32_t c = 0; c < 16; c++)
                    for (uint32_t i = 0; i < 16; i++) *v++ = in[i * 16 + c];
        } else if (l + 1 < LAYERS) {
            for (uint32_t i = 0; i < (L->n + 3) / 4; i++) vec[i] = y_words[i];
            v += L->n;
        }
        if (l >= 1 && l + 1 < LAYERS)                     // zero the unused lanes
            for (uint32_t i = net[l + 1].k; i < net[l + 1].kt * A; i++) *v++ = 0;
        t4 = cycles();
        t[l].send += t1 - t0; t[l].run += t2 - t1; t[l].read += t3 - t2; t[l].pool += t4 - t3;
        bad[l] += wrong_bytes(L, image);
    }
    const int8_t *y = (const int8_t *)y_words;
    uint32_t best = 0;
    for (uint32_t n = 1; n < 10; n++) if (y[n] > y[best]) best = n;
    return best;
}

static uint32_t total(const times_t *t) { return t->send + t->run + t->read + t->pool; }

int main(void) {
    static uint32_t bad_tpu[LAYERS], bad_c[LAYERS], scratch[LAYERS];
    uint32_t fails = 0, sum_tpu = 0, sum_c = 0, t_load;
    if (dnn_variant() < 0) finish(0);
    put_s("LeNet-5: Athena + chilliTPU against Athena alone\n");
    dnn_set_mode(0, 1);
    dnn_setup(0, 1, 0);
    dnn_setup(1, 0, 0);
    build_gather();
    t_load = cycles();
    load_weights();
    t_load = cycles() - t_load;

    for (int i = 0; i < IMAGES; i++) {
        uint32_t a = lenet(i, 1, tpu_t, bad_tpu);
        uint32_t b = lenet(i, 0, sw_t, bad_c);
        put_kv("digit ", labels[i]); put_kv(": with TPU ", a); put_kv(", in C ", b); put_c('\n');
        fails += a != golden_digit[i] || b != golden_digit[i];
    }
    put_s("average cycles per digit\nlayer | send run (array) read pool = total | in C | wrong bytes TPU, C\n");
    for (int l = 0; l < LAYERS; l++) {
        uint32_t a = total(&tpu_t[l]) / IMAGES, b = total(&sw_t[l]) / IMAGES;
        put_s(net[l].name);
        put_kv(" | ", tpu_t[l].send / IMAGES); put_kv(" ", tpu_t[l].run / IMAGES); put_kv(" (", tpu_t[l].array / IMAGES);
        put_kv(") ", tpu_t[l].read / IMAGES); put_kv(" ", tpu_t[l].pool / IMAGES); put_kv(" = ", a);
        put_kv(" | ", b); put_kv(" | ", bad_tpu[l]); put_kv(" ", bad_c[l]); put_c('\n');
        fails += bad_tpu[l] + bad_c[l];
        sum_tpu += a; sum_c += b;
    }
    put_kv("total with TPU ", sum_tpu); put_kv(", in C ", sum_c);
    put_kv(", speedup x100 ", (uint32_t)((uint64_t)sum_c * 100 / sum_tpu));
    put_kv("; weights sent once: ", t_load); put_c('\n');

    // The check must be able to fail: change one weight word of the first layer.
    uint32_t junk[3] = {0x7F7F7F7Fu, 0x7F7F7F7Fu, 0x7F7F7F7Fu}, caught = 0;
    dnn_load(0, DNN_BUF_CMD_STORE_W_SHIFT, 0, junk, 1, 3);
    lenet(0, 1, sw_t, scratch);
    for (int l = 0; l < LAYERS; l++) caught += scratch[l] != 0;
    put_kv("with one weight word changed, layers that differ: ", caught); put_c('\n');
    fails += caught == 0;
    finish(fails == 0);
}
