import Foundation
import Testing
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

/// What the Gateway did not send, or does not keep up to date, on the pages that show it: `docs/dev/reviews/READ-1.md`, IN-2, IN-9, IN-10, IN-20.
@Suite("A73: what is missing or old says so on its page")
@MainActor
struct WhatIsMissingTests {
    private static func header(_ figures: AccountFigures, language: SupportedLanguage = .english) -> AccountHeaderViewModel {
        AccountHeaderViewModel.build(snapshot: figures, positionRows: [], localizer: Localizer(language: language), now: TradingFixture.now)
    }

    @Test("IN-10: a day's profit that IB has not sent is a dash without a colour, and nothing is computed from a missing buying power")
    func missingFigures() throws {
        let whole = try TradingFixture.account()
        let without = whole.marked(missing: [.dayPnL, .buyingPower], isAccountReady: true)
        let tiles = Self.header(without).tiles
        let day = try #require(tiles.first { $0.id == .dayPnL })
        #expect(day.formattedValue == KeelFormat.emDash && day.valueTone == .neutral)
        #expect(tiles.first { $0.id == .buyingPower }?.formattedValue == KeelFormat.emDash)
        #expect(Self.header(whole).tiles.first { $0.id == .buyingPower }?.formattedValue != KeelFormat.emDash)

        for (account, isMissing) in [(whole, false), (without, true)] {
            let ticket = try TradingFixture.ticket(environment: TradingFixture.environment(account: account))
            let cell = try #require(ticket.footer.cells.first { $0.id == "buyingPower" })
            #expect((cell.value == KeelFormat.emDash) == isMissing)
        }

        // Far more than the account has: only who knows the buying power can say that it is not enough.
        for (account, isMissing) in [(whole, false), (without, true)] {
            var ticket = try TradingFixture.ticket(environment: TradingFixture.environment(account: account))
            ticket.type("9000000", in: .size)
            let isTaken = ticket.commit(.size)
            #expect(isTaken)
            #expect(ticket.metrics.problems.contains(TicketCalculator.insufficientBuyingPowerMessage) == !isMissing)
        }
    }

    /// A store on the simulated market whose broker is told what to say.
    private static func open(_ body: @MainActor (KeelStore, SimulatedBroker) async throws -> Void) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        try await body(store, broker)
        await store.shutdown()
    }

    @Test("IN-10: neither What If nor the window of an alert makes a number of a figure that IB has not sent")
    func missingElsewhere() async throws {
        try await Self.open { store, broker in
            store.setWhatIfOpen(true)
            store.setWhatIfMovePercent(-10)
            @MainActor func after(_ id: String) -> String? { store.accountHeaderViewModel().whatIf.afterAccountMetrics.first { $0.id == id }?.formattedValue }
            @MainActor func window() throws -> String { try #require(AlertWindowViewModel(request: .account, store: store)).subjectDetail }
            #expect(after("bp") != nil && after("bp") != KeelFormat.emDash)
            #expect(try !window().contains(KeelFormat.emDash))

            let account = try #require(store.liveAccount)
            await broker.say([
                .accountPnLUpdated(accountId: account.accountId, pnl: LiveAccountPnLUpdate()),
                .accountUpdated(account.marked(missing: [.dayPnL, .buyingPower], isAccountReady: true))
            ])
            await store.flushBrokerEvents()
            #expect(after("bp") == KeelFormat.emDash && after("nl") != KeelFormat.emDash)
            #expect(try window().contains(KeelFormat.emDash))
            let power = store.accountHeaderViewModel().tiles.first { $0.id == .buyingPower }
            #expect(power?.formattedValue == KeelFormat.emDash && power?.scenarioProjectionText == nil)
        }
    }

    @Test("IN-18: while IB Gateway has not named the positions, the page does not say that there are none")
    func awaitedPositions() async throws {
        try await Self.open { store, broker in
            let account = try #require(store.liveAccount?.accountId)
            await broker.say([.positionsUpdated(accountId: account, positions: [])])
            await store.flushBrokerEvents()
            #expect(store.portfolioViewModelImmediate().positionsTab.emptyText == store.localizer.string("portfolio.emptyPositionsNone"))
            store.alertWatch.lineWasLost()
            #expect(store.connectionState.isConnected)
            #expect(store.portfolioViewModelImmediate().positionsTab.emptyText == "IB Gateway has not sent the positions yet.")
        }
    }

    @Test("IN-X1: what Keel itself says about a line stands in both languages; the words of IBKR stay as they are")
    func wordsOfKeel() {
        let chinese = Localizer(language: .simplifiedChinese)
        let phrases = TradingPhrases(localizer: chinese, now: TradingFixture.now)
        for text in ["IBKR does not know ZZTA.", "IB Gateway has not said what ZZTA is. Keel asks again.", "IBKR allows 3 order books at a time."] {
            let shown = phrases.line(text)
            #expect(shown != text && !shown.contains("know") && !shown.contains("again") && !shown.contains("books"), "\(shown)")
        }
        #expect(phrases.line("Requested market data is not subscribed.") == "Requested market data is not subscribed.")
        #expect(chinese.refusalSentence(.gatewayError(code: -1, message: "x"), now: TradingFixture.now) == chinese.string("market.askedAgain"))
    }

    @Test("IN-9: while IB resets the account its page says so in both languages")
    func resetting() throws {
        let figures = try TradingFixture.account().marked(missing: [], isAccountReady: false)
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let whole = try TradingFixture.account()
            let text = Self.header(figures, language: language).freshnessStamp
            #expect(text != Self.header(whole, language: language).freshnessStamp && !text.contains("account."))
        }
    }

    @Test("IN-20: who gets no answer from the Gateway learns where its question can stand")
    func consentWindow() {
        #expect(Localizer.english.string("gateway.problem.noAnswer").contains("accept the connection"))
        #expect(Localizer(language: .simplifiedChinese).string("gateway.problem.noAnswer").contains("\u{63A5}\u{53D7}\u{8FDE}\u{63A5}"))
    }

    @Test("IN-2: a figure of the chain that nothing keeps up to date says since when it stands; a dash says nothing")
    func standingCells() async throws {
        let clock = TestClock()
        let long = LongExpiry.nvidia
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: SimulatedBroker(clock: clock, longExpiry: long)
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let contract = try #require(CanonicalMarket.contract(for: "NVDA"))
        _ = await store.loadOptionExpirations(for: contract)
        _ = await store.loadOptionChain(for: contract, expiryId: long.expiryId)
        var environment = try #require(store.optionChainEnvironment(for: contract))
        func cells(_ strike: Double) -> [OptionCell] {
            var page = OptionChainViewModel(environment: environment)
            _ = page.chooseExpiry(long.expiryId)
            return page.rows(width: 1_000).flatMap { row -> [OptionCell] in
                if case .strike(let row) = row, row.id == strike { row.calls + row.puts } else { [] }
            }
        }
        let snapshot = try #require(environment.chains[long.expiryId])
        environment.chains[long.expiryId] = snapshot.standing(since: clock.now)
        let time = KeelFormat.timeOfDay(minute: EasternWallTime(date: clock.now).minuteOfDay)
        for cell in cells(185) + cells(250) {
            #expect(cell.isStanding == (cell.text != KeelFormat.emDash))
            if cell.isStanding { #expect(cell.help?.contains(time) == true) }
        }
        #expect(cells(185).contains { $0.isStanding })
        await store.shutdown()
    }
}
