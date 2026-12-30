import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// The order window: typing, the keyboard, changing an order. O1 to O4 are findings of `docs/dev/reviews/WALK-1.md`.
@Suite("Using the app: orders")
@MainActor
struct UsingOrdersTests {
    @Test("While the order window is open, a key draws only the strip that it changes, not the whole window again")
    func drawsOnlyWhatChanged() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", [.command])
            await user.press("b")
            await user.settle()
            let sheet = user.controller.orderWindowSheetController
            let whole = sheet.timesDrawnWhole
            #expect(whole > 0)
            await user.type("150")
            await user.settle()
            #expect(user.seesText("150"))
            #expect(sheet.timesDrawnWhole == whole)
        }
    }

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
            try await user.click(row.part(0.886, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Review Change"))
        }
    }

    @Test("A57: 24/7 is chosen, reviewed and sent, and the order stands in Orders with its hours")
    func sendsAnOrderAroundTheClock() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            // Below the market, so that the order stays in the list.
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.type("170.5")
            await user.press(.tab)
            try await user.click(.named("24/7", in: OrderFormView.self))
            #expect(user.draft?.tradingHours == .always)
            #expect(await user.waits { user.seesText("Working now. Ends at 8:00 PM ET. GTC goes on through the weekend.") })
            try await user.click(.named("GTC", in: OrderFormView.self))
            #expect(await user.waits { user.seesText("Working now, day and night, weekends too, until it fills or you cancel it.") })
            try await user.click(.named("Review\u{2026}"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let review = try #require(user.store.openedReview()).review
            #expect(review.sentence.hasSuffix("limit 170.50, good till cancelled, 24/7"), "\(review.sentence)")
            #expect(review.warnings.contains { $0.text == "Can fill at any hour, weekends too, when few trade and spreads are wide." })
            #expect(await user.waits { !user.isReviewYoung })
            await user.press(.return)
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.limitPrice == 170.5 && $0.includeEarly && $0.tif == .gtc } })
            try await user.click("Orders 5")
            #expect(await user.nowSees(.row("170.50", in: PortfolioTableView.self)))
        }
    }

    @Test("A57: on a Saturday the toolbar names the weekend, and the order window says when each choice of hours begins")
    func ordersAtAWeekend() async throws {
        // Nobody touches the Mac for a day: it must not lock itself.
        try await AppUser.opensKeel(settings: KeelSettings(autoLockTimeout: .never)) { user in
            user.clock.setNow(TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 12, minute: 0))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(user.store.toolbarStatus.sessionStatusText == "Weekend, until Sunday 9:00 PM ET")
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.waits { user.seesText("Starts Monday 9:30 AM ET.") })
            try await user.click(.named("Extended hours", in: OrderFormView.self))
            #expect(await user.waits { user.seesText("Starts Sunday 9:00 PM ET.") })
            try await user.click(.named("24/7", in: OrderFormView.self))
            #expect(await user.waits { user.seesText("Working now, through the weekend. Ends Monday 8:00 PM ET.") })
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

    @Test("O4: Modify Stop… is for the selected position, not the last symbol of Trade: NVDA has a stop at work")
    func attachesToSelectedPosition() async throws {
        try await AppUser.opensKeel { user in
            try await user.hasLookedAtMetaAndSelectsNvidia()
            try await user.chooses("Trade", "Modify Stop…")
            #expect(await user.waits { user.store.orderInChange != nil })
            #expect(user.store.orderInChange?.id == "o1")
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

    @Test("S15, O12: Add Stop… proposes a stop 2 % from the bid as the preview does, good till cancelled, for the whole position")
    func protectiveStop() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            let bid = try #require(user.store.quote(for: Contract.stock("MSFT"))?.bid)
            try await user.chooses("Trade", "Add Stop…")
            #expect(await user.nowSees("Sell MSFT"))
            let draft = try #require(user.draft)
            let stop = try #require(draft.stopPrice)
            #expect(draft.side == .sell)
            #expect(draft.quantity == 120)
            #expect(draft.tif == .gtc)
            #expect(abs(stop / bid - 0.98) < 0.0005)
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
            #expect(await user.waits { !user.notes("Sent: Sell 100 QQQ").isEmpty }, "\(user.store.toldNotices.map(\.spoken))")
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

    @Test("O14, A124: Clear says nothing and offers nothing, and Undo of the menu Edit brings the draft back")
    func clearedDraft() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.sell, 50, "AAPL", limit: 240))
            #expect(await user.nowSees("Sell AAPL"))
            try await user.click(user.button("Clear"))
            #expect(await user.waits { user.draft?.limitPrice != 240 })
            #expect(!user.sees(.named("Cleared the", in: OrderFormView.self)) && !user.sees("Undo") && user.notes("Cleared").isEmpty)
            #expect(user.store.undoSnapshot.topUndo?.area == KeelStore.draftNotes)
            #expect(await user.store.performUndo())
            #expect(await user.waits { user.draft?.limitPrice == 240 && user.draft?.quantity == 50 })
        }
    }

    @Test("O16: the prices in the head of the review go on with the market")
    func headOfReviewIsLive() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 10, "NVDA"))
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
            try await user.click(row.part(0.831, 0.5))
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
                #expect(user.button("Review…")?.isEnabled == true)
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

    @Test("O21: an order that proposes its price follows the market, one with a price keeps it")
    func proposedPriceFollows() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(closing: 600, "NVDA"))
            #expect(await user.nowSees("Sell NVDA"))
            for _ in 0..<5 {
                await user.marketMovesOnce()
                let draft = try #require(user.draft)
                #expect(draft.limitPrice == user.store.quote(for: draft.contract)?.bid)
            }
            try await user.click("Close this panel")
            try await user.opensOrder(.init(.buy, 10, "NVDA", limit: 180))
            #expect(await user.nowSees("Buy NVDA"))
            for _ in 0..<5 { await user.marketMovesOnce() }
            #expect(user.draft?.limitPrice == 180)
        }
    }

    @Test("O25: every figure at the foot of the window stands in full, also in the smallest window", arguments: [1440.0, 960.0])
    func footerIsComplete(width: CGFloat) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 180, hours: .extended))
            #expect(await user.nowSees("Buy NVDA"))
            // The longest title comes with a figure of IBKR, in the review alone (`REH-O16`).
            let formCells = try #require(user.store.orderTicket()).footer.cells
            #expect(!formCells.contains { $0.id == "outsideMargin" })
            let cells = formCells + [TicketImpactCell(
                id: "outsideMargin", title: "Margin outside regular hours (IBKR estimate)", value: "$96,904.50", detail: "Preview", tone: .neutral
            )]
            let window = try await user.frame(of: "Buy NVDA").width
            let room = min(1060, window - 24) - 40 - 62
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
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 170))
            #expect(await user.nowSees("Buy NVDA"))
            #expect(user.seesText("Buy 100 NVDA LMT 170.00 DAY"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            #expect(user.seesText("Buy 100 NVDA LMT 170.00 DAY"))
            await user.press(.escape)
            await user.press(.escape)
            // The same setting, changed while Keel is open.
            try await user.store.changeSetting(.orderWording(.long))
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 170))
            #expect(await user.nowSees("Buy NVDA"))
            #expect(!user.seesText("LMT 170.00 DAY"))
        }
    }

    @Test("O10: with the short Order wording footer, review and question write the short form", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func shortWording(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language, orderWording: .short)) { user in
            try await user.opensOrder(.init(.sell, 100, "NVDA", limit: 195))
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

    @Test("O9: a price between two steps is refused at its field, which says what to enter")
    func priceBetweenSteps() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184.005))
            #expect(await user.nowSees("Buy NVDA"))
            #expect(await user.waits { user.seesText("The price step is 0.01: enter 184.00 or 184.01.") })
            #expect(user.button("Review\u{2026}")?.isEnabled == false)
        }
    }

    @Test("O9: a price of ten digits is taken as it was typed")
    func largePrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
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
            try await user.opensOrder(.init(.buy, 100, "AMD", limit: 140))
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
            #expect(user.sees(.named("10:00 AM ET has passed today", in: OrderReviewView.self)))
        }
    }

    @Test("O13, O20: after an iron condor margin and commission of the account are those of its review")
    func condorCostsWhatItSaid() async throws {
        try await AppUser.opensKeel { user in
            let before = await user.broker.accountFigures()
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Iron condor"))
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
            let paid = await user.broker.executions().filter { $0.contract.kind == .option }.reduce(0) { $0 + ($1.commission ?? 0) }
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
            // Two cents of the range are the fee of a sale (A75).
            #expect(footer == "Est. $1.02 \u{2013} $1.12" && review == footer, "\(footer) \(review ?? "none")")
        }
    }

    // MARK: - A35: a close stays a close

    @Test("orders-5: a close that is made larger in the window is refused there")
    func closeStaysAClose() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(closing: 600, "NVDA"))
            #expect(await user.nowSees("Sell NVDA"))
            #expect(await user.waits { user.button("Review\u{2026}")?.isEnabled == true })
            for (size, isEnabled) in [("1000", false), ("600", true)] {
                try await user.click(.named("Quantity", in: OrderFormView.self))
                await user.press("a", .command)
                await user.type(size)
                await user.press(.tab)
                #expect(await user.waits { user.button("Review\u{2026}")?.isEnabled == isEnabled }, "\(size)")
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
            #expect(await user.waits { user.seesText("Closing leaves Sell stop 165.00 \u{00D7} 600 working. It was placed in another app") && user.button("Confirm") != nil })
            #expect(user.seesText("Closing cancels your"))
            #expect(user.button("Confirm")?.isEnabled == false)
            try await user.ticksAllWarnings()
        }
    }

    // MARK: - A44: the lists of Portfolio say everything they know

    @Test("N41, N42: an order that IBKR rejects stands under Orders with its reason, and its notification names it and leads to it", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func rejectedOrderIsListed(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let isEnglish = language == .english, words = user.store.localizer
            try await user.sends(.init(.buy, 1_000_000, "AAPL", limit: 221))
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.outcome == .rejected } })
            try await user.clicksTab("orders")
            let row = Spot.row("1,000,000", in: PortfolioTableView.self)
            let text = try await user.text(of: row)
            for part in [isEnglish ? "Buy limit 221.00" : "\u{4E70}\u{5165}\u{9650}\u{4EF7} 221.00", "AAPL", "IBKR", "55,403,278.00"] {
                #expect(text.contains(part), "\(part) in \(text)")
            }

            // The notification names the order, and its button leads to the row.
            let item = try #require(user.store.notificationEntries.map(\.item).first { $0.kind == .reject && $0.title.contains("1,000,000") })
            #expect(item.title == "Order rejected \u{00B7} Buy 1,000,000 AAPL limit 221.00")
            let title = user.store.engineText.title(of: item)
            #expect(isEnglish ? title == item.title : foreignWords(in: title).isEmpty, "\(title)")
            await user.press("n", [.command, .shift])
            #expect(await user.waits { user.seesText(title) })
            try await user.click(user.button(words.string("notifications.go.orders")))
            #expect(await user.waits { user.store.navigation.page == .portfolio })
            #expect(await user.nowSees(row))
            let order = try #require(user.store.liveCompletedOrders.first { $0.outcome == .rejected }?.order)
            #expect(await user.waits { user.store.selection == .cancelledOrder(id: order.id) }, "the row of the order is not selected")

            // The menu of the row takes it off the list.
            try await user.rightClick(row)
            try await user.click(.row(words.string("portfolio.menu.clearRejectedOrder"), in: KeelMenuView.self))
            #expect(await user.nowMisses(row))
        }
    }

    @Test("N42: Show in Orders in the preview of a rejection leads to the rejected order, also when it was a stop", arguments: [
        WindowOrder(.buy, 1_000_000, "AAPL", limit: 221), WindowOrder(.buy, 1_000_000, "AAPL", "STP", stop: 230)
    ])
    func previewLeadsToRejectedOrder(line: WindowOrder) async throws {
        try await AppUser.opensKeel { user in
            try await user.sends(line)
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.outcome == .rejected } })
            let order = try #require(user.store.liveCompletedOrders.first { $0.outcome == .rejected }?.order)
            let item = try #require(user.store.notificationEntries.map(\.item).first { $0.kind == .reject && $0.title.contains("1,000,000") })
            await user.press("n", [.command, .shift])
            #expect(await user.waits { user.seesText(item.title) })
            try await user.click(.named(item.title, in: NotificationListView.self))
            await user.press(.space)
            try await user.click(.named(user.store.localizer.string("notifications.go.orders"), in: PeekCommandBarView.self))
            #expect(await user.waits { user.store.selection == .cancelledOrder(id: order.id) })
            #expect(user.store.navigation.page == .portfolio && user.draft == nil)
            #expect(await user.nowSees(.row("1,000,000", in: PortfolioTableView.self)))
        }
    }

    @Test("N43: the x of a parked change drops it, and its words open the review; under the pointer both end left of the buttons, the words cut with an ellipsis", arguments: [1440.0, 960])
    func parkedChangeCanBeDropped(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            try await user.clicksTab("orders")
            let row = Spot.row("NVDA", in: PortfolioTableView.self)
            try await user.click(row)
            let table = user.controller.portfolioPageViewController.tableView.ordersTableView
            if width > 1_000 {
                try await user.click(row.part(0.886, 0.5))
            } else {
                // Under A165, at 960 wide the chosen order row places Modify… on its second line (66 pt).
                let ordId = try #require(user.controller.portfolioPageViewController.viewModel.ordersTab.workingRows.first { $0.underlyingSymbol == "NVDA" }?.orderId)
                let modRect = try #require(table.modifyButtonRect(forOrderId: ordId))
                let modPt = table.convert(CGPoint(x: modRect.midX, y: modRect.midY), to: user.window.contentView)
                try await user.click(.at(modPt.x, modPt.y))
            }
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            await user.press(.tab)
            await user.press("a", .command)
            await user.type("700")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))

            @MainActor func parked() -> String? {
                user.controller.portfolioPageViewController.viewModel.ordersTab.workingRows
                    .first { $0.underlyingSymbol == "NVDA" }?.pendingModification?.summaryChipText
            }
            let words = try #require(parked())
            let ordId = try #require(user.controller.portfolioPageViewController.viewModel.ordersTab.workingRows.first { $0.underlyingSymbol == "NVDA" }?.orderId)
            @MainActor func place(_ rect: CGRect) -> Spot {
                let point = table.convert(CGPoint(x: rect.midX, y: rect.midY), to: user.window.contentView)
                return .at(point.x, point.y)
            }
            // Away from the row the words stand whole.
            try await user.hover(over: .kind(KeelTabBar.self))
            await user.settle()
            #expect(user.drawnTexts().contains { $0.text == words && !$0.isCutOff }, "\(words)")
            let wholeWidth = KeelTypography.measureSingleLine(words, font: KeelTypography.systemFont(ofSize: 13, weight: .semibold)).width

            // Under the pointer the change ends left of the row's buttons (A225): the words are cut with "…" where they have
            // no room, the × stands right behind them, and nothing of it lies under a button.
            @MainActor func hoversRow() async throws -> (words: CGRect?, drop: CGRect, buttons: [CGRect]) {
                try await user.hover(over: row.part(0.15, 0.5))
                await user.settle()
                let shown = try #require(table.shownParkedChange(forOrderId: ordId), "The × of the parked change must be shown at \(width)")
                #expect(!shown.buttons.isEmpty, "The row under the pointer has its buttons at \(width)")
                let firstButton = shown.buttons.map(\.minX).min() ?? .infinity
                #expect(shown.drop.maxX <= firstButton - 4 + 0.5, "× \(shown.drop) must end left of the buttons at \(width)")
                for button in shown.buttons {
                    #expect(!shown.drop.intersects(button), "× \(shown.drop) under button \(button) at \(width)")
                    if let w = shown.words { #expect(!w.intersects(button), "words \(w) under button \(button) at \(width)") }
                }
                if let w = shown.words { #expect(abs(w.maxX - shown.drop.minX) <= 0.5, "The × stands right behind the words") }
                let dropInWindow = table.convert(CGPoint(x: shown.drop.midX, y: shown.drop.midY), to: nil)
                #expect(user.controller.portfolioPageViewController.tableView.hasShownControl(atWindowPoint: dropInWindow),
                        "The × must be hittable at \(width)")
                return shown
            }
            let shown = try await hoversRow()
            if width < 1_000 {
                // At 960 the words and the × do not stand whole left of the buttons: the words are cut, or only the × is left.
                #expect(shown.words.map { $0.width < wholeWidth } ?? true, "\(String(describing: shown.words)) of \(wholeWidth)")
            }
            if let w = shown.words {
                try await user.click(place(w))
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderReviewView.self)))
                #expect(parked() == words)
            }
            let drop = try await hoversRow().drop
            try await user.click(place(drop))
            #expect(await user.waits { parked() == nil })
            #expect(!user.sees(.kind(OrderReviewView.self)))
        }
    }

    @Test("N46, N47, N52: contract, type, prices and state of every order can be read in full", arguments: [AppLanguageChoice.english, .simplifiedChinese], [1440.0, 960])
    func ordersCanBeRead(language: AppLanguageChoice, width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 900, settings: KeelSettings(language: language)) { user in
            let store = user.store
            let put = try #require(store.effectivePositions.first { $0.contract.symbol == "TSLA" }?.contract)
            func places(_ request: BrokerOrderRequest) async throws { _ = try await store.placeOrder(request) }
            try await places(BrokerOrderRequest(contract: put, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 5))
            for line in [WindowOrder(.buy, 2, "AMZN", "MIDPRICE", cap: 210), WindowOrder(.sell, 50, "AAPL", "TRAIL", trail: 2), WindowOrder(.sell, 100, "NVDA", "STP LMT", limit: 168.50, stop: 170), WindowOrder(.buy, 10, "MSFT", "MIT", trigger: 440)] {
                try await user.sends(line)
            }
            #expect(await user.waits { store.liveOpenOrders.filter(\.status.isWorking).count >= 8 })
            try await user.clicksTab("orders")
            let table = user.controller.portfolioPageViewController.tableView.ordersTableView
            #expect(await user.waits { table.numberOfRows > 8 })
            // The row that says the most, with its buttons beside it.
            for symbol in ["NVDA", "AAPL"] {
                try await user.hover(over: .row(symbol, in: PortfolioTableView.self))
                let drawn = user.drawnTexts(in: table)
                #expect(drawn.contains { $0.text.contains("TSLA") && $0.text.contains("340") })
                #expect(drawn.contains { $0.text.contains("210.00") })
                #expect(drawn.contains { $0.text.contains("168.50") }, "\(drawn.map(\.text))")
                #expect(drawn.filter(\.isCutOff).map(\.text).isEmpty)
            }
        }
    }

    @Test("N49, N50: notifications of orders are written in one language", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func orderNotificationsHaveOneLanguage(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            for line in [WindowOrder(.sell, 50, "AAPL", "TRAIL", trail: 2), WindowOrder(.buy, 10, "MSFT", "MIT", trigger: 440), WindowOrder(.buy, 100, "NVDA", "STP LMT", limit: 188.50, stop: 188), WindowOrder(.buy, 2, "AMZN", "MIDPRICE", cap: 210)] { try await user.sends(line) }
            // One of them is changed too.
            try await user.clicksTab("orders")
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.rightClick(row)
            try await user.click(.row(user.store.localizer.string("portfolio.action.modify"), in: KeelMenuView.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            try await user.confirmsReview()

            await user.press("n", [.command, .shift])
            let engine = user.store.engineText
            let items = user.store.notificationEntries.map(\.item).filter { $0.kind == .order }
            // Four were placed and one was changed; one was there before.
            #expect(items.count >= 6, "\(items.map(\.title))")
            for item in items {
                let title = engine.title(of: item), body = engine.body(of: item)
                if language == .english {
                    #expect(title == item.title && body == item.body)
                } else {
                    #expect(foreignWords(in: title + " " + body).isEmpty, "\(title) | \(body)")
                }
            }
            try await user.click(.named(user.store.localizer.string("notifications.category.order"), in: NotificationCategoriesView.self))
            let titles = Set(items.map(engine.title(of:)))
            #expect(await user.waits { titles.allSatisfy { user.seesText($0) } })
        }
    }

    @Test("N51: Esc takes back the question of Cancel All, and nothing else")
    func escapeKeepsOrders() async throws {
        try await AppUser.opensKeel { user in
            try await user.clicksTab("orders")
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            try await user.click("Cancel All…")
            #expect(await user.nowSees("Cancel all 4 working orders?"))
            await user.press(.escape)
            #expect(await user.nowMisses("Cancel all 4 working orders?"))
            #expect(user.store.selection != nil)
            #expect(user.store.liveOpenOrders.filter(\.status.isWorking).count == 4)
        }
    }

    // MARK: - A45: the window sends what it shows, and shows what it sends

    @Test("N57, N59: an order good till a date passes its review, works, and can be changed; the first Return reads, the second reviews")
    func goodTillDate() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("GTD", in: OrderFormView.self))
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("180")
            await user.press(.return)
            #expect(user.draft?.limitPrice == 180)
            #expect(!user.sees(.kind(OrderReviewView.self)))
            await user.holds(.return)
            #expect(!user.sees(.kind(OrderReviewView.self)))
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.sentence.contains("good till Fri, Dec 11") == true)
            #expect(await user.waits { !user.isReviewYoung && user.button("Confirm")?.isEnabled == true })
            // A finger still on the key never sends an order.
            await user.holds(.return)
            #expect(user.sees(.kind(OrderReviewView.self)))
            await user.press(.return)
            #expect(await user.waits { user.workingOrder("NVDA", .gtd) != nil })
            #expect(user.workingOrder("NVDA", .gtd)?.goodTillDate == "20261211")

            // A Return within a second of the one that confirmed is taken for its repetition (A87), and this hand can be that quick.
            try await Task.sleep(for: .seconds(1.1))
            try await user.changes("Buy limit 180.00", to: "181")
            #expect(await user.waits { user.workingOrder("NVDA", .gtd)?.limitPrice == 181 })
            #expect(user.workingOrder("NVDA", .gtd)?.goodTillDate == "20261211")
        }
    }

    @Test("N57: an order good till a date passes its review")
    func reviewOfAnOrderGoodTillADate() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 13, "AMZN", limit: 215, goodTill: "20261218"))
            #expect(await user.nowSees("Buy AMZN"))
            try await user.click(user.button("Review…"))
            #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
            #expect(await user.waits { !user.isReviewYoung && user.button("Confirm")?.isEnabled == true })
        }
    }

    @Test("N58: the one-time move of a stop stands in the sentence, and prices that cannot be are refused at their field")
    func oneTimeStopMove() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.sell, 100, "QQQ", "STP", stop: 520))
            #expect(await user.nowSees("Sell QQQ"))
            try await user.click("More from IB")
            try await user.scroll(over: .named("Good after", in: OrderFormView.self), down: 400)
            try await user.fills("When price reaches", "500")
            #expect(user.seesText("When price reaches: The price that moves the stop must sit above the market"))
            #expect(user.button("Review…")?.isEnabled == false)
            try await user.fills("When price reaches", "545")
            #expect(user.seesText("Enter the new stop price."))
            try await user.fills("Move the stop to", "550")
            #expect(user.seesText("The new stop must sit below the price that moves it (545.00)."))
            try await user.fills("Move the stop to", "530")
            #expect(await user.waits { user.button("Review…")?.isEnabled == true })
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let sentence = user.store.openedReview()?.review.sentence ?? ""
            #expect(sentence.hasSuffix("the stop moves to 530.00 once the price reaches 545.00"), "\(sentence)")
        }
    }

    @Test("N60: an attached stop on the wrong side of the market is refused at its field, whatever the limit is")
    func attachedStopAgainstMarket() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 250, "NVDA", limit: 190.01))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(.named("Stop and target", in: OrderFormView.self))
            #expect(await user.waits { user.seesText("Stop: A sell stop must sit below the market (") })
            #expect(user.button("Review…")?.isEnabled == false)
            try await user.fills("Stop", "180")
            #expect(await user.waits { user.button("Review…")?.isEnabled == true })
        }
    }

    @Test("N61: a changed trailing order announces the stop that it then has")
    func changedTrailingStop() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.sell, 4, "AAPL", "TRAIL", trail: 2))
            #expect(await user.nowSees("Sell AAPL"))
            try await user.reviewsAndConfirms()
            #expect(await user.waits { user.workingOrder("AAPL", .day) != nil })
            user.marketMoves = false
            try await user.opensModify("Sell trailing stop 2 %")
            await user.press("a", .command)
            await user.type("3")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let sentence = user.store.openedReview()?.review.sentence ?? ""
            let last = try #require(user.last("AAPL"))
            let announced = try #require(sentence.firstMatch(of: /now ([0-9.]+)/).flatMap { Double($0.1) })
            #expect(abs(announced - last * 0.97) < 0.3, "\(sentence)")
            try await user.confirms()
            #expect(await user.waits { user.workingOrder("AAPL", .day)?.trailingPercent == 3 })
            let stop = try #require(user.workingOrder("AAPL", .day)?.trailStopPrice)
            #expect(abs(stop - announced) < 0.3)
        }
    }

    @Test("N62: a changed Limit on Open order goes on waiting for the opening auction")
    func changedAuctionOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 8, "AMZN", limit: 215, tif: .opg))
            #expect(await user.nowSees("Buy AMZN"))
            try await user.reviewsAndConfirms()
            #expect(await user.waits { user.workingOrder("AMZN", .opg) != nil })
            let before = try #require(user.workingOrder("AMZN", .opg)?.status)
            try await user.changes("AMZN", to: "214")
            #expect(await user.waits { user.workingOrder("AMZN", .opg)?.limitPrice == 214 })
            #expect(user.workingOrder("AMZN", .opg)?.status == before && before == .preSubmitted)
            #expect(user.seesText("Waits for the opening auction"))
        }
    }

    @Test("N63: exercising out of the money is warned of with the loss in dollars, and the warning has to be ticked")
    func exerciseOutOfTheMoney() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 200, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 1))
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == 200 } })
            let held = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 200 })
            #expect(await user.store.openExerciseReview(held.contract) == nil)
            #expect(await user.nowSees("Exercise Option"))
            #expect(user.store.quote(for: nvda) != nil)
            #expect(await user.waits { user.seesText("more than buying the shares in the market.") && user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
            try await user.ticksAllWarnings()
        }
    }

    @Test("N64: the review of closing a short option says that buying power rises by the margin that IBKR frees")
    func closingShortOptionFreesMargin() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees("Close Position"))
            #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
            let review = try #require(user.store.openedReview()?.review)
            let after = try #require(review.impactCells.first { $0.id == "buyingPower" }?.value)
            let before = await user.broker.accountFigures().buyingPower
            let figure = try #require(Double(after.replacingOccurrences(of: "[$,]", with: "", options: .regularExpression)))
            #expect(figure > before + 10_000, "\(after) \(before)")
        }
    }

    @Test("N65: with a start time the window and the review say until when the order waits")
    func waitsForItsTime() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "AMD", limit: 140))
            #expect(await user.nowSees("Buy AMD"))
            try await user.click("More from IB")
            try await user.fills("Good after", "2:30 PM")
            #expect(user.seesText("Waits until 2:30 PM ET. Ends at 4:00 PM ET."))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.seesText("Waits until 2:30 PM ET. Ends at 4:00 PM ET."))
            #expect(!user.seesText("Working now"))
        }
    }

    @Test("N66: on the closed button of the order type Down opens the menu, and a name with a space is typed to its end")
    func orderTypeButtonTakesKeys() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            await user.press(.tab)
            #expect(try await user.text(of: .named("Order type", in: OrderFormView.self)).contains("Limit"))
            await user.press(.down)
            #expect(user.draft?.menuEntryId == .limit)
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))
            await user.type("stop l")
            await user.press(.return)
            #expect(await user.waits { user.draft?.menuEntryId == .stopLimit })
        }
    }

    @Test("N67: the chart of the window names working orders in words")
    func chartNamesOrdersInWords() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 8, "AMZN", limit: 215, tif: .opg))
            #expect(await user.nowSees("Buy AMZN"))
            try await user.reviewsAndConfirms()
            #expect(await user.waits { user.workingOrder("AMZN", .opg) != nil })
            try await user.opensOrder(.init(.buy, 5, "AMZN", "STP LMT", limit: 226, stop: 225))
            #expect(await user.nowSees("Buy AMZN"))
            try await user.reviewsAndConfirms()
            #expect(await user.waits { user.workingOrder("AMZN", .day) != nil })
            try await user.opensOrder(.init(.buy, 1, "AMZN", limit: 212))
            #expect(await user.nowSees("Buy AMZN"))
            #expect(await user.waits { user.seesText("Buy limit on open 215.00 \u{00D7} 8") })
            #expect(user.seesText("Buy stop limit"))
            #expect(!user.seesText("stp lmt") && !user.seesText("Buy loo"))
        }
    }

    @Test("N68: the margins of a very large order stand in full, also in the smallest window", arguments: [1440.0, 960.0])
    func marginsOfALargeOrder(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.opensOrder(.init(.buy, 900_000, "TSLA", limit: 340))
            #expect(await user.nowSees("Buy TSLA"))
            try await user.click(user.button("Review…"))
            #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
            let rows = try #require(user.store.openedReview()?.review.preview.marginRows)
            await user.settle()
            let drawn = user.drawnTexts()
            for figure in rows.flatMap({ [$0.before, $0.change, $0.after] }) {
                let text = try #require(drawn.first { $0.text == figure }, "\(figure)")
                #expect(!text.isCutOff, "\(figure)")
            }
        }
    }

    @Test("N69: after IBKR has answered the footer of the review says no longer that a figure is in the review")
    func outsideMarginInFooter() async throws {
        try await AppUser.opensKeel { user in
            for (line, figure) in [(WindowOrder(.buy, 5, "QQQ", limit: 530, hours: .always), false), (WindowOrder(.buy, 5, "QQQ", limit: 530, hours: .extended), true)] {
                try await user.opensOrder(line)
                #expect(await user.nowSees("Buy QQQ"))
                try await user.click(user.button("Review…"))
                #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
                // Where IBKR gives no figure the line is left out (`REH-O16`).
                let cell = try #require(user.store.openedReview()?.review).impactCells.first { $0.id == "outsideMargin" }
                #expect((cell != nil) == figure, "\(line)")
                #expect(cell?.value.contains { $0.isNumber } != false, "\(line): \(cell?.value ?? "")")
                #expect(cell?.value.contains("In the review") != true)
                await user.press(.escape)
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)))
            }
        }
    }

    @Test("N70: nothing speaks about a replaced draft, in its window and after it")
    func noteGoesWithItsWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.sell, 5, "MSFT", limit: 470))
            #expect(await user.nowSees("Sell MSFT"))
            await user.press(.escape)
            try await user.opensOrder(.init(.buy, 10, "MSFT", limit: 440))
            #expect(await user.waits { user.draft?.limitPrice == 440 })
            #expect(!user.sees("Discarded the MSFT draft.") && user.notes("draft").isEmpty)
            try await user.reviewsAndConfirms()
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            try await user.opensOrder(.init(.sell, 5, "MSFT", limit: 470))
            #expect(await user.nowSees("Sell MSFT"))
            #expect(!user.sees("Discarded the MSFT draft."))
        }
    }

    @Test("N71: an empty price is asked for by its name, and letters are named as no price")
    func emptyAndWrongPrices() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.fills("Limit price", "")
            #expect(user.seesText("Enter a limit price."))
            #expect(user.button("Review…")?.isEnabled == false)
            try await user.click("More from IB")
            try await user.click(user.button("Edit…"))
            let price = Spot.named("Price", in: OrderConditionsPopover.self)
            try await user.click(price)
            await user.press("a", .command)
            await user.type("abc")
            #expect(await user.waits { user.seesText("Type the price as a number") })
            await user.press("a", .command)
            await user.press(.delete)
            #expect(await user.waits { user.seesText("Enter a price.") })
        }
    }

    @Test("N72: the palette shows its answer to an unknown line to the end", arguments: [1440.0, 960.0])
    func answerToUnknownLine(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.typesInPalette("buy 100 nvda, limit 184")
            #expect(await user.waits { user.seesText("Nothing matches") })
            let answer = try #require(user.drawnTexts().first { $0.text.contains("Nothing matches") })
            #expect(!answer.isCutOff, "\(answer)")
        }
    }

    @Test("N73: a second click at the same place meets the + of Good after again, and the time lies ahead")
    func goodAfterStaysUnderPointer() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "MSFT", limit: 440))
            #expect(await user.nowSees("Buy MSFT"))
            try await user.click("More from IB")
            let field = try await user.frame(of: .named("Good after", in: OrderFormView.self))
            // A162 places the zone short name (ET / HKT) between the Good after box and its − | + capsule (`goodafter-ny-24-light.png`).
            let capsules = user.sight.views(of: OrderStepCapsuleView.self).map { user.place(of: $0) }
            let capsule = try #require(capsules.first { abs($0.midY - field.midY) < 2 && $0.minX > field.midX })
            let plus = Spot.at(capsule.minX + capsule.width * 0.75, capsule.midY)
            try await user.click(plus)
            let first = try #require(user.draft?.goodAfterTime)
            #expect(try await user.frame(of: .named("Good after", in: OrderFormView.self)).midY == field.midY)
            try await user.click(plus)
            let second = try #require(user.draft?.goodAfterTime)
            #expect(second > first, "\(first) \(second)")
            #expect(!user.seesText("has passed today"))
        }
    }

    @Test("N74: neither the label nor the name of the longest order type is cut, also beside a scroll bar", arguments: [1440.0, 960.0])
    func longestOrderTypeName(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            await user.showsScrollBarsAlways()
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Order type", in: OrderFormView.self))
            await user.type("trailing m")
            await user.press(.return)
            #expect(await user.waits { user.draft?.orderType == "TRAIL MIT" })
            await user.showsScrollBarsAlways()
            for name in ["Trailing Market if Touched", "Order type"] {
                let text = try #require(user.drawnTexts().first { $0.text == name }, "\(name)")
                #expect(!text.isCutOff, "\(name): \(text)")
            }
        }
    }

    @Test("A45: the arrow keys step the fields of the Modify popover, with Shift in large steps")
    func arrowsStepModifyFields() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensModify("AMD")
            await user.press(.up)
            #expect(user.keyboardOwner.text == "134.01")
            await user.press(.down, .shift)
            #expect(user.keyboardOwner.text == "133.91")
            await user.press(.tab)
            await user.press(.up)
            #expect(user.keyboardOwner.text == "201")
        }
    }
}

