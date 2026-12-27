import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Second-round A138 regression tests for store commands, uncapped account data,
/// OrderThreads working-order preservation, cache caps & hysteresis, serialized shared-file
/// cleanup, and first-frame lock-screen freshness.
@Suite("A138 Round 2 — Store, Caches, OrderThreads, AnotherMac, Lock")
@MainActor
struct CostRound2CoreA138Tests {
    private static let noDesignCommands: Set<CommandId> = [
        .hide, .hideOthers, .showAll, .quit, .closeWindow, .fullScreen, .minimize, .zoom,
        .cut, .paste, .selectAll, .appearance, .customize, .onTop
    ]

    private static let earlyReturnCommands: Set<CommandId> = [
        .about, .settings, .search, .addSymbol, .newList, .manageLists,
        .portfolio, .trade, .charts, .history, .notifications,
        .asList, .asGallery, .sidebar, .strip, .themeAuto, .themeLight, .themeDark, .switchTheme,
        .vap, .ma, .details, .timeline, .alert, .prevDay, .nextDay, .today,
        .shortcuts, .hold
    ]

    private struct ObservedStoreState: Equatable {
        let stateVersion: UInt64
        let page: WorkspacePageId
        let tradeSubView: TradeSubView
        let portfolioDisplayMode: WorkspaceDisplayMode
        let tradeDisplayMode: WorkspaceDisplayMode
        let toolbar: ToolbarStatusSnapshot
        let overlays: WorkspaceOverlayState
        let isWhatIfOpen: Bool
        let isSidebarVisible: Bool
        let isToolbarVisible: Bool
        let glassLevel: LiquidGlassLevel
        let reduceTransparency: Bool
        let increaseContrast: Bool
        let showBorders: Bool
        let reduceMotion: Bool
        let isWindowInactive: Bool
        let isReplaying: Bool
        let isReplayCollapsed: Bool
        let holdPrices: Bool
        let showMarketStrip: Bool
        let showVolumeProfile: Bool
        let showMovingAverages: Bool
        let showTradeDetails: Bool
        let theme: AppearanceThemeChoice
        let candleStyle: CandleStyleChoice
        let riseAndFall: RiseAndFallColorChoice
        let isReadOnlyAPI: Bool
    }

    private static func snapshotState(of store: KeelStore) -> ObservedStoreState {
        ObservedStoreState(
            stateVersion: store.stateVersion,
            page: store.navigation.page,
            tradeSubView: store.navigation.tradeSubView,
            portfolioDisplayMode: store.navigation.portfolioDisplayMode,
            tradeDisplayMode: store.navigation.tradeDisplayMode,
            toolbar: store.toolbarStatus,
            overlays: store.overlays,
            isWhatIfOpen: store.isWhatIfOpen,
            isSidebarVisible: store.isSidebarVisible,
            isToolbarVisible: store.isToolbarVisible,
            glassLevel: store.glassLevel,
            reduceTransparency: store.reduceTransparency,
            increaseContrast: store.increaseContrast,
            showBorders: store.showBorders,
            reduceMotion: store.reduceMotion,
            isWindowInactive: store.isWindowInactive,
            isReplaying: store.replayEngine.isReplaying,
            isReplayCollapsed: store.replayEngine.isCollapsed,
            holdPrices: store.holdPrices,
            showMarketStrip: store.settings.showMarketStrip,
            showVolumeProfile: store.settings.showVolumeProfile,
            showMovingAverages: store.settings.showMovingAverages,
            showTradeDetails: store.settings.showTradeDetails,
            theme: store.settings.theme,
            candleStyle: store.settings.candleStyle,
            riseAndFall: store.settings.riseAndFall,
            isReadOnlyAPI: store.isReadOnlyAPI
        )
    }

