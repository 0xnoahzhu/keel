import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("KeelCore T15 — KeelStore, Portfolio Default Launch, CommandRouter, Escape Stack, Market Strip, Replay, and Silent Effects")
struct KeelStoreAndReplayTests {

    private func easternDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int = 0
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TradeDate.easternTimeZone
        var comps = DateComponents()
        comps.timeZone = TradeDate.easternTimeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return try #require(calendar.date(from: comps))
    }

    // MARK: - 1. Portfolio Default Launch Page & Bare Toolbar Chrome

    @Test("KeelStore defaults to Portfolio launch page with bare DU0000000 PAPER toolbar status and honors launch-page settings")
    @MainActor
    func portfolioDefaultLaunchPageAndToolbarStatus() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try await store.start()

        // FEATURE-SPEC §2 & §8: Portfolio is the mandatory default launch page.
        #expect(store.activePage == .portfolio)
        #expect(store.settings.launchPage == .portfolio)

        let toolbar = store.toolbarStatus
        #expect(toolbar.pageTitle == "Portfolio")
        #expect(toolbar.account == "DU0000000")
        #expect(toolbar.account?.mode == .paper)
        #expect(toolbar.accountModeBadgeText == "DEMO")
        #expect(toolbar.sessionStatusText == "Regular hours, closes 4:00 PM ET")
        #expect(toolbar.showBackToTodayButton == false)
        #expect(toolbar.hasAlwaysOnConnectionIndicator == false)
        #expect(toolbar.hasToolbarSettingsButton == false)
        #expect(store.connectionBanner == nil)
        #expect(store.livePositions.count == 8)
        #expect(store.liveOpenOrders.count == 4)

        // Switching launch preference to `lastPage` and visiting `Charts` opens `Charts` on next launch.
        try await store.setLaunchPage(.lastPage)
        await store.navigate(to: .charts)
        await store.shutdown()

        let (reloadedStore, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            rootDirectory: rootURL,
            initialPIN: nil
        )
        try await reloadedStore.start()
        #expect(reloadedStore.activePage == .charts)
        await reloadedStore.shutdown()
    }

    // MARK: - 2. Menu Bar Model, Shortcut Matching (⌃⌘S, ⇧⌘L, etc.), Typing Guard, & Lock Routing

    @Test("CommandRouter KG.menus & KG.match dispatch every shortcut including ⌃⌘S sidebar, ⇧⌘L theme, typing guard, and ⌘L lock")
    @MainActor
    func fullMenuModelShortcutDispatchAndLockRouting() async throws {
        let clock = TestClock()
        let soundSpy = SilentSoundOutput()
        let notifierSpy = SilentUserNotifier()
        let effects = SystemEffects.silent(sound: soundSpy, notifier: notifierSpy)
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock, effects: effects)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try await store.start()

        let menus = store.menus()
        #expect(menus.map(\.id) == [.keel, .file, .edit, .view, .trade, .window, .help, .simulate])

        // Every CommandId in menus is unique, and every shortcut in menus is unique and round-trips through CommandRouter.match.
        let flat = CommandRouter.flatCommands(in: menus)
        let ids = flat.map(\.item.id)
        #expect(Set(ids).count == ids.count)
        // The account follows the login of IB Gateway: no command chooses one.
        #expect(!flat.contains { $0.item.title.contains("Account") }, "\(flat.map(\.item.title))")

        var seenShortcuts = Set<KeyShortcut>()
        for (_, item) in flat {
            if let shortcut = item.shortcut {
                #expect(seenShortcuts.insert(shortcut).inserted, "Duplicate shortcut \(shortcut.displayString)")
                if item.isActionableForShortcut {
                    let event = KeyInputEvent(key: shortcut.key, modifiers: shortcut.modifiers)
                    #expect(CommandRouter.match(event, in: menus) == item.id)
                }
            }
        }

        // Cheat sheet generator produces non-empty sections for Help › Keyboard Shortcuts (?).
        let cheatSheet = CommandRouter.shortcutCheatSheet(from: menus)
        #expect(cheatSheet.count >= 7)

        // Navigation shortcuts: ⌘2 Trade, ⌘3 Charts, ⇧⌘N Notifications, ⌘1 Portfolio.
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .digit(2), modifiers: [.command])) == .executedCommand(.trade))
        #expect(store.activePage == .trade)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("Y"), modifiers: [.shift, .command])) == .executedCommand(.details))
        #expect(store.settings.showTradeDetails == false)

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .digit(3), modifiers: [.command])) == .executedCommand(.charts))
        #expect(store.activePage == .charts)

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("N"), modifiers: [.shift, .command])) == .executedCommand(.notifications))
        #expect(store.activePage == .notifications)

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .digit(1), modifiers: [.command])) == .executedCommand(.portfolio))
        #expect(store.activePage == .portfolio)

        // List | Gallery (⌥⌘2, ⌥⌘1) and Quick Look (⌘Y).
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .digit(2), modifiers: [.option, .command])) == .executedCommand(.asGallery))
        #expect(store.navigation.portfolioDisplayMode == .gallery)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .digit(1), modifiers: [.option, .command])) == .executedCommand(.asList))
        #expect(store.navigation.portfolioDisplayMode == .list)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("Y"), modifiers: [.command])) == .executedCommand(.quickLook))
        #expect(store.overlays.isPeekOpen == true)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("Y"), modifiers: [.command])) == .executedCommand(.quickLook))
        #expect(store.overlays.isPeekOpen == false)

        // ⌃⌘S Sidebar toggle (FEATURE-SPEC §9.6).
        let sidebarShortcut = CommandRouter.find(.sidebar, in: store.menus())?.shortcut
        #expect(sidebarShortcut?.displayString == "\u{2303}\u{2318}S")
        #expect(store.settings.showSidebar == true)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("S"), modifiers: [.control, .command])) == .executedCommand(.sidebar))
        #expect(store.settings.showSidebar == false)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("S"), modifiers: [.control, .command])) == .executedCommand(.sidebar))
        #expect(store.settings.showSidebar == true)

        // ⇧⌘L Appearance theme toggle (Auto [dark] -> Light -> Dark -> Light) + ⌘Z Undo.
        let themeShortcut = CommandRouter.find(.switchTheme, in: store.menus())?.shortcut
        #expect(themeShortcut?.displayString == "\u{21E7}\u{2318}L")
        #expect(store.settings.theme == .auto)
        #expect(store.isResolvedLightAppearance == false)

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("L"), modifiers: [.shift, .command])) == .executedCommand(.switchTheme))
        #expect(store.settings.theme == .light)
        #expect(store.isResolvedLightAppearance == true)

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("L"), modifiers: [.shift, .command])) == .executedCommand(.switchTheme))
        #expect(store.settings.theme == .dark)
        #expect(store.isResolvedLightAppearance == false)

        // ⌘Z Undoes theme change while not typing; yields to text field while typing.
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("Z"), modifiers: [.command], isEditingText: true)) == .yieldedToTextInput)
        #expect(store.settings.theme == .dark)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("Z"), modifiers: [.command], isEditingText: false)) == .executedCommand(.undo))
        #expect(store.settings.theme == .light)

        // Single-key shortcuts (B, S, A, ?) are ignored while typing in a text field, and fire when not typing.
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("B"), isEditingText: true)) == .ignored)
        #expect(store.activeOrderDraft == nil)
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .slash, modifiers: [.shift], isEditingText: false)) == .executedCommand(.shortcuts))
        #expect(store.overlays.auxiliaryWindow?.id == "settings.shortcuts")
        _ = await store.handleEscape()

        // ⌘, opens Settings; ⌘K opens Command Palette.
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .comma, modifiers: [.command])) == .executedCommand(.settings))
        #expect(store.overlays.auxiliaryWindow?.id == "settings")
        _ = await store.handleEscape()

        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("K"), modifiers: [.command])) == .executedCommand(.search))
        #expect(store.overlays.popover?.id == "palette")

        // ⌘L locks immediately, closes transient popovers, disables non-Keel menus, swallows workspace shortcuts, and unlocks on 6th PIN char.
        #expect(await store.handleKeyEvent(KeyInputEvent(key: .letter("L"), modifiers: [.command])) == .executedCommand(.lock))
        #expect(store.isLocked == true)
        #expect(store.overlays.popover == nil)
        #expect(soundSpy.playedCues.contains(.lock))

        let lockedMenus = store.menus()
        #expect(lockedMenus.first(where: { $0.id == .keel })?.isEnabled == true)
        #expect(lockedMenus.filter { $0.id != .keel }.allSatisfy { !$0.isEnabled && $0.entries.isEmpty })
        // What is locked cannot be locked again; quitting stays possible.
        #expect(CommandRouter.find(.lock, in: lockedMenus)?.isEnabled == false && CommandRouter.find(.quit, in: lockedMenus)?.isEnabled == true)

        // Workspace shortcut ⌘2 is swallowed while locked.
        let swallowedNav = await store.handleKeyEvent(KeyInputEvent(key: .digit(2), modifiers: [.command]))
        #expect(swallowedNav == .handledByLock(.swallowed))
        #expect(store.activePage == .portfolio)

        // Typing 6-character PIN ("123456") unlocks on the 6th character without Return.
        for ch in ["1", "2", "3", "4", "5"] {
            let step = await store.handleKeyEvent(KeyInputEvent(key: .character(ch)))
            #expect(step == .handledByLock(.swallowed))
            #expect(store.isLocked == true)
        }
        let sixth = await store.handleKeyEvent(KeyInputEvent(key: .character("6")))
        #expect(sixth == .handledByLock(.unlocked))
        #expect(store.isLocked == false)
        #expect(soundSpy.playedCues.contains(.unlock))

        await store.shutdown()
    }

    // MARK: - 3. Complete Escape Priority Stack

    @Test("Escape priority stack backs out one rung at a time from tooltip through selection and respects lock barrier")
    @MainActor
    func escapePriorityStackOrderAndLockBarrier() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try await store.start()

        // Stack every layer simultaneously while live so each Escape press peels off strictly the innermost rung.
        store.setSelection(.position(id: "NVDA"))
        store.toggleQuickLook()
        store.setPeekMoreMenuOpen(true)
        store.setActiveTransientTool("chart.measure")
        store.setTextInputFocused(true)
        store.openSettings(pane: .trading)
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy, menuOrderType: .stop, quantity: 200))
        #expect(store.openOrderReview())
        #expect(store.askCancelAllOrders())
        store.togglePopover("notifications.bell")
        store.setOpenMenu(.view)
        store.presentTooltip(TooltipOverlay(text: "Help tag", anchor: OverlayAnchorRect(x: 10, y: 10, width: 40, height: 20)))

        // Rung 1: Tooltip
        #expect(await store.handleEscape() == .dismissedTooltip)
        #expect(store.overlays.tooltip == nil)
        #expect(store.overlays.openMenuId == .view)

        // Rung 2: Open menu
        #expect(await store.handleEscape() == .closedMenu)
        #expect(store.overlays.openMenuId == nil)

        // Re-open popover (opening menu earlier closed popover, as expected on macOS) and test Popover rung.
        store.togglePopover("notifications.bell")
        #expect(await store.handleEscape() == .closedPopover(id: "notifications.bell"))
        #expect(store.overlays.popover == nil)

        // Rung 4: Modal confirmation alert (Cancel All)
        #expect(await store.handleEscape() == .cancelledAlert)
        #expect(store.overlays.confirmationAlert == nil)

        // Rung 5: Lock barrier — locking preserves underlying Order Window, Settings, Peek, and Selection against Escape. The review of an
        // order ends with the lock (`A139`): nobody comes back to a Confirm that is ready to send; what was typed stays in the Order Window.
        #expect(await store.lockWorkspace())
        #expect(await store.handleEscape() == .blockedByLock)
        #expect(store.isOrderReviewOpen == false)
        #expect(store.activeOrderDraft?.quantity == 200)
        #expect(store.overlays.sheet?.id == "orderWindow")
        _ = await store.enterLockPINText("123456")
        #expect(store.isLocked == false)
        #expect(store.openOrderReview())

        // Rung 6: In-window Order Review cancels back to the Order Window form without discarding the draft.
        #expect(await store.handleEscape() == .cancelledOrderReview)
        #expect(store.isOrderReviewOpen == false)
        #expect(store.activeOrderDraft != nil)
        #expect(store.overlays.sheet?.id == "orderWindow")

        // Rung 7: Order Window sheet closes and parks the NVDA draft, in which something was changed (`A212`).
        var changed = try #require(store.activeOrderDraft)
        changed.quantity = 210
        store.updateOrderDraft(changed)
        #expect(await store.handleEscape() == .closedSheet(id: "orderWindow"))
        #expect(store.activeOrderDraft == nil)
        #expect(!store.parkedOrderDraftsByKey.isEmpty)

        // Start replay playback while Settings, Text Field, Transient Tool, Peek More, Peek, and Selection are still open
        // so Rungs 8, 9, and 10 prove they unwind ahead of Rung 11 (Replay Playback).
        store.startReplayPlayback()
        #expect(store.replayEngine.isPlaying == true)

        // Rung 8: Auxiliary Settings window
        #expect(await store.handleEscape() == .closedAuxiliaryWindow(id: "settings"))
        #expect(store.overlays.auxiliaryWindow == nil)
        #expect(store.replayEngine.isPlaying == true)

        // Rung 9: Focused text field blurs
        #expect(await store.handleEscape() == .blurredTextField)
        #expect(store.overlays.isTextInputFocused == false)

        // Rung 10: Active chart transient tool
        #expect(await store.handleEscape() == .clearedTransientTool(id: "chart.measure"))
        #expect(store.overlays.activeTransientToolId == nil)

        // Rung 11: Active replay playback pauses
        #expect(store.replayEngine.isPlaying == true)
        #expect(await store.handleEscape() == .stoppedReplayPlayback)
        #expect(store.replayEngine.isPlaying == false)

        // Rung 12: Peek More menu
        #expect(await store.handleEscape() == .closedPeekMoreMenu)
        #expect(store.overlays.isPeekMoreMenuOpen == false)
        #expect(store.overlays.isPeekOpen == true)

        // Rung 13: Peek panel itself
        #expect(await store.handleEscape() == .closedPeekPanel)
        #expect(store.overlays.isPeekOpen == false)

        // Rung 14: Selection
        #expect(await store.handleEscape() == .clearedSelection)
        #expect(store.selection == nil)

        // Rung 15: Nothing left open
        #expect(await store.handleEscape() == .none)

        await store.shutdown()
    }

    // MARK: - 4. Market Strip: Night ETF Proxies, Optional Mini-Charts, Inverse VIX Tone, & Drag Reorder

    @Test("MarketStripViewModel switches SPX/NDX/RUT to SPY/QQQ/IWM ETFs at night, marks VIX Closed & inverse red, and toggles mini-charts")
    @MainActor
    func marketStripNightProxiesMiniChartsAndInverseVIX() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try await store.start()

        // 1. Regular hours (Fri Dec 4 2026, 1:52 PM ET): SPX, NDX, RUT, VIX shown directly; mini-charts off by default.
        let rthStrip = store.marketStrip
        #expect(rthStrip.isVisible == true)
        #expect(rthStrip.session == .regular)
        #expect(rthStrip.showMiniCharts == false)
        #expect(rthStrip.items.map(\.baseSymbol) == ["SPX", "NDX", "RUT", "VIX"])
        #expect(rthStrip.items.map(\.displaySymbol) == ["SPX", "NDX", "RUT", "VIX"])
        #expect(rthStrip.items.allSatisfy { !$0.isProxyETF && !$0.isClosed && $0.miniChart == nil && $0.tag == nil })

        // Inverse VIX tone check: canonical VIX is rising (+3.10%), which means rising fear -> adverse (red, or green under ud-swap);
        // a falling VIX quote (13.50 vs 14.00) is favorable (green).
        let canonicalVix = try #require(rthStrip.items.first(where: { $0.baseSymbol == "VIX" }))
        #expect(canonicalVix.isInverse == true)
        #expect((canonicalVix.changePercent ?? 0) > 0)
        #expect(canonicalVix.isRising == true)
        #expect(canonicalVix.tone == .adverse)
        #expect(canonicalVix.colorRole == .red)
        #expect(canonicalVix.tooltip.contains("rising VIX means rising fear"))

        let vixContract = try #require(CanonicalMarket.contract(for: "VIX"))
        let fallingVixQuote = Quote(
            symbol: "VIX",
            last: 13.50,
            previousClose: 14.00,
            lastTradeTimestamp: clock.now
        )
        let fallingStrip = MarketStripViewModel.build(
            settings: store.settings,
            timestamp: clock.now,
            replayMoment: nil,
            instruments: ["VIX": MarketStripInstrument(contract: vixContract, quote: fallingVixQuote)]
        )
        let fallingVixItem = try #require(fallingStrip.items.first(where: { $0.baseSymbol == "VIX" }))
        #expect(fallingVixItem.isRising == false)
        #expect(fallingVixItem.tone == .favorable)
        #expect(fallingVixItem.colorRole == .green)

        let risingVixQuote = Quote(
            symbol: "VIX",
            last: 14.50,
            previousClose: 14.00,
            lastTradeTimestamp: clock.now
        )
        var swappedSettings = store.settings
        swappedSettings.riseAndFall = .redUp
        let swappedRisingStrip = MarketStripViewModel.build(
            settings: swappedSettings,
            timestamp: clock.now,
            replayMoment: nil,
            instruments: ["VIX": MarketStripInstrument(contract: vixContract, quote: risingVixQuote)]
        )
        #expect(swappedRisingStrip.items.first(where: { $0.baseSymbol == "VIX" })?.colorRole == .green)

        // 2. Enable optional mini-chart in Settings: SPX/NDX/RUT/VIX all get 36x14 sparklines during regular hours.
        try await store.setShowMarketStripMiniChart(true)
        await store.market.settled()
        let rthWithMini = store.marketStrip
        #expect(rthWithMini.showMiniCharts == true)
        #expect(rthWithMini.items.allSatisfy { $0.miniChart != nil && !($0.miniChart?.line.isEmpty ?? true) })

        // 3. Night / Overnight session (Thu Dec 3 10:30 PM ET -> Friday trade date Overnight):
        // SPX -> SPY (ETF), NDX -> QQQ (ETF), RUT -> IWM (ETF), VIX -> Closed (no mini-chart when closed!).
        let nightDate = try easternDate(year: 2_026, month: 12, day: 3, hour: 22, minute: 30)
        clock.setNow(nightDate)
        let nightStrip = store.marketStrip
        #expect(nightStrip.session == .overnight)
        #expect(nightStrip.items.map(\.baseSymbol) == ["SPX", "NDX", "RUT", "VIX"])
        #expect(nightStrip.items.map(\.displaySymbol) == ["SPY", "QQQ", "IWM", "VIX"])

        for (base, proxy) in [("SPX", "SPY"), ("NDX", "QQQ"), ("RUT", "IWM")] {
            let item = try #require(nightStrip.items.first(where: { $0.baseSymbol == base }))
            #expect(item.displaySymbol == proxy)
            #expect(item.proxyForSymbol == base)
            #expect(item.tag == .etf)
            #expect(item.tagText == "ETF")
            #expect(item.isClosed == false)
            #expect(item.miniChart != nil)
            #expect(item.tooltip.contains("stands in for \(base) outside regular hours"))
        }

        let nightVix = try #require(nightStrip.items.first(where: { $0.baseSymbol == "VIX" }))
        #expect(nightVix.displaySymbol == "VIX")
        #expect(nightVix.isClosed == true)
        #expect(nightVix.tag == .closed)
        #expect(nightVix.tagText == "Closed")
        #expect(nightVix.miniChart == nil)

        // 4. Drag reorder & user stock addition up to 8 symbols + Undo.
        clock.setNow(TestClock.canonicalNow)
        try await store.addMarketStripSymbol("NVDA")
        try await store.reorderMarketStripSymbol(fromIndex: 4, toIndex: 0)
        #expect(store.marketStrip.items.map(\.baseSymbol) == ["NVDA", "SPX", "NDX", "RUT", "VIX"])
        #expect(await store.performUndo())
        #expect(store.marketStrip.items.map(\.baseSymbol) == ["SPX", "NDX", "RUT", "VIX", "NVDA"])

        await store.shutdown()
    }

    // MARK: - 5. 24h Day Replay 1×/10×/60× Gating Orders While Live AlertEvaluator Keeps Running

    @Test("24h Day Replay steps 1×/10×/60× on TestClock, gates all order mutations, hides past-day cancellations, and keeps live AlertEvaluator running")
    @MainActor
    func dayReplaySpeedsOrderGatingAndLiveAlertEvaluation() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let soundSpy = SilentSoundOutput()
        let notifierSpy = SilentUserNotifier()
        let effects = SystemEffects.silent(sound: soundSpy, notifier: notifierSpy)
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            effects: effects,
            seedCanonicalData: false
        )
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try await store.start()

        // Add a live Only-Once price alert: NVDA rises above 190.00 (canonical NVDA is 184.30).
        let nvdaContract = try #require(CanonicalMarket.contract(for: "NVDA"))
        let nvdaSubject = AlertSubject.symbol(nvdaContract)
        let nvdaCondition = AlertCondition.priceAbove(190.00)
        let liveAlertRule = try AlertRule(
            id: "test-nvda-190",
            subject: nvdaSubject,
            condition: nvdaCondition,
            repeatRule: .onlyOnce,
            hours: .allSessions,
            note: "Breakout watch",
            createdAt: clock.now
        )
        try await store.addOrReplaceAlertRule(liveAlertRule)

        // Enter replay on Thu, Dec 3 2026 (dayOffset = -1) at 9:30 AM ET (minute 570).
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 570))
        #expect(store.replayEngine.isReplaying == true)
        #expect(store.replayEngine.moment.tradeDayOffset == -1)
        #expect(store.replayEngine.moment.relativeMinuteET == 570)
        #expect(store.toolbarStatus.showBackToTodayButton == true)

        // T23 / ANSWERS.md: replayed past day carries zero cancelled orders and zero .cancel timeline pins.
        #expect(store.effectiveCompletedOrders.isEmpty)
        #expect(store.replayEngine.timelineEvents().allSatisfy { $0.kind != .cancel })

        // Monday trade-date axis verification: Mon Nov 30 2026 (dayOffset = -4) starts Sunday 6:00 PM ET (-360).
        let mondayAxis = store.replayEngine.axis(forTradeDayOffset: -4)
        #expect(mondayAxis.startMinute == -360)
        #expect(mondayAxis.endMinute == 1_200)

        // Order gating during replay: tradeGate blocks Buy, Sell, Preview, Place, Modify, Cancel, and Cancel All.
        let gate = store.tradeGate
        #expect(gate.isAllowed == false)
        #expect(gate.reason == "Replaying Thu, Dec 3. Back to Today to trade.")
        #expect(CommandRouter.find(.buy, in: store.menus())?.isEnabled == false)
        #expect(CommandRouter.find(.buy, in: store.menus())?.disabledReason == gate.reason)

        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy) == false)
        #expect(store.overlays.confirmationAlert?.kind == .tradeGateDenied)
        _ = await store.handleEscape()

        let orderReq = BrokerOrderRequest(
            contract: nvdaContract,
            side: .buy,
            orderType: "LMT",
            quantity: 100,
            limitPrice: 184.00
        )
        await #expect(throws: KeelStoreOrderGateError.self) {
            _ = try await store.placeOrder(orderReq)
        }
        await #expect(throws: KeelStoreOrderGateError.self) {
            _ = try await store.previewOrder(orderReq)
        }
        await #expect(throws: KeelStoreOrderGateError.self) {
            try await store.cancelAllOrders()
        }

        // Playback speeds on TestClock, with the prices of the broker held. A quarter of a second lies between the replay and everything that
        // sleeps since the start: nobody but its loop wakes a whole or half a second from now. How many sleep says nothing, others come and go.
        await store.setHoldPrices(true)
        clock.advance(seconds: 0.25)
        await store.flushBrokerEvents()
        @MainActor func loopSleeps(_ tick: Duration, sourceLocation: SourceLocation = #_sourceLocation) async {
            for _ in 0..<10_000 where !clock.hasSleeper(dueIn: tick) { try? await Task.sleep(for: .milliseconds(1)) }
            #expect(clock.hasSleeper(dueIn: tick), sourceLocation: sourceLocation)
        }

        // 1× speed: +1 minute after 1.0 s on TestClock (570 -> 571).
        store.setReplaySpeed(.x1)
        store.startReplayPlayback()
        await loopSleeps(.seconds(1))
        clock.advance(seconds: 1.0)
        await loopSleeps(.seconds(1))
        #expect(store.replayEngine.moment.relativeMinuteET == 571)

        // 10× speed: +5 minutes after 0.5 s on TestClock (571 -> 576), i.e. 10 min/s.
        store.setReplaySpeed(.x10)
        await loopSleeps(.milliseconds(500))
        clock.advance(seconds: 0.5)
        await loopSleeps(.milliseconds(500))
        #expect(store.replayEngine.moment.relativeMinuteET == 576)

        // 60× speed: +30 minutes after 0.5 s on TestClock (576 -> 606), i.e. 60 min/s.
        store.setReplaySpeed(.x60)
        await loopSleeps(.milliseconds(500))
        clock.advance(seconds: 0.5)
        await loopSleeps(.milliseconds(500))
        #expect(store.replayEngine.moment.relativeMinuteET == 606)
        store.pauseReplayPlayback()

        // While STILL replaying Thu, Dec 3 (minute 606), live broker ticks NVDA to 191.25:
        // Replayed NVDA quote remains Thursday's historical price, while live AlertEvaluator fires the NVDA >= 190.00 alert!
        // The price of the past comes out of the candles of that day: on a busy Mac they are still on their way here.
        await store.market.settled()
        let replayedNvdaBefore = try #require(store.quote(for: nvdaContract)?.last)
        soundSpy.reset()
        notifierSpy.reset()

        // Foreground alert fire: records in-app notification & sound spy, posts ZERO macOS banners while frontmost (LIQUID-GLASS-RULES §9).
        store.isAppInForeground = true
        await broker.setPriceOverride(191.25, for: nvdaContract)
        await store.stepSimulatedTick()

        let replayedNvdaAfter = try #require(store.quote(for: nvdaContract)?.last)
        #expect(replayedNvdaAfter == replayedNvdaBefore)
        #expect(replayedNvdaAfter != 191.25)

        let updatedRule = try #require(store.alertEngineState.rules.first(where: { $0.id == "test-nvda-190" }))
        #expect(updatedRule.isEnabled == false) // Only Once turned itself off after sounding!
        #expect(updatedRule.sounds.count == 1)
        #expect(soundSpy.playedCues == [.priceAlert])
        #expect(notifierSpy.postedRequests.isEmpty) // Suppressed in foreground
        #expect(store.notificationEntries.contains(where: { $0.item.kind == .priceAlert && $0.item.symbol == "NVDA" }))

        // Background + Locked alert redaction check (Rule 15 + ANSWERS.md Q2: locked notification shows no symbol and no price).
        let aaplContract = try #require(CanonicalMarket.contract(for: "AAPL"))
        let aaplSubject = AlertSubject.symbol(aaplContract)
        let aaplCondition = AlertCondition.priceAbove(250.00)
        try await store.addOrReplaceAlertRule(
            try AlertRule(
                id: "test-aapl-250",
                subject: aaplSubject,
                condition: aaplCondition,
                repeatRule: .onlyOnce,
                hours: .allSessions,
                createdAt: clock.now
            )
        )
        store.isAppInForeground = false
        #expect(await store.lockWorkspace())
        soundSpy.reset()
        notifierSpy.reset()

        await broker.setPriceOverride(252.40, for: aaplContract)
        await store.stepSimulatedTick()

        // AAPL -> 252.40 triggers BOTH the AAPL >= 250.00 price alert AND working sell-limit order o3 (SELL 100 AAPL @ 238.00),
        // proving both live alert evaluation and live working-order fills continue while replaying and redact completely while locked.
        #expect(soundSpy.playedCues == [.priceAlert, .fill])
        #expect(notifierSpy.postedRequests.count == 2)
        for banner in notifierSpy.postedRequests {
            #expect(!banner.title.contains("AAPL"))
            #expect(!banner.title.contains("252"))
            #expect(!banner.title.contains("238"))
            #expect(!banner.body.contains("AAPL"))
            #expect(!banner.body.contains("252"))
            #expect(!banner.body.contains("238"))
        }

        // Unlocking and clicking Back to Today restores live trading gate immediately.
        _ = await store.enterLockPINText("123456")
        #expect(store.returnToLive())
        #expect(store.replayEngine.isReplaying == false)
        #expect(store.tradeGate.isAllowed == true)
        #expect(store.quote(for: nvdaContract)?.last == 191.25)

        await store.shutdown()
    }
}