/// The English words in a text that should be Chinese: neither symbols and names nor what every language writes so.
private func foreignWords(in text: String) -> [String] {
    let known: Set<String> = ["AAPL", "NVDA", "MSFT", "AMZN", "TSLA", "META", "AMD", "SPY", "IBKR", "IB", "ET", "AM", "PM", "GTC", "Keel", "USD"]
    return text.split { !($0.isASCII && $0.isLetter) }.map(String.init).filter { !known.contains($0) }
}

extension AppUser {
    /// Opens the window with an order, reviews it and confirms.
    fileprivate func sends(_ line: WindowOrder) async throws {
        try await opensOrder(line)
        #expect(await waits { self.draft != nil }, "\(line)")
        try await click(button(store.localizer.string("ticket.action.review")))
        try await confirmsReview()
    }

    fileprivate func confirmsReview() async throws {
        #expect(await nowSees(.kind(OrderReviewView.self)))
        await waits(.seconds(2))
        for box in sight.things().filter({ $0.role == "CheckBox" }) { try await click(.named(box.name, in: OrderReviewView.self)) }
        let confirm = store.localizer.string("review.action.confirm")
        #expect(await waits { self.button(confirm)?.isEnabled == true })
        try await click(button(confirm))
        #expect(await nowMisses(.kind(OrderReviewView.self)))
        await waits(.seconds(1))
    }

