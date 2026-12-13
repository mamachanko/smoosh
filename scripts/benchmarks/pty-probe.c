#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define BURSTS 512
#define LINES_PER_BURST 512
#define LINE_BYTES 80
#define SCROLL_TICKS 240

static void fail(const char *message) {
    fprintf(stderr, "Smoosh benchmark PTY: %s\n", message);
    exit(EXIT_FAILURE);
}

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC); }

static void write_all(const void *buffer, size_t count) {
    const char *position = buffer;
    while (count != 0) {
        ssize_t written = write(STDOUT_FILENO, position, count);
        if (written == -1 && errno == EINTR) continue;
        if (written <= 0) fail("PTY write failed");
        position += written;
        count -= (size_t)written;
    }
}

static int read_byte(int fd, uint64_t deadline) {
    for (;;) {
        uint64_t time = now();
        if (time >= deadline) return -1;
        struct pollfd descriptor = { .fd = fd, .events = POLLIN };
        int remaining = (int)((deadline - time + 999999) / 1000000);
        int status = poll(&descriptor, 1, remaining);
        if (status == -1 && errno == EINTR) continue;
        char byte;
        if (status > 0 && read(fd, &byte, 1) == 1) return byte;
        return -1;
    }
}

static uint64_t barrier(void) {
    static const char query[] = "\033[2;7H\033[6n";
    static const char reply[] = "\033[2;7R";
    write_all(query, sizeof(query) - 1);
    uint64_t deadline = now() + 5000000000;
    for (size_t i = 0; i < sizeof(reply) - 1; i++) {
        if (read_byte(STDIN_FILENO, deadline) != reply[i]) fail("incorrect cursor report");
    }
    return now();
}

static void fill_lines(char *buffer, int count) {
    // Fixed-width ASCII and SGR changes. Each line differs from its neighbors.
    for (int line = 0; line < count; line++) {
        char *row = buffer + line * LINE_BYTES;
        int prefix = snprintf(row, LINE_BYTES, "\033[3%dm%04d ", 1 + line % 6, line);
        memset(row + prefix, 'a' + line % 26, LINE_BYTES - (size_t)prefix);
        memcpy(row + LINE_BYTES - 6, "\033[0m\r\n", 6);
    }
}

int main(void) {
    const char *directory = getenv("SMOOSH_BENCH_PROFILE");
    if (!directory || chdir(directory) != 0 || !isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO)) {
        fail("this fixture requires a disposable benchmark PTY");
    }
    struct termios mode;
    if (tcgetattr(STDIN_FILENO, &mode) != 0) fail("could not read PTY settings");
    cfmakeraw(&mode);
    if (tcsetattr(STDIN_FILENO, TCSANOW, &mode) != 0) fail("could not put PTY in raw mode");
    int control = open("control", O_RDONLY);
    FILE *report = fopen("report", "w");
    if (control < 0 || !report || setvbuf(report, NULL, _IOLBF, 0) != 0) fail("could not open runner pipes");

    uint64_t ready = barrier();
    fprintf(report, "ready %llu\n", ready);
    if (read_byte(control, now() + 10000000000) != 'r') fail("unexpected grid command");
    struct winsize size;
    if (ioctl(STDIN_FILENO, TIOCGWINSZ, &size) != 0) fail("could not query the PTY grid");
    fprintf(report, "grid %u %u\n", size.ws_col, size.ws_row);

    for (;;) {
        int action = read_byte(control, now() + 10000000000);
        if (action == 't') break;
        if (action != 'k') fail("unexpected input command");
        int key = read_byte(STDIN_FILENO, now() + 1000000000);
        fprintf(report, "key %llu\n", key == 'a' ? now() : 0);
    }

    char burst[LINES_PER_BURST * LINE_BYTES];
    fill_lines(burst, LINES_PER_BURST);
    uint64_t cpu_start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID);
    uint64_t start = now();
    for (int i = 0; i < BURSTS; i++) write_all(burst, sizeof(burst));
    uint64_t finished_writing = now();
    uint64_t cpu_used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu_start;
    uint64_t end = barrier();
    fprintf(report, "throughput %llu %llu %llu %zu\n", end - start, finished_writing - start,
            cpu_used, sizeof(burst) * BURSTS);

    if (read_byte(control, now() + 60000000000) != 's') fail("unexpected scroll command");
    uint64_t scroll_start = now();
    for (int i = 0; i < SCROLL_TICKS; i++) {
        write_all(burst + i * LINE_BYTES, LINE_BYTES);
        uint64_t next = scroll_start + (uint64_t)(i + 1) * 1000000000 / 120;
        uint64_t current = now();
        if (next > current) {
            struct timespec delay = { .tv_nsec = (long)(next - current) };
            nanosleep(&delay, NULL);
        }
    }
    uint64_t scroll_end = barrier();
    fprintf(report, "scroll %llu %llu %d\n", scroll_start, scroll_end, SCROLL_TICKS);

    // Keep the terminal alive so its only idle work is its usual event loop.
    if (read_byte(control, now() + 30000000000) != 'q') fail("unexpected exit command");
    return EXIT_SUCCESS;
}
