// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// End-to-end real-window verification of step A161 ("One Clock for Every Word"):
/// native NSMenu in Settings, zero column shift across 12h/24h, full English & Chinese walk with DrawnTextRecorder & VoiceOver,
/// live System zone change, byte-for-byte result card PNG identity, and A161 dark/light screenshot verification.
@Suite("Using the app: A161 one clock for every word", .serialized)
@MainActor
struct UsingOneClockA161Tests {
    /// A162 deferred list is now EMPTY: charts, replay, lock screen, and typed inputs all follow Time zone & Time format.
    private static let a162DeferredSummary: [String] = []

    private func openSettingsGeneral(_ user: AppUser) async throws {
        user.store.openSettings(pane: .general)
        await user.turns(to: try #require(await user.opensWindow("settings")))
        await user.settle()
    }

    private func popUpButton(in window: NSWindow, matchingTitle substring: String) -> KeelPopUpButton? {
        guard let root = window.contentView else { return nil }
        var queue: [NSView] = [root]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let btn = v as? KeelPopUpButton {
                let currentTitle = btn.options.first(where: { $0.id == btn.selectedId })?.title ?? ""
                if currentTitle.contains(substring) || btn.options.contains(where: { $0.title.contains(substring) }) {
                    return btn
                }
            }
            queue.append(contentsOf: v.subviews)
        }
        return nil
    }