    /// The tab of Portfolio, whatever number it has.
    fileprivate func clicksTab(_ name: String) async throws {
        await press("1", .command)
        let title = store.localizer.string("portfolio.tab.\(name)") + " "
        let tab = try #require(sight.things().first { $0.name.hasPrefix(title) && $0.role == "RadioButton" }, "no tab \(name)")
        try await click(.named(tab.name))
    }
}

extension AppUser {
    /// The working order of a symbol with this time in force that is not of the sample.
    fileprivate func workingOrder(_ symbol: String, _ tif: TimeInForce) -> Order? {
        store.liveOpenOrders.last { $0.contract.symbol == symbol && $0.tif == tif }
    }

    /// Writes `text` in place of what stands in a field of the order window, and leaves the field.
    fileprivate func fills(_ field: String, _ text: String) async throws {
        try await click(.named(field, in: OrderFormView.self))
        await press("a", .command)
        if text.isEmpty { await press(.delete) } else { await type(text) }
        await press(.tab)
    }

    fileprivate func confirms() async throws {
        #expect(await waits { !self.isReviewYoung && self.button("Confirm")?.isEnabled == true })
        try await click(button("Confirm"))
        #expect(await nowMisses(.kind(OrderReviewView.self)))
    }

    fileprivate func reviewsAndConfirms() async throws {
        try await click(button("Review…"))
        #expect(await nowSees(.kind(OrderReviewView.self)))
        try await confirms()
    }

