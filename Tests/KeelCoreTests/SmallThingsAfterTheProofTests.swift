// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `PLAN.md` A111: words and small things after the proof by hand (`reviews/PROOF-1.md`).
@Suite("KeelCore A111: small things after the proof by hand")
@MainActor
struct SmallThingsAfterTheProofTests {
    private typealias Fixture = TradingFixture
    private static let chinese = Localizer(language: .simplifiedChinese)

    private static func option(limit: Double) throws -> Order {
        try Order(orderId: 7, contract: Fixture.call(), side: .sell, orderType: "LMT", totalQuantity: 3, limitPrice: limit, tif: .gtc)
    }

    @Test("PRF-chinese-1: a price nobody touched stays as it works at IBKR, also before IBKR has said its price step")
    func untouchedPriceStays() throws {
        var environment = try Fixture.environment(Fixture.call())
        environment.priceIncrementRule = nil
        var ticket = OrderTicketViewModel(modifying: try Self.option(limit: 9.18), environment: environment)
        ticket.type("9.18", in: .limitPrice)
        ticket.type("2", in: .size)
        var isRead = ticket.commitAll()
        #expect(isRead)
        #expect(ticket.draft.limitPrice == 9.18 && ticket.patch.limitPrice == nil && ticket.fieldNotes[.limitPrice] == nil)
        ticket.type("9.27", in: .limitPrice)
        isRead = ticket.commitAll()
        #expect(isRead && ticket.draft.limitPrice == 9.27, "the order proves that the contract has steps of a cent")

        // An order on one of the usual steps proves nothing: there the usual steps go on.
        var usual = OrderTicketViewModel(modifying: try Self.option(limit: 9.20), environment: environment)
        usual.type("9.27", in: .limitPrice)
        isRead = usual.commitAll()
        #expect(isRead && usual.draft.limitPrice == 9.25)
        // What IBKR says counts.
        environment.priceIncrementRule = try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)])
        usual = OrderTicketViewModel(modifying: try Self.option(limit: 9.20), environment: environment)
        usual.type("9.27", in: .limitPrice)
        isRead = usual.commitAll()
        #expect(isRead && usual.draft.limitPrice == 9.27)
    }

    @Test("PRF-chinese-1: new prices leave the steps that the order proves, and no text calls them IBKR's")
    func provenStepsStay() throws {
        var environment = try Fixture.environment(Fixture.call())
        environment.priceIncrementRule = nil
        var ticket = OrderTicketViewModel(modifying: try Self.option(limit: 9.18), environment: environment)
        ticket.receive(environment)
        ticket.type("9.27", in: .limitPrice)
        let isRead = ticket.commitAll()
        #expect(isRead && ticket.draft.limitPrice == 9.27)
        #expect(ticket.prices.priceStepText.contains("0.01") && !ticket.prices.priceStepText.contains("IBKR"), "\(ticket.prices.priceStepText)")
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(review.sentence.contains("9.27") && review.sentText.contains("9.18 \u{2192} 9.27"), "\(review.sentence) \(review.sentText)")
        environment.priceIncrementRule = try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)])
        ticket.receive(environment)
        #expect(ticket.prices.priceStepText.contains("IBKR"))
    }

    @Test("PRF-loose-3: the note about a column names it as its head does, in Chinese too")
    func noteNamesTheColumn() {
        let engine = EngineText(localizer: Self.chinese, now: Fixture.now)
        for column in PortfolioColumnId.allCases {
            // `IV` stays as it is: the list of the stocks, whose notes say the same, has it over its column in both languages.
            let head = column == .impliedVolatility ? "IV" : column.localizedLabel(using: Self.chinese)
            for note in ["Moved \(column.label).", "\(column.label) is hidden.", "\(column.label) is 88 px wide."] {
                #expect(engine.note(note).contains(head), "\(engine.note(note)) lacks \(head)")
            }
        }
    }

    @Test("PRF-loose-10: beside the error of a stop that cannot be moved so stands no sentence that says how it will move")
    func noSentenceBesideAnError() throws {
        var ticket = try Fixture.ticket(.stop, side: .sell, environment: Fixture.environment(held: 600))
        ticket.type("190", in: .adjustTrigger)
        ticket.type("184.50", in: .adjustStop)
        #expect(ticket.commitAll() && ticket.more.adjustmentNote.contains("184.50"))
        ticket.type("1", in: .adjustTrigger)
        let isRead = ticket.commitAll()
        #expect(ticket.more.adjustment.contains { $0.error != nil }, "\(isRead)")
        #expect(ticket.more.adjustmentNote.isEmpty)
    }

    @Test("PRF-fates-11: the price of then is what the notice says; a percentage or a volume is none")
    func priceOfThen() {
        #expect(PeekMarketAndNoticeKinds.soundedPrice(in: "11:32:08 AM ET at 183.04") == 183.04)
        #expect(PeekMarketAndNoticeKinds.soundedPrice(in: "11:32:08 AM ET at 1,183.04") == 1_183.04)
        for other in ["11:32 AM ET at +5.02%", "11:32 AM ET at $1.20M", "11:32 AM ET at 1,200", "11:32 AM ET", "11:32 AM ET \u{00B7} Halted at 9.10 AM"] {
            #expect(PeekMarketAndNoticeKinds.soundedPrice(in: other) == nil, "\(other)")
        }
    }

    @Test("PRF-fates-8, -11, -15, chinese-22, -23: the preview of a notice and of an order in Chinese, with two orders on the stock")
    func previewsInChinese() async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock, clientId: 0)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await broker.addOrder(ofOtherProgram: try Order(
            id: "second", orderId: 0, permId: 900_001, clientId: 0, contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT",
            totalQuantity: 10, limitPrice: 170, tif: .gtc, outsideRth: true, status: .submitted
        ))
        await store.flushBrokerEvents()
        await store.navigate(to: .notifications)
        store.notificationsCategory = .all
        store.setSelection(.notification(id: "n3"))
        store.openPeek()
        let texts = "\(await store.settledPeekPanel())"
        let stop = "\u{5356}\u{51FA}\u{6B62}\u{635F} 172.00 \u{00D7} 600", limit = "\u{4E70}\u{5165}\u{9650}\u{4EF7} 170.00 \u{00D7} 10" // sell stop, buy limit
        #expect(texts.contains("\(stop)\u{3001}\(limit)") || texts.contains("\(limit)\u{3001}\(stop)"), "both orders in Chinese words")
        #expect(!texts.contains("Sell stop") && !texts.contains("\"Read\""))
        #expect(texts.contains("183.04"), "the price at which the alert sounded")

        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: "second"))
        let order = await store.settledPeekPanel()
        let marks = order.overviewFacts.compactMap { fact -> String? in
            if case .text(_, _, _, _, let mark) = fact.kind { mark } else { nil }
        }
        #expect(marks == ["\u{5EF6}\u{957F}"], "\(marks)") // extended
        await store.shutdown()
    }

    @Test("PRF-orders-16: of two orders on a position the row names the stop")
    func stopFirst() async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock, clientId: 0)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        for (id, type) in [("a-limit", "LMT"), ("b-stop", "STP")] {
            await broker.addOrder(ofOtherProgram: try Order(
                id: id, orderId: 0, permId: id == "a-limit" ? 900_001 : 900_002, clientId: 0, contract: try Contract.stock("MSFT"),
                side: type == "LMT" ? .buy : .sell, orderType: type, totalQuantity: 10, limitPrice: type == "LMT" ? 400 : nil,
                auxPrice: type == "STP" ? 420 : nil, tif: .gtc, status: .submitted
            ))
        }
        await store.flushBrokerEvents()
        let row = try #require(await store.portfolioViewModel().positionsTab.rows.first { $0.underlyingSymbol == "MSFT" && $0.kind == .position })
        #expect(row.workingOrderChipText?.contains("420.00") == true, "\(row.workingOrderChipText ?? "none")")
        await store.shutdown()
    }

    @Test("PRF-fates-19: Trade and the preview take the range of 52 weeks from IBKR")
    func oneRange() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let quote = try #require(store.equityOrIndexQuote(forSymbol: "NVDA"))
        let high = try #require(quote.week52High), low = try #require(quote.week52Low)
        store.setSelection(.symbol("NVDA"))
        store.openPeek()
        let panel = "\(await store.settledPeekPanel())"
        #expect(panel.contains(KeelFormat.price(high)) && panel.contains(KeelFormat.price(low)))
        await store.shutdown()
    }

    @Test("PRF-fates-22: only a fill has a time of IB Gateway")
    func whoseTime() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .notifications)
        store.notificationsCategory = .all
        let model = NotificationsViewModel(store: store)
        func labels(_ id: String) throws -> [String] {
            store.setSelection(.notification(id: id))
            let reader = try #require(model.reader(width: 600))
            #expect(reader.id == id)
            return reader.facts.map(\.label)
        }
        #expect(try labels("n5").contains("Time reported by IB Gateway"))
        let own = try labels("n4")
        #expect(own.contains("Time") && !own.contains("Time reported by IB Gateway"), "\(own)")
        await store.shutdown()
    }

    @Test("PRF-chinese-6, -10, -11: one contract has one name in Chinese, ET is written before the time, and no space stands between two words")
    func chineseNames() throws {
        let phrases = TradingPhrases(localizer: Self.chinese, now: Fixture.now)
        let contract = try Fixture.call()
        let call = "\u{770B}\u{6DA8}" // call
        #expect(phrases.contractLabel(contract).hasSuffix(call) && phrases.contractLabel(contract) == phrases.contractName(contract))
        #expect(phrases.withDays(ofContractsIn: contract.displayLabel).hasSuffix(call))
        let standing = QuoteStanding(since: Fixture.now, reason: .farm)
        let mark = Self.chinese.standingMark(standing, now: Fixture.now)
        #expect(!mark.contains("ET") && mark.hasPrefix("\u{7F8E}\u{4E1C}"), "\(mark)") // US Eastern
        #expect(Localizer.english.standingMark(standing, now: Fixture.now).hasSuffix(" ET"))
        #expect(!Self.chinese.format("portfolio.modifyTitle", "X").contains(" "))
        // Wide brackets without a space before them.
        #expect(Self.chinese.bracketed("X", "Y") == "X\u{FF08}Y\u{FF09}" && Localizer.english.bracketed("X", "Y") == "X (Y)")
    }

    @Test("PRF-chinese-7: a day of another year is read whole")
    func dayOfAnotherYear() {
        let shown = WorkspaceDayNames(language: .simplifiedChinese).translated("Wed, Mar 10 2027")
        #expect(shown.contains("2027\u{5E74}") && shown.contains("3\u{6708}10\u{65E5}"), "\(shown)")
    }

    @Test("PRF-chinese-8: the space bar has its name in the user's language")
    func spaceBar() {
        #expect(KeyShortcut(key: .space).displayString(in: Self.chinese) == "\u{7A7A}\u{683C}")
        #expect(KeyShortcut(key: .space).displayString(in: .english) == "Space")
    }

    @Test("PRF-loose-11: until a whole candle has passed since the order was placed, nothing is said about how close the market was")
    func closestWaitsForACandle() throws {
        let placed = Fixture.eastern(2026, 12, 21, 10, 32)
        func closest(at now: Date, _ bars: [Bar]) throws -> PeekClosestPrice? {
            PeekClosestPrice.of(
                try Order(orderId: 1, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .day),
                placedAt: placed, waitsForLower: true, fiveMinuteBars: bars, dailyBars: [], last: 181, now: now, schedule: .usEquities
            )
        }
        func bar(_ minute: Int, low: Double) -> Bar {
            Bar(timestamp: Fixture.eastern(2026, 12, 21, 10, minute), open: 182, high: 183, low: low, close: 182, volume: 1)
        }
        #expect(try closest(at: placed.addingTimeInterval(60), [bar(25, low: 180.5), bar(30, low: 180.1)]) == nil)
        #expect(try closest(at: placed.addingTimeInterval(600), [bar(30, low: 180.1), bar(35, low: 180.6)])?.price == 180.6)
    }

    @Test("PRF-fates-10: the note about a closing order that waits says that its bid is a delayed one")
    func delayedBidIsNamed() {
        for localizer in [Localizer.english, Self.chinese] {
            for key in ["review.sent.waitsDelayedBid", "review.sent.waitsDelayedAsk", "became.note.delayedBid", "became.note.delayedAsk"] {
                let text = localizer.format(key, "2.41", "10:17 AM ET")
                #expect(text.contains("2.41") && text.contains(localizer.language == .english ? "delayed" : "\u{5EF6}\u{65F6}"), "\(text)")
            }
        }
    }

    @Test("PRF-fates-25: within one second the entry that came last stands on top")
    func orderWithinASecond() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a111-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotificationStore(diskStore: try DiskStore(rootDirectory: root))
        let account = AccountNumber("DU0000000")
        let second = Fixture.eastern(2026, 12, 21, 10, 33)
        // Keel hears of the order in the middle of the second; IB gives the fill the whole one.
        for (id, moment) in [("b-order", second.addingTimeInterval(0.6)), ("z-fill", second), ("a-later", second)] {
            let item = NotificationItem(id: id, timestamp: moment, kind: .order, title: id, body: "", isUnread: true)
            _ = try await store.append(item, of: .account(account), asOf: second)
        }
        #expect(try await store.allItems(for: account).map(\.id) == ["a-later", "z-fill", "b-order"])
    }

    @Test("PRF-loose-14: while Keel is locked nobody sees its page, so macOS tells")
    func lockedIsNotLooking() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        store.isAppInForeground = true
        #expect(store.isSomebodyLooking)
        #expect(await store.lockWorkspace())
        #expect(!store.isSomebodyLooking)
    }

    @Test("PRF-loose-4: a popover goes with the view in which its button stands")
    func popoverGoesWithTheView() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        store.togglePopover("portfolio.columns")
        #expect(store.overlays.popover != nil)
        store.setDisplayMode(.gallery, for: .portfolio)
        #expect(store.overlays.popover == nil)
    }

    @Test("PRF-fates-27: an order for the closing auction does not say that it can still fill for hours")
    func auctionOrder() async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock, clientId: 0)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        for (id, type) in [("auction", "MOC"), ("plain", "MKT")] {
            await broker.addOrder(ofOtherProgram: try Order(
                id: id, orderId: 0, permId: id == "plain" ? 900_002 : 900_001, clientId: 0, contract: try Contract.stock("QQQ"), side: .buy,
                orderType: type, totalQuantity: 10, status: type == "MOC" ? .preSubmitted : .submitted
            ))
        }
        await store.flushBrokerEvents()
        store.selectPortfolioTab(.orders)
        for (id, waits) in [("auction", true), ("plain", false)] {
            store.setSelection(.order(id: id))
            store.openPeek()
            #expect(store.isPeekShown(saying: "Not now") == waits, "\(id)")
        }
        await store.shutdown()
    }
}

extension KeelStore {
    @MainActor
    fileprivate func isPeekShown(saying words: String) -> Bool { String(describing: peekPanelViewModel()).contains("\"\(words)\"") }
}
