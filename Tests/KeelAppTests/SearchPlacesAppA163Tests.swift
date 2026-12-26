// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

@Suite("A163: real window search for pages, Portfolio tabs, shortcuts, settings, highlight and snapshots", .serialized)
@MainActor
struct SearchPlacesAppA163Tests {
    private func palette(of user: AppUser) -> CommandPalettePopover {
        user.controller.commandPalettePopover
    }

    private func mainWindow(of user: AppUser) throws -> NSWindow {
        try #require(user.controller.window)
    }

    private func picturesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine")
    }

    // MARK: - 1. Every row fits at 420 pt in both languages

    @Test("A163-App-1: every indexed place and setting fits whole at the 420 pt minimum panel width in English and Chinese")
    func a163EveryIndexedRowFitsAt420InBothLanguages() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: KeelSettings(language: language)
            )
            defer { try? FileManager.default.removeItem(at: dir) }
            try await store.start()
            let places = store.palettePlaces()
            #expect(!places.isEmpty)
            var failures: [String] = []
            for entry in places {
                let fits = SearchRowView.placeRowFits(
                    title: entry.title,
                    subtitle: entry.subtitle,
                    shortcut: entry.shortcutText,
                    inPanelWidth: CommandPalettePopover.narrowestWidth
                )
                if !fits {
                    failures.append("\(entry.id): title='\(entry.title)' subtitle='\(entry.subtitle ?? "")' shortcut='\(entry.shortcutText ?? "")'")
                }
            }
            #expect(failures.isEmpty, "Language \(language) rows overflowing 420 pt:\n\(failures.joined(separator: "\n"))")
            await store.shutdown()
        }
    }

    // MARK: - 2. Toolbar field placeholder resize, no dots, no flicker, tooltip

    @Test("A163-App-2: toolbar field switches between full placeholder and compact Search cleanly without dots or flicker, and keeps full tooltip", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func a163ToolbarFieldPlaceholderResizeAndTooltip(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            let field = user.bar.searchField
            let full = language == .english
                ? "Search symbols, pages, settings"
                : "\u{641C}\u{7D22}\u{80A1}\u{7968}\u{3001}\u{9875}\u{9762}\u{3001}\u{8BBE}\u{7F6E}" // Search symbols, pages, settings
            let compact = language == .english ? "Search" : "\u{641C}\u{7D22}" // Search

            #expect(field.placeholder == full)
            #expect(field.compactPlaceholder == compact)
            #expect(field.toolTip == "\(full) (\u{2318}K)")

            let savedFrame = field.frame
            defer {
                field.frame = savedFrame
                field.layoutSubtreeIfNeeded()
            }

            @MainActor func shownPlaceholder(at width: CGFloat) -> DrawnText? {
                field.frame = CGRect(x: savedFrame.minX, y: savedFrame.minY, width: width, height: savedFrame.height)
                field.layoutSubtreeIfNeeded()
                return user.drawnTexts(in: field).first { $0.text == full || $0.text == compact || $0.text.contains("\u{2026}") }
            }

            // Sweep down from 440 to 140 in 4 pt steps, then back up from 140 to 440.
            var downThreshold: CGFloat?
            var sawFullDown = false
            var sawCompactDown = false
            for w in stride(from: CGFloat(440), through: 140, by: -4) {
                let drawn = try #require(shownPlaceholder(at: w), "No placeholder drawn at width \(w)")
                #expect(!drawn.isCutOff, "Placeholder '\(drawn.text)' cut off at width \(w)")
                #expect(!drawn.text.contains("\u{2026}") && !drawn.text.contains("..."), "Dots appeared at width \(w)")
                if drawn.text == full {
                    sawFullDown = true
                    #expect(downThreshold == nil, "Flickered back to full at width \(w)")
                } else {
                    #expect(drawn.text == compact)
                    sawCompactDown = true
                    if downThreshold == nil { downThreshold = w }
                }
            }
            #expect(sawFullDown && sawCompactDown)

            var upThreshold: CGFloat?
            for w in stride(from: CGFloat(140), through: 440, by: 4) {
                let drawn = try #require(shownPlaceholder(at: w), "No placeholder drawn going up at width \(w)")
                #expect(!drawn.isCutOff && !drawn.text.contains("\u{2026}"))
                if drawn.text == compact {
                    #expect(upThreshold == nil, "Flickered back to compact at width \(w)")
                } else {
                    #expect(drawn.text == full)
                    if upThreshold == nil { upThreshold = w }
                }
            }
            let downW = try #require(downThreshold)
            let upW = try #require(upThreshold)
            #expect(upW == downW + 4, "Switch-back width differed: down=\(downW) up=\(upW)")
        }
    }

    // MARK: - 3. Real-window navigation across widths, languages, keyboard & pointer

    @Test("A163-App-3: pages, Portfolio tabs (list & gallery), Keyboard Shortcuts, Settings and all 6 panes via keyboard and pointer at 1000, 1280 and 1440", arguments: [1000.0, 1280.0, 1440.0])
    func a163RealWindowNavigationAtWidths(_ width: Double) async throws {
        let language: AppLanguageChoice = width == 1280 ? .simplifiedChinese : .english
        try await AppUser.opensKeel(width: width, height: width == 1000 ? 640 : 900, settings: KeelSettings(language: language)) { user in
            let main = try mainWindow(of: user)

            // Empty search panel shows 4 recents + 5 Go To and draws with zero cutoffs.
            for symbol in ["META", "SPY", "AAPL", "TSLA", "NVDA"] {
                await user.store.selectSymbol(symbol, page: .trade)
            }
            await user.store.navigate(to: .portfolio)
            await user.settle()
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            let placeAndHeadingTexts = Set(
                (palette(of: user).viewModel?.sections.map(\.title) ?? [])
                + (palette(of: user).viewModel?.rows.compactMap(\.placeRow).flatMap { [$0.title, $0.subtitle, $0.shortcutText].compactMap(\.self) } ?? [])
            )
            let emptyCutoffs = user.drawnTexts(in: palette(of: user).panel).filter { $0.isCutOff && placeAndHeadingTexts.contains($0.text) }
            #expect(emptyCutoffs.isEmpty, "Empty panel had place/heading cutoffs: \(emptyCutoffs)")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))

            // Set Trade to Option Chain so we verify state preservation on revisit.
            try await user.chooses(language == .english ? "View" : "\u{663E}\u{793A}", language == .english ? "Trade" : "\u{4EA4}\u{6613}")
            _ = await user.store.dispatchCommand(.chain)
            #expect(user.store.navigation.tradeSubView == .optionChain)

            // Navigate to each page via keyboard (typing English works in both interfaces per SEARCH.md 2).
            let pageChecks: [(query: String, page: WorkspacePageId)] = [
                ("charts", .charts),
                ("history", .history),
                ("notifications", .notifications),
                ("portfolio", .portfolio),
                ("trade", .trade)
            ]
            for check in pageChecks {
                await user.press("k", .command)
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                await user.type(check.query)
                await user.press(.return)
                #expect(await user.waits { user.store.navigation.page == check.page }, "Failed keyboard nav for '\(check.query)'")
                #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            }
            #expect(user.store.navigation.tradeSubView == .optionChain, "Trade lost its last state")

            // Navigate back works after jumping via search.
            #expect(await user.store.navigateBack())
            await user.settle()
            #expect(user.store.navigation.page == .portfolio)

            // Already there: Return only closes search without growing backStack.
            let backBefore = user.store.navigation.backStack.count
            await user.press("k", .command)
            await user.type("portfolio")
            await user.press(.return)
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            #expect(user.store.navigation.page == .portfolio)
            #expect(user.store.navigation.backStack.count == backBefore)

            // All four Portfolio tabs in List mode (by keyboard) and Gallery mode (by pointer).
            user.store.setDisplayMode(.list, for: .portfolio)
            for (query, tab) in [("orders", PortfolioTabId.orders), ("filled", .filled), ("cancelled", .cancelled), ("positions", .positions)] {
                await user.press("k", .command)
                await user.type(query)
                await user.press(.return)
                #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == tab })
                #expect(user.store.navigation.portfolioDisplayMode == .list)
            }

            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            await user.press("k", .command)
            await user.type("orders")
            let ordersLabel = user.store.localizer.string("portfolio.tab.orders")
            try await user.click(.named(ordersLabel, in: CommandPalettePopover.self))
            #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .orders })
            #expect(user.store.navigation.portfolioDisplayMode == .gallery)

            // Keyboard Shortcuts window via search.
            await user.press("k", .command)
            await user.type("keyboard shortcuts")
            await user.press(.return)
            let shortcutsWin = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: shortcutsWin)
            await user.press(.escape)
            #expect(await user.waits { user.store.auxiliaryWindow("settings.shortcuts") == nil })
            await user.turns(to: main)

            // All 6 Settings panes (alternating keyboard and pointer), then Settings reopens last pane.
            let paneQueries: [(String, SettingsPane, Bool)] = [
                ("general", .general, false),
                ("trading", .trading, true),
                ("connection", .connection, false),
                ("privacy", .privacyAndSecurity, true),
                ("data budget", .dataBudget, false),
                ("notifications", .notifications, true)
            ]
            for (query, pane, usePointer) in paneQueries {
                await user.press("k", .command)
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                await user.type(query)
                let paneName = PhraseBook(localizer: user.store.localizer).settingsPaneTitle(pane)
                let fullPath = user.store.localizer.format("palette.settingsPath", user.store.localizer.string("window.settings"), paneName)
                if usePointer {
                    try await user.click(.named(fullPath, in: CommandPalettePopover.self))
                } else {
                    // Select the pane row explicitly when a page/tab shares the prefix (e.g. "notifications").
                    if let idx = palette(of: user).viewModel?.rows.firstIndex(where: { $0.place == .settingsPane(pane) }) {
                        for _ in 0..<idx { await user.press(.down) }
                    }
                    await user.press(.return)
                }
                let settingsWin = try #require(await user.opensWindow("settings"))
                #expect(await user.waits { user.store.auxiliaryWindow("settings")?.settingsPane == pane }, "Pane mismatch for \(query)")
                await user.turns(to: settingsWin)
                await user.press(.escape)
                #expect(await user.waits { user.store.auxiliaryWindow("settings") == nil })
                await user.turns(to: main)
            }

            // Reopening "Settings" via search reopens the last pane (.notifications), using Chinese query in Chinese UI.
            await user.press("k", .command)
            if language == .simplifiedChinese {
                palette(of: user).setQuery("\u{8BBE}\u{7F6E}") // Settings
                await user.settle()
            } else {
                await user.type("settings")
            }
            await user.press(.return)
            let reopened = try #require(await user.opensWindow("settings"))
            #expect(await user.waits { user.store.auxiliaryWindow("settings")?.settingsPane == .notifications })
            await user.turns(to: reopened)
            await user.press(.escape)
            await user.turns(to: main)
        }
    }

    // MARK: - 4. Five single settings: scroll whole, grey highlight, motion & reduced motion, dimmed row, keyboard

    @Test("A163-App-4: five single settings (first, last, dimmed, matrix, far down) scroll whole, light up in grey and fade cleanly", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func a163FiveSingleSettingsScrollHighlightMotionAndKeyboard(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            let main = try mainWindow(of: user)
            let targets: [(query: String, pane: SettingsPane, targetId: String, usePointer: Bool)] = [
                ("appearance", .general, "theme", false),
                ("import from another mac", .general, "mac.import", true),
                ("let alerts through focus", .notifications, "alerts.focus", false),
                ("orders placed or changed", .notifications, "notify.order", true),
                ("lock screen stocks", .privacyAndSecurity, "lockStocks", false),
                ("diagnostics", .dataBudget, "log", false)
            ]

            // First test smooth fade with reduceMotion == false.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()

            for item in targets {
                await user.press("k", .command)
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                await user.type(item.query)
                if item.usePointer {
                    let row = try #require(palette(of: user).viewModel?.rows.first { $0.place == .setting(pane: item.pane, targetId: item.targetId) })
                    try await user.click(.named(row.spokenText, in: CommandPalettePopover.self))
                } else {
                    if let idx = palette(of: user).viewModel?.rows.firstIndex(where: { $0.place == .setting(pane: item.pane, targetId: item.targetId) }), idx > 0 {
                        for _ in 0..<idx { await user.press(.down) }
                    }
                    await user.press(.return)
                }

                let settingsWin = try #require(await user.opensWindow("settings"))
                await user.turns(to: settingsWin)
                let settingsCtrl = user.controller.settingsWindowController
                #expect(settingsCtrl.viewModel.pane == item.pane)
                #expect(settingsCtrl.activeHighlightedSettingId == item.targetId, "Expected highlight on \(item.targetId)")
                #expect(settingsCtrl.activeHighlightOpacity > 0.99, "Expected full opacity on open for \(item.targetId)")

                // Row must be scrolled whole into the viewport.
                let rects = try #require(settingsCtrl.visibleRowRect(forTargetId: item.targetId))
                #expect(rects.row.minY >= rects.viewport.minY - 1 && rects.row.maxY <= rects.viewport.maxY + 1,
                        "\(item.targetId) not whole in viewport: row=\(rects.row) viewport=\(rects.viewport)")

                // Keyboard stands in Settings window as after any normal opening.
                #expect(user.window === settingsWin)
                #expect(user.keyboardOwner.isIn(SettingsWindowCardView.self) || user.window.firstResponder === settingsCtrl.embeddedCardView)

                // Verify dimmed row (alerts.focus) is actually disabled yet still lit up.
                if item.targetId == "alerts.focus" {
                    #expect(!user.store.canAlertsPassFocus)
                    #expect(settingsCtrl.activeHighlightedSettingId == "alerts.focus")
                }

                // Check fade curve on the first target (normal motion: holds ~650 ms, fades 450 ms, clears by ~1.2 s).
                if item.targetId == "theme" {
                    var sawMidFade = false
                    for _ in 0..<45 {
                        user.clock.advance(by: .milliseconds(35))
                        await Task.yield()
                        let op = settingsCtrl.activeHighlightOpacity
                        if op > 0.01 && op < 0.99 { sawMidFade = true }
                        if settingsCtrl.activeHighlightedSettingId == nil { break }
                    }
                    #expect(sawMidFade, "Expected gradual fade steps for normal motion")
                    #expect(settingsCtrl.activeHighlightedSettingId == nil && settingsCtrl.activeHighlightOpacity == 0)
                }

                await user.press(.escape)
                #expect(await user.waits { user.store.auxiliaryWindow("settings") == nil })
                await user.turns(to: main)
            }

            // Now test reduced motion: stands out at full opacity then disappears cleanly without gradual fade.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.press("k", .command)
            await user.type("time in force")
            await user.press(.return)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            let settingsCtrl = user.controller.settingsWindowController
            #expect(settingsCtrl.activeHighlightedSettingId == "tif" && settingsCtrl.activeHighlightOpacity == 1.0)
            var sawIntermediateOpacity = false
            for _ in 0..<30 {
                user.clock.advance(by: .milliseconds(50))
                await Task.yield()
                let op = settingsCtrl.activeHighlightOpacity
                if op > 0.01 && op < 0.99 { sawIntermediateOpacity = true }
                if settingsCtrl.activeHighlightedSettingId == nil { break }
            }
            #expect(!sawIntermediateOpacity, "Reduced motion should disappear without gradual fade")
            #expect(settingsCtrl.activeHighlightedSettingId == nil && settingsCtrl.activeHighlightOpacity == 0)
        }
    }

    // MARK: - 5. Offline search, late answer in real window, scrolling, VoiceOver, overlays

    @Test("A163-App-5: offline search still finds settings and opens Connection with offline note below")
    func a163OfflineSearchInRealWindow() async throws {
        try await AppUser.opensKeel(width: 1280, height: 820, gateway: .refuses(.gatewayProblem(.refused))) { user in
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            await user.type("connection")
            let vm = try #require(palette(of: user).viewModel)
            #expect(vm.rows.contains { $0.place == .settingsPane(.connection) })
            #expect(vm.searchingText != nil)
            await user.press(.return)
            let settingsWin = try #require(await user.opensWindow("settings"))
            #expect(await user.waits { user.store.auxiliaryWindow("settings")?.settingsPane == .connection })
            await user.turns(to: settingsWin)
            await user.press(.escape)
        }
    }

    @Test("A163-App-6: late answer in real window, scrolling wrap-around, VoiceOver headings/rows and overlay guards")
    func a163LateAnswerScrollingVoiceOverAndOverlays() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            // 1. Real end-to-end late answer with pointer hover: "mu" matches "Quiet time" (via "mute") immediately while
            //    unknown symbol MU arrives later from SimulatedBroker. Hovering row 0 locks it in place and puts MU directly below.
            await user.broker.answerSearches(.takes(.seconds(1)))
            await user.press("k", .command)
            await user.type("mu")
            let pop = palette(of: user)
            #expect(pop.viewModel?.rows.first?.place == .setting(pane: .notifications, targetId: "alerts.quiet"))
            let quietRowName = try #require(pop.viewModel?.rows.first?.name)
            let quietFrameBefore = try await user.frame(of: .named(quietRowName, in: CommandPalettePopover.self))
            try await user.hover(over: .named(quietRowName, in: CommandPalettePopover.self))
            #expect(await user.waits { pop.viewModel?.rows.contains { $0.symbol == "MU" } == true })
            #expect(pop.viewModel?.highlighted == 0)
            #expect(pop.viewModel?.rows.first?.place == .setting(pane: .notifications, targetId: "alerts.quiet"))
            #expect(pop.viewModel?.rows.dropFirst().first?.symbol == "MU")
            let quietFrameAfter = try await user.frame(of: .named(quietRowName, in: CommandPalettePopover.self))
            #expect(abs(quietFrameAfter.minY - quietFrameBefore.minY) <= 1, "Chosen row moved on late answer")

            // 2. Return on "por" while IB is slow waits with Searching IB…, then opens Portfolio when no POR exists.
            await user.press(.escape)
            await user.broker.answerSearches(.takes(.seconds(1)))
            await user.store.navigate(to: .trade)
            await user.settle()
            await user.press("k", .command)
            await user.pressQuickly([("p", []), ("o", []), ("r", []), (.return, [])])
            #expect(user.store.heldReturn.isHeld(in: .palette))
            #expect(pop.viewModel?.searchingText == user.store.localizer.string("watchlist.searchingIB"))
            #expect(await user.waits { user.store.navigation.page == .portfolio })
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))

            // 3. Return on "portfolio" while IB never answers goes at once without waiting.
            await user.broker.answerSearches(.never)
            await user.store.navigate(to: .trade)
            await user.settle()
            await user.press("k", .command)
            await user.type("portfolio")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.page == .portfolio })
            #expect(!user.store.heldReturn.isHeld(in: .palette))

            // 4. Scrolling past 8 rows, arrow wrap-around, zero text cutoffs and VoiceOver headings.
            await user.broker.answerSearches(.atOnce)
            await user.press("k", .command)
            await user.type("co")
            let totalRows = pop.viewModel?.rows.count ?? 0
            #expect(totalRows > 8, "Expected > 8 rows for 'co', got \(totalRows)")
            for _ in 0..<totalRows {
                await user.press(.down)
            }
            // Wrapping from last row lands back at 0.
            #expect(pop.viewModel?.highlighted == 0)
            // Pressing Up from 0 wraps to last row and scrolls it into view.
            await user.press(.up)
            #expect(pop.viewModel?.highlighted == totalRows - 1)
            let lastRow = try #require(pop.viewModel?.highlightedRow)
            #expect(user.sees(.named(lastRow.name, in: CommandPalettePopover.self)))
            let cutoffs = user.drawnTexts(in: pop.panel).filter(\.isCutOff)
            #expect(cutoffs.isEmpty, "Scrolled panel had cutoffs: \(cutoffs)")

            // VoiceOver: headings have AXHeading role and are never selectable; place rows speak name, subtitle, shortcut.
            let things = user.sight.things(in: pop)
            #expect(things.contains { $0.role == "Heading" && ($0.name == "Settings" || $0.name == "Symbols" || $0.name == "More Settings") })
            await user.press(.escape)

            await user.press("k", .command)
            let emptyThings = user.sight.things(in: pop)
            #expect(emptyThings.contains { $0.role == "Heading" && $0.name == "Go To" })
            #expect(emptyThings.contains { $0.role == "Button" && $0.name.contains("Portfolio") && $0.name.contains("\u{2318}1") })
            #expect(emptyThings.contains { $0.role == "Button" && $0.name.contains("Settings") && $0.name.contains("\u{2318},") })
            await user.press(.escape)

            // 5. ⌘K does nothing over open order sheet, confirmation alert, or lock screen.
            try await user.chooses("Trade", "Buy")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press("k", .command)
            #expect(user.store.overlays.popover == nil)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            try await user.chooses("Trade", "Cancel All Orders\u{2026}")
            #expect(await user.nowSees("Keep Orders"))
            await user.press("k", .command)
            #expect(user.store.overlays.popover == nil)
            try await user.click("Keep Orders")
            #expect(await user.nowMisses("Keep Orders"))

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.press("k", .command)
            #expect(user.store.overlays.popover == nil)
        }
    }

    // MARK: - 6. Render all A163 dark & light snapshots for visual inspection

    private static func waitQuery(_ ctx: SnapshotContext, _ text: String) async {
        ctx.windowController.commandPalettePopover.setQuery(text)
        ctx.clock.advance(by: .milliseconds(300))
        for _ in 0..<20 {
            await ctx.store.market.settled()
            ctx.windowController.syncFromStore()
            if ctx.windowController.commandPalettePopover.viewModel?.returnAnswer != .waiting { break }
            ctx.clock.advance(by: .milliseconds(100))
        }
        ctx.windowController.syncFromStore()
    }

    @Test("A163-App-7: render all a163-* light and dark snapshots into .build/pictures-of-mine")
    func a163RenderAllSnapshots() async throws {
        let outDir = picturesDirectory()
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let englishCases: [SnapshotCase] = [
            SnapshotCase(name: "a163-field") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                ctx.windowController.syncFromStore()
            },
            SnapshotCase(name: "a163-empty") { ctx in
                for symbol in ["SPY", "AAPL", "TSLA", "NVDA"] { await ctx.store.selectSymbol(symbol, page: .trade) }
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
            },
            SnapshotCase(name: "a163-se") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "se")
            },
            SnapshotCase(name: "a163-t") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "t")
            },
            SnapshotCase(name: "a163-or") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "or")
            },
            SnapshotCase(name: "a163-sound") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "sound")
            },
            SnapshotCase(name: "a163-time") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "time")
            },
            SnapshotCase(name: "a163-none") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "zzzzq")
            },
            SnapshotCase(name: "a163-scroll") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "co")
                _ = await ctx.windowController.commandPalettePopover.handlePaletteKey(KeyInputEvent(key: .arrowUp))
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-offline", gateway: .refuses(.gatewayProblem(.refused))) { ctx in
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                ctx.windowController.commandPalettePopover.setQuery("connection")
                ctx.windowController.syncFromStore()
            },
            SnapshotCase(name: "a163-hi-general-first") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .general, highlightTarget: "theme")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-general-last") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .general, highlightTarget: "mac.import")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-trading") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .trading, highlightTarget: "tif")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-notifications") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .notifications, highlightTarget: "notify.order")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-privacy") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .privacyAndSecurity, highlightTarget: "lockSound")
                await ctx.windowController.settingsWindowController.viewModel.lockStocks.refresh()
                ctx.windowController.settingsWindowController.reloadFromViewModel()
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-connection") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .connection, highlightTarget: "gateway.version")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            },
            SnapshotCase(name: "a163-hi-budget") { ctx in
                ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                ctx.store.openSettings(pane: .dataBudget, highlightTarget: "log")
                ctx.windowController.syncFromStore()
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            }
        ]

        let chineseCases: [SnapshotCase] = [
            SnapshotCase(name: "a163-zh-empty") { ctx in
                for symbol in ["SPY", "AAPL", "TSLA", "NVDA"] { await ctx.store.selectSymbol(symbol, page: .trade) }
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
            },
            SnapshotCase(name: "a163-zh-se") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "\u{8BBE}") // Set (Settings)
            },
            SnapshotCase(name: "a163-zh-none") { ctx in
                _ = await ctx.store.dispatchCommand(.portfolio)
                _ = await ctx.store.dispatchCommand(.search)
                ctx.windowController.syncFromStore()
                await Self.waitQuery(ctx, "zzzzq")
            }
        ]

        for item in englishCases {
            let record = try await SnapshotHarness.renderSingleCase(item, outputDirectory: outDir, language: .english)
            #expect(FileManager.default.fileExists(atPath: record.lightURL.path))
            #expect(FileManager.default.fileExists(atPath: record.darkURL.path))
            #expect(record.accessibility.issues.isEmpty, "\(item.name) a11y issues: \(record.accessibility.issues)")
        }
        for item in chineseCases {
            let record = try await SnapshotHarness.renderSingleCase(item, outputDirectory: outDir, language: .simplifiedChinese)
            #expect(FileManager.default.fileExists(atPath: record.lightURL.path))
            #expect(FileManager.default.fileExists(atPath: record.darkURL.path))
            #expect(record.accessibility.issues.isEmpty, "\(item.name) a11y issues: \(record.accessibility.issues)")
        }
    }
}
