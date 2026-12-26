import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A188: Every review shows at once with prices held, never shows a blank window or an old review for a frame,
/// never draws twice where once is enough, arms only while drawn and visible, confirms only what is drawn,
/// keeps closing orders confirmable at 200 ticks/sec, and guards confirmation alerts by drawn identity.
@Suite("Using the app (A188): a review shows at once", .serialized)
@MainActor
struct UsingReviewShowsAtOnceA188Tests {
    private var picturesOfMineDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: false)
    }

    private func seedLongOption(
        symbol: String = "NVDA",
        strike: Double = 170,
        right: OptionRight = .call,
        quantity: Int = 2,
        in user: AppUser
    ) async throws -> Position {
        let account = try #require(user.store.shownAccount)
        let opt = try Contract.option(underlying: symbol, expiry: "20261211", strike: strike, right: right, conId: nil)
        _ = try await user.broker.placeOrder(BrokerOrderRequest(
            accountId: account, contract: opt, side: .buy, orderType: "MKT", quantity: quantity
        ))
        for _ in 0..<3 { await user.marketMovesOnce() }
        #expect(await user.waits {
            user.store.effectivePositions.contains {
                $0.contract.symbol == symbol && $0.contract.option?.strike == strike && $0.contract.option?.right == right && $0.quantity >= Decimal(quantity)
            }
        })
        return try #require(user.store.effectivePositions.first {
            $0.contract.symbol == symbol && $0.contract.option?.strike == strike && $0.contract.option?.right == right
        })
    }

    private func holdMarket(_ user: AppUser) async {
        user.marketMoves = false
        await user.broker.setHoldPrices(true)
        await user.store.flushBrokerEvents(cycles: 3)
        await user.settle()
    }

    private func openMenu(of row: String, item: String, in user: AppUser) async throws {
        try await user.rightClick(.row(row, in: PortfolioTableView.self))
        try await user.click(.named(item, in: KeelMenuView.self))
    }

    private struct ReviewSnapshot {
        let sheetHidden: Bool
        let titleLabel: String
        let drawnTexts: [String]
        let reviewViewVisible: Bool
        let hasConfirmButton: Bool
        let confirmEnabled: Bool?
        let openedSessionKind: OrderReviewKind?
        let drawnReview: ShownReview?
        let expectedIdentity: ShownReview?
    }

    private func inspectReviewSheet(in user: AppUser) -> ReviewSnapshot {
        let sheet = user.controller.orderWindowSheetController
        let sheetView = sheet.view
        sheetView.layoutSubtreeIfNeeded()
        let drawn = sheetView.isHidden ? [] : user.drawnTexts(in: sheetView).map(\.text)
        let title = sheetView.accessibilityLabel() ?? ""
        let confirm = user.button("Confirm")
        return ReviewSnapshot(
            sheetHidden: sheetView.isHidden,
            titleLabel: title,
            drawnTexts: drawn,
            reviewViewVisible: !sheet.reviewView.isHidden && !sheetView.isHidden,
            hasConfirmButton: confirm != nil,
            confirmEnabled: confirm?.isEnabled,
            openedSessionKind: user.store.openedReview()?.review.kind,
            drawnReview: sheet.drawnReview,
            expectedIdentity: user.store.openedReview()?.shownIdentity
        )
    }

    private func assertReviewVisibleImmediately(
        _ snap: ReviewSnapshot,
        expectedTitle: String,
        expectedSnippet: String,
        context: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(!snap.sheetHidden, "\(context): review sheet must not be hidden", sourceLocation: sourceLocation)
        #expect(snap.titleLabel == expectedTitle, "\(context): expected title '\(expectedTitle)', got '\(snap.titleLabel)'", sourceLocation: sourceLocation)
        #expect(snap.drawnTexts.contains { $0.contains(expectedTitle) }, "\(context): drawn header missing title '\(expectedTitle)'; drawn=\(snap.drawnTexts.prefix(12))", sourceLocation: sourceLocation)
        #expect(snap.reviewViewVisible, "\(context): OrderReviewView must be visible", sourceLocation: sourceLocation)
        #expect(snap.drawnTexts.contains { $0.contains(expectedSnippet) }, "\(context): drawn review content missing '\(expectedSnippet)'; drawn=\(snap.drawnTexts.prefix(16))", sourceLocation: sourceLocation)
        #expect(snap.hasConfirmButton, "\(context): Confirm button must be visible immediately", sourceLocation: sourceLocation)
        #expect(snap.confirmEnabled == false, "\(context): Confirm must start disabled before 0.6 s", sourceLocation: sourceLocation)
        #expect(snap.drawnReview != nil && snap.drawnReview == snap.expectedIdentity, "\(context): window must have recorded drawnReview == session.shownIdentity", sourceLocation: sourceLocation)
    }

    // MARK: - 1. All four review kinds with prices held (first time and second time with facts known)

    @Test("1a: Exercise and Lapse open immediately with prices held, first time and second time, drawing once without moving the clock")
    func exerciseAndLapseShowAtOnce() async throws {
        try await AppUser.opensKeel { user in
            let held = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: user)
            await holdMarket(user)

            let sheet = user.controller.orderWindowSheetController
            var sawNilReviewWhileOpen = 0
            let token = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                if user.store.isOrderReviewOpen && user.store.openedReview() == nil {
                    sawNilReviewWhileOpen += 1
                }
            }
            defer { user.store.removeObserver(token) }

            for attempt in 1...2 {
                let clockBefore = user.clock.now
                let wholeBefore = sheet.timesDrawnWhole
                #expect(await user.store.openExerciseReview(held.contract, action: .exercise) == nil)
                let drawsOnOpen = sheet.timesDrawnWhole - wholeBefore
                #expect(user.clock.now == clockBefore, "Exercise attempt \(attempt): clock must not move")
                #expect(drawsOnOpen <= 1, "Exercise attempt \(attempt): drew whole card \(drawsOnOpen) times")
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Exercise Option", expectedSnippet: "170", context: "Exercise attempt \(attempt)")

                await user.press(.escape)
                #expect(user.store.openedReview() == nil && sheet.view.isHidden && sheet.drawnReview == nil)
            }

            // Now ensure facts are known and test Lapse twice (via context menu on attempt 1, direct store call on attempt 2 with zero clock movement).
            await user.store.loadFacts(for: held.contract)
            await user.settle()
            for attempt in 1...2 {
                let clockBefore = user.clock.now
                let wholeBefore = sheet.timesDrawnWhole
                if attempt == 1 {
                    try await openMenu(of: "NVDA Dec 11 170 Call", item: "Do Not Exercise\u{2026}", in: user)
                } else {
                    #expect(await user.store.openExerciseReview(held.contract, action: .lapse) == nil)
                }
                let drawsOnOpen = sheet.timesDrawnWhole - wholeBefore
                if attempt == 2 {
                    #expect(user.clock.now == clockBefore, "Lapse attempt 2: clock must not move")
                }
                #expect(drawsOnOpen <= 1, "Lapse attempt \(attempt): drew whole card \(drawsOnOpen) times")
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Let the Option Lapse", expectedSnippet: "170", context: "Lapse attempt \(attempt)")

                await user.press(.escape)
                #expect(user.store.openedReview() == nil && sheet.view.isHidden && sheet.drawnReview == nil)
            }

            #expect(sawNilReviewWhileOpen == 0, "Observer saw isOrderReviewOpen==true with openedReview()==nil \(sawNilReviewWhileOpen) times")
        }
    }

    @Test("1b: Closing a position (reviewClosing) shows at once with zero empty frames, first time and second time with facts known")
    func closingShowsAtOnceWithoutEmptyFirstFrame() async throws {
        try await AppUser.opensKeel { user in
            await holdMarket(user)

            let sheet = user.controller.orderWindowSheetController
            var sawNilReviewWhileOpen = 0
            var sawBlankVisibleSheet = 0
            let token = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                if user.store.isOrderReviewOpen && user.store.openedReview() == nil {
                    sawNilReviewWhileOpen += 1
                }
                if !sheet.view.isHidden && user.store.isOrderReviewOpen && sheet.reviewView.isHidden {
                    sawBlankVisibleSheet += 1
                }
            }
            defer { user.store.removeObserver(token) }

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            for attempt in 1...2 {
                let clockBefore = user.clock.now
                let wholeBefore = sheet.timesDrawnWhole
                if attempt == 1 {
                    try await openMenu(of: "NVDA", item: "Close Position\u{2026}", in: user)
                } else {
                    #expect(await user.store.openClosingReview(contractId: nvda.id))
                }
                let drawsOnOpen = sheet.timesDrawnWhole - wholeBefore
                if attempt == 2 {
                    #expect(user.clock.now == clockBefore, "Close attempt 2 (facts known): clock must not move")
                }
                #expect(drawsOnOpen <= 1, "Close attempt \(attempt): drew whole card \(drawsOnOpen) times")
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Close Position", expectedSnippet: "NVDA", context: "Close attempt \(attempt)")

                await user.press(.escape)
                #expect(user.store.openedReview() == nil && sheet.view.isHidden && sheet.drawnReview == nil)
            }

            #expect(sawNilReviewWhileOpen == 0, "Close: observer saw nil review \(sawNilReviewWhileOpen) times")
            #expect(sawBlankVisibleSheet == 0, "Close: sheet was visible with hidden reviewView \(sawBlankVisibleSheet) times")
        }
    }

    @Test("1c: Combination (openComboReview) shows at once with zero empty frames, first time and second time with facts known")
    func comboShowsAtOnceWithoutEmptyFirstFrame() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let pane = user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 2 && pane.builder.reviewDisabledReason == nil })
            await holdMarket(user)

            let sheet = user.controller.orderWindowSheetController
            var sawNilReviewWhileOpen = 0
            var sawBlankVisibleSheet = 0
            let token = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                if user.store.isOrderReviewOpen && user.store.openedReview() == nil {
                    sawNilReviewWhileOpen += 1
                }
                if !sheet.view.isHidden && user.store.isOrderReviewOpen && sheet.reviewView.isHidden {
                    sawBlankVisibleSheet += 1
                }
            }
            defer { user.store.removeObserver(token) }

            let oc = user.controller.tradePageViewController.optionChainViewController
            for attempt in 1...2 {
                let clockBefore = user.clock.now
                let wholeBefore = sheet.timesDrawnWhole
                if attempt == 1 {
                    try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
                } else {
                    #expect(await oc.openComboReviewFromBuilder())
                }
                let drawsOnOpen = sheet.timesDrawnWhole - wholeBefore
                if attempt == 2 {
                    #expect(user.clock.now == clockBefore, "Combo attempt 2 (facts known): clock must not move")
                }
                #expect(drawsOnOpen <= 1, "Combo attempt \(attempt): drew whole card \(drawsOnOpen) times")
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Review Combo", expectedSnippet: "NVDA", context: "Combo attempt \(attempt)")

                await user.press(.escape)
                #expect(user.store.openedReview() == nil && sheet.view.isHidden && sheet.drawnReview == nil)
            }

            #expect(sawNilReviewWhileOpen == 0, "Combo: observer saw nil review \(sawNilReviewWhileOpen) times")
            #expect(sawBlankVisibleSheet == 0, "Combo: sheet was visible with hidden reviewView \(sawBlankVisibleSheet) times")
        }
    }

    @Test("1d: New order (openReview & openOrderTicket(reviews:true)) and changed order show at once with zero nil-review notifications")
    func orderAndChangedOrderShowAtOnce() async throws {
        try await AppUser.opensKeel { user in
            await holdMarket(user)

            let sheet = user.controller.orderWindowSheetController
            var sawNilReviewWhileOpen = 0
            let token = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                if user.store.isOrderReviewOpen && user.store.openedReview() == nil {
                    sawNilReviewWhileOpen += 1
                }
            }
            defer { user.store.removeObserver(token) }

            // Part 1: New order via Review... button (twice, facts unknown then known).
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            for attempt in 1...2 {
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                let clockBefore = user.clock.now
                try await user.click(user.button("Review\u{2026}"))
                if attempt == 2 {
                    #expect(user.clock.now == clockBefore, "Order button attempt 2: clock must not move")
                }
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Review Order", expectedSnippet: "AAPL", context: "Order button attempt \(attempt)")
                await user.press(.escape)
                await user.press(.escape)
                #expect(sheet.view.isHidden && sheet.drawnReview == nil)
            }

            // Part 2: New order via openOrderTicket(draft:reviews:true) without manual reloadFromStore().
            let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
            let draft = OrderDraft(
                contract: aapl, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 210, tif: .day, isTouched: true
            )
            for attempt in 1...2 {
                let clockBefore = user.clock.now
                #expect(await user.store.openOrderTicket(draft: draft, reviews: true))
                #expect(user.clock.now == clockBefore, "openOrderTicket(reviews:true) attempt \(attempt): clock must not move")
                let snap = inspectReviewSheet(in: user)
                assertReviewVisibleImmediately(snap, expectedTitle: "Review Order", expectedSnippet: "AAPL", context: "openOrderTicket(reviews:true) attempt \(attempt)")
                await user.press(.escape)
                await user.press(.escape)
                #expect(sheet.view.isHidden && sheet.drawnReview == nil)
            }

            // Part 3: Changed order via Modify popover Return, then second time straight into Review Change with kept change & known facts.
            try await user.click("Orders 4")
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.click(row)
            try await user.click(row.part(0.886, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            let snap1 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snap1, expectedTitle: "Review Change", expectedSnippet: "AMD", context: "Modify popover attempt 1")
            await user.press(.escape)
            #expect(sheet.view.isHidden && sheet.drawnReview == nil)

            let amdOrd = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AMD" && $0.status.isWorking })
            let clockBefore2 = user.clock.now
            let wholeBefore2 = sheet.timesDrawnWhole
            #expect(await user.store.openOrderChange(id: amdOrd.id))
            let draws2 = sheet.timesDrawnWhole - wholeBefore2
            #expect(user.clock.now == clockBefore2, "Modify attempt 2 (facts known): clock must not move")
            #expect(draws2 <= 1, "Modify attempt 2: drew whole card \(draws2) times")
            let snap2 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snap2, expectedTitle: "Review Change", expectedSnippet: "AMD", context: "Modify kept change attempt 2")
            await user.press(.escape)
            #expect(sheet.view.isHidden && sheet.drawnReview == nil)

            #expect(sawNilReviewWhileOpen == 0, "Order/Change: observer saw nil review \(sawNilReviewWhileOpen) times")
        }
    }

    // MARK: - 2. Pairs (Items 6, 7 & 12): A -> cancel -> B with prices held; deep ITM zero-tick pair; Return, button & <0.6s

    @Test("6, 7 & 12: Open A, cancel, open B with prices held across all kinds & pairs, including deep ITM zero-tick pair and turning position round")
    func pairsShowAndSendBNotA() async throws {
        try await AppUser.opensKeel { user in
            // Deep ITM call (NVDA Dec 11 130 Call, strike 130 vs NVDA ~184) with bid < intrinsic -> ZERO must-tick warnings on Exercise.
            // Far OTM call (NVDA Dec 11 210 Call) with bid = nil -> ZERO must-tick warnings on Lapse.
            let deepItm = try await seedLongOption(symbol: "NVDA", strike: 130, right: .call, quantity: 3, in: user)
            let otm = try await seedLongOption(symbol: "NVDA", strike: 210, right: .call, quantity: 4, in: user)
            let mid = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: user)
            await holdMarket(user)

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
            let stockPx = user.store.quote(for: nvda)?.last ?? 184.0
            let intrinsic130 = max(1.0, stockPx - 130.0)
            let intrinsic170 = max(1.0, stockPx - 170.0)
            await user.broker.say([
                .quoteUpdated(contractId: deepItm.contract.id, quote: Quote(
                    symbol: "NVDA", last: intrinsic130 - 0.50, bid: intrinsic130 - 0.50, ask: intrinsic130 + 0.50,
                    lastTradeTimestamp: user.clock.now
                )),
                .quoteUpdated(contractId: mid.contract.id, quote: Quote(
                    symbol: "NVDA", last: intrinsic170 - 0.50, bid: intrinsic170 - 0.50, ask: intrinsic170 + 0.50,
                    lastTradeTimestamp: user.clock.now
                )),
                .quoteUpdated(contractId: otm.contract.id, quote: Quote(
                    symbol: "NVDA", last: 0.05, bid: 0.0, ask: 0.10,
                    lastTradeTimestamp: user.clock.now
                ))
            ])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()

            let sheet = user.controller.orderWindowSheetController

            // Pair 1 (zero must-tick warnings on B!): Lapse deep ITM 130 Call -> Cancel -> Exercise deep ITM 130 Call -> Return <0.6s sends 0, >=0.7s sends Exercise!
            try await openMenu(of: "NVDA Dec 11 130 Call", item: "Do Not Exercise\u{2026}", in: user)
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Let the Option Lapse", expectedSnippet: "130", context: "Pair1 A=Lapse")
            await user.press(.escape)
            #expect(sheet.view.isHidden)

            var sawOldTitleOnOpen = false
            let spy = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                if !sheet.view.isHidden, sheet.view.accessibilityLabel() == "Let the Option Lapse" {
                    sawOldTitleOnOpen = true
                }
            }
            #expect(await user.store.openExerciseReview(deepItm.contract, action: .exercise) == nil)
            user.store.removeObserver(spy)
            #expect(!sawOldTitleOnOpen, "Old Lapse title was visible for a frame when Exercise opened")

            let snapB1 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB1, expectedTitle: "Exercise Option", expectedSnippet: "130", context: "Pair1 B=Exercise")
            #expect(!snapB1.drawnTexts.contains { $0.contains("Let the Option Lapse") || $0.contains("Do Not Exercise") })
            let sessionB1 = try #require(user.store.openedReview())
            #expect(sessionB1.review.warnings.filter(\.mustTick).isEmpty, "Deep ITM Exercise must have zero must-tick warnings: \(sessionB1.review.warnings)")

            // Pressing Return within 0.6 s sends NOTHING.
            await user.waits(.milliseconds(300))
            let exercisesBefore = user.store.trading.sentExercises.count
            await user.press(.return)
            #expect(user.store.trading.sentExercises.count == exercisesBefore, "Return before 0.6 s must send nothing")

            // After >= 0.7 s total, Return sends Exercise (NOT Lapse) with zero ticks needed.
            await user.waits(.milliseconds(400))
            #expect(user.button("Confirm")?.isEnabled == true)
            await user.press(.return)
            #expect(await user.waits { user.store.trading.sentExercises.count == exercisesBefore + 1 })
            let sent1 = try #require(user.store.trading.sentExercises.last?.request)
            #expect(sent1.action == .exercise && sent1.contract.option?.strike == 130 && sent1.quantity == 3)

            // Pair 2 (reverse direction): Exercise OTM 210 Call -> Cancel -> Lapse OTM 210 Call -> Confirm button sends Lapse!
            try await openMenu(of: "NVDA Dec 11 210 Call", item: "Exercise\u{2026}", in: user)
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Exercise Option", expectedSnippet: "210", context: "Pair2 A=Exercise")
            await user.press(.escape)

            #expect(await user.store.openExerciseReview(otm.contract, action: .lapse) == nil)
            let snapB2 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB2, expectedTitle: "Let the Option Lapse", expectedSnippet: "210", context: "Pair2 B=Lapse")
            #expect(!snapB2.drawnTexts.contains { $0.contains("Exercise Option") })
            await user.waits(.milliseconds(700))
            try await user.ticksAllWarnings()
            #expect(user.button("Confirm")?.isEnabled == true)
            let before2 = user.store.trading.sentExercises.count
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { user.store.trading.sentExercises.count == before2 + 1 })
            let sent2 = try #require(user.store.trading.sentExercises.last?.request)
            #expect(sent2.action == .lapse && sent2.contract.option?.strike == 210 && sent2.quantity == 4)

            // Pair 3: Two options (170 Call qty 1 -> cancel -> same kind with another size qty 2) -> Return sends 2 contracts!
            #expect(await user.store.openExerciseReview(mid.contract, action: .exercise, quantity: 1) == nil)
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Exercise Option", expectedSnippet: "1 NVDA", context: "Pair3 qty=1")
            await user.press(.escape)

            #expect(await user.store.openExerciseReview(mid.contract, action: .exercise, quantity: 2) == nil)
            let snapB3 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB3, expectedTitle: "Exercise Option", expectedSnippet: "2 NVDA", context: "Pair3 qty=2")
            await user.waits(.milliseconds(700))
            try await user.ticksAllWarnings()
            let before3 = user.store.trading.sentExercises.count
            await user.press(.return)
            #expect(await user.waits { user.store.trading.sentExercises.count == before3 + 1 })
            let sent3 = try #require(user.store.trading.sentExercises.last?.request)
            #expect(sent3.action == .exercise && sent3.contract.option?.strike == 170 && sent3.quantity == 2)

            // Pair 4: Close position -> Cancel -> Exercise another option.
            let opt160 = try await seedLongOption(symbol: "NVDA", strike: 160, right: .call, quantity: 2, in: user)
            await holdMarket(user)
            try await openMenu(of: "AAPL", item: "Close Position\u{2026}", in: user)
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Close Position", expectedSnippet: "AAPL", context: "Pair4 A=Close")
            await user.press(.escape)

            #expect(await user.store.openExerciseReview(opt160.contract, action: .exercise, quantity: 1) == nil)
            let snapB4 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB4, expectedTitle: "Exercise Option", expectedSnippet: "160", context: "Pair4 B=Exercise")
            #expect(!snapB4.drawnTexts.contains { $0.contains("Close Position") || $0.contains("AAPL") })
            await user.press(.escape)

            // Pair 5: Combination -> Cancel -> Close position -> Return sends SELL MSFT!
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let pane = user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 2 && pane.builder.reviewDisabledReason == nil })
            await holdMarket(user)
            try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Review Combo", expectedSnippet: "AAPL", context: "Pair5 A=Combo")
            await user.press(.escape)

            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
            #expect(await user.store.openClosingReview(contractId: msft.id))
            let snapB5 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB5, expectedTitle: "Close Position", expectedSnippet: "MSFT", context: "Pair5 B=Close MSFT")
            #expect(!snapB5.drawnTexts.contains { $0.contains("Review Combo") })
            await user.waits(.milliseconds(700))
            try await user.ticksAllWarnings()
            let ordersBefore5 = user.store.liveOpenOrders.count
            await user.press(.return)
            #expect(await user.waits { user.store.liveOpenOrders.count > ordersBefore5 || user.store.openedReview() == nil })
            #expect(user.store.liveOpenOrders.contains { $0.contract.symbol == "MSFT" && $0.side == .sell && $0.orderRef == OrderReviewViewModel.closingReference })

            // Pair 6: New order -> Cancel -> Change working order -> Return sends Change!
            let newDraft = OrderDraft(contract: aapl, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 205, tif: .day, isTouched: true)
            #expect(await user.store.openOrderTicket(draft: newDraft, reviews: true))
            assertReviewVisibleImmediately(inspectReviewSheet(in: user), expectedTitle: "Review Order", expectedSnippet: "AAPL", context: "Pair6 A=NewOrder")
            await user.press(.escape)
            await user.press(.escape)

            let amdOrd = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AMD" && $0.status.isWorking })
            let newAmdLimit = (amdOrd.limitPrice ?? 120) + 1.0
            user.store.portfolioState.pendingModificationsByOrderId[amdOrd.id] = PortfolioPendingOrderModification.make(
                orderId: amdOrd.id, patch: BrokerOrderPatch(limitPrice: newAmdLimit), isOption: false, localizer: user.store.localizer
            )
            #expect(await user.store.openOrderChange(id: amdOrd.id))
            let snapB6 = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snapB6, expectedTitle: "Review Change", expectedSnippet: "AMD", context: "Pair6 B=Change AMD")
            #expect(!snapB6.drawnTexts.contains { $0.contains("Review Order") || $0.contains("AAPL") })
            await user.waits(.milliseconds(700))
            try await user.ticksAllWarnings()
            await user.press(.return)
            #expect(await user.waits { user.store.liveOpenOrders.first { $0.id == amdOrd.id }?.limitPrice == newAmdLimit })

            // Pair 7: Turning a position round (sell 400 AAPL while holding 300 AAPL) has 2 warnings; Return sends nothing until both ticked.
            let aaplLast = user.store.quote(for: aapl)?.last ?? 220.0
            let reverseDraft = OrderDraft(
                contract: aapl, side: .sell, orderType: "LMT", quantity: 400, limitPrice: (aaplLast * 1.01).rounded(), tif: .day, isTouched: true
            )
            #expect(await user.store.openOrderTicket(draft: reverseDraft, reviews: true))
            let revSnap = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(revSnap, expectedTitle: "Review Order", expectedSnippet: "AAPL", context: "Pair7 Reverse AAPL")
            let revSession = try #require(user.store.openedReview())
            let mustTicks = revSession.review.warnings.filter(\.mustTick)
            #expect(mustTicks.count >= 2, "Turning AAPL position round must have >= 2 must-tick warnings: \(revSession.review.warnings)")
            await user.waits(.milliseconds(700))
            let beforeRev = user.store.liveOpenOrders.count
            await user.press(.return)
            #expect(user.store.liveOpenOrders.count == beforeRev, "Return before ticking must send nothing")
            try await user.ticksAllWarnings()
            await user.press(.return)
            #expect(await user.waits { user.store.liveOpenOrders.count == beforeRev + 1 })
            #expect(user.store.liveOpenOrders.contains { $0.contract.symbol == "AAPL" && $0.side == .sell && $0.totalQuantity == 400 })
        }
    }

    // MARK: - 3. Item 8: Safeguard B isolated (Safeguard A disabled via test seam)

    @Test("8: Safeguard B alone (with Safeguard A off via seam): Return, Confirm button, and VoiceOver press send nothing and redraw B with fresh 0.6 s")
    func safeguardBIsolatedBlocksReturnButtonAndVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            let opt130 = try await seedLongOption(symbol: "NVDA", strike: 130, right: .call, quantity: 3, in: user)
            let opt170 = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: user)
            await holdMarket(user)

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stockPx = user.store.quote(for: nvda)?.last ?? 184.0
            await user.broker.say([
                .quoteUpdated(contractId: opt130.contract.id, quote: Quote(
                    symbol: "NVDA", last: stockPx - 130.5, bid: stockPx - 130.5, ask: stockPx - 129.5, lastTradeTimestamp: user.clock.now
                )),
                .quoteUpdated(contractId: opt170.contract.id, quote: Quote(
                    symbol: "NVDA", last: stockPx - 170.5, bid: stockPx - 170.5, ask: stockPx - 169.5, lastTradeTimestamp: user.clock.now
                ))
            ])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()

            let sheet = user.controller.orderWindowSheetController

            for method in ["return", "button", "voiceOver"] {
                // Open Review A (130 Call Exercise) normally and arm it so its Confirm button is enabled.
                #expect(await user.store.openExerciseReview(opt130.contract, action: .exercise, quantity: 3) == nil)
                let sessionA = try #require(user.store.openedReview())
                #expect(sheet.drawnReview == sessionA.shownIdentity)
                await user.waits(.milliseconds(700))
                #expect(user.button("Confirm")?.isEnabled == true)

                // Switch OFF Safeguard A via test seam: opening Review B (170 Call Lapse/Exercise) does NOT notify the window!
                user.store.trading.skipsOpeningReviewNotifyForTests = true
                #expect(await user.store.openExerciseReview(opt170.contract, action: .exercise, quantity: 2) == nil)
                user.store.trading.skipsOpeningReviewNotifyForTests = false

                let sessionB = try #require(user.store.openedReview())
                #expect(sessionB.id != sessionA.id)
                // Window still shows Review A!
                #expect(sheet.drawnReview == sessionA.shownIdentity, "\(method): seam must leave old drawnReview on screen")
                #expect(user.drawnTexts(in: sheet.view).contains { $0.text.contains("130") })

                let sentBefore = user.store.trading.sentExercises.count
                switch method {
                case "return":
                    await user.press(.return)
                case "button":
                    try await user.click(user.button("Confirm"))
                case "voiceOver":
                    let btn = try #require(user.button("Confirm"))
                    #expect(btn.accessibilityPerformPress())
                    await user.settle()
                default:
                    break
                }

                // Safeguard B MUST send NOTHING, immediately redraw Review B, and restart 0.6 s arming!
                #expect(user.store.trading.sentExercises.count == sentBefore, "\(method): Safeguard B must send nothing when screen shows A instead of B")
                #expect(user.store.openedReview() === sessionB)
                #expect(sheet.drawnReview == sessionB.shownIdentity, "\(method): window must redraw Review B immediately on mismatch")
                #expect(user.drawnTexts(in: sheet.view).contains { $0.text.contains("170") }, "\(method): redrawn screen must show 170 Call")
                #expect(!sessionB.review.arming.hasWaitedArmingDelay && user.button("Confirm")?.isEnabled == false, "\(method): 0.6 s arming must restart on another review")

                await user.press(.escape)
            }
        }
    }

    // MARK: - 4. Item 10: Closing order at 200 ticks/sec with 1 press

    @Test("10: Closing order whose limit follows the market at 200 ticks in 1 second stays confirmable with 1 press and sends the drawn limit")
    func closingOrderAt200TicksPerSecondConfirmsWithOnePress() async throws {
        try await AppUser.opensKeel { user in
            await holdMarket(user)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let sheet = user.controller.orderWindowSheetController

            #expect(await user.store.openClosingReview(contractId: nvda.id))
            let session = try #require(user.store.openedReview())
            #expect(session.review.kind == .close)
            await user.waits(.milliseconds(700))
            try await user.ticksAllWarnings()
            #expect(user.button("Confirm")?.isEnabled == true)

            let startVersion = session.contentVersion
            let startWholeDraws = sheet.timesDrawnWhole
            var bid = user.store.quote(for: nvda)?.bid ?? 184.10

            // 200 quote ticks over 1.0 second (5 ms each), moving the market in 0.01 steps so the closing limit follows every tick.
            for tick in 1...200 {
                user.clock.advance(by: .milliseconds(5))
                bid = ((bid + 0.01) * 100).rounded() / 100
                await user.broker.say([.quoteUpdated(
                    contractId: nvda.id,
                    quote: Quote(symbol: "NVDA", last: bid + 0.01, bid: bid, ask: bid + 0.02, lastTradeTimestamp: user.clock.now)
                )])
                await user.store.flushBrokerEvents(cycles: 1)
                // Force the coalesced delivery window so every tick reaches the review, testing same-turn drawing under 200 ticks/s.
                user.store.tradingDidChange()
                if tick == 200 {
                    #expect(sheet.drawnReview == session.shownIdentity, "Window must draw the closing limit in the same turn")
                }
            }

            #expect(session.contentVersion >= startVersion + 200, "Expected >= 200 contentVersion bumps, got \(session.contentVersion - startVersion)")
            #expect(session.review.arming.hasWaitedArmingDelay && user.button("Confirm")?.isEnabled == true, "Quote ticks must NEVER reset 0.6 s arming")
            #expect(sheet.drawnReview == session.shownIdentity, "drawnReview must match session after 200 ticks")
            #expect(sheet.timesDrawnWhole - startWholeDraws <= 2, "200 ticks must not redraw the whole card 200 times (drew \(sheet.timesDrawnWhole - startWholeDraws))")

            let expectedLimit = try #require(session.review.ticket?.draft.limitPrice)
            let beforeCount = user.store.liveOpenOrders.count
            // ONE press confirms and sends the exact drawn limit.
            await user.press(.return)
            #expect(await user.waits {
                user.store.liveOpenOrders.contains { $0.contract.id == nvda.id && $0.orderRef == OrderReviewViewModel.closingReference }
                    || user.store.liveCompletedOrders.contains { $0.order.contract.id == nvda.id && $0.order.orderRef == OrderReviewViewModel.closingReference }
            })
            let sent = (user.store.liveOpenOrders + user.store.liveCompletedOrders.map(\.order)).first {
                $0.contract.id == nvda.id && $0.orderRef == OrderReviewViewModel.closingReference
            }
            #expect(sent?.limitPrice == expectedLimit, "Sent limit \(String(describing: sent?.limitPrice)) must equal drawn limit \(expectedLimit)")
            _ = beforeCount
        }
    }

    // MARK: - 5. Items 2, 4, 5: Clear on end, visible-only arming, held Return key repeat

    @Test("2, 4 & 5: Window clears content when review ends; arming pauses while hidden/locked; held Return repeat never confirms")
    func clearOnEndVisibleArmingAndNoKeyRepeatConfirm() async throws {
        try await AppUser.opensKeel { user in
            let opt130 = try await seedLongOption(symbol: "NVDA", strike: 130, right: .call, quantity: 3, in: user)
            await holdMarket(user)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stockPx = user.store.quote(for: nvda)?.last ?? 184.0
            await user.broker.say([.quoteUpdated(contractId: opt130.contract.id, quote: Quote(
                symbol: "NVDA", last: stockPx - 130.5, bid: stockPx - 130.5, ask: stockPx - 129.5, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()

            let sheet = user.controller.orderWindowSheetController

            // A. Miniaturizing the window pauses the 0.6 s arming clock; deminiaturizing resumes for the remaining time.
            #expect(await user.store.openExerciseReview(opt130.contract, action: .exercise, quantity: 3) == nil)
            let session = try #require(user.store.openedReview())
            #expect(sheet.drawnReview == session.shownIdentity)
            await user.waits(.milliseconds(200))
            NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: user.window)
            await user.settle()

            // Advancing 2 seconds while miniaturized must NOT arm the review.
            user.clock.advance(by: .seconds(2))
            for _ in 0..<20 { await Task.yield() }
            #expect(!session.review.arming.hasWaitedArmingDelay, "Arming clock must pause while window is miniaturized")

            // Deminiaturize: still not armed until the remaining visible time passes.
            NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: user.window)
            await user.settle()
            #expect(!session.review.arming.hasWaitedArmingDelay)
            await user.waits(.milliseconds(500))
            #expect(session.review.footer.isConfirmEnabled && user.button("Confirm")?.isEnabled == true)

            // B. Locking clears drawn review content and ends the review; unlocking does not restore a stale review.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(sheet.drawnReview == nil && sheet.view.isHidden && user.store.openedReview() == nil)
            let unlocked = await user.store.enterLockPINText("123456")
            #expect(unlocked?.isLocked == false)
            await user.settle()
            #expect(sheet.drawnReview == nil && sheet.view.isHidden)

            // For up to one second after the PIN Keel takes no key at all (`A176`, by the time of the keys and not of this clock):
            // that rest is ended here, so what follows is about the review alone.
            user.store.postPinKeyGuard.disarm()

            // C. Reopen and verify held Return key repeat (`isARepeat: true`) NEVER confirms an armed review.
            #expect(await user.store.openExerciseReview(opt130.contract, action: .exercise, quantity: 3) == nil)
            let session2 = try #require(user.store.openedReview())
            await user.waits(.milliseconds(700))
            #expect(session2.review.footer.isConfirmEnabled && user.button("Confirm")?.isEnabled == true)

            let sentBefore = user.store.trading.sentExercises.count
            let repeatReturn = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: user.window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: true, keyCode: 36
            ))
            user.window.sendEvent(repeatReturn)
            await user.settle()
            #expect(user.store.trading.sentExercises.count == sentBefore, "Repeated Return keyDown must never confirm")
            #expect(user.store.openedReview() === session2)

            // Fresh Return sends, and ending clears drawnReview & sheet content.
            await user.press(.return)
            #expect(await user.waits { user.store.trading.sentExercises.count == sentBefore + 1 })
            #expect(sheet.view.isHidden && sheet.drawnReview == nil)
        }
    }

    // MARK: - 6. Item 11: Confirmation Alert Safeguard B in real window

    @Test("11: Confirmation alert frozen on Order A while store has Order B refuses click, sends 0 cancels, and redraws Order B; Return does nothing")
    func confirmationAlertSafeguardBInWindow() async throws {
        try await AppUser.opensKeel { user in
            await holdMarket(user)
            let own = user.store.liveOpenOrders.filter { $0.clientId == (user.store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking }
            try #require(own.count >= 2)
            let orderA = own[0]
            let orderB = own[1]

            // Open Cancel Order A; verify drawnAlertId matches A.
            #expect(user.store.askCancelOrder(id: orderA.id))
            await user.settle()
            let alertA = try #require(user.store.overlays.confirmationAlert)
            let alertView = try #require(user.controller.questionForKeys)
            #expect(alertView.drawnAlertId == alertA.id)

            // Return does nothing on Cancel Order alert.
            await user.press(.return)
            #expect(user.store.overlays.confirmationAlert?.id == alertA.id)

            // Freeze alert view (Safeguard A seam for alerts), replace store alert with Cancel Order B!
            user.controller.freezesConfirmationAlertOnceForTests = true
            #expect(user.store.askCancelOrder(id: orderB.id))
            let alertB = try #require(user.store.overlays.confirmationAlert)
            #expect(alertB.id != alertA.id)
            // View STILL displays Order A!
            #expect(alertView.drawnAlertId == alertA.id)

            // Click Cancel Order button while view shows Order A: Safeguard B cancels NOTHING and immediately redraws Order B!
            let cancelBtn = try #require(alertView.buttonView(forId: "cancel"))
            #expect(cancelBtn.trigger())
            await user.settle()
            #expect(user.store.overlays.confirmationAlert?.id == alertB.id, "Mismatch must keep alert B open")
            #expect(user.store.liveOpenOrders.contains { $0.id == orderB.id && $0.status.isWorking }, "Order B must NOT be cancelled on mismatch")
            let redrawnAlert = try #require(user.controller.questionForKeys)
            #expect(redrawnAlert.drawnAlertId == alertB.id, "View must redraw Order B immediately")
            #expect(user.drawnTexts(in: redrawnAlert).contains { $0.text.contains(orderB.contract.symbol) })

            // Escape closes cleanly; Cancel All also ignores Return.
            await user.press(.escape)
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(user.store.askCancelAllOrders())
            await user.settle()
            await user.press(.return)
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelAllOrders)
            await user.press(.escape)
        }
    }

    // MARK: - 7. Locked Keel refuses every review silently

    @Test("3: Opening any review while Keel is locked shows nothing and opens no session")
    func lockedOpensNothing() async throws {
        try await AppUser.opensKeel { user in
            let held = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: user)
            await holdMarket(user)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let working = try #require(user.store.liveOpenOrders.first { $0.status.isWorking && !$0.isCombo })

            #expect(await user.store.lockWorkspace())
            await user.settle()
            let sheet = user.controller.orderWindowSheetController

            #expect(await user.store.openExerciseReview(held.contract) != nil)
            #expect(await user.store.openClosingReview(contractId: nvda.id) == false)
            #expect(await user.store.openOrderChange(id: working.id) == false)
            #expect(user.store.openModifyOrderReview(orderId: working.id) == false)
            #expect(user.store.openOrderReview() == false)
            await user.settle()

            #expect(user.store.openedReview() == nil)
            #expect(!user.store.isOrderReviewOpen)
            #expect(user.store.overlays.sheet == nil)
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(sheet.view.isHidden)
        }
    }

    // MARK: - 8. Pictures: exercise opened with prices held (after repair)

    @Test("Picture: exercise review opened with prices held renders cleanly in light and dark")
    func exercisePictureWithPricesHeld() async throws {
        try FileManager.default.createDirectory(at: picturesOfMineDir, withIntermediateDirectories: true)

        try await AppUser.opensKeel { user in
            _ = try await seedLongOption(symbol: "NVDA", strike: 170, right: .call, quantity: 2, in: user)
            await holdMarket(user)

            try await openMenu(of: "NVDA Dec 11 170 Call", item: "Exercise\u{2026}", in: user)
            let root = try #require(user.window.contentView)
            root.layoutSubtreeIfNeeded()

            _ = try OffscreenRenderer.renderLightAndDark(
                view: root, size: root.bounds.size, scale: 2.0, to: picturesOfMineDir, name: "a188-exercise-after"
            )

            let snap = inspectReviewSheet(in: user)
            assertReviewVisibleImmediately(snap, expectedTitle: "Exercise Option", expectedSnippet: "170", context: "After picture")
        }
    }
}
