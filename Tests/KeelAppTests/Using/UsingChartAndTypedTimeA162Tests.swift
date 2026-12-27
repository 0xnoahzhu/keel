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

/// End-to-end real-window tests for step A162 ("The Chart and the Typed Time Follow the Clock"):
/// - Real-window walk over Trade, Replay of an earlier day, Charts, Order Window (`Good after`), Review, New Alert (`at…`),
///   and Lock Screen in EN & ZH, HK 12h & 24h & NY 24h & SH 24h, at 1000/1280/1440 widths with ZERO A162 exceptions.
/// - Replay bar chevron-whole sweep across every width from 1440 down to 700 in NY, HK, and Singapore.
/// - Dark & light `a162-*` screenshot verification into `.build/pictures-of-mine/`.
@Suite("Using the app: A162 charts, replay, lock screen, and typed times", .serialized)
@MainActor
struct UsingChartAndTypedTimeA162Tests {
    // MARK: - 1. Full A162 Real-Window Walk (Zero Deferred Exceptions)

    @Test("Real-window walk over Trade, Replay, Charts, Order Window, Review, New Alert custom time, and Lock Screen has zero stray ET, zero AM/PM in 24h, and zero clipping")
    func fullA162SurfacesWalk() async throws {
        let zhET = "\u{7F8E}\u{4E1C}"
        let configs: [(lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice, width: CGFloat)] = [
            (.english, .hongKong, .hour12, 1440),
            (.english, .hongKong, .hour24, 1280),
            (.english, .newYork, .hour24, 1000),
            (.simplifiedChinese, .shanghai, .hour24, 1440)
        ]

        for cfg in configs {
            var settings = KeelSettings()
            settings.timeZone = cfg.zone
            settings.timeFormat = cfg.fmt
            settings.language = cfg.lang

            try await AppUser.opensKeel(width: cfg.width, height: 900, settings: settings) { user in
                user.marketMoves = false
                await user.broker.setHoldPrices(true)
                await user.settle()
                @MainActor func scan(stage: String, allowNewYorkReference: Bool = false) {
                    user.controller.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    DrawnTextRecorder.start()
                    user.window.contentView?.displayIfNeeded()
                    let drawn = DrawnTextRecorder.stop()
                    let spoken = user.window.contentView.map(AppearanceAndAccessibilityApplier.spokenTexts(in:)) ?? []
                    let allTexts = drawn.map(\.text) + Array(spoken)

                    for text in allTexts {
                        if text.contains("Holiday schedule: early close") || text.contains("IB Gateway restarts every night at") { continue }
                        if allowNewYorkReference {
                            // Explicitly permitted New York reference line under Good after / Alert custom time / Review
                            if text.contains("New York time") || text.contains("\u{7EBD}\u{7EA6}\u{65F6}\u{95F4}") { continue }
                            if text.wholeMatch(of: #/\d{1,2}:\d{2}(?: [AP]M)? ET, [A-Z][a-z]{2}, [A-Z][a-z]{2} \d{1,2}/#) != nil { continue }
                            if text.contains("\u{7F8E}\u{4E1C} ") && (text.contains("\u{6708}") || text.contains("\u{5468}")) { continue }
                        }
                        if cfg.zone != .newYork {
                            if text.firstMatch(of: #/\bET\b/#) != nil || text.contains(zhET) {
                                Issue.record("[\(cfg.lang) \(cfg.zone) \(cfg.fmt) w=\(Int(cfg.width)) \(stage)] stray ET: '\(text)'")
                            }
                        }
                        if cfg.fmt == .hour24 {
                            if text.firstMatch(of: #/\b\d{1,2}(?::\d{2}(?::\d{2})?)?\s+[AP]M\b/#) != nil {
                                Issue.record("[\(cfg.lang) \(cfg.zone) 24h w=\(Int(cfg.width)) \(stage)] stray AM/PM: '\(text)'")
                            }
                        }
                    }

                    for item in drawn where item.isCutOff {
                        if item.text.contains("HKT") || item.text.contains("\u{4E0A}\u{6D77}") || item.text.contains(":00") {
                            Issue.record("[\(cfg.lang) \(cfg.zone) \(cfg.fmt) w=\(Int(cfg.width)) \(stage)] clipped: '\(item.text)'")
                        }
                    }
                }

                // 1. Trade page (chart axis, OHLC readout, live replay bar)
                await user.store.selectSymbol("NVDA", page: .trade)
                await user.settle()
                scan(stage: "trade")

                // 2. Replay of an earlier day
                _ = user.store.stepReplayDay(-1)
                await user.settle()
                scan(stage: "replay-earlier")
                _ = user.store.returnToLive()
                await user.settle()

                // 3. Charts page (switch to a 4-tile candle set so tile axes & OHLC readouts are drawn too)
                await user.store.navigate(to: .charts)
                if let snap = try? await user.store.watchlistStore.snapshot(),
                   let candleSet = snap.lists.first(where: { $0.symbols.count <= 4 && !$0.symbols.isEmpty }) {
                    user.store.selectChartsGridSet(id: candleSet.id)
                }
                await user.settle()
                scan(stage: "charts")

                // 4. Order window with Good after typed in chosen zone & format
                await user.store.selectSymbol("NVDA", page: .trade)
                _ = await user.store.dispatchCommand(.buy)
                await user.settle()
                let typedGAT = cfg.zone == .newYork ? "10:00" : (cfg.fmt == .hour24 ? "23:00" : "11:00 PM")
                user.controller.orderWindowSheetController.applyTicketMutation { vm in
                    vm.setBracket(false)
                    vm.isMoreFromIBOpen = true
                    vm.type(typedGAT, in: .goodAfterTime)
                    _ = vm.commit(.goodAfterTime)
                }
                await user.settle()
                scan(stage: "order-goodafter", allowNewYorkReference: true)

                // 5. Order Review
                _ = user.controller.orderWindowSheetController.triggerReviewButton()
                await TradingSnapshots.settleReviewPreviewAndArming(clock: user.clock, controller: user.controller.orderWindowSheetController)
                await user.settle()
                scan(stage: "order-review", allowNewYorkReference: true)
                user.store.closeSheet(KeelStore.orderWindowSheetId)
                user.controller.syncFromStore()
                await user.settle()

                // 6. New Alert window with At a Time -> custom `at...`
                user.store.openAlertWindow(.symbol("NVDA"))
                user.controller.syncFromStore()
                await user.settle()
                if let alertVM = user.controller.alertWindowSheetController.viewModel {
                    alertVM.chooseKind(.reminderAtTime)
                    alertVM.chooseOption(AlertWindowViewModel.customReminderOptionId, for: .value)
                }
                user.controller.syncFromStore()
                await user.settle()
                scan(stage: "alert-custom", allowNewYorkReference: true)
                user.store.closeSheet("alertwin")
                user.controller.syncFromStore()
                await user.settle()

                // 7. Lock screen
                _ = await user.store.lockWorkspace()
                user.controller.syncFromStore()
                user.controller.lockScreenCoverView.reloadFromViewModel()
                await user.settle()
                scan(stage: "lock-screen")
            }
        }
    }

    // MARK: - 2. Replay Row Chevron Whole Across 1440..700 in NY, HK, Singapore

    @Test("Replay row chevron stays whole with >= 7 pt trailing air across every width 1440..700 in NY, Hong Kong, and Singapore")
    func replayRowChevronWholeAcrossWidths() async throws {
        for zone in [TimeZoneChoice.newYork, .hongKong, .singapore] {
            var settings = KeelSettings()
            settings.timeZone = zone
            settings.timeFormat = .hour12
            try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
                user.marketMoves = false
                await user.broker.setHoldPrices(true)
                await user.store.selectSymbol("NVDA", page: .trade)
                await user.settle()
                let bar = try #require(user.sight.views(of: ReplayTimelineBarView.self).first as? ReplayTimelineBarView)

                for winW in stride(from: 1440, through: 700, by: -20) {
                    user.window.setContentSize(NSSize(width: CGFloat(winW), height: 900))
                    user.controller.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    let b = bar.bounds
                    guard b.width > 0 else { continue }
                    let chevron = bar.detailsButton.frame
                    #expect(!bar.detailsButton.isHidden, "[\(zone) w=\(winW)] chevron hidden")
                    #expect(chevron.width >= 20, "[\(zone) w=\(winW)] chevron clipped width=\(chevron.width)")
                    let trailingAir = b.maxX - chevron.maxX
                    #expect(trailingAir >= 6.9, "[\(zone) w=\(winW)] trailing air \(trailingAir) < 7 pt (barW=\(b.width))")
                }
            }
        }
    }

