#include "KeelTestStart.h"
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>

// Keeps a test process alive when macOS stops the run loop of its main thread.
//
// As soon as a test touches a window or fetches an event, the event queue of macOS hangs on that loop, and every event that comes while
// nobody waits for one stops the innermost loop. In an app this is the loop inside `NSApplication.run()`, which begins again. In a test
// process it is the outermost one, which Swift started for the main actor: when it returns, Swift takes that for the end of the program
// and leaves with the code 0, in the middle of the tests. So a loop of ours begins inside the outermost one before the first test, takes
// every stop and goes on. It ends with the process.
//
// It is C because it has to be asked for when the test bundle is loaded; the first test would be too late.

static int stops = 0;

int keelTestLoopStops(void) { return stops; }

__attribute__((constructor)) static void holdTheMainRunLoop(void) {
    if (strcmp(getprogname(), "swiftpm-testing-helper") != 0) return;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
        for (;;) {
            if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 60, false) == kCFRunLoopRunStopped) stops += 1;
        }
    });
}
