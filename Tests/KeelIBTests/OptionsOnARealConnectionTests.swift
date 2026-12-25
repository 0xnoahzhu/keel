import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` A93: the option page and the previews over `IBBroker` and the mock gateway.
@Suite("A93: options on a real connection", .timeLimit(.minutes(2)))
@MainActor
struct OptionsOnARealConnectionTests {
    /// Keel itself, with the option page of Apple open at one expiry.
    @MainActor private final class Desk {
        let rig: BrokerRig
        let store: KeelStore
        let expiry: String
        private let root: URL
        /// The contracts in view, once the page is open.
        private var visible: [Contract]?

        init(_ scenario: WireScenario, expiry: String, budget: IBMarketDataBudgetConfiguration = .init()) async throws {
            self.expiry = expiry
            rig = await BrokerRig(scenario, budget: budget)
            (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
            try await store.start()
        }

        func open(_ visible: [Contract] = []) {
            self.visible = visible
            store.syncOptionChainNeeds(symbol: "AAPL", expiryIds: [expiry], visibleContracts: visible)
        }

        /// The page as it stands now, at the open expiry.
        var page: OptionChainViewModel {
            var page = OptionChainViewModel(environment: store.chainEnvironment(for: BrokerRig.apple))
            page.chooseExpiry(expiry)
            return page
        }

        var chain: OptionChain? { page.chain }

        /// Which strike is at the money is known once the stock has a price, and on a busy computer its options can have theirs first.
        var isStockPriced: Bool { (chain?.spot ?? 0) > 0 }

        func close() {
            visible = nil
            store.syncOptionChainNeeds(symbol: nil)
        }

        /// The page declares again what it reads whenever something came, as `TradePageViewController` does.
        func until(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: @MainActor () -> Bool) async throws {
            try await rig.until(what, sourceLocation: sourceLocation) {
                if let visible { open(visible) }
                return isTrue()
            }
        }

        func end() async {
            #expect(await rig.gateway.wireFaults == [])
            await store.shutdown()
            await rig.gateway.shutDown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func scenario(_ change: (inout WireScenario, String) throws -> Void = { _, _ in }) throws -> (WireScenario, String) {
        var scenario = WireScenarioBuilder.paperDay()
        let apple = try #require(scenario.instrument("AAPL"))
        let today = TradeDate(easternCalendarDateOf: scenario.moment).yyyymmdd
        let chain = try #require(scenario.chains.first { $0.underlying == apple.id })
        let expiry = try #require(chain.expirations.filter { $0 > today }.dropFirst(3).first)
        try change(&scenario, expiry)
        return (scenario, expiry)
    }

    /// The money at 90 % in one expiry, tick 24 at 45 %.
    private static func beforeEarnings() throws -> (WireScenario, String) {
        try scenario { scenario, expiry in
            let apple = try #require(scenario.instrument("AAPL"))
            scenario.instruments[apple.id]?.impliedVolatility = 0.45
            let place = try #require(scenario.chains.firstIndex { $0.underlying == apple.id })
            scenario.chains[place].volatility[expiry] = 0.9
        }
    }

    private static func move(_ page: OptionChainViewModel, at spot: Double, _ volatility: Double, now: Date) throws -> Double {
        let day = try #require(page.expiry).tradeDate
        return OptionExpiryTime.expectedMove(spot: spot, volatility: volatility, years: OptionExpiryTime.yearsLeft(until: day, at: now)).dollars
    }

    @Test("Tick 24 at 45 % and the money at 90 %: header, chip, band and payoff go by 90 %; an expiry nobody opened by 45 %, and says so")
    func oneVolatility() async throws {
        let (scenario, expiry) = try Self.beforeEarnings()
        let desk = try await Desk(scenario, expiry: expiry)
        desk.open()
        try await desk.until("the chain has the volatility of its options") { desk.isStockPriced && (desk.chain?.impliedVolatility ?? 0) > 0.8 }
        try await desk.until("tick 24 has come") { desk.store.newestVolatility(of: BrokerRig.apple, kind: .implied) == 0.45 }
        try await desk.until("the option at the money has a price") {
            desk.chain.map { $0.rows[$0.atmIndex].call.ask != nil } ?? false
        }

        var page = desk.page
        let chain = try #require(page.chain)
        #expect(abs(chain.impliedVolatility - 0.9) < 0.01)
        let wide = try Self.move(page, at: chain.spot, chain.impliedVolatility, now: page.environment.now)
        #expect(chain.expectedMove == wide)
        #expect(page.expiry?.expectedMove == wide)
        let text = "\u{00B1}$\(KeelFormat.decimal(wide))"
        #expect(page.header.expectedMoveValue == text)
        #expect(page.header.impliedVolatilityValue == "\(KeelFormat.decimal(chain.impliedVolatility * 100, decimals: 1))%")
        #expect(page.header.impliedVolatilityHelp == Localizer.english.string("options.help.iv"))
        let chips = page.expiryStrip(width: 4_000).chips
        let own = try #require(chips.first { $0.id == expiry })
        #expect(own.moveText == "\u{00B1}\(KeelFormat.decimal(wide))")
        let thirtyDays = Localizer.english.string("options.help.thirtyDays")
        #expect(!own.help.contains(thirtyDays))
        for row in chain.rows { #expect(row.isInsideExpectedMove == (abs(row.strike - chain.spot) <= wide + 1e-9)) }

        let other = try #require(page.environment.expirations.last { $0.id != expiry })
        #expect(other.expectedMove == OptionExpiryTime.expectedMove(
            spot: chain.spot, volatility: 0.45, years: OptionExpiryTime.yearsLeft(until: other.tradeDate, at: page.environment.now)
        ).dollars)
        #expect(try #require(chips.first { $0.id == other.id }).help.contains(thirtyDays))

        let atTheMoney = chain.rows[chain.atmIndex].strike
        page.clickCell(strike: atTheMoney, right: .call, side: .buy)
        let payoff = try #require(page.builder.payoff(in: ChartBox(width: 400, height: 200)))
        #expect(abs((payoff.spotX - payoff.moveFromX) - (payoff.moveToX - payoff.spotX)) < 1)
        let left = payoff.geometry.readout(atX: payoff.moveFromX).price
        #expect(abs(left - (chain.spot - wide)) < 1, "the band of the payoff is the same move")
        await desk.end()
    }

    @Test("IB sends a new volatility: that of the money moves header, move and band; tick 24 moves the facts and the other expiries")
    func volatilityMoves() async throws {
        let (scenario, expiry) = try Self.beforeEarnings()
        let desk = try await Desk(scenario, expiry: expiry)
        desk.open()
        try await desk.until("the chain has the volatility of its options") { desk.isStockPriced && (desk.chain?.impliedVolatility ?? 0) > 0.8 }
        let option = try #require(desk.store.optionAtTheMoney(of: BrokerRig.apple, expiry: expiry))
        #expect(desk.store.market.needs(for: .optionChain).contains(.quote(option)))
        try await desk.until("the line of the option is open") { desk.store.market.quote(option).value?.greeks != nil }
        let before = try #require(desk.chain?.expectedMove)

        await desk.rig.gateway.changeVolatility(of: "AAPL", to: 0.6, expiry: expiry)
        try await desk.until("the header has the new one") { abs((desk.chain?.impliedVolatility ?? 0) - 0.6) < 0.01 }
        let after = try #require(desk.chain?.expectedMove)
        #expect(after < before * 0.7 && desk.page.expiry?.expectedMove == after)

        await desk.rig.gateway.changeVolatility(of: "AAPL", to: 0.5)
        try await desk.until("the figure for 30 days is new") { desk.store.newestVolatility(of: BrokerRig.apple, kind: .implied) == 0.5 }
        #expect(abs((desk.chain?.impliedVolatility ?? 0) - 0.6) < 0.01, "an open expiry keeps its own")
        await desk.end()
    }

    @Test("More rows in sight than there are lines: the price of the stock and the options at the money keep theirs")
    func headerKeepsItsLines() async throws {
        let (scenario, expiry) = try Self.beforeEarnings()
        let desk = try await Desk(
            scenario, expiry: expiry, budget: IBMarketDataBudgetConfiguration(softMarketDataLinesLimit: 40, hardMarketDataLinesLimit: 100)
        )
        desk.open()
        try await desk.until("the chain has the volatility of its options") {
            desk.isStockPriced && (desk.chain?.impliedVolatility ?? 0) > 0.8 && desk.chain?.isBeingLookedUp == false
        }
        let rows = try #require(desk.chain).rows.flatMap { [$0.callContract, $0.putContract] }.compactMap(\.self)
        #expect(rows.count > 40)
        desk.open(rows)
        func isLive(_ contract: Contract) -> Bool {
            desk.store.market.quote(contract).value.map { !$0.feedKind.isFrozen && !$0.awaitsPrices } ?? false
        }
        try await desk.until("rows have lines") {
            rows.contains(where: isLive)
                && desk.store.market.strikeLines.map { $0.live > 0 && $0.live < $0.wanted } == true
        }
        await desk.store.market.linesAnswered()
        let lines = try #require(desk.store.market.strikeLines)
        #expect(lines.live > 0 && lines.live < lines.wanted, "not enough for all of them: \(lines)")

        await desk.rig.gateway.trade("AAPL", price: 226.4)
        try await desk.until("the header has the new price") { desk.chain?.spot == 226.4 }
        let atm = try #require(desk.store.optionAtTheMoney(of: BrokerRig.apple, expiry: expiry))
        try await desk.until("the new option at the money has a line") { desk.store.market.quote(atm).value?.greeks != nil }
        await desk.rig.gateway.changeVolatility(of: "AAPL", to: 0.6, expiry: expiry)
        try await desk.until("and the new volatility") { abs((desk.chain?.impliedVolatility ?? 0) - 0.6) < 0.01 }
        await desk.end()
    }

    @Test("Without any volatility there are dashes and no band; when tick 24 comes the figures do, too")
    func unknownVolatility() async throws {
        // Neither tick 24 nor the model nor a history of it; the options have prices all the same.
        let (scenario, expiry) = try Self.scenario { scenario, expiry in
            let apple = try #require(scenario.instrument("AAPL"))
            scenario.instruments[apple.id]?.hasImpliedVolatility = false
            scenario.instruments[apple.id]?.impliedVolatility = 0
            let place = try #require(scenario.chains.firstIndex { $0.underlying == apple.id })
            scenario.chains[place].volatility[expiry] = 0.3
        }
        let desk = try await Desk(scenario, expiry: expiry)
        desk.open()
        try await desk.until("the chain is there") { desk.chain.map { !$0.rows.isEmpty && !$0.isBeingLookedUp } ?? false }
        var page = desk.page
        #expect(page.header.impliedVolatilityValue == nil && page.header.expectedMoveValue == nil)
        #expect(page.expiryStrip(width: 4_000).chips.allSatisfy { $0.moveText == KeelFormat.emDash })
        #expect(page.chain?.rows.contains { $0.isInsideExpectedMove } == false)
        let row = try #require(page.chain.map { $0.rows[$0.atmIndex] })
        desk.open([try #require(row.callContract)])
        try await desk.until("the option at the money has a price") {
            let quote = desk.chain?.quote(strike: row.strike, right: .call)
            return quote?.bid != nil && quote?.ask != nil
        }
        page = desk.page
        page.clickCell(strike: row.strike, right: .call, side: .buy)
        let payoff = try #require(page.builder.payoff(in: ChartBox(width: 400, height: 200)))
        #expect(payoff.moveFromX == payoff.moveToX, "no band")

        await desk.rig.gateway.changeVolatility(of: "AAPL", to: 0.45)
        try await desk.until("the figures are there") { desk.page.header.expectedMoveValue != nil }
        page = desk.page
        #expect(page.expiryStrip(width: 4_000).chips.allSatisfy { $0.moveText != KeelFormat.emDash })
        #expect(page.chain?.rows.contains { $0.isInsideExpectedMove } == true)
        await desk.end()
    }

    @Test("At 10 PM tick 58 does not come: HV is that of IB's daily history, as in the facts, in the header and in the preview")
    func historicalAtNight() async throws {
        let (base, expiry) = try Self.scenario()
        var scenario = base
        scenario.moment = TradeDate(easternCalendarDateOf: base.moment).easternDate(minuteOfDay: 22 * 60)
        let desk = try await Desk(scenario, expiry: expiry)
        desk.open()
        try await desk.until("the header has it") { desk.page.header.historicalVolatilityValue != nil }
        #expect(desk.store.market.quote(BrokerRig.apple).value?.historicalVolatility == nil, "no tick 58 at night")
        let fact = try #require(desk.store.newestVolatility(of: BrokerRig.apple, kind: .realized))
        #expect(desk.page.header.historicalVolatilityValue == "\(KeelFormat.decimal(fact * 100, decimals: 1))%")

        desk.close()
        desk.store.setSelection(.symbol("AAPL"))
        desk.store.openPeek()
        await desk.store.settlePeek()
        #expect(desk.store.market.needs(for: .peek).contains(.volatility(BrokerRig.apple, kind: .realized, lastDays: 252)))
        #expect(try #require(desk.store.newestVolatility(of: BrokerRig.apple, kind: .realized)) == fact)
        await desk.end()
    }

    @Test("The preview of a contract far from the money has the figures of its own line; the chain has none for it")
    func previewFarFromTheMoney() async throws {
        let (scenario, expiry) = try Self.scenario()
        let desk = try await Desk(scenario, expiry: expiry)
        desk.open()
        try await desk.until("the chain is there") { desk.chain.map { !$0.rows.isEmpty && !$0.isBeingLookedUp } ?? false }
        let far = try #require(desk.chain?.rows.first { $0.call.bid == nil && $0.call.last == nil }?.callContract)
        desk.close()
        desk.store.previewOptionContract(far)
        desk.store.openPeek()
        try await desk.until("the preview has bid, ask and volatility") {
            // The panel does this with every picture of itself.
            desk.store.updatePeekMarketNeeds()
            let facts = desk.store.peekPanelViewModel().overviewFacts.filter { ["f-ba", "f-iv"].contains($0.id) }
            return facts.count == 2 && facts.allSatisfy {
                if case .text(let value, _, _, _, _) = $0.kind { !value.contains(KeelFormat.emDash) } else { false }
            }
        }
        #expect(desk.store.market.needs(for: .peek).contains(.quote(far)))
        await desk.end()
    }

    @Test("A delayed price is marked in the preview and has no time of now, as in the table beside it (PRF-chain-1)")
    func delayedInThePreview() async throws {
        let (base, expiry) = try Self.scenario()
        var scenario = base
        for id in scenario.instruments.keys { scenario.instruments[id]?.access = .delayed }
        let desk = try await Desk(scenario, expiry: expiry)
        let held = try #require(desk.store.livePositions.first { $0.contract.kind != .option })
        await desk.store.navigate(to: .portfolio)
        desk.store.setSelection(.position(id: held.id))
        desk.store.openPeek()
        try await desk.until("the delayed price is there") {
            desk.store.updatePeekMarketNeeds()
            return desk.store.market.quote(held.contract).value.map { $0.feedKind.isDelayed && $0.last != nil } ?? false
        }
        let column = try #require(desk.store.peekPanelViewModel().head.quoteColumn)
        #expect(column.sessionLabel == "Delayed" && column.isFrozen && column.timeText.isEmpty, "\(column)")
        await desk.end()
    }

    @Test("Add Alert\u{2026} on an option of the chain that has no price yet opens the window (PRF-fates-9)")
    func alertWithoutPrice() async throws {
        let (scenario, expiry) = try Self.scenario()
        let desk = try await Desk(scenario, expiry: expiry)
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 230, right: .call)
        await desk.store.perform(.addAlert(option))
        let argument = try #require(desk.store.overlays.sheet?.argument)
        #expect(AlertWindowRequest(argument: argument) == .option(contractId: option.id))
        #expect(AlertWindowViewModel(request: .option(contractId: option.id), store: desk.store)?.subject.contract?.id == option.id)
        await desk.end()
    }

    @Test("The warning under the preview of an option near its strike speaks Chinese, too")
    func warningInChinese() async throws {
        let (base, _) = try Self.scenario()
        var scenario = base
        let apple = try #require(scenario.instrument("AAPL"))
        let today = TradeDate(easternCalendarDateOf: scenario.moment).yyyymmdd
        let chain = try #require(scenario.chains.first { $0.underlying == apple.id })
        let expiry = try #require(chain.expirations.first { $0 >= today })
        let strike = try #require(chain.strikes[expiry]?.min { abs($0 - apple.quote.last) < abs($1 - apple.quote.last) })
        scenario.positions.append(WirePosition(
            conId: try #require(scenario.option("AAPL", expiry, strike, isCall: true)).id, quantity: 2, averageCost: 300
        ))
        let desk = try await Desk(scenario, expiry: expiry)
        try await desk.store.setLanguage(.simplifiedChinese)
        try await desk.until("the position is there") { desk.store.effectivePositions.contains { $0.contract.option?.expiry == expiry } }
        let held = try #require(desk.store.effectivePositions.first { $0.contract.option?.expiry == expiry })
        desk.store.setSelection(.position(id: held.id))
        desk.store.openPeek()
        try await desk.until("the warning is there") {
            desk.store.updatePeekMarketNeeds()
            return desk.store.peekPanelViewModel().footer.iconName == "warning"
        }
        let text = desk.store.peekPanelViewModel().footer.text
        #expect(!text.contains("strike") && text.contains(held.contract.option?.strikeLabel ?? "?"), "\(text)")
        await desk.end()
    }

    // MARK: - Adjusted contracts

    private static let adjustedId = 990_000_001
    private static let otherAdjustedId = 990_000_002

    private static func withAdjusted(onlyAdjusted: Bool = false) throws -> (WireScenario, String) {
        try scenario { scenario, expiry in
            let apple = try #require(scenario.instrument("AAPL"))
            let place = try #require(scenario.chains.firstIndex { $0.underlying == apple.id })
            let strikes = try #require(scenario.chains[place].strikes[expiry])
            let near = try #require(strikes.min { abs($0 - apple.quote.last) < abs($1 - apple.quote.last) })
            scenario.listAdjusted(
                adjustedId, of: "AAPL", tradingClass: "AAPL1", expiry: expiry, strike: near, isCall: true, multiplier: 150, price: 14
            )
            scenario.listAdjusted(
                otherAdjustedId, of: "AAPL", tradingClass: "AAPL1", expiry: expiry, strike: near + 5, isCall: true, multiplier: 150, price: 12
            )
            if onlyAdjusted { scenario.chains[place].strikes[expiry] = [] }
            scenario.positions.append(WirePosition(conId: adjustedId, quantity: 2, averageCost: 1_800))
        }
    }

    @Test("A held adjusted option has a row of its own beside the standard one, and its quote finds it; the others are left out")
    func adjustedHeld() async throws {
        let (scenario, expiry) = try Self.withAdjusted()
        let desk = try await Desk(scenario, expiry: expiry)
        try await desk.until("the position is there") {
            desk.store.effectivePositions.contains { $0.contract.option?.tradingClass == "AAPL1" }
        }
        let held = try #require(desk.store.effectivePositions.first { $0.contract.option?.tradingClass == "AAPL1" }).contract
        desk.open([held])
        try await desk.until("the chain is there") {
            desk.isStockPriced && desk.chain.map { !$0.rows.isEmpty && !$0.isBeingLookedUp } == true
        }
        var page = desk.page
        let chain = try #require(page.chain)
        let rows = chain.rows.filter(\.isAdjustedNonStandard)
        #expect(rows.count == 1, "only the held one")
        let row = try #require(rows.first)
        let strike = try #require(held.option).strike
        #expect(row.strike == strike && row.standsBeside && row.callContract?.id == held.id && row.call.heldQuantity == 2)
        let standard = try #require(chain.rows.first { $0.strike == strike && !$0.standsBeside })
        #expect(standard.call.heldQuantity == 0 && !standard.isAdjustedNonStandard)
        #expect(chain.rows[chain.atmIndex].place == standard.place)

        let shown = page.rows(width: 1_200)
        let index = try #require(shown.index(ofStrike: row.place))
        guard case .strike(let line) = shown[index] else { Issue.record("no row"); return }
        #expect(line.tags.map(\.id) == [.heldCall, .adjusted])
        #expect(page.contract(strike: row.place, right: .call)?.id == held.id)
        #expect(page.contract(strike: strike, right: .call)?.id != held.id)

        // The stock rises: the line of the adjusted contract tells a new price, which goes into its own row.
        try await desk.until("its line has a price") { desk.chain?.quote(of: held)?.ask != nil }
        let before = try #require(desk.chain?.quote(of: held)?.ask)
        await desk.rig.gateway.trade("AAPL", price: 226.4)
        try await desk.until("its row moved") { (desk.chain?.quote(of: held)?.ask ?? 0) > before + 0.5 }
        try await desk.until("the row says what the line says") {
            desk.chain?.quote(of: held)?.ask == desk.store.market.quote(held).value?.ask
        }

        // It is no leg: neither a click nor the menu adds it, and the menu says why.
        page = desk.page
        #expect(!page.clickCell(strike: row.place, right: .call, side: .buy) && page.builder.legs.isEmpty)
        let menu = page.menu(strike: row.place, right: .call)
        #expect(menu.first { $0.id == "addLong" }?.disabledReason == Localizer.english.string("options.adjusted.notInStrategy"))
        #expect(menu.first { $0.id == "buy" }?.command == .perform(.openTicket(held, side: .buy)))
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let words = Localizer(language: language)
            let section = TicketOptionQuoteSection(of: nil, contract: held, phrases: TradingPhrases(localizer: words, now: page.environment.now), localizer: words)
            #expect(section.note.contains("150") && !section.note.contains("100"), "\(section.note)")
        }
        // There is no adjusted put: nothing to click, to add or to read there.
        #expect(page.contract(strike: row.place, right: .put) == nil && page.menu(strike: row.place, right: .put).isEmpty)
        #expect(line.puts.allSatisfy { $0.text == KeelFormat.emDash && $0.help?.contains("No quote for") != true })

        // `Add to Strategy` of a preview adds no adjusted contract, and not the standard one of its strike either.
        for strike in [strike, strike + 5] {
            page.open(at: PeekOptionChainCursorFocus(
                underlyingSymbol: "AAPL", expiryCode: expiry, strike: strike, right: .call, focusAskSide: true, addsLeg: true,
                tradingClass: "AAPL1"
            ))
            #expect(page.builder.legs.isEmpty)
        }
        #expect(page.cursor?.strike == strike + 5, "that one has no row: the cursor stands at its strike")
        desk.close()
        desk.store.previewOptionContract(held)
        desk.store.openPeek()
        try await desk.until("the preview is there") { desk.store.peekPanelViewModel().kind == .optionContract }
        let button = desk.store.peekPanelViewModel().commandBar.buttons.first { $0.id == "cmd-addstrategy" }
        #expect(desk.store.peekPanelViewModel().stage.statusText == Localizer.english.string("peek.chart.payoffAdjusted"))
        #expect(button?.isEnabled == false && button?.tooltip == Localizer.english.string("options.adjusted.notInStrategy"))
        await desk.end()
    }

    @Test("An expiry with nothing but adjusted contracts of 150 shares: the second quote changes the row")
    func adjustedOnly() async throws {
        let (scenario, expiry) = try Self.withAdjusted(onlyAdjusted: true)
        let desk = try await Desk(scenario, expiry: expiry)
        try await desk.until("the position is there") {
            desk.store.effectivePositions.contains { $0.contract.option?.tradingClass == "AAPL1" }
        }
        let held = try #require(desk.store.effectivePositions.first { $0.contract.option?.tradingClass == "AAPL1" }).contract
        desk.open([held])
        func chain() -> OptionChain? { desk.store.market.chain("AAPL", expiry: expiry).value?.chain }
        try await desk.until("the chain is there") { chain().map { !$0.rows.isEmpty && !$0.isBeingLookedUp } ?? false }
        #expect(chain()?.rows.count == 2)
        #expect(chain()?.rows.allSatisfy { $0.isAdjustedNonStandard && !$0.standsBeside } == true)
        let before = try #require(chain()?.quote(of: held)?.ask)
        await desk.rig.gateway.trade("AAPL", price: 226.4)
        try await desk.until("its row moved") { (chain()?.quote(of: held)?.ask ?? 0) > before + 0.5 }
        await desk.end()
    }
}
