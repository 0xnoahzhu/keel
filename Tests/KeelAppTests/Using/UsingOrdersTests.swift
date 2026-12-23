import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// The order window: typing, the keyboard, changing an order. O1 to O4 are findings of `docs/dev/reviews/WALK-1.md`; whoever repairs
/// one takes its `withKnownIssue` away.
@Suite("Using the app: orders")
@MainActor
struct UsingOrdersTests {
    @Test("O1: a click into a field of the order window lets the user type")
    func typesQuantity() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Quantity", in: OrderFormView.self))
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(OrderFormView.self))
            await user.type("250")
            #expect(user.draft?.quantity == 250)
            await user.press(.up)
            #expect(user.draft?.quantity ?? 0 > 250)
        }
    }

    @Test("O2: Modify, a new price and Return lead to the review of the change of this order")
    func modifyOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            // Only drawn: on a selected row Modify… stands near the right end.
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.click(row)
            try await user.click(row.part(0.871, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Review Change"))
        }
    }

    @Test("O3: the order window has the keyboard as soon as it opens, and Tab goes from field to field")
    func orderWindowHasKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            #expect(user.keyboardOwner.isIn(OrderFormView.self))
            let first = user.keyboardOwner
            await user.press(.tab)
            #expect(user.keyboardOwner.isIn(OrderFormView.self))
            #expect(user.keyboardOwner != first)
        }
    }

    @Test("O4: Close Position… closes the selected position, not the last symbol of Trade")
    func closesSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.hasLookedAtMetaAndSelectsNvidia()
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees(.named("on NVDA.", in: OrderReviewView.self)))
            #expect(!user.sees(.named("on META.", in: OrderReviewView.self)))
        }
    }

    @Test("O4: Attach Stop and Target… is for the selected position, not the last symbol of Trade")
    func attachesToSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.hasLookedAtMetaAndSelectsNvidia()
            try await user.chooses("Trade", "Attach Stop and Target…")
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.contract.symbol == "NVDA")
        }
    }

    @Test("O1: what is typed stays while prices move, a second click sets the cursor, and Return reads the price")
    func typedPriceStays() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let price = Spot.named("Limit price", in: OrderFormView.self)
            try await user.click(price)
            await user.type("18")
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(user.keyboardOwner.isIn(OrderFormView.self))
            #expect(user.keyboardOwner.text == "18")
            await user.type("0.5")
            #expect(user.keyboardOwner.text == "180.5")
            try await user.click(price.part(0.98, 0.5))
            await user.type("5")
            #expect(user.keyboardOwner.text == "180.55")
            await user.press(.return)
            #expect(user.draft?.limitPrice == 180.55)
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(user.draft?.limitPrice == 180.55)
        }
    }

    @Test("O1: leaving a field reads it, and the next field is the one that is typed into")
    func leavingReadsField() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.type("1.5k")
            try await user.click(.named("Limit price", in: OrderFormView.self))
            #expect(user.draft?.quantity == 1500)
            #expect(try await user.text(of: .named("Quantity", in: OrderFormView.self)) == "1,500")
            await user.type("181")
            #expect(user.draft?.quantity == 1500)
            #expect(user.draft?.limitPrice == 181)
        }
    }

    @Test("S15, O12: Attach Stop and Target… proposes a stop 3 % away, good till cancelled, for the whole position")
    func protectiveStop() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            let last = try #require(user.last("NVDA"))
            try await user.chooses("Trade", "Attach Stop and Target…")
            #expect(await user.nowSees("Sell NVDA"))
            let draft = try #require(user.draft)
            let stop = try #require(draft.stopPrice)
            #expect(draft.side == .sell)
            #expect(draft.quantity == 600)
            #expect(draft.tif == .gtc)
            #expect(abs(stop / last - 0.97) < 0.003)
        }
    }

    @Test("P7: after Close Position the app says what it sent")
    func saysWhatItSent() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees("Close Position"))
            await user.waits(.seconds(2))
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(await user.nowSees("Sent to IBKR: Sell 100 QQQ") || user.sees(.named("Sell 100 QQQ")))
            #expect(!user.sees("A closing order for QQQ is already working."))
            #expect(user.store.trading.sentNote?.sentence.hasPrefix("Sell 100 QQQ") == true)
        }
    }

    @Test("O11, S10, T18: the order book ends above the footer in the smallest window")
    func bookEndsAboveFooter() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let book = try await user.frame(of: "Order book")
            let column = try await user.frame(of: .kind(OrderLeftChartAndBookView.self))
            let chart = try await user.frame(of: .kind(ChartCanvasView.self, in: OrderLeftChartAndBookView.self))
            #expect(book.maxY <= column.maxY)
            #expect(chart.maxY <= book.minY)
            #expect(book.height >= 200)
        }
    }

    @Test("O14: Undo of a note takes it away, the cross too, and it does not stand in the window of another symbol")
    func notesOfTheDraft() async throws {
        try await AppUser.opensKeel { user in
            let note = Spot.named("Cleared the", in: OrderFormView.self)
            try await user.typesOrder("sell aapl 50 @ 240")
            #expect(await user.nowSees("Sell AAPL"))
            try await user.click(user.button("Clear"))
            #expect(await user.nowSees(note))
            #expect(user.draft?.limitPrice != 240)
            try await user.click(user.button("Undo"))
            #expect(await user.nowMisses(note))
            #expect(user.draft?.limitPrice == 240)
            #expect(user.draft?.quantity == 50)

            try await user.click(user.button("Clear"))
            #expect(await user.nowSees(note))
            try await user.click(user.button("Close"))
            #expect(await user.nowMisses("Sell AAPL"))
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            #expect(!user.sees(note))
            try await user.click(user.button("Close"))
            #expect(await user.nowMisses("Buy NVDA"))
            try await user.typesOrder("sell aapl 50 @ 240")
            #expect(await user.nowSees("Sell AAPL"))
            try await user.click(user.button("Clear"))
            #expect(await user.nowSees(note))
            try await user.click(.named("Dismiss", in: OrderFormView.self))
            #expect(await user.nowMisses(note))
        }
    }

    @Test("O16: the prices in the head of the review go on with the market")
    func headOfReviewIsLive() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("buy 10 nvda")
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            var heads: Set<String> = []
            for _ in 0..<5 {
                await user.marketMovesOnce()
                let last = try #require(user.last("NVDA"))
                let head = try await user.text(of: "Review Order")
                #expect(head.contains(", \(KeelFormat.decimal(last, decimals: 2)), "))
                heads.insert(head)
            }
            #expect(heads.count > 1)
        }
    }

    @Test("O21: a price that Keel proposes follows the market until the user changes it", arguments: ["Stop", "Stop Limit"])
    func proposedStopFollows(type: String) async throws {
        try await AppUser.opensKeel { user in
            // Only drawn: on a selected row Add… is the first of four buttons.
            let row = Spot.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self)
            try await user.click(row)
            try await user.click(row.part(0.813, 0.5))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.kind == .option)
            for (button, side) in [("Buy", OrderSide.buy), ("Sell", .sell), ("Buy", .buy)] {
                try await user.click(.named(button, in: OrderFormView.self))
                await user.marketMovesOnce()
                let draft = try #require(user.draft)
                let quote = try #require(user.store.quote(for: draft.contract))
                #expect(draft.side == side)
                let limit = try #require(draft.limitPrice)
                let near = try #require(side == .buy ? quote.ask : quote.bid)
                #expect(abs(limit - near) < 0.05, "\(button): \(limit), \(near)")  // it stands on a price step
            }
            try await user.picksOrderType(type)
            var proposals: Set<Double> = []
            for _ in 0..<12 {
                await user.marketMovesOnce()
                let draft = try #require(user.draft)
                let last = try #require(user.store.quote(for: draft.contract)?.last)
                let stop = try #require(draft.stopPrice)
                #expect(draft.side == .buy ? stop > last : stop < last)
                #expect(user.button("Review…").isEnabled)
                proposals.insert(stop)
            }
            #expect(proposals.count > 1)

            try await user.click(.named("Stop price", in: OrderFormView.self))
            await user.type("12.5")
            await user.press(.return)
            for _ in 0..<5 { await user.marketMovesOnce() }
            #expect(user.draft?.stopPrice == 12.5)
        }
    }

    @Test("O21: a typed order without a price follows the market, one with a price keeps it")
    func typedOrderWithoutPrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("close nvda")
            #expect(await user.nowSees("Sell NVDA"))
            for _ in 0..<5 {
                await user.marketMovesOnce()
                let draft = try #require(user.draft)
                #expect(draft.limitPrice == user.store.quote(for: draft.contract)?.bid)
            }
            try await user.click(user.button("Close"))
            try await user.typesOrder("buy 10 nvda @ 180")
            #expect(await user.nowSees("Buy NVDA"))
            for _ in 0..<5 { await user.marketMovesOnce() }
            #expect(user.draft?.limitPrice == 180)
        }
    }

    @Test("O23, O24: the palette names an order as it was meant and invents no price")
    func paletteNamesOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesInPalette("close amzn")
            let nothing = try #require(user.controller.commandPalettePopover.viewModel?.groups.first?.rows.first?.order)
            #expect(nothing.summary == "Close AMZN")
            #expect(nothing.sideText == "Close")
            await user.press("a", .command)
            await user.type("buy 100 nvda mit")
            let touched = try #require(user.controller.commandPalettePopover.viewModel?.groups.first?.rows.first?.order)
            #expect(touched.summary == "Buy 100 NVDA, market if touched")
            #expect(!touched.facts.contains { $0.value.contains("0.00") && !$0.value.contains("$") })
        }
    }

    @Test("O25: every figure at the foot of the window stands in full, also in the smallest window", arguments: [1440.0, 960.0])
    func footerIsComplete(width: CGFloat) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.typesOrder("buy 100 nvda @ 180 ext")
            #expect(await user.nowSees("Buy NVDA"))
            let cells = try #require(user.store.orderTicket()).footer.cells
            #expect(cells.contains { $0.title.hasPrefix("Margin outside regular hours") })
            let window = try await user.frame(of: "Buy NVDA").width
            let room = min(1040, window - 24) - 40 - 62
            let layout = ImpactLayout(cells: cells, width: room)
            for (cell, column) in zip(cells, layout.columns) {
                #expect(column.title.joined(separator: " ") == cell.title)
                #expect(column.detail.joined(separator: " ") == cell.detail)
                for line in column.title + column.detail {
                    #expect(KeelTypography.measureSingleLine(line, font: ImpactLayout.smallFont).width <= column.width - 6)
                }
                #expect(KeelTypography.measureSingleLine(cell.value, font: ImpactLayout.valueFont).width <= column.width - 6)
            }
            let end = try #require(layout.columns.last)
            #expect(end.x + end.width <= room + 1)
        }
    }

    @Test("O15: a filled order is shown although the sound of its fill has not ended")
    func fillIsShownWhileSoundPlays() async throws {
        let mac = SlowMac()
        try await AppUser.opensKeel(mac: mac) { user in
            let contract = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
            for count in 1...3 {
                _ = try await user.store.placeOrder(BrokerOrderRequest(contract: contract, side: .buy, orderType: "MKT", quantity: 1))
                #expect(await user.nowSees(.named("Filled \(3 + count)", in: PortfolioTableView.self)))
            }
            #expect(mac.playCount >= 1)
            #expect(!mac.hasEnded, "the app waited for macOS")
        }
    }

    /// The window for a new order of NVDA with the menu of the order types open.
    private func opensTypeMenu(_ user: AppUser) async throws {
        try await user.click(.row("NVDA", in: PortfolioTableView.self))
        await user.press("b")
        #expect(await user.nowSees("Buy NVDA"))
        try await user.click(.named("Order type", in: OrderFormView.self))
        #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
    }

    @Test("O5: Return confirms the review once it can be confirmed")
    func returnConfirmsReview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let before = user.store.effectiveOpenOrders.count + user.store.effectiveCompletedOrders.count
            try await user.click(.at(1168, 762))  // Review…
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            // On a busy Mac the first moment may have passed before the user can press.
            if user.isReviewYoung {
                await user.press(.return)
                #expect(user.sees(.kind(OrderReviewView.self)))
            }
            #expect(await user.waits { !user.isReviewYoung })
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            await user.waits(.seconds(1))
            #expect(user.store.effectiveOpenOrders.count + user.store.effectiveCompletedOrders.count == before + 1)
        }
    }

    @Test("O8: Esc closes the menu of the order types and not the order window")
    func escapeClosesOnlyMenu() async throws {
        try await AppUser.opensKeel { user in
            try await opensTypeMenu(user)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))
            #expect(user.sees("Buy NVDA"))
            #expect(user.draft != nil)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
        }
    }

    @Test("O17: a name with a space can be typed in the menu of the order types")
    func typesNameWithSpace() async throws {
        try await AppUser.opensKeel { user in
            try await opensTypeMenu(user)
            await user.type("stop l")
            #expect(user.sees(.kind(OrderTypeMenuView.self)))
            await user.press(.return)
            #expect(user.draft?.menuEntryId == .stopLimit)
        }
    }

    @Test("O18: after a choice the pop-up button of the order type has the keyboard")
    func popUpKeepsKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await opensTypeMenu(user)
            await user.press(.down)
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))
            #expect(user.draft?.menuEntryId == .market)
            #expect(user.keyboardOwner.isIn(OrderFormView.self))
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            #expect(!user.sees(.kind(OrderReviewView.self)))
        }
    }

    @Test("A6: with short order wording the order window, the review and the question of Cancel use IB's words")
    func shortWordingWhileOpen() async throws {
        var settings = KeelSettings()
        settings.orderWording = .short
        try await AppUser.opensKeel(settings: settings) { user in
            try await user.typesInPalette("buy 100 nvda @ 170")
            await user.press(.return)
            #expect(await user.nowSees("Buy NVDA"))
            #expect(user.seesText("Buy 100 NVDA LMT 170.00 DAY"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            #expect(user.seesText("Buy 100 NVDA LMT 170.00 DAY"))
            await user.press(.escape)
            await user.press(.escape)
            // The same setting, changed while Keel is open.
            try await user.store.changeSetting(.orderWording(.long))
            try await user.typesInPalette("buy 100 nvda @ 170")
            await user.press(.return)
            #expect(await user.nowSees("Buy NVDA"))
            #expect(!user.seesText("LMT 170.00 DAY"))
        }
    }

    @Test("O10: with the short Order wording footer, review and question write the short form", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func shortWording(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language, orderWording: .short)) { user in
            try await user.typesOrder("sell 100 nvda @ 195")
            #expect(await user.waits { user.draft != nil })
            let sentence = (language == .english ? "Sell" : "\u{5356}\u{51FA}") + " 100 NVDA LMT 195.00 DAY"
            #expect(user.store.orderTicket()?.footer.sentence == sentence)
            #expect(await user.nowSees(.named(sentence)))
            try await user.click(user.button(user.store.localizer.string("ticket.action.review")))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.sentence == sentence)
        }
    }

    // MARK: A32: prices on the step, sentences, sums

    @Test("O9: a price between two steps goes no further than the palette, which says what to enter")
    func priceBetweenSteps() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("buy 100 nvda @ 184.005")
            let row = try #require(user.controller.commandPalettePopover.viewModel?.highlightedRow)
            #expect(row.disabledReason == "The price step is 0.01: enter 184.00 or 184.01.")
            #expect(user.draft == nil && !user.sees("Buy NVDA"))
        }
    }

    @Test("O9: a price of ten digits is taken as it was typed")
    func largePrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("buy 100 nvda @ 184")
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("9999999999")
            await user.press(.tab)
            #expect(user.draft?.limitPrice == 9_999_999_999)
            #expect(!user.sees(.named("rounded to", in: OrderFormView.self)))
        }
    }

    @Test("O10: footer and review say that the order waits, that it shows only a part, and that the time is over")
    func waitsAndShowsPart() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("buy 100 amd @ 140")
            #expect(await user.nowSees("Buy AMD"))
            try await user.click("More from IB")
            try await user.click(.named("Good after", in: OrderFormView.self))
            await user.type("10:00 AM")
            await user.press(.tab)
            try await user.click(.named("Show only", in: OrderFormView.self))
            await user.type("20")
            await user.press(.tab)
            let sentence = "Buy 100 AMD, limit 140.00, day order, regular hours (until 4:00 PM ET), not before 10:00 AM ET, showing only 20"
            #expect(await user.nowSees(.named(sentence)))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.sentence == sentence)
            #expect(user.sees(.named("10:00 AM ET is over today", in: OrderReviewView.self)))
        }
    }

    @Test("O13, O20: after an iron condor margin and commission of the account are those of its review")
    func condorCostsWhatItSaid() async throws {
        try await AppUser.opensKeel { user in
            let before = await user.broker.accountFigures()
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.at(1273, 158))  // Iron Condor
            try await user.click(.named("Review…", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
            let preview = try #require(user.store.openedReview()?.review.preview)
            let said = try #require(preview.marginRows.first.flatMap { Double($0.change.dropFirst()) })
            #expect(said > 100 && said < 500)
            #expect(preview.lines.contains { $0.value == "Est. $2.60 \u{2013} $4.40" })
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { user.store.effectivePositions.filter { $0.contract.symbol == "NVDA" }.count == 5 })
            let after = await user.broker.accountFigures()
            #expect(abs(after.initialMargin - before.initialMargin - said) < 6, "\(after.initialMargin - before.initialMargin) \(said)")
            let paid = await user.broker.executions(lastNDays: 1).filter { $0.contract.kind == .option }.reduce(0) { $0 + ($1.commission ?? 0) }
            #expect(abs(paid - 2.60) < 0.001)
        }
    }

    @Test("O20: footer and review of an option order name one commission")
    func oneCommission() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            try await user.click(.row("Add to Position…"))
            #expect(await user.waits { user.store.orderTicket() != nil })
            let footer = try #require(user.store.orderTicket()?.footer.cells.first { $0.id == "commission" }?.value)
            try await user.click(user.button("Review…"))
            #expect(await user.waits { user.store.openedReview()?.review.preview.lines.isEmpty == false })
            let review = user.store.openedReview()?.review.preview.lines.first { $0.id == "commission" }?.value
            #expect(footer == "Est. $1.00 \u{2013} $1.10" && review == footer, "\(footer) \(review ?? "none")")
        }
    }

    // MARK: - A35: a typed order is never another order

    @Test("orders-2, 3, 5, 9, 10: a line that Keel does not understand in full says so, and Return opens nothing")
    func unclearLinesAreRefused() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesInPalette("")
            for (line, reason) in [
                ("sell 50 aapl stp 215 mkt", "\u{201C}stp 215\u{201D} cannot protect this market order"),
                ("sell 100 nvda moc stp 170", "\u{201C}stp 170\u{201D} does not fit"),
                ("sell 100 nvda if nvda is below 180", "\u{201C}if nvda is below 180\u{201D} is not a condition"),
                ("close nvda 1000", "You hold 600 NVDA: a closing order cannot be larger."),
                ("buy 100 amd $500", "Two sizes typed (\u{201C}$500\u{201D}, \u{201C}100\u{201D})"),
                ("buy 5 nvda 185c", "Options are not typed here"),
                ("sell all nvda", "\u{201C}all\u{201D} is not understood")
            ] {
                await user.press("a", .command)
                await user.type(line)
                #expect(await user.waits { user.seesText(reason) }, "\(line)")
                await user.press(.return)
                await user.marketMovesOnce()
                #expect(!user.sees(.kind(OrderFormView.self)) && user.draft == nil, "\(line)")
            }
        }
    }

    @Test("orders-2, 3: the window holds exactly the order that was typed", arguments: [
        ("sell 50 nvda stp 170", "STP", nil, 170, nil, nil), ("sell 50 nvda stp 170 @ 169.5", "STP LMT", 169.5, 170, nil, nil),
        ("buy 10 nvda mkt stop 175", "MKT", nil, nil, 175, nil), ("sell 50 nvda @ 190 if nvda <= 180", "LMT", 190, nil, nil, 180)
    ] as [(String, String, Double?, Double?, Double?, Double?)])
    func windowHoldsTheTypedOrder(line: String, type: String, limit: Double?, stop: Double?, bracket: Double?, condition: Double?) async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder(line)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.marketMovesOnce()
            let draft = try #require(user.draft)
            #expect(draft.orderType == type && draft.quantity == (line.hasPrefix("buy") ? 10 : 50))
            if type != "MKT" { #expect(draft.limitPrice == limit) }
            #expect(draft.stopPrice == stop)
            #expect((draft.hasBracket ? draft.bracketStopPrice : nil) == bracket)
            #expect(draft.conditions.first?.threshold == condition)
        }
    }

    @Test("orders-4: a line that needs a price which Keel does not have asks for it, and is read again when it comes")
    func missingPriceIsAskedFor() async throws {
        try await AppUser.opensKeel { user in
            // A stock that a search has just found: Keel knows it, its price nobody has asked for.
            let contract = try #require(try await user.broker.searchSymbols(query: "PLD").first { $0.contract.symbol == "PLD" }?.contract)
            user.store.addKnownContract(contract)
            #expect(user.store.quote(for: contract) == nil)
            // Far under any price: a stop limit for a sale once the price is known.
            try await user.typesInPalette("sell 1 \(contract.symbol) stp 1.10 @ 1.05")
            #expect(await user.waits { user.store.quote(for: contract)?.last != nil })
            await user.press(.return)
            #expect(await user.waits { user.draft?.orderType == "STP LMT" })
            #expect(user.draft?.stopPrice == 1.10 && user.draft?.limitPrice == 1.05)
        }
    }

    @Test("orders-5: a close that is made larger in the window is refused there")
    func closeStaysAClose() async throws {
        try await AppUser.opensKeel { user in
            try await user.typesOrder("close nvda")
            #expect(await user.nowSees("Sell NVDA"))
            #expect(await user.waits { user.button("Review\u{2026}").isEnabled })
            for (size, isEnabled) in [("1000", false), ("600", true)] {
                try await user.click(.named("Quantity", in: OrderFormView.self))
                await user.press("a", .command)
                await user.type(size)
                await user.press(.tab)
                #expect(await user.waits { user.button("Review\u{2026}").isEnabled == isEnabled }, "\(size)")
                #expect(user.seesText("a closing order cannot be larger") != isEnabled)
            }
        }
    }

    @Test("orders-8: Close Position names a stop of another program that goes on working")
    func closeNamesForeignOrders() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stop = try Order(
                orderId: 77, clientId: 7, contract: nvda, side: .sell, orderType: "STP", totalQuantity: 600, auxPrice: 165, status: .submitted
            )
            await user.broker.say([.orderUpdated(stop)])
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.clientId == 7 } })
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees("Close Position"))
            #expect(await user.waits { user.seesText("Closing leaves Sell stop 165.00 \u{00D7} 600 working. It was placed in another app") })
            #expect(user.seesText("Closing cancels your"))
            #expect(!user.button("Confirm").isEnabled)
            try await user.ticksAllWarnings()
        }
    }
}

