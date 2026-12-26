import Foundation
import Synchronization
import Testing
@testable import KeelDomain

private final class HubLogCollector: LogSink {
    private let state = Mutex<(entries: [LogEntry], number: Int)>(([], 0))

    var count: Int { state.withLock { $0.entries.count } }

    func take(_ entry: LogEntry) { state.withLock { $0.entries.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int {
        state.withLock { s in
            s.number += 1
            return s.number
        }
    }
}

@Suite("A177 — BrokerEventHub first word, isolation, bounded memory, and throughput")
struct BrokerEventHubFirstWordA177Tests {
    private static let connectedDU0: BrokerConnectionState = .connected(
        accountId: .sample, mode: .paper, serverVersion: 228, readOnly: false, farms: []
    )

    @Test("Atomic replay delivers quote, Greeks, book, closed line, and refusal only to the new listener with zero duplicate logs")
    func atomicReplayOnlyToNewListenerWithZeroDuplicateLogs() async throws {
        let sink = HubLogCollector()
        let hub = BrokerEventHub(
            initialState: BrokerStateSnapshot(connection: Self.connectedDU0),
            log: KeelLog(sink: sink)
        )
        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
        let opt = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call, conId: 48_157_470)
        let refused = try Contract.stock("ZZZZ", conId: 999_999, name: "Unknown")
        let closed = try Contract.stock("AMD", conId: 4_391, name: "AMD")

        let first = hub.subscribeTracked()
        var firstIter = first.stream.makeAsyncIterator()
        _ = await firstIter.next() // initial connectionChanged

        let quoteTime = Date(timeIntervalSince1970: 1_796_400_000)
        let nvdaQuote = Quote(
            symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36, previousClose: 178.39,
            volume: 12_000, feedKind: .delayed, lastTradeTimestamp: quoteTime
        )
        let optGreeks = OptionGreeks(impliedVolatility: 0.48, delta: 0.52, gamma: 0.03, theta: -0.11, vega: 0.14, optionPrice: 6.20, underlyingPrice: 184.35)
        let nvdaBook = OrderBookSnapshot(
            symbol: "NVDA",
            bids: [DepthLevel(price: 184.34, size: 300, marketMaker: "NASDAQ")],
            asks: [DepthLevel(price: 184.36, size: 400, marketMaker: "ARCA")],
            isFullDepthSubscribed: true
        )
        let standingQuote = Quote(
            symbol: "AMD", last: 141.00, bid: 140.98, ask: 141.02, feedKind: .frozen, lastTradeTimestamp: quoteTime
        )

        hub.publish([
            .quoteUpdated(contractId: nvda.id, quote: nvdaQuote),
            .optionGreeksUpdated(contract: opt, greeks: optGreeks),
            .depthUpdated(contractId: nvda.id, book: nvdaBook),
            .quoteUpdated(contractId: closed.id, quote: standingQuote),
            .marketLineChanged(contractId: closed.id, line: .quote, hasLine: false),
            .marketLineRefused(contractId: refused.id, line: .quote, code: 200, message: "No security definition")
        ])

        // Drain the first listener so its pending queue is empty.
        for _ in 0..<6 { _ = await firstIter.next() }
        #expect(hub.pendingEventCount(for: first.id) == 0)
        let logsBefore = sink.count

        // Attach a late second listener, then immediately publish a newer NVDA tick.
        let second = hub.feed()
        let newerQuote = Quote(symbol: "NVDA", last: 185.10, bid: 185.09, ask: 185.11, feedKind: .live, lastTradeTimestamp: quoteTime.addingTimeInterval(5))
        hub.publish(.quoteUpdated(contractId: nvda.id, quote: newerQuote))

        // Only the single newer tick was logged and delivered to the first listener; zero repetition went to the first listener or the log.
        #expect(sink.count == logsBefore + 1)
        #expect(hub.pendingEventCount(for: first.id) == 1)
        let firstNext = await firstIter.next()
        #expect(firstNext == .quoteUpdated(contractId: nvda.id, quote: newerQuote))

        // Drain second listener until mark: verify it received state + open lines + newerQuote in monotonic order (never older after newer).
        let isCaughtUp = second.mark()
        let collected = Mutex<[BrokerEvent]>([])
        let secondReader = Task {
            for await ev in second.events {
                collected.withLock { $0.append(ev) }
            }
        }
        while !isCaughtUp() {
            await Task.yield()
        }
        secondReader.cancel()
        _ = await secondReader.value
        let secondEvents = collected.withLock { $0 }

        let nvdaQuotes = secondEvents.compactMap { event -> Quote? in
            if case .quoteUpdated(nvda.id, let q) = event { q } else { nil }
        }
        #expect(nvdaQuotes.last == newerQuote)
        if nvdaQuotes.count == 2 {
            // If keepsTurns preserved the initial price before newerQuote, older comes strictly before newer.
            #expect(nvdaQuotes[0] == nvdaQuote)
            #expect(nvdaQuotes[0].lastTradeTimestamp == quoteTime)
            #expect(nvdaQuotes[0].feedKind == .delayed)
        }

        let amdQuote = secondEvents.compactMap { event -> Quote? in
            if case .quoteUpdated(closed.id, let q) = event { q } else { nil }
        }.last
        #expect(amdQuote == standingQuote)
        #expect(amdQuote?.feedKind == .frozen)
        #expect(amdQuote?.lastTradeTimestamp == quoteTime)

        #expect(secondEvents.contains(.optionGreeksUpdated(contract: opt, greeks: optGreeks)))
        #expect(secondEvents.contains(.depthUpdated(contractId: nvda.id, book: nvdaBook)))
        #expect(secondEvents.contains(.marketLineChanged(contractId: closed.id, line: .quote, hasLine: false)))
        #expect(secondEvents.contains(.marketLineRefused(contractId: refused.id, line: .quote, code: 200, message: "No security definition")))

        hub.finishAll(permanentlyClose: true)
    }

    @Test("Closed lines, prior connections, and prior accounts are never repeated to a new listener")
    func closedLinesPriorConnectionsAndPriorAccountsAreNotRepeated() async throws {
        let nvda = try Contract.stock("NVDA", conId: 4_815_747)
        let aapl = try Contract.stock("AAPL", conId: 265_598)
        let hub = BrokerEventHub(initialState: BrokerStateSnapshot(connection: Self.connectedDU0))

        let q1 = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)
        let q2 = Quote(symbol: "AAPL", last: 221.26, bid: 221.25, ask: 221.27)
        hub.publish([
            .quoteUpdated(contractId: nvda.id, quote: q1),
            .quoteUpdated(contractId: aapl.id, quote: q2)
        ])

        // 1. Give up NVDA line: only AAPL is repeated.
        hub.forgetMarketLine(.quote, contractId: nvda.id)
        do {
            let stream = hub.subscribe()
            hub.finishAll()
            var seen: [BrokerEvent] = []
            for await ev in stream { seen.append(ev) }
            #expect(!seen.contains { if case .quoteUpdated(nvda.id, _) = $0 { true } else { false } })
            #expect(seen.contains(.quoteUpdated(contractId: aapl.id, quote: q2)))
        }

        // 2. Disconnect (and even a stray late quote arriving while disconnected): nothing from prior connection is repeated.
        hub.publish(.connectionChanged(.disconnected))
        hub.publish(.quoteUpdated(contractId: aapl.id, quote: Quote(symbol: "AAPL", last: 999.0)))
        #expect(hub.rememberedMarketLineCount == 0)
        do {
            let stream = hub.subscribe()
            hub.finishAll()
            var seen: [BrokerEvent] = []
            for await ev in stream { seen.append(ev) }
            #expect(seen == [.connectionChanged(.disconnected)])
        }

        // 3. Account change clears lines from prior account.
        hub.publish(.connectionChanged(Self.connectedDU0))
        hub.publish(.quoteUpdated(contractId: aapl.id, quote: q2))
        let otherAccount = AccountNumber("DU0000100")
        let otherConn: BrokerConnectionState = .connected(
            accountId: otherAccount, mode: .paper, serverVersion: 228, readOnly: false, farms: []
        )
        hub.publish(.connectionChanged(otherConn))
        #expect(hub.rememberedMarketLineCount == 0)
        do {
            let stream = hub.subscribe()
            hub.finishAll(permanentlyClose: true)
            var seen: [BrokerEvent] = []
            for await ev in stream { seen.append(ev) }
            #expect(seen == [.connectionChanged(otherConn)])
        }
    }

