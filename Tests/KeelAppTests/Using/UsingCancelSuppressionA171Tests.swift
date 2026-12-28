import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A171: the check box `Do not ask again today` in the question before one order is cancelled: what ticks it, what keeps it, what
/// forgets it, and what Keel says while it does not ask.
@Suite("Using the app: A171 Do not ask again today", .serialized)
@MainActor
struct UsingCancelSuppressionA171Tests {
    /// The orders of which the question has nothing more to say: only for them there is a tick.
    private func drawnOrders(_ user: AppUser) -> [String] {
        user.controller.portfolioPageViewController.tableView.portfolioViewModel.ordersTab.workingRows.map(\.orderId).filter { id in
            user.store.liveOpenOrders.first { $0.id == id }.map { user.store.warningBeforeCancel(of: $0) == .none } ?? false
        }
    }

    private func opensOrders(login: [AccountNumber] = [], _ work: @MainActor (AppUser) async throws -> Void) async throws {
        try await AppUser.opensKeel(login: login) { user in
            user.marketMoves = false
            for (index, symbol) in ["NVDA", "AAPL", "MSFT", "NVDA", "AAPL"].enumerated() {
                let contract = try #require(user.store.effectivePositions.first { $0.contract.symbol == symbol }?.contract)
                _ = try await user.store.placeOrder(
                    BrokerOrderRequest(contract: contract, side: .buy, orderType: "LMT", quantity: 10 + index, limitPrice: 20, tif: .gtc)
                )
            }
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            try await work(user)
        }
    }

    /// Chooses the order and presses Delete.
    private func pressesDelete(on id: String, _ user: AppUser) async {
        user.store.setSelection(.order(id: id))
        await user.settle()
        user.clock.advance(by: .milliseconds(650))
        await user.press(.delete)
    }

    private func isTicked(_ user: AppUser) -> Bool? { user.store.overlays.confirmationAlert?.isSuppressionChecked }

    /// Both what the store holds and what the check box shows.
    private func expectsTick(
        _ isOn: Bool, _ words: String, _ user: AppUser, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        await user.settle()
        #expect(isTicked(user) == isOn, "\(words)", sourceLocation: sourceLocation)
        let view = try #require(user.controller.questionForKeys, sourceLocation: sourceLocation)
        #expect(view.overlay.isSuppressionChecked == isOn, "\(words), as drawn", sourceLocation: sourceLocation)
    }

    private func tabsToCheckbox(_ user: AppUser) async {
        for _ in 0..<6 where !(user.window.firstResponder is KeelCheckbox) { await user.press(.tab) }
        #expect(user.window.firstResponder is KeelCheckbox, "Tab must reach the check box")
    }

    private func brokerAnswers(_ user: AppUser, gone id: String) async throws {
        await user.broker.stepTick()
        try #require(await user.waits { !user.store.liveOpenOrders.contains { $0.id == id && $0.status.isWorking } })
        await user.settle()
    }

    private func restsByHand(_ user: AppUser) async throws {
        let id = drawnOrders(user)[0]
        await pressesDelete(on: id, user)
        try await user.click(.kind(KeelCheckbox.self))
        try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
        #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
        try #require(user.store.isCancelAlertResting, "Cancel Order with the tick must be remembered")
        try await brokerAnswers(user, gone: id)
    }