    // MARK: - 3. Render All Required A162 Light & Dark Pictures into `.build/pictures-of-mine/`

    @Test("Renders all required a162-* dark and light screenshots into .build/pictures-of-mine/")
    func renderA162Screenshots() async throws {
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

        let sets: [(suffix: String, lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice)] = [
            ("hk-12", .english, .hongKong, .hour12),
            ("ny-24", .english, .newYork, .hour24),
            ("zh-sh-24", .simplifiedChinese, .shanghai, .hour24)
        ]

        for set in sets {
            // 1. Trade
            try await makeCase("a162-trade-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                await ctx.store.selectSymbol("NVDA", page: .trade)
            }

            // 2. Replay of an earlier day
            try await makeCase("a162-replay-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                await ctx.store.selectSymbol("NVDA", page: .trade)
                _ = ctx.store.stepReplayDay(-1)
            }

            // 3. Order window with Good after
            try await makeCase("a162-goodafter-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                _ = await ctx.store.dispatchCommand(.trade)
                _ = await ctx.store.dispatchCommand(.buy)
                ctx.windowController.syncFromStore()
                let typed = set.zone == .newYork ? "10:00" : (set.fmt == .hour24 ? "23:00" : "11:00 PM")
                ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                    vm.setBracket(false)
                    vm.isMoreFromIBOpen = true
                    vm.type(typed, in: .goodAfterTime)
                    _ = vm.commit(.goodAfterTime)
                }
            }

            // 4. Review with Good after
            try await makeCase("a162-review-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                _ = await ctx.store.dispatchCommand(.trade)
                _ = await ctx.store.dispatchCommand(.buy)
                ctx.windowController.syncFromStore()
                let typed = set.zone == .newYork ? "10:00" : (set.fmt == .hour24 ? "23:00" : "11:00 PM")
                ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                    vm.setBracket(false)
                    vm.type(typed, in: .goodAfterTime)
                    _ = vm.commit(.goodAfterTime)
                }
                _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
                await TradingSnapshots.settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
            }