extension AppUser {
    /// The open review does not take a confirmation yet.
    var isReviewYoung: Bool {
        (store.openedReview()?.review.arming.elapsedSeconds ?? 0) < ReviewArmingState.requiredArmingDelaySeconds
    }

    fileprivate func hasLookedAtMetaAndSelectsNvidia() async throws {
        try await chooses("View", "Trade")
        try await click(.row("META", in: ListPaneView.self))
        try await chooses("View", "Portfolio")
        try await click(.row("NVDA", in: PortfolioTableView.self))
    }

    fileprivate func last(_ symbol: String) -> Double? {
        store.equityOrIndexContract(forSymbol: symbol).flatMap { store.quote(for: $0)?.last }
    }

    fileprivate func typesInPalette(_ text: String) async throws {
        await press("k", .command)
        try await click(.kind(NSTextField.self, in: CommandPalettePopover.self))
        await type(text)
    }

    fileprivate func typesOrder(_ text: String) async throws {
        try await typesInPalette(text)
        await press(.return)
    }

    fileprivate func picksOrderType(_ title: String) async throws {
        try await click(.named("Order type", in: OrderFormView.self))
        // As in every menu, letters find an entry, the arrow goes on from there and the space bar would choose.
        let words = title.components(separatedBy: " ")
        await type(words[0])
        if words.count > 1 { await press(.down) }
        await press(.return)
        #expect(await nowSees(.named("Order type: \(title)", in: OrderFormView.self)))
    }

    /// The boxes of the review that must be ticked before it can be confirmed.
    func ticksAllWarnings() async throws {
        await waits(.seconds(2))
        for box in sight.things().filter({ $0.role == "CheckBox" }) { try await click(.named(box.name, in: OrderReviewView.self)) }
        #expect(await waits { self.button("Confirm").isEnabled })
    }
}

extension AppUser {
    /// The button with this text on it.
    func button(_ title: String) -> KeelButton {
        let all = sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }
        return all.last { $0.title == title } ?? KeelButton(title: "missing: \(title)")
    }

    func click(_ button: KeelButton) async throws { try await click(.view(button)) }
}

extension AppUser {
    /// Whether a text on show contains `part`, drawn or read by VoiceOver.
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