    @Test("quote.leavesPrice keeps prior priced quote across open-line replay and slow-reader coalescing")
    func leavesPricePreservedInReplayAndCoalescing() async throws {
        let nvda = try Contract.stock("NVDA", conId: 4_815_747)
        let hub = BrokerEventHub(initialState: BrokerStateSnapshot(connection: Self.connectedDU0))

        let slow = hub.subscribeTracked()
        let priced = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)
        let volumeOnlyAwaiting = Quote(symbol: "NVDA", volume: 500).awaitingPrices(true)
        #expect(volumeOnlyAwaiting.leavesPrice(of: priced))

        hub.publish([
            .quoteUpdated(contractId: nvda.id, quote: priced),
            .quoteUpdated(contractId: nvda.id, quote: volumeOnlyAwaiting)
        ])

        // New subscriber still receives the priced quote, not the no-price awaiting tick.
        let late = hub.subscribe()
        hub.finishAll()

        var slowQuotes: [Quote] = []
        for await ev in slow.stream {
            if case .quoteUpdated(nvda.id, let q) = ev { slowQuotes.append(q) }
        }
        var lateQuotes: [Quote] = []
        for await ev in late {
            if case .quoteUpdated(nvda.id, let q) = ev { lateQuotes.append(q) }
        }
        #expect(slowQuotes.last == priced)
        #expect(lateQuotes == [priced])

