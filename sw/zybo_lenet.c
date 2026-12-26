// chilliTPU's own board program, unchanged, on Athena instead of the Arm core.
//
// fw/src/main.c is the program that ran two LeNet-5s at once on the Zybo Z7-20
// (chilliTPU results/board/*.log). Its RESULT lines count clock cycles inside
// chilliTPU from START to DONE, so they must equal the board's exactly.
//
// Every layer's input is prepared in advance and pooling is not part of this
// program. sw/lenet.c is the one that classifies a digit from start to finish.
//
// This file only supplies the print function and ends the run.
#include <stdarg.h>
#include "console.h"

static void put_hex(uint32_t v, int digits) {
    while (digits--) put_c("0123456789abcdef"[(v >> (4 * digits)) & 15u]);
}

// The formats main.c uses: %s %d %u %08x.
int fw_print(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    for (; *fmt; fmt++) {
        if (*fmt == '\r') continue;
        if (*fmt != '%') { put_c(*fmt); continue; }
        fmt++;
        if (*fmt == 's') put_s(va_arg(ap, const char *));
        else if (*fmt == 'u') put_u(va_arg(ap, uint32_t));
        else if (*fmt == 'd') {
            int v = va_arg(ap, int);
            if (v < 0) put_c('-');
            put_u(v < 0 ? 0u - (uint32_t)v : (uint32_t)v);
        } else if (fmt[0] == '0' && fmt[1] == '8' && fmt[2] == 'x') { put_hex(va_arg(ap, uint32_t), 8); fmt += 2; }
        else { put_s("\nFAIL unknown print format\n"); finish(0); }
    }
    va_end(ap);
    return 0;
}

#define DNN_HOST_SIM            // makes main.c print through fw_print
#define main zybo_main
#include "main.c"               // from chilliTPU's fw/src
#undef main

int main(void) {
    finish(zybo_main() == 0);
}