    private static func ignoringVersion(_ s: ObservedStoreState?) -> ObservedStoreState? {
        guard let s else { return nil }
        return ObservedStoreState(
            stateVersion: 0,
            page: s.page,
            tradeSubView: s.tradeSubView,
            portfolioDisplayMode: s.portfolioDisplayMode,
            tradeDisplayMode: s.tradeDisplayMode,
            toolbar: s.toolbar,
            overlays: s.overlays,
            isWhatIfOpen: s.isWhatIfOpen,
            isSidebarVisible: s.isSidebarVisible,
            isToolbarVisible: s.isToolbarVisible,
            glassLevel: s.glassLevel,
            reduceTransparency: s.reduceTransparency,
            increaseContrast: s.increaseContrast,
            showBorders: s.showBorders,
            reduceMotion: s.reduceMotion,
            isWindowInactive: s.isWindowInactive,
            isReplaying: s.isReplaying,
            isReplayCollapsed: s.isReplayCollapsed,
            holdPrices: s.holdPrices,
            showMarketStrip: s.showMarketStrip,
            showVolumeProfile: s.showVolumeProfile,
            showMovingAverages: s.showMovingAverages,
            showTradeDetails: s.showTradeDetails,
            theme: s.theme,
            candleStyle: s.candleStyle,
            riseAndFall: s.riseAndFall,
            isReadOnlyAPI: s.isReadOnlyAPI
        )
    }

    // MARK: - Point 1: Every CommandId, Escape outcome, and loadFacts

