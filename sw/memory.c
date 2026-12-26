// Stress test of external memory with everything around it: random loads and
// stores of every size to external and on-chip memory, atomics, device
// accesses, fences and timer interrupts, under branches that are hard to
// predict. A copy in on-chip memory says what every load must return. The
// external area is four times the D-cache, so lines keep being replaced.
#include "console.h"
#include "dnn_driver.h"
#include "dnn_regs.h"

#define BYTES 2048u
#define PASSES 12000u
#define DEV ((volatile uint32_t *)(DNN_BASEADDR + DNN_BUF_DATA0_ADDR))
#define MTIME    MMIO32(0x0200BFF8u)
#define MTIMECMP MMIO32(0x02004000u)

static volatile uint8_t ext[BYTES] __attribute__((section(".xmem"), aligned(32))) = {1};
static volatile uint32_t irq_word __attribute__((section(".xmem"))) = 0;
static uint8_t copy[BYTES] __attribute__((aligned(4)));
static volatile uint32_t irqs, irq_bad;
static uint32_t errors;

static void expect(uint32_t got, uint32_t want, uint32_t at) {
    if (got == want) return;
    if (errors++ < 8) { put_kv("  wrong at ", at); put_kv(": got ", got); put_kv(" want ", want); put_c('\n'); }
}
__attribute__((interrupt, aligned(4))) static void on_timer(void) {
    if (irq_word != irqs) irq_bad++;
    irqs++;
    irq_word = irqs;
    MTIMECMP = MTIME + 200u + (irqs * 37u) % 211u;
}

#define EXT32(o) (*(volatile uint32_t *)(ext + (o)))
#define EXT16(o) (*(volatile uint16_t *)(ext + (o)))
#define COPY32(o) (*(uint32_t *)(copy + (o)))
#define COPY16(o) (*(uint16_t *)(copy + (o)))

int main(void) {
    uint32_t r = 0x2545F491u, dev = 0;
    for (uint32_t o = 0; o < BYTES; o += 4) { EXT32(o) = o * 0x01010101u; COPY32(o) = o * 0x01010101u; }
    DEV[0] = 0;
    __asm__ volatile("csrw mtvec, %0" :: "r"(on_timer));
    MMIO32(0x02004004u) = 0;
    MTIMECMP = MTIME + 100u;
    __asm__ volatile("csrs mie, %0" :: "r"(1u << 7));
    __asm__ volatile("csrs mstatus, %0" :: "r"(1u << 3));

    for (uint32_t i = 0; i < PASSES; i++) {
        r = r * 1664525u + 1013904223u;
        // Half of the accesses stay in a small area, to hit the store buffer.
        uint32_t a = (r & 0x80u) ? (r >> 9) & (BYTES - 1) : (r >> 9) & 63u, b = (r >> 20) & (BYTES - 1);
        uint32_t wa = a & ~3u, wb = b & ~3u, old;
        if (((r * 3u * (r | 1u)) >> 17) & 1u) {
            uint32_t x = EXT32(wa), y = EXT16(b & ~1u), z = ext[b];
            expect(x, COPY32(wa), wa);
            expect(y, COPY16(b & ~1u), b);
            expect(z, copy[b], b);
        } else {
            EXT32(wa) = r;                COPY32(wa) = r;
            ext[a ^ 5u] = (uint8_t)i;     copy[a ^ 5u] = (uint8_t)i;
            EXT16(b & ~1u) = (uint16_t)r; COPY16(b & ~1u) = (uint16_t)r;
            expect(EXT32(wa), COPY32(wa), wa);
            expect((uint32_t)(int32_t)(int8_t)ext[a ^ 5u], (uint32_t)(int32_t)(int8_t)copy[a ^ 5u], a ^ 5u);
        }
        switch ((r >> 3) & 15u) {
        case 0:
            __asm__ volatile("amoadd.w %0, %1, (%2)" : "=r"(old) : "r"(i), "r"(&EXT32(wb)) : "memory");
            expect(old, COPY32(wb), wb);
            COPY32(wb) += i;
            break;
        case 1: {                               // load-reserved, store-conditional
            uint32_t fail;
            __asm__ volatile("1: lr.w %0, (%2); xor %0, %0, %3; sc.w %1, %0, (%2); bnez %1, 1b"
                             : "=&r"(old), "=&r"(fail) : "r"(&EXT32(wb)), "r"(r) : "memory");
            COPY32(wb) ^= r;
            break;
        }
        case 2:
            DEV[0] = r; dev = r;
            EXT32(wb) = i; COPY32(wb) = i;
            break;
        case 3:
            expect(DEV[0], dev, 0xDDDDu);
            break;
        case 4:
            __asm__ volatile("fence");
            break;
        default: break;
        }
    }
    __asm__ volatile("csrc mstatus, %0" :: "r"(1u << 3));
    for (uint32_t o = 0; o < BYTES; o += 4) expect(EXT32(o), COPY32(o), o);
    put_kv("memory: passes=", PASSES); put_kv(" interrupts=", irqs); put_kv(" errors=", errors + irq_bad); put_c('\n');
    finish(errors == 0 && irq_bad == 0 && irqs > 20);
}