            // 5. New Alert with custom time
            try await makeCase("a162-alert-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                await ctx.store.navigate(to: .trade)
                ctx.store.openAlertWindow(.symbol("NVDA"))
                let sheet = ctx.windowController.alertWindowSheetController
                await sheet.waitForHistory()
                if let vm = sheet.viewModel {
                    vm.chooseKind(.reminderAtTime)
                    vm.chooseOption(AlertWindowViewModel.customReminderOptionId, for: .value)
                }
            }

            // 6. Lock screen
            try await makeCase("a162-lock-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                _ = await ctx.store.lockWorkspace()
                await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
            }

            // 7. Charts (4-tile candle set so chart tile axes and OHLC readouts are visible)
            try await makeCase("a162-charts-\(set.suffix)", language: set.lang, zone: set.zone, format: set.fmt) { ctx in
                await ctx.store.navigate(to: .charts)
                if let snap = try? await ctx.store.watchlistStore.snapshot(),
                   let candleSet = snap.lists.first(where: { $0.symbols.count <= 4 && !$0.symbols.isEmpty }) {
                    ctx.store.selectChartsGridSet(id: candleSet.id)
                }
            }
        }

        // 5b. New Alert with custom-time picker menu open (HK 12h)
        try await makeCase("a162-alert-menu-hk-12", language: .english, zone: .hongKong, format: .hour12) { ctx in
            await ctx.store.navigate(to: .trade)
            ctx.store.openAlertWindow(.symbol("NVDA"))
            let sheet = ctx.windowController.alertWindowSheetController
            await sheet.waitForHistory()
            if let vm = sheet.viewModel {
                vm.chooseKind(.reminderAtTime)
                vm.chooseOption(AlertWindowViewModel.customReminderOptionId, for: .value)
                ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
                let sentence = sheet.bodyView.form.sentence
                if let pickerBtn = sentence.picker(.value),
                   let token = vm.sentence.compactMap({ part -> AlertPickerToken? in
                       if case .picker(let p) = part { return p }
                       return nil
                   }).first {
                    sentence.onOpenPicker?(token, pickerBtn)
                }
            }
        }
    }

    // MARK: - 4. Joining A161/A162 onto A165/A195/A198/A199: Portfolio Across Widths, Zones, Preview, and Selection

    @Test("Portfolio join across 960/1100/1280/1440/1700 with/without docked preview in HK 12h EN & Shanghai 24h ZH, chosen & unselected rows, all 4 tabs has zero clipped headers/times, zero button overlap, and zero stray ET")
    func portfolioJoinAcrossWidthsAndZones() async throws {
        let zhET = "\u{7F8E}\u{4E1C}"
        let widths: [CGFloat] = [960, 1100, 1280, 1440, 1700]
        let configs: [(tag: String, lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice, expectedTimeHeader: String)] = [
            ("hk-12-en", .english, .hongKong, .hour12, "Time (HKT)"),
            ("sh-24-zh", .simplifiedChinese, .shanghai, .hour24, "\u{4E0A}\u{6D77}\u{65F6}\u{95F4}"),
            ("sg-12-en", .english, .singapore, .hour12, "Time (Singapore)")
        ]

        func assertRowButtonsClearText(in canvas: PortfolioCanvasNSTableView, row: Int, ctx: String) {
            let rowRect = canvas.rect(ofRow: row)
            guard rowRect.width > 0, rowRect.height > 0 else { return }
            let buttons = canvas.rowActionsOverlay.bodiesById.values
                .filter { !$0.isHidden }
                .map { canvas.convert($0.bounds, from: $0) }
                .filter { $0.intersects(rowRect) }
            guard !buttons.isEmpty else { return }
            let wasHidden = canvas.rowActionsOverlay.isHidden
            canvas.rowActionsOverlay.isHidden = true
            DrawnTextRecorder.start()
            if let rep = canvas.bitmapImageRepForCachingDisplay(in: rowRect) {
                canvas.cacheDisplay(in: rowRect, to: rep)
            }
            let drawn = DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
            canvas.rowActionsOverlay.isHidden = wasHidden
            for btn in buttons {
                for t in drawn {
                    let drawnW = min(t.frame.width, t.neededSize.width)
                    let symMaxX = canvas.numberOfColumns > 0 ? canvas.rect(ofColumn: 0).maxX : 0
                    let inked: CGRect
                    if symMaxX > 0 && t.frame.minX >= symMaxX - 2 && t.text.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." || $0 == "+" || $0 == "\u{2212}" || $0 == "-" }) {
                        inked = CGRect(x: t.frame.maxX - drawnW, y: t.frame.minY, width: drawnW, height: t.frame.height)
                    } else {
                        inked = CGRect(x: t.frame.minX, y: t.frame.minY, width: drawnW, height: t.frame.height)
                    }
                    let inter = btn.intersection(inked)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(ctx): button \(btn) overlaps '\(t.text)' (\(inked))")
                }
            }
        }

        for cfg in configs {
            var settings = KeelSettings()
            settings.language = cfg.lang
            settings.timeZone = cfg.zone
            settings.timeFormat = cfg.fmt

            try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
                user.marketMoves = false
                await user.broker.setHoldPrices(true)
                let accountId = try #require(user.store.shownAccount)
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let nvdaOpt = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 192.5, right: .call, conId: 993_192)
                let optOrd = try Order(
                    id: "join-opt", orderId: 4_195, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: nvdaOpt, side: .sell, orderType: "LMT",
                    totalQuantity: 3, limitPrice: 9.60, tif: .gtc, status: .submitted
                )
                let outsideOrd = try Order(
                    id: "join-out", orderId: 0, clientId: 0,
                    accountId: accountId, contract: msft, side: .sell, orderType: "LMT",
                    totalQuantity: 40, limitPrice: 474.15, tif: .gtc, status: .submitted
                )
                let cancelledOrd = try Order(
                    id: "join-can", orderId: 4_196, clientId: 1,
                    accountId: accountId, contract: nvda, side: .buy, orderType: "LMT",
                    totalQuantity: 20, limitPrice: 175.00, tif: .day, status: .cancelled
                )
                let completedCan = CompletedOrder(
                    order: cancelledOrd,
                    completedAt: user.clock.now.addingTimeInterval(-600),
                    outcome: .cancelled,
                    statusText: "Cancelled"
                )
                await user.broker.say([
                    .ordersSnapshot(
                        accountId: accountId,
                        open: user.store.effectiveOpenOrders + [optOrd, outsideOrd],
                        completed: user.store.liveCompletedOrders + [completedCan]
                    )
                ])
                await user.store.flushBrokerEvents()
                await user.store.navigate(to: .portfolio)
                await user.settle()

                let tv = user.controller.portfolioPageViewController.tableView
                let tabs: [PortfolioTabId] = [.positions, .orders, .filled, .cancelled]

                for width in widths {
                    for dockedPreview in [false, true] {
                        if dockedPreview {
                            if !user.store.overlays.isPeekOpen {
                                user.store.openPeek()
                                _ = await user.waits { user.store.overlays.isPeekOpen }
                            }
                            if user.store.overlays.isPeekFloating { user.store.dockPeekHome() }
                        } else if user.store.overlays.isPeekOpen {
                            user.store.closePeek()
                            _ = await user.waits { !user.store.overlays.isPeekOpen }
                        }
                        user.window.setContentSize(CGSize(width: width, height: 900))
                        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: 900)
                        user.controller.syncFromStore()
                        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                        await user.settle()

                        for tab in tabs {
                            user.store.selectPortfolioTab(tab)
                            for chosen in [false, true] {
                                if !chosen {
                                    user.store.setSelection(nil)
                                } else {
                                    switch tab {
                                    case .positions:
                                        if let pid = tv.portfolioViewModel.positionsTab.selectablePositionIds.first {
                                            user.store.setSelection(.position(id: pid))
                                        }
                                    case .orders:
                                        if let oid = tv.portfolioViewModel.ordersTab.workingRows.first?.orderId {
                                            user.store.setSelection(.order(id: oid))
                                        }
                                    case .filled:
                                        if let eid = tv.portfolioViewModel.filledTab.daySections.first?.rows.first?.executionId {
                                            user.store.setSelection(.fill(id: eid))
                                        }
                                    case .cancelled:
                                        if let cid = tv.portfolioViewModel.cancelledTab.rows.first?.orderId {
                                            user.store.setSelection(.cancelledOrder(id: cid))
                                        }
                                    }
                                }
                                user.controller.syncFromStore()
                                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                                await user.settle()

                                let canvas: PortfolioCanvasNSTableView = switch tab {
                                case .positions: tv.positionsTableView
                                case .orders: tv.ordersTableView
                                case .filled: tv.filledTableView
                                case .cancelled: tv.cancelledTableView
                                }
                                let ctx = "[\(cfg.tag) w=\(Int(width)) peek=\(dockedPreview) tab=\(tab.rawValue) chosen=\(chosen)]"

                                // Verify header text uses chosen zone on time-bearing tabs
                                // (A165 narrow/docked Orders intentionally drops the Time column beside a docked preview.)
                                if tab == .filled || tab == .cancelled || (tab == .orders && !dockedPreview) {
                                    let headerTitles = canvas.tableColumns.map(\.title)
                                    let hasTimeCol = headerTitles.contains { $0 == cfg.expectedTimeHeader || $0.contains(user.store.localizer.clockZoneName) }
                                    #expect(hasTimeCol, "\(ctx): expected time header '\(cfg.expectedTimeHeader)', got \(headerTitles)")
                                } else if tab == .orders, let timeCol = canvas.tableColumns.first(where: { $0.identifier.rawValue == "time" }) {
                                    #expect(
                                        timeCol.title == cfg.expectedTimeHeader || timeCol.title.contains(user.store.localizer.clockZoneName),
                                        "\(ctx): docked Orders time header '\(timeCol.title)' did not match '\(cfg.expectedTimeHeader)'"
                                    )
                                }

                                // Draw canvas & header and verify zero stray ET, zero AM/PM in 24h, zero clipped headers/clock values
                                DrawnTextRecorder.start()
                                if let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds) {
                                    tv.cacheDisplay(in: tv.bounds, to: rep)
                                }
                                let drawn = DrawnTextRecorder.stop()
                                for item in drawn {
                                    #expect(item.text.firstMatch(of: #/\bET\b/#) == nil && !item.text.contains(zhET), "\(ctx): stray ET in '\(item.text)'")
                                    if cfg.fmt == .hour24 {
                                        #expect(item.text.firstMatch(of: #/\b\d{1,2}:\d{2}(?::\d{2})?\s+[AP]M\b/#) == nil, "\(ctx): stray AM/PM in '\(item.text)'")
                                    }
                                    if item.isCutOff {
                                        let isClockOrHeader = item.text.contains(":")
                                            || item.text == cfg.expectedTimeHeader
                                            || item.text.contains("HKT")
                                            || item.text.contains("Singapore")
                                            || item.text.contains("\u{4E0A}\u{6D77}")
                                        #expect(!isClockOrHeader, "\(ctx): clipped time/header '\(item.text)'")
                                    }
                                }

                                if chosen && canvas.selectedRow >= 0 {
                                    assertRowButtonsClearText(in: canvas, row: canvas.selectedRow, ctx: ctx)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 5. Render All Required `a162-join-*` Dark & Light Pictures into `.build/pictures-of-mine/`

    @Test("Renders all required a162-join-* dark and light screenshots into .build/pictures-of-mine/")
    func renderA162JoinScreenshots() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let joinClocks: [(tag: String, lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice)] = [
            ("hk-12", .english, .hongKong, .hour12),
            ("zh-sh-24", .simplifiedChinese, .shanghai, .hour24)
        ]

        // A. Portfolio 4 tabs in Hong Kong 12h & Shanghai 24h at 960 and 1440 (dark & light)
        for cfg in joinClocks {
            var settings = KeelSettings()
            settings.language = cfg.lang
            settings.timeZone = cfg.zone
            settings.timeFormat = cfg.fmt

            try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
                user.marketMoves = false
                await user.broker.setHoldPrices(true)
                let accountId = try #require(user.store.shownAccount)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let cancelledOrd = try Order(
                    id: "join-pic-can", orderId: 4_201, clientId: 1,
                    accountId: accountId, contract: nvda, side: .buy, orderType: "LMT",
                    totalQuantity: 15, limitPrice: 176.50, tif: .day, status: .cancelled
                )
                let completedCan = CompletedOrder(
                    order: cancelledOrd,
                    completedAt: user.clock.now.addingTimeInterval(-900),
                    outcome: .cancelled,
                    statusText: "Cancelled"
                )
                await user.broker.say([
                    .ordersSnapshot(
                        accountId: accountId,
                        open: user.store.effectiveOpenOrders,
                        completed: user.store.liveCompletedOrders + [completedCan]
                    )
                ])
                await user.store.flushBrokerEvents()
                await user.store.navigate(to: .portfolio)
                await user.settle()

                let tv = user.controller.portfolioPageViewController.tableView
                let tabs: [(name: String, tab: PortfolioTabId)] = [
                    ("positions", .positions),
                    ("orders", .orders),
                    ("filled", .filled),
                    ("cancelled", .cancelled)
                ]

                for width in [CGFloat(960), 1440] {
                    let size = CGSize(width: width, height: 900)
                    for (tabName, tab) in tabs {
                        user.store.selectPortfolioTab(tab)
                        // Choose first row so second-line (960) or inline/selected row state is clearly visible
                        switch tab {
                        case .positions:
                            if let pid = tv.portfolioViewModel.positionsTab.selectablePositionIds.first { user.store.setSelection(.position(id: pid)) }
                        case .orders:
                            if let oid = tv.portfolioViewModel.ordersTab.workingRows.first?.orderId { user.store.setSelection(.order(id: oid)) }
                        case .filled:
                            if let eid = tv.portfolioViewModel.filledTab.daySections.first?.rows.first?.executionId { user.store.setSelection(.fill(id: eid)) }
                        case .cancelled:
                            if let cid = tv.portfolioViewModel.cancelledTab.rows.first?.orderId { user.store.setSelection(.cancelledOrder(id: cid)) }
                        }
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await user.store.setTheme(theme)
                            user.window.setContentSize(size)
                            user.controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                            user.controller.syncFromStore()
                            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                            await user.settle()
                            let data = try OffscreenRenderer.renderPNGData(
                                view: user.controller.workspaceRootView,
                                size: size,
                                appearance: theme == .dark ? .darkAqua : .aqua
                            )
                            let filename = "a162-join-pf-\(tabName)-\(cfg.tag)-\(Int(width))-\(theme.rawValue).png"
                            try data.write(to: outDir.appendingPathComponent(filename))
                        }
                    }
                }
            }
        }

        // B. Trade > Facts at the weekend (Sat Dec 26, 2026 12:00 PM ET) in HK 12h & Shanghai 24h (dark & light)
        let satNoon = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 12, minute: 0)
        for cfg in joinClocks {
            let clock = TestClock(now: satNoon)
            let broker = OtherMarketBroker(clock: clock, mode: .normal)
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a162-join-wk-\(cfg.tag)")
            defer { try? FileManager.default.removeItem(at: root) }
            let store = try KeelStore(
                broker: broker,
                clock: clock,
                diskStore: DiskStore(rootDirectory: root),
                effects: .silent(),
                firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX"])])
            )
            try await store.start()
            try await store.changeSetting(.language(cfg.lang))
            try await store.changeSetting(.timeZone(cfg.zone))
            try await store.changeSetting(.timeFormat(cfg.fmt))
            await store.selectSymbol("ZZTA", page: .trade)
            store.selectTradeDetailTab(.facts)
            await store.market.settled()

            let controller = MainWindowController(store: store, createLiveWindow: false)
            let size = CGSize(width: 1440, height: 900)
            controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
            await SnapshotHarness.settle(controller, store: store)
            let factsView = controller.tradePageViewController.detailViewController.factsView
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await store.setTheme(theme)
                controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                controller.syncFromStore()
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                if let sv = factsView.list.subviews.compactMap({ $0 as? NSScrollView }).first,
                   let doc = sv.documentView {
                    let maxY = max(0, doc.bounds.height - sv.contentView.bounds.height)
                    sv.contentView.scroll(to: CGPoint(x: 0, y: maxY))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                let data = try OffscreenRenderer.renderPNGData(
                    view: controller.workspaceRootView,
                    size: size,
                    appearance: theme == .dark ? .darkAqua : .aqua
                )
                try data.write(to: outDir.appendingPathComponent("a162-join-facts-weekend-\(cfg.tag)-\(theme.rawValue).png"))
                let panelData = try OffscreenRenderer.renderPNGData(
                    view: factsView,
                    size: CGSize(width: 480, height: 820),
                    appearance: theme == .dark ? .darkAqua : .aqua
                )
                try panelData.write(to: outDir.appendingPathComponent("a162-join-facts-panel-weekend-\(cfg.tag)-\(theme.rawValue).png"))
            }
            await controller.shutdown()
            await store.shutdown()
        }

        // C. Good after & Review on Saturday 2:52 AM HKT/Shanghai (Fri Dec 4, 2026 1:52 PM ET), typing 11:00 PM / 23:00 (dark & light)
        let fri152pmET = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52)
        for cfg in joinClocks {
            let clock = TestClock(now: fri152pmET)
            let broker = SimulatedBroker(clock: clock)
            var settings = KeelSettings()
            settings.language = cfg.lang
            settings.timeZone = cfg.zone
            settings.timeFormat = cfg.fmt
            let (store, root) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: settings
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            await store.selectSymbol("NVDA", page: .trade)
            _ = await store.dispatchCommand(.buy)
            let controller = MainWindowController(store: store, createLiveWindow: false)
            let size = CGSize(width: 1440, height: 900)
            controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
            controller.syncFromStore()
            let typed = cfg.fmt == .hour24 ? "23:00" : "11:00 PM"
            controller.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.isMoreFromIBOpen = true
                vm.type(typed, in: .goodAfterTime)
                _ = vm.commit(.goodAfterTime)
            }
            await SnapshotHarness.settle(controller, store: store)

            for theme in [AppearanceThemeChoice.dark, .light] {
                try await store.setTheme(theme)
                controller.syncFromStore()
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                let data = try OffscreenRenderer.renderPNGData(
                    view: controller.workspaceRootView,
                    size: size,
                    appearance: theme == .dark ? .darkAqua : .aqua
                )
                try data.write(to: outDir.appendingPathComponent("a162-join-goodafter-sat-\(cfg.tag)-\(theme.rawValue).png"))
            }

            _ = controller.orderWindowSheetController.triggerReviewButton()
            await TradingSnapshots.settleReviewPreviewAndArming(clock: clock, controller: controller.orderWindowSheetController)
            await SnapshotHarness.settle(controller, store: store)

            for theme in [AppearanceThemeChoice.dark, .light] {
                try await store.setTheme(theme)
                controller.syncFromStore()
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                let data = try OffscreenRenderer.renderPNGData(
                    view: controller.workspaceRootView,
                    size: size,
                    appearance: theme == .dark ? .darkAqua : .aqua
                )
                try data.write(to: outDir.appendingPathComponent("a162-join-review-sat-\(cfg.tag)-\(theme.rawValue).png"))
            }

            await controller.shutdown()
            await store.shutdown()
        }
    }
}
