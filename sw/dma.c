// Random matrix multiplies through the DMA engine, each checked against the same
// arithmetic in C, while Athena keeps loading and storing in the same external
// memory. Y is read before each job, so that old copies of it are in the data cache.
// Athena learns that a job is done in three ways, in turn: from STATUS, from the
// interrupt, and by reading a chilliTPU register, which waits for the engine.
// Then random copies from memory to memory through chilliTPU's Y buffer, with long
// rows, strides of every kind and page crossings.
#include <stddef.h>
#include "tpu_job.h"
#include "dnn_driver.h"

#define JOBS 48u
#define COPIES 40u
#define COPY_WORDS 1200u
#define ARENA 12288u
#define SHARED 1024u
#define MAX_M 20u
#define MAX_KN 36u
#define GUARD 0x5A

static volatile int8_t arena[ARENA] __attribute__((section(".xmem"), aligned(4096))) = {1};
static volatile uint32_t shared[SHARED / 4] __attribute__((section(".xmem"))) = {1};
static tpu_cmd_t list[2u * TPU_GEMM_COMMANDS + 4u] __attribute__((section(".xmem"))) = {{{1}}};
static volatile uint32_t copied[COPY_WORDS + 2u] __attribute__((section(".xmem"))) = {1};
static uint32_t shared_copy[SHARED / 4];
static int8_t want[MAX_M * MAX_KN], x_copy[MAX_M * MAX_KN], w_copy[MAX_KN * MAX_KN];
static int32_t bias_copy[MAX_KN];
static volatile uint32_t irqs;
static uint32_t seed = 0x1234567u, errors;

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
static uint32_t rnd(uint32_t n) {       // 0 to n-1
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
    return (seed >> 3) % n;
}
static uint32_t up12(uint32_t v) { return (v + 11u) / 12u * 12u; }

static void check(const char *what, uint32_t got, uint32_t wanted, uint32_t job) {
    if (got == wanted) return;
    if (errors++ < 10) { put_s("  "); put_s(what); put_kv(" job ", job); put_kv(": got ", got); put_kv(" want ", wanted); put_c('\n'); }
}
__attribute__((interrupt, aligned(4))) static void on_done(void) {
    DMA_CONTROL = 2u;                   // clear done, interrupt off
    irqs++;
}

// The memory traffic of Athena during a job.
static void traffic(uint32_t n, uint32_t job) {
    while (n--) {
        uint32_t i = rnd(SHARED / 4);
        if (seed & 4u) { shared[i] = seed; shared_copy[i] = seed; }
        else check("shared memory", shared[i], shared_copy[i], job);
    }
}
static void golden(const tpu_gemm_t *g) {
    for (uint32_t m = 0; m < g->m; m++)
        for (uint32_t n = 0; n < g->n; n++) {
            int32_t acc = bias_copy[n];
            for (uint32_t k = 0; k < g->k; k++) acc += x_copy[m * g->k + k] * w_copy[k * g->n + n];
            int64_t s = g->relu && acc < 0 ? 0 : acc;
            s *= (int64_t)g->scale;
            if (g->shift) s = (s + ((int64_t)1 << (g->shift - 1))) >> g->shift;
            want[m * g->n + n] = (int8_t)(s > 127 ? 127 : s < -128 ? -128 : s);
        }
}
static uint32_t wrong(const tpu_gemm_t *g) {
    uint32_t bad = 0;
    for (uint32_t m = 0; m < g->m; m++)
        for (uint32_t n = 0; n < g->n; n++) bad += g->y[m * up12(g->n) + n] != want[m * g->n + n];
    return bad;
}

