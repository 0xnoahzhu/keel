import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// What the preview shows, on every page and tab, for a selection of every kind, and what it says there (`PLAN.md` A40).
@Suite("The preview and the page in front")
@MainActor
struct PeekFrontPageTests {
    private func makeStore(_ settings: KeelSettings? = nil) async throws -> (store: KeelStore, root: URL) {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(initialSettings: settings)
        try await store.start()
        try await store.recordKnownDays(before: 4)
        return (store, root)
    }

    /// The kinds of panel that may stand beside each tab of Portfolio.
    private static func kinds(of tab: PortfolioTabId) -> Set<PeekKind> {
        switch tab {
        case .positions: [.stockPosition, .optionPosition]
        case .orders: [.workingOrder, .fill, .cancelledOrder]
        case .filled: [.fill, .tradingDay]
        case .cancelled: [.cancelledOrder]
        }
    }

    @Test("N34, N35, N36, N39: a selection of another page or tab never decides what the preview shows")
    func everyPlaceAndEverySelection() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        /// Where each kind of thing is selected.
        let made: [(page: WorkspacePageId, tab: PortfolioTabId?, selection: WorkspaceSelection)] = [
            (.portfolio, .positions, .position(id: "AAPL")), (.portfolio, .orders, .order(id: "o2")),
            (.portfolio, .filled, .fill(id: "f6")), (.portfolio, .filled, .tradeDay(id: "d-1")),
            (.portfolio, .cancelled, .cancelledOrder(id: "c1")), (.notifications, nil, .notification(id: "n1")),
            (.trade, nil, .symbol("AMZN")), (.trade, nil, .index("SPX")), (.charts, nil, .symbol("NVDA"))
        ]
        for isOpen in [true, false] {
            for thing in made {
                for page in WorkspacePageId.allCases {
                    for tab in page == .portfolio ? PortfolioTabId.allCases.map(Optional.some) : [nil] {
                        guard page != thing.page || tab != thing.tab else { continue }
                        store.closePeek()
                        await store.navigate(to: thing.page)
                        if let made = thing.tab { store.selectPortfolioTab(made) }
                        store.setPortfolioFillRange(.sevenDays)
                        store.setSelection(thing.selection)
                        if isOpen { store.openPeek() }
                        await store.navigate(to: page)
                        if let tab { store.selectPortfolioTab(tab) }
                        if !isOpen { store.openPeek() }
                        let place = "\(thing.selection) on \(page) \(tab.map { "\($0)" } ?? ""), open before: \(isOpen)"

                        let kind = store.peekPanelViewModel().kind
                        switch page {
                        case .portfolio:
                            guard let tab else { continue }
                            #expect(Self.kinds(of: tab).contains(kind), "\(place): \(kind)")
                            #expect(store.selection.map(store.currentPortfolioRowsForPeek().contains) == true, "\(place)")
                        case .notifications:
                            #expect(kind == .notification, "\(place): \(kind)")
                            #expect(store.previewSelection == store.shownNotificationEntry.map { .notification(id: $0.id) }, "\(place)")
                        case .trade:
                            #expect(store.previewSelection.flatMap(store.symbolOfSelection) == store.navigation.activeSymbol, "\(place)")
                        case .charts:
                            let shown = store.chartsGridState.selectedTileSymbol ?? store.navigation.activeSymbol
                            #expect(store.previewSelection.flatMap(store.symbolOfSelection) == shown, "\(place)")
                        }
                    }
                }
            }
        }
        await store.shutdown()
    }

    @Test("N37: the preview of a day, its replay at the close and the calendar take the same closes")
    func oneFigureOfADay() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.openPeek()
        for offset in [-1, -2] {
            await store.navigate(to: .portfolio)
            store.selectPortfolioTab(.filled)
            store.setPortfolioFillRange(.sevenDays)
            store.setSelection(.tradeDay(id: "d\(offset)"))
            let shown = await store.settledPeekPanel().head.answerValue
            #expect(store.enterReplay(dayOffset: offset, relativeMinuteET: 960))
            await store.market.settled()
            let replayed = store.replayEngine.replayedAccount().dayPnL
            #expect(KeelFormat.signed(replayed, decimals: 2) == shown, "\(offset)")
            // The calendar counts the whole day: also what was traded after the close, against that close.
            let date = store.replayEngine.moment.tradeDate
            let calendar = try #require(store.replayEngine.source?.replayDayPnL(on: date))
            var afterClose = 0.0
            for fill in store.liveExecutions where fill.timestamp > date.easternDate(minuteOfDay: 960)
                && SessionSchedule.usEquities.tradeDate(at: fill.timestamp) == date {
                let bars = try await store.broker.bars(
                    contract: fill.contract, interval: .day1, query: .tradeDay(date), extendedHours: false, keepUpToDate: false
                )
                let close = try #require(bars.last { TradeDate(easternCalendarDateOf: $0.timestamp) == date }?.close)
                afterClose += Double(fill.side == .sell ? -fill.quantity : fill.quantity) * (close - fill.price)
            }
            #expect(KeelFormat.signed(calendar - afterClose, decimals: 2) == shown, "the calendar, \(offset)")
            store.returnToLive()
            await store.market.settled()
        }
        await store.shutdown()
    }

    @Test("N38: nothing in the preview stays English in Chinese")
    func nothingStaysEnglish() async throws {
        let (store, root) = try await makeStore(KeelSettings(language: .simplifiedChinese))
        defer { try? FileManager.default.removeItem(at: root) }
        store.openPeek()
        var found: [String: String] = [:]
        func look(_ name: String) async {
            // The headlines are in the language of their provider, the reason of a rejection in the words of IBKR.
            for tab in PeekTabId.allCases where tab != .news {
                store.selectPeekTab(tab)
                let panel = await store.settledPeekPanel()
                for text in Self.texts(of: panel) where Self.isEnglish(text.replacing(/[Tt]he stop price is above the last price/, with: "")) { found[text] = found[text] ?? "\(name) \(tab)" }
            }
        }
        for note in store.notificationEntries {
            await store.navigate(to: .notifications)
            store.setSelection(.notification(id: note.id))
            await look("notification \(note.id)")
        }
        await store.navigate(to: .portfolio)
        store.setPortfolioFillRange(.sevenDays)
        for tab in PortfolioTabId.allCases {
            store.selectPortfolioTab(tab)
            for row in store.currentPortfolioRowsForPeek() {
                store.setSelection(row)
                await look("\(row)")
            }
        }
        store.selectPortfolioTab(.filled)
        for day in ["d0", "d-1", "d-2"] { store.setSelection(.tradeDay(id: day)); await look(day) }
        for symbol in ["AMZN", "SPY"] { store.setSelection(.symbol(symbol)); await look(symbol) }
        for symbol in ["SPX", "VIX"] { store.setSelection(.index(symbol)); await look(symbol) }
        #expect(found.isEmpty, "\(found.map { "\($0.value): \($0.key)" }.sorted().joined(separator: "\n"))")
        await store.shutdown()
    }

    @Test("N32: while the connection is lost every price in the head is marked Frozen, with the time of the loss")
    func frozenHead() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.openPeek()
        let things: [(WorkspacePageId, WorkspaceSelection)] = [
            (.portfolio, .position(id: "AAPL")), (.trade, .symbol("AMZN")), (.trade, .index("SPX"))
        ]
        for (page, selection) in things {
            await store.navigate(to: page)
            store.setSelection(selection)
            #expect(await store.settledPeekPanel().head.quoteColumn?.isFrozen == false, "\(selection)")
        }
        await store.simulationControl?.setConnectionUp(false)
        await store.flushBrokerEvents()
        #expect(!store.connectionState.isConnected)
        let lost = try #require(store.currentLostConnectionClockLabel())
        for (page, selection) in things {
            await store.navigate(to: page)
            store.setSelection(selection)
            let column = try #require(store.peekPanelViewModel().head.quoteColumn)
            #expect(column.isFrozen && column.sessionLabel == "Frozen" && column.timeText.contains(lost), "\(selection): \(column)")
        }
        await store.navigate(to: .portfolio)
        store.setT17SelectionAndMulti(selection: .position(id: "AAPL"), multiIds: ["AAPL", "NVDA"])
        #expect(store.peekPanelViewModel().head.eyebrowMuted == "Frozen since \(lost)")
        await store.shutdown()
    }

    private static let silent: Set<String> = [
        "id", "glyphName", "iconName", "action", "openReturnAction", "target", "keyCap", "symbol", "referenceId", "layout", "path"
    ]

    /// All texts of the panel that somebody can read or hear.
    private static func texts(of value: Any) -> [String] {
        if let text = value as? String { return [text] }
        let mirror = Mirror(reflecting: value)
        return mirror.children.flatMap { child in silent.contains(child.label ?? "") ? [] : texts(of: child.value) }
    }

    private static func isEnglish(_ text: String) -> Bool {
        text.contains(/\b[a-z]{2,}\b/) || text.contains(/\b(Today|Noticed|Frozen|From|Open|The)\b/)
    }
}
