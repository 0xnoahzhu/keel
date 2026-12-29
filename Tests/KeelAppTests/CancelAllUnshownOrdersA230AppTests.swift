import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Step A230 UI tests: Cancel All confirmation in the real window with unshown open orders, re-asking on arrival, R5 keys, VoiceOver, and light/dark pictures.
@Suite("A230: Cancel All alert with unshown orders in the window")
@MainActor
struct CancelAllUnshownOrdersA230AppTests {
    @Test("Real window shows unshown orders in Cancel All, never in Orders table, keeps R5 safety, reads aloud, and asks again on arrival")
    func realWindowCancelAllWithUnshownOrders() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let es = UnshownOrder(
                permId: 900_001, accountId: account, symbol: "ES", localSymbol: "ESH7", currency: "USD",
                contractKind: .future, side: .buy, totalQuantity: 1, clientId: 0, orderId: 0
            )
            let fx = UnshownOrder(
                permId: 900_002, accountId: account, symbol: "EUR", localSymbol: "EUR.USD", currency: "USD",
                contractKind: .forex, side: .sell, totalQuantity: 20_000, clientId: 7, orderId: 12
            )
            let cash = UnshownOrder(
                permId: 900_003, accountId: account, symbol: "AAPL", currency: "USD",
                contractKind: .stock, side: .buy, cashQuantity: 5_000, clientId: 0, orderId: 0
            )

            await user.broker.say([.unshownOrdersUpdated(accountId: account, orders: [es, fx])])
            #expect(await user.waits { user.store.liveUnshownOpenOrders.count == 2 })

            // Switch to Portfolio -> Orders: neither ES nor EUR.USD appears as a normal row.
            user.store.selectPortfolioTab(.orders)
            #expect(await user.waits { user.store.portfolioState.activeTab == .orders })
            let ordersTab = await user.store.portfolioViewModel().ordersTab
            #expect(!ordersTab.workingRows.contains { $0.underlyingSymbol == "ES" || $0.underlyingSymbol == "EUR" || $0.underlyingSymbol == "EUR.USD" })

            // Open Cancel All via menu bar.
            try await user.chooses("Trade", "Cancel All Orders…")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            let alertView = try #require(user.controller.questionForKeys)
            #expect(!alertView.hasDefaultReturnButton, "R5: irreversible Cancel All alert must never have a default Return button")
            let expectedLine = "Also cancels 2 orders that Keel does not show: ES futures buy 1, EUR.USD sell 20,000."
            #expect(alertView.overlay.message.contains(expectedLine), "\(alertView.overlay.message)")
            let spoken = try #require(alertView.accessibilityValue() as? String)
            #expect(spoken.contains(expectedLine), "VoiceOver must read the unshown-orders line: \(spoken)")

            // Pressing Return must do nothing (R5).
            await user.press(.return)
            #expect(user.sees(.kind(KeelConfirmationAlertView.self)))
            #expect(!user.store.liveOpenOrders.isEmpty)

            // Another unshown order arrives while the alert is open -> real click on Cancel All Orders cancels nothing and re-asks.
            let firstId = alertView.overlay.id
            await user.broker.say([.unshownOrdersUpdated(accountId: account, orders: [es, fx, cash])])
            #expect(await user.waits { user.store.liveUnshownOpenOrders.count == 3 })
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.overlays.confirmationAlert?.id != firstId })
            let reasked = try #require(user.controller.questionForKeys)
            #expect(reasked.overlay.kind == .cancelAllOrders)
            #expect(reasked.overlay.message.contains("AAPL buy $5,000"), "\(reasked.overlay.message)")
            #expect(!user.store.liveOpenOrders.isEmpty)

            // Clicking Cancel All Orders again with no further change cancels the working orders.
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { user.store.liveOpenOrders.isEmpty })
        }
    }

    @Test("Cancel All alert with unshown orders renders cleanly in Light and Dark (EN & ZH)")
    func rendersCancelAllUnshownAlertLightAndDark() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let picturesDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)

        let unshown = [
            UnshownOrder(permId: 1, accountId: "DU0000000", symbol: "ES", currency: "USD", contractKind: .future, side: .buy, totalQuantity: 1),
            UnshownOrder(permId: 2, accountId: "DU0000000", symbol: "EUR", currency: "USD", contractKind: .forex, side: .sell, totalQuantity: 20_000),
            UnshownOrder(permId: 3, accountId: "DU0000000", symbol: "AAPL", currency: "USD", contractKind: .stock, side: .buy, cashQuantity: 5_000)
        ]

        for (tag, loc, sampleOrders) in [
            ("en", Localizer.english, ["Buy limit 180.00 \u{00D7} 100 NVDA", "Sell stop 220.00 \u{00D7} 50 AAPL"]),
            // "Buy limit 180.00 x 100 NVDA", "Sell stop 220.00 x 50 AAPL"
            ("zh", Localizer(language: .simplifiedChinese), ["\u{4E70}\u{5165}\u{9650}\u{4EF7} 180.00 \u{00D7} 100 NVDA", "\u{5356}\u{51FA}\u{6B62}\u{635F} 220.00 \u{00D7} 50 AAPL"])
        ] {
            let overlay = CancelOrderAlerts.all(
                count: sampleOrders.count,
                orders: sampleOrders,
                unshown: unshown.map { CancelOrderAlerts.unshownLabel(for: $0, localizer: loc) },
                unshownCount: unshown.count,
                localizer: loc
            )
            let view = KeelConfirmationAlertView(overlay: overlay, theme: .default)
            let rendered = try OffscreenRenderer.renderLightAndDark(
                view: view,
                size: CGSize(width: 420, height: 420),
                to: picturesDir,
                name: "a230-cancel-all-unshown-\(tag)"
            )
            #expect(rendered.lightMetrics.distinctQuantizedColors > 10)
            #expect(rendered.darkMetrics.distinctQuantizedColors > 10)
            #expect(rendered.lightMetrics.meanBrightness > rendered.darkMetrics.meanBrightness)
        }
    }
}
