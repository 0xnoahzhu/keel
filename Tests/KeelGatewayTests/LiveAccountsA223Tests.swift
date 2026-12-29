// Chinese text is written with Swift \u{...} escapes: the repository keeps Chinese only in *.lproj files.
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

/// A223: live accounts on an ordinary run of Keel, refused on forced read-only and rehearsals, and kept apart from paper on one folder.
@Suite("A223: live accounts over the wire", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct LiveAccountsA223Tests {
    private static let liveAccount = AccountNumber(written: "U1234567")
    private static let paperAccount = AccountNumber(written: "DU1234567")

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

    private func comesToConfirm(_ session: OrderReviewSession, sourceLocation: SourceLocation = #_sourceLocation) async {
        await comes("Confirm", {
            session.noteDrawn(version: session.contentVersion, isVisible: true)
            for warning in session.review.warnings where warning.mustTick && !warning.isTicked {
                session.toggleWarning(warning.id)
            }
            return session.review.footer.isConfirmEnabled
        }, sourceLocation: sourceLocation)
    }

    private func makeApp(root: URL, clock: any KeelClock, words: [String: String], log: LogWriter? = nil) -> AppDelegate {
        AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            customClock: clock,
            logWriter: log,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place,
                    isReadOnly: isReadOnly,
                    isForced: isForced,
                    autoReconnect: autoReconnect,
                    clock: clock,
                    log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
    }

    private func scenario(for account: AccountNumber, distinctLiveHoldings: Bool = false) -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = account.text
        scenario.workingOrders = []
        scenario.finishedOrders = []
        scenario.fills = []
        if distinctLiveHoldings {
            scenario.positions = [WirePosition(conId: 76_792_991, quantity: 50, averageCost: 340.00)]
            scenario.book(5_201, "TSLA", "SELL", 25, "LMT", limit: 380.00, tif: "GTC", status: "Submitted")
        } else {
            scenario.book(4_021, "NVDA", "SELL", 600, "STP", stop: 172.00, tif: "GTC", status: "PreSubmitted", whyHeld: "trigger")
            scenario.book(4_102, "AAPL", "SELL", 100, "LMT", limit: 238.00, tif: "GTC", status: "Submitted")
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

    // MARK: - GatewayMarket admission

    @Test("GatewayMarket admits live accounts on an ordinary run, and refuses them when forced read-only or in a rehearsal", arguments: ["U1234567", "DU1234567,U1234567"])
    func gatewayMarketAdmission(_ accounts: String) async throws {
        #expect(!IBClientConfiguration().admitsLiveAccounts, "Default IBClientConfiguration stays false.")

        // Ordinary runs (both View only on and off) admit U1234567 and DU1234567,U1234567.
        for isReadOnly in [true, false] {
            var day = scenario(for: Self.liveAccount)
            if accounts.hasPrefix("DU") { day.accountId = Self.paperAccount.text }
            let gateway = MockGateway(day, clock: SystemClock(), timing: .immediate, limits: .none)
            await gateway.setAccountsList(accounts)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            let broker = GatewayMarket.broker(
                place: GatewayPlace(host: Rehearsal.host, port: listener.port, clientId: 41),
                isReadOnly: isReadOnly,
                isForced: false,
                autoReconnect: false,
                clock: SystemClock(),
                log: .silent,
                rehearsal: nil
            )
            do {
                try await broker.connect()
                if accounts == "U1234567" {
                    guard case .connected(let account, let mode, _, _, _) = await broker.connectionState() else {
                        Issue.record("Expected live connected state for \(accounts), isReadOnly=\(isReadOnly)")
                        throw BrokerError.notConnected
                    }
                    #expect(account == Self.liveAccount && mode == .live)
                } else {
                    let listed = await broker.accounts().map(\.number)
                    #expect(listed == [Self.paperAccount, Self.liveAccount], "\(listed)")
                    try await broker.showAccount(Self.liveAccount)
                    guard case .connected(let account, let mode, _, _, _) = await broker.connectionState() else {
                        Issue.record("Expected switched live connected state for \(accounts)")
                        throw BrokerError.notConnected
                    }
                    #expect(account == Self.liveAccount && mode == .live)
                }
                #expect(await broker.gatewayInfo().problem == nil)
            } catch {
                await broker.disconnect()
                await listener.end()
                await gateway.shutDown()
                throw error
            }
            await broker.disconnect()
            await listener.end()
            #expect(await gateway.wireFaults == [])
            await gateway.shutDown()
        }

        // Forced read-only and rehearsals (read-only or with orders) refuse live accounts and send nothing but StartApiRequest.
        enum Mode: String { case forced, rehearsalReadOnly, rehearsalOrders }
        for mode in [Mode.forced, .rehearsalReadOnly, .rehearsalOrders] {
            let gateway = MockGateway(scenario(for: Self.liveAccount), clock: SystemClock(), timing: .immediate, limits: .none)
            await gateway.setAccountsList(accounts)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            let run: Rehearsal?
            let isForced: Bool
            switch mode {
            case .forced:
                run = nil
                isForced = true
            case .rehearsalReadOnly:
                let requiredRun: Rehearsal = try #require(Rehearsal(environment: ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)"]))
                run = requiredRun
                isForced = true
            case .rehearsalOrders:
                let requiredRun: Rehearsal = try #require(Rehearsal(environment: ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port) orders"]))
                run = requiredRun
                isForced = false
            }
            let broker = GatewayMarket.broker(
                place: GatewayPlace(host: Rehearsal.host, port: listener.port, clientId: 41),
                isReadOnly: false,
                isForced: isForced,
                autoReconnect: false,
                clock: SystemClock(),
                log: .silent,
                rehearsal: run
            )
            await #expect(throws: BrokerError.gatewayProblem(.notPaper), "\(mode.rawValue) on \(accounts)") {
                try await broker.connect()
            }
            #expect(await broker.connectionState() == .disconnected, "\(mode.rawValue)")
            #expect(await broker.gatewayInfo().problem == .notPaper, "\(mode.rawValue)")
            #expect(await gateway.requests.map(\.message.name) == ["StartApiRequest"], "\(mode.rawValue)")
            await broker.disconnect()
            await listener.end()
            await gateway.shutDown()
        }
    }

    // MARK: - Whole app over the wire

    @Test("Owner's app connects to live U1234567 with positions, orders, live review and live log; KEEL_READ_ONLY=1 refuses after greeting")
    func ownerAppOverTheWireLiveAndForcedReadOnly() async throws {
        // Part A: ordinary owner run (empty environment) on U1234567.
        do {
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a223-live")
            defer { try? FileManager.default.removeItem(at: root) }
            let day = scenario(for: Self.liveAccount)
            let clock = SampleDayClock(startDate: day.moment)
            let gateway = MockGateway(day, clock: clock, timing: .immediate, limits: .none)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            try await DiskStore(rootDirectory: root).saveGatewayChoice(
                GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
            )
            let writer = LogWriter(rootDirectory: root, limits: LogLimits(longestWait: .seconds(60)))
            let app = makeApp(root: root, clock: clock, words: [:], log: writer)
            await app.bootstrapWorkspace()
            var failure: (any Error)?
            do {
                let store = try #require(app.store)
                await comes("connected to live U1234567") { store.connectionState.isConnected }
                #expect(store.shownAccount == Self.liveAccount && store.shownAccount?.mode == .live)
                #expect(store.toolbarStatus.account == Self.liveAccount && store.toolbarStatus.accountModeBadgeText == "LIVE")
                await comes("positions and orders arrive") { !store.effectivePositions.isEmpty && !store.effectiveOpenOrders.isEmpty }
                #expect(store.effectivePositions.allSatisfy { $0.accountId == Self.liveAccount })
                #expect(store.effectiveOpenOrders.allSatisfy { $0.accountId == Self.liveAccount })

                // Settings > Connection shows the account as LIVE.
                let settingsModel = SettingsViewModel(store: store)
                settingsModel.choosePane(.connection)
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

                // Order review says LIVE and uses review.action.confirmLive, and sending works.
                #expect(store.openOrderTicket(symbol: "AAPL", side: .buy))
                var ticket = try #require(store.orderTicket())
                ticket.type("1", in: .size)
                _ = ticket.commit(.size)
                ticket.type("200", in: .limitPrice)
                _ = ticket.commit(.limitPrice)
                #expect(store.openReview(of: ticket))
                let session = try #require(store.openedReview())
                await comes("preview ready") { session.review.arming.previewPhase == .ready }
                #expect(session.review.isLive && session.review.footer.isLive)
                #expect(session.review.warnings.contains {
                    $0.id == "live" && $0.mustTick && $0.text == store.localizer.string("review.fact.live")
                })
                #expect(session.review.footer.confirmTitle == store.localizer.string("review.action.confirmLive"))
                await comesToConfirm(session)
                await session.confirm()
                await comes("live order sent over the wire") {
                    await gateway.requests(named: "PlaceOrderRequest").contains { $0.group("order")?.flag("whatIf") != true }
                }
                await store.closeOrderWindow()

                // Pictures: toolbar and Settings > Connection of a live account in EN dark/light and ZH light/dark.
                let outDir = picturesDir
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                store.noticeDesk.hasTipped = true
                if let vis = store.noticeDesk.queue.visible { store.endNotice(vis.id) }
                let winCtrl = MainWindowController(store: store, createLiveWindow: false)
                winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                for (code, language) in [("en", AppLanguageChoice.english), ("zh", AppLanguageChoice.simplifiedChinese)] {
                    try await store.setLanguage(language)
                    store.closeAuxiliaryWindow("settings")
                    winCtrl.syncFromStore()
                    winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
                    _ = try OffscreenRenderer.renderLightAndDark(
                        view: winCtrl.workspaceRootView, size: KeelMetrics.windowDefaultSize, scale: 2,
                        to: outDir, name: "a223-live-toolbar-\(code)"
                    )
                    store.openSettings(pane: .connection)
                    winCtrl.syncFromStore()
                    winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
                    _ = try OffscreenRenderer.renderLightAndDark(
                        view: winCtrl.workspaceRootView, size: KeelMetrics.windowDefaultSize, scale: 2,
                        to: outDir, name: "a223-live-settings-\(code)"
                    )
                }
                store.closeAuxiliaryWindow("settings")
                await winCtrl.shutdown()

                // Log records broker == .live once connected to live account.
                writer.writeWhatWaits()
                let reader = LogReader(rootDirectory: root)
                let shownLines = reader.lines(kind: .gateway, event: "account-shown")
                #expect(!shownLines.isEmpty && shownLines.last?.broker == .live, "\(shownLines.map(\.broker))")
            } catch {
                failure = error
            }
            await app.performGracefulQuit()
            writer.end(why: "test")
            await listener.end()
            #expect(await gateway.wireFaults == [])
            await gateway.shutDown()
            if let failure { throw failure }
        }

        // Part B: same app started with KEEL_READ_ONLY=1 on U1234567: refused, nothing but the greeting.
        do {
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a223-forced")
            defer { try? FileManager.default.removeItem(at: root) }
            let day = scenario(for: Self.liveAccount)
            let clock = SampleDayClock(startDate: day.moment)
            let gateway = MockGateway(day, clock: clock, timing: .immediate, limits: .none)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            try await DiskStore(rootDirectory: root).saveGatewayChoice(
                GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
            )
            let app = makeApp(root: root, clock: clock, words: ["KEEL_READ_ONLY": "1"])
            await app.bootstrapWorkspace()
            var failure: (any Error)?
            do {
                let store = try #require(app.store)
                await comes("refused as notPaper") { store.firstConnection == .refused(.gatewayProblem(.notPaper)) }
                #expect(!store.connectionState.isConnected)
                #expect(store.firstConnectionSentence == store.localizer.string("gateway.problem.notPaper"))
                #expect(store.notice?.text == store.localizer.string("notice.connection.why.notPaper"))
                #expect(await gateway.requests.map(\.message.name) == ["StartApiRequest"])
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

    // MARK: - Two runs on one folder: paper then live

    @Test("Two runs on one folder: paper DU1234567 then live U1234567 share lists, price alerts and candles while positions, orders, history and notices stay apart")
    func twoRunsOnOneFolderPaperThenLive() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a223-two-runs")
        defer { try? FileManager.default.removeItem(at: root) }

        let paperNoticeId = "a223-paper-order-notice"
        let sharedNoticeId = "a223-shared-price-notice"
        let watchlistName = "A223 Shared Watch"
        let aapl = try Contract.stock("AAPL")
        let nvda = try Contract.stock("NVDA")
        var priceAlertId = ""
        var positionAlertId = ""
        var paperBarDates: [TradeDate] = []

        // Run 1: paper account DU1234567.
        do {
            let day = scenario(for: Self.paperAccount, distinctLiveHoldings: false)
            let clock = SampleDayClock(startDate: day.moment)
            let gateway = MockGateway(day, clock: clock, timing: .immediate, limits: .none)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            try await DiskStore(rootDirectory: root).saveGatewayChoice(
                GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: true)
            )
            let app = makeApp(root: root, clock: clock, words: [:])
            await app.bootstrapWorkspace()
            var failure: (any Error)?
            do {
                let store = try #require(app.store)
                await comes("paper connected with positions and orders") {
                    store.connectionState.isConnected && store.shownAccount == Self.paperAccount
                        && !store.effectivePositions.isEmpty && !store.effectiveOpenOrders.isEmpty
                }
                #expect(store.effectivePositions.contains { $0.contract.symbol == "NVDA" })
                #expect(store.effectiveOpenOrders.contains { $0.contract.symbol == "AAPL" })

                // Shared watchlist
                _ = try await store.watchlistStore.createList(name: watchlistName, symbols: ["AAPL", "TSLA"])

                // Shared price alert + per-account position alert
                priceAlertId = try await store.saveAlert(
                    subject: .symbol(nvda),
                    condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(900)]),
                    repeatRule: .everyTime,
                    hours: .preMarketToAfterHours,
                    note: "",
                    context: AlertSubjectContext(subject: .symbol(nvda))
                ).id
                let heldNVDA = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
                positionAlertId = try await store.saveAlert(
                    subject: .stockPosition(heldNVDA),
                    condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(90_000)]),
                    repeatRule: .everyTime,
                    hours: .preMarketToAfterHours,
                    note: "",
                    context: AlertSubjectContext(subject: .stockPosition(heldNVDA))
                ).id

                // Shared candles cached on disk for AAPL
                store.market.setNeeds([.bars(aapl, interval: .day1, extendedHours: false, live: false, count: 60)], for: .tradeChart)
                await comes("AAPL daily candles loaded") {
                    (store.market.bars(aapl, interval: .day1).value?.count ?? 0) >= 20
                }
                await store.market.settled()
                let disk = try DiskStore(rootDirectory: root, clock: clock)
                let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
                let series = CandleSeriesID(contract: aapl, interval: .day1, extendedHours: false)
                await comes("AAPL candles cached on disk") {
                    ((try? await candles.days(series, count: 60).count) ?? 0) > 0
                }
                paperBarDates = try await candles.days(series, count: 60).map(\.tradeDate)
                await candles.close()
                #expect(!paperBarDates.isEmpty)

                // Per-account trade history imported for DU1234567
                let statement = StatementWriter(
                    account: Self.paperAccount.text,
                    period: "January 1, 2026 - December 3, 2026",
                    generated: "2026-12-04, 08:00:00 EST",
                    rows: [StatementWriter.Row(symbol: "NVDA", time: "2026-11-10, 10:00:00", quantity: "10", price: "170", commission: "-1", profit: "0", code: "O")]
                )
                #expect(await store.tradeHistory.importStatement(statement.data))
                #expect(store.tradeHistory.content.trades.count == 1)

                // Per-account notice vs shared notice
                let paperNotice = NotificationItem(id: paperNoticeId, timestamp: clock.now, kind: .order, symbol: "NVDA", title: "Paper order notice", body: "Paper only")
                let sharedNotice = NotificationItem(id: sharedNoticeId, timestamp: clock.now, kind: .priceAlert, symbol: "NVDA", title: "Shared price alert", body: "NVDA moved")
                try await store.notificationStore.append(paperNotice, of: .account(Self.paperAccount), asOf: clock.now)
                try await store.notificationStore.append(sharedNotice, of: .everyone, asOf: clock.now)
                await store.refreshNotificationsAndUndoState()
                #expect(store.notificationEntries.contains { $0.id == paperNoticeId })
                #expect(store.notificationEntries.contains { $0.id == sharedNoticeId })
            } catch {
                failure = error
            }
            await app.performGracefulQuit()
            await listener.end()
            #expect(await gateway.wireFaults == [])
            await gateway.shutDown()
            if let failure { throw failure }
        }

        // Run 2: live account U1234567 on the exact same folder.
        do {
            let day = scenario(for: Self.liveAccount, distinctLiveHoldings: true)
            let clock = SampleDayClock(startDate: day.moment)
            let gateway = MockGateway(day, clock: clock, timing: .immediate, limits: .none)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            try await DiskStore(rootDirectory: root).saveGatewayChoice(
                GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: true)
            )
            let app = makeApp(root: root, clock: clock, words: [:])
            await app.bootstrapWorkspace()
            var failure: (any Error)?
            do {
                let store = try #require(app.store)
                await comes("live connected with its own positions and orders") {
                    store.connectionState.isConnected && store.shownAccount == Self.liveAccount
                        && !store.effectivePositions.isEmpty && !store.effectiveOpenOrders.isEmpty
                }
                #expect(store.shownAccount?.mode == .live)

                // Shared: watchlists, symbol price alerts, candles, and shared notices are the same.
                let list = try #require(store.watchlists.first { $0.name == watchlistName })
                #expect(list.symbols == ["AAPL", "TSLA"])
                #expect(store.alertEngineState.rules.contains { $0.id == priceAlertId })
                let disk = try DiskStore(rootDirectory: root, clock: clock)
                let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
                let series = CandleSeriesID(contract: aapl, interval: .day1, extendedHours: false)
                let liveBarDates = try await candles.days(series, count: 60).map(\.tradeDate)
                await candles.close()
                #expect(liveBarDates == paperBarDates)
                #expect(store.notificationEntries.contains { $0.id == sharedNoticeId })

                // Apart: positions, orders, position alerts, trade history, and account notices belong only to live U1234567.
                #expect(store.effectivePositions.map(\.contract.symbol) == ["TSLA"])
                #expect(store.effectivePositions.allSatisfy { $0.accountId == Self.liveAccount })
                #expect(store.effectiveOpenOrders.map(\.contract.symbol) == ["TSLA"])
                #expect(store.effectiveOpenOrders.allSatisfy { $0.accountId == Self.liveAccount })
                #expect(!store.alertEngineState.rules.contains { $0.id == positionAlertId })
                #expect(store.tradeHistory.content.trades.isEmpty)
                #expect(store.tradeHistory.accounts.contains(Self.paperAccount))
                #expect(!store.notificationEntries.contains { $0.id == paperNoticeId })
                #expect(store.notificationEntries.allSatisfy { $0.owner == .everyone || $0.owner == .account(Self.liveAccount) })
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
}
