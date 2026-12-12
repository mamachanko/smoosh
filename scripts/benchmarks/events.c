#include <CoreGraphics/CoreGraphics.h>
#include <libproc.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static CFDictionaryRef find_window(pid_t pid, CFArrayRef windows) {
    for (CFIndex i = 0; i < CFArrayGetCount(windows); i++) {
        CFDictionaryRef window = CFArrayGetValueAtIndex(windows, i);
        CFNumberRef owner_number = CFDictionaryGetValue(window, kCGWindowOwnerPID);
        int owner;
        if (!owner_number || !CFNumberGetValue(owner_number, kCFNumberIntType, &owner) || owner != pid) continue;
        int layer;
        if (!CFNumberGetValue(CFDictionaryGetValue(window, kCGWindowLayer), kCFNumberIntType, &layer) || layer != 0) continue;
        CGRect bounds;
        if (CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(window, kCGWindowBounds), &bounds) &&
            bounds.size.width > 350 && bounds.size.height > 200) return window;
    }
    return NULL;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "key-access") == 0) {
        return CGPreflightPostEventAccess() ? 0 : 1;
    }
    if (argc != 3) return 2;
    char *end;
    long value = strtol(argv[2], &end, 10);
    if (*end || value <= 1 || value > INT32_MAX) return 2;
    pid_t pid = (pid_t)value;
    if (strcmp(argv[1], "cpu") == 0) {
        struct rusage_info_v2 usage;
        if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) != 0) return 1;
        printf("%llu\n", usage.ri_user_time + usage.ri_system_time);
        return 0;
    }

    // The launcher is the parent of both this tool and the app. Never send
    // events to a terminal session that this benchmark did not start.
    struct proc_bsdinfo process;
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &process, sizeof(process)) != sizeof(process) ||
        process.pbi_ppid != (uint32_t)getppid()) return 2;
    CFArrayRef windows = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!windows) return 1;
    CFDictionaryRef window = find_window(pid, windows);
    if (!window) { CFRelease(windows); return 1; }
    CGRect bounds;
    CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(window, kCGWindowBounds), &bounds);
    if (strcmp(argv[1], "window") == 0) {
        int ident;
        CFNumberGetValue(CFDictionaryGetValue(window, kCGWindowNumber), kCFNumberIntType, &ident);
        printf("%d %.0f %.0f\n", ident, bounds.size.width, bounds.size.height);
    } else if (strcmp(argv[1], "key") == 0) {
        CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0, true);
        CGEventRef up = CGEventCreateKeyboardEvent(NULL, 0, false);
        if (!down || !up) {
            if (down) CFRelease(down);
            if (up) CFRelease(up);
            CFRelease(windows);
            return 1;
        }
        uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC);
        CGEventPostToPid(pid, down);
        CGEventPostToPid(pid, up);
        printf("%llu\n", start);
        CFRelease(down);
        CFRelease(up);
    } else {
        CFRelease(windows);
        return 2;
    }
    CFRelease(windows);
    return 0;
}
