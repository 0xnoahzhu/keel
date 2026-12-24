import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// What the owner saw on the first day with a paper Gateway (`PLAN.md` A115).
@MainActor
@Suite("A115: what the paper Gateway showed")
struct WhatThePaperGatewayShowedTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let chinese = Localizer(language: .simplifiedChinese)

    @MainActor
    private final class Fixture {
        let clock = TestClock(now: WhatThePaperGatewayShowedTests.start)
        let broker: OtherMarketBroker
        let store: KeelStore

        init() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a115-\(UUID().uuidString)", isDirectory: true)
            broker = OtherMarketBroker(clock: clock, mode: .silent)
            store = try KeelStore(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent(sound: SilentSoundOutput()))
            try await store.start()
            await settle()
        }

        func settle() async { for _ in 0..<40 { await store.flushBrokerEvents() } }
    }

    // MARK: - Two Decimals

    /// The owner, 2026-12-24: "For amounts it is enough to show two decimals."
    @Test("No way to write a price from a dollar on has a third decimal; below a dollar there are at most four")
    func formats() {
        for value in [1, 1.0051, 9.185, 52.3149, 176.2033, 184.355, 1_184.3551, -3.125, 6_083.2799] {
            for isOption in [false, true] {
                for text in [
                    KeelFormat.price(value, isOption: isOption), KeelFormat.priceChange(value, of: 184.355, isOption: isOption),
                    KeelFormat.priceDistance(value), KeelFormat.priceDistance(value, near: 184.355), KeelFormat.priceDistance(0.0525, near: 184.355)
                ] {
                    #expect(text.split(separator: ".").last?.count == 2, "\(value): \(text)")
                }
            }
        }
        #expect(KeelFormat.price(0.4567) == "0.4567" && KeelFormat.priceChange(-0.0012, of: 0.4567) == "\u{2212}0.0012")
        #expect(KeelFormat.price(0.45678) == "0.4568")
        // Below a dollar today and above it last month: each price as it is alone.
        #expect(KeelFormat.price(7.48, upTo: 4) == "7.48" && KeelFormat.price(0.4567, upTo: 4) == "0.4567")
        #expect(KeelFormat.priceChange(-6.6433, of: 0.4567) == "\u{2212}6.64")
        // A field has the whole price: what stands there is what is sent when nobody changes it.
        #expect(KeelFormat.typedPrice(184.355) == "184.3550" && KeelFormat.typedPrice(1_184.3) == "1184.30")
    }

    @Test("The axis of a chart has no step finer than its decimals")
    func axis() {
        let ticks = ChartGeometry.pixelTicks(min: 184.350, max: 184.362, pixelsPerUnit: 20_000, targetCount: 6, minPixelsApart: 20, maxDecimals: 2).ticks
        for tick in ticks {
            let cents: Double = tick * 100
            #expect(abs(cents - cents.rounded()) < 1e-6, "\(ticks)")
        }
    }

    // MARK: - The Strip

    @Test("An index of which only the close is known shows it with the tag of the closed market and without a change")
    func onlyClose() throws {
        let strip = MarketStripViewModel.build(
            settings: KeelSettings(), timestamp: Self.start, replayMoment: nil,
            instruments: ["NDX": MarketStripInstrument(
                contract: try .index("NDX"), quote: Quote(symbol: "NDX", last: nil, previousClose: 21_480.25, lastTradeTimestamp: nil)
            )]
        )
        let item = try #require(strip.items.first { $0.baseSymbol == "NDX" })
        #expect(item.formattedLast == "21,480.25" && item.changePercent == nil && item.isClosed, "\(item)")
    }

    @Test("In regular hours a minute without one price for any symbol is said at the strip, once, and leaves with the next price")
    func noPrices() async throws {
        let fixture = try await Fixture()
        let store = fixture.store
        let said = Localizer.english.string("strip.noPrices")
        store.quietPrices.countsFrom = nil
        guard store.dataBudget.marketDataLinesUsed >= QuietPricesDesk.fewestLines else {
            Issue.record("The market of this test has only \(store.dataBudget.marketDataLinesUsed) lines")
            return
        }
        store.lookForQuietPrices()
        fixture.clock.advance(by: .seconds(40))
        store.lookForQuietPrices()
        #expect(store.marketStrip.frozenText != said)
        fixture.clock.advance(by: .seconds(30))
        store.lookForQuietPrices()
        #expect(store.marketStrip.frozenText == said)
        await fixture.broker.emit(.quoteUpdated(contractId: Self.zzta.id, quote: Quote(
            symbol: Self.zzta.symbol, last: 0.45, previousClose: 0.44, lastTradeTimestamp: fixture.clock.now
        )))
        await fixture.settle()
        #expect(store.marketStrip.frozenText != said)
    }

    // MARK: - The Book

    @Test("The line under the book is Chinese in one piece and names only what is missing")
    func bookNote() {
        let phrases = TradingPhrases(localizer: Self.chinese, now: TradingFixture.now)
        let note = phrases.line("Without the depth of NYSE, ARCA, NASDAQ. Best bid and ask only: 15 more.")
        let words = note.replacingOccurrences(of: "NYSE, ARCA, NASDAQ", with: "")
        #expect(note.contains("NYSE, ARCA, NASDAQ") && note.contains("15") && !words.contains { $0.isASCII && $0.isLowercase }, "\(note)")
    }

    // MARK: - Orders

    @Test("PRF-chinese-1: Modify on an option order changes nothing by itself while the price step is not known")
    func modifyKeepsThePrice() async throws {
        let fixture = try await Fixture()
        let option = try Contract.option(underlying: "ZZTA", expiry: "20270115", strike: 5, right: .call)
        await fixture.broker.emit(.orderUpdated(try Order(
            id: "o1", orderId: 1, accountId: OtherMarketBroker.accountId, contract: option, side: .sell, orderType: "LMT", totalQuantity: 2,
            limitPrice: 9.18, tif: .gtc, status: .submitted
        )))
        await fixture.settle()
        #expect(fixture.store.openModifyOrderPopover(orderId: "o1"))
        let popover = await fixture.store.portfolioViewModel().modifyPopover
        #expect(popover.priceInputText == "9.18" && popover.proposedPatch == nil, "\(popover)")
    }

    // MARK: - Interruptions

    @Test("JN4-S3: reading the entry of an outage keeps its times")
    func timesStay() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a115-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotificationStore(diskStore: try DiskStore(rootDirectory: root))
        let gap = DateInterval(start: Self.start.addingTimeInterval(-600), duration: 180)
        try await store.append(NotificationItem(
            id: "conn-1", timestamp: gap.end, kind: .connection, title: "IB Gateway connection lost", body: "-", interruptions: [gap]
        ), of: .everyone, asOf: Self.start)
        try await store.markAllRead(in: nil)
        #expect(try await store.allItems(for: nil).first?.interruptions == [gap])
        #expect(try await store.allIdentifiers() == ["conn-1"])
    }

    private final class Day: ReplayDataSource {
        let gaps: [DateInterval]
        init(_ gaps: [DateInterval]) { self.gaps = gaps }
        var replaySchedule: SessionSchedule { .usEquities }
        func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint? { nil }
        func replayPositions(at moment: ReplayMoment) -> [Position]? { nil }
        func replayQuote(symbol: String, at moment: ReplayMoment) -> Quote? { nil }
        func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] { minutes.map { _ in nil } }
        func replayDayPnLByMinute(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] { minutes.map { _ in nil } }
        func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent] { [] }
        func replayInterruptions() -> [DateInterval] { gaps }
        func replayTradeCount(on tradeDate: TradeDate) -> Int { 0 }
    }

    @Test("JN4-S-X2: an interruption over the end of the trade date is shaded on both days, each its own part")
    func twoDays() throws {
        let day = TradeDate(year: 2026, month: 12, day: 3)
        let gap = DateInterval(start: day.easternDate(hour: 19, minute: 40), end: day.easternDate(hour: 20, minute: 10))
        let source = Day([gap])
        let engine = ReplayEngine(now: TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52))
        engine.source = source
        #expect(engine.timelineViewModel().interruptions.map { $0.upperBound - $0.lowerBound } == [10])
        #expect(engine.enterReplay(tradeDate: day))
        #expect(engine.timelineViewModel().interruptions.map { $0.upperBound - $0.lowerBound } == [20])
    }

    // MARK: - Two Decimals in What Is Copied

    @Test("What is copied and what an order's sentence says has two decimals from a dollar on, and all four below it")
    func copied() async throws {
        let fixture = try await Fixture()
        let store = fixture.store
        let (cheap, dear) = (Self.zzta, OtherMarketBroker.contract(for: "QRNX"))
        func position(_ contract: Contract, _ price: Double) throws -> Position {
            try Position(
                id: contract.id, accountId: OtherMarketBroker.accountId, contract: contract, quantity: 100, averagePrice: price, marketPrice: price,
                previousClose: price, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0
            )
        }
        await fixture.broker.emit(.positionsUpdated(accountId: OtherMarketBroker.accountId, positions: [try position(cheap, 0.4567), try position(dear, 343.7669)]))
        await fixture.settle()
        store.setSelection(.position(id: cheap.id))
        #expect(store.copyableSelectionText()?.hasSuffix("@ 0.4567") == true, "\(store.copyableSelectionText() ?? "nothing")")
        store.setSelection(.position(id: dear.id))
        #expect(store.copyableSelectionText()?.hasSuffix("@ 343.77") == true, "\(store.copyableSelectionText() ?? "nothing")")
        await store.shutdown()
    }

    @Test("A condition that is opened again keeps the whole price of a stock below a dollar")
    func conditionKeepsItsPrice() throws {
        var ticket = try TradingFixture.ticket()
        ticket.openConditionEditor()
        ticket.updateConditionEditor { $0.priceText = "0.4567" }
        let isTaken = ticket.commitConditionEditor()
        #expect(isTaken)
        ticket.openConditionEditor()
        #expect(ticket.conditionEditor?.priceText == "0.4567")
    }

    // MARK: - The Fourth Reading

    @Test("JN4-F5: a start with IB Gateway takes the notices of the simulated market out of Notification Center, and no others")
    func noticesOfTheDemo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a115-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = TestClock(now: Self.start), disk = try DiskStore(rootDirectory: root)
        func note(_ id: String) -> NotificationItem { NotificationItem(id: id, timestamp: Self.start, kind: .fill, title: id, body: "-") }
        try await NotificationStore(diskStore: try DiskStore(rootDirectory: disk.sampleDayDirectory)).append(note("demo-fill"), of: .everyone, asOf: Self.start)
        try await NotificationStore(diskStore: disk).append(note("paper-fill"), of: .everyone, asOf: Self.start)
        let notifier = SilentUserNotifier()
        let store = try KeelStore(
            broker: OtherMarketBroker(clock: clock, mode: .silent), clock: clock, diskStore: disk,
            effects: .silent(sound: SilentSoundOutput(), notifier: notifier)
        )
        try await store.start()
        for _ in 0..<200 where notifier.removedNotificationIds.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(notifier.removedNotificationIds == ["demo-fill"])
        await store.shutdown()
    }

    @Test("JN4-S-X1: a notice about a held option is not over while IBKR's list of the positions is on its way")
    func riskWaitsForTheList() async throws {
        let fixture = try await Fixture()
        let (store, broker, own) = (fixture.store, fixture.broker, OtherMarketBroker.accountId)
        let option = try Contract.option(underlying: "ZZTA", expiry: "20270518", strike: 5, right: .call)
        let held = try Position(
            id: option.id, accountId: own, contract: option, quantity: -2, averagePrice: 3, marketPrice: 2, previousClose: 2, dayPnL: 0, unrealizedPnL: 0,
            realizedPnL: 0
        )
        func send(_ event: BrokerEvent) async {
            // The risks are looked at once in some seconds.
            fixture.clock.advance(by: .seconds(5))
            await broker.emit(event)
            await fixture.settle()
        }
        await send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: own, knowsPositions: false, knowsOrders: false)))
        await send(.positionsUpdated(accountId: own, positions: []))
        let id = "risk-\(own.text)-\(option.id)-expiration-20270518"
        try await store.notificationStore.append(NotificationItem(
            id: id, timestamp: fixture.clock.now, kind: .optionRisk, title: "Short \(option.displayLabel) expires today", body: "-", needsAction: true
        ), of: .account(own), asOf: fixture.clock.now)
        func isOpen() async throws -> Bool? { try await store.notificationStore.allItems(for: own).first { $0.id == id }?.needsAction }
        #expect(try await isOpen() == true)
        await send(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: own)))
        #expect(try await isOpen() == true)
        await send(.positionsUpdated(accountId: own, positions: [held]))
        #expect(try await isOpen() == true)
        // The list without it: now it is over.
        await send(.positionsUpdated(accountId: own, positions: []))
        #expect(try await isOpen() == false)
        await store.shutdown()
    }

    @Test("JN4-L8: of the headlines of a long day the newest 500 stay")
    func headlines() async throws {
        let fixture = try await Fixture()
        for number in 0..<700 {
            await fixture.broker.emitHeadline(NewsHeadline(
                id: "n\(number)", providerCode: "BRFG", providerName: "Briefing", timestamp: Self.start, dayOffset: 0, minuteET: 640, timeLabel: "10:40 AM",
                headline: "Headline \(number)", relatedSymbols: [], directlyMentionsQuerySymbol: false
            ))
        }
        await fixture.settle()
        #expect(fixture.store.liveHeadlines.count == 500 && fixture.store.liveHeadlines.first?.id == "n699", "\(fixture.store.liveHeadlines.count)")
        await fixture.store.shutdown()
    }

    @MainActor
    private final class Hub {
        let clock = TestClock(now: WhatThePaperGatewayShowedTests.start)
        let broker: OtherMarketBroker
        let hub: MarketHub
        private let root: URL

        init(isConnected: Bool = true) async throws {
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a115")
            broker = OtherMarketBroker(clock: clock)
            if isConnected { try await broker.connect() }
            hub = MarketHub(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), configuration: MarketHubConfiguration())
            await hub.start()
        }

        /// The person goes from page to page.
        func changePages(_ times: Int, with need: MarketNeed) async {
            for number in 0..<times {
                hub.setNeeds(number.isMultiple(of: 2) ? [need, .quote(OtherMarketBroker.contract(for: "QRNX"))] : [need], for: .tradeFacts)
                await hub.settled()
            }
        }

        func close() async {
            await hub.stop()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("JN4-L6: a symbol that IBKR does not know is not asked for with every change of a page")
    func unknownSymbol() async throws {
        let desk = try await Hub()
        await desk.broker.setRefusal(.gatewayError(code: 200, message: "No security definition has been found for the request"), for: .contractMetadata)
        await desk.changePages(50, with: .facts("ZZTA"))
        let asked = await desk.broker.counts().contractMetadata
        #expect((1...3).contains(asked), "\(asked)")
        await desk.close()
    }

    @Test("JN4-L-X1: what a stock costs to borrow is asked for again after growing pauses, and not while the history is silent")
    func openFees() async throws {
        let desk = try await Hub()
        await desk.broker.setFeeOpen(true, for: "ZZTA")
        desk.hub.setNeeds([.facts("ZZTA"), .figures(OtherMarketBroker.contract(for: "ZZTA"))], for: .tradeFacts)
        func pass(minutes: Int) async -> Int {
            let before = await desk.broker.counts().contractMetadata
            for _ in 0..<minutes * 4 {
                desk.clock.advance(by: .seconds(15))
                await desk.hub.settled()
                try? await Task.sleep(for: .milliseconds(2))
            }
            return await desk.broker.counts().contractMetadata - before
        }
        await desk.hub.settled()
        let speaking = await pass(minutes: 20)
        #expect((3...6).contains(speaking), "\(speaking)")
        desk.hub.historySilence = HistorySilence(since: desk.clock.now)
        #expect(await pass(minutes: 20) == 0)
        desk.hub.historySilence = nil
        await desk.broker.setFeeOpen(false, for: "ZZTA")
        #expect(await pass(minutes: 6) >= 1)
        #expect(desk.hub.facts("ZZTA").value?.isBorrowFeeOpen != true)
        #expect(await pass(minutes: 12) == 0)
        await desk.close()
    }

    @Test("What a stock costs to borrow is asked for where it is shown: not for the rows of a list, and at once when the facts of one are opened")
    func feeOfOpenFacts() async throws {
        let desk = try await Hub()
        let symbols = ["ZZTA", "QRNX"]
        desk.hub.setNeeds(Set(symbols.map { .facts($0) }), for: .watchlist)
        await desk.hub.settled()
        #expect(symbols.allSatisfy { desk.hub.facts($0).value != nil })
        // Nor later: an open fee of a row is no reason to ask for its facts again.
        for _ in 0..<40 {
            desk.clock.advance(by: .seconds(15))
            await desk.hub.settled()
        }
        #expect(await desk.broker.feeQuestions.isEmpty)
        #expect(await desk.broker.counts().contractMetadata == 2)

        desk.hub.setNeeds([.facts("ZZTA"), .figures(OtherMarketBroker.contract(for: "ZZTA"))], for: .tradeFacts)
        await desk.hub.settled()
        #expect(await desk.broker.feeQuestions == ["ZZTA"])
        #expect(desk.hub.facts("ZZTA").value?.isBorrowFeeOpen != true)
        // Another page and back: it is known for the day.
        desk.hub.setNeeds([], for: .tradeFacts)
        desk.hub.setNeeds([.facts("ZZTA"), .figures(OtherMarketBroker.contract(for: "ZZTA"))], for: .tradeFacts)
        await desk.hub.settled()
        #expect(await desk.broker.feeQuestions == ["ZZTA"])
        await desk.close()
    }

    @Test("The hours that came before IBKR's calendar are asked for again for a row of a list too, until the calendar is there")
    func openHoursOfARow() async throws {
        let desk = try await Hub()
        await desk.broker.setHoursOpen(true, for: "ZZTA")
        desk.hub.setNeeds([.facts("ZZTA")], for: .watchlist)
        await desk.hub.settled()
        #expect(await desk.broker.counts().contractMetadata == 1)
        func pass(minutes: Int) async {
            for _ in 0..<minutes * 4 {
                desk.clock.advance(by: .seconds(15))
                await desk.hub.settled()
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        await pass(minutes: 2)
        #expect(await desk.broker.counts().contractMetadata >= 2)
        await desk.broker.setHoursOpen(false, for: "ZZTA")
        await pass(minutes: 10)
        #expect(desk.hub.facts("ZZTA").value?.areHoursOpen != true)
        // Its fee is still open, and nobody shows it: no question more.
        let asked = await desk.broker.counts().contractMetadata
        await pass(minutes: 10)
        #expect(await desk.broker.counts().contractMetadata == asked)
        #expect(await desk.broker.feeQuestions.isEmpty)
        await desk.close()
    }

    @Test("What a page asked before the connection stood is asked for when it stands, and not five minutes later")
    func askedBeforeTheConnection() async throws {
        let desk = try await Hub(isConnected: false)
        desk.hub.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await desk.hub.settled()
        #expect(desk.hub.facts("ZZTA").error != nil)
        try await desk.broker.connect()
        for _ in 0..<200 where !desk.hub.facts("ZZTA").isReady {
            try? await Task.sleep(for: .milliseconds(5))
            await desk.hub.settled()
        }
        #expect(desk.hub.facts("ZZTA").isReady)
        await desk.close()
    }

    @Test("JN4-L6: news providers that do not answer are not asked with every change of a page, and are there when they answer")
    func silentProviders() async throws {
        let desk = try await Hub()
        await desk.broker.setNews(.notAnswered)
        await desk.changePages(50, with: .newsProviders)
        let asked = await desk.broker.counts().newsProviders
        #expect((1...3).contains(asked), "\(asked)")
        await desk.broker.setNews(.two)
        for _ in 0..<40 where !desk.hub.newsProviders().isReady {
            desk.clock.advance(by: .seconds(15))
            await desk.hub.settled()
        }
        #expect(desk.hub.newsProviders().value?.count == 2)
        await desk.close()
    }
}