static uint32_t copies(void) {
    volatile uint32_t *from = (volatile uint32_t *)arena;
    uint32_t moved = 0;
    for (uint32_t i = 0; i < ARENA / 4; i++) from[i] = i * 0x9E3779B9u;
    for (uint32_t c = 0; c < COPIES; c++) {
        uint32_t words, rows, repeats, row_step, repeat_step, start;    // in words
        do {
            words = 1u + rnd(c % 4u ? 40 : 600); rows = 1u + rnd(8); repeats = 1u + rnd(4);
            row_step = rnd(4) ? words + rnd(5) : rnd(600); repeat_step = rnd(700);
            start = rnd(ARENA / 4);
        } while (words * rows * repeats % 3u || words * rows * repeats > COPY_WORDS ||
                 start + (repeats - 1u) * repeat_step + (rows - 1u) * row_step + words > ARENA / 4);
        uint32_t total = words * rows * repeats, buf = rnd(4096u - total / 3u), bad = 0, i = 1;
        for (uint32_t j = 0; j < total + 2u; j++) copied[j] = 0x5A5A5A5Au;
        tpu_cmd_t *l = tpu_load(list, DNN_BUF_CMD_STORE_Y_SHIFT, buf, from + start, words, rows, 4u * row_step, repeats, 4u * repeat_step);
        l = tpu_store(l, buf, copied + 1, total / 3u);
        tpu_end(l);
        tpu_start(list);
        while (!(DMA_STATUS & DMA_DONE)) traffic(4, 100u + c);
        for (uint32_t p = 0; p < repeats; p++)
            for (uint32_t r = 0; r < rows; r++)
                for (uint32_t w = 0; w < words; w++)
                    bad += copied[i++] != (start + p * repeat_step + r * row_step + w) * 0x9E3779B9u;
        bad += (copied[0] != 0x5A5A5A5Au) + (copied[total + 1u] != 0x5A5A5A5Au);
        check("wrong words in a copy", bad, 0, 100u + c);
        moved += total;
    }
    return moved;
}