        // Explicit no-bid/ask (awaitsPrices == false) DOES replace it.
        let explicitEmpty = Quote(symbol: "NVDA")
        #expect(!explicitEmpty.leavesPrice(of: priced))
        hub.publish(.quoteUpdated(contractId: nvda.id, quote: explicitEmpty))
        let afterExplicit = hub.subscribe()
        hub.finishAll(permanentlyClose: true)
        var afterQuotes: [Quote] = []
        for await ev in afterExplicit {
            if case .quoteUpdated(nvda.id, let q) = ev { afterQuotes.append(q) }
        }
        #expect(afterQuotes == [explicitEmpty])
    }

    @Test("Bounded memory: 2,000 contracts opened and closed leave nothing behind")
    func twoThousandContractsOpenedAndClosedLeaveNothingBehind() async throws {
        let hub = BrokerEventHub(initialState: BrokerStateSnapshot(connection: Self.connectedDU0))
        let contracts = try (0..<2_000).map { i in
            try Contract.stock("C\(i)", conId: 200_000 + i, name: "Contract \(i)")
        }
        let options = try (0..<2_000).map { i in
            try Contract.option(underlying: "C\(i)", expiry: "20261218", strike: 100, right: .call, conId: 300_000 + i)
        }

        for i in 0..<2_000 {
            let c = contracts[i]
            let o = options[i]
            hub.publish([
                .quoteUpdated(contractId: c.id, quote: Quote(symbol: c.symbol, last: 100.0 + Double(i) * 0.01)),
                .optionGreeksUpdated(contract: o, greeks: OptionGreeks(impliedVolatility: 0.3, delta: 0.5)),
                .depthUpdated(contractId: c.id, book: OrderBookSnapshot(
                    symbol: c.symbol, bids: [DepthLevel(price: 99.9, size: 100, marketMaker: "IEX")], asks: [], isFullDepthSubscribed: true
                )),
                .marketLineChanged(contractId: c.id, line: .quote, hasLine: false),
                .marketLineRefused(contractId: c.id, line: .trades, code: 10_189, message: "No permission")
            ])
        }
        #expect(hub.rememberedMarketLineCount == 10_000)

        for i in 0..<2_000 {
            let c = contracts[i]
            let o = options[i]
            hub.forgetMarketLine(.quote, contractId: c.id)
            hub.forgetMarketLine(.quote, contractId: o.id)
            hub.forgetMarketLine(.book, contractId: c.id)
            hub.forgetMarketLine(.trades, contractId: c.id)
        }
        #expect(hub.rememberedMarketLineCount == 0)

        let late = hub.subscribe()
        hub.finishAll(permanentlyClose: true)
        var events: [BrokerEvent] = []
        for await ev in late { events.append(ev) }
        #expect(events == [.connectionChanged(Self.connectedDU0)])
    }

    @Test("Benchmark: 50,000 quotes through BrokerEventHub (smallest of 5 runs)")
    func fiftyThousandQuotesBenchmark() async throws {
        let contracts = try (0..<50).map { index in
            try Contract.stock("SYM\(index)", conId: 100_000 + index, name: "Symbol \(index)")
        }
        let sampleQuotes = contracts.enumerated().map { idx, contract in
            Quote(
                symbol: contract.symbol,
                last: 100.0 + Double(idx),
                bid: 99.99 + Double(idx),
                ask: 100.01 + Double(idx),
                previousClose: 99.50 + Double(idx),
                volume: 10_000,
                feedKind: .live
            )
        }

        let runs = 5
        var publishOnlyMs: [Double] = []
        var endToEndMs: [Double] = []

        for _ in 0..<runs {
            do {
                let hub = BrokerEventHub(initialState: BrokerStateSnapshot(connection: Self.connectedDU0))
                let stream = hub.subscribe()
                let start = ContinuousClock.now
                for i in 0..<50_000 {
                    let idx = i % contracts.count
                    let base = sampleQuotes[idx]
                    let px = (base.last ?? 100.0) + Double(i % 100) * 0.01
                    let q = Quote(
                        symbol: base.symbol,
                        last: px,
                        bid: px - 0.01,
                        ask: px + 0.01,
                        previousClose: base.previousClose,
                        volume: 10_000 + i,
                        feedKind: .live
                    )
                    hub.publish(.quoteUpdated(contractId: contracts[idx].id, quote: q))
                }
                let elapsed = start.duration(to: .now)
                let ms = Double(elapsed.components.seconds) * 1_000.0
                    + Double(elapsed.components.attoseconds) / 1e15
                publishOnlyMs.append(ms)
                hub.finishAll()
                var drained = 0
                for await _ in stream { drained += 1 }
                #expect(drained > 0)
            }

            do {
                let hub = BrokerEventHub(initialState: BrokerStateSnapshot(connection: Self.connectedDU0))
                let feed = hub.feed()
                let consumer = Task {
                    var count = 0
                    for await _ in feed.events { count += 1 }
                    return count
                }
                let start = ContinuousClock.now
                for i in 0..<50_000 {
                    let idx = i % contracts.count
                    let base = sampleQuotes[idx]
                    let px = (base.last ?? 100.0) + Double(i % 100) * 0.01
                    let q = Quote(
                        symbol: base.symbol,
                        last: px,
                        bid: px - 0.01,
                        ask: px + 0.01,
                        previousClose: base.previousClose,
                        volume: 10_000 + i,
                        feedKind: .live
                    )
                    hub.publish(.quoteUpdated(contractId: contracts[idx].id, quote: q))
                }
                hub.finishAll()
                let consumed = await consumer.value
                let elapsed = start.duration(to: .now)
                let ms = Double(elapsed.components.seconds) * 1_000.0
                    + Double(elapsed.components.attoseconds) / 1e15
                endToEndMs.append(ms)
                #expect(consumed > 0)
            }
        }

        let minPublish = publishOnlyMs.min() ?? 0
        let minEndToEnd = endToEndMs.min() ?? 0
        print("A177 BENCH AFTER publishOnly50k ms runs=\(publishOnlyMs.map { String(format: "%.2f", $0) }) min=\(String(format: "%.2f", minPublish))")
        print("A177 BENCH AFTER feedEndToEnd50k ms runs=\(endToEndMs.map { String(format: "%.2f", $0) }) min=\(String(format: "%.2f", minEndToEnd))")
        #expect(minPublish > 0)
        #expect(minEndToEnd > 0)
    }
}
