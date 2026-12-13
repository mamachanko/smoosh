#import <AppKit/AppKit.h>
#include <fcntl.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

__attribute__((constructor))
static void observeBenchmarkApplication(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"io.github.mamachanko.smoosh"]) return;
        NSString *profile = NSProcessInfo.processInfo.environment[@"SMOOSH_BENCH_PROFILE"];
        if (![profile hasPrefix:@"/private/tmp/smoosh-bench-"]) return;
        NSString *requests = [profile stringByAppendingPathComponent:@"app-keys"];
        NSString *timestamps = [profile stringByAppendingPathComponent:@"app-times"];
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                (void)note;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    int input = open(requests.fileSystemRepresentation, O_RDONLY);
                    if (input < 0) return;
                    int output = open(timestamps.fileSystemRepresentation, O_WRONLY);
                    if (output < 0) { close(input); return; }
                    for (;;) {
                        char request;
                        if (read(input, &request, 1) != 1 || (request != 'r' && request != 'k')) break;
                        dispatch_sync(dispatch_get_main_queue(), ^{
                            NSWindow *window = NSApp.keyWindow;
                            if (request == 'r') {
                                dprintf(output, "%s\n", window == nil ? "unavailable" : "ready");
                                return;
                            }
                            if (window == nil) { dprintf(output, "unavailable\n"); return; }
                            NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:window.windowNumber context:nil characters:@"a"
                                charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:0];
                            uint64_t began = clock_gettime_nsec_np(CLOCK_MONOTONIC);
                            [NSApp sendEvent:event];
                            dprintf(output, "%llu\n", began);
                        });
                    }
                    close(output);
                    close(input);
                });
            }];
    }
}
