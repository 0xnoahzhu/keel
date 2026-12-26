import AppKit
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Exercise, and the strategy builder of the options page, in the real window (`PLAN.md` A104: `REH-V14`, `REH-V16`, `REH-V21`, `REH-V28`).
@Suite("Using the app: options and strategies, the details")
@MainActor
struct UsingOptionsAndStrategiesDetailsTests {
    // MARK: 2: exercise

    @Test("V14: Exercise names the sell order that still works and what selling brings; the row says that the exercise was sent")
    func exercise() async throws {
        try await AppUser.opensKeel { user in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == 170 } })
            let held = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 170 })
            _ = try await user.store.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 2, limitPrice: 60, tif: .gtc
            ))
            #expect(await user.store.openExerciseReview(held.contract) == nil)
            #expect(await user.nowSees("Exercise Option"))
            #expect(await user.waits { user.says("that is 2 more than you hold") && user.button("Confirm") != nil }, "\(user.lines)")
            #expect(user.says("Sold at the bid of") && user.says("60.00"), "\(user.lines)")
            #expect(user.button("Confirm")?.isEnabled == false)
            try await user.ticksAllWarnings()
            let working = user.store.liveOpenOrders.count
            await user.press(.escape)
            #expect(await user.nowMisses("Exercise Option"))
            #expect(user.store.liveOpenOrders.count == working && user.store.trading.sentExercises.isEmpty, "Reading the review sends nothing.")

            // The simulated market works on it at once, IBKR at night: until then the row says so.
            await user.store.noteSentExercise(OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 3), held: 3)
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            #expect(await user.waits { user.drawnTexts(in: table).contains { $0.text.contains("Exercise sent") } }, "\(user.drawnTexts(in: table).map(\.text))")
            #expect(user.sight.things().contains { $0.role == "Row" && $0.name.contains("Exercise sent") }, "VoiceOver reads it with the position.")
        }
    }

    // MARK: 4: the legs

    private func opensChain(_ user: AppUser) async throws -> StrategyBuilderView {
        try await user.chooses("Trade", "Option Chain")
        #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
        return user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
    }

    @Test("V21: after sending the builder is empty; Undo brings back the legs and no order")
    func emptyAfterSending() async throws {
        try await AppUser.opensKeel { user in
            let pane = try await opensChain(user)
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 2 })
            let orders = user.store.liveOpenOrders.count + user.store.liveCompletedOrders.count
            try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(pane.builder.legRows.count == 2, "The review alone clears nothing.")
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { !pane.builder.hasLegs })
            await user.settle()
            let sent = user.store.liveOpenOrders.count + user.store.liveCompletedOrders.count
            #expect(sent == orders + 1)
            #expect(pane.inlineNote == nil && !user.sees(.named("Undo", in: StrategyBuilderView.self)))
            await user.press("z", .command)
            #expect(await user.waits { pane.builder.legRows.count == 2 && pane.inlineNote == nil })
            #expect(user.store.liveOpenOrders.count + user.store.liveCompletedOrders.count == sent)
        }
    }

    @Test("In Chinese the market of the legs in the review bears the Chinese name of the strategy")
    func nameInChinese() async throws {
        let words = Localizer(language: .simplifiedChinese)
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            try await user.chooses(words.string("menu.trade"), words.string("menu.item.optionChain"))
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let pane = user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
            let name = words.string("options.template.iron-condor")
            try await user.click(.named(name, in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 4 })
            try await user.click(.named(words.string("options.ui.review"), in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let left = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first)
            #expect(await user.waits { user.drawnTexts(in: left).contains { $0.text == name } }, "\(user.drawnTexts(in: left).map(\.text))")
            #expect(!user.drawnTexts(in: left).contains { $0.text.contains("condor") })
        }
    }

    @Test("V16: the Undo of cleared legs goes as soon as another leg is added")
    func undoGoesWithNewLeg() async throws {
        try await AppUser.opensKeel { user in
            let pane = try await opensChain(user)
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 2 })
            try await user.click(.named("Clear", in: StrategyBuilderView.self))
            #expect(await user.waits { !pane.builder.hasLegs && user.store.undoSnapshot.topUndo?.area == KeelStore.strategyNotes("NVDA") })
            for _ in 0..<5 { await user.marketMovesOnce() }
            #expect(user.store.undoSnapshot.topUndo?.area == KeelStore.strategyNotes("NVDA"), "Prices do not take it away.")
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            #expect(await user.waits { pane.builder.legRows.count == 1 && pane.inlineNote == nil })
            #expect(await user.waits { user.store.undoSnapshot.topUndo?.area != KeelStore.strategyNotes("NVDA") })
            #expect(pane.builder.legRows.count == 1)
        }
    }

    // MARK: 5: the order part

    @Test("The shares of a strategy never stand over Buy 100 sh in the row of the price", arguments: [960.0, 1440])
    func sharesBesideThePrice(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 700) { user in
            let pane = try await opensChain(user)
            try await user.click(.named("Covered call", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 2 })
            await user.settle()
            let table = user.controller.tradePageViewController.optionChainViewController.chainTableView
            let buy = try #require(table.spotBuyButtonFrame())
            let shares = user.drawnTexts(in: table).first { $0.text.contains(/^\+[0-9,]+ sh$/) }
            #expect(shares != nil || width < 1000)
            if let shares { #expect(shares.neededSize.width + 8 <= buy.minX, "\(shares) beside \(buy)") }
        }
    }

    @Test("V28: price, time in force, Clear and Review stand at the foot and do not move with the legs", arguments: [900.0, 700])
    func orderPartStands(height: Double) async throws {
        try await AppUser.opensKeel(height: height) { user in
            let pane = try await opensChain(user)
            @MainActor func places() -> [CGRect] {
                [pane.pricePickControl, pane.tifControl, pane.clearButton, pane.reviewButton].map { $0.convert($0.bounds, to: nil) }
            }
            func isSame(_ one: [CGRect], _ other: [CGRect]) -> Bool { zip(one, other).allSatisfy { abs($0.minY - $1.minY) < 0.6 && abs($0.height - $1.height) < 0.6 } }
            try await user.click(.named("Long call", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 1 })
            await user.settle()
            let one = places(), whole = pane.convert(pane.bounds, to: nil)
            #expect(one.allSatisfy { whole.contains($0) }, "\(one) in \(whole)")
            #expect((one.last?.minY ?? 0) - whole.minY < 20, "Review stands at the very foot.")
            for (template, legs) in [("Straddle", 2), ("Iron condor", 4)] {
                try await user.click(.named(template, in: StrategyBuilderView.self))
                #expect(await user.waits { pane.builder.legRows.count == legs })
                await user.settle()
                #expect(isSame(places(), one), "\(template): \(places()), before \(one)")
            }
            try await user.click(.named("Net limit price"))
            await user.press("a", .command)
            await user.type("bad")
            #expect(await user.waits { pane.builder.net.problem != nil })
            #expect(isSame(places(), one), "What is said about the price does not move it.")
        }
    }
}

extension AppUser {
    fileprivate func says(_ part: String) -> Bool { lines.contains { $0.contains(part) } }
    fileprivate var lines: [String] { (sight.things().flatMap { [$0.name, $0.value] } + drawnTexts().map(\.text)).filter { $0.count > 12 } }
}
