import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A88 in the opened app: a condition on any stock, the drafts and tags of the small chart, a review whose market moves, the menu
/// `Order type` for VoiceOver, and the columns of the orders.
@Suite("Using the app: what orders are called")
@MainActor
struct UsingWhatOrdersAreCalledTests {
    @Test("ORDERS-1: a stock in no list and no position is taken as a condition; a made-up symbol is refused")
    func conditionOnAnyStock() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.knownContract(forSymbol: "COST") == nil)
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click("More from IB")
            try await user.click(user.button("Edit\u{2026}"))
            let symbol = Spot.named("Symbol", in: OrderConditionsPopover.self)
            try await user.click(symbol)
            await user.press("a", .command)
            await user.type("XQZJ")
            #expect(await user.waits { user.seesText("Unknown symbol.") })
            try await user.click(symbol)
            await user.press("a", .command)
            await user.type("cost")
            #expect(await user.waits { user.seesText("Last ") && !user.seesText("Unknown symbol.") })
            // The matches lie over the price until one is chosen (A120).
            await user.press(.return)
            try await user.click(Spot.named("Price", in: OrderConditionsPopover.self))
            await user.press("a", .command)
            await user.type("900")
            await user.press(.return)
            #expect(await user.waits { user.draft?.conditions.first?.symbol == "COST" })
            try await user.click(user.button("Review\u{2026}"))
            #expect(await user.waits { user.store.openedReview() != nil })
            #expect(user.store.openedReview()?.review.sentence.contains("COST is") == true)
            #expect(await user.waits { user.seesText("COST is") })
        }
    }

    @Test("REH-O13, REH-O11: the draft has the colour of its side; in the small chart only the draft and the two nearest orders are written out")
    func tagsOfTheSmallChart() async throws {
        try await AppUser.opensKeel { user in
            // Enough of them near the draft that some have to be short.
            let stock = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            for price in [183.0, 182, 181, 180] {
                _ = try await user.store.placeOrder(BrokerOrderRequest(contract: stock, side: .buy, orderType: "LMT", quantity: 5, limitPrice: price, tif: .day))
            }
            #expect(await user.waits { user.store.effectiveOpenOrders.filter { $0.contract.symbol == "NVDA" }.count >= 4 })
            for side in [OrderSide.buy, .sell] {
                try await user.opensOrder(.init(side, 100, "NVDA", limit: 184))
                #expect(await user.nowSees(side == .buy ? "Buy NVDA" : "Sell NVDA"))
                await user.settle()
                let chart = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView).chartCanvasView.model
                let draft = try #require(chart.lines.first { $0.id.hasPrefix("draft") })
                #expect(draft.tone == (side == .buy ? .draftBuy : .draftSell))
                #expect(draft.label.contains(side == .buy ? "Buy" : "Sell"))
                let orders = chart.lines.filter { $0.id.hasPrefix("order.") }.sorted { abs($0.price - draft.price) < abs($1.price - draft.price) }
                #expect(orders.count >= 4)
                for (index, line) in orders.enumerated() {
                    #expect(line.label.contains(where: \.isLetter) == (index < 2), "\(index): \(line.label)")
                }
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)))
            }
        }
    }

    @Test("REH-O14: while the review is open its Now follows the market")
    func reviewFollowsTheMarket() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", "MTL"))
            try await user.click(user.button("Review\u{2026}"))
            #expect(await user.waits { user.store.openedReview() != nil })
            @MainActor func now() -> String? { user.store.openedReview()?.review.details.first { $0.label == "Now" }?.value }
            let before = try #require(now())
            #expect(user.seesText(before))
            for _ in 0..<40 where now() == before { await user.marketMovesOnce() }
            let after = try #require(now())
            #expect(after != before)
            #expect(await user.waits { user.seesText(now() ?? "?") })
        }
    }

    @Test("REH-O12: the menu Order type gives VoiceOver its eighteen types with their names, and one of them can be pressed there")
    func menuForVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(.named("Order type"))
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            let menu = try #require(user.sight.views(of: OrderTypeMenuView.self).first as? OrderTypeMenuView)
            let entries = (menu.accessibilityChildren() ?? []).compactMap { $0 as? KeelChoiceElement }.filter { $0.accessibilityRole() == .menuItem }
            #expect(entries.count == 18)
            #expect(entries.allSatisfy { $0.accessibilityLabel()?.isEmpty == false && $0.accessibilityFrameInParentSpace().height > 10 })
            #expect(entries.filter { $0.isAccessibilitySelected() }.map { $0.accessibilityLabel() } == ["Limit"])
            let stop = try #require(entries.first { $0.accessibilityLabel() == "Stop Limit" })
            #expect(stop.accessibilityPerformPress())
            #expect(await user.waits { user.draft?.menuEntryId == .stopLimit })
        }
    }

    @Test("REH-O12: the menu of the lock screen gives VoiceOver its stocks, and one of them can be pressed there")
    func menuOfTheLockForVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            try await user.click(.kind(LockStockPickerButton.self))
            #expect(await user.waits { user.sight.things().contains { $0.role == "MenuItem" } })
            let stocks = user.sight.things().filter { $0.role == "MenuItem" }
            #expect(stocks.count > 3 && Set(stocks.map(\.name)).count == stocks.count)
            #expect(stocks.allSatisfy { $0.name.contains(", ") && $0.frame.height > 10 }, "\(stocks)")
            let other = try #require(stocks.last { $0.value != "1" })
            try await user.click(.named(other.name))
            #expect(await user.waits { !user.sight.things().contains { $0.role == "MenuItem" } })
            let symbol = try #require(other.name.split(separator: ",").first.map(String.init))
            #expect(user.sees(.named(symbol)) || user.seesText(symbol))
        }
    }

    @Test("REH-O6: a long name of an order type does not push away time in force and hours", arguments: [1440.0, 1280.0])
    func timesStay(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 900) { user in
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let request = BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100, auxPrice: 2.35, trailStopPrice: 170.05,
                limitPriceOffset: 0.15, tif: .gtc
            )
            _ = try await user.store.placeOrder(request)
            #expect(await user.waits { user.store.effectiveOpenOrders.contains { $0.orderType == "TRAIL LIMIT" } })
            try await user.click(.named("Orders \(user.store.effectiveOpenOrders.count)"))
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView.ordersTableView
            let heads = table.tableColumns.map(\.title)
            #expect(heads.contains("TIF") && heads.contains("Hours"), "\(heads)")
            // The state is still read, and the columns end inside the table.
            #expect(table.tableColumns.allSatisfy { $0.width >= 24 })
            let row = try #require(table.tableColumns.firstIndex { $0.title == "State" })
            #expect(table.tableColumns[row].width >= 70)
        }
    }

    // MARK: - What the rehearsal of the orders found last

    @Test("REH-O21: selling shares that are held attaches nothing; stop and target switched on by hand say what they do and ask for a tick")
    func reducingOrder() async throws {
        var settings = KeelSettings()
        settings.attachBracketByDefault = true
        try await AppUser.opensKeel(settings: settings) { user in
            let held = try #require(user.store.effectivePositions.first { $0.contract.kind != .option && $0.quantity > 0 }).contract.symbol
            try await user.click(.row(held, in: PortfolioTableView.self))
            await user.press("s")
            #expect(await user.waits { user.draft?.side == .sell })
            #expect(user.draft?.hasBracket == false)
            await user.press("a", .command)
            await user.type("10")
            #expect(await user.waits { user.draft?.quantity == 10 })
            #expect(user.draft?.hasBracket == false)
            try await user.click(.named("Stop and target", in: OrderFormView.self))
            #expect(await user.waits { user.seesText("buy 10 shares back when their price comes.") })
            #expect(!user.seesText("Loss at the stop") && !user.seesText("At the stop"))
            try await user.click(user.button("Review\u{2026}"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.store.openedReview()?.review.arming.previewPhase != .asking })
            let warning = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "reenter" })
            #expect(warning.mustTick)
            #expect(user.seesText("buy 10 shares back when their price comes."))
            #expect(user.button("Confirm")?.isEnabled == false)
        }
    }

    @Test("REH-O35: Review\u{2026} of the Modify popover and Done of a condition stay where they are while a price is typed")
    func buttonsStay() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            let row = Spot.row("AAPL", in: PortfolioTableView.self)
            try await user.hover(over: row)
            try await user.click(row.part(0.886, 0.5))
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            @MainActor func place(_ title: String) throws -> CGRect {
                let button = try #require(user.button(title))
                return button.convert(button.bounds, to: nil)
            }
            let review = try place("Review\u{2026}")
            for price in ["135", "135.123", "abc", "1350", ""] {
                await user.press("a", .command)
                if price.isEmpty { await user.press(.delete) } else { await user.type(price) }
                await user.settle()
                #expect(try place("Review\u{2026}") == review, "\(price)")
            }
            await user.press(.escape)

            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click("More from IB")
            try await user.click(user.button("Edit\u{2026}"))
            let done = try place("Done")
            try await user.click(Spot.named("Price", in: OrderConditionsPopover.self))
            await user.press("a", .command)
            await user.type("620")
            #expect(await user.waits { user.seesText("Send only when SPY") })
            #expect(try place("Done") == done)
            try await user.click(user.button("Done"))
            #expect(await user.waits { user.draft?.conditions.first?.threshold == 620 })
            #expect(user.seesText("Waits for SPY above 620.00."))
            #expect(!user.seesText("Working now"))
        }
    }

    @Test("REH-O29: a typed part of a share says what became of it, and the button below it takes the click that leaves the field")
    func partOfAShare() async throws {
        try await AppUser.opensKeel { user in
            let held = try #require(user.store.effectivePositions.first { $0.contract.kind != .option && $0.quantity > 10 })
            try await user.opensOrder(.init(.sell, 100, held.contract.symbol))
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("10.5")
            await user.press(.tab)
            #expect(await user.waits { user.seesText("Whole shares only: 10 = $") })
            #expect(user.draft?.quantity == 10)
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("7.5")
            try await user.click(.named("50%", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.quantity == max(1, (abs(held.quantity) / 2).wholeShares) })
        }
    }

    @Test("REH-O22: an order that waits says for what in its row and in the preview, and never that it works now", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func waitingOrder(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
            let request = BrokerOrderRequest(
                contract: msft, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 440, tif: .day, goodAfterTime: "2:30 PM",
                conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 1_620)]
            )
            _ = try await user.store.placeOrder(request)
            #expect(await user.waits { user.store.effectiveOpenOrders.contains { $0.goodAfterTime != nil } })
            let words = language == .english ? "Waits for SPY above 1,620.00 and 2:30 PM ET" : "SPY \u{9AD8}\u{4E8E} 1,620.00"
            let count = " \(user.store.effectiveOpenOrders.count)"
            let tab = try #require(user.sight.things().first { $0.name.hasSuffix(count) && $0.role == "RadioButton" })
            try await user.click(.named(tab.name))
            await user.settle()
            #expect(user.seesText(words))
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            let head = try #require(user.sight.views(of: PeekCommandBarView.self).first?.superview)
            #expect(await user.waits { user.sight.things().contains { $0.view.isDescendant(of: head) && $0.name.contains(words) } })
            try await user.click(.named(user.store.localizer.string("peek.tab.details")))
            #expect(await user.waits { user.seesText(language == .english ? "\(words). Ends at 4:00 PM ET." : words) })
            #expect(!user.seesText("Working now") && !user.seesText(user.store.localizer.string("ticket.fact.workingNow")))
        }
    }
}

extension AppUser {
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.replacing("\u{00A0}", with: " ").contains(part) }
    }
}