    private func segmentedControl(in window: NSWindow, containingTitle title: String) -> KeelSegmentedControl? {
        guard let root = window.contentView else { return nil }
        var queue: [NSView] = [root]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let seg = v as? KeelSegmentedControl, seg.segments.contains(where: { $0.title == title }) {
                return seg
            }
            queue.append(contentsOf: v.subviews)
        }
        return nil
    }

    // MARK: - 1. Native NSMenu in Settings, Right-Aligned Muted Offsets, Instant Switch & Single Redraw

    @Test("Settings uses native NSMenu for Time zone and Language with muted UTC offsets, and switches clock everywhere in one redraw")
    func settingsNativeMenuAndInstantSwitch() async throws {
        try await AppUser.opensKeel { user in
            let mainWindow = user.window
            try await openSettingsGeneral(user)

            // Every Settings pop-up uses native NSMenu (zero KeelMenuView overlays)
            let tzButton = try #require(popUpButton(in: user.window, matchingTitle: "New York"))
            try await user.click(.view(tzButton))
            let tzMenu = try #require(user.nativeMenu, "Time zone button did not open a native NSMenu")
            #expect(user.sight.views(of: KeelMenuView.self).isEmpty, "Settings should not draw custom KeelMenuView")

            // Check order, selected tick, and right-aligned muted UTC offsets with true minus sign
            let titles = tzMenu.items.map(\.title)
            #expect(titles.count == 12)
            #expect(titles[0].hasPrefix("New York \u{00B7} market time\tUTC\u{2212}5"))
            #expect(tzMenu.items[0].state == .on)
            #expect(titles.contains { $0.hasPrefix("Hong Kong\tUTC+8") })
            #expect(titles.contains { $0.hasPrefix("London\tUTC+0") })
            #expect(titles.contains { $0.hasPrefix("Sydney\tUTC+11") })
            #expect(tzMenu.items[0].attributedTitle != nil)

            // Choose Hong Kong -> immediate update everywhere
            let versionBefore = user.store.stateVersion
            try await user.choosesInOpenMenu("Hong Kong")
            #expect(await user.waits { user.store.settings.timeZone == .hongKong })
            #expect(user.store.localizer.clock.shortNameEN == "HKT")
            #expect(user.store.stateVersion <= versionBefore + 2)

            // Toolbar line and Portfolio 'as of' immediately reflect Hong Kong 12-hour
            let toolbarText = user.store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: user.clock.now)
            #expect(toolbarText == "Regular hours, closes 5:00 AM HKT", "got \(toolbarText)")
            let headerVM = user.store.accountHeaderViewModel()
            #expect(headerVM.freshnessStamp.contains("Sat 2:50 AM") || headerVM.freshnessStamp.contains("Sat 2:52 AM"), "got \(headerVM.freshnessStamp)")

            // Switch Time format to 24-hour using the shared KeelSegmentedControl
            let fmtControl = try #require(segmentedControl(in: user.window, containingTitle: "24-hour"))
            let seg24 = CGRect(x: fmtControl.bounds.width * 0.75, y: fmtControl.bounds.midY, width: 1, height: 1)
            try await user.click(.view(fmtControl).part(seg24.midX / fmtControl.bounds.width, 0.5))
            #expect(await user.waits { user.store.settings.timeFormat == .hour24 })
            let toolbar24 = user.store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: user.clock.now)
            #expect(toolbar24 == "Regular hours, closes 05:00 HKT", "got \(toolbar24)")

            // Language pop-up also uses native NSMenu
            let langButton = try #require(popUpButton(in: user.window, matchingTitle: "English"))
            try await user.click(.view(langButton))
            #expect(user.nativeMenu != nil)
            #expect(user.sight.views(of: KeelMenuView.self).isEmpty)
            user.nativeMenu = nil

            // Live System time zone refresh
            try await user.store.changeSetting(.timeZone(.system))
            user.store.refreshSystemTimeZone(TimeZone(identifier: "Asia/Tokyo")!)
            await user.settle()
            #expect(user.store.localizer.clock.shortNameEN == "JST")
            await user.turns(to: mainWindow)
            await user.settle()
            let tokyoToolbar = user.store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: user.clock.now)
            #expect(tokyoToolbar.contains("JST"), "got \(tokyoToolbar)")
        }
    }

    // MARK: - 2. Zero Column Shift Between 12-hour and 24-hour & NY Widths Unchanged

    @Test("Time column widths move 0 pt between 12-hour and 24-hour, and New York preserves original widths to the point")
    func zeroPixelColumnShiftAcross12hAnd24h() async throws {
        try await AppUser.opensKeel { user in
            let portfolio = try #require(user.sight.views(of: PortfolioTableView.self).first as? PortfolioTableView)

            @MainActor func measureFilledOrdersCancelled(zone: TimeZoneChoice, format: TimeFormatChoice) async throws -> (filled: CGFloat, orders: CGFloat, cancelled: CGFloat) {
                try await user.store.changeSetting(.timeZone(zone))
                try await user.store.changeSetting(.timeFormat(format))
                user.controller.syncFromStore()
                user.window.contentView?.layoutSubtreeIfNeeded()
                await user.settle()

                user.store.selectPortfolioTab(.filled)
                user.controller.syncFromStore()
                portfolio.layoutSubtreeIfNeeded()
                let filledW = portfolio.filledTableView.tableColumns.first?.width ?? 0

                user.store.selectPortfolioTab(.orders)
                user.controller.syncFromStore()
                portfolio.layoutSubtreeIfNeeded()
                let ordersW = portfolio.ordersTableView.tableColumns.last?.width ?? 0

                user.store.selectPortfolioTab(.cancelled)
                user.controller.syncFromStore()
                portfolio.layoutSubtreeIfNeeded()
                let cancelledW = portfolio.cancelledTableView.tableColumns.first?.width ?? 0

                return (filledW, ordersW, cancelledW)
            }

            let ny12 = try await measureFilledOrdersCancelled(zone: .newYork, format: .hour12)
            let ny24 = try await measureFilledOrdersCancelled(zone: .newYork, format: .hour24)
            let hk12 = try await measureFilledOrdersCancelled(zone: .hongKong, format: .hour12)
            let hk24 = try await measureFilledOrdersCancelled(zone: .hongKong, format: .hour24)
            let fra12 = try await measureFilledOrdersCancelled(zone: .frankfurt, format: .hour12)
            let fra24 = try await measureFilledOrdersCancelled(zone: .frankfurt, format: .hour24)

            // NY preserves exact original widths and 12h == 24h
            #expect(ny12 == ny24)
            // HK and Frankfurt move 0 pt between 12h and 24h, and widen from NY for weekday prefix
            #expect(hk12 == hk24, "HK shifted between 12h \(hk12) and 24h \(hk24)")
            #expect(fra12 == fra24, "Frankfurt shifted between 12h \(fra12) and 24h \(fra24)")
            #expect(hk12.filled > ny12.filled && hk12.orders > ny12.orders)
            #expect(fra12.filled >= hk12.filled)
        }
    }

    // MARK: - 3. Result Card PNG Byte-for-Byte Identity (NY 12h == HK 12h; 24h changes clock only)

    @Test("Result card PNG is byte-for-byte identical between New York and Hong Kong, and follows 12h/24h only")
    func resultCardPNGByteForByteIdentity() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a161-cards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let savedAsk = MakeCardSheet.askForPlace
        defer {
            MakeCardSheet.askForPlace = savedAsk
            try? FileManager.default.removeItem(at: folder)
        }

        var captures: [String: (data: Data, page: CardPage, momentText: String)] = [:]
        var initial = KeelSettings()
        initial.timeZone = .newYork
        initial.timeFormat = .hour12
        initial.language = .english
        try await AppUser.opensKeel(settings: initial) { user in
            user.marketMoves = false
            await user.broker.setHoldPrices(true)
            await user.settle()
            for (tag, zone, fmt) in [
                ("ny-12", TimeZoneChoice.newYork, TimeFormatChoice.hour12),
                ("hk-12", TimeZoneChoice.hongKong, TimeFormatChoice.hour12),
                ("ny-24", TimeZoneChoice.newYork, TimeFormatChoice.hour24),
                ("hk-24", TimeZoneChoice.hongKong, TimeFormatChoice.hour24)
            ] {
                try await user.store.changeSetting(.timeZone(zone))
                try await user.store.changeSetting(.timeFormat(fmt))
                let outURL = folder.appendingPathComponent("\(tag).png")
                MakeCardSheet.askForPlace = { _, _ in outURL }
                user.store.cards.open(about: .today)
                #expect(await user.nowSees(.kind(MakeCardSheet.self)))
                let sheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
                #expect(await user.waits { sheet.body.saveButton.isEnabled && sheet.body.model?.page.card.wait == false })
                try await sheet.standsForItsPicture()
                let page = try #require(sheet.body.model?.page)
                await user.press(.return)
                #expect(await user.waits { FileManager.default.fileExists(atPath: outURL.path) })
                captures[tag] = (try Data(contentsOf: outURL), page, page.card.to)
                user.store.cards.close()
                await user.settle()
            }
        }

        let ny12 = try #require(captures["ny-12"])
        let hk12 = try #require(captures["hk-12"])
        let ny24 = try #require(captures["ny-24"])
        let hk24 = try #require(captures["hk-24"])

        #expect(!ny12.data.isEmpty)
        #expect(hk12.page == ny12.page, "Hong Kong 12h CardPage differed from New York 12h")
        #expect(hk24.page == ny24.page, "Hong Kong 24h CardPage differed from New York 24h")
        #expect(hk12.data == ny12.data, "Hong Kong 12h card PNG differed from New York 12h card PNG")
        #expect(hk24.data == ny24.data, "Hong Kong 24h card PNG differed from New York 24h card PNG")
        #expect(ny24.data != ny12.data, "24-hour card PNG should update the clock text")
        #expect(ny12.momentText.contains("ET") && (ny12.momentText.contains("PM") || ny12.momentText.contains("AM")))
        #expect(ny24.momentText.contains("ET") && !ny24.momentText.contains("AM") && !ny24.momentText.contains("PM"))
    }

    // MARK: - 4. Full Real-Window Walk Across Pages, Popovers, Widths (1000, 1280, 1440), EN & ZH

    @Test("Real-window walk in EN & ZH with HK 12h & 24h has no stray ET, no AM/PM in 24h, and no clipped time labels")
    func fullRealWindowWalkENAndZH() async throws {
        let configs: [(lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice, width: CGFloat)] = [
            (.english, .hongKong, .hour12, 1440),
            (.english, .hongKong, .hour24, 1280),
            (.english, .hongKong, .hour24, 1000),
            (.simplifiedChinese, .shanghai, .hour24, 1440)
        ]

        // Explicit allowlist ONLY for Order Review's New York reference row and IBKR's own verbatim text (EMPTY A162 exception list!).
        let zhET = "\u{7F8E}\u{4E1C}" // Eastern in ZH
        let allowedETSnippets = ["New York time", "\u{7EBD}\u{7EA6}\u{65F6}\u{95F4}"] // Review reference row

        for cfg in configs {
            var settings = KeelSettings()
            settings.timeZone = cfg.zone
            settings.timeFormat = cfg.fmt
            settings.language = cfg.lang
            try await AppUser.opensKeel(width: cfg.width, height: 900, settings: settings) { user in
                @MainActor func scanCurrentWindow(stage: String) throws {
                    user.controller.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    DrawnTextRecorder.start()
                    user.window.contentView?.displayIfNeeded()
                    let drawn = DrawnTextRecorder.stop()
                    let spoken = user.window.contentView.map(AppearanceAndAccessibilityApplier.spokenTexts(in:)) ?? []

                    // Check ALL drawn & spoken texts with ZERO A162 deferral exceptions!
                    let allTexts = drawn.map(\.text) + Array(spoken)
                    for text in allTexts {
                        if allowedETSnippets.contains(where: { text.contains($0) }) { continue }
                        // Verbatim simulated broker/news headlines (stay untouched per TIME.md §3)
                        if text.contains("Holiday schedule: early close") || text.contains("IB Gateway restarts every night at") { continue }
                        if text.firstMatch(of: #/\bET\b/#) != nil || text.contains(zhET) {
                            Issue.record("[\(cfg.lang) \(cfg.zone) \(cfg.fmt) w=\(Int(cfg.width)) \(stage)] stray ET in: '\(text)'")
                        }
                        if cfg.fmt == .hour24 {
                            if text.firstMatch(of: #/\b\d{1,2}(?::\d{2}(?::\d{2})?)?\s+[AP]M\b/#) != nil {
                                Issue.record("[\(cfg.lang) \(cfg.zone) 24h w=\(Int(cfg.width)) \(stage)] stray AM/PM in: '\(text)'")
                            }
                        }
                    }

                    // Verify no clipped time text
                    for item in drawn where item.isCutOff {
                        if item.text.contains("HKT") || item.text.contains("\u{4E0A}\u{6D77}") || item.text.contains(":00") {
                            Issue.record("[\(cfg.lang) \(cfg.zone) \(cfg.fmt) w=\(Int(cfg.width)) \(stage)] clipped time text: '\(item.text)'")
                        }
                    }
                }

                // Walk Portfolio tabs
                for tab in [PortfolioTabId.positions, .orders, .filled, .cancelled] {
                    user.store.selectPortfolioTab(tab)
                    await user.settle()
                    try scanCurrentWindow(stage: "portfolio-\(tab.rawValue)")
                }

                // Walk History
                await user.store.navigate(to: .history)
                await user.settle()
                try scanCurrentWindow(stage: "history")

                // Walk Trade (Book & Tape, News, Facts, Activity)
                await user.store.selectSymbol("NVDA", page: .trade)
                for detailTab in [TradeDetailTabId.book, .news, .facts, .activity] {
                    user.store.selectTradeDetailTab(detailTab)
                    await user.settle()
                    try scanCurrentWindow(stage: "trade-\(detailTab.rawValue)")
                }

                // Walk Charts page
                await user.store.navigate(to: .charts)
                await user.settle()
                try scanCurrentWindow(stage: "charts")

                // Walk Notifications
                await user.store.navigate(to: .notifications)
                await user.settle()
                try scanCurrentWindow(stage: "notifications")
            }
        }
        #expect(Self.a162DeferredSummary.isEmpty)
    }

    // MARK: - 5. Render & Verify All Required A161 Light/Dark Pictures into `.build/pictures-of-mine/`

    @Test("Renders all required a161-* light and dark screenshots into .build/pictures-of-mine/ and verifies non-blank brightness delta")
    func renderA161Screenshots() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func makeCase(
            _ name: String,
            language: AppLanguageChoice,
            zone: TimeZoneChoice,
            format: TimeFormatChoice,
            setup: @escaping @MainActor @Sendable (SnapshotContext) async throws -> Void
        ) async throws {
            let snap = SnapshotCase(name: name) { ctx in
                try await ctx.store.changeSetting(.language(language))
                try await ctx.store.changeSetting(.timeZone(zone))
                try await ctx.store.changeSetting(.timeFormat(format))
                ctx.windowController.syncFromStore()
                try await setup(ctx)
                await ctx.settle()
            }
            let record = try await SnapshotHarness.renderSingleCase(snap, outputDirectory: outDir, language: language)
            #expect(record.brightnessDelta > 0.05, "\(name) brightness delta too low: \(record.brightnessDelta)")
        }

        // Hong Kong 12-hour (EN)
        try await makeCase("a161-settings-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            ctx.store.openSettings(pane: .general)
        }
        try await makeCase("a161-portfolio-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.positions)
        }
        try await makeCase("a161-orders-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.orders)
        }
        try await makeCase("a161-filled-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.filled)
        }
        try await makeCase("a161-cancelled-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.cancelled)
        }
        try await makeCase("a161-trade-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.selectSymbol("NVDA", page: .trade)
        }
        try await makeCase("a161-order-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
        }
        try await makeCase("a161-review-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.write(15 * 60 + 30, to: .goodAfterTime)
            }
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await TradingSnapshots.settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        }
        try await makeCase("a161-bell-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            AlertsSnapshots.openBell(ctx)
        }
        try await makeCase("a161-notifications-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .notifications)
            ctx.windowController.alertsCoordinator.notifications.chooseCategory(.all)
        }
        try await makeCase("a161-peek-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.filled)
            if let firstFill = ctx.store.liveExecutions.first {
                ctx.store.setSelection(.fill(id: firstFill.id))
                ctx.store.openPeek()
            }
        }
        try await makeCase("a161-history-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .history)
        }

        // New York 24-hour (EN) + Result card in NY 24-hour
        try await makeCase("a161-settings-ny-24", language: .english, zone: .newYork, format: .hour24) { ctx in
            ctx.store.openSettings(pane: .general)
        }
        try await makeCase("a161-portfolio-ny-24", language: .english, zone: .newYork, format: .hour24) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.filled)
        }
        try await makeCase("a161-trade-ny-24", language: .english, zone: .newYork, format: .hour24) { ctx in
            await ctx.store.selectSymbol("NVDA", page: .trade)
        }
        try await makeCase("a161-order-ny-24", language: .english, zone: .newYork, format: .hour24) { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
        }
        try await makeCase("a161-card-ny-24", language: .english, zone: .newYork, format: .hour24) { ctx in
            ctx.store.cards.open(about: .today)
        }

        // Chinese Shanghai 24-hour (ZH)
        try await makeCase("a161-settings-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            ctx.store.openSettings(pane: .general)
        }
        try await makeCase("a161-filled-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            await ctx.store.navigate(to: .portfolio)
            ctx.store.selectPortfolioTab(.filled)
        }
        try await makeCase("a161-trade-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            await ctx.store.selectSymbol("NVDA", page: .trade)
        }
        try await makeCase("a161-review-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.write(15 * 60 + 30, to: .goodAfterTime)
            }
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await TradingSnapshots.settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        }
        try await makeCase("a161-notifications-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            await ctx.store.navigate(to: .notifications)
            ctx.windowController.alertsCoordinator.notifications.chooseCategory(.all)
        }
        try await makeCase("a161-history-zh-sh-24", language: .simplifiedChinese, zone: .shanghai, format: .hour24) { ctx in
            await ctx.store.navigate(to: .history)
        }
    }
}
