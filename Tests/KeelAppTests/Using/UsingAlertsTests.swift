import AppKit
import Testing
@testable import KeelApp

/// Alerts, the bell, Notifications and Settings, used the way a person uses them.
@Suite("Using the app: alerts and settings")
@MainActor
struct UsingAlertsTests {
    @Test("Command-Comma opens Settings in a window of its own, and Esc closes it")
    func commandCommaOpensSettings() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            #expect(await user.nowSees("Open at launch"))
            await user.press(.escape)
            #expect(user.store.auxiliaryWindow("settings") == nil)
        }
    }
}
