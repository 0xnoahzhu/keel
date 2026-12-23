import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain

/// What a person sees when IB has no market data line left for something that is on the screen.
@Suite("Using the app: market data lines")
@MainActor
struct UsingMarketLinesTests {
    /// Enough readers to take every line there is.
    private static let crowd: [Contract] = {
        let letters = "ABCDEFGHIJ".map(String.init)
        return letters.flatMap { first in letters.compactMap { try? Contract.stock("Z" + first + $0) } }
    }()

    @Test("A34: a price without a line stands as frozen, its alerts are not watched, and both come back by themselves")
    func linesRunOut() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            try await user.chooses("View", "Trade")
            let nvidia = try #require(store.market.knownContract("NVDA"))
            #expect(store.quote(for: nvidia)?.feedKind == .live)
            @MainActor func headSaysFrozen() -> Bool { user.describesWindow("NVDA").split(separator: "\n").contains { $0.contains("%") && $0.contains(" Frozen") } }
            #expect(!headSaysFrozen())

            await user.broker.subscribeQuotes(Self.crowd)
            #expect(await user.waits { store.quote(for: nvidia)?.feedKind == .frozen })
            #expect(await user.waits { headSaysFrozen() }, "\(user.describesWindow("NVDA"))")
            #expect(await user.waits { store.alertEngineState.notifications.contains { $0.title == "Alerts not watched: no market data line" } })
            #expect(store.alertEngineState.notifications.count { $0.title == "Alerts not watched: no market data line" } == 1)
            try await user.click(.named("1", in: TradeQuoteHeaderView.self))
            #expect(await user.waits { !user.describesWindow("Not watched: no market data line").isEmpty }, "\(user.describesWindow("Alert"))")
            await user.press(.escape)
            try await user.chooses("View", "Notifications")
            try await user.click(.named("All, ", in: NotificationCategoriesView.self))
            #expect(await user.waits { !user.describesWindow("Alerts not watched: no market data line").isEmpty })
            try await user.chooses("View", "Trade")

            await user.broker.unsubscribeQuotes(Self.crowd)
            #expect(await user.waits { store.quote(for: nvidia)?.feedKind == .live })
            #expect(await user.waits { !headSaysFrozen() })
            try await user.click(.named("1", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            #expect(await user.waits { user.describesWindow("Not watched").isEmpty })
        }
    }

    @Test("A46: an alert without a line has a red bell and a button that leads to the lines")
    func freesALine() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            await user.broker.subscribeQuotes(Self.crowd)
            #expect(await user.waits { user.store.alertEngineState.notifications.contains { $0.title == "Alerts not watched: no market data line" } })
            try await user.click(.named("1", in: TradeQuoteHeaderView.self))
            try await user.click(.named("Free a Line\u{2026}", in: BellPopoverBodyView.self))
            await user.turns(to: try #require(await user.opensWindow("settings")))
            #expect(await user.waits { !user.describesWindow("Market data lines").isEmpty })
        }
    }

    @Test("A34: the symbol of the open order window keeps its line")
    func orderKeepsItsLine() async throws {
        try await AppUser.opensKeel { user in
            let nvidia = try #require(user.store.market.knownContract("NVDA"))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            await user.broker.subscribeQuotes(Self.crowd)
            await user.settle()
            #expect(user.store.quote(for: nvidia)?.feedKind == .live)
        }
    }
}