    @Test("Point 1: every designed CommandId (quiet and mid-quote) leaves no stale state and early-return commands deliver once")
    func everyDesignedCommandLeavesNoStaleState() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, refreshInterval: .zero)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()
        await store.flushBrokerEvents(cycles: 5)
        // Turn off per-item notification persistence so pushing 2,050 executions stays fast in tests.
        let silent = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        try await store.changeSetting(.channels(.fill, silent))
        try await store.changeSetting(.channels(.systemNotice, silent))

        var lastObserved: ObservedStoreState?
        var deliveries = 0
        let token = store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
            deliveries += 1
            lastObserved = Self.snapshotState(of: store)
        }
        defer { store.removeObserver(token) }

        let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
        let designed = CommandId.allCases.filter { !Self.noDesignCommands.contains($0) && $0 != .lock && $0 != .reset }

        for midQuote in [false, true] {
            // Ensure clean live connected non-read-only state at the start of each pass.
            if !store.connectionState.isConnected {
                await store.setSimulatedConnection(up: true)
                await store.flushBrokerEvents(cycles: 5)
            }
            if store.isReadOnlyAPI { await store.setSimulatedReadOnly(false) }
            if store.replayEngine.isReplaying { _ = store.returnToLive() }

            for cmd in designed {
                // Start from Trade with What-If closed so .whatIf must navigate to Portfolio and open the stress panel.
                if cmd == .whatIf {
                    if !store.connectionState.isConnected {
                        await store.setSimulatedConnection(up: true)
                        await store.flushBrokerEvents(cycles: 3)
                    }
                    if store.replayEngine.isReplaying { _ = store.returnToLive() }
                    if store.isWhatIfOpen {
                        await store.navigate(to: .portfolio)
                        store.setDisplayMode(.list, for: .portfolio)
                        _ = await store.dispatchCommand(.whatIf)
                    }
                    await store.navigate(to: .trade)
                }
                if store.isLocked { _ = await store.enterLockPINText("123456") }
                while await store.handleEscape() != .none {}
                if !midQuote {
                    await store.flushBrokerEvents(cycles: 1)
                }

                let deliveriesBefore = deliveries
                let quoteTask: Task<Void, Never>?
                if midQuote {
                    let px = 185.0 + Double(deliveries % 50) * 0.01
                    quoteTask = Task { @MainActor in
                        broker.publishForTests([
                            .quoteUpdated(
                                contractId: nvda.id,
                                quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: clock.now)
                            )
                        ])
                        await store.flushBrokerEvents(cycles: 1)
                    }
                } else {
                    quoteTask = nil
                }

                let ran = await store.dispatchCommand(cmd)
                let deliveriesRightAfterDispatch = deliveries
                if let quoteTask {
                    await quoteTask.value
                    await store.flushBrokerEvents(cycles: 1)
                }
                let deliveriesAfterCommand = deliveries

                if cmd == .whatIf {
                    #expect(store.isWhatIfOpen, "whatIf must open stress panel")
                    #expect(lastObserved?.isWhatIfOpen == true, "observer must see isWhatIfOpen == true right away (midQuote=\(midQuote))")
                }

                // Compare what the visible observer last saw against the live store state right after the command.
                if ran, deliveriesAfterCommand > deliveriesBefore {
                    let seenByObserver = Self.ignoringVersion(lastObserved)
                    let liveAfterCommand = Self.ignoringVersion(Self.snapshotState(of: store))
                    #expect(seenByObserver == liveAfterCommand, "Command \(cmd) left un-notified store state (midQuote=\(midQuote))")
                }

                // Early-return single-bump commands on a quiet store must deliver at most once synchronously from dispatchCommand.
                if !midQuote, ran, Self.earlyReturnCommands.contains(cmd) {
                    let delta = deliveriesRightAfterDispatch - deliveriesBefore
                    #expect(delta <= 1, "Early-return command \(cmd) delivered \(delta) times on a quiet store")
                }
            }
        }

        // Also verify .lock and .reset notify cleanly.
        _ = await store.dispatchCommand(.lock)
        #expect(store.isLocked)
        #expect(lastObserved?.overlays == store.overlays)
        _ = await store.enterLockPINText("123456")
        _ = await store.dispatchCommand(.reset)
        #expect(Self.ignoringVersion(lastObserved) == Self.ignoringVersion(Self.snapshotState(of: store)))

        await store.shutdown()
    }

    @Test("Point 1: every Escape outcome notifies observers and loadFacts always calls tradingDidChange even with a mid-quote")
    func escapeOutcomesAndLoadFactsMidQuote() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, refreshInterval: .zero)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()
        await store.flushBrokerEvents(cycles: 5)
        // Turn off per-item notification persistence so pushing 2,050 executions stays fast in tests.
        let silent = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        try await store.changeSetting(.channels(.fill, silent))
        try await store.changeSetting(.channels(.systemNotice, silent))

        var lastObserved: ObservedStoreState?
        var deliveries = 0
        let token = store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
            deliveries += 1
            lastObserved = Self.snapshotState(of: store)
        }
        defer { store.removeObserver(token) }

        let setups: [(String, @MainActor () -> Void)] = [
            ("tooltip", { store.presentTooltip(TooltipOverlay(text: "Tip", anchor: OverlayAnchorRect(x: 10, y: 10, width: 40, height: 20))) }),
            ("menu", { store.setOpenMenu(.file) }),
            ("popover", { store.togglePopover("palette") }),
            ("alert", { _ = store.askCancelAllOrders() }),
            ("sheet", { store.openSheet("alertwin", argument: "NVDA") }),
            ("orderWindow", { _ = store.openOrderTicket(symbol: "NVDA", side: .buy) }),
            ("auxWindow", { store.openAuxiliaryWindow("settings.shortcuts") }),
            ("textField", { store.setTextInputFocused(true) }),
            ("transientTool", { store.setActiveTransientTool("custom.tool") }),
            ("peekMore", { store.toggleQuickLook(); store.setPeekMoreMenuOpen(true) }),
            ("peek", { store.toggleQuickLook() }),
            ("selection", { store.setSelection(.symbol("NVDA")) }),
            ("none", { store.setSelection(nil) })
        ]

        for (label, setup) in setups {
            while await store.handleEscape() != .none {}
            store.setSelection(nil)
            setup()
            let before = deliveries
            let outcome = await store.handleEscape()
            let delta = deliveries - before
            if outcome == .none || outcome == .blockedByLock {
                #expect(delta == 0, "Escape \(label) should not bump on \(outcome)")
            } else {
                #expect(delta == 1, "Escape \(label) (\(outcome)) delivered \(delta) times, expected 1")
                #expect(Self.ignoringVersion(lastObserved) == Self.ignoringVersion(Self.snapshotState(of: store)), "Escape \(label) left un-notified state")
            }
        }

        // loadFacts must still notify observers (via tradingDidChange) even when a quote increments stateVersion
        // during flushBrokerEvents while coalescing (non-zero refreshInterval) defers quote delivery.
        let slowBroker = SimulatedBroker(clock: clock)
        let (slowStore, slowDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: slowBroker, refreshInterval: .seconds(10))
        defer { try? FileManager.default.removeItem(at: slowDir) }
        try await slowStore.start()
        await slowStore.flushBrokerEvents(cycles: 5)
        var slowDeliveries = 0
        let slowTok = slowStore.addObserver(isVisible: { true }, restsWithMainWindow: false) { slowDeliveries += 1 }
        defer { slowStore.removeObserver(slowTok) }

        let nvda = try #require(slowStore.knownContract(forSymbol: "NVDA"))
        let beforeFacts = slowDeliveries
        // Queue a quote that flushBrokerEvents() inside loadFacts will process, bumping stateVersion without delivering yet.
        slowBroker.publishForTests([
            .quoteUpdated(
                contractId: nvda.id,
                quote: Quote(symbol: "NVDA", last: 188.50, bid: 188.49, ask: 188.51, previousClose: 180.0, lastTradeTimestamp: clock.now)
            )
        ])
        await slowStore.loadFacts(for: nvda)
        #expect(slowDeliveries > beforeFacts, "loadFacts must still notify tradingDidChange even if a quote bumps stateVersion mid-wait")
        await slowStore.shutdown()

        await store.shutdown()
    }

    // MARK: - Point 2: Uncapped account orders, executions, and bulletins

    @Test("Point 2: liveCompletedOrders, liveExecutions, and liveBulletins are never capped")
    func accountOrdersExecutionsAndBulletinsAreUncapped() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()
        await store.flushBrokerEvents(cycles: 5)
        // Turn off per-item notification persistence so pushing 2,050 executions stays fast in tests.
        let silent = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        try await store.changeSetting(.channels(.fill, silent))
        try await store.changeSetting(.channels(.systemNotice, silent))

        let acct = AccountNumber("DU0000000")
        let nvda = try Contract.stock("NVDA")

        let completed: [CompletedOrder] = try (0..<1_050).map { i in
            let ord = try Order(
                id: "comp-\(i)", orderId: 20_000 + i, permId: 80_000 + i,
                accountId: acct, contract: nvda, side: .buy, orderType: "LMT",
                totalQuantity: 10, filledQuantity: 10, limitPrice: 180.0,
                tif: .day, status: .filled
            )
            return CompletedOrder(order: ord, completedAt: clock.now, outcome: .filled)
        }
        broker.publishForTests([.ordersSnapshot(accountId: acct, open: [], completed: completed)])
        await store.flushBrokerEvents(cycles: 5)
        #expect(store.liveCompletedOrders.count == 1_050)

        var execEvents: [BrokerEvent] = []
        execEvents.reserveCapacity(2_050)
        for i in 0..<2_050 {
            execEvents.append(.executionRecorded(try OrderExecution(
                id: "ex-\(i)", execId: "exec-\(i)", orderId: 20_000 + i, clientId: 1,
                accountId: acct, contract: nvda, side: .buy, quantity: 1, price: 184.0,
                venue: "NASDAQ", timestamp: clock.now
            )))
        }
        broker.publishForTests(execEvents)
        await store.flushBrokerEvents(cycles: 10)
        #expect(store.liveExecutions.count >= 2_050)

        var bulEvents: [BrokerEvent] = []
        for i in 0..<120 {
            bulEvents.append(.bulletinReceived(ExchangeBulletin(
                id: "bul-cap-\(i)", kind: .exchange, timestamp: clock.now,
                dayOffset: 0, minuteET: 832, title: "Notice", text: "Bulletin \(i)", originatingExchange: "NYSE"
            )))
        }
        broker.publishForTests(bulEvents)
        await store.flushBrokerEvents(cycles: 10)
        #expect(store.liveBulletins.count >= 120)

        await store.shutdown()
    }

    // MARK: - Point 3: OrderThreads never forgets working GTC orders

    @Test("Point 3: OrderThreads preserves working GTC orders across terminal-order pruning")
    func orderThreadsPreservesWorkingGTCOrders() throws {
        let clock = TestClock()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a138-ot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = LogWriter(rootDirectory: folder)
        let threads = OrderThreads(log: writer.log, clock: clock)
        let acct = AccountNumber("DU0000000")
        let nvda = try Contract.stock("NVDA")

        let gtcOrder = try Order(
            id: "gtc-early", orderId: 101, permId: 90_101, accountId: acct, contract: nvda,
            side: .sell, orderType: "LMT", totalQuantity: 100, filledQuantity: 0,
            limitPrice: 250.0, tif: .gtc, status: .submitted
        )
        threads.sent(gtcOrder, number: 1, tookSince: .now)
        threads.statusCame(gtcOrder)
        let originalNumber = threads.number(of: .order(id: gtcOrder.id))
        #expect(originalNumber == 1)

        // Flood 320 terminal orders to trigger pruning.
        for i in 0..<320 {
            let terminal = try Order(
                id: "term-\(i)", orderId: 1_000 + i, permId: 91_000 + i, accountId: acct, contract: nvda,
                side: .buy, orderType: "LMT", totalQuantity: 10, filledQuantity: 10,
                limitPrice: 180.0, tif: .day, status: .filled
            )
            threads.statusCame(terminal)
        }

        // The older working GTC order must still keep its original thread number and sent state.
        #expect(threads.number(of: .order(id: gtcOrder.id)) == originalNumber)
        #expect(threads.sentIds.contains(gtcOrder.id))
    }

    // MARK: - Point 5: Cache caps, hysteresis, and active-surface pinning

    @Test("Point 5: 300 pinned contracts stay cached with zero evictions and active-surface contracts survive unpinned floods")
    func cacheCapsAndActiveSurfacePinning() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()
        await store.flushBrokerEvents(cycles: 5)
        // Turn off per-item notification persistence so pushing 2,050 executions stays fast in tests.
        let silent = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        try await store.changeSetting(.channels(.fill, silent))
        try await store.changeSetting(.channels(.systemNotice, silent))

        // Create 300 pinned watchlist contracts + an active option contract on the order draft.
        var pinnedContracts: [Contract] = []
        for i in 0..<300 {
            let sym = "PN\(String(format: "%03d", i))"
            pinnedContracts.append(try Contract.stock(sym))
        }
        _ = try await store.watchlistStore.createList(name: "Pinned300", symbols: pinnedContracts.map(\.symbol))
        await store.reloadStoresAfterUndoRedo()

        // Open Peek on a non-watchlist stock, a Charts pop-out, and an Option chain contract.
        let peekContract = try Contract.stock("PKONLY")
        let lockContract = try Contract.stock("LKONLY")
        let scanContract = try Contract.stock("SCONLY")
        let chainOption = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call)

        // Put peekContract in Peek via selection & toggleQuickLook, lockContract in lock screen symbols.
        store.setSelection(.symbol(peekContract.symbol))
        store.toggleQuickLook()
        try await store.addLockSymbol(try LockSymbolEntry(symbol: lockContract.symbol, name: lockContract.symbol, primaryExchange: "NASDAQ", kind: .stock))

        // Seed quotes for all 300 pinned + 4 active-surface contracts in one batch.
        let seedEvents: [BrokerEvent] = (pinnedContracts + [peekContract, lockContract, scanContract, chainOption]).map { c in
            let q = Quote(symbol: c.symbol, last: 100.0, bid: 99.9, ask: 100.1, previousClose: 99.0, lastTradeTimestamp: clock.now)
            return .quoteUpdated(contractId: c.id, quote: q)
        }
        broker.publishForTests(seedEvents)
        await store.flushBrokerEvents(cycles: 3)

        // Register active-surface needs in MarketHub for peek, lock, scanner, and option chain contracts.
        store.market.setNeeds([.quote(peekContract), .quote(lockContract), .quote(scanContract), .quote(chainOption)], for: .peek)

        // Flood 2,200 unpinned contracts in one batch to exceed the 2,000 quote cap and trigger pruning.
        var unpinnedFlood: [BrokerEvent] = []
        unpinnedFlood.reserveCapacity(2_200)
        for i in 0..<2_200 {
            let sym = "UF\(String(format: "%04d", i))"
            let c = try Contract.stock(sym)
            unpinnedFlood.append(.quoteUpdated(
                contractId: c.id,
                quote: Quote(symbol: sym, last: 50.0, bid: 49.99, ask: 50.01, previousClose: 49.5, lastTradeTimestamp: clock.now)
            ))
        }
        broker.publishForTests(unpinnedFlood)
        await store.flushBrokerEvents(cycles: 3)

        // All 300 pinned contracts + all 4 active-surface contracts must survive pruning above the 2,000 cap.
        for c in pinnedContracts {
            #expect(store.liveQuotesByContractId[c.id] != nil, "Pinned contract \(c.symbol) was evicted from KeelStore")
        }
        #expect(store.liveQuotesByContractId[peekContract.id] != nil, "Peek contract evicted from KeelStore")
        #expect(store.liveQuotesByContractId[lockContract.id] != nil, "Lock screen contract evicted from KeelStore")
        #expect(store.liveQuotesByContractId[chainOption.id] != nil, "Option chain contract evicted from KeelStore")
        #expect(store.liveQuotesByContractId[scanContract.id] != nil, "Scanner contract evicted from KeelStore")
        #expect(store.liveQuotesByContractId.count <= 2_000, "Unpinned flood should be pruned to cap")

        // Hysteresis check: 5,000 messages about 300 pinned contracts must build the pinned set at most once.
        let buildsBeforeStore = store.pinnedSetBuildCount
        let buildsBeforeHub = store.market.pinnedSetBuildCount
        var pinnedBurst: [BrokerEvent] = []
        pinnedBurst.reserveCapacity(5_000)
        for i in 0..<5_000 {
            let c = pinnedContracts[i % pinnedContracts.count]
            let px = 60.0 + Double(i % 20) * 0.01
            pinnedBurst.append(.quoteUpdated(
                contractId: c.id,
                quote: Quote(symbol: c.symbol, last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 59.0, lastTradeTimestamp: clock.now)
            ))
        }
        broker.publishForTests(pinnedBurst)
        await store.flushBrokerEvents(cycles: 5)
        #expect(store.pinnedSetBuildCount - buildsBeforeStore <= 1, "KeelStore rebuilt pinned set \(store.pinnedSetBuildCount - buildsBeforeStore) times during 5,000 pinned messages")
        #expect(store.market.pinnedSetBuildCount - buildsBeforeHub <= 1, "MarketHub rebuilt pinned set \(store.market.pinnedSetBuildCount - buildsBeforeHub) times during 5,000 pinned messages")

        await store.shutdown()
    }

    // MARK: - Point 12: AnotherMac.removeSharedFile serialized via DiskStore

    @Test("Point 12: removeSharedFile followed immediately by fileToShare never deletes the newly written file")
    func removeSharedFileIsSerializedBeforeNextShare() async throws {
        let clock = TestClock()
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()

        for _ in 0..<5 {
            store.anotherMac.openExport()
            await store.anotherMac.settled()
            let first = try #require(await store.anotherMac.fileToShare())
            #expect(FileManager.default.fileExists(atPath: first.path))

            // Remove old shared file, then drain DiskStore: removal MUST be serialized on DiskStore
            // so by the time DiskStore.waitForPendingWrites() returns, the old file is already gone before any next share runs.
            store.anotherMac.removeSharedFile()
            await store.diskStore.waitForPendingWrites()
            #expect(!FileManager.default.fileExists(atPath: first.path), "removeSharedFile must run serialized on DiskStore before subsequent DiskStore work")

            store.anotherMac.openExport()
            await store.anotherMac.settled()
            let second = try #require(await store.anotherMac.fileToShare())
            await store.diskStore.waitForPendingWrites()
            #expect(FileManager.default.fileExists(atPath: second.path), "Racing removeSharedFile deleted newly shared file")
        }

        await store.shutdown()
    }

    // MARK: - Point 13: Lock screen first frame after hidden -> +3 min -> seen

    @Test("Point 13: lock screen clock, lockout countdown, and candles are right on the first frame after returning into sight")
    func lockScreenFirstFrameFreshAfterHiddenThreeMinutes() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialPIN: "123456")
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()
        await store.flushBrokerEvents(cycles: 5)
        // Turn off per-item notification persistence so pushing 2,050 executions stays fast in tests.
        let silent = NotificationChannelFlags(inKeel: false, macOS: false, sound: false)
        try await store.changeSetting(.channels(.fill, silent))
        try await store.changeSetting(.channels(.systemNotice, silent))

        let vm = LockScreenViewModel(store: store)
        vm.start()
        defer { Task { await vm.stop() } }

        _ = await store.lockWorkspace()
        await vm.tick()
        await store.market.settled()
        await vm.tick()

        // Trigger a lockout (5 wrong PINs) so there is an active lockout countdown.
        for _ in 0..<5 {
            _ = await store.enterLockPINText("000000")
        }
        await vm.tick()
        let beforeLockoutMsg = vm.message.text
        let beforeChart = vm.chart(width: 800, height: 420)
        #expect(!beforeChart.candles.isEmpty, "Candles should be loaded before hiding")

        // Hide the main window, advance TestClock by 3 minutes, then bring it back into sight.
        store.setMainWindowSeen(false)
        try await Task.sleep(for: .milliseconds(20))
        clock.advance(by: .seconds(180))
        store.setMainWindowSeen(true)

        // Immediately (on the very first frame, BEFORE any async tick!), clock, lockout, and candles must be up to date.
        let expectedClock = LockClockDisplay.format(date: clock.now).accessibilityLabel
        let firstFrameChart = vm.chart(width: 800, height: 420)
        #expect(firstFrameChart.now.text == expectedClock, "First-frame clock was \(firstFrameChart.now.text), expected \(expectedClock)")
        #expect(vm.message.text != beforeLockoutMsg, "First-frame lockout countdown stayed stale: \(vm.message.text)")
        #expect(!firstFrameChart.candles.isEmpty, "First-frame candles were empty after returning into sight")

        await vm.stop()
        await store.shutdown()
    }
}
