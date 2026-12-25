#ifndef KEEL_TEST_START_H
#define KEEL_TEST_START_H

/// How often macOS stopped the run loop of the main thread and the tests went on (`KeelTestStart.c` says why that is needed).
int keelTestLoopStops(void);

#endif
