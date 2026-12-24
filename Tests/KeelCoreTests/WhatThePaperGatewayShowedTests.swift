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
}
