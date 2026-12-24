import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelStorage

/// The preview panel in front of a market the sample knows nothing about.
@Suite("KeelCore A20 - The Preview Panel From the Broker")
@MainActor
struct PeekOtherMarketTests {

    private struct Desk {
        let store: KeelStore
        let broker: OtherMarketBroker
        let clock: TestClock
        let root: URL

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func open() async throws -> Desk {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-peek-other")
        let disk = try DiskStore(rootDirectory: root)
        // The record of fills belongs to one account: that market's.
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: disk, effects: .silent(),
            firstStart: .empty, refreshInterval: .zero
        )
        // This clock stands still between two steps: the pause of a new symbol would never end.
        store.market.configuration.symbolPauseSeconds = 0
        try await store.start()
        store.openPeek()
        return Desk(store: store, broker: broker, clock: clock, root: root)
    }

    /// Lets the questions reach the broker without waiting for answers that never come.
    private func ask(_ store: KeelStore) async -> PeekPanelViewModel {
        for _ in 0..<3 {
            store.updatePeekMarketNeeds()
            for _ in 0..<40 { await Task.yield() }
        }
        return store.peekPanelViewModel()
    }

    private func positionId(_ desk: Desk, _ symbol: String) throws -> String {
        try #require(desk.store.livePositions.first { $0.contract.symbol == symbol }?.id)
    }

    private func value(_ panel: PeekPanelViewModel, _ id: String) -> String? {
        let rows = panel.overviewFacts + panel.detailGroups.flatMap(\.rows)
        guard case .text(let text, _, _, _, _) = rows.first(where: { $0.id == id })?.kind else { return nil }
        return text
    }

    /// Nothing of the sample: no symbol of it, not its account and not its day.
    private func expectNothingInvented(_ panel: PeekPanelViewModel, _ label: String) {
        let everything = String(describing: panel)
        for word in ["NVDA", "AAPL", "TSLA", "AMZN", "Dec 3", "Dec 4", "DU0000000", "184.35", "217.61"] {
            #expect(!everything.contains(word), "\(word) on \(label)")
        }
    }