    @Test("The tick is set by pointer and by keyboard and stays through prices, language and light or dark; Keep Order and Escape remember nothing")
    func tick() async throws {
        try await opensOrders { user in
            let id = drawnOrders(user)[0]
            await pressesDelete(on: id, user)
            try await expectsTick(false, "The question begins without a tick", user)
            try await user.click(.kind(KeelCheckbox.self))
            try await expectsTick(true, "Clicked", user)

            for _ in 0..<4 { await user.marketMovesOnce() }
            try await expectsTick(true, "After new prices", user)
            try await user.store.setLanguage(.simplifiedChinese)
            try await expectsTick(true, "In Chinese", user)
            try await user.store.setTheme(.dark)
            try await expectsTick(true, "In the dark", user)
            try await user.store.setLanguage(.english)
            try await user.store.setTheme(.light)
            try await expectsTick(true, "In English and light again", user)

            // The keyboard takes it away and sets it again.
            await tabsToCheckbox(user)
            await user.press(.space)
            try await expectsTick(false, "Space", user)
            await user.press(.space)
            try await expectsTick(true, "Space again", user)

            try await user.click(.named("Keep Order", in: KeelConfirmationAlertView.self))
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            #expect(!user.store.isCancelAlertResting, "Keep Order remembers nothing")

            await pressesDelete(on: id, user)
            try await expectsTick(false, "The next question begins without a tick", user)
            await tabsToCheckbox(user)
            await user.press(.space)
            try await expectsTick(true, "Space in the next question", user)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            #expect(!user.store.isCancelAlertResting, "Escape remembers nothing")

            await pressesDelete(on: id, user)
            try await expectsTick(false, "And the one after it", user)
            try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
            #expect(!user.store.isCancelAlertResting, "Without the tick Cancel Order remembers nothing")
            try await brokerAnswers(user, gone: id)
        }
    }

    @Test("While Keel does not ask, it says once that the order is cancelled, and names it; Cancel All asks every time and has no check box")
    func tellsAndCancelAllAsks() async throws {
        try await opensOrders { user in
            // What it says with the question.
            @MainActor func said(cancelling id: String, asks: Bool) async throws -> (entries: [String], notices: [String]) {
                let entries = Set(user.store.notificationEntries.map(\.id)), notices = Set(user.store.toldNotices.map(\.id))
                await pressesDelete(on: id, user)
                #expect(user.sees(.kind(KeelConfirmationAlertView.self)) == asks)
                if asks { try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self)) }
                try await brokerAnswers(user, gone: id)
                return (
                    user.store.notificationEntries.filter { !entries.contains($0.id) }.map { $0.item.title + " " + $0.item.body },
                    user.store.toldNotices.filter { !notices.contains($0.id) }.map(\.spoken)
                )
            }
            @MainActor func words(of id: String) throws -> [String] {
                let order = try #require(user.store.liveOpenOrders.first { $0.id == id })
                return [order.contract.symbol, "\(order.totalQuantity)"]
            }
            let first = drawnOrders(user)[0], firstWords = try words(of: first)
            let asked = try await said(cancelling: first, asks: true)
            try await restsByHand(user)
            let second = drawnOrders(user)[0], secondWords = try words(of: second)
            let unasked = try await said(cancelling: second, asks: false)

            for (told, words) in [(asked, firstWords), (unasked, secondWords)] {
                let cancelled = told.notices.filter { $0.localizedCaseInsensitiveContains("cancelled") }
                #expect(cancelled.count == 1, "Exactly one message says that it is cancelled: \(told.notices)")
                #expect(words.allSatisfy { word in cancelled.allSatisfy { $0.contains(word) } }, "It names the order \(words): \(cancelled)")
                #expect(told.entries.count == 1, "Exactly one entry at the bell: \(told.entries)")
                #expect(words.allSatisfy { word in told.entries.allSatisfy { $0.contains(word) } }, "It names the order \(words): \(told.entries)")
            }
            #expect(asked.notices.count == unasked.notices.count, "As much is said as with the question")

