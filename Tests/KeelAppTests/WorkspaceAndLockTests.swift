import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

@Suite("KeelApp A09 — 6-Pane Settings Window, Lock Screen (Q-L6-Stock), Shortcuts, and About")
@MainActor
struct WorkspaceAndLockTests {

    /// Moves the simulated time on in small steps until `condition` holds. One large step is not enough: a loop that is
    /// between two waits when the time jumps begins its next wait after the jump, and nothing would wake it again.
    private func advance(
        _ clock: TestClock,
        inStepsOf step: Duration,
        until condition: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        for _ in 0..<4_000 where !condition() {
            clock.advance(by: step)
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition(), sourceLocation: sourceLocation)
    }

    @Test("LockScreenViewModel starts at launch before opening any page and workspace user activity resets idle auto-lock")
    func launchStartsLockScreenViewModelAndForwardsUserActivityToIdleAutoLock() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let sounds = SilentSoundOutput()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            effects: .silent(sound: sounds)
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        // `LockScreenViewModel.start()` runs immediately on launch while still on Portfolio (`ANSWERS.md`, `T19.md`).
        #expect(store.navigation.page == .portfolio)
        #expect(winCtrl.lockScreenCoverView.isStarted)
        await clock.waitForSleepers(atLeast: 1)

        // Default auto-lock timeout is 15 minutes (`LOCK-SPEC.md` §3).
        await winCtrl.lockScreenCoverView.noteUserActivityNow()
        #expect(winCtrl.lockScreenCoverView.recordedActivityCount == 1)

        // Advance 14 minutes (840 s): still unlocked.
        clock.advance(by: .seconds(14 * 60))
        await winCtrl.lockScreenCoverView.refreshLockStateAndCandles()
        #expect(!store.isLocked)

        // Activity hooks across MainWindowController and auxiliary windows forward to LockScreenCoverView.
        winCtrl.noteWorkspaceUserActivity()
        winCtrl.settingsWindowController.onUserActivity?()
        winCtrl.shortcutsWindowController.onUserActivity?()
        winCtrl.aboutWindowController.onUserActivity?()
        #expect(winCtrl.lockScreenCoverView.recordedActivityCount >= 5)
        await winCtrl.lockScreenCoverView.noteUserActivityNow()

        // Advance another 14 minutes (total 28 min since launch, 14 min since last activity): STILL unlocked!
        clock.advance(by: .seconds(14 * 60))
        await winCtrl.lockScreenCoverView.refreshLockStateAndCandles()
        #expect(!store.isLocked)

        // Time goes on past 15 minutes since the last activity: the background `start()` loop locks by itself, and not sooner.
        let almostIdle = clock.now
        await advance(clock, inStepsOf: .seconds(1), until: { store.isLocked })
        #expect(clock.now.timeIntervalSince(almostIdle) >= 60)
        winCtrl.syncFromStore()
        #expect(!winCtrl.lockScreenCoverView.isHidden)
        // The sound follows the lock in the same task: a busy computer may run this test in between.
        let patience = ContinuousClock.now + .seconds(20)
        while !sounds.playedCues.contains(.lock), ContinuousClock.now < patience {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(sounds.playedCues.contains(.lock))

        await winCtrl.lockScreenCoverView.stop()
        await store.shutdown()
    }

    @Test("Settings 6 panes mark main window inactive (R7), reorder Market Strip chips by drag and ⌘←/⌘→, change PIN, and import Flex XML")
    func settingsSixPanesInactiveMainWindowMarketStripReorderPinSheetAndStatementImport() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // Opening Settings (`⌘,`) marks main window inactive while Settings card uses active glass (`GLASS-KIT.md` R7).
        _ = await store.dispatchCommand(.settings)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(winCtrl.theme.isWindowInactive)
        let cardThemeable = try #require(winCtrl.settingsWindowController.embeddedCardView as? KeelThemeable)
        #expect(!cardThemeable.theme.isWindowInactive)
        #expect(winCtrl.settingsWindowController.embeddedCardView.frame.size == CGSize(width: 720, height: 520))

