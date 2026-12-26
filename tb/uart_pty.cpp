// A virtual serial port for tb_icicle.sv: opens a pseudo-terminal and prints its name.
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <termios.h>
#include <unistd.h>

extern "C" {
int uart_pty_open(void);
int uart_pty_get(void);
void uart_pty_put(int b);
}

static int fd = -1, keep = -1;

int uart_pty_open(void) {
    fd = posix_openpt(O_RDWR | O_NOCTTY);
    if (fd < 0 || grantpt(fd) || unlockpt(fd)) { perror("pty"); return 1; }
    const char *name = ptsname(fd);
    keep = open(name, O_RDWR | O_NOCTTY);       // so that the port survives a reconnect
    struct termios t;
    tcgetattr(keep, &t);
    cfmakeraw(&t);
    tcsetattr(keep, TCSANOW, &t);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    printf("PORT %s\n", name);
    fflush(stdout);
    return 0;
}
int uart_pty_get(void) {
    unsigned char c;
    return read(fd, &c, 1) == 1 ? c : -1;
}
void uart_pty_put(int b) {
    unsigned char c = (unsigned char)b;
    while (write(fd, &c, 1) != 1) usleep(1000);
}