            try await user.click("Cancel All\u{2026}")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelAllOrders)
            #expect(user.store.overlays.confirmationAlert?.suppressionLabel == nil && !user.sees(.kind(KeelCheckbox.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
        }
    }

    @Test("While Keel does not ask, the only stop of a position is still asked about, without the check box")
    func onlyStop() async throws {
        try await opensOrders { user in
            let stop = try #require(user.store.liveOpenOrders.first {
                $0.status.isWorking && $0.isPlacedByKeel(clientId: user.store.gatewayInfo?.clientId ?? 0) && user.store.onlyStopWords(of: $0) != nil
            })
            try await restsByHand(user)
            await pressesDelete(on: stop.id, user)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: stop.id))
            #expect(user.store.overlays.confirmationAlert?.message.contains("It is the only stop of your") == true)
            #expect(!user.sees(.kind(KeelCheckbox.self)))
            await user.press(.escape)
            await user.broker.stepTick()
            #expect(user.store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking && $0.status != .pendingCancel })

            // A plain one goes without a question, as before.
            let plain = drawnOrders(user)[0]
            await pressesDelete(on: plain, user)
            #expect(!user.sees(.kind(KeelConfirmationAlertView.self)))
            try await brokerAnswers(user, gone: plain)
        }
    }

    @Test("A cancel that the gateway refuses is told while Keel does not ask, and the order stays")
    func refused() async throws {
        try await opensOrders { user in
            try await restsByHand(user)
            let id = drawnOrders(user)[0]
            await user.broker.meetCancel(ofOrder: id, with: .refused(code: 161, reason: "Order cannot be cancelled right now."))
            await pressesDelete(on: id, user)
            #expect(user.store.overlays.confirmationAlert == nil)
            await user.broker.stepTick()
            #expect(await user.waits {
                user.store.notificationEntries.contains { ($0.item.title + $0.item.body).contains("Order cannot be cancelled right now.") }
            })
            #expect(drawnOrders(user).contains(id))
            #expect(user.store.liveOpenOrders.contains { $0.id == id && $0.status.isWorking })
        }
    }

    @Test("A lock takes a question away with its tick; what was confirmed before the lock stays; another account forgets it")
    func lockAndAccount() async throws {
        try await opensOrders(login: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId]) { user in
            @MainActor func locksAndUnlocks() async throws {
                _ = await user.store.lockWorkspace()
                await user.settle()
                #expect(user.store.isLocked)
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                #expect(!user.store.isLocked)
                // Keys pressed right after an unlock count for nothing (A176), measured by the time of the Mac. Then the list has the keyboard.
                try await Task.sleep(for: .milliseconds(400))
                user.window.makeFirstResponder(user.controller.portfolioPageViewController.tableView.ordersTableView)
            }
            await pressesDelete(on: drawnOrders(user)[0], user)
            try await user.click(.kind(KeelCheckbox.self))
            try await locksAndUnlocks()
            #expect(user.store.overlays.confirmationAlert == nil && !user.store.isCancelAlertResting)
            await pressesDelete(on: drawnOrders(user)[0], user)
            try await expectsTick(false, "After the lock", user)
            await user.press(.escape)

            try await restsByHand(user)
            try await locksAndUnlocks()
            #expect(user.store.isCancelAlertResting, "Confirmed before the lock: it stays")

            let account = try #require(user.store.shownAccount)
            let other = account == CanonicalMarket.accountId ? CanonicalMarket.liveAccountId : CanonicalMarket.accountId
            await user.store.changeAccount(to: other)
            await user.settle()
            #expect(user.store.shownAccount == other && !user.store.isCancelAlertResting)
            await user.store.changeAccount(to: account)
            await user.settle()
            #expect(user.store.shownAccount == account && !user.store.isCancelAlertResting)
        }
    }

    @Test("The question with the tick, light and dark")
    func pictures() async throws {
        try await opensOrders { user in
            let folder = URL(fileURLWithPath: ".build/pictures-of-mine", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await pressesDelete(on: drawnOrders(user)[0], user)
            try await user.click(.kind(KeelCheckbox.self))
            for (theme, name) in [(AppearanceThemeChoice.light, "light"), (.dark, "dark")] {
                try await user.store.setTheme(theme)
                try await expectsTick(true, name, user)
                try user.takesPicture(to: folder.appendingPathComponent("a171-question-\(name).png"))
            }
        }
    }
}
