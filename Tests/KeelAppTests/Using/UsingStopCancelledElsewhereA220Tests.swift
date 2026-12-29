import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A220 through the real window: the red notice coming out of the bell and the bell itself for both kinds
/// (position has no stop; remaining stops cover only a part), in English dark and Chinese light.
@Suite("Using the app: a stop that is cancelled outside Keel (A220)", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingStopCancelledElsewhereA220Tests {
    private static func picturesFolder() throws -> URL {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let folder = root.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func setNVDAHolding(_ shares: Decimal, _ user: AppUser) async throws {
        let pos = try #require(user.store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        let updated = try Position(
            id: pos.id, accountId: pos.accountId, contract: pos.contract, quantity: shares, averagePrice: pos.averagePrice,
            marketPrice: pos.marketPrice, previousClose: pos.previousClose, dayPnL: pos.dayPnL, unrealizedPnL: pos.unrealizedPnL, realizedPnL: pos.realizedPnL
        )
        await user.broker.say([.positionsUpdated(
            accountId: pos.accountId, positions: user.store.livePositions.filter { $0.id != pos.id } + [updated]
        )])
        await user.store.flushBrokerEvents()
    }

    private func cancelOutsideKeel(_ order: Order, _ user: AppUser) async throws {
        try await user.broker.cancelOrder(id: order.id, in: order.accountId)
        for _ in 0..<3 { await user.broker.stepTick() }
        await user.store.flushBrokerEvents()
    }

    private func waitForWarning(_ user: AppUser, matching: @escaping @MainActor (StoredNotificationEntry) -> Bool) async {
        let ok = await user.waits {
            user.store.notificationEntries.contains(where: matching)
        }
        #expect(ok, "\(user.store.notificationEntries.prefix(4).map(\.item.title))")
    }

    @Test("Both stop-cancelled-outside-Keel notices appear at the bell capsule and in the bell popover, in English dark and Chinese light", arguments: [
        (AppLanguageChoice.english, AppearanceThemeChoice.dark),
        (.simplifiedChinese, .light),
    ])
    func capsuleAndBellInBothThemes(language: AppLanguageChoice, theme: AppearanceThemeChoice) async throws {
        let folder = try Self.picturesFolder()
        let tag = "\(language == .english ? "en" : "zh")-\(theme.rawValue)"

        try await AppUser.opensKeel(width: 1440, height: 860, settings: KeelSettings(theme: theme, language: language)) { user in
            user.marketMoves = false
            // Keep the workspace quiet before triggering the stop warnings.
            user.store.noticeDesk.hasTipped = true
            await user.settle()

            // 1. Partial stop coverage: NVDA 120 shares with stops of 50 and 70; cancel the 70-share stop outside Keel.
            let original = try #require(user.store.liveOpenOrders.first {
                $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell && $0.status.isWorking
            })
            try await setNVDAHolding(120, user)
            _ = try await user.store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 50, auxPrice: 165
            ))
            let stop70 = try await user.store.placeOrder(BrokerOrderRequest(
                accountId: original.accountId, contract: original.contract, side: .sell, orderType: "STP", quantity: 70, auxPrice: 170
            ))
            await user.store.cancelAndTell(id: original.id)
            for _ in 0..<3 { await user.broker.stepTick() }
            await user.store.flushBrokerEvents()
            await user.settle()

            try await cancelOutsideKeel(stop70, user)
            await waitForWarning(user) { $0.item.order?.news == .stopsCoverPart }
            let expectedPart = language == .english
                ? "NVDA: stops cover 50 of 120"
                : "NVDA \u{7684}\u{6B62}\u{635F}\u{53EA}\u{76D6}\u{4F4F} 50 / 120" // NVDA: stops cover 50 of 120
            #expect(await user.waits { user.capsule?.notice?.title == expectedPart && user.capsule?.notice?.tone == .error })
            await user.settle()
            let partCapsule = try #require(user.capsule)
            for text in user.drawnTexts(in: partCapsule) {
                #expect(!text.isCutOff, "\(text)")
            }
            try user.takesPicture(to: folder.appendingPathComponent("a220-capsule-part-\(tag).png"))

            // 2. Zero stops left: add a stop on AAPL (held 150) and cancel it outside Keel -> "AAPL has no stop"
            //    so the bell holds BOTH kinds side by side without marking the NVDA partial entry over.
            let aaplPos = try #require(user.store.livePositions.first { $0.contract.symbol == "AAPL" && $0.contract.kind == .stock })
            let aaplStop = try await user.store.placeOrder(BrokerOrderRequest(
                accountId: aaplPos.accountId, contract: aaplPos.contract, side: .sell, orderType: "STP",
                quantity: aaplPos.quantity.wholeShares, auxPrice: 205
            ))
            await user.store.flushBrokerEvents()
            try await cancelOutsideKeel(aaplStop, user)
            await waitForWarning(user) { $0.item.order?.news == .leftWithoutStop && $0.item.symbol == "AAPL" }
            let expectedNoStop = language == .english
                ? "AAPL has no stop"
                : "AAPL \u{6CA1}\u{6709}\u{6B62}\u{635F}" // AAPL has no stop
            #expect(await user.waits { user.capsule?.notice?.title == expectedNoStop && user.capsule?.notice?.tone == .error })
            await user.settle()
            let noStopCapsule = try #require(user.capsule)
            for text in user.drawnTexts(in: noStopCapsule) {
                #expect(!text.isCutOff, "\(text)")
            }
            try user.takesPicture(to: folder.appendingPathComponent("a220-capsule-no-stop-\(tag).png"))

            // 3. Open the bell popover: both entries stand red, unread, Needs Action at the top.
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            await user.settle()
            let topTwo = user.store.notificationEntries.prefix(2)
            #expect(topTwo.contains { $0.item.order?.news == .leftWithoutStop && $0.item.sign == .reject && $0.activeNeedsAction })
            #expect(topTwo.contains { $0.item.order?.news == .stopsCoverPart && $0.item.sign == .reject && $0.activeNeedsAction })
            try user.takesPicture(to: folder.appendingPathComponent("a220-bell-both-\(tag).png"))
        }
    }
}