    /// A missing number stands alone: no sentence, note or tooltip is written around it.
    private func expectNoHalfEmptyText(_ panel: PeekPanelViewModel, _ label: String) {
        let dash = KeelFormat.emDash
        var texts = [panel.head.sentence, panel.footer.text, panel.titleBar.openTooltip]
        texts += panel.commandBar.buttons.map(\.tooltip)
        for row in panel.overviewFacts + panel.detailGroups.flatMap(\.rows) {
            texts.append(row.tooltip ?? "")
            switch row.kind {
            case .text(_, _, _, let note, _): texts.append(note ?? "")
            case .sentence(let words, _): texts.append(words)
            default: break
            }
        }
        for text in texts { #expect(!text.contains(dash), "\"\(text)\" on \(label)") }
        #expect(!String(describing: panel).contains("nan"), "\(label)")
    }

    // MARK: - Its Numbers

    @Test("A stock position shows that market's name, price, chart, book, trades and headlines, and its next numbers after a step")
    func stockPosition() async throws {
        let desk = try await open()
        desk.store.setSelection(.position(id: try positionId(desk, "ZZTA")))
        var panel = await desk.store.settledPeekPanel()
        #expect(panel.kind == .stockPosition)
        #expect(panel.head.eyebrowMuted == "Zeta Turbine Corp")
        #expect(panel.head.answerValue == "+176.00") // 400 * (7.34 - 6.90)
        #expect(panel.head.quoteColumn?.lastText == "7.34")
        #expect(panel.head.quoteColumn?.bidAskOrReplayText == "7.33 \u{00D7} 7.35")
        #expect(panel.head.quoteColumn?.changeText.contains("+0.24") == true)
        #expect(panel.stage.statusText == nil)
        #expect(!panel.stage.linePath.isEmpty)
        #expect(!panel.isWaitingForMarket)
        expectNothingInvented(panel, "Overview")

        await desk.broker.stepTick()
        panel = await desk.store.settledPeekPanel()
        #expect(panel.head.quoteColumn?.lastText == "7.40")
        #expect(panel.head.answerValue == "+200.00")

        desk.store.selectPeekTab(.book)
        panel = await desk.store.settledPeekPanel()
        #expect(panel.bookTab?.bids.first?.priceText == "7.39")
        #expect(panel.bookTab?.prints.first?.priceText == "7.40")
        await desk.broker.stepTick()
        panel = await desk.store.settledPeekPanel()
        #expect(panel.bookTab?.bids.first?.priceText == "7.45")
        #expect(panel.bookTab?.prints.first?.priceText == "7.46")
        #expect(panel.bookTab?.prints.count == 2)
        expectNothingInvented(panel, "Book")

        desk.store.selectPeekTab(.news)
        panel = await desk.store.settledPeekPanel()
        #expect(panel.newsItems.map(\.headline) == ["Zeta Turbine expands industrial rotor backlog for Q3"])
        expectNothingInvented(panel, "News")

        desk.store.selectPeekTab(.details)
        panel = await desk.store.settledPeekPanel()
        #expect(String(describing: panel.detailGroups).contains("44.0%")) // That market's implied volatility.
        expectNothingInvented(panel, "Details")
        await desk.close()
    }

    @Test("Symbol, index, order, fill and option contract take their numbers from that market too")
    func otherKinds() async throws {
        let desk = try await open()
        let store = desk.store
        store.setSelection(.symbol("KLYR"))
        var panel = await store.settledPeekPanel()
        #expect(panel.kind == .symbol)
        #expect(panel.head.eyebrowMuted == "Klyra Optical Holdings")
        #expect(panel.head.answerValue == "2,890.25")
        expectNothingInvented(panel, "symbol")

        store.setSelection(.index("SPX"))
        panel = await store.settledPeekPanel()
        #expect(panel.kind == .index)
        #expect(panel.head.answerValue == "6,820.40")
        #expect(String(describing: panel.overviewFacts).contains("13.85")) // The VIX beside it.
        expectNothingInvented(panel, "index")

        store.setSelection(.order(id: "ORD-OTH-501"))
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: "ORD-OTH-501"))
        panel = await store.settledPeekPanel()
        #expect(panel.kind == .workingOrder)
        #expect(panel.head.answerValue == "Buy 200 @ 7.85")
        #expect(value(panel, "f-dist") == "0.28") // Ask 8.13 above the limit.
        expectNothingInvented(panel, "order")

        let fill = try #require(store.liveExecutions.first)
        store.selectPortfolioTab(.filled)
        store.setSelection(.fill(id: fill.id))
        panel = await store.settledPeekPanel()
        #expect(panel.kind == .fill)
        #expect(panel.head.answerValue == "Bought 100 @ 7.20")
        #expect(panel.stage.isPastTradeDate == false)
        expectNothingInvented(panel, "fill")