        // Step through all 6 panes and verify layout.
        let settingsCtrl = winCtrl.settingsWindowController
        for pane in SettingsPane.allCases {
            settingsCtrl.viewModel.choosePane(pane)
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            #expect(settingsCtrl.viewModel.pane == pane)
        }

        // General pane: Market Strip drag-reorder, `⌘←`/`⌘→` keyboard reorder, symbol add, Delete, and inline Undo.
        settingsCtrl.viewModel.choosePane(.general)
        settingsCtrl.reloadFromViewModel()
        settingsCtrl.scrollToBottom()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        var stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["SPX", "NDX", "RUT", "VIX"])

        // Drag `SPX` (index 0) to index 2 -> `["NDX", "RUT", "SPX", "VIX"]`.
        await stripView.simulateDragChip(from: 0, to: 2)
        settingsCtrl.reloadFromViewModel()
        stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["NDX", "RUT", "SPX", "VIX"])
        #expect(settingsCtrl.viewModel.note != nil)

        // Keyboard `⌘←` moves `SPX` left to index 1 -> `["NDX", "SPX", "RUT", "VIX"]`.
        _ = await stripView.handleChipKey(
            KeyInputEvent(key: .arrowLeft, modifiers: [.command]),
            symbol: "SPX"
        )
        settingsCtrl.reloadFromViewModel()
        stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["NDX", "SPX", "RUT", "VIX"])

        // Keyboard `⌘→` moves `SPX` right to index 2 -> `["NDX", "RUT", "SPX", "VIX"]`.
        _ = await stripView.handleChipKey(
            KeyInputEvent(key: .arrowRight, modifiers: [.command]),
            symbol: "SPX"
        )
        settingsCtrl.reloadFromViewModel()
        stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["NDX", "RUT", "SPX", "VIX"])

        // Keyboard `Delete` removes `SPX`, and `Undo` restores it immediately (`RULES.md` Rule 17).
        _ = await stripView.handleChipKey(KeyInputEvent(key: .delete), symbol: "SPX")
        settingsCtrl.reloadFromViewModel()
        stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["NDX", "RUT", "VIX"])
        await settingsCtrl.viewModel.undoNote()
        settingsCtrl.reloadFromViewModel()
        stripView = try #require(settingsCtrl.marketStripReorderView)
        #expect(stripView.chipViews.map(\.title) == ["NDX", "RUT", "SPX", "VIX"])

        // Privacy and Security: `ChangePinSheet` uses `NSSecureTextField` inputs and updates the PIN cleanly.
        settingsCtrl.viewModel.choosePane(.privacyAndSecurity)
        settingsCtrl.viewModel.beginPINChange()
        settingsCtrl.reloadFromViewModel()
        let pinSheet = try #require(settingsCtrl.changePinSheet)
        #expect(!pinSheet.currentPinField.isHidden)
        pinSheet.currentPinField.stringValue = "123456"
        pinSheet.newPinField.stringValue = "abcdef"
        pinSheet.repeatPinField.stringValue = "abcdef"
        let changed = await pinSheet.submitNow()
        #expect(changed)
        #expect(settingsCtrl.viewModel.pinForm == nil)

        // Connection pane: offline statement import (no Flex Web Service token or network per `RULES.md` Rule 13).
        settingsCtrl.viewModel.choosePane(.connection)
        let flexXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <FlexQueryResponse queryName="KeelTrades" type="AF">
          <FlexStatements count="1">
            <FlexStatement accountId="DU0000000" fromDate="20261110" toDate="20261113">
              <Trades>
                <Trade accountId="DU0000000" assetCategory="STK" currency="USD" symbol="MSFT" listingExchange="NASDAQ" exchange="NASDAQ" levelOfDetail="EXECUTION" ibExecID="0000e1a7.67509001.01" ibOrderID="901" buySell="BUY" quantity="50" tradePrice="450.41" ibCommission="-1.00" fifoPnlRealized="0" openCloseIndicator="O" dateTime="20261111;101400" />
              </Trades>
            </FlexStatement>
          </FlexStatements>
        </FlexQueryResponse>
        """
        await settingsCtrl.importStatementContent(flexXML)
        let importRow = settingsCtrl.viewModel.sections
            .compactMap { section -> [SettingsRow]? in
                guard case .rows(let rows) = section.content else { return nil }
                return rows
            }
            .flatMap { $0 }
            .first { $0.id == "statements.import" }
        let control = try #require(importRow?.control)
        if case .button(let btn) = control {
            #expect(btn.text == "1 fill added")
        } else {
            Issue.record("Expected statements.import button row")
        }

        await winCtrl.lockScreenCoverView.stop()
        await store.shutdown()
    }

    @Test("Lock Screen Stocks + search debounces 400 ms, normalizes BRK.B -> BRK B, disables In the list rows, and supports offline removal with Undo")
    func lockScreenStocksSearchPopoverDebounceInListAndOfflineRemoveWithUndo() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        store.openSettings(pane: .privacyAndSecurity)
        let settingsCtrl = winCtrl.settingsWindowController
        let stocksVM = settingsCtrl.viewModel.lockStocks
        await stocksVM.refresh()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        var stocksView = try #require(settingsCtrl.lockScreenStocksView)
        #expect(stocksVM.rows.map(\.symbol) == ["AMD", "SPY"])
        #expect(stocksView.plusButton.isEnabled)
        #expect(!stocksView.minusButton.isEnabled)

        // Open `+` search popover and verify 400 ms debounce + `BRK.B` -> `BRK B` normalization (`r13/LOCK-SYMBOLS.md`).
        stocksVM.openSearch()
        settingsCtrl.reloadFromViewModel()
        #expect(stocksVM.isSearchOpen)

        stocksVM.type("brk.b")
        // Before 400 ms elapses, state is `.searching`.
        #expect(stocksVM.searchState == .searching("Searching\u{2026}"))
        await advance(clock, inStepsOf: .milliseconds(100)) {
            if case .results = stocksVM.searchState { return true }
            return false
        }
        if case .results(let brkMatches) = stocksVM.searchState {
            #expect(brkMatches.first?.symbol == "BRK B")
            #expect(brkMatches.first?.canAdd == true)
        }

        // Built-in or already-added symbols show `"In the list"` and cannot be re-added.
        stocksVM.type("NVDA")
        await advance(clock, inStepsOf: .milliseconds(100)) {
            if case .results(let rows) = stocksVM.searchState {
                return rows.first?.symbol == "NVDA"
            }
            return false
        }
        if case .results(let nvdaMatches) = stocksVM.searchState {
            let nvdaRow = try #require(nvdaMatches.first)
            #expect(!nvdaRow.canAdd)
            #expect(nvdaRow.trailingText == "In the list")
        }
        #expect(await stocksVM.add("NVDA") == false)

        // Search and add `MU` -> closes popover and selects `MU`.
        stocksVM.type("MU")
        await advance(clock, inStepsOf: .milliseconds(100)) {
            if case .results(let rows) = stocksVM.searchState {
                return rows.contains(where: { $0.symbol == "MU" })
            }
            return false
        }
        #expect(await stocksVM.add("MU"))
        #expect(!stocksVM.isSearchOpen)
        #expect(stocksVM.rows.map(\.symbol) == ["AMD", "SPY", "MU"])
        #expect(stocksVM.rows.last?.isSelected == true)

        // Offline: `+` disables with gateway explanation, while `-` / Delete + Undo still work (`LOCK-SYMBOLS.md` §4).
        await store.setSimulatedConnection(up: false)
        settingsCtrl.reloadFromViewModel()
        stocksView = try #require(settingsCtrl.lockScreenStocksView)
        #expect(!stocksView.plusButton.isEnabled)
        #expect(stocksVM.line == "Connect to IB Gateway to add a symbol.")
        #expect(stocksView.minusButton.isEnabled)

        #expect(await stocksVM.handleListKey(KeyInputEvent(key: .delete)))
        #expect(stocksVM.rows.map(\.symbol) == ["AMD", "SPY"])
        #expect(settingsCtrl.viewModel.note?.text == "MU removed from Lock Screen Stocks.")

        await settingsCtrl.viewModel.undoNote()
        #expect(stocksVM.rows.map(\.symbol) == ["AMD", "SPY", "MU"])

        await winCtrl.lockScreenCoverView.stop()
        await store.shutdown()
    }

    @Test("Lock Screen hides workspace accessibility tree and menus, draws 15m candles, keeps stock picker usable during lockout, gates Reset Keel on RESET, and supports Shortcuts and About")
    func lockScreenCoverCandlesAccessibilityLockoutPickerResetShortcutsAndAbout() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        let menuCtrl = MenuController(store: store, attachToApplicationMenuBar: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        _ = await store.dispatchCommand(.trade)

        // Lock (`⌘L`): cover shows, underlying workspace layer is hidden from VoiceOver, and menus 2..8 disable.
        _ = await store.dispatchCommand(.lock)
        await winCtrl.lockScreenCoverView.refreshLockStateAndCandles()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(store.isLocked)
        #expect(!winCtrl.lockScreenCoverView.isHidden)
        let underlyingLayer = try #require(winCtrl.sidebarViewController.view.superview)
        #expect(underlyingLayer.isAccessibilityHidden())
        #expect(menuCtrl.mainMenu.items[0].isEnabled)
        for index in 1..<menuCtrl.mainMenu.items.count {
            #expect(!menuCtrl.mainMenu.items[index].isEnabled)
        }

        // Render off-screen once so `LockCandleChartView` draws its 15-minute `NVDA` candles & neutral last-price tag.
        _ = try OffscreenRenderer.renderPNGData(
            view: winCtrl.workspaceRootView,
            size: KeelMetrics.windowDefaultSize,
            appearance: .darkAqua
        )
        let initialChart = try #require(winCtrl.lockScreenCoverView.chartView.lastRenderedChart)
        #expect(!initialChart.candles.isEmpty)
        #expect(initialChart.lastPrice != nil)

        // Workspace shortcuts (`⌘K`, `⌘1`) are swallowed while locked.
        _ = await winCtrl.lockScreenCoverView.handleKeyInput(
            KeyInputEvent(key: .letter("K"), modifiers: [.command])
        )
        #expect(store.overlays.popover == nil)
        #expect(store.navigation.page == .trade)

        // 5 wrong PIN attempts trigger 30 s lockout; PIN cells become inert & Touch ID disables, YET stock picker still switches symbols (`LOCK-SYMBOLS.md` §2).
        let lockVM = winCtrl.lockScreenCoverView.viewModel
        for _ in 0..<5 {
            for _ in 0..<6 {
                await lockVM.handleKey(KeyInputEvent(key: .character("0")))
            }
        }
        winCtrl.lockScreenCoverView.reloadFromViewModel()
        #expect(lockVM.areCellsInert)
        #expect(!winCtrl.lockScreenCoverView.touchIDButton.isEnabled)
        #expect(lockVM.message.text == "Too many attempts. Try again in 0:30")

        await lockVM.togglePicker()
        winCtrl.lockScreenCoverView.reloadFromViewModel()
        #expect(lockVM.isPickerOpen)
        #expect(lockVM.pickerItems.count == 11) // 9 built-in + 2 user-added (`AMD`, `SPY`)
        #expect(lockVM.pickerItems.contains(where: { $0.symbol == "AMD" && $0.hasSeparatorBefore }))

        await lockVM.chooseStock("AMD")
        await winCtrl.lockScreenCoverView.refreshLockStateAndCandles()
        #expect(winCtrl.lockScreenCoverView.pickerButton.symbol == "AMD")
        #expect(store.isLocked)

        // `Forgot PIN?` -> `Reset Keel?` requires exact uppercase `RESET` and preserves `data/` while clearing `config/`.
        let preservedBarCacheURL = store.diskStore.dataDirectory.appendingPathComponent("bars-keep.json")
        try Data("{\"keep\":true}".utf8).write(to: preservedBarCacheURL)

        await lockVM.openReset()
        winCtrl.lockScreenCoverView.reloadFromViewModel()
        let resetDialog = try #require(winCtrl.lockScreenCoverView.resetDialog)
        #expect(!resetDialog.resetButton.isEnabled)

        await lockVM.typeResetText("reset")
        winCtrl.lockScreenCoverView.reloadFromViewModel()
        #expect(!resetDialog.resetButton.isEnabled)

        await lockVM.typeResetText("RESET")
        winCtrl.lockScreenCoverView.reloadFromViewModel()
        #expect(resetDialog.resetButton.isEnabled)

        #expect(await lockVM.confirmReset())
        winCtrl.syncFromStore()
        #expect(!store.isLocked)
        #expect(FileManager.default.fileExists(atPath: preservedBarCacheURL.path))

        // `Keyboard Shortcuts` (`?`) 4-column window + live search + Esc clear-before-close.
        _ = await store.dispatchCommand(.shortcuts)
        winCtrl.syncFromStore()
        #expect(!winCtrl.shortcutsWindowController.embeddedCardView.isHidden)
        #expect(winCtrl.shortcutsWindowController.viewModel.columns().count == 4)
        winCtrl.shortcutsWindowController.viewModel.type("alert")
        #expect(!winCtrl.shortcutsWindowController.viewModel.groups.isEmpty)
        await winCtrl.shortcutsWindowController.handleEscapeKey() // 1st Esc clears search
        #expect(winCtrl.shortcutsWindowController.viewModel.searchText.isEmpty)
        #expect(!winCtrl.shortcutsWindowController.embeddedCardView.isHidden)
        await winCtrl.shortcutsWindowController.handleEscapeKey() // 2nd Esc closes window
        winCtrl.syncFromStore()
        #expect(winCtrl.shortcutsWindowController.embeddedCardView.isHidden)

        // `About Keel` (`320 × 300`) shows `Keel`, version, and `DU0000000 · PAPER` (`RULES.md` Rule 11).
        _ = await store.dispatchCommand(.about)
        winCtrl.syncFromStore()
        #expect(!winCtrl.aboutWindowController.embeddedCardView.isHidden)
        #expect(winCtrl.aboutWindowController.viewModel.name == "Keel")
        // The reset above took the account away; the person connects again.
        #expect(winCtrl.aboutWindowController.viewModel.accountText == nil)
        await store.reconnectNow()
        #expect(winCtrl.aboutWindowController.viewModel.accountText == "DU0000000 \u{00B7} PAPER")

        await winCtrl.lockScreenCoverView.stop()
        await store.shutdown()
    }

    @Test("All 14 A09 snapshots render valid 2880×1800 Light and Dark PNGs with zero live windows")
    func allA09SnapshotsRenderValidLightAndDarkPNGs() async throws {
        let outDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a09-snap-test")
        defer { try? FileManager.default.removeItem(at: outDir) }

        let a09Names = Set(WorkspaceSnapshots.cases.map(\.name))
        #expect(a09Names.count == 14)

        let records = try await SnapshotHarness.runAll(
            outputDirectory: outDir,
            filterNames: a09Names
        )
        #expect(records.count == 14)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        for record in records {
            #expect(FileManager.default.fileExists(atPath: record.lightURL.path))
            #expect(FileManager.default.fileExists(atPath: record.darkURL.path))
            #expect(record.lightMetrics.pixelWidth == 2880)
            #expect(record.lightMetrics.pixelHeight == 1800)
            #expect(record.darkMetrics.pixelWidth == 2880)
            #expect(record.darkMetrics.pixelHeight == 1800)
            #expect(!record.lightMetrics.isBlank, "\(record.name)-light is blank")
            #expect(!record.darkMetrics.isBlank, "\(record.name)-dark is blank")
            #expect(record.brightnessDelta >= 20.0, "\(record.name) light/dark delta \(record.brightnessDelta)")
        }
    }
}
