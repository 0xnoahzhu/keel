import CoreFoundation
import Foundation
import KeelTestStart
import Testing

/// Without `KeelTestStart` this test ends the process with the code 0, and every other test in it.
@MainActor
struct MainRunLoopTests {
    @Test(
        "A stop of the main run loop does not end the tests",
        .enabled(if: ProcessInfo.processInfo.processName == "swiftpm-testing-helper")
    )
    func stopGoesOn() async throws {
        let before = keelTestLoopStops()
        CFRunLoopStop(CFRunLoopGetMain())
        try await Task.sleep(for: .milliseconds(20))
        #expect(keelTestLoopStops() > before)
    }
}
