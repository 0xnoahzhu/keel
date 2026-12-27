import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

@Suite("Using the app: A164 Space on an alert shows the alert")
@MainActor
struct UsingAlertPreviewA164Tests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func buildSampleRule(for kind: AlertKindId, in store: KeelStore) throws -> AlertRule {
        let catalog = AlertKindCatalog.shared
        let spec = catalog.spec(for: kind)
        let nvdaPos = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
        let optPos = try #require(store.effectivePositions.first { $0.contract.kind == .option })

        let subject: AlertSubject
        let context: AlertSubjectContext
        switch spec.group {
        case .account:
            subject = .account
            context = AlertSubjectContext(subject: subject, account: store.liveAccount)
        case .option:
            subject = .option(contract: optPos.contract, position: optPos)
            let underlying = store.equityOrIndexContract(forSymbol: optPos.contract.symbol)
            context = AlertSubjectContext(
                subject: subject,
                quote: underlying.flatMap { store.quote(for: $0) },
                optionQuote: store.quote(for: optPos.contract) ?? Quote(
                    symbol: optPos.contract.symbol,
                    last: 9.12,
                    bid: 9.05,
                    ask: 9.20,
                    bidSize: 15,
                    askSize: 22,
                    high: 9.80,
                    low: 8.40,
                    previousClose: 8.65,
                    volume: 1_420,
                    optionImpliedVolatility: 0.44
                ),
                position: optPos
            )
        case .myPosition:
            subject = .stockPosition(nvdaPos)
            let workingStop = store.effectiveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.status.isWorking && $0.relevantStopPrice != nil }
            context = AlertSubjectContext(
                subject: subject,
                quote: store.quote(for: nvdaPos.contract),
                position: nvdaPos,
                workingStopPrice: workingStop?.relevantStopPrice
            )
        default:
            subject = .symbol(nvdaPos.contract)
            context = AlertSubjectContext(
                subject: subject,
                quote: store.quote(for: nvdaPos.contract),
                position: nvdaPos
            )
        }

        let params = catalog.defaultParameters(for: kind, context: context)
        let condition = AlertCondition(kind: kind, parameters: params)
        let summary = catalog.summaryText(for: kind, parameters: params, context: context)
        let level = catalog.chartLevelPrice(for: kind, parameters: params, context: context)
        return try AlertRule(
            id: "a164-ui-\(kind.rawValue)",
            subject: subject,
            condition: condition,
            summaryText: summary,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            createdAt: store.clock.now,
            chartLevelPrice: level
        )
    }

    @Test("A164-1: Real click on an alert row in Bell > Alerts, Space closes bell and shows alert preview (updated for A170)")
    func clickAlertInBellAlertsThenSpace() async throws {
        try await AppUser.opensKeel { user in
            // Open Bell popover and switch to Alerts tab
            try await user.click("Notifications, 3 unread, needs attention")
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let popover = user.controller.bellPopoverController.bodyView
            popover.tabs.selectedTabId = NotificationPopoverTab.alerts.rawValue
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            await user.settle()

            let firstRow = try #require(popover.alertsTab.alertRows.first)
            let expectedRuleId = try #require(firstRow.row?.id)
            try await user.click(.view(firstRow))
            #expect(await user.waits { user.store.selection == .alert(id: expectedRuleId) })

            // A170: Space on the chosen alert closes the bell and opens its Alert preview in one step
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.overlays.popover == nil)
            #expect(user.store.overlays.isPeekOpen)

            let peek = user.controller.peekContainerController
            #expect(peek.viewModel.titleBar.kindLabel == "Alert")
            #expect(peek.viewModel.titleBar.title.contains("NVDA"))
            #expect(user.sees(.named("Edit\u{2026}", in: PeekCommandBarView.self)))
            #expect(user.sees(.named("Pause", in: PeekCommandBarView.self)))
            #expect(user.sees(.named("Delete", in: PeekCommandBarView.self)))
            #expect(user.sees(.named("Show Symbol", in: PeekCommandBarView.self)))

            // Space again closes it
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
        }
    }

    @Test("A164-2: Trade Activity alert click and chart alert line click open alert preview")
    func tradeActivityAndChartAlertSelection() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            user.store.selectTradeDetailTab(.activity)
            await user.settle()

            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            let activity = user.controller.tradePageViewController.detailViewController.activityView
            let allRows: [TradeActivityRowViewModel] = activity.viewModel?.dayGroups.flatMap(\.rows) ?? []
            let alertRow = try #require(allRows.first { $0.kind == .alert && $0.referenceId == nvdaRule.id })
            activity.onSelectRow?(alertRow)
            await user.settle()

            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.titleBar.kindLabel == "Alert")

            // Escape closes it
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))

            // Chart alert line click selects the alert
            let canvas = user.controller.tradePageViewController.chartCanvasView
            let alertTag = try #require(canvas.placedTags.first { $0.lineId == "a:\(nvdaRule.id)" })
            let tagPoint = canvas.convert(CGPoint(x: alertTag.frame.midX, y: alertTag.frame.midY), to: user.controller.workspaceRootView)
            try await user.click(.at(tagPoint.x, tagPoint.y))
            #expect(await user.waits { user.store.selection == .alert(id: nvdaRule.id) })

            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.titleBar.kindLabel == "Alert")
        }
    }

    @Test("A164-3: Buttons Pause/Resume, Edit, Show Symbol, Delete with Undo work through the real window")
    func alertPreviewButtonsAndUndo() async throws {
        try await AppUser.opensKeel { user in
            let ids = user.store.alertEngineState.rules.map(\.id)
            #expect(ids.count >= 2)
            let firstId = ids[0]

            user.store.setSelection(.alert(id: firstId))
            await user.press(.space)
            #expect(await user.nowSees(.named("Pause", in: PeekCommandBarView.self)))

            // Pause -> Resume -> Undo
            try await user.click(.named("Pause", in: PeekCommandBarView.self))
            #expect(await user.nowSees(.named("Resume", in: PeekCommandBarView.self)))
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.isEnabled == false)

            await user.press("z", .command)
            #expect(await user.nowSees(.named("Pause", in: PeekCommandBarView.self)))
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.isEnabled == true)

            // Edit opens AlertWindowSheetController in edit mode
            try await user.click(.named("Edit\u{2026}", in: PeekCommandBarView.self))
            #expect(await user.waits { user.store.overlays.sheet?.id == "alertwin" })
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.sheet == nil })

            // Delete advances to next alert and Undo restores it
            try await user.click(.named("Delete", in: PeekCommandBarView.self))
            #expect(await user.waits { !user.store.alertEngineState.rules.contains { $0.id == firstId } })
            #expect(user.store.overlays.isPeekOpen)
            #expect(user.store.selection == .alert(id: ids[1]))

            await user.press("z", .command)
            #expect(await user.waits { user.store.alertEngineState.rules.contains { $0.id == firstId } })

            // Show Symbol switches preview to the symbol
            user.store.setSelection(.alert(id: firstId))
            await user.settle()
            try await user.click(.named("Show Symbol", in: PeekCommandBarView.self))
            #expect(await user.waits { user.controller.peekContainerController.viewModel.kind == .symbol })
        }
    }

    @Test("A164-4: Arrow keys walk alerts on Notifications, and lock hides alert preview")
    func arrowsAndLockOnAlertPreview() async throws {
        try await AppUser.opensKeel { user in
            let ids = user.store.alertEngineState.rules.map(\.id)
            #expect(ids.count >= 2)
            await user.store.navigate(to: .notifications)
            user.store.setSelection(.alert(id: ids[0]))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.controller.peekContainerController.viewModel.titleBar.kindLabel == "Alert")

            await user.press(.down)
            #expect(await user.waits { user.store.selection == .alert(id: ids[1]) })
            #expect(user.controller.peekContainerController.viewModel.titleBar.kindLabel == "Alert")

            await user.press(.up)
            #expect(await user.waits { user.store.selection == .alert(id: ids[0]) })

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            #expect(!user.sees(.kind(PeekCommandBarView.self)))
        }
    }

    @Test("A164-5: Docked and floating at 1000, 1280, and 1440 in English and Chinese")
    func sizesLanguagesDockedAndFloating() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            for width in [CGFloat(1000), CGFloat(1280), CGFloat(1440)] {
                try await AppUser.opensKeel(width: width, height: 800, settings: KeelSettings(language: language)) { user in
                    let rule = try #require(user.store.alertEngineState.rules.first)
                    user.store.setSelection(.alert(id: rule.id))
                    await user.press(.space)
                    #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                    let peek = user.controller.peekContainerController
                    #expect(peek.viewModel.titleBar.kindLabel == (language == .english ? "Alert" : "\u{63D0}\u{9192}")) // Alert
                    #expect(peek.cardView.frame.width == 560)
                    #expect(!user.store.overlays.isPeekFloating)

                    user.store.floatPeek(to: PeekPanelPoint(x: 200, y: 80), windowWidth: Double(width), windowHeight: 800)
                    await user.settle()
                    #expect(user.store.overlays.isPeekFloating)
                    #expect(peek.cardView.frame.width == 560)
                }
            }
        }
    }

    @Test("A164-6: Interval menu opens with all groups, persists choice across alerts, leaves Trade chart untouched, and Escape closes menu first")
    func intervalMenuChoiceHoldsAndEscapeDismissesMenuFirst() async throws {
        try await AppUser.opensKeel { user in
            let ids = user.store.alertEngineState.rules.map(\.id)
            #expect(ids.count >= 2)
            let tradeIntervalBefore = await user.store.tradeChartViewModel().toolbar.activeIntervalId

            user.store.setSelection(.alert(id: ids[0]))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            let peek = user.controller.peekContainerController
            #expect(peek.alertPreviewView.intervalButton.title == "5m")

            // Click the interval button to open KeelMenuView
            try await user.click(.view(peek.alertPreviewView.intervalButton))
            await user.settle()
            let menu = try #require(peek.alertIntervalMenuView)
            #expect(menu.rows.contains { if case .item(let it) = $0 { return it.id == "15m" } else { return false } })
            #expect(menu.rows.contains { if case .item(let it) = $0 { return it.hasSubmenu && it.title == "Minutes" } else { return false } })

            // Escape closes interval menu without closing Peek
            await user.press(.escape)
            await user.settle()
            #expect(peek.alertIntervalMenuView == nil)
            #expect(user.store.overlays.isPeekOpen)

            // Re-open and pick 15m
            try await user.click(.view(peek.alertPreviewView.intervalButton))
            await user.settle()
            let openMenu = try #require(peek.alertIntervalMenuView)
            openMenu.onSelectItem?("15m")
            await user.settle()

            #expect(peek.alertIntervalMenuView == nil)
            #expect(peek.alertPreviewView.intervalButton.title == "15m")
            #expect(await user.store.tradeChartViewModel().toolbar.activeIntervalId == tradeIntervalBefore)

            // Switching to another alert keeps 15m
            user.store.setSelection(.alert(id: ids[1]))
            await user.settle()
            #expect(peek.alertPreviewView.intervalButton.title == "15m")
        }
    }

    @Test("A164-7: Far-away alert gets edge arrow tag without squashing candles; hover updates OHLC readout; chart cannot be dragged")
    func chartFarArrowHoverReadoutAndNoDragging() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let farRule = try AlertRule(
                id: "a164-far-nvda",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(260.0)]),
                summaryText: "NVDA rises above 260.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                createdAt: user.store.clock.now,
                chartLevelPrice: 260.0
            )
            try await user.store.addOrReplaceAlertRule(farRule)
            user.store.setSelection(.alert(id: farRule.id))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            let alertView = user.controller.peekContainerController.alertPreviewView
            let canvas = alertView.chartCanvasView
            _ = try OffscreenRenderer.renderPNGData(
                view: user.controller.workspaceRootView,
                size: CGSize(width: 1440, height: 900),
                appearance: .darkAqua
            )

            // Far-away alert level 260.00 must stay outside auto-scale and draw an upward edge arrow
            let thisTag = try #require(canvas.placedTags.first { $0.lineId == "this-alert.\(farRule.id)" })
            #expect(thisTag.text.hasPrefix("\u{2191} "))
            #expect(canvas.currentLayout.frame.maxPrice < 240.0)

            // Dragging / panning is disabled
            #expect(!canvas.allowsDraggingAndZooming)
            let plot = canvas.currentLayout.frame.plot
            let midPlot = CGPoint(x: plot.minX + plot.width * 0.5, y: plot.minY + plot.height * 0.5)
            #expect(!canvas.beginMoving(at: midPlot))

            // Hovering an earlier candle updates the OHLC readout
            let latestReadout = alertView.readoutDisplayText
            #expect(!latestReadout.isEmpty)
            let earlierX = CGFloat(plot.minX + plot.width * 0.25)
            let midY = CGFloat(plot.minY + plot.height * 0.5)
            canvas.simulateHover(at: CGPoint(x: earlierX, y: midY))
            #expect(alertView.hoveredBarIndex != nil)
            #expect(alertView.readoutDisplayText != latestReadout)
            canvas.simulateHoverExit()
            #expect(alertView.hoveredBarIndex == nil)
            #expect(alertView.readoutDisplayText == latestReadout)
        }
    }

    @Test("A164-8: Long alert sentence drops kind label first, then truncates with full sentence in tooltip; text field keeps Space")
    func longTitleTruncationTooltipAndTextFieldKeepsSpace() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let longRule = try AlertRule(
                id: "a164-long-title",
                subject: .symbol(nvda),
                condition: AlertCondition(
                    kind: .newHeadline,
                    parameters: [.value: .choice("quarterly revenue guidance margin outlook datacenter")]
                ),
                summaryText: "NVDA headline mentions quarterly revenue guidance margin outlook datacenter",
                repeatRule: .everyTime,
                hours: .allSessions,
                createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(longRule)
            user.store.setSelection(.alert(id: longRule.id))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            _ = try OffscreenRenderer.renderPNGData(
                view: user.controller.workspaceRootView,
                size: CGSize(width: 1440, height: 900),
                appearance: .darkAqua
            )
            let header = user.controller.peekContainerController.headerAndTabsView
            #expect(!header.lastTitleBarIncludedKindLabel)
            #expect(header.isTitleBarTruncated)

            // Search text field keeps Space
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            await user.press("k", .command)
            await user.settle()
            await user.press(.space)
            await user.settle()
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    @Test("A164-9: Live price tick updates alert figures and chart incrementally without relayouting header or command bar")
    func liveTickUpdatesAlertPreviewIncrementally() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            user.store.setSelection(.alert(id: nvdaRule.id))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            let peek = user.controller.peekContainerController
            await user.store.settlePeek()
            peek.syncFromStore()
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            peek.cardView.layoutSubtreeIfNeeded()
            let canvas = peek.alertPreviewView.chartCanvasView
            _ = canvas.currentOverlayPlan
            let modelBefore = canvas.model
            #expect(!modelBefore.bars.isEmpty)

            let beforeHeader = peek.alertPreviewView.viewModel?.headerLastText
            let beforeStaticRebuilds = canvas.staticLayerRebuildCount
            let beforeHeaderFrame = peek.headerAndTabsView.frame
            let beforeCmdFrame = peek.commandBarView.frame

            // Feed a small live price tick on NVDA within the forming candle's price range
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let prevQuote = try #require(user.store.quote(for: nvda))
            // A new high or low could change the scale of the prices, and then all of the chart is drawn again.
            let candle = try #require(modelBefore.bars.last), last = prevQuote.last ?? 184.0
            let nextLast = last + 0.03 <= candle.high ? last + 0.03 : last - 0.03
            #expect(nextLast >= candle.low)
            let ticked = Quote(
                symbol: prevQuote.symbol,
                last: nextLast,
                bid: nextLast - 0.01,
                ask: nextLast + 0.01,
                bidSize: prevQuote.bidSize,
                askSize: prevQuote.askSize,
                open: prevQuote.open,
                high: max(prevQuote.high ?? nextLast, nextLast),
                low: min(prevQuote.low ?? nextLast, nextLast),
                previousClose: prevQuote.previousClose,
                volume: (prevQuote.volume ?? 0) + 100,
                averageVolume: prevQuote.averageVolume,
                feedKind: prevQuote.feedKind,
                lastTradeTimestamp: prevQuote.lastTradeTimestamp
            )
            user.store.market.handle(.quoteUpdated(contractId: nvda.id, quote: ticked))
            peek.syncFromStore()

            #expect(peek.alertPreviewView.viewModel?.headerLastText != beforeHeader)
            #expect(peek.headerAndTabsView.frame == beforeHeaderFrame)
            #expect(peek.commandBarView.frame == beforeCmdFrame)
            #expect(canvas.staticLayerRebuildCount == beforeStaticRebuilds)
            if case .incrementalTick = canvas.lastUpdateMode {
                // Fast incremental tick path taken
            } else {
                Issue.record("Expected incrementalTick fast path, got \(canvas.lastUpdateMode) (bars \(modelBefore.bars.count)->\(canvas.model.bars.count), size=\(canvas.bounds.size), eq=\(modelBefore == canvas.model))")
            }
        }
    }

    @Test("A164-10: All 44 AlertKindIds render through the real window with no unintended cut text, no overlap, and no empty groups")
    func allFortyFourKindsRenderCleanlyInRealWindow() async throws {
        #expect(AlertKindId.allCases.count == 44)
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.navigate(to: .notifications)
                let peek = user.controller.peekContainerController

                for kind in AlertKindId.allCases {
                    let rule = try buildSampleRule(for: kind, in: user.store)
                    try await user.store.addOrReplaceAlertRule(rule)
                    user.store.setSelection(.alert(id: rule.id))
                    if !user.store.overlays.isPeekOpen {
                        user.store.openPeek()
                    }
                    await user.store.settlePeek()
                    peek.syncFromStore()

                    DrawnTextRecorder.start()
                    _ = try OffscreenRenderer.renderPNGData(
                        view: peek.cardView,
                        size: peek.cardView.bounds.size.width > 0 ? peek.cardView.bounds.size : CGSize(width: 560, height: 610),
                        appearance: .darkAqua
                    )
                    let drawn = DrawnTextRecorder.stop()

                    // 1. No empty group
                    let alertVM = try #require(peek.viewModel.alertPreview)
                    #expect(!alertVM.alertFacts.isEmpty, "Kind \(kind.rawValue) (\(language.rawValue)) has empty Alert group")

                    // 2. No overlapping rendered frames inside alertPreviewView
                    let frames = peek.alertPreviewView.renderedSectionFrames
                    for i in 0..<frames.count {
                        for j in (i + 1)..<frames.count {
                            let overlap = frames[i].intersection(frames[j])
                            let area = overlap.isNull ? 0 : overlap.width * overlap.height
                            #expect(area <= 1.0, "Overlapping rects in \(kind.rawValue) (\(language.rawValue)): \(frames[i]) vs \(frames[j])")
                        }
                    }

                    // 3. No cut text except deliberate tail-truncation of an overlong title-bar sentence (with kind label dropped first)
                    let cutTexts = drawn.filter { item in
                        guard item.isCutOff else { return false }
                        if item.text == peek.viewModel.titleBar.title && !peek.headerAndTabsView.lastTitleBarIncludedKindLabel && peek.headerAndTabsView.isTitleBarTruncated {
                            return false
                        }
                        return true
                    }
                    #expect(cutTexts.isEmpty, "Cut text in \(kind.rawValue) (\(language.rawValue)): \(cutTexts.map { "\($0.text) (\($0.neededSize.width) > \($0.availableSize.width))" })")
                }
            }
        }
    }

    @Test("A164-11: Capture A164 review pictures (dark & light) when KEEL_A164_PICTURES is set")
    func captureA164Pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A164_PICTURES"] == "1" else { return }
        try FileManager.default.createDirectory(at: picturesDir, withIntermediateDirectories: true)

        func saveBoth(_ name: String, user: AppUser, size: CGSize = CGSize(width: 1440, height: 900)) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: size,
                    appearance: appearance
                )
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        // English captures
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))

            // 1. Price alert (matching prototype: NVDA rises above 190.00 on Portfolio)
            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            user.store.setSelection(.alert(id: nvdaRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-price", user: user)

            // 2. Far-away alert (NVDA rises above 260.00 -> edge arrow)
            let farRule = try AlertRule(
                id: "a164-pic-far",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(260.0)]),
                summaryText: "NVDA rises above 260.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                createdAt: user.store.clock.now,
                chartLevelPrice: 260.0
            )
            try await user.store.addOrReplaceAlertRule(farRule)
            user.store.setSelection(.alert(id: farRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-far", user: user)
            try await user.store.deleteAlert(id: farRule.id)

            // 3. Paused alert (temporarily pause the existing NVDA alert with a note)
            let pausedRule = try AlertRule(
                id: nvdaRule.id,
                subject: nvdaRule.subject,
                condition: nvdaRule.condition,
                summaryText: nvdaRule.summaryText,
                repeatRule: nvdaRule.repeatRule,
                hours: nvdaRule.hours,
                note: "Waiting until after earnings",
                isEnabled: false,
                offReason: .turnedOffByUser,
                createdAt: nvdaRule.createdAt,
                chartLevelPrice: nvdaRule.chartLevelPrice
            )
            try await user.store.addOrReplaceAlertRule(pausedRule)
            user.store.setSelection(.alert(id: pausedRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-paused", user: user)
            try await user.store.addOrReplaceAlertRule(nvdaRule)

            // 4. Sounded alert
            let soundTime = user.store.clock.now.addingTimeInterval(-5400)
            let soundWall = EasternWallTime(date: soundTime)
            let soundedRule = try AlertRule(
                id: "a164-pic-sounded",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(184.0)]),
                summaryText: "NVDA rises above 184.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                note: "Scale out first third",
                isEnabled: false,
                offReason: .turnedItselfOff,
                createdAt: soundTime.addingTimeInterval(-3600),
                chartLevelPrice: 184.0,
                sounds: [AlertSoundRecord(
                    timestamp: soundTime,
                    tradeDate: soundWall.calendarDate,
                    minuteOfDayET: soundWall.minuteOfDay,
                    value: 184.15,
                    formattedValue: "184.15"
                )]
            )
            try await user.store.addOrReplaceAlertRule(soundedRule)
            user.store.setSelection(.alert(id: soundedRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-sounded", user: user)
            try await user.store.deleteAlert(id: soundedRule.id)

            // 5. RSI alert (indicator sub-pane)
            let rsiRule = try buildSampleRule(for: .rsi, in: user.store)
            try await user.store.addOrReplaceAlertRule(rsiRule)
            user.store.setSelection(.alert(id: rsiRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-rsi", user: user)
            try await user.store.deleteAlert(id: rsiRule.id)

            // 6. Option alert (TSLA Dec 18 340 Put)
            let optPos = try #require(user.store.effectivePositions.first { $0.contract.kind == .option })
            let optRule = try AlertRule(
                id: "a164-pic-option",
                subject: .option(contract: optPos.contract, position: optPos),
                condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(11.50)]),
                summaryText: "TSLA Dec 18 340 P midpoint rises above 11.50",
                repeatRule: .onlyOnce,
                hours: .regularOnly,
                createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(optRule)
            user.store.setSelection(.alert(id: optRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-option", user: user)
            try await user.store.deleteAlert(id: optRule.id)

            // 7. Account alert (Day P&L / Margin cushion, no chart, Alert group moved up)
            let acctRule = try AlertRule(
                id: "a164-pic-account",
                subject: .account,
                condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25.0)]),
                summaryText: "Margin cushion falls below 25%",
                repeatRule: .onlyOnce,
                hours: .allSessions,
                note: "Reduce margin usage before close",
                createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(acctRule)
            user.store.setSelection(.alert(id: acctRule.id))
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-account", user: user)
        }

        // 8. Docked at 1280x800
        try await AppUser.opensKeel(width: 1280, height: 800) { user in
            user.marketMoves = false
            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            user.store.setSelection(.alert(id: nvdaRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-docked-1280", user: user, size: CGSize(width: 1280, height: 800))
        }

        // 9. Simplified Chinese
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            user.store.setSelection(.alert(id: nvdaRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            try await saveBoth("a164-chinese", user: user)
        }
    }

    @Test("A164-12: Release tick-cost comparison (alert preview vs symbol preview, alternating 40 turns)")
    func releaseTickCostComparison() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A164_BENCH"] == "1" else { return }
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let nvdaRule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            let baseQuote = try #require(user.store.quote(for: nvda))
            let peek = user.controller.peekContainerController

            @MainActor
            func prime(_ sel: WorkspaceSelection) async throws {
                user.store.setSelection(sel)
                if !user.store.overlays.isPeekOpen { user.store.openPeek() }
                await user.store.settlePeek()
                peek.syncFromStore()
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                peek.cardView.layoutSubtreeIfNeeded()
                if peek.viewModel.kind == .alert {
                    _ = peek.alertPreviewView.chartCanvasView.currentOverlayPlan
                } else {
                    peek.stageCanvasView.displayIfNeeded()
                }
            }

            @MainActor
            func measureTick(delta: Double) -> Double {
                let nextPx = (baseQuote.last ?? 184.0) + delta
                let q = Quote(
                    symbol: baseQuote.symbol,
                    last: nextPx,
                    bid: nextPx - 0.01,
                    ask: nextPx + 0.01,
                    bidSize: baseQuote.bidSize,
                    askSize: baseQuote.askSize,
                    open: baseQuote.open,
                    high: max(baseQuote.high ?? nextPx, nextPx),
                    low: min(baseQuote.low ?? nextPx, nextPx),
                    previousClose: baseQuote.previousClose,
                    volume: (baseQuote.volume ?? 0) + 100,
                    averageVolume: baseQuote.averageVolume,
                    feedKind: baseQuote.feedKind,
                    lastTradeTimestamp: baseQuote.lastTradeTimestamp
                )
                let t0 = ContinuousClock.now
                user.store.market.handle(.quoteUpdated(contractId: nvda.id, quote: q))
                peek.syncFromStore()
                peek.cardView.layoutSubtreeIfNeeded()
                peek.cardView.displayIfNeeded()
                let elapsed = t0.duration(to: .now)
                let comps = elapsed.components
                return Double(comps.seconds) * 1_000_000.0 + Double(comps.attoseconds) / 1_000_000_000_000.0
            }

            // Warmup both kinds
            try await prime(.symbol("NVDA"))
            _ = measureTick(delta: 0.01)
            try await prime(.alert(id: nvdaRule.id))
            _ = measureTick(delta: 0.02)

            var symbolSamples: [Double] = []
            var alertSamples: [Double] = []

            for turn in 0..<40 {
                let d1 = Double((turn % 7) - 3) * 0.01 + 0.005
                let d2 = Double(((turn + 3) % 7) - 3) * 0.01 + 0.005
                if turn.isMultiple(of: 2) {
                    try await prime(.symbol("NVDA"))
                    symbolSamples.append(measureTick(delta: d1))
                    try await prime(.alert(id: nvdaRule.id))
                    alertSamples.append(measureTick(delta: d2))
                } else {
                    try await prime(.alert(id: nvdaRule.id))
                    alertSamples.append(measureTick(delta: d1))
                    try await prime(.symbol("NVDA"))
                    symbolSamples.append(measureTick(delta: d2))
                }
            }

            symbolSamples.sort()
            alertSamples.sort()
            let symMedian = (symbolSamples[19] + symbolSamples[20]) * 0.5
            let alertMedian = (alertSamples[19] + alertSamples[20]) * 0.5
            print(String(format: "A164_BENCH_RESULT alert_median_us=%.1f symbol_median_us=%.1f alert_p90_us=%.1f symbol_p90_us=%.1f", alertMedian, symMedian, alertSamples[36], symbolSamples[36]))
            #expect(alertMedian <= symMedian * 1.05, "Alert tick cost (\(alertMedian) us) should not exceed symbol tick cost (\(symMedian) us)")
        }
    }

    // MARK: - Round 2 Failing-First Window Tests (Points 2, 5, 6)

    @Test("Round 2 Point 2: RSI 1-hour alert opens on 1h candles and sub-pane last value matches Now fact")
    func round2Point2RsiChartAgreesWithNow() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let rsiRule = try AlertRule(
                id: "r2-win-rsi-1h",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")]),
                summaryText: "NVDA RSI 14 (1 hour) rises above 70",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(rsiRule)
            user.store.setSelection(.alert(id: rsiRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()

            let peek = user.controller.peekContainerController
            let alertView = peek.alertPreviewView
            #expect(alertView.intervalButton.title == "1h", "RSI 1h alert must open on 1h candles, got '\(alertView.intervalButton.title)'")
            #expect(alertView.chartCanvasView.model.interval == .hour1)

            let subPane = try #require(alertView.chartCanvasView.currentLayout.subPane)
            let lastPlottedRsi = try #require(subPane.lines.first?.values.compactMap { $0 }.last)
            let expectedNow = KeelFormat.decimal(lastPlottedRsi, decimals: 0)
            let nowFact = try #require(peek.viewModel.alertPreview?.alertFacts.first { $0.id == "ag-now" })
            if case .text(let nowVal, _, _, _, _) = nowFact.kind {
                #expect(nowVal == expectedNow, "Now fact '\(nowVal)' must match chart 1h RSI sub-pane last value '\(expectedNow)'")
            } else {
                Issue.record("Expected text Now fact for RSI alert")
            }
        }
    }

    @Test("Round 2 Point 5: Option alert prefixes OHLC readout with underlying symbol and drops Volume before Time when narrow")
    func round2Point5OptionReadoutPrefixAndDropOrder() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tslaOpt = try #require(user.store.effectivePositions.first { $0.contract.kind == .option })
            let optRule = try AlertRule(
                id: "r2-win-opt",
                subject: .option(contract: tslaOpt.contract, position: tslaOpt),
                condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(11.50)]),
                summaryText: "TSLA Dec 18 340 P midpoint rises above 11.50",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now,
                chartLevelPrice: 11.50
            )
            try await user.store.addOrReplaceAlertRule(optRule)
            user.store.setSelection(.alert(id: optRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()

            let alertView = user.controller.peekContainerController.alertPreviewView
            #expect(
                alertView.readoutDisplayText.hasPrefix("TSLA "),
                "Option OHLC readout must be prefixed with chart symbol 'TSLA ', got '\(alertView.readoutDisplayText)'"
            )

            // Test progressive width narrowing: capture drawn strings on readout row
            @MainActor
            func drawnReadoutTokens(atWidth width: CGFloat) throws -> [String] {
                let originalFrame = alertView.frame
                defer {
                    alertView.frame = originalFrame
                    alertView.layoutSubtreeIfNeeded()
                }
                let size = CGSize(width: width, height: max(400, originalFrame.height))
                alertView.frame = CGRect(origin: .zero, size: size)
                alertView.layoutSubtreeIfNeeded()
                DrawnTextRecorder.start()
                _ = try OffscreenRenderer.renderPNGData(view: alertView, size: size, appearance: .darkAqua)
                let drawn = DrawnTextRecorder.stop()
                return drawn.map(\.text)
            }

            // At standard 560 pt width, TSLA prefix and O/H/L/C must draw
            let tokens560 = try drawnReadoutTokens(atWidth: 560)
            #expect(tokens560.contains("TSLA"), "At 560 pt, readout must draw 'TSLA' prefix; drawn=\(tokens560.prefix(15))")

            // Find a width where Vol drops while Time stays, and a narrower width where Time drops while TSLA + OHLC stay
            var sawVolDroppedBeforeTime = false
            var sawTimeDroppedKeepingSymbolAndOHLC = false
            for testW in stride(from: CGFloat(520), through: CGFloat(300), by: -12) {
                let tokens = try drawnReadoutTokens(atWidth: testW)
                let hasSym = tokens.contains("TSLA")
                let hasTime = tokens.contains { $0.contains("\u{2013}") && ($0.contains("AM") || $0.contains("PM")) }
                let hasVol = tokens.contains("Vol")
                let hasClose = tokens.contains("C")
                if hasSym && hasTime && hasClose && !hasVol {
                    sawVolDroppedBeforeTime = true
                }
                if hasSym && !hasTime && hasClose && !hasVol {
                    sawTimeDroppedKeepingSymbolAndOHLC = true
                }
            }
            #expect(sawVolDroppedBeforeTime, "Volume must drop before Time when readout overflows")
            #expect(sawTimeDroppedKeepingSymbolAndOHLC, "Time must drop next while keeping TSLA prefix and OHLC")
        }
    }

    @Test("Round 2 Point 6: Edge alert tags keep at least 2 pt gap counting focus ring and selected alert keeps its place")
    func round2Point6FarAlertEdgeTagSpacing() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.market.knownContract("NVDA"))
            let farRule = try AlertRule(
                id: "r2-win-far",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(260.0)]),
                summaryText: "NVDA rises above 260.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now,
                chartLevelPrice: 260.0
            )
            try await user.store.addOrReplaceAlertRule(farRule)
            user.store.setSelection(.alert(id: farRule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()

            let canvas = user.controller.peekContainerController.alertPreviewView.chartCanvasView
            let entries = canvas.currentOverlayPlan.plotLineEntries.filter { $0.pillRect != nil }
            let thisEntry = try #require(entries.first(where: { $0.line.isSelected }))
            let otherAlert = try #require(entries.first(where: { !$0.line.isSelected && $0.line.tone == .alert }))
            let thisRect = try #require(thisEntry.pillRect)
            let otherRect = try #require(otherAlert.pillRect)

            // Outer visual rects: selected tag has 4 pt focus ring outside pillRect; unselected ringed tag has 1 pt border outside pillRect
            let thisVisual = thisRect.insetBy(dx: -4.0, dy: -4.0)
            let otherVisual = otherRect.insetBy(dx: -1.0, dy: -1.0)
            #expect(thisRect.minY < otherRect.minY, "Selected alert (260.00) must stay at top edge above 190.00")
            let alertGap = otherVisual.minY - thisVisual.maxY
            #expect(
                alertGap >= 1.9,
                "Gap between selected alert ring (\(thisVisual.maxY)) and other alert border (\(otherVisual.minY)) must be >= 2 pt, got \(alertGap)"
            )

            // Avg and Sell stop at bottom edge also keep >= 2 pt clear gap between outer borders
            if let avg = entries.first(where: { $0.line.tone == .averageCost })?.pillRect,
               let stop = entries.first(where: { $0.line.tone == .sellOrder })?.pillRect {
                let bottomGap = (stop.minY - 1.0) - (avg.maxY + 1.0)
                #expect(bottomGap >= 1.9, "Avg and Sell stop must keep >= 2 pt clear gap between borders, got \(bottomGap)")
            }

            // Also when this alert is the lower price of two off-range top-edge alerts (220.00 selected vs 260.00 unselected),
            // this alert keeps the top edge place and >= 2 pt gap counting its focus ring
            let far220 = try AlertRule(
                id: "r2-win-far-220",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(220.0)]),
                summaryText: "NVDA rises above 220.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now,
                chartLevelPrice: 220.0
            )
            try await user.store.addOrReplaceAlertRule(far220)
            user.store.setSelection(.alert(id: far220.id))
            await user.store.settlePeek()
            await user.settle()
            let flippedEntries: [ResolvedPlotLineOverlay] = canvas.currentOverlayPlan.plotLineEntries.compactMap { $0.pillRect != nil ? $0 : nil }
            let foundSel220 = flippedEntries.first(where: { $0.line.isSelected })
            let foundUnsel260 = flippedEntries.first(where: { $0.line.id == "alert.\(farRule.id)" })
            let sel220Pill = try #require(foundSel220?.pillRect)
            let unsel260Pill = try #require(foundUnsel260?.pillRect)
            #expect(sel220Pill.minY < unsel260Pill.minY, "Selected edge alert (220.00) must keep its top-edge place ahead of unselected 260.00")
            #expect((unsel260Pill.minY - 1.0) - (sel220Pill.maxY + 4.0) >= 1.9, "Selected 220.00 ring and 260.00 border must keep >= 2 pt gap")

            // Selected alert in-range keeps its exact price line place when another alert sits right next to it
            let aapl = try #require(user.store.market.knownContract("AAPL"))
            let aaplLast = user.store.quote(for: aapl)?.last ?? 221.26
            let nearRule = try AlertRule(
                id: "r2-win-near-selected",
                subject: .symbol(aapl),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(aaplLast + 0.20)]),
                summaryText: "AAPL rises above \(KeelFormat.price(aaplLast + 0.20))",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now,
                chartLevelPrice: aaplLast + 0.20
            )
            let neighborRule = try AlertRule(
                id: "r2-win-near-other",
                subject: .symbol(aapl),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(aaplLast + 0.30)]),
                summaryText: "AAPL rises above \(KeelFormat.price(aaplLast + 0.30))",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: user.store.clock.now,
                chartLevelPrice: aaplLast + 0.30
            )
            try await user.store.addOrReplaceAlertRule(neighborRule)
            try await user.store.addOrReplaceAlertRule(nearRule)
            user.store.setSelection(.alert(id: nearRule.id))
            await user.store.settlePeek()
            await user.settle()

            let nearEntries: [ResolvedPlotLineOverlay] = canvas.currentOverlayPlan.plotLineEntries.compactMap { $0.pillRect != nil ? $0 : nil }
            let foundSelNear = nearEntries.first(where: { $0.line.isSelected })
            let foundOtherNear = nearEntries.first(where: { $0.line.id == "alert.\(neighborRule.id)" })
            let selNear = try #require(foundSelNear)
            let otherNear = try #require(foundOtherNear)
            let selPill = try #require(selNear.pillRect)
            let otherPill = try #require(otherNear.pillRect)
            #expect(
                abs(selPill.midY - selNear.lineY) <= 1.0,
                "Selected alert tag must keep its price line place (midY=\(selPill.midY) vs lineY=\(selNear.lineY))"
            )
            let selVis = selPill.insetBy(dx: -4.0, dy: -4.0)
            let otherVis = otherPill.insetBy(dx: -1.0, dy: -1.0)
            let nearGap = max(selVis.minY - otherVis.maxY, otherVis.minY - selVis.maxY)
            #expect(nearGap >= 1.9, "Selected in-range alert ring and neighbor alert border must keep >= 2 pt gap, got \(nearGap)")
        }
    }
}
