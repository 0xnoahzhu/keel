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

    @Test("Selected text of a field that is pulled at begins no drag of the system, which would wait for the real mouse", .timeLimit(.minutes(2)))
    func selectedTextIsNotDragged() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.type("181")
            await user.press("a", .command)
            let editor = try #require(user.window.firstResponder as? NSTextView)
            let onScreen = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
            let text = user.window.convertPoint(fromScreen: CGPoint(x: onScreen.midX, y: onScreen.midY))
            let before = AppUserStage.refusedDrags
            // The hand rests on the text before it pulls: that is what takes hold of it.
            try await user.holdMouse(on: .at(text.x, user.window.frame.height - text.y))
            try await Task.sleep(for: .milliseconds(700))
            await user.dragPointer(by: CGVector(dx: 30, dy: 0))
            await user.letGo()
            #expect(AppUserStage.refusedDrags > before)
            #expect(try await user.text(of: .named("Limit price", in: OrderFormView.self)) == "181")
            await user.press("a", .command)
            await user.type("182")
            #expect(user.draft?.limitPrice == 182)
        }
    }
}
