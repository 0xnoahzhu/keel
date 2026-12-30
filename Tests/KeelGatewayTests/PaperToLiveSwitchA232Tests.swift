import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock
@testable import KeelStorage
@testable import KeelUI

/// A232: Paper -> disconnect -> Live (and Live -> Paper) on the same port with auto-reconnect through the full app.
@Suite("A232: paper to live switch over the socket", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct PaperToLiveSwitchA232Tests {
    private static let paperAccount = AccountNumber(written: "DU1234567")
    private static let liveAccount = AccountNumber(written: "U1234567")

    private func comes(
        _ what: String,
        _ isTrue: @MainActor () async -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func makeApp(root: URL, clock: any KeelClock) -> AppDelegate {
        AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            customClock: clock,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place,
                    isReadOnly: isReadOnly,
                    isForced: isForced,
                    autoReconnect: autoReconnect,
                    clock: clock,
                    log: log,
                    rehearsal: nil
                )
            },
            environment: [:]
        )
    }

    private func scenario(
        for account: AccountNumber,
        netLiquidation: Double,
        delayedSymbols: Set<String>,
        newsProviders: [(code: String, name: String)],
        distinctLiveHoldings: Bool
    ) -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = account.text
        scenario.account.money["NetLiquidation"] = netLiquidation
        scenario.account.money["BuyingPower"] = netLiquidation * 2
        scenario.account.money["ExcessLiquidity"] = netLiquidation * 0.5
        scenario.newsProviders = newsProviders
        scenario.workingOrders = []
        scenario.finishedOrders = []
        scenario.fills = []
        for (conId, var inst) in scenario.instruments {
            if delayedSymbols.contains(inst.symbol) {
                inst.access = .delayed
            } else if inst.kind == .stock || inst.kind == .index {
                inst.access = .live
            }
            scenario.instruments[conId] = inst
        }
        if distinctLiveHoldings {
            if let conId = scenario.instrument("TSLA")?.id {
                scenario.positions = [WirePosition(conId: conId, quantity: 50, averageCost: 340.00)]
            }
            scenario.book(5_201, "TSLA", "SELL", 25, "LMT", limit: 380.00, tif: "GTC", status: "Submitted")
        } else {
            if let conId = scenario.instrument("NVDA")?.id {
                scenario.positions = [WirePosition(conId: conId, quantity: 600, averageCost: 176.20)]
            }
            scenario.book(4_021, "NVDA", "SELL", 600, "STP", stop: 172.00, tif: "GTC", status: "PreSubmitted", whyHeld: "trigger")
        }
        return scenario
    }

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    /// Captures every intermediate UI-visible snapshot of account, badge, positions, orders, figures, and notices.
    private struct ObservedFrame: Sendable {
        let shownAccount: AccountNumber?
        let toolbarAccount: AccountNumber?
        let toolbarBadge: String
        let liveAccountId: AccountNumber?
        let positionOwners: Set<AccountNumber>
        let openOrderOwners: Set<AccountNumber>
        let completedOrderOwners: Set<AccountNumber>
        let executionOwners: Set<AccountNumber>
        let noticeOwners: Set<AccountNumber>

        var foreignOwners: Set<AccountNumber> {
            guard let shown = shownAccount else { return [] }
            var all = positionOwners
                .union(openOrderOwners)
                .union(completedOrderOwners)
                .union(executionOwners)
                .union(noticeOwners)
            if let liveAccountId { all.insert(liveAccountId) }
            if let toolbarAccount { all.insert(toolbarAccount) }
            all.remove(shown)
            return all
        }
    }

    @Test("Paper -> disconnect -> Live -> disconnect -> Paper on the same port with auto-reconnect keeps accounts apart, updates badge at once, and preserves shared data")
    func paperToLiveAndBackOnSamePort() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a232-switch")
        defer { try? FileManager.default.removeItem(at: root) }

        let paperDay = scenario(
            for: Self.paperAccount,
            netLiquidation: 250_000,
            delayedSymbols: ["MSFT", "SPX"],
            newsProviders: [("BRFG", "Briefing.com General Market Columns")],
            distinctLiveHoldings: false
        )
        let liveDay = scenario(
            for: Self.liveAccount,
            netLiquidation: 500_000,
            delayedSymbols: [],
            newsProviders: [("FLY", "The Fly")],
            distinctLiveHoldings: true
        )

        let clock = SampleDayClock(startDate: paperDay.moment)
        let gateway = MockGateway(paperDay, clock: clock, timing: .immediate, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
        )

        let app = makeApp(root: root, clock: clock)
        await app.bootstrapWorkspace()
        var failure: (any Error)?
        do {
            let store = try #require(app.store)
            let winCtrl = MainWindowController(store: store, createLiveWindow: false)
            winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            defer { Task { @MainActor in await winCtrl.shutdown() } }

            // Record every single store notification to prove nothing of the old account ever shows under the new one.
            var frames: [ObservedFrame] = []
            let token = store.addObserver(isVisible: { true }, restsWithMainWindow: false) { [weak store, weak winCtrl] in
                guard let store else { return }
                winCtrl?.syncFromStore()
                let status = store.toolbarStatus
                frames.append(ObservedFrame(
                    shownAccount: store.shownAccount,
                    toolbarAccount: status.account,
                    toolbarBadge: status.accountModeBadgeText,
                    liveAccountId: store.liveAccount?.accountId,
                    positionOwners: Set(store.livePositions.map(\.accountId)),
                    openOrderOwners: Set(store.liveOpenOrders.map(\.accountId)),
                    completedOrderOwners: Set(store.liveCompletedOrders.map(\.order.accountId)),
                    executionOwners: Set(store.liveExecutions.map(\.accountId)),
                    noticeOwners: Set(store.notificationEntries.compactMap { $0.owner?.account })
                ))
            }
            defer { store.removeObserver(token) }

            await comes("connected to paper DU1234567 with positions and orders") {
                store.connectionState.isConnected
                    && store.shownAccount == Self.paperAccount
                    && !store.effectivePositions.isEmpty
                    && !store.effectiveOpenOrders.isEmpty
            }
            winCtrl.syncFromStore()
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.text == "PAPER")
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.tone == .warning)
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.numberText == Self.paperAccount.masked)

            // Create shared data (watchlist, symbol alert, cached candles) and paper-only state (delayed quotes, news providers).
            let aapl = try Contract.stock("AAPL")
            let msft = try Contract.stock("MSFT")
            let nvda = try Contract.stock("NVDA")
            let watchlistName = "A232 Shared List"
            let createdList = try #require(await store.startNewWatchlistFlow(initialName: watchlistName))
            _ = await store.selectWatchlist(id: createdList.id)
            store.cancelWatchlistTitleRename()
            #expect(await store.commitWatchlistAddSymbol("AAPL"))
            #expect(await store.commitWatchlistAddSymbol("MSFT"))
            store.closeWatchlistAddSymbolField()
            #expect(store.watchlists.contains { $0.name == watchlistName && $0.symbols == ["AAPL", "MSFT"] })
            let symbolAlertId = try await store.saveAlert(
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(950)]),
                repeatRule: .everyTime,
                hours: .preMarketToAfterHours,
                note: "",
                context: AlertSubjectContext(subject: .symbol(nvda))
            ).id

            store.market.setNeeds([
                .quote(aapl),
                .quote(msft),
                .newsProviders,
                .bars(aapl, interval: .day1, extendedHours: false, live: false, count: 30)
            ], for: .tradeChart)
            await comes("paper quotes, delayed MSFT, news providers, and AAPL candles ready") {
                store.liveQuotesByContractId[aapl.id]?.hasPrice == true
                    && store.liveQuotesByContractId[msft.id]?.feedKind.isDelayed == true
                    && store.gatewayInfo?.delayedSymbols.contains("MSFT") == true
                    && store.market.newsProviders().value?.map(\.code) == ["BRFG"]
                    && (store.market.bars(aapl, interval: .day1).value?.count ?? 0) >= 20
            }

            // Capture PAPER screenshot before switching.
            let outDir = picturesDir
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            store.noticeDesk.hasTipped = true
            if let vis = store.noticeDesk.queue.visible { store.endNotice(vis.id) }
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            _ = try OffscreenRenderer.renderLightAndDark(
                view: winCtrl.workspaceRootView, size: KeelMetrics.windowDefaultSize, scale: 2,
                to: outDir, name: "a232-before-paper"
            )

            // --- Switch 1: Paper -> disconnect -> Live on the SAME port with auto-reconnect ---
            let beforeLiveRequests = await gateway.requests.count
            await gateway.setWelcome(.accountsOnRequest)
            await gateway.signIn(to: liveDay)

            await comes("auto-reconnected to live U1234567 with TSLA position, summary, live MSFT and index quotes, and FLY news") {
                store.connectionState.isConnected
                    && store.shownAccount == Self.liveAccount
                    && store.toolbarStatus.account == Self.liveAccount
                    && store.toolbarStatus.accountModeBadgeText == "LIVE"
                    && store.liveAccount?.accountId == Self.liveAccount
                    && store.liveAccount?.netLiquidation == 500_000
                    && store.effectivePositions.map(\.contract.symbol) == ["TSLA"]
                    && store.effectiveOpenOrders.map(\.contract.symbol) == ["TSLA"]
                    && store.liveQuotesByContractId[aapl.id]?.hasPrice == true
                    && store.liveQuotesByContractId[msft.id]?.hasPrice == true
                    && store.liveQuotesByContractId[msft.id]?.feedKind.isDelayed == false
                    && Contract.builtInIndices.allSatisfy {
                        store.liveQuotesByContractId[$0.id]?.hasPrice == true
                            && store.liveQuotesByContractId[$0.id]?.feedKind.isDelayed == false
                    }
                    && store.gatewayInfo?.delayedSymbols.isEmpty == true
                    && store.market.newsProviders().value?.map(\.code) == ["FLY"]
            }

            // Verify zero leaks across every intermediate frame.
            for (idx, frame) in frames.enumerated() {
                #expect(frame.foreignOwners.isEmpty, "Frame \(idx) leaked old account \(frame.foreignOwners) under \(String(describing: frame.shownAccount))")
                if let shown = frame.shownAccount {
                    #expect(frame.toolbarBadge == (shown.mode == .live ? "LIVE" : "PAPER"), "Frame \(idx) badge mismatch")
                }
            }

            // Verify AppKit badge views (Toolbar, HiddenToolbarTitleView, Settings > Connection) updated at once.
            winCtrl.syncFromStore()
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.text == "LIVE")
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.tone == .danger)
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.numberText == Self.liveAccount.masked)
            _ = await store.dispatchCommand(.toolbar)
            winCtrl.syncFromStore()
            #expect(winCtrl.hiddenToolbarTitle.accountTitle.tagView.model.text == "LIVE")
            #expect(winCtrl.hiddenToolbarTitle.accountTitle.tagView.model.tone == .danger)
            #expect(winCtrl.hiddenToolbarTitle.accountTitle.numberText == Self.liveAccount.masked)
            _ = await store.dispatchCommand(.toolbar)
            winCtrl.syncFromStore()

            store.openSettings(pane: .connection)
            winCtrl.syncFromStore()
            let settingsModel = winCtrl.settingsWindowController.viewModel
            let connRows = settingsModel.sections.flatMap { section -> [SettingsRow] in
                if case .rows(let rows) = section.content { rows } else { [] }
            }
            let signedIn = try #require(connRows.first { $0.id == "gateway.signedIn" })
            guard case .connection(let conn) = signedIn.control else {
                Issue.record("Missing connection control in Settings > Connection")
                throw BrokerError.notConnected
            }
            #expect(conn.connectedText == "Connected" && conn.login?.isLive == true && conn.login?.modeText == "LIVE")
            #expect(conn.login?.numbers == Self.liveAccount.masked)
            store.closeAuxiliaryWindow("settings")

            // Verify wire order on the Live session: nothing before ManagedAccounts, no Paper account, no delayed MarketDataType(3).
            let liveRequests = Array((await gateway.requests).dropFirst(beforeLiveRequests))
            let liveSessionId = try #require(liveRequests.last(where: { $0.message.name == "StartApiRequest" })?.session)
            let liveSessionRequests = liveRequests.filter { $0.session == liveSessionId }
            let liveNames = liveSessionRequests.map(\.message.name)
            let managedIdx = try #require(liveNames.firstIndex(of: "ManagedAccountsRequest"))
            #expect(Array(liveNames.prefix(managedIdx + 1)) == ["StartApiRequest", "ManagedAccountsRequest"])
            let afterManaged = Array(liveSessionRequests.dropFirst(managedIdx + 1))
            #expect(afterManaged.contains { $0.message.name == "AccountSummaryRequest" })
            #expect(afterManaged.contains { $0.message.name == "AccountDataRequest" && $0.message.text("acctCode") == Self.liveAccount.text && $0.message.flag("subscribe") })
            #expect(afterManaged.contains { $0.message.name == "PnLRequest" && $0.message.text("account") == Self.liveAccount.text })
            #expect(!afterManaged.contains { $0.message.text("acctCode") == Self.paperAccount.text || $0.message.text("account") == Self.paperAccount.text })
            #expect(!afterManaged.contains { $0.message.name == "MarketDataTypeRequest" && $0.message.integer("marketDataType") == 3 })

            // Shared data (watchlist, symbol alert, cached candles) stayed intact.
            #expect(store.watchlists.contains { $0.name == watchlistName && $0.symbols == ["AAPL", "MSFT"] })
            #expect(store.alertEngineState.rules.contains { $0.id == symbolAlertId })
            #expect((store.market.bars(aapl, interval: .day1).value?.count ?? 0) >= 20)

            // Capture LIVE screenshot after auto-reconnect (dismissing transient reconnect toast for clean visual inspection).
            if let vis = store.noticeDesk.queue.visible { store.endNotice(vis.id) }
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            _ = try OffscreenRenderer.renderLightAndDark(
                view: winCtrl.workspaceRootView, size: KeelMetrics.windowDefaultSize, scale: 2,
                to: outDir, name: "a232-after-live"
            )

            // --- Switch 2: Live -> disconnect -> Paper on the SAME port with auto-reconnect ---
            let paperDay2 = scenario(
                for: Self.paperAccount,
                netLiquidation: 250_000,
                delayedSymbols: [],
                newsProviders: [("BRFG", "Briefing.com General Market Columns")],
                distinctLiveHoldings: false
            )
            let beforePaper2Requests = await gateway.requests.count
            await gateway.setWelcome(.accountsOnRequest)
            await gateway.signIn(to: paperDay2)

            await comes("auto-reconnected back to paper DU1234567 with NVDA position and PAPER badge") {
                store.connectionState.isConnected
                    && store.shownAccount == Self.paperAccount
                    && store.toolbarStatus.account == Self.paperAccount
                    && store.toolbarStatus.accountModeBadgeText == "PAPER"
                    && store.liveAccount?.accountId == Self.paperAccount
                    && store.liveAccount?.netLiquidation == 250_000
                    && store.effectivePositions.map(\.contract.symbol) == ["NVDA"]
                    && store.liveQuotesByContractId[aapl.id]?.hasPrice == true
                    && store.market.newsProviders().value?.map(\.code) == ["BRFG"]
            }

            winCtrl.syncFromStore()
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.text == "PAPER")
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.tagView.model.tone == .warning)
            #expect(winCtrl.toolbarController.toolbarView.accountTitle.numberText == Self.paperAccount.masked)

            for (idx, frame) in frames.enumerated() {
                #expect(frame.foreignOwners.isEmpty, "Frame \(idx) leaked old account \(frame.foreignOwners) under \(String(describing: frame.shownAccount))")
                if let shown = frame.shownAccount {
                    #expect(frame.toolbarBadge == (shown.mode == .live ? "LIVE" : "PAPER"), "Frame \(idx) badge mismatch")
                }
            }

            let paper2Requests = Array((await gateway.requests).dropFirst(beforePaper2Requests))
            let paper2SessionId = try #require(paper2Requests.last(where: { $0.message.name == "StartApiRequest" })?.session)
            let paper2SessionRequests = paper2Requests.filter { $0.session == paper2SessionId }
            let paper2Names = paper2SessionRequests.map(\.message.name)
            let managedIdx2 = try #require(paper2Names.firstIndex(of: "ManagedAccountsRequest"))
            #expect(Array(paper2Names.prefix(managedIdx2 + 1)) == ["StartApiRequest", "ManagedAccountsRequest"])
            let afterManaged2 = Array(paper2SessionRequests.dropFirst(managedIdx2 + 1))
            #expect(!afterManaged2.contains { $0.message.text("acctCode") == Self.liveAccount.text || $0.message.text("account") == Self.liveAccount.text })
            #expect(!afterManaged2.contains { $0.message.name == "MarketDataTypeRequest" && $0.message.integer("marketDataType") == 3 })
            #expect(store.watchlists.contains { $0.name == watchlistName && $0.symbols == ["AAPL", "MSFT"] })
            #expect(store.alertEngineState.rules.contains { $0.id == symbolAlertId })
            #expect((store.market.bars(aapl, interval: .day1).value?.count ?? 0) >= 20)
        } catch {
            failure = error
        }
        await app.performGracefulQuit()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }
}
