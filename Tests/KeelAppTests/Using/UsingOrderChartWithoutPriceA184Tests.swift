// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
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

/// A184: the chart of the order window names no price of now where there is none, as the review beside it.
@Suite("Using the app (A184): the chart of the order window without a price of the stock", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingOrderChartWithoutPriceA184Tests {
    private static let noPrice = Quote(symbol: "NVDA", last: nil)
    private static let fridayClose = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 16, minute: 0)
    private static let saturday = TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 11, minute: 0)

    private func settings(_ language: AppLanguageChoice) -> KeelSettings { KeelSettings(language: language, autoLockTimeout: .never) }

    private func latest(_ language: AppLanguageChoice) -> String { language == .english ? "Latest" : "\u{6700}\u{65B0}" }

    // MARK: - What Is Drawn

    private func head(of left: OrderLeftChartAndBookView) throws -> NSView {
        func find(in view: NSView) -> NSView? {
            String(describing: type(of: view)).contains("OrderChartHeaderReadoutView") ? view : view.subviews.lazy.compactMap(find).first
        }
        return try #require(find(in: left))
    }

    private func texts(in view: NSView, dark: Bool = false) -> [DrawnText] {
        var recorded: Set<DrawnText> = []
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            view.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
            recorded = DrawnTextRecorder.stop()
        }
        return recorded.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    /// The symbol and its price; the line below names the candle.
    private func headLine(of left: OrderLeftChartAndBookView) throws -> [String] { try texts(in: head(of: left)).filter { $0.frame.minY < 26 }.sorted { $0.frame.minX < $1.frame.minX }.map(\.text) }
    private func candleLine(of left: OrderLeftChartAndBookView) throws -> [String] { try texts(in: head(of: left)).filter { $0.frame.minY >= 26 }.map(\.text) }

    private func expectNoPriceOfNow(_ left: OrderLeftChartAndBookView, _ language: AppLanguageChoice = .english, _ name: String) throws {
        let canvas = left.chartCanvasView
        let last = try #require(canvas.model.bars.last, "\(name): the candles stay")
        #expect(last.close > 100, "\(name): the last candle is still one of prices: \(last)")
        let plan = canvas.currentOverlayPlan
        #expect(plan.lastPriceTagRect == nil && plan.lastPriceLineY == nil, "\(name): no tag and no line of a price of now")
        #expect(!plan.placedTags.contains { $0.id == "axis-last-price" }, "\(name)")
        #expect(try headLine(of: left) == ["NVDA", KeelFormat.emDash], "\(name)")

        let candle = try candleLine(of: left)
        #expect(!candle.contains(latest(language)), "\(name): \(candle)")
        let letters = language == .english ? ["O", "H", "L", "C"] : ["\u{5F00}", "\u{9AD8}", "\u{4F4E}", "\u{6536}"]
        #expect(letters.allSatisfy(candle.contains), "\(name): the candle keeps its figures: \(candle)")
        #expect(candle.contains(KeelFormat.price(last.close, upTo: canvas.model.decimals)), "\(name): \(candle)")
        #expect(candle.contains { $0.contains(":") }, "\(name): the candle keeps its time: \(candle)")
    }

    private func expectPriceOfNow(_ price: String, _ left: OrderLeftChartAndBookView, _ name: String) throws {
        let plan = left.chartCanvasView.currentOverlayPlan
        #expect(plan.lastPriceTagRect != nil && plan.lastPriceLineY != nil, "\(name)")
        #expect(plan.placedTags.contains { $0.id == "axis-last-price" && $0.text == price }, "\(name)")
        #expect(try headLine(of: left).contains(price), "\(name)")
    }

    // MARK: - What Happens

    private func seedLongOption(in user: AppUser) async throws -> Position {
        let account = try #require(user.store.shownAccount)
        let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call, conId: nil)
        _ = try await user.broker.placeOrder(BrokerOrderRequest(accountId: account, contract: option, side: .buy, orderType: "MKT", quantity: 2))
        for _ in 0..<3 { await user.marketMovesOnce() }
        func held() -> Position? { user.store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.option?.strike == 185 && $0.quantity >= 2 } }
        #expect(await user.waits { held() != nil })
        return try #require(held())
    }

    private func openExercise(of held: Position, in user: AppUser) async throws -> OrderLeftChartAndBookView {
        #expect(await user.store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
        #expect(await user.nowSees(.kind(OrderReviewView.self)))
        return try await chart(in: user)
    }

    private func openForm(of stock: Contract, _ side: OrderSide, in user: AppUser) async throws -> OrderLeftChartAndBookView {
        #expect(await user.store.openOrderTicket(for: stock, side: side))
        #expect(await user.nowSees(.kind(OrderFormView.self)))
        return try await chart(in: user)
    }

    private func chart(in user: AppUser) async throws -> OrderLeftChartAndBookView {
        func shown() -> OrderLeftChartAndBookView? { user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView }
        #expect(await user.waits { shown()?.chartCanvasView.model.bars.isEmpty == false })
        return try #require(shown())
    }

    private func close(in user: AppUser) async {
        await user.store.closeOrderWindow()
        await user.settle()
    }

    /// The broker says this quote, and no other one after it. An option is told to have none, so that nothing names the stock's price for it.
    private func say(_ quote: Quote, of contract: Contract, without option: Contract? = nil, in user: AppUser) async {
        await user.broker.setHoldPrices(true)
        await user.store.market.settled()
        await user.store.flushBrokerEvents()
        await user.settle()
        await user.broker.say(
            [.quoteUpdated(contractId: contract.id, quote: quote)]
                + (option.map { [.quoteUpdated(contractId: $0.id, quote: Quote(symbol: $0.symbol, last: nil))] } ?? [])
        )
        await user.store.flushBrokerEvents()
        await user.waits(.milliseconds(250))
        await user.settle()
    }

    // MARK: - 1. Every Window

    @Test("Candles and no quote: exercise, purchase, closing, sale, change and strategy", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func everyWindowWithoutAPrice(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let held = try await seedLongOption(in: user)

            var left = try await openExercise(of: held, in: user)
            await say(Self.noPrice, of: nvda, without: held.contract, in: user)
            #expect(user.store.openedReview()?.review.warnings.contains { $0.id == OrderReviewViewModel.exerciseNoStockPriceId } == true)
            try expectNoPriceOfNow(left, language, "exercise")
            await close(in: user)

            for side in [OrderSide.buy, .sell] {
                left = try await openForm(of: nvda, side, in: user)
                await say(Self.noPrice, of: nvda, in: user)
                try expectNoPriceOfNow(left, language, "\(side)")
                await close(in: user)
            }

            #expect(await user.store.openClosingReview(contractId: nvda.id))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            left = try await chart(in: user)
            await say(Self.noPrice, of: nvda, in: user)
            try expectNoPriceOfNow(left, language, "closing")
            await close(in: user)

            let working = try #require(user.store.effectiveOpenOrders.first {
                $0.contract.symbol == "NVDA" && $0.contract.kind != .option && !$0.isCombo && $0.status.isWorking
            })
            #expect(await user.store.openOrderChange(id: working.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            left = try await chart(in: user)
            await say(Self.noPrice, of: nvda, in: user)
            try expectNoPriceOfNow(left, language, "change")
            await close(in: user)

            // The builder needs prices to offer its review.
            await user.broker.setHoldPrices(false)
            await user.marketMovesOnce()
            await user.store.navigate(to: .trade)
            await user.settle()
            try await user.click(.named(user.store.localizer.string("trade.options")))
            try await user.click(.named(user.store.localizer.string("options.template.bull-call-spread")))
            #expect(await user.waits { user.controller.tradePageViewController.optionChainViewController.viewModel.builder.reviewSubject != nil })
            try await user.click(.named(user.store.localizer.string("options.ui.review"), in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            left = try await chart(in: user)
            await say(Self.noPrice, of: nvda, in: user)
            try expectNoPriceOfNow(left, language, "strategy")
        }
    }

    // MARK: - 2. It Comes, Goes and Comes Back

    /// Everything of the chart but the tag of the last price.
    private struct Rest: Equatable {
        let lines: [ChartTaggedLine]
        let included: [Double]
        let plot: CGRect
        let prices: [Double]
        let axisX: CGFloat
        let tags: [String]
        let spoken: [String]

        @MainActor
        init(_ canvas: ChartCanvasView, _ user: AppUser) {
            let layout = canvas.currentLayout
            let frame = layout.frame
            lines = canvas.model.lines
            included = canvas.model.includePrices
            plot = CGRect(x: frame.plot.minX, y: frame.plot.minY, width: frame.plot.width, height: frame.plot.height)
            prices = [frame.minPrice, frame.maxPrice]
            axisX = layout.priceAxisRect.minX
            // A price of the axis under the tag comes to light without it.
            tags = canvas.currentOverlayPlan.placedTags.filter { $0.id != "axis-last-price" && !$0.id.hasPrefix("ytick-") }
                .map { "\($0.id) \($0.text) \($0.frame)" }
            spoken = user.sight.things(in: canvas).filter { $0.role != "Tag" }.map { "\($0.role) \($0.name) \($0.value)" }
        }
    }

    @Test("The price goes and comes back: every other line and the scale stay where they are", arguments: [true, false])
    func nothingElseMoves(isExercise: Bool) async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let held = try await seedLongOption(in: user)
            let left = isExercise ? try await openExercise(of: held, in: user) : try await openForm(of: nvda, .buy, in: user)
            let canvas = left.chartCanvasView

            // The price of the last candle: without it the candle is the same one.
            let closing = try #require(canvas.model.bars.last?.close)
            let live = Quote(symbol: "NVDA", last: closing, previousClose: 178.39, feedKind: .live, lastTradeTimestamp: user.clock.now)
            let price = KeelFormat.price(closing, upTo: canvas.model.decimals)
            await say(live, of: nvda, in: user)
            try expectPriceOfNow(price, left, "at first")
            #expect(try candleLine(of: left).contains("Latest"))
            let before = Rest(canvas, user)
            #expect(before.lines.contains { $0.id == "avg" } && before.lines.contains { $0.id.hasPrefix("order.") })
            #expect(isExercise || before.lines.contains { $0.id.hasPrefix("draft.") })

            for (name, gone) in [
                ("missing", Self.noPrice), ("zero", Quote(symbol: "NVDA", last: 0, previousClose: 178.39)),
                ("below zero", Quote(symbol: "NVDA", last: -12.5, previousClose: 178.39)),
                ("no number", Quote(symbol: "NVDA", last: .nan)), ("infinite", Quote(symbol: "NVDA", last: .infinity))
            ] {
                await say(gone, of: nvda, without: held.contract, in: user)
                try expectNoPriceOfNow(left, .english, name)
                // Nor does VoiceOver or a pointer find one, in the chart or its head; the head of the window says the dash aloud.
                #expect(!user.sight.things(in: left).contains { $0.name == price || $0.name == "Latest" }, "\(name)")
                let now = Rest(canvas, user)
                if isExercise { #expect(now.lines == before.lines && now.included == before.included, "\(name)") }
                #expect(now.lines.filter { !$0.id.hasPrefix("draft.") } == before.lines.filter { !$0.id.hasPrefix("draft.") }, "\(name)")
                #expect(now.prices == before.prices && now.plot == before.plot && now.axisX == before.axisX, "\(name): \(now) \(before)")
                #expect(now == before, "\(name): \(now) \(before)")

                await say(live, of: nvda, in: user)
                try expectPriceOfNow(price, left, "after \(name)")
                #expect(try candleLine(of: left).contains("Latest"))
                #expect(Rest(canvas, user) == before, "after \(name)")
            }
        }
    }

    // MARK: - 3. An Old Price

    @Test("An old price stays with its mark, and the chart names the time that the review of the exercise names", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func oldPriceStays(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let held = try await seedLongOption(in: user)
            let left = try await openExercise(of: held, in: user)
            let canvas = left.chartCanvasView
            let localizer = user.store.localizer
            @MainActor func review() -> String { user.store.openedReview()?.review.warnings.first { $0.id == "exerciseLoss" }?.text ?? "" }

            // Now, at a fresh price: no mark.
            await say(Quote(symbol: "NVDA", last: 180, previousClose: 178.39, feedKind: .live, lastTradeTimestamp: user.clock.now), of: nvda, without: held.contract, in: user)
            try expectPriceOfNow("180.00", left, "live")
            #expect(try headLine(of: left).count == 3)

            // Delayed.
            await say(
                Quote(symbol: "NVDA", last: 181.5, previousClose: 178.39, feedKind: .delayed, lastTradeTimestamp: user.clock.now.addingTimeInterval(-900)),
                of: nvda, in: user
            )
            try expectPriceOfNow("181.50", left, "delayed")
            #expect(try headLine(of: left).last == localizer.string("phrase.delayed"))
            #expect(!canvas.model.isFrozen)

            // The connection is lost: the price of before, with its time.
            let traded = user.clock.now.addingTimeInterval(-30)
            await say(Quote(symbol: "NVDA", last: 184, previousClose: 178.39, feedKind: .live, lastTradeTimestamp: traded), of: nvda, in: user)
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            await user.settle()
            try expectPriceOfNow("184.00", left, "connection lost")
            #expect(canvas.model.isFrozen)
            let time = localizer.standingTime(traded, now: user.clock.now)
            #expect(try headLine(of: left).last == localizer.format("phrase.asOf", time), "\(review())")
            #expect(review().contains(time), "\(review())")
            #expect(try !candleLine(of: left).contains(latest(language)))
        }
    }

    @Test("On a Saturday the chart and the review name the same moment, frozen or not", arguments: [MarketDataFeedKind.frozen, .live])
    func oldPriceOnASaturday(_ kind: MarketDataFeedKind) async throws {
        try await AppUser.opensKeel(settings: settings(.english), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let held = try await seedLongOption(in: user)
            let left = try await openExercise(of: held, in: user)
            await user.broker.setHoldPrices(true)
            user.clock.setNow(Self.saturday)
            await user.settle()
            await say(Quote(symbol: "NVDA", last: 180, previousClose: 178.39, feedKind: kind, lastTradeTimestamp: Self.fridayClose), of: nvda, without: held.contract, in: user)
            #expect(await user.waits { user.store.openedReview()?.review.warnings.contains { $0.id == "exerciseLoss" } == true })
            await user.settle()
            try expectPriceOfNow("180.00", left, "\(kind)")
            #expect(left.chartCanvasView.model.isFrozen == (kind == .frozen))
            let review = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "exerciseLoss" }?.text)
            #expect(review.contains("NVDA was at 180.00") && review.contains("4:00 PM ET"), "\(review)")
            let head = try headLine(of: left)
            #expect(head.last == "As of Dec 4, 4:00 PM ET", "\(head)")
            #expect(try !candleLine(of: left).contains("Latest"))
        }
    }

    @Test("In the form of a stock the book and the head of the window mark an old price: the chart adds nothing")
    func oldPriceInAForm() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let left = try await openForm(of: nvda, .buy, in: user)
            await say(Quote(symbol: "NVDA", last: 180, previousClose: 178.39, feedKind: .frozen, lastTradeTimestamp: user.clock.now), of: nvda, in: user)
            try expectPriceOfNow("180.00", left, "frozen")
            #expect(left.chartCanvasView.model.isFrozen)
            #expect(try headLine(of: left).count == 3)
            #expect(try !candleLine(of: left).contains("Latest"))
        }
    }

    // MARK: - 4. No Trade Yet Today

    @Test("Only the close of the day before is known: it stands with its name, and is no price of now")
    func onlyThePreviousClose() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let left = try await openForm(of: nvda, .buy, in: user)
            await say(Quote(symbol: "NVDA", last: nil, previousClose: 178.39), of: nvda, in: user)
            #expect(try headLine(of: left) == ["NVDA", "178.39", "Close \u{2014}"])
            #expect(left.chartCanvasView.currentOverlayPlan.lastPriceTagRect == nil)
            #expect(try !candleLine(of: left).contains("Latest"))
        }
    }

    // MARK: - 5. The Button Beside the Price

    /// A217: the button of the candles stands behind the price, and once ran along with every digit and with the sign of the change.
    @Test("The button of the candles stands still while the price runs, and moves once at most when the price has a digit more", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func buttonStandsStill(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let left = try await openForm(of: nvda, .buy, in: user)
            func quote(_ last: Double?, _ close: Double?) -> Quote { Quote(symbol: "NVDA", last: last, previousClose: close, feedKind: .live, lastTradeTimestamp: user.clock.now) }

            // Up, down, not moved, without a comparison, without a price and back.
            await say(quote(184.35, 178.39), of: nvda, in: user)
            let place = left.intervalButton.frame
            for (last, close) in [
                (184.36, 178.39), (178.39, 178.39), (171.11, 178.39), (177.77, 178.39), (184.35, nil), (nil, nil), (184.35, 178.39), (162.04, 178.39), (160.55, 178.39)
            ] as [(Double?, Double?)] {
                await say(quote(last, close), of: nvda, in: user)
                #expect(left.intervalButton.frame == place, "\(String(describing: last)) after \(String(describing: close)): \(left.intervalButton.frame.minX) and not \(place.minX)")
                try expectNothingOverlaps(left)
            }

            // A digit more: one move at most, and none on the way back.
            var places: [CGFloat] = [place.minX]
            for last in [999.98, 999.99, 1_000.00, 1_000.01, 999.99, 1_000.00, 998.5, 184.35] {
                await say(quote(last, 999.5), of: nvda, in: user)
                try expectNothingOverlaps(left)
                if places.last != left.intervalButton.frame.minX { places.append(left.intervalButton.frame.minX) }
            }
            #expect(places.count <= 2 && places == places.sorted(), "\(places)")
        }
    }

    /// The symbol, the price, the change and the button stand beside each other.
    private func expectNothingOverlaps(_ left: OrderLeftChartAndBookView) throws {
        let head = try head(of: left), button = head.convert(left.intervalButton.bounds, from: left.intervalButton)
        let line = texts(in: head).filter { $0.frame.minY < 26 }.sorted { $0.frame.minX < $1.frame.minX }
        for (text, next) in zip(line, line.dropFirst()) { #expect(text.frame.minX + text.neededSize.width <= next.frame.minX, "\(text.text) \(next.text)") }
        for text in line.prefix(3) { #expect(text.frame.minX + text.neededSize.width <= button.minX || text.frame.minX >= button.maxX, "\(text.text) under the button") }
    }

    // MARK: - 6. Pictures

    @Test("Pictures", arguments: ["exercise-noprice", "exercise-oldprice", "exercise-price", "purchase-noprice", "purchase-price", "exercise-noprice-zh", "exercise-oldprice-zh"])
    func pictures(_ name: String) async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await AppUser.opensKeel(settings: settings(name.hasSuffix("-zh") ? .simplifiedChinese : .english), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let isExercise = name.hasPrefix("exercise")
            let held = isExercise ? try await seedLongOption(in: user) : nil
            if let held { _ = try await openExercise(of: held, in: user) } else { _ = try await openForm(of: nvda, .buy, in: user) }
            if name.contains("noprice") {
                await say(Self.noPrice, of: nvda, without: held?.contract, in: user)
            } else if name.contains("oldprice") {
                await user.broker.setHoldPrices(true)
                user.clock.setNow(Self.saturday)
                await user.settle()
                await say(
                    Quote(symbol: "NVDA", last: 180, previousClose: 178.39, feedKind: .frozen, lastTradeTimestamp: Self.fridayClose),
                    of: nvda, without: held?.contract, in: user
                )
            } else {
                await user.broker.setHoldPrices(true)
            }
            await user.waits(.seconds(1))
            await user.settle()
            for dark in [false, true] {
                let cut = texts(in: user.controller.orderWindowSheetController.view, dark: dark).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(cut.isEmpty, "\(name) dark=\(dark): \(cut)")
            }
            let root = try #require(user.window.contentView)
            root.layoutSubtreeIfNeeded()
            _ = try OffscreenRenderer.renderLightAndDark(view: root, size: root.bounds.size, scale: 2.0, to: folder, name: "a184-\(name)")
        }
    }
}
