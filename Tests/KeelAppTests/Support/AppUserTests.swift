import AppKit
import Testing
@testable import KeelApp

/// What `AppUser` promises to the person at this Mac.
@Suite("The user in front of the app")
@MainActor
struct AppUserTests {
    @Test("Nothing appears on the screen, and copying does not touch the clipboard of this Mac")
    func leavesTheMacAlone() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Search symbol or company")
            await user.type("hello")
            #expect(user.keyboardOwner.text == "hello")
            await user.press("a", .command)
            await user.press("c", .command)
            #expect(AppUserStage.clipboard.string(forType: .string) == "hello")
            #expect(NSPasteboard.general.name == AppUserStage.clipboard.name)

            let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let mine = onScreen.filter { $0[kCGWindowOwnerPID as String] as? Int32 == ProcessInfo.processInfo.processIdentifier }
            #expect(mine.isEmpty)
            // The other tests of this process still find that nobody has made a window.
            #expect(AppUserStage.screenIsEmpty)
            #expect(NSApplication.shared.activationPolicy() == .prohibited)
        }
    }

    @Test("What is not there cannot be clicked, and the message says why")
    func saysWhatIsMissing() async throws {
        try await AppUser.opensKeel { user in
            #expect(!user.sees("Confirm"))
            await #expect(throws: AppUserCannot.self) { try await user.click("No Such Button") }
        }
    }
}
