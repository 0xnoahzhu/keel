import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelStorage

/// The simulated market sends more than IBKR does: here the same pages stand over the mock gateway.
@Suite("A85: figures that IBKR does not send, over the mock gateway", .timeLimit(.minutes(2)))
@MainActor
struct NumbersReadAgainGatewayTests {
    @Test("NUM2-X2: the card of a held stock has its change of the day, although IBKR sends no close with a position")
    func changeOfTheDay() async throws {
        let rig = await BrokerRig()
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let held = try #require(store.livePositions.first { $0.contract.symbol == "AAPL" })
        #expect(held.previousClose == nil)
        try await rig.until("the quote of the stock has come") { store.equityOrIndexQuote(forSymbol: "AAPL")?.previousClose != nil }
        try await rig.until("IBKR has valued the position") {
            store.livePositions.first { $0.id == held.id }.map { $0.marketPrice != nil && $0.unrealizedPnL != nil } == true
        }
        let row = try #require(store.currentPortfolioPositionRows().first { $0.id == held.id })
        let position = try #require(store.livePositions.first { $0.id == held.id })
        let close = try #require(store.equityOrIndexQuote(forSymbol: "AAPL")?.previousClose), last = try #require(position.marketPrice)
        #expect(row.lastPrice != nil)
        store.cards.open(about: .position(held.id))
        let today = try #require(store.cards.model()).page.card
        #expect(today.l3 == "Today" && today.v3 == KeelFormat.percent((last - close) / close * 100, decimals: 1), "\(today.l3) \(today.v3)")
        store.cards.close()
        await store.shutdown()
        await rig.gateway.shutDown()
    }

    @Test("NUM2-1: while the profit of the account is held back, a day on which something was closed is a dash and Unrealized is IBKR's figure")
    func profitHeldBack() async throws {
        let rig = await BrokerRig()
        await rig.gateway.holdBackProfit(true)
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await rig.until("every position has its day") { !store.livePositions.isEmpty && store.livePositions.allSatisfy { $0.dayPnL != nil } }
        let account = try #require(store.liveAccount)
        #expect(account.missing.contains(.dayPnL) && store.liveAccountPnL?.dayPnL == nil)
        @MainActor func tile(_ id: AccountFigureId) -> String? { store.accountHeaderViewModel().tiles.first { $0.id == id }?.formattedValue }
        if account.realizedPnL != 0 {
            #expect(tile(.dayPnL) == KeelFormat.emDash && store.knownDayPnL == nil)
        } else {
            #expect(tile(.dayPnL) == KeelFormat.signed(store.knownDayPnL, decimals: 2) && store.knownDayPnL != nil)
        }
        #expect(tile(.unrealizedPnL) == KeelFormat.signed(account.unrealizedPnL, decimals: 2))
        await rig.gateway.holdBackProfit(false)
        try await rig.until("the profit of the account has come") { store.liveAccountPnL?.dayPnL != nil }
        #expect(tile(.dayPnL) == KeelFormat.signed(store.liveAccountPnL?.dayPnL, decimals: 2))
        await store.shutdown()
        await rig.gateway.shutDown()
    }
}
