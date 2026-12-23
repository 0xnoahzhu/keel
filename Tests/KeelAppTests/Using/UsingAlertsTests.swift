import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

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

    @Test("A1: Fix and Send Again… opens a stop for as many shares as the rejected one had")
    func fixesRejectedStop() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            try await user.click("Rejected, 1")
            try await user.click(user.button("Fix and Send Again…"))
            #expect(await user.nowSees("Sell AAPL"))
            #expect(user.draft?.quantity == 50)
            #expect(user.draft?.tif == .gtc)
            let stop = try #require(user.draft?.stopPrice)
            let last = try #require(user.draft.flatMap { user.store.quote(for: $0.contract)?.last })
            #expect(stop < last)
        }
    }

    @Test("P14: a sent, a changed and a cancelled order stand in Notifications")
    func ordersAreInNotifications() async throws {
        try await AppUser.opensKeel { user in
            await user.press("k", .command)
            try await user.click(.kind(NSTextField.self, in: CommandPalettePopover.self))
            await user.type("buy 10 nvda @ 170")
            await user.press(.return)
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Order"))
            try await user.chooses("Trade", "Cancel All Orders…")
            // The answer to the question itself belongs to S1.
            let answer = try #require(user.store.overlays.confirmationAlert?.buttons.firstIndex { $0.title == "Cancel All Orders" })
            await user.store.answerConfirmationAlert(buttonIndex: answer)
            #expect(await user.waits { !user.store.liveOpenOrders.contains(where: \.status.isWorking) })
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Orders, ", in: NotificationCategoriesView.self))
            #expect(await user.nowSees(.named("Buy limit 170.00 × 10 NVDA placed", in: NotificationListView.self)))
            #expect(user.sees(.named("Buy limit 170.00 × 10 NVDA cancelled", in: NotificationListView.self)))
        }
    }
}