        store.previewOptionContract(
            try Contract.option(underlying: "ZZTA", expiry: "20270618", strike: 7.5, right: .call)
        )
        panel = await store.settledPeekPanel()
        #expect(panel.kind == .optionContract)
        #expect(panel.stage.statusText == nil)
        #expect(panel.stage.customPaths.contains { $0.style == .payoffGain })
        let leg = try #require(store.market.chain("ZZTA", expiry: "20270618").value?.chain.rows.first { $0.strike == 7.5 }?.call)
        #expect(panel.head.answerValue.contains(KeelFormat.decimal(leg.ask, decimals: 2)))
        expectNothingInvented(panel, "option contract")
        await desk.close()
    }

    // MARK: - What Has Not Arrived, and What Is Refused

    @Test("A116-6: in the tab Book prints that nobody read are one line with their two times, between those before and after")
    func missingPrints() async throws {
        let desk = try await open()
        desk.store.setSelection(.position(id: try positionId(desk, "ZZTA")))
        desk.store.selectPeekTab(.book)
        _ = await desk.store.settledPeekPanel()
        let start = desk.clock.now
        for (seconds, price, since) in [(1.0, 7.31, nil), (367, 7.35, start.addingTimeInterval(1)), (368, 7.36, nil)] as [(Double, Double, Date?)] {
            var print = TradePrint(timestamp: start.addingTimeInterval(seconds), price: price, size: 100, venue: "NASDAQ")
            print.missingSince = since
            await desk.broker.emit(.tradePrint(contractId: OtherMarketBroker.contract(for: "ZZTA").id, print: print))
        }
        let prints = try #require(await desk.store.settledPeekPanel().bookTab?.prints)
        #expect(prints.prefix(4).map(\.priceText) == ["7.36", "7.35", "", "7.31"], "\(prints)")
        #expect(prints.compactMap(\.gapText) == [desk.store.localizer.tapeGap(from: start.addingTimeInterval(1), to: start.addingTimeInterval(367))])
        await desk.close()
    }

    @Test("A116-2: a held stock without a trade today: the table of the positions shows the close, and its tip says that it is one")
    func closeInThePositions() async throws {
        let desk = try await open()
        let id = OtherMarketBroker.contract(for: "ZZTA").id
        func cell() async throws -> PortfolioPositionCellViewModel {
            for _ in 0..<40 { await desk.store.flushBrokerEvents() }
            let rows = await desk.store.portfolioViewModel().positionsTab.rows
            let row = try #require(rows.first { $0.symbolTitle == "ZZTA" })
            return try #require(row.cells.first { $0.columnKey == PortfolioColumnId.last.rawValue })
        }
        await desk.broker.emit(.quoteUpdated(contractId: id, quote: Quote(symbol: "ZZTA", last: nil, previousClose: 7.10)))
        let close = try await cell()
        #expect(close.text == "7.10" && close.tooltip == desk.store.localizer.format("quote.close.help", "ZZTA", "7.10"), "\(close)")
        await desk.broker.emit(.quoteUpdated(contractId: id, quote: Quote(symbol: "ZZTA", last: 7.40, previousClose: 7.10, lastTradeTimestamp: desk.clock.now)))
        let traded = try await cell()
        #expect(traded.text == "7.40" && traded.tooltip == nil, "\(traded)")
        await desk.close()
    }

    @Test("With a silent broker every number is a dash, the frame says the history is on its way, and no sentence is half empty")
    func silent() async throws {
        let desk = try await open()
        await desk.broker.setMode(.silent)
        let store = desk.store
        store.setSelection(.symbol("KLYR"))
        var panel = await ask(store)
        #expect(panel.titleBar.title == "KLYR")
        #expect(panel.isWaitingForMarket)
        #expect(panel.head.answerValue == "\u{2014}")
        #expect(panel.head.sentence == "Not held \u{00B7} in no list of yours") // True without a price.
        #expect(panel.stage.statusText == store.phraseBook.waitingHistory)
        #expect(panel.stage.linePath.isEmpty && panel.stage.rail.isEmpty)
        #expect(!panel.stage.hasNowDot)
        for tab in PeekTabId.allCases {
            store.selectPeekTab(tab)
            panel = await ask(store)
            expectNoHalfEmptyText(panel, "\(tab)")
            expectNothingInvented(panel, "\(tab)")
        }
        store.setSelection(.symbol("KLYR"))
        store.selectPeekTab(.book)
        panel = await ask(store)
        #expect(panel.bookTab?.note == "Waiting for the book\u{2026}")
        #expect(panel.bookTab?.asks.isEmpty == true && panel.bookTab?.prints.isEmpty == true)
        store.selectPeekTab(.news)
        panel = await ask(store)
        #expect(panel.newsItems.isEmpty && panel.newsSourceCaption == "Waiting for headlines\u{2026}")

        // The other kinds: what IB told the store about the row itself stays, everything else is a dash.
        store.selectPeekTab(.overview)
        let fill = try #require(store.liveExecutions.first)
        await store.navigate(to: .portfolio)
        let rows: [WorkspaceSelection] = [
            .position(id: try positionId(desk, "QRNX")), .order(id: "ORD-OTH-501"), .fill(id: fill.id), .index("RUT")
        ]
        for row in rows {
            store.setSelection(row)
            for tab in [PeekTabId.overview, .details] {
                store.selectPeekTab(tab)
                panel = await ask(store)
                expectNoHalfEmptyText(panel, "\(row) \(tab)")
                expectNothingInvented(panel, "\(row) \(tab)")
            }
            #expect(panel.stage.statusText != nil, "\(row)")
        }
        store.previewOptionContract(try Contract.option(underlying: "ZZTA", expiry: "20270618", strike: 7.5, right: .put))
        panel = await ask(store)
        #expect(panel.stage.statusText == "Waiting for the option prices\u{2026}")
        expectNoHalfEmptyText(panel, "option contract")
        await desk.close()
    }

    @Test("A refusal of IB says so in one sentence, in the head and in the empty frame")
    func refused() async throws {
        let desk = try await open()
        let error = BrokerError.gatewayError(code: 200, message: "No security definition has been found for the request")
        await desk.broker.setMode(.refusing(error))
        desk.store.setSelection(.symbol("KLYR"))
        let panel = await desk.store.settledPeekPanel()
        #expect(panel.head.sentence == desk.store.refusalSentence(error))
        #expect(panel.stage.statusText == desk.store.refusalSentence(error))
        #expect(!panel.isWaitingForMarket)
        expectNoHalfEmptyText(panel, "refused")

        await desk.broker.setMode(.normal)
        await desk.broker.setRefusal(.gatewayError(code: 162, message: "No market data permissions"), for: .bars)
        desk.store.setSelection(.symbol("BRMX"))
        let noBars = await desk.store.settledPeekPanel()
        #expect(noBars.head.answerValue == "6.85")
        #expect(noBars.stage.statusText?.contains("No market data permissions") == true)
        await desk.close()
    }

    // MARK: - Only the Open Tab, Only While Open

    private func kinds(_ store: KeelStore) -> Set<String> {
        Set(store.market.needs(for: .peek).map { need in
            switch need {
            case .facts: "facts"
            case .quote: "quote"
            case .bars(let key, _): "bars \(key.interval.rawValue)"
            case .book: "book"
            case .trades: "trades"
            case .headlines(let symbol, _): symbol == nil ? "market news" : "news"
            case .chain: "chain"
            default: "other"
            }
        })
    }

    @Test("Each tab asks for what it shows and nothing else; a closed or locked panel holds no subscription")
    func needsOfTheOpenTab() async throws {
        let desk = try await open()
        let store = desk.store
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        store.setSelection(.position(id: try positionId(desk, "ZZTA")))
        _ = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "bars 5m"])
        store.selectPeekRange(.fiveDays)
        _ = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "bars 30m"])
        store.selectPeekTab(.book)
        _ = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "book", "trades"])
        #expect(await desk.broker.activeDepthContractIds() == [zzta.id])
        store.selectPeekTab(.news)
        _ = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "news"])
        // Only Details names the earnings.
        store.selectPeekTab(.details)
        _ = await store.settledPeekPanel()
        #expect(store.market.needs(for: .peek).contains(.earnings("ZZTA")))
        store.selectPeekTab(.news)
        _ = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "news"])

        // A symbol nobody writes about: only then the headlines of the whole market.
        store.setSelection(.symbol("BRMX"))
        let panel = await store.settledPeekPanel()
        #expect(kinds(store) == ["facts", "quote", "news", "market news"])
        #expect(panel.newsItems.count == 2)

        store.selectPeekTab(.book)
        _ = await store.settledPeekPanel()
        store.closePeek()
        store.updatePeekMarketNeeds()
        #expect(!store.market.activeSurfaces.contains(.peek))
        desk.clock.advance(by: .seconds(store.market.configuration.releaseGraceSeconds + 1))
        await store.market.settled()
        for _ in 0..<40 { await Task.yield() }
        #expect(await desk.broker.activeDepthContractIds().isEmpty)
        // The trades have a time of their own: IBKR takes the question for them once in 15 seconds (G08).
        desk.clock.advance(by: .seconds(store.market.configuration.tradesGraceSeconds))
        await store.market.settled()
        for _ in 0..<40 { await Task.yield() }
        #expect(await desk.broker.activeTimeAndSalesContractIds().isEmpty)

        store.openPeek()
        store.updatePeekMarketNeeds(isVisible: false)
        #expect(!store.market.activeSurfaces.contains(.peek))
        await desk.close()
    }

    @Test("A replay asks for the bars of its day only: no quote, book, trades or chain")
    func replayNeeds() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .trade)
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        store.openPeek()
        store.setSelection(.symbol("AMZN"))
        for tab in PeekTabId.allCases {
            store.selectPeekTab(tab)
            let panel = await store.settledPeekPanel()
            #expect(kinds(store).isDisjoint(with: ["quote", "book", "trades", "chain"]), "\(tab)")
            for case .bars(let key, _) in store.market.needs(for: .peek) {
                #expect(key.tradeDate == store.replayEngine.moment.tradeDate && !key.isLive)
            }
            #expect(panel.head.answerValue != "\u{2014}")
        }
        // Nothing of the hours after the moment is in the chart.
        store.selectPeekTab(.overview)
        let at = store.replayEngine.moment.timestamp
        let bars = try await store.broker.bars(
            contract: try #require(store.market.knownContract("AMZN")), interval: .minute5,
            query: .tradeDay(store.replayEngine.moment.tradeDate), extendedHours: true, keepUpToDate: false
        )
        let ended = try #require(bars.last { $0.timestamp.addingTimeInterval(300) <= at })
        let running = bars.first { $0.timestamp <= at && $0.timestamp.addingTimeInterval(300) > at }
        let panel = await store.settledPeekPanel()
        #expect(panel.head.answerValue == KeelFormat.decimal(running?.open ?? ended.close, decimals: 2))
        await store.shutdown()
    }

    // MARK: - The Same as the Lists

    @Test("The panel shows the names and prices of the list, live and at a past moment between two five-minute bars")
    func sameAsTheLists() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .trade)
        store.openPeek()
        for minute in [nil, 700, 703, 1_102] {
            if let minute { #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: minute)) }
            // The list says which rows can be seen: a replay asks for their past.
            store.setListRowsInSight(await store.watchlistViewModel().rows.map(\.symbol))
            await store.market.settled()
            let rows = await store.watchlistViewModel().rows
            #expect(rows.count > 3)
            for row in rows {
                store.setSelection(.symbol(row.symbol))
                let panel = await store.settledPeekPanel()
                let label: Comment = "\(row.symbol), minute \(minute ?? -1)"
                #expect(panel.head.answerValue == row.cells.first { $0.id == .last }?.text, label)
                #expect(panel.head.pillText == row.cells.first { $0.id == .changePercent }?.text, label)
                let title = store.companyName(forSymbol: row.symbol)
                #expect(row.companyName == title && title != row.symbol, label)
                #expect(String(describing: panel).contains(title), label)
            }
        }
        await store.shutdown()
    }

    // MARK: - Walking

    @Test("The next row's panel appears once its values are there; a slow one after a second with dashes")
    func walking() async throws {
        let desk = try await open()
        let store = desk.store
        let continuity = PeekPanelContinuity()
        func shown() -> PeekPanelViewModel {
            store.updatePeekMarketNeeds()
            return continuity.shown(for: store.peekPanelViewModel(), settings: store.peekState, now: desk.clock.now)
        }
        store.setSelection(.position(id: try positionId(desk, "ZZTA")))
        _ = await store.settledPeekPanel()
        #expect(shown().titleBar.title == "ZZTA")

        store.setSelection(.position(id: try positionId(desk, "QRNX")))
        #expect(shown().titleBar.title == "ZZTA")
        #expect(continuity.waitsUntil != nil)
        _ = await store.settledPeekPanel()
        #expect(shown().titleBar.title == "QRNX")
        #expect(shown().head.quoteColumn?.lastText == "3,042.50")
        #expect(continuity.waitsUntil == nil)

        // Nothing comes: after a second the new row takes over, and what is missing is a dash.
        await desk.broker.setMode(.silent)
        store.setSelection(.symbol("KLYR"))
        #expect(shown().titleBar.title == "QRNX")
        desk.clock.advance(by: .milliseconds(600))
        store.setSelection(.symbol("MVRK"))
        #expect(shown().titleBar.title == "QRNX")
        desk.clock.advance(by: .milliseconds(500))
        #expect(shown().titleBar.title == "MVRK")
        #expect(shown().head.answerValue == "\u{2014}")

        // Another tab is answered at once.
        store.setSelection(.symbol("VLTX"))
        #expect(shown().titleBar.title == "MVRK")
        store.selectPeekTab(.news)
        #expect(shown().titleBar.title == "VLTX")
        await desk.close()
    }

    @Test("A book and a price that were given back are not shown again as if they were new")
    func oldValuesAreNotNew() async throws {
        let desk = try await open()
        let store = desk.store
        store.setSelection(.symbol("ZZTA"))
        store.selectPeekTab(.book)
        var panel = await store.settledPeekPanel()
        #expect(panel.bookTab?.bids.first?.priceText == "7.33")
        store.setSelection(.symbol("BRMX"))
        _ = await store.settledPeekPanel()

        // Straight back: the hub still holds it.
        store.setSelection(.symbol("ZZTA"))
        store.updatePeekMarketNeeds()
        #expect(store.peekPanelViewModel().bookTab?.bids.first?.priceText == "7.33")
        store.setSelection(.symbol("BRMX"))
        _ = await store.settledPeekPanel()

        desk.clock.advance(by: .seconds(60))
        for _ in 0..<40 { await Task.yield() }
        await desk.broker.stepTick()
        await desk.broker.setSuppressInitialDepthSnapshot(true)
        store.setSelection(.symbol("ZZTA"))
        store.updatePeekMarketNeeds()
        panel = store.peekPanelViewModel()
        #expect(panel.bookTab?.bids.isEmpty == true)
        #expect(panel.bookTab?.note == "Waiting for the book\u{2026}")
        await desk.broker.emitDepthSnapshot(for: OtherMarketBroker.contract(for: "ZZTA"), rows: 10)
        panel = await store.settledPeekPanel()
        #expect(panel.bookTab?.bids.first?.priceText == "7.39")
        await desk.close()
    }

    // MARK: - The Trade Date

    @Test("The preview of today has the day P&L that IB gives; an earlier day has none")
    func tradingDay() async throws {
        let desk = try await open()
        let store = desk.store
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.filled)
        store.setSelection(.tradeDay(id: "d-0"))
        var panel = await store.settledPeekPanel()
        #expect(panel.target == .tradingDay(OtherMarketBroker.referenceTradeDate))
        #expect(panel.stage.statusText == nil && panel.stage.customPaths.count == 1)
        #expect(panel.head.answerValue == KeelFormat.signed(try #require(store.liveAccount).dayPnL, decimals: 2))
        expectNoHalfEmptyText(panel, "today")

        store.setSelection(.tradeDay(id: "d-2027-05-17"))
        panel = await store.settledPeekPanel()
        #expect(panel.target != .tradingDay(TradeDate(year: 2027, month: 5, day: 17)) || panel.head.answerValue == "\u{2014}")
        await desk.close()
    }
}