int main(void) {
    uint32_t how_many[3] = {0, 0, 0}, busy_seen = 0, macs = 0, t = cycles();
    tpu_gemm_t g = {0};

    if (dnn_variant() < 0) finish(0);
    dnn_set_mode(0, 1);
    dnn_setup(0, 1, 0);
    dnn_setup(1, 0, 0);
    __asm__ volatile("csrw mtvec, %0" :: "r"(on_done));
    __asm__ volatile("csrs mie, %0" :: "r"(1u << 11));
    __asm__ volatile("csrs mstatus, %0" :: "r"(1u << 3));
    for (uint32_t i = 0; i < SHARED / 4; i++) shared[i] = shared_copy[i] = i;

    for (uint32_t job = 0; job < JOBS; job++) {
        // Every third job keeps W and bias of the one before.
        int keep = job % 3u == 2u;
        g.m = 1u + rnd(MAX_M);
        if (!keep) {
            g.k = 1u + rnd(MAX_KN);
            g.n = 1u + rnd(MAX_KN);
            g.w_row = up12(g.n) + 4u * rnd(4);
            g.w_buf = rnd(200);
            g.bias_buf = rnd(100);
        }
        g.x_row = up12(g.k) + 4u * rnd(4);
        g.x_buf = rnd(200);
        g.y_buf = rnd(200);
        g.scale = 1u + rnd(400);
        g.shift = 8u + rnd(10);
        g.relu = rnd(2);

        // Places in the arena, one after another with random gaps; Y is last and is
        // surrounded by guard bytes.
        uint32_t at = 4u * rnd(300);
        g.x = arena + at; at += g.m * g.x_row + 4u * rnd(40);
        volatile int8_t *w = arena + at; at += up12(g.k) * g.w_row + 4u * rnd(40);
        volatile int32_t *b = (volatile int32_t *)(arena + at); at += 4u * up12(g.n) + 4u * rnd(40);
        g.y = arena + at + 4u;
        uint32_t y_bytes = g.m * up12(g.n);
        if (at + y_bytes + 8u > ARENA) { put_s("arena too small\n"); finish(0); }
        g.w = keep ? 0 : w;
        g.bias = b;

        for (uint32_t m = 0; m < g.m; m++)
            for (uint32_t k = 0; k < g.x_row; k++) {
                int8_t v = (int8_t)rnd(256);
                if (k < g.k) x_copy[m * g.k + k] = v;
                ((volatile int8_t *)g.x)[m * g.x_row + k] = k < g.k ? v : k < up12(g.k) ? 0 : v;
            }
        if (!keep) {
            for (uint32_t k = 0; k < up12(g.k); k++)
                for (uint32_t n = 0; n < g.w_row; n++) {
                    int8_t v = (int8_t)rnd(256);
                    if (k < g.k && n < g.n) w_copy[k * g.n + n] = v;
                    else if (n < up12(g.n)) v = 0;
                    w[k * g.w_row + n] = v;
                }
            for (uint32_t n = 0; n < up12(g.n); n++) {
                int32_t v = n < g.n ? (int32_t)rnd(20000) - 10000 : 0;
                if (n < g.n) bias_copy[n] = v;
                b[n] = v;
            }
        }
        for (uint32_t i = 0; i < y_bytes + 8u; i++) g.y[(int32_t)i - 4] = GUARD;
        golden(&g);
        uint32_t old = 0;
        for (uint32_t i = 0; i < y_bytes; i += 4) old += (uint32_t)(g.y[i] != GUARD);
        check("Y before the job", old, 0, job);

        uint32_t how = job % 4u == 3u ? 2u : job % 2u, seen = irqs, status;
        tpu_end(tpu_gemm(list, &g));
        DMA_CONTROL = 2u | (how == 1u);
        tpu_start(list);
        busy_seen += DMA_STATUS & DMA_BUSY;
        if (how == 0) {
            while (!(DMA_STATUS & DMA_DONE)) traffic(8, job);
        } else if (how == 1u) {
            while (irqs == seen) traffic(8, job);
        } else {
            traffic(rnd(60), job);
            check("chilliTPU version", (uint32_t)dnn_variant(), DNN_VARIANT_OURS, job);
        }
        status = DMA_STATUS;
        check("status", status, how == 1u ? 0 : DMA_DONE, job);
        check("wrong bytes", wrong(&g), 0, job);
        uint32_t guards = 0;
        for (uint32_t i = 0; i < 4u; i++) guards += (g.y[(int32_t)i - 4] != GUARD) + (g.y[y_bytes + i] != GUARD);
        check("guard bytes", guards, 0, job);
        how_many[how]++;
        macs += g.m * g.k * g.n;
    }
    traffic(500, JOBS);

    // The check must be able to fail: 12 rows whose first bytes differ from those the
    // C code used. W and bias are still in chilliTPU, and little is clipped.
    g.m = 12; g.x = arena; g.x_row = up12(g.k); g.y = arena + 8192; g.w = 0;
    g.scale = 1; g.shift = 7; g.relu = 0;
    for (uint32_t i = 0; i < g.m * g.x_row; i++) {
        uint32_t m = i / g.x_row, k = i % g.x_row;
        int8_t v = (int8_t)rnd(256);
        if (k < g.k) x_copy[m * g.k + k] = v;
        arena[i] = k == 0 ? v ^ 0x7F : k < g.k ? v : 0;
    }
    golden(&g);
    tpu_end(tpu_gemm(list, &g));
    tpu_start(list);
    tpu_wait();
    uint32_t changed = wrong(&g);
    check("changed input goes unnoticed", changed == 0, 0, JOBS);
    for (uint32_t m = 0; m < g.m; m++) x_copy[m * g.k] ^= 0x7F;
    golden(&g);
    check("wrong bytes with the same change in C", wrong(&g), 0, JOBS);

    uint32_t moved = copies();

    // A command that does not exist ends the job and says so; empty moves do nothing.
    tpu_cmd_t *c = tpu_load(list, DNN_BUF_CMD_STORE_X_SHIFT, 0, arena, 3, 0, 12, 1, 0);
    c = tpu_store(c, 0, arena, 0);
    c->w[0] = 9u;
    tpu_start(list);
    check("status after a bad command", tpu_wait(), DMA_DONE | DMA_BAD_COMMAND, JOBS + 1u);

    put_kv("dma: ", JOBS); put_kv(" jobs (", how_many[0]); put_kv(" polled, ", how_many[1]); put_kv(" by interrupt, ", how_many[2]);
    put_kv(" by a waiting read), ", macs); put_kv(" MACs, errors ", errors); put_c('\n');
    put_kv("with one input byte per row changed, wrong bytes: ", changed); put_c('\n');
    put_kv("copies: ", COPIES); put_kv(", ", moved); put_s(" words\n");
    put_kv("words: engine read ", DMA_READS); put_kv(" wrote ", DMA_WRITES); put_kv(", Athena read ", DMA_CPU_READS);
    put_kv(" wrote ", DMA_CPU_WRITES); put_kv("; Athena waited ", DMA_CPU_WAIT); put_kv(" of ", cycles() - t); put_s(" cycles\n");
    check("jobs seen busy", busy_seen, JOBS, 0);
    finish(errors == 0);
}
