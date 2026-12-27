import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// The order window says the whole order and does nothing that nobody asked for (`PLAN.md` G06).
@Suite("Using the app: the whole order")
@MainActor
struct UsingTheWholeOrderTests {
    // MARK: - Return after a typed quantity

    @Test("Tab and Return after a typed quantity review that quantity; Space presses the share of the position")
    func returnKeepsTypedQuantity() async throws {
        try await AppUser.opensKeel(held: ["NVDA": 600]) { user in
            try await user.opensOrder("s", quantity: "50")
            await user.press(.tab)
            #expect(user.draft?.quantity == 50)
            #expect(user.keyboardOwner.name == "25%", "\(user.keyboardOwner.name)")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.draft?.quantity == 50)
            #expect(user.store.openedReview()?.review.sentence.contains("50 NVDA") == true)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            // The review gives the keyboard back to the button that had it.
            #expect(await user.waits { user.keyboardOwner.name == "25%" }, "\(user.keyboardOwner.name)")
            await user.press(.space)
            #expect(user.draft?.quantity == 150)
            #expect(!user.sees(.kind(OrderReviewView.self)))
        }
    }

    @Test("Selling more of a short position: no button lies behind the quantity, and Return never changes it", arguments: ["s", "b"])
    func returnWithShortPosition(side: String) async throws {
        try await AppUser.opensKeel(held: ["NVDA": -600]) { user in
            try await user.opensOrder(side, quantity: "50")
            await user.press(.tab)
            #expect(user.keyboardOwner.name.hasPrefix("Order type"), "\(user.keyboardOwner.name)")
            // The type is a menu: Return opens it, as Space does.
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))
            #expect(user.draft?.quantity == 50)
            await user.press(.tab, .shift)
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.sentence.contains("50 NVDA") == true)
        }
    }

    @Test("Esc in the review goes back into the field it was opened from")
    func escapeGoesBackToField() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder("b", quantity: "50")
            // The first Return takes what was typed, the second goes on.
            await user.press(.return)
            #expect(!user.sees(.kind(OrderReviewView.self)))
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.text == "50", "\(user.keyboardOwner.name)")
        }
    }

    @Test("Return on the choices of a price goes on with the order and leaves the price")
    func returnKeepsTypedPrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("150")
            await user.press(.tab)
            #expect(user.keyboardOwner.name == "Bid", "\(user.keyboardOwner.name)")
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.draft?.limitPrice == 150)
        }
    }

    // MARK: - The review is read out

    @Test("The review is read from top to bottom, and the figures of the preview when they arrive", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func readsReview(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            var said: [String] = []
            let sheet = user.controller.orderWindowSheetController
            sheet.announceReview = { said.append($0) }
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let review = try #require(user.store.openedReview()?.review)
            let head = { sheet.view.accessibilityValue() as? String ?? "" }
            #expect(head().contains(review.sentence))

            #expect(await user.waits { user.store.openedReview()?.review.preview.marginRows.isEmpty == false })
            let ready = try #require(user.store.openedReview()?.review.speech)
            #expect(await user.waits { ready.margins.allSatisfy { line in said.contains { $0.contains(line) } } }, "\(said)")
            #expect(ready.lines.allSatisfy(head().contains), "\(head())")

            // Each line stands at its place, in the order in which it is drawn.
            let spoken = user.sight.things().filter { ready.lines.contains($0.name) }
            var places: [CGFloat] = []
            for line in ready.lines where line != ready.caption {
                let thing = try #require(spoken.first { $0.name == line }, "nobody reads: \(line)")
                places.append(thing.frame.minY)
            }
            #expect(places == places.sorted() || places == places.sorted(by: >), "\(places)")
        }
    }

    @Test("The review of a close reads which stop goes with it, and the question of a cancel which order it is")
    func readsCloseAndCancel() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let review = try #require(user.store.openedReview()?.review)
            let note = try #require((review.speech.notes + review.speech.warnings).first { $0.contains("172.00") })
            #expect(user.sight.things().contains { $0.name == note })
            #expect((user.controller.orderWindowSheetController.view.accessibilityValue() as? String)?.contains(note) == true)
        }
    }

    @Test("A stop that TWS places during the review of a close is named and said, Confirm waits for its box, and it goes when the stop goes")
    func orderAppearsDuringReview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
            var said: [String] = []
            user.controller.orderWindowSheetController.announceReview = { said.append($0) }

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            func stop(_ status: IBOrderStatus) throws -> Order {
                try Order(
                    orderId: 77, clientId: 7, contract: nvda, side: .sell, orderType: "STP", totalQuantity: 600, auxPrice: 165, status: status
                )
            }
            await user.broker.say([.orderUpdated(try stop(.submitted))])
            let line = "Closing leaves Sell stop 165.00 \u{00D7} 600 working."
            #expect(await user.waits { user.reads(line) && user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
            #expect(said.contains { $0.contains(line) }, "\(said)")

            await user.broker.say([.orderUpdated(try stop(.cancelled))])
            #expect(await user.waits { !user.reads(line) })
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
        }
    }

    // MARK: - An order is cancelled with the keyboard

    @Test("Delete on the chosen order asks, Tab and Space cancel it")
    func cancelsFromList() async throws {
        try await AppUser.opensKeel { user in
            try await user.showsOrders()
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press(.delete)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            let question = try #require(user.sight.views(of: KeelConfirmationAlertView.self).first)
            #expect((question.accessibilityValue() as? String)?.contains("AMD") == true)
            // Return answers nothing.
            await user.press(.return)
            #expect(user.sees(.kind(KeelConfirmationAlertView.self)))
            for _ in 0..<3 where user.keyboardOwner.name != "Cancel Order" { await user.press(.tab) }
            #expect(user.keyboardOwner.name == "Cancel Order")
            await user.press(.space)
            #expect(await user.waits { !user.isWorking("AMD") })
            #expect(user.isWorking("NVDA"))
        }
    }

    @Test("Delete in the sidebar asks nothing about the order that is chosen on the page")
    func deleteInSidebar() async throws {
        try await AppUser.opensKeel { user in
            try await user.showsOrders()
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            for _ in 0..<20 where !user.keyboardOwner.isIn(WatchlistColumnHeaderButtonView.self) { await user.press(.tab) }
            #expect(user.keyboardOwner.isIn(WatchlistColumnHeaderButtonView.self))
            await user.press(.delete)
            await user.settle()
            #expect(!user.sees(.kind(KeelConfirmationAlertView.self)))
        }
    }

    @Test("Tab reaches Modify, Cancel Order and Open on Trade in the preview of an order; Delete asks there too")
    func cancelsFromPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.showsOrders()
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            let bar = user.controller.peekContainerController.commandBarView
            let titles = bar.commandBar.buttons.filter(\.isEnabled).map(\.title)
            var reached: [String] = []
            for _ in 0..<60 where reached.count < titles.count {
                await user.press(.tab)
                if user.keyboardOwner.isIn(PeekCommandBarView.self), !reached.contains(user.keyboardOwner.name) {
                    reached.append(user.keyboardOwner.name)
                }
            }
            #expect(reached == titles, "\(reached) of \(titles)")

            await user.press(.delete)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            for _ in 0..<60 where user.keyboardOwner.name != "Cancel Order\u{2026}" { await user.press(.tab) }
            await user.press(.space)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            for _ in 0..<3 where user.keyboardOwner.name != "Cancel Order" || !user.keyboardOwner.isIn(KeelConfirmationAlertView.self) {
                await user.press(.tab)
            }
            await user.press(.space)
            #expect(await user.waits { !user.isWorking("AMD") })
        }
    }

    @Test("The longest types of orders are read whole at their line in the chart of the preview", arguments: OrderSide.allCases)
    func longestTypes(side: OrderSide) throws {
        for type in ["STP LMT", "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "MIT", "LIT", "MIDPRICE", "SNAP MID", "SNAP MKT", "LOC", "REL"] {
            let order = try Order(
                orderId: 1, contract: .stock("NVDA", conId: 4_815_747, name: "NVIDIA"), side: side, orderType: type, totalQuantity: 1_000, tif: .day
            )
            let label = PeekFittingText.lineLabel("\(PeekPositionKinds.orderSideAndTypeWord(order)) \u{00D7} 1,000", smallest: 11, width: 128)
            let font = PeekFittingText.font(for: label, size: 12, smallest: 11, width: 128)
            #expect(KeelTypography.measureSingleLine(label, font: font).width <= 128, "\(label)")
        }
    }

    // MARK: - The small chart

    @Test("The small chart shows as many candles as fit, as wide as those of Trade", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func candlesThatFit(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let chart = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(await user.waits { chart.chartCanvasView.model.bars.count > 12 })
            let plot = Double(chart.bounds.width) - 16 - 54
            let all = chart.chartCanvasView.model.bars
            let shown = all[try #require(chart.chartCanvasView.shownBars)]
            #expect(shown.count == Int((plot / 4.2).rounded()))
            #expect(abs(plot / Double(shown.count) - 4.2) < 0.05)
            // The last ones: the newest candle is there.
            #expect(shown.last?.close == user.draft.flatMap { user.store.quote(for: $0.contract)?.last })
            // The line of the draft lies on the scale, also far from the candles.
            #expect(chart.chartCanvasView.model.includePrices.contains { $0 == user.draft?.limitPrice })
            #expect(chart.chartCanvasView.model.averages.allSatisfy { $0.customValues?.count == all.count })
            // In every interval chosen from the shared Range + Interval menu (`A186`), also those of which Trade keeps few.
            for interval in ["15m", "1h", "D", "1m"] {
                try await user.click(.view(chart.intervalButton))
                #expect(await user.waits { user.controller.orderWindowSheetController.isChartIntervalMenuOpen })
                try await user.click(.named(interval, in: KeelMenuView.self))
                #expect(chart.selectedIntervalId == interval)
                let width = interval == "D" ? 5.5 : interval == "1m" ? 3.5 : 4.2
                #expect(await user.waits { chart.chartCanvasView.shownBars?.count == Int((plot / width).rounded()) },
                        "\(interval): \(String(describing: chart.chartCanvasView.shownBars))")
            }
        }
    }
}

private extension AppUser {
    /// Opens an order for NVDA with the key of its side and types the quantity.
    func opensOrder(_ key: String, quantity: String) async throws {
        try await click(.row("NVDA", in: PortfolioTableView.self))
        await press(Key(stringLiteral: key))
        #expect(await waits { self.draft?.side == (key == "b" ? .buy : .sell) })
        await press("a", .command)
        await type(quantity)
    }

    /// Whether something that VoiceOver finds in the review has this text.
    func reads(_ text: String) -> Bool { sight.things().contains { $0.role == "CheckBox" && $0.name.contains(text) } }

    func showsOrders() async throws {
        await press("1", .command)
        let tab = try #require(sight.things().first { $0.name.hasPrefix("Orders ") && $0.role == "RadioButton" })
        try await click(.named(tab.name))
    }

    func isWorking(_ symbol: String) -> Bool {
        store.liveOpenOrders.contains { $0.contract.symbol == symbol && $0.status.isWorking && $0.status != .pendingCancel }
    }
}
