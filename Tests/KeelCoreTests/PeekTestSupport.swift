import Foundation
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

extension KeelStore {
    /// The panel as the user sees it a moment later: everything its open tab asked for has been answered.
    @MainActor
    func settledPeekPanel(
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) async -> PeekPanelViewModel {
        await settlePeek()
        await flushBrokerEvents()
        return peekPanelViewModel(windowWidth: windowWidth, windowHeight: windowHeight)
    }

    /// IB has answered for today and the trading days before it: every fill of theirs is on record.
    @MainActor
    func recordKnownDays(before count: Int) async throws {
        let schedule = SessionSchedule.usEquities
        var dates: Set<TradeDate> = [schedule.tradeDate(at: clock.now)]
        for _ in 0..<count {
            if let earliest = dates.min() { dates.insert(schedule.previousTradingDay(before: earliest)) }
        }
        _ = try await orderLedger.recordGatewayExecutions(liveExecutions, coveredTradeDates: dates, answeredAt: clock.now)
        peekState.ledger = nil
    }
}
