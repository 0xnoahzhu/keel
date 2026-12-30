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
        await store.market.settled()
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
            (.portfolio, .filled, .fill(id: "f2")), (.portfolio, .filled, .tradeDay(id: "d-0")),
            (.history, nil, .trade(try #require(store.tradeHistory.content.trades.dropFirst(3).first).id)),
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
                        store.setSelection(thing.selection)
                        if isOpen {
                            store.openPeek()
                        }
                        let openSymbolBeforeSwitch = isOpen ? store.peekPanelViewModel().target.primarySymbol : nil
                        await store.navigate(to: page)
                        if let tab { store.selectPortfolioTab(tab) }
                        if !isOpen { store.openPeek() }
                        let place = "\(thing.selection) on \(page) \(tab.map { "\($0)" } ?? ""), open before: \(isOpen)"

                        if isOpen {
                            // A225 / ROW-BUTTONS.md §5.8: an already-open preview stays open with the same symbol across page/tab switches,
                            // and no table row is selected on Portfolio or History.
                            #expect(store.overlays.isPeekOpen, "\(place)")
                            if let openSymbolBeforeSwitch {
                                #expect(store.peekPanelViewModel().target.primarySymbol == openSymbolBeforeSwitch, "\(place)")
                            }
                            if page == .portfolio || page == .history {
                                #expect(store.selection?.isRowSelection != true, "\(place): row selection must stay cleared")
                            }
                        } else {
                            let kind = store.peekPanelViewModel().kind
                            switch page {
                            case .portfolio:
                                guard let tab else { continue }
                                #expect(Self.kinds(of: tab).contains(kind), "\(place): \(kind)")
                                #expect(store.selection.map(store.currentPortfolioRowsForPeek().contains) == true, "\(place)")
                            case .history:
                                #expect(kind == .fill && store.previewSelection.map(store.tradeHistory.rowSelections(localizer: store.localizer).contains) == true, "\(place): \(kind)")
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
        }
        await store.shutdown()
    }

    @Test("N37: the preview of today has the day P&L of the account, and the curve ends in it")
    func oneFigureOfToday() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.selectPortfolioTab(.filled)
        store.setDisplayMode(.gallery, for: .portfolio)
        _ = await store.portfolioViewModel()
        store.setSelection(.tradeDay(id: "d-0"))
        store.openPeek()
        let panel = await store.settledPeekPanel()
        let account = try #require(store.liveAccount)
        #expect(panel.kind == .tradingDay)
        #expect(panel.head.answerValue == KeelFormat.signed(account.dayPnL, decimals: 2))
        await store.shutdown()
    }

    @Test("On an earlier day the lists of the account have no preview; the history keeps its own")
    func nothingToPreviewOnAnEarlierDay() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.setSelection(.position(id: "AAPL"))
        store.openPeek()
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 800))
        #expect(!store.overlays.isPeekOpen)
        for tab in PortfolioTabId.allCases {
            store.selectPortfolioTab(tab)
            #expect(!store.toolbarStatus.isQuickLookPossible, "\(tab)")
            store.toggleQuickLook()
            #expect(!store.overlays.isPeekOpen, "\(tab)")
        }
        await store.navigate(to: .history)
        #expect(store.toolbarStatus.isQuickLookPossible)
        store.toggleQuickLook()
        #expect(store.overlays.isPeekOpen && store.peekPanelViewModel().kind == .fill)
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.positions)
        #expect(!store.overlays.isPeekOpen)
        _ = store.returnToLive()
        store.toggleQuickLook()
        #expect(store.peekPanelViewModel().kind == .stockPosition)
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
        for tab in PortfolioTabId.allCases.map(Optional.some) + [nil] {
            // The page History comes last.
            if let tab { store.selectPortfolioTab(tab) } else { await store.navigate(to: .history) }
            // One trade of each kind stands for the ninety others.
            let ends = store.tradeHistory.content.trades.filter { $0.contract.option != nil || $0.optionEnd != nil }.prefix(3).map { WorkspaceSelection.trade($0.id) }
            let rows = tab == nil ? store.tradeHistory.rowSelections(localizer: store.localizer) : store.currentPortfolioRowsForPeek()
            for row in tab == nil ? Array(rows.prefix(2)) + ends : rows {
                store.setSelection(row)
                await look("\(row)")
            }
        }
        store.selectPortfolioTab(.filled)
        store.setSelection(.tradeDay(id: "d-0")); await look("today")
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
        let lost = try #require(store.currentLostConnectionTimeText())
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

    /// `domainBar` is what the bar of the hours is made of: the view writes it in the user's language when it draws it.
    private static let silent: Set<String> = [
        "domainBar", "id", "glyphName", "iconName", "action", "openReturnAction", "target", "keyCap", "symbol", "referenceId", "layout", "path"
    ]

    /// All texts of the panel that somebody can read or hear.
    private static func texts(of value: Any) -> [String] {
        if let text = value as? String { return [text] }
        let mirror = Mirror(reflecting: value)
        return mirror.children.flatMap { child in silent.contains(child.label ?? "") ? [] : texts(of: child.value) }
    }

    private static func isEnglish(_ text: String) -> Bool {
        text.contains(/\b[a-z]{2,}\b/) || text.contains(/\b(Today|Noticed|Frozen|From|Open|The)\b/)
            || text.contains(/\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d/)
    }
}