    /// Opens the Modify popover of the order whose row in the table of orders begins like this.
    fileprivate func opensModify(_ title: String) async throws {
        try await chooses("View", "Portfolio")
        try await click(.named("Orders \(store.effectiveOpenOrders.count)"))
        // Only drawn: on a selected row Modify… stands near the right end.
        let row = Spot.row(title, in: PortfolioTableView.self)
        try await click(row)
        try await click(row.part(0.886, 0.5))
        #expect(await nowSees(.kind(ModifyOrderPopover.self)))
        try await click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
    }

    fileprivate func changes(_ title: String, to price: String) async throws {
        try await opensModify(title)
        await press("a", .command)
        await type(price)
        await press(.return)
        #expect(await nowSees(.kind(OrderReviewView.self)))
        try await confirms()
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

    /// The order window with this order in it, as every place of the app that has a whole order opens it.
    func opensOrder(_ order: WindowOrder) async throws {
        var known = store.equityOrIndexContract(forSymbol: order.symbol)
        if known == nil, let found = try await broker.searchSymbols(query: order.symbol).first(where: { $0.contract.symbol == order.symbol })?.contract {
            store.addKnownContract(found)
            known = found
        }
        let contract = try #require(known)
        var limit = order.limit, proposed: Set<ProposedPrice> = []
        if order.type == "LMT", limit == nil {
            let quote = try #require(store.quote(for: contract))
            limit = order.side == .buy ? quote.ask : quote.bid
            proposed = [.limit]
        }
        let draft = OrderDraft(
            contract: contract, side: order.side, orderType: order.type, quantity: order.quantity, limitPrice: limit, stopPrice: order.stop,
            triggerPrice: order.trigger, trailing: order.trail.map(TrailingDistance.percent), priceCap: order.cap,
            hasBracket: order.attachedStop != nil, bracketStopPrice: order.attachedStop, tif: order.tif,
            goodTillDate: order.goodTill, tradingHours: order.hours, isClosingPosition: order.isClosing, isTouched: true, proposedPrices: proposed
        )
        #expect(await store.openOrderTicket(draft: draft, reviews: false), "\(order)")
        await settle()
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
        #expect(await waits { self.button("Confirm")?.isEnabled == true })
    }
}

extension AppUser {
    /// The button with this text on it, or nil when none is in sight.
    func button(_ title: String) -> KeelButton? {
        let all = sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }
        return all.last { $0.title == title }
    }

