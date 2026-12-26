// Ordering test on the real AXI bus. BUF_DATA0..11 are plain read/write
// registers, so they serve as device words that software can check.
//
// Each pass takes a hard-to-predict branch that resolves late, so device loads
// start on the wrong path and are cancelled while the bus is busy. The right
// path then stores to the device and to memory. Timer interrupts arrive at
// changing intervals throughout. Every load must see the stores before it.
#include "console.h"
#include "dnn_driver.h"
#include "dnn_regs.h"

#define DEV ((volatile uint32_t *)(DNN_BASEADDR + DNN_BUF_DATA0_ADDR))
#define MTIME    MMIO32(0x0200BFF8u)
#define MTIMECMP MMIO32(0x02004000u)
#define PASSES 3000u

static volatile uint32_t ram[12];
static uint32_t want[12], want_ram[12];
static volatile uint32_t irqs, irq_bad;
static uint32_t errors;

static void expect(uint32_t got, uint32_t exp, const char *what) {
    if (got == exp) return;
    if (errors++ < 8) { put_s("  wrong: "); put_s(what); put_kv(" got ", got); put_kv(" want ", exp); put_c('\n'); }
}

__attribute__((interrupt, aligned(4))) static void on_timer(void) {
    irqs++;
    // BUF_DATA11 belongs to the handler: a device store and load inside it.
    DEV[11] = irqs;
    if (DEV[11] != irqs) irq_bad++;
    MTIMECMP = MTIME + 150u + (irqs * 37u) % 211u;
}

int main(void) {
    uint32_t r = 0x1D872B41u, loads = 0;
    if (dnn_variant() < 0) finish(0);
    for (int i = 0; i < 12; i++) { DEV[i] = 0; ram[i] = 0; }
    for (uint32_t a = 0; a < 16; a++) dnn_fill_y(0, a, 1, 0x01010101u * a);
    for (int i = 0; i < 11; i++) { DEV[i] = 0; want[i] = 0; }

    __asm__ volatile("csrw mtvec, %0" :: "r"(on_timer));
    MMIO32(0x02004004u) = 0;
    MTIMECMP = MTIME + 100u;
    __asm__ volatile("csrs mie, %0" :: "r"(1u << 7));
    __asm__ volatile("csrs mstatus, %0" :: "r"(1u << 3));

    for (uint32_t i = 0; i < PASSES; i++) {
        r = r * 1664525u + 1013904223u;
        uint32_t a = (r >> 8) & 7u, b = (r >> 20) & 7u;
        // Two multiplies make the branch resolve after the load addresses are
        // known, so a wrongly predicted load is already on the bus.
        if (((r * 3u * (r | 1u)) >> 17) & 1u) {
            uint32_t da = DEV[a], db = DEV[b];
            expect(da, want[a], "device word");
            expect(db, want[b], "device word");
            loads += 2;
        } else {
            DEV[a] = r;          want[a] = r;
            ram[b] = ~r;         want_ram[b] = ~r;
            ram[a] = i;          want_ram[a] = i;
            expect(DEV[a], want[a], "device word after store");
            expect(ram[b], want_ram[b], "memory word after store");
        }
        if ((r & 0x70u) == 0) {             // atomic: a read and a write on the bus
            uint32_t old;
            __asm__ volatile("amoadd.w %0, %1, (%2)" : "=r"(old) : "r"(i), "r"(&DEV[b]) : "memory");
            expect(old, want[b], "atomic old value");
            want[b] += i;
        }
        if ((r & 0x700u) == 0) {            // FETCH_Y holds its response until the data is in
            uint32_t w[3], y = (r >> 12) & 15u;
            dnn_fetch_y(0, y, w);
            for (int j = 0; j < 3; j++) { expect(w[j], 0x01010101u * y, "fetched Y"); want[j] = w[j]; }
        }
        if ((r & 0x7000u) == 0) {           // the TPU ignores stores narrower than a word
            ((volatile uint8_t *)&DEV[a])[1] = 0xEE;
            expect(DEV[a], want[a], "device word after byte store");
        }
    }
    __asm__ volatile("csrc mstatus, %0" :: "r"(1u << 3));
    for (int i = 0; i < 11; i++) { expect(DEV[i], want[i], "final device word"); expect(ram[i], want_ram[i], "final memory word"); }
    expect(MMIO32(DNN_BASEADDR + 0xFFCu), 0, "unmapped TPU address");

    put_kv("ordering: passes=", PASSES); put_kv(" branch loads=", loads); put_kv(" interrupts=", irqs);
    put_kv(" errors=", errors + irq_bad); put_c('\n');
    finish(errors == 0 && irq_bad == 0 && irqs > 20);
}
