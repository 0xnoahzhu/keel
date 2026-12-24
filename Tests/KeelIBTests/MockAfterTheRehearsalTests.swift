import Foundation
import KeelDomain
import KeelIB
import KeelWire
import Testing
@testable import KeelMock

/// `PLAN.md` A102, point 13.
@Suite("A102: the mock after the rehearsal", .timeLimit(.minutes(1)))
struct MockAfterTheRehearsalTests {
    @Test("REH-T15: without quotes there is no order book")
    func refusedBook() async throws {
        let rig = await MockGatewayRig(WireScenarioBuilder.paperDay(), limits: .none)
        try await rig.client.connect()
        _ = try await rig.heard()
        await rig.gateway.setAccess("KO", .none)
        let heard = try await rig.heard {
            try await rig.client.send(.reqMktDepth(IBMarketDepthRequest(reqId: 7, contract: IBWireContract(symbol: "KO"), numRows: 5, isSmartDepth: true)))
        }
        #expect(heard.errors.map { [$0.id, $0.errorCode] } == [[7, 354]])
        await rig.end()
    }

    @Test("REH-T21: the candle that has only begun has the volume of its part")
    func firstCandle() throws {
        let day = TradeDate(year: 2026, month: 12, day: 22)
        let moment = day.easternDate(hour: 10, minute: 30).addingTimeInterval(12)
        let path = WirePath(
            seed: WirePath.seed(of: "NVDA"), last: 180, previousClose: 178, volatility: 0.4, averageVolume: 180_000_000, step: 0.01,
            moment: moment, calendar: WireScenarioBuilder.paperDay().calendar, hours: .stock
        )
        let today = try #require(path.days(1).last)
        let bars = path.bars(of: today, spans: [DateInterval(start: day.easternDate(hour: 9, minute: 30), end: day.easternDate(hour: 16, minute: 0))], seconds: 60)
        let last = try #require(bars.last), whole = bars.dropLast().suffix(10).map(\.volume)
        #expect(last.start == day.easternDate(hour: 10, minute: 30))
        #expect(last.volume > 0 && last.volume < (whole.max() ?? 0) * 0.5, "\(last.volume) beside \(whole)")
    }
}