    func click(_ button: KeelButton?) async throws {
        guard let button else { throw AppUserCannot.see("the button", "it is not in the window") }
        try await click(.view(button))
    }
}

extension AppUser {
    /// Whether a text on show contains `part`, drawn or read by VoiceOver.
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}

/// An order that the window is opened with.
struct WindowOrder: Sendable, CustomStringConvertible {
    let side: OrderSide, quantity: Int, symbol: String, type: String
    var limit: Double?, stop: Double?, trigger: Double?, cap: Double?
    /// In percent.
    var trail: Double?
    var attachedStop: Double?
    var tif: TimeInForce = .day
    var goodTill: String?
    var hours: TradingHoursChoice = .regular
    var isClosing = false

    init(
        _ side: OrderSide, _ quantity: Int, _ symbol: String, _ type: String = "LMT", limit: Double? = nil, stop: Double? = nil,
        trigger: Double? = nil, cap: Double? = nil, trail: Double? = nil, attachedStop: Double? = nil, tif: TimeInForce = .day,
        goodTill: String? = nil, hours: TradingHoursChoice = .regular
    ) {
        (self.side, self.quantity, self.symbol, self.type) = (side, quantity, symbol, type)
        (self.limit, self.stop, self.trigger, self.cap, self.trail) = (limit, stop, trigger, cap, trail)
        self.attachedStop = attachedStop
        (self.tif, self.goodTill, self.hours) = (goodTill == nil ? tif : .gtd, goodTill, hours)
    }

    /// The sale of a whole position.
    init(closing quantity: Int, _ symbol: String) {
        self.init(.sell, quantity, symbol)
        isClosing = true
    }

    var description: String { "\(side) \(quantity) \(symbol) \(type)" }
}
