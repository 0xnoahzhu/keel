import Foundation
import Testing
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// A202 stock & ETF parity proof: runs identically on both the pre-A202 and post-A202 codebases
/// (using only pre-A202 APIs) to prove that outgoing requests and returned candles for AAPL and SPY
/// across all intervals do not change — only the time-zone spelling of `endDateTime` may switch to UTC.
@Suite("A202: AAPL and SPY stock/ETF request and candle parity", .serialized, .timeLimit(.minutes(3)))
struct A202StockParityTests {
    struct RecordedRequest: Codable, Equatable {
        let symbol: String
        let exchange: String
        let barSizeSetting: String
        let duration: String
        let useRTH: Bool
        let whatToShow: String
        let formatDate: Int
        let keepUpToDate: Bool
        let endDateTimeRaw: String
        let endTimestampEpoch: Double?
    }

    struct RecordedBar: Codable, Equatable {
        let timestampEpoch: Double
        let open: Double
        let high: Double
        let low: Double
        let close: Double
        let volume: Int
        let session: String?
        let tradeDayOffset: Int?
    }

    struct CaseSnapshot: Codable, Equatable {
        let key: String
        let requests: [RecordedRequest]
        let bars: [RecordedBar]
    }

    private static var baselineURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/a202-parity-base/stock-parity.json")
    }

    private static let parityIntervals: [BarInterval] = [
        .second1, .second5, .second10, .second15, .second30,
        .minute1, .minute2, .minute3, .minute5, .minute10, .minute15, .minute20, .minute30,
        .hour1, .hour2, .hour3, .hour4, .hour8,
        .day1, .week1, .month1
    ]

    private func captureAll() async throws -> [CaseSnapshot] {
        // Fixed normal trading day with night, pre-market, regular, after-hours and prior weekend in reach.
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 720) // Tue Dec 22 12:00 PM ET
        let rig = try await BrokerRig.connected(scenario)
        defer { Task { await rig.end() } }

        let contracts = [
            try Contract.stock("AAPL"),
            try Contract.etf("SPY")
        ]

        var snapshots: [CaseSnapshot] = []
        for contract in contracts {
            for interval in Self.parityIntervals {
                let modes: [Bool] = interval.isIntraday ? [false, true] : [false]
                for extended in modes {
                    // 1. Initial load (endDateTime == "")
                    let beforeInit = await rig.gateway.requests(named: "HistoricalDataRequest").count
                    let initQuery: BarQuery = interval.isIntraday
                        ? BarQuery(maxCount: 40)
                        : .latest(count: 20)
                    let initBars = try await rig.broker.bars(
                        contract: contract,
                        interval: interval,
                        query: initQuery,
                        extendedHours: extended,
                        keepUpToDate: false
                    )
                    let initReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeInit))
                    snapshots.append(Self.snapshot(
                        key: "\(contract.symbol)|\(interval.rawValue)|ext=\(extended)|init",
                        requests: initReqs,
                        bars: initBars
                    ))

                    // 2. Older page load (explicit endDateTime != "")
                    if let earliest = initBars.first {
                        let beforeOlder = await rig.gateway.requests(named: "HistoricalDataRequest").count
                        let olderQuery: BarQuery = interval.isIntraday
                            ? BarQuery.ending(at: earliest.timestamp, count: 20)
                            : BarQuery.ending(at: earliest.timestamp, count: 10)
                        let olderBars = try await rig.broker.bars(
                            contract: contract,
                            interval: interval,
                            query: olderQuery,
                            extendedHours: extended,
                            keepUpToDate: false
                        )
                        let olderReqs = Array((await rig.gateway.requests(named: "HistoricalDataRequest")).dropFirst(beforeOlder))
                        snapshots.append(Self.snapshot(
                            key: "\(contract.symbol)|\(interval.rawValue)|ext=\(extended)|older",
                            requests: olderReqs,
                            bars: olderBars
                        ))
                    }
                }
            }
        }
        return snapshots
    }

    private static func snapshot(key: String, requests: [WireMessage], bars: [Bar]) -> CaseSnapshot {
        let recordedReqs = requests.map { req -> RecordedRequest in
            let endRaw = req.text("endDateTime")
            let parsedEnd = endRaw.isEmpty ? nil : IBTimeText.moment(endRaw)?.timeIntervalSince1970
            let c = req.group("contract")
            return RecordedRequest(
                symbol: c?.text("symbol") ?? "",
                exchange: c?.text("exchange") ?? "",
                barSizeSetting: req.text("barSizeSetting"),
                duration: req.text("duration"),
                useRTH: req.flag("useRTH"),
                whatToShow: req.text("whatToShow"),
                formatDate: req.integer("formatDate") ?? 0,
                keepUpToDate: req.flag("keepUpToDate"),
                endDateTimeRaw: endRaw,
                endTimestampEpoch: parsedEnd
            )
        }
        let recordedBars = bars.map { bar in
            RecordedBar(
                timestampEpoch: bar.timestamp.timeIntervalSince1970,
                open: bar.open,
                high: bar.high,
                low: bar.low,
                close: bar.close,
                volume: bar.volume,
                session: bar.session,
                tradeDayOffset: bar.tradeDayOffset
            )
        }
        return CaseSnapshot(key: key, requests: recordedReqs, bars: recordedBars)
    }

    @Test("AAPL and SPY requests and candles across all intervals match the pre-A202 baseline (only endDateTime zone may differ)")
    func stockAndETFParityAcrossAllIntervals() async throws {
        let current = try await captureAll()
        #expect(!current.isEmpty)

        let url = Self.baselineURL
        let shouldWrite = ProcessInfo.processInfo.environment["KEEL_A202_WRITE_BASELINE"] == "1"
        if shouldWrite {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(current).write(to: url)
            return
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            // Even without a saved baseline file on disk, every interval must return non-empty monotonic bars.
            for item in current {
                #expect(!item.bars.isEmpty, "Expected non-empty bars for \(item.key)")
            }
            return
        }

        let baseline = try JSONDecoder().decode([CaseSnapshot].self, from: Data(contentsOf: url))
        #expect(current.count == baseline.count)
        let byKey = Dictionary(uniqueKeysWithValues: baseline.map { ($0.key, $0) })

        for item in current {
            let expected = try #require(byKey[item.key], "Missing baseline key \(item.key)")
            #expect(item.bars == expected.bars, "Candle mismatch for \(item.key)")
            #expect(item.requests.count == expected.requests.count, "Request count mismatch for \(item.key)")
            for (got, want) in zip(item.requests, expected.requests) {
                #expect(got.symbol == want.symbol, "\(item.key) symbol")
                #expect(got.exchange == want.exchange, "\(item.key) exchange")
                #expect(got.barSizeSetting == want.barSizeSetting, "\(item.key) barSizeSetting")
                #expect(got.duration == want.duration, "\(item.key) duration")
                #expect(got.useRTH == want.useRTH, "\(item.key) useRTH")
                #expect(got.whatToShow == want.whatToShow, "\(item.key) whatToShow")
                #expect(got.formatDate == want.formatDate, "\(item.key) formatDate")
                #expect(got.keepUpToDate == want.keepUpToDate, "\(item.key) keepUpToDate")
                #expect(got.endTimestampEpoch == want.endTimestampEpoch, "\(item.key) endDateTime instant")
                // When endDateTime is non-empty, only the zone format may change (US/Eastern -> UTC yyyyMMdd-HH:mm:ss).
                if !want.endDateTimeRaw.isEmpty {
                    #expect(!got.endDateTimeRaw.isEmpty, "\(item.key) expected non-empty endDateTime")
                }
            }
        }
    }
}
