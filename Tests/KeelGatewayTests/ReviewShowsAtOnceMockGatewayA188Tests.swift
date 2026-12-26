import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import ObjectiveC
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage
@testable import KeelUI

/// A188 (Items 13 & Third Addition): Real window over loopback socket against `MockGateway` with prices still
/// (`data off` = code 2103, and `quiet` = no new prices): reads the words on screen and what the gateway received.
@Suite("A188: reviews and cancel alerts over MockGateway with still prices", .serialized, .timeLimit(.minutes(8)))
@MainActor
struct ReviewShowsAtOnceMockGatewayA188Tests {
    /// Marks offscreen windows visible to AppKit without ever ordering any window onto the owner's screen (Rule 15).
    private static let silentWindowStage: Void = {
        let selector = #selector(NSWindow.order(_:relativeTo:))
        if let method = class_getInstanceMethod(NSWindow.self, selector) {
            let block: @convention(block) (NSWindow, Int, Int) -> Void = { _, _, _ in }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }()

    private static func setWindowVisibleFlag(_ window: NSWindow, visible: Bool) {
        let selector = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(type(of: window), selector) else { return }
        typealias Fn = @convention(c) (NSWindow, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(window, selector, visible)
    }

    private func requireComes(
        _ what: String,
        timeout: Duration = .seconds(30),
        _ isTrue: () async -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let end = ContinuousClock.now + timeout
        while await !isTrue() {
            if ContinuousClock.now >= end {
                try #require(Bool(false), "It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    enum StillMode: String, CaseIterable, Sendable {
        case dataOff
        case quiet
    }

    private func opensMockApp(
        seedExtraOptions: Bool = false,
        _ work: @MainActor (KeelStore, MainWindowController, MockGateway, NSWindow) async throws -> Void
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        _ = Self.silentWindowStage
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a188-mock")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        var day = WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41)

        if seedExtraOptions,
           let aapl = day.instrument("AAPL"),
           let chain = day.chain(ofUnderlying: aapl.id),
           let expiry = chain.expirations.first,
           let strikes = chain.strikes[expiry],
           let highStrike = strikes.last(where: { $0 >= aapl.quote.last + 25 }) ?? strikes.last,
           let opt = day.option("AAPL", expiry, highStrike, isCall: true, at: start.shown) {
            day.instruments[opt.id]?.quote.bid = nil
            day.instruments[opt.id]?.quote.ask = 0.05
            day.instruments[opt.id]?.quote.last = 0.05
            day.positions.append(WirePosition(conId: opt.id, quantity: 3, averageCost: 5))
        }

        let gateway = MockGateway(day, clock: Rehearsal.clock(from: start), timing: .recorded)
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
        )
        let words = [
            "KEEL_HAND": "/hand",
            "KEEL_TEST_REHEARSAL": "\(listener.port) orders",
            "KEEL_TEST_CLOCK": Rehearsal.word(for: start)
        ]
        let app = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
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
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        let controller = MainWindowController(store: store, createLiveWindow: true)
        let window = try #require(controller.window)
        Self.setWindowVisibleFlag(window, visible: true)
        window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
        window.contentView?.layoutSubtreeIfNeeded()

        try await requireComes("connected with positions, orders, and initial quotes") {
            store.connectionState.isConnected
                && store.effectivePositions.count >= 10
                && store.liveOpenOrders.count >= 4
                && store.equityOrIndexContract(forSymbol: "NVDA").flatMap { store.quote(for: $0)?.last } != nil
                && store.equityOrIndexContract(forSymbol: "SPY").flatMap { store.quote(for: $0)?.last } != nil
                && store.equityOrIndexContract(forSymbol: "AAPL").flatMap { store.quote(for: $0)?.last } != nil
        }

        var failure: (any Error)?
        do {
            try await work(store, controller, gateway, window)
        } catch {
            failure = error
        }
        life.cancel()
        Self.setWindowVisibleFlag(window, visible: false)
        await controller.shutdown()
        window.contentView = nil
        window.close()
        await app.performGracefulQuit()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    private func stopPrices(_ mode: StillMode, on gateway: MockGateway, store: KeelStore) async {
        switch mode {
        case .dataOff:
            _ = await RehearsalCommands.run("data off", on: gateway)
            try? await Task.sleep(for: .milliseconds(250))
            await store.flushBrokerEvents(cycles: 3)
        case .quiet:
            _ = await RehearsalCommands.run("quiet", on: gateway)
            try? await Task.sleep(for: .milliseconds(250))
            await store.flushBrokerEvents(cycles: 3)
        }
    }

    private func resumePrices(_ mode: StillMode, on gateway: MockGateway, store: KeelStore) async {
        switch mode {
        case .dataOff:
            _ = await RehearsalCommands.run("data on", on: gateway)
        case .quiet:
            _ = await RehearsalCommands.run("lively", on: gateway)
        }
        try? await Task.sleep(for: .milliseconds(250))
        await store.flushBrokerEvents(cycles: 3)
    }

    private func screenTexts(of view: NSView) -> [String] {
        guard !view.isHidden else { return [] }
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop().map(\.text)
    }

    private func pressReturn(in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        window.sendEvent(event)
    }

    private func waitKeyAnswers(_ store: KeelStore) async {
        for _ in 0..<200 {
            if !store.keyAnswers.isAnswering { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func nonPreviewOrders(on gateway: MockGateway) async -> [WireMessage] {
        await gateway.requests(named: "PlaceOrderRequest").filter {
            $0.group("order")?.flag("whatIf") != true
        }
    }

    private func longOption(symbol: String, in store: KeelStore) throws -> Position {
        try #require(store.effectivePositions.first {
            $0.contract.symbol == symbol && $0.contract.kind == .option && $0.quantity > 0
        })
    }

    // MARK: - Failing-first Scenarios 1, 2, 3, 4 (data off AND quiet)

    @Test("Third-1 & 4: SPY Call: Do Not Exercise -> cancel -> prices stop -> Exercise: screen matches gateway (data off & quiet)", arguments: StillMode.allCases)
    func spyLapseThenExercise(_ mode: StillMode) async throws {
        try await opensMockApp { store, controller, gateway, window in
            let spyCall = try longOption(symbol: "SPY", in: store)
            // Jump SPY to 1100 first so exercising the SPY call is deep ITM!
            _ = await RehearsalCommands.run("price SPY 1100", on: gateway)
            try await requireComes("SPY jumped to 1100") {
                (store.equityOrIndexContract(forSymbol: "SPY").flatMap { store.quote(for: $0)?.last } ?? 0) >= 1000
            }
            // Wait until the option quote has settled too so bid does not exceed intrinsic under either still mode.
            try? await Task.sleep(for: .milliseconds(250))
            await store.flushBrokerEvents(cycles: 3)

            let sheet = controller.orderWindowSheetController
            #expect(await store.openExerciseReview(spyCall.contract, action: .lapse) == nil)
            try await requireComes("Lapse shown on screen") {
                self.screenTexts(of: sheet.view).contains { $0.contains("Do Not Exercise") || $0.contains("Let the Option Lapse") }
            }
            store.cancelReview()
            #expect(sheet.view.isHidden)

            await stopPrices(mode, on: gateway, store: store)

            #expect(await store.openExerciseReview(spyCall.contract, action: .exercise) == nil)
            let texts = screenTexts(of: sheet.view)
            #expect(texts.contains { $0.contains("Exercise Option") }, "\(mode): screen must show Exercise Option immediately; got \(texts.prefix(12))")
            #expect(!texts.contains { $0.contains("Do Not Exercise") || $0.contains("Let the Option Lapse") }, "\(mode): screen must not still say Lapse; got \(texts.prefix(12))")

            let session = try #require(store.openedReview())
            if mode == .quiet {
                #expect(session.review.warnings.filter(\.mustTick).isEmpty, "\(mode): SPY at 1100 Exercise must have 0 must-tick warnings: \(session.review.warnings)")
            } else {
                // Under data off (code 2103), any must-tick line (if present) is visible on screen; when none, Return sends directly.
                for w in session.review.warnings where w.mustTick && !w.isTicked { session.toggleWarning(w.id) }
            }

            try? await Task.sleep(for: .milliseconds(750))
            let before = await gateway.exercises.count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received SPY exercise") { await gateway.exercises.count == before + 1 }
            let received = try #require(await gateway.exercises.last)
            #expect(received.integer("exerciseAction") == 1, "\(mode): expected exerciseAction=1, got \(received)")
            #expect(received.integer("exerciseQuantity") == 5)
            #expect(received.group("contract")?.text("symbol") == "SPY")
        }
    }

    @Test("Third-2 & 4: NVDA Call Exercise -> cancel -> prices stop -> SPY Call Exercise (SPY=1100): screen shows SPY, Return sends SPY", arguments: StillMode.allCases)
    func nvdaExerciseThenSpyExercise(_ mode: StillMode) async throws {
        try await opensMockApp { store, controller, gateway, window in
            let nvdaCall = try longOption(symbol: "NVDA", in: store)
            let spyCall = try longOption(symbol: "SPY", in: store)
            _ = await RehearsalCommands.run("price SPY 1100", on: gateway)
            try await requireComes("SPY jumped to 1100") {
                (store.equityOrIndexContract(forSymbol: "SPY").flatMap { store.quote(for: $0)?.last } ?? 0) >= 1000
            }

            let sheet = controller.orderWindowSheetController
            #expect(await store.openExerciseReview(nvdaCall.contract, action: .exercise) == nil)
            try await requireComes("NVDA exercise shown on screen") {
                self.screenTexts(of: sheet.view).contains { $0.contains("NVDA") }
            }
            store.cancelReview()
            #expect(sheet.view.isHidden)

            await stopPrices(mode, on: gateway, store: store)

            #expect(await store.openExerciseReview(spyCall.contract, action: .exercise) == nil)
            let texts = screenTexts(of: sheet.view)
            #expect(texts.contains { $0.contains("SPY") }, "\(mode): screen must show SPY immediately; got \(texts.prefix(14))")
            #expect(!texts.contains { $0.contains("NVDA") }, "\(mode): screen must not still show NVDA; got \(texts.prefix(14))")

            if let s = store.openedReview() {
                if mode == .quiet {
                    #expect(s.review.warnings.filter(\.mustTick).isEmpty, "quiet: SPY at 1100 Exercise must have 0 must-tick warnings: \(s.review.warnings)")
                } else {
                    for w in s.review.warnings where w.mustTick && !w.isTicked { s.toggleWarning(w.id) }
                }
            }

            try? await Task.sleep(for: .milliseconds(750))
            let before = await gateway.exercises.count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received SPY exercise") { await gateway.exercises.count == before + 1 }
            let received = try #require(await gateway.exercises.last)
            #expect(received.integer("exerciseAction") == 1)
            #expect(received.integer("exerciseQuantity") == 5)
            #expect(received.group("contract")?.text("symbol") == "SPY")
        }
    }

    @Test("Third-3 & 4: First review ever (no review before) with prices stopped: not blank; deep ITM Return sends only what is shown", arguments: StillMode.allCases)
    func firstReviewEverNotBlankUnderStillPrices(_ mode: StillMode) async throws {
        try await opensMockApp { store, controller, gateway, window in
            let spyCall = try longOption(symbol: "SPY", in: store)
            _ = await RehearsalCommands.run("price SPY 1100", on: gateway)
            try await requireComes("SPY jumped to 1100") {
                (store.equityOrIndexContract(forSymbol: "SPY").flatMap { store.quote(for: $0)?.last } ?? 0) >= 1000
            }
            await stopPrices(mode, on: gateway, store: store)

            let sheet = controller.orderWindowSheetController
            #expect(await store.openExerciseReview(spyCall.contract, action: .exercise) == nil)
            let texts = screenTexts(of: sheet.view)
            #expect(!sheet.view.isHidden, "\(mode): sheet must be visible")
            #expect(texts.contains { $0.contains("Exercise Option") } && texts.contains { $0.contains("SPY") },
                    "\(mode): first-ever exercise sheet must not be blank; got \(texts.prefix(12))")

            if let s = store.openedReview() {
                if mode == .quiet {
                    #expect(s.review.warnings.filter(\.mustTick).isEmpty, "quiet: SPY at 1100 Exercise must have 0 must-tick warnings: \(s.review.warnings)")
                } else {
                    for w in s.review.warnings where w.mustTick && !w.isTicked { s.toggleWarning(w.id) }
                }
            }
            try? await Task.sleep(for: .milliseconds(750))
            let before = await gateway.exercises.count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received SPY exercise") { await gateway.exercises.count == before + 1 }
            let received = try #require(await gateway.exercises.last)
            #expect(received.integer("exerciseAction") == 1 && received.integer("exerciseQuantity") == 5)
            #expect(received.group("contract")?.text("symbol") == "SPY")
        }
    }

    @Test("13: Exercise -> Cancel -> Lapse -> Return (far OTM zero-bid option): screen shows Lapse and gateway receives exerciseAction=2")
    func exerciseThenLapseOverStillMockGateway() async throws {
        try await opensMockApp(seedExtraOptions: true) { store, controller, gateway, window in
            let aaplCall = try longOption(symbol: "AAPL", in: store)
            let sheet = controller.orderWindowSheetController

            #expect(await store.openExerciseReview(aaplCall.contract, action: .exercise) == nil)
            try await requireComes("Exercise shown") {
                self.screenTexts(of: sheet.view).contains { $0.contains("Exercise Option") }
            }
            store.cancelReview()

            await stopPrices(.quiet, on: gateway, store: store)

            #expect(await store.openExerciseReview(aaplCall.contract, action: .lapse) == nil)
            let texts = screenTexts(of: sheet.view)
            #expect(texts.contains { $0.contains("Let the Option Lapse") }, "Screen must show Let the Option Lapse immediately; got \(texts.prefix(12))")
            #expect(!texts.contains { $0.contains("Exercise Option") })

            let session = try #require(store.openedReview())
            #expect(session.review.warnings.filter(\.mustTick).isEmpty, "Far OTM zero-bid Lapse must have 0 must-tick warnings: \(session.review.warnings)")
            try? await Task.sleep(for: .milliseconds(750))
            let before = await gateway.exercises.count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received lapse") { await gateway.exercises.count == before + 1 }
            let received = try #require(await gateway.exercises.last)
            #expect(received.integer("exerciseAction") == 2)
            #expect(received.integer("exerciseQuantity") == 3)
        }
    }

    // MARK: - Tried-and-right regression tests: Close, Change, New Order & Turning Round, Combo, Cancel Order & Cancel All

    @Test("Third-right: Close (TSM->QQQ, exercise->QQQ), Change (AAPL->AMD, exercise->AMD), New Order & Turning Round, Combo, Cancel Order & Cancel All")
    func closeChangeOrderReverseComboAndCancelAlertsOverStillMockGateway() async throws {
        try await opensMockApp { store, controller, gateway, window in
            let sheet = controller.orderWindowSheetController
            let nvdaCall = try longOption(symbol: "NVDA", in: store)
            let tsm = try #require(store.equityOrIndexContract(forSymbol: "TSM"))
            let qqq = try #require(store.equityOrIndexContract(forSymbol: "QQQ"))
            let aapl = try #require(store.equityOrIndexContract(forSymbol: "AAPL"))

            await stopPrices(.quiet, on: gateway, store: store)

            // 1. Close: TSM then QQQ, exercise then QQQ -> screen shows QQQ, Return sends SELL QQQ.
            #expect(await store.openClosingReview(contractId: tsm.id))
            #expect(screenTexts(of: sheet.view).contains { $0.contains("TSM") })
            store.cancelReview()

            #expect(await store.openExerciseReview(nvdaCall.contract, action: .exercise) == nil)
            store.cancelReview()

            #expect(await store.openClosingReview(contractId: qqq.id))
            let closeTexts = screenTexts(of: sheet.view)
            #expect(closeTexts.contains { $0.contains("Close Position") } && closeTexts.contains { $0.contains("QQQ") },
                    "Close QQQ must show on screen; got \(closeTexts.prefix(14))")
            #expect(!closeTexts.contains { $0.contains("TSM") || $0.contains("NVDA") })
            try await requireComes("close preview ready") { store.openedReview()?.review.arming.previewPhase == .ready }
            if let s = store.openedReview() { for w in s.review.warnings where w.mustTick && !w.isTicked { s.toggleWarning(w.id) } }
            try? await Task.sleep(for: .milliseconds(750))
            let beforeClose = await nonPreviewOrders(on: gateway).count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received QQQ close") { await nonPreviewOrders(on: gateway).count == beforeClose + 1 }
            let sentClose = try #require(await nonPreviewOrders(on: gateway).last)
            #expect(sentClose.group("contract")?.text("symbol") == "QQQ" && sentClose.group("order")?.text("action") == "SELL")

            // 2. Change: AAPL then AMD, exercise then AMD (straight into review with kept change).
            let aaplOrd = try #require(store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && $0.status.isWorking })
            let amdOrd = try #require(store.liveOpenOrders.first { $0.contract.symbol == "AMD" && $0.status.isWorking })
            let newAapl = (aaplOrd.limitPrice ?? 230) + 1.0
            let newAmd = (amdOrd.limitPrice ?? 120) + 1.0
            store.portfolioState.pendingModificationsByOrderId[aaplOrd.id] = PortfolioPendingOrderModification.make(
                orderId: aaplOrd.id, patch: BrokerOrderPatch(limitPrice: newAapl), isOption: false, localizer: store.localizer
            )
            #expect(await store.openOrderChange(id: aaplOrd.id))
            #expect(screenTexts(of: sheet.view).contains { $0.contains("AAPL") })
            store.cancelReview()

            #expect(await store.openExerciseReview(nvdaCall.contract, action: .exercise) == nil)
            store.cancelReview()

            store.portfolioState.pendingModificationsByOrderId[amdOrd.id] = PortfolioPendingOrderModification.make(
                orderId: amdOrd.id, patch: BrokerOrderPatch(limitPrice: newAmd), isOption: false, localizer: store.localizer
            )
            #expect(await store.openOrderChange(id: amdOrd.id))
            let changeTexts = screenTexts(of: sheet.view)
            #expect(changeTexts.contains { $0.contains("Review Change") } && changeTexts.contains { $0.contains("AMD") },
                    "Change AMD must show on screen; got \(changeTexts.prefix(14))")
            #expect(!changeTexts.contains { $0.contains("AAPL") || $0.contains("NVDA") })
            try await requireComes("change preview ready") { store.openedReview()?.review.arming.previewPhase == .ready }
            if let s = store.openedReview() { for w in s.review.warnings where w.mustTick && !w.isTicked { s.toggleWarning(w.id) } }
            try? await Task.sleep(for: .milliseconds(750))
            let beforeChange = await nonPreviewOrders(on: gateway).count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received AMD change") { await nonPreviewOrders(on: gateway).count == beforeChange + 1 }
            let sentChange = try #require(await nonPreviewOrders(on: gateway).last)
            #expect(sentChange.group("contract")?.text("symbol") == "AMD" && sentChange.group("order")?.real("lmtPrice") == newAmd)

            // 3. New order and turning a position round (selling 400 AAPL while holding 300 AAPL) after an exercise.
            #expect(await store.openExerciseReview(nvdaCall.contract, action: .exercise) == nil)
            store.cancelReview()

            let aaplLast = store.quote(for: aapl)?.last ?? 220
            let reverseDraft = OrderDraft(
                contract: aapl, side: .sell, orderType: "LMT", quantity: 400,
                limitPrice: (aaplLast * 1.01).rounded(), tif: .day, isTouched: true
            )
            #expect(await store.openOrderTicket(draft: reverseDraft, reviews: true))
            let revTexts = screenTexts(of: sheet.view)
            #expect(revTexts.contains { $0.contains("Review Order") } && revTexts.contains { $0.contains("AAPL") },
                    "Reverse AAPL review must show on screen; got \(revTexts.prefix(14))")
            try await requireComes("reverse preview ready") { store.openedReview()?.review.arming.previewPhase == .ready }
            let revSession = try #require(store.openedReview())
            let mustTicks = revSession.review.warnings.filter(\.mustTick)
            #expect(mustTicks.count >= 1, "Turning position round must require ticking warning(s)")
            try? await Task.sleep(for: .milliseconds(750))
            let beforeRev = await nonPreviewOrders(on: gateway).count
            // Return before ticking sends nothing.
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            #expect(await nonPreviewOrders(on: gateway).count == beforeRev, "Return before ticking reverse warnings must send nothing")
            for w in mustTicks { revSession.toggleWarning(w.id) }
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received reverse AAPL order") { await nonPreviewOrders(on: gateway).count == beforeRev + 1 }
            let sentRev = try #require(await nonPreviewOrders(on: gateway).last)
            #expect(sentRev.group("contract")?.text("symbol") == "AAPL" && sentRev.group("order")?.text("action") == "SELL")

            // 4. Combination: exercise then bull call spread (quiet); under data off Review button is dimmed.
            #expect(await store.openExerciseReview(nvdaCall.contract, action: .exercise) == nil)
            store.cancelReview()

            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            let oc = controller.tradePageViewController.optionChainViewController
            await oc.ensureChainLoaded()
            oc.syncFromStore()
            try await requireComes("option chain loaded") {
                !oc.viewModel.environment.expirations.isEmpty && !oc.viewModel.environment.chains.isEmpty
            }
            #expect(await oc.applyStrategyTemplate(.bullCallSpread))
            try await requireComes("bull call spread priced") {
                oc.syncFromStore()
                return oc.viewModel.builder.legRows.count == 2 && oc.viewModel.builder.reviewDisabledReason == nil
            }
            // Under quiet (prices still), open combo review after exercise and send it with Return.
            #expect(await oc.openComboReviewFromBuilder())
            let comboTexts = screenTexts(of: sheet.view)
            #expect(comboTexts.contains { $0.contains("Review Combo") }, "Combo review must show; got \(comboTexts.prefix(14))")
            try await requireComes("combo preview ready") { store.openedReview()?.review.arming.previewPhase == .ready }
            if let s = store.openedReview() { for w in s.review.warnings where w.mustTick && !w.isTicked { s.toggleWarning(w.id) } }
            try? await Task.sleep(for: .milliseconds(750))
            let beforeCombo = await nonPreviewOrders(on: gateway).count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            try await requireComes("gateway received combo order") { await nonPreviewOrders(on: gateway).count == beforeCombo + 1 }
            let sentCombo = try #require(await nonPreviewOrders(on: gateway).last)
            #expect(sentCombo.group("contract")?.text("secType") == "BAG")

            // Under data off (2103), combination Review button is dimmed (Third Addition).
            #expect(await oc.applyStrategyTemplate(.bullCallSpread))
            await stopPrices(.dataOff, on: gateway, store: store)
            oc.syncFromStore()
            #expect(oc.viewModel.builder.reviewDisabledReason != nil, "Under data off, combo Review button must be dimmed")
            await resumePrices(.dataOff, on: gateway, store: store)

            // 5. Cancel Order alert: AAPL then META (including Safeguard B when alert view is frozen on AAPL); Return cancels nothing; button cancels META.
            let metaOrd = try #require(store.liveOpenOrders.first { $0.contract.symbol == "META" && $0.status.isWorking })
            #expect(store.askCancelOrder(id: aaplOrd.id))
            let alert1 = try #require(controller.questionForKeys)
            #expect(screenTexts(of: alert1).contains { $0.contains("AAPL") })

            // Freeze alert view on AAPL while store replaces with META -> Safeguard B sends 0 cancels and redraws META at once.
            controller.freezesConfirmationAlertOnceForTests = true
            #expect(store.askCancelOrder(id: metaOrd.id))
            let cancelsBeforeMismatch = await gateway.requests(named: "CancelOrderRequest").count
            let staleCancelBtn = try #require(alert1.buttonView(forId: "cancel"))
            #expect(staleCancelBtn.trigger())
            await waitKeyAnswers(store)
            try? await Task.sleep(for: .milliseconds(100))
            #expect(await gateway.requests(named: "CancelOrderRequest").count == cancelsBeforeMismatch, "Frozen AAPL alert click must not cancel META")

            let alert2 = try #require(controller.questionForKeys)
            let alert2Texts = screenTexts(of: alert2)
            #expect(alert2Texts.contains { $0.contains("META") } && !alert2Texts.contains { $0.contains("AAPL") })

            let cancelsBefore = await gateway.requests(named: "CancelOrderRequest").count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            #expect(store.overlays.confirmationAlert != nil, "Return must not dismiss Cancel Order alert")
            #expect(await gateway.requests(named: "CancelOrderRequest").count == cancelsBefore)

            let cancelBtn = try #require(alert2.buttonView(forId: "cancel"))
            #expect(cancelBtn.trigger())
            await waitKeyAnswers(store)
            try await requireComes("gateway received cancel for META") {
                await gateway.requests(named: "CancelOrderRequest").count == cancelsBefore + 1
            }
            let sentCancel = try #require(await gateway.requests(named: "CancelOrderRequest").last)
            #expect(sentCancel.integer("orderId") == metaOrd.orderId)

            // 6. Cancel All alert: Return cancels nothing and alert stays; Cancel All button cancels working Keel orders.
            #expect(store.askCancelAllOrders())
            let allAlert = try #require(controller.questionForKeys)
            #expect(screenTexts(of: allAlert).contains { $0.contains("Cancel") })
            let cancelsBeforeAll = await gateway.requests(named: "CancelOrderRequest").count
            let globalBeforeAll = await gateway.requests(named: "GlobalCancelRequest").count
            try pressReturn(in: window)
            await waitKeyAnswers(store)
            #expect(store.overlays.confirmationAlert != nil, "Return must not dismiss Cancel All alert")
            #expect(await gateway.requests(named: "CancelOrderRequest").count == cancelsBeforeAll)
            #expect(await gateway.requests(named: "GlobalCancelRequest").count == globalBeforeAll)

            let cancelAllBtn = try #require(allAlert.buttonView(forId: "cancelAll"))
            #expect(cancelAllBtn.trigger())
            await waitKeyAnswers(store)
            try await requireComes("gateway received cancel-all request") {
                let globalNow = await gateway.requests(named: "GlobalCancelRequest").count
                let singleNow = await gateway.requests(named: "CancelOrderRequest").count
                return globalNow > globalBeforeAll || singleNow > cancelsBeforeAll
            }
        }
    }
}
