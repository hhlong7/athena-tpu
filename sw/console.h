// Console and timing for programs on athena_tpu_soc.
#ifndef CONSOLE_H
#define CONSOLE_H
#include <stdint.h>

#define MMIO32(a) (*(volatile uint32_t *)(a))

static void put_c(char c) {
    while (!(MMIO32(0x11000084u) & 1u))
        ;
    MMIO32(0x11000080u) = (uint8_t)c;
}
static void put_s(const char *s) { while (*s) put_c(*s++); }
static void put_u(uint32_t v) {
    char b[10];
    int i = 0;
    do b[i++] = (char)('0' + v % 10u); while (v /= 10u);
    while (i) put_c(b[--i]);
}
__attribute__((unused)) static void put_kv(const char *k, uint32_t v) { put_s(k); put_u(v); }

static inline uint32_t cycles(void) {
    uint32_t c;
    __asm__ volatile("csrr %0, mcycle" : "=r"(c));
    return c;
}
// Ends the simulation. The device store before it has finished by then: device
// stores leave the core in order.
static void finish(int ok) { MMIO32(0x11000040u) = ok ? 1u : 2u; for (;;) ; }
#endif
