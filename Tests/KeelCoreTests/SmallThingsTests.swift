// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
@testable import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing

/// A76: small things that the reports of the steps had left open.
@Suite("KeelCore A76: small things left over")
@MainActor
struct SmallThingsTests {
    private static let chinese = Localizer(language: .simplifiedChinese)

    private func hasEnglishWords(_ text: String, except names: [String] = []) -> Bool {
        names.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }.contains { $0.isASCII && $0.isLowercase }
    }

    @Test("The note of a thin order book is Chinese in one piece")
    func noteOfAThinBook() {
        let phrases = TradingPhrases(localizer: Self.chinese, now: TradingFixture.now)
        let note = phrases.line(OrderBookLimitation.nyseTopOfBookOnly.note)
        #expect(note == Self.chinese.string("ticket.ui.topOfBookOnlyNote") && !hasEnglishWords(note, except: ["NYSE OpenBook"]), "\(note)")
        #expect(!hasEnglishWords(phrases.line(OrderBookLimitation.indexHasNoOrderBook.note)))
        let missing = phrases.line("Without the depth of ARCA, NYSE.")
        #expect(missing.contains("ARCA, NYSE") && !hasEnglishWords(missing), "\(missing)")
    }

    @Test("The sentence of an alert on an option names the option as the rest of the app does")
    func alertOnAnOption() throws {
        let contract = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
        let engine = EngineText(localizer: Self.chinese, now: TradingFixture.now)
        // The 18th of December.
        #expect(engine.contractLabel(contract) == "TSLA 12\u{6708}18\u{65E5} 340 \u{770B}\u{8DCC}")
        for condition in [AlertKindId.optionPriceAbove, .optionPriceBelow].map({ AlertCondition(kind: $0, parameters: [.value: .number(5)]) }) {
            let rule = try AlertRule(id: "a", subject: .option(contract: contract, position: nil), condition: condition)
            let sentence = engine.alertSentence(rule)
            #expect(sentence.contains(engine.contractLabel(contract)) && !hasEnglishWords(sentence), "\(rule.summaryText): \(sentence)")
        }
        // A stock has nothing to translate.
        #expect(engine.alertSentence("NVDA rises above 190.00").hasPrefix("NVDA "))
    }

    @Test("Every chart names an order with the words of the order window, a trailing stop in Chinese too")
    func ordersOnTheChart() async throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let clock = TestClock()
            let (store, root) = try await KeelStore.makeInMemoryTestStore(
                clock: clock, broker: SimulatedBroker(clock: clock), initialSettings: KeelSettings(language: language == .english ? .english : .simplifiedChinese)
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            for request in [
                BrokerOrderRequest(contract: try .stock("NVDA"), side: .sell, orderType: "TRAIL", quantity: 3, trailingPercent: 5, tif: .gtc),
                BrokerOrderRequest(contract: try .stock("NVDA"), side: .buy, orderType: "LMT", quantity: 3, limitPrice: 150, tif: .opg)
            ] { _ = try await store.broker.placeOrder(request) }
            await store.flushBrokerEvents()
            let orders = store.liveOpenOrders.filter { $0.contract.symbol == "NVDA" && $0.totalQuantity == 3 }
            #expect(orders.count == 2)
            let tags = await store.tradeChartViewModel().horizontalLevels.map(\.displayText)
            let phrases = TradingPhrases(localizer: store.localizer, now: clock.now)
            for order in orders {
                let level = try #require(order.relevantTrailStopPrice ?? order.relevantLimitPrice)
                let words = phrases.chartLabel(of: order, price: KeelFormat.price(level), quantity: 3)
                if order.orderType == "LMT" { #expect(tags.contains { $0.hasSuffix(words) }, "\(words) in \(tags)") }
                if language == .simplifiedChinese { #expect(!hasEnglishWords(words) && !words.contains("TRAIL"), "\(words)") }
            }
            if language == .english {
                #expect(tags.contains { $0.hasPrefix("Sell trailing stop ") } && tags.contains { $0.hasSuffix("Buy limit on open 150.00 \u{D7} 3") }, "\(tags)")
            } else {
                // Trailing stop.
                #expect(tags.contains { $0.contains("\u{8DDF}\u{8E2A}\u{6B62}\u{635F}") } && !tags.contains(where: { hasEnglishWords($0) }), "\(tags)")
            }
            await store.shutdown()
        }
    }

    @Test("A window of charts that is covered or minimized asks for its ranking no more; seen again it asks once, and once a minute from there")
    func windowOfChartsOutOfSight() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow), broker = OtherMarketBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        @MainActor func pass(_ seconds: Double) async -> Int {
            clock.advance(seconds: seconds)
            for _ in 0..<2 {
                for _ in 0..<20 { await Task.yield() }
                await store.market.settled()
            }
            return await broker.counts().runScanner
        }
        let window = MarketSurface("charts.window.semis"), other = MarketSurface("charts.window.mine")
        store.chartsGridState.poppedOutWindows = [ChartPopOutWindowState(setId: "semis", x: 0, y: 0)]
        store.setMainWindowSeen(false)
        #expect(!store.market.isScanInSight(.watchlist), "The main window has a notice of its own.")
        store.market.setNeeds([.scan("TOP_PERC_GAIN")], for: window)
        let first = await pass(0)
        #expect(await pass(61) == first + 1)

        store.setChartsWindowSeen(false, setId: "semis")
        #expect(store.market.isScanInSight(other))
        #expect(await pass(300) == first + 1)
        store.setChartsWindowSeen(true, setId: "semis")
        #expect(await pass(0) == first + 2)
        #expect(await pass(30) == first + 2)
        #expect(await pass(31) == first + 3)

        // The lock takes the needs of the window away, not the window: behind it, it is as covered as before.
        store.setChartsWindowSeen(false, setId: "semis")
        store.releaseChartsWindow(setId: "semis")
        #expect(!store.market.isScanInSight(window))
        // One that is closed begins anew.
        store.chartsGridState.poppedOutWindows = []
        store.releaseChartsWindow(setId: "semis")
        #expect(store.market.isScanInSight(window))
        await store.shutdown()
    }
}
