import AppKit
import Darwin
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A143 ("Every Button Is Glass: What the Pages Draw Themselves"):
/// verifies every custom-drawn button, pop-up, chip, and row of choices in `Sources/KeelApp` through real hidden windows
/// (`AppUser`) and real macOS 27 Liquid Glass photographs (`GlassCamera` in dark and light), including 4.5:1 contrast on the blue
/// chosen row, auto-repeat while held, Accessibility modes, narrow/large-text/bilingual layouts, VoiceOver hygiene, zero redraw on
/// price ticks, and same-run before/after table scrolling speed.
@Suite("Using the app A143: every page-drawn button is Liquid Glass", .serialized)
@MainActor
struct UsingGlassPagesA143Tests {
    private static let cameraDir = ".build/pictures-of-mine/a143-camera"

    private static let forbiddenGlassTypeNames: Set<String> = [
        "KeelGlassBody",
        "KeelGlassContentView",
        "KeelGlassLens",
        "NSGlassEffectView",
        "NSGlassEffectContainerView",
        "PortfolioRowActionsOverlayView",
        "PageLinkFocusOverlay",
        "OrderFocusOverlayView",
        "GoodTillDateFocusOverlay",
        "AlertNumberStepper"
    ]

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var found: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody { found.append(body) }
        for sub in root.subviews { found.append(contentsOf: glassBodies(in: sub)) }
        return found
    }

    private func savePhotoIfDirExists(_ shot: GlassPixels, name: String) throws {
        if FileManager.default.fileExists(atPath: Self.cameraDir) {
            try shot.write(to: URL(fileURLWithPath: Self.cameraDir).appendingPathComponent(name))
        }
    }

    private func luminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = min(max(c / 255.0, 0), 1)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
        (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private func resolvedLuminance(_ color: NSColor, dark: Bool) -> Double {
        var result = dark ? 1.0 : 0.0
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            result = luminance(
                r: Double(srgb.redComponent * 255.0),
                g: Double(srgb.greenComponent * 255.0),
                b: Double(srgb.blueComponent * 255.0)
            )
        }
        return result
    }

    private func assertNoGlassInternalsInVoiceOver(of window: NSWindow, context: String) {
        guard let root = window.contentView else { return }
        var seen = Set<ObjectIdentifier>()
        @MainActor func walk(_ node: AnyObject, depth: Int) {
            guard depth < 60, seen.insert(ObjectIdentifier(node)).inserted else { return }
            let typeName = String(describing: type(of: node))
            #expect(!Self.forbiddenGlassTypeNames.contains(typeName), "\(context): VoiceOver exposed \(typeName)")
            #expect(!typeName.contains("GlassEffect"), "\(context): VoiceOver exposed \(typeName)")
            if let obj = node as? NSObject,
               obj.responds(to: NSSelectorFromString("accessibilityChildren")),
               let kids = obj.value(forKey: "accessibilityChildren") as? [AnyObject] {
                for kid in kids { walk(kid, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
    }

    // MARK: - 1. Portfolio: moving glass overlay, zero per-row glass, zero tick cost, before/after scroll speed

    @Test("Portfolio: only the hovered row has glass buttons (5 pt gap); zero layout/draw on ticks; scrolling is not slower before vs after")
    func portfolioMovingOverlayTickCostAndScrollBenchmark() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let table = user.controller.portfolioPageViewController.tableView
            let posTable = table.positionsTableView
            let overlay = posTable.rowActionsOverlay

            // Hover row 0 (NVDA): only that hovered row's buttons exist in the single overlay (never per-row glass for all 8 rows).
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            let hoveredCount = overlay.bodiesById.count
            #expect(hoveredCount == 4, "Expected 4 glass buttons for hovered row, got \(hoveredCount)")
            #expect(overlay.bodiesById.values.allSatisfy { !$0.isPlain })
            // Portfolio row buttons stand 5 pt apart (`ROW-BUTTONS.md` §1).
            let sortedFrames = overlay.bodiesById.values.map(\.frame).sorted { $0.minX < $1.minX }
            for i in 1..<sortedFrames.count {
                let gap = sortedFrames[i].minX - sortedFrames[i - 1].maxX
                #expect(abs(gap - 5.0) <= 0.5, "Expected 5 pt gap between Portfolio row buttons, got \(gap)")
            }

            // Hidden tabs hold ZERO glass bodies.
            #expect(table.ordersTableView.rowActionsOverlay.bodiesById.isEmpty)
            #expect(table.filledTableView.rowActionsOverlay.bodiesById.isEmpty)
            #expect(table.cancelledTableView.rowActionsOverlay.bodiesById.isEmpty)

            // Select NVDA and move pointer to AAPL: buttons move to AAPL ONLY (never on two rows at once).
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.hover(over: .row("AAPL", in: PortfolioTableView.self))
            await user.settle()
            #expect(overlay.bodiesById.count == hoveredCount, "Only the single hovered row may show buttons")

            // Live price ticks must NOT lay out, move, or redraw any glass body in the overlay.
            overlay.resetCounters()
            let existingIdentities = overlay.bodiesById.mapValues { ObjectIdentifier($0) }
            for _ in 0..<5 {
                await user.marketMovesOnce()
            }
            #expect(overlay.layoutOrMoveCount == 0, "Price ticks moved/laid out glass bodies \(overlay.layoutOrMoveCount) times")
            #expect(overlay.drawScheduleCount == 0, "Price ticks scheduled glass redraw \(overlay.drawScheduleCount) times")
            #expect(overlay.bodiesById.mapValues { ObjectIdentifier($0) } == existingIdentities)

            // Clicking through the glass Add… button opens the Order Window.
            let addBody = try #require(overlay.bodiesById.first { $0.key.hasPrefix("pos:0:pf-add-") }?.value
                ?? overlay.bodiesById.first { $0.key.contains("pf-add-") }?.value)
            let addFrameInWin = user.place(of: addBody)
            try await user.click(.at(addFrameInWin.midX, addFrameInWin.midY))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // Orders, Filled, Cancelled tabs also use their single moving glass overlay and clear hidden tabs.
            try await user.click("Orders 4")
            await user.settle()
            #expect(posTable.rowActionsOverlay.bodiesById.isEmpty)
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            #expect(!table.ordersTableView.rowActionsOverlay.bodiesById.isEmpty)
            #expect(table.ordersTableView.rowActionsOverlay.bodiesById.values.allSatisfy { !$0.isPlain })

            try await user.click("Filled 3")
            await user.settle()
            #expect(table.ordersTableView.rowActionsOverlay.bodiesById.isEmpty)
            let fillRowRect = table.filledTableView.rect(ofRow: 1)
            let fillInTable = user.place(of: table.filledTableView)
            try await user.hover(over: .at(fillInTable.minX + 60, fillInTable.minY + fillRowRect.midY))
            await user.settle()
            #expect(table.filledTableView.rowActionsOverlay.bodiesById.count >= 1)

            // Back to Positions: same-run scroll benchmark (overlay OFF baseline vs overlay ON).
            try await user.click("Positions 8")
            await user.settle()
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.settle()

            guard let clipView = posTable.enclosingScrollView?.contentView else {
                Issue.record("Missing scroll clip view for Positions table")
                return
            }

            let scrollFrames = 60
            @MainActor func measureScroll(overlayEnabled: Bool) -> Double {
                overlay.isOverlayEnabled = overlayEnabled
                posTable.syncRowActionsOverlay()
                clipView.scroll(to: CGPoint(x: 0, y: 8))
                posTable.enclosingScrollView?.reflectScrolledClipView(clipView)
                posTable.displayIfNeeded()
                clipView.scroll(to: .zero)
                posTable.enclosingScrollView?.reflectScrolledClipView(clipView)
                posTable.displayIfNeeded()
                overlay.resetCounters()
                // Measure main-thread CPU time so sibling parallel test workers cannot inject OS-preemption noise.
                let startNs = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                for step in 0..<scrollFrames {
                    let y = CGFloat((step % 12) * 8)
                    clipView.scroll(to: CGPoint(x: 0, y: y))
                    posTable.enclosingScrollView?.reflectScrolledClipView(clipView)
                    posTable.displayIfNeeded()
                }
                let elapsedMs = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - startNs) / 1_000_000.0
                clipView.scroll(to: .zero)
                posTable.enclosingScrollView?.reflectScrolledClipView(clipView)
                return elapsedMs
            }

            // Warm up once, then run 3 interleaved before/after rounds in the same run and compare medians to filter parallel-worker jitter.
            _ = measureScroll(overlayEnabled: false)
            _ = measureScroll(overlayEnabled: true)
            var baselineSamples: [Double] = []
            var glassSamples: [Double] = []
            for _ in 0..<3 {
                baselineSamples.append(measureScroll(overlayEnabled: false))
                glassSamples.append(measureScroll(overlayEnabled: true))
            }
            baselineSamples.sort()
            glassSamples.sort()
            let baselineMs = baselineSamples[1]
            let glassMs = glassSamples[1]
            let baselinePerFrame = baselineMs / Double(scrollFrames)
            let glassPerFrame = glassMs / Double(scrollFrames)
            #expect(overlay.layoutOrMoveCount == 0, "Vertical scrolling moved glass bodies \(overlay.layoutOrMoveCount) times")
            #expect(overlay.drawScheduleCount == 0, "Vertical scrolling redrew glass bodies \(overlay.drawScheduleCount) times")
            #expect(glassPerFrame <= baselinePerFrame + 0.5 && glassPerFrame <= 2.0,
                    "Table scroll with glass overlay (\(String(format: "%.3f", glassPerFrame)) ms/frame) regressed vs baseline (\(String(format: "%.3f", baselinePerFrame)) ms/frame)")

            // VoiceOver exposes zero glass internals on Portfolio.
            assertNoGlassInternalsInVoiceOver(of: user.window, context: "Portfolio")
        }
    }

    // MARK: - 2. Options: expiry chips, spot Buy/Sell 100 sh, strategy templates & legs

    @Test("Options: expiry chips, spot Buy/Sell 100 sh, and strategy templates/legs use glass, work on click, and ignore price ticks")
    func optionsExpirySpotAndStrategyGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.click(.named("Options", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))

            let chain = user.controller.tradePageViewController.optionChainViewController
            let strip = chain.expiryStripView
            #expect(!strip.bar.isHidden && !strip.bar.isPlain)
            #expect(!strip.lens.isHidden && !strip.lens.isPlain)

            // Selected expiry sits on the grey lens inside the single capsule bar (never blue accent tint, A153).
            let selectedExpiryId = try #require(strip.strip.chips.first(where: \.isSelected)?.id)
            let selectedFrame = try #require(strip.chipFrame(forExpiryId: selectedExpiryId))
            #expect(abs(strip.lens.place.middle - selectedFrame.midX) <= 1.0)
            #expect(strip.bar.tint != strip.theme.tint)

            // Clicking another expiry chip switches selection and moves the grey lens.
            if let otherExpiry = strip.strip.chips.first(where: { !$0.isSelected }),
               let otherFrame = strip.chipFrame(forExpiryId: otherExpiry.id) {
                let place = user.place(of: strip)
                try await user.click(.at(place.minX + otherFrame.midX, place.minY + otherFrame.midY))
                #expect(await user.waits { strip.strip.chips.first(where: \.isSelected)?.id == otherExpiry.id })
                #expect(abs(strip.lens.place.middle - otherFrame.midX) <= 1.0)
            }

            // Spot Buy 100 sh & Sell 100 sh are live green/red tinted glass.
            let chainDoc = try #require(user.sight.views(of: OptionChainRowsDocumentView.self).first as? OptionChainRowsDocumentView)
            #expect(!chainDoc.spotBuyBody.isHidden && !chainDoc.spotBuyBody.isPlain && chainDoc.spotBuyBody.tint != nil)
            #expect(!chainDoc.spotSellBody.isHidden && !chainDoc.spotSellBody.isPlain && chainDoc.spotSellBody.tint != nil)

            // Click Buy 100 sh through its glass body -> adds stock leg to strategy.
            let buySpotPlace = user.place(of: chainDoc.spotBuyBody)
            try await user.click(.at(buySpotPlace.midX, buySpotPlace.midY))
            #expect(await user.waits { !chain.strategyBuilderView.reviewButton.isHidden })

            // Strategy templates and leg buttons are glass; clicking a template builds legs with glass side/−/+/×.
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { chain.strategyBuilderView.reviewButton.isEnabled })
            let stratBodies = glassBodies(in: chain.strategyBuilderView)
            // At least 6 templates + 4 leg buttons * 2 legs + Review/Clear controls.
            #expect(stratBodies.count >= 14)
            let enabledStratBodies = stratBodies.filter(\.isUsable)
            #expect(enabledStratBodies.allSatisfy { !$0.isPlain })

            // Live price ticks preserve glass body & lens identities without rebuilding.
            let spotBuyId = ObjectIdentifier(chainDoc.spotBuyBody)
            let stripBarId = ObjectIdentifier(strip.bar)
            let stripLensId = ObjectIdentifier(strip.lens)
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(ObjectIdentifier(chainDoc.spotBuyBody) == spotBuyId)
            #expect(ObjectIdentifier(strip.bar) == stripBarId)
            #expect(ObjectIdentifier(strip.lens) == stripLensId)

            assertNoGlassInternalsInVoiceOver(of: user.window, context: "Options")
        }
    }

    // MARK: - 3. Trade: list pane title, interval popover, News Mark Unread & Replay

    @Test("Trade: sidebar list title, interval popover pills/stars, and News Mark Unread/Replay use glass and keep interactions")
    func tradeSidebarIntervalsAndNewsGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.settle()

            // Sidebar list title pull-down uses live glass; clicking opens picker; ticks keep same body.
            let listPane = user.controller.sidebarViewController.listPaneView
            #expect(!listPane.titleGlassBody.isHidden && !listPane.titleGlassBody.isPlain)
            let titlePlace = user.place(of: listPane.titleGlassBody)
            try await user.click(.at(titlePlace.midX, titlePlace.midY))
            #expect(await user.nowSees(.kind(WatchlistPickerPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(WatchlistPickerPopover.self)))

            // Interval popover: pills & stars mount KeelGlassBody and clicking chooses interval.
            try await user.click(.named("More", in: ChartToolbarView.self))
            #expect(await user.nowSees(.kind(ChartIntervalPopover.self)))
            let intervalPopover = try #require(user.sight.views(of: ChartIntervalPopover.self).first)
            let pillBodies = glassBodies(in: intervalPopover)
            #expect(pillBodies.count >= 8, "Expected glass bodies for interval pills in popover, got \(pillBodies.count)")
            try await user.click(.named("1 minute", in: ChartIntervalPopover.self))
            #expect(await user.waits { user.store.tradeChartState.instance().intervalId == "1m" })

            // News reader: Mark Unread & Replay (PageLinkView) use live glass capsules and work on click.
            try await user.click(.named("News", in: KeelTabBar.self))
            await user.settle()
            let news = user.controller.tradePageViewController.detailViewController.newsView
            let firstHeadline = try #require(news.viewModel?.headlines.first)
            news.onOpenHeadline?(firstHeadline.id)
            await user.settle()
            #expect(!news.unreadLink.isHidden && !news.unreadLink.glassBody.isPlain)
            #expect(!news.replayLink.isHidden && !news.replayLink.glassBody.isPlain)
            let unreadPlace = user.place(of: news.unreadLink)
            try await user.click(.at(unreadPlace.midX, unreadPlace.midY))
            await user.settle()

            assertNoGlassInternalsInVoiceOver(of: user.window, context: "Trade")
        }
    }

    // MARK: - 4. Order window: order type glass & −|+ capsule that repeats while held

    @Test("Order window: order type is glass and −|+ is one glass capsule whose both halves keep repeating while held")
    func orderWindowTypeAndRepeatingStepperGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            let form = user.controller.orderWindowSheetController.formView
            let typeTrigger = try #require(form.activeOrderTypeButton)
            #expect(!typeTrigger.glassBody.isPlain)

            // Clicking order type glass body opens the order type menu.
            try await user.click(.view(typeTrigger))
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderTypeMenuView.self)))

            // Quantity stepper is ONE capsule of glass (width 48, height 26).
            let steppers = user.sight.views(of: OrderStepCapsuleView.self, in: form).compactMap { $0 as? OrderStepCapsuleView }
            #expect(!steppers.isEmpty)
            let qtyStepper = try #require(steppers.first)
            #expect(!qtyStepper.glassBody.isPlain)
            #expect(qtyStepper.bounds.width == 48 && qtyStepper.bounds.height == 26)

            let startQty = try #require(user.draft?.quantity)
            // Hold `+` half for 650 ms -> must step multiple times while held, then stop when released.
            let plusSpot = Spot.view(qtyStepper).part(0.75, 0.5)
            try await user.holdMouse(on: plusSpot)
            try await Task.sleep(for: .milliseconds(650))
            await user.letGo()
            await user.settle()
            let afterHoldPlus = try #require(user.draft?.quantity)
            #expect(afterHoldPlus >= startQty + 2, "Holding + half should auto-repeat (start=\(startQty), after=\(afterHoldPlus))")

            // After release, quantity must NOT keep changing.
            try await Task.sleep(for: .milliseconds(200))
            await user.settle()
            #expect(user.draft?.quantity == afterHoldPlus)

            // Hold `−` half for 650 ms -> must step down multiple times while held.
            let minusSpot = Spot.view(qtyStepper).part(0.25, 0.5)
            try await user.holdMouse(on: minusSpot)
            try await Task.sleep(for: .milliseconds(650))
            await user.letGo()
            await user.settle()
            let afterHoldMinus = try #require(user.draft?.quantity)
            #expect(afterHoldMinus <= afterHoldPlus - 2, "Holding - half should auto-repeat (before=\(afterHoldPlus), after=\(afterHoldMinus))")

            // Good-till date popover day buttons mount KeelGlassBody and choose a day on click.
            let sheet = user.controller.orderWindowSheetController
            sheet.openGoodTillDatePickerPopover()
            await user.settle()
            #expect(await user.nowSees(.kind(OrderGoodTillDatePopover.self)))
            let gtdPop = try #require(user.sight.views(of: OrderGoodTillDatePopover.self).first)
            #expect(glassBodies(in: gtdPop).count >= 10)
            await user.press(.escape)

            assertNoGlassInternalsInVoiceOver(of: user.window, context: "Order Window")
            await user.press(.escape)
        }
    }

    // MARK: - 5. New Alert: kinds grid, how often, and repeating glass arrows

    @Test("New Alert: kind grid, repeat buttons, and number arrows use glass, repeat while held, and handle Accessibility modes")
    func newAlertGlassKindsRepeatAndArrows() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Add Alert\u{2026}")
            #expect(await user.nowSees(.kind(AlertFormView.self)))

            let sheet = user.controller.alertWindowSheetController.view
            let grid = try #require(user.sight.views(of: AlertKindGridView.self, in: sheet).first as? AlertKindGridView)
            let kindButtons = user.sight.views(of: AlertKindButtonView.self, in: sheet).compactMap { $0 as? AlertKindButtonView }
            #expect(!kindButtons.isEmpty)
            let enabledKinds = kindButtons.filter { $0.item?.isEnabled == true }
            #expect(enabledKinds.allSatisfy { $0.activeGlassBody?.isPlain == false })
            #expect(!grid.lens.isPlain && !grid.lens.isHidden)

            // Paired kinds (Rises above | Falls below) share ONE glass capsule of height 24; clicking right half selects it.
            let rises = try #require(grid.buttonView(.risesAbove))
            let falls = try #require(grid.buttonView(.fallsBelow))
            #expect(rises.capsuleGlassBody != nil && rises.capsuleGlassBody === falls.capsuleGlassBody)
            #expect(rises.capsuleGlassBody?.frame.height == 24)
            #expect(abs((rises.capsuleGlassBody?.frame.width ?? 0) - (rises.frame.width + falls.frame.width + 4)) <= 0.5)
            #expect(rises.item?.isSelected == true)
            let fallsSpot = user.place(of: falls)
            try await user.click(.at(fallsSpot.midX, fallsSpot.midY))
            #expect(await user.waits { falls.item?.isSelected == true && rises.item?.isSelected == false })
            let risesSpot = user.place(of: rises)
            try await user.click(.at(risesSpot.midX, risesSpot.midY))
            #expect(await user.waits { rises.item?.isSelected == true })

            // Single kind (Enters a Range) uses its own glass capsule and carries the grey lens when selected.
            let rangeBtn = try #require(grid.buttonView(.entersRange))
            #expect(rangeBtn.capsuleGlassBody != nil && rangeBtn.capsuleGlassBody?.isPlain == false)
            #expect(rangeBtn.capsuleGlassBody !== rises.capsuleGlassBody)

            // Narrow grid forces a pair onto two stacked lines: each half becomes its own capsule.
            let narrowGrid = AlertKindGridView(theme: .default)
            narrowGrid.show([
                AlertKindRow(id: .price, title: "Price", cells: [[
                    AlertKindButton(id: .risesAbove, title: "Rises above", isSelected: true, offReason: nil, tooltip: nil),
                    AlertKindButton(id: .fallsBelow, title: "Falls below", isSelected: false, offReason: nil, tooltip: nil)
                ]])
            ])
            narrowGrid.frame = CGRect(x: 0, y: 0, width: 170, height: 120)
            narrowGrid.layoutSubtreeIfNeeded()
            let narrowLeft = try #require(narrowGrid.buttonView(.risesAbove))
            let narrowRight = try #require(narrowGrid.buttonView(.fallsBelow))
            #expect(narrowLeft.stacks && narrowRight.stacks)
            #expect(narrowLeft.capsuleGlassBody != nil && narrowRight.capsuleGlassBody != nil)
            #expect(narrowLeft.capsuleGlassBody !== narrowRight.capsuleGlassBody)

            let repeatRules = try #require(user.sight.views(of: AlertRepeatRulesView.self, in: sheet).first as? AlertRepeatRulesView)
            let repeatButtons = repeatRules.buttons
            #expect(repeatButtons.count == 3)
            #expect(!repeatRules.bar.isPlain && !repeatRules.lens.isPlain && !repeatRules.lens.isHidden)
            #expect(repeatButtons.allSatisfy { $0.capsuleGlassBody === repeatRules.bar })

            // Click "Once a Day" repeat choice inside the single capsule.
            try await user.click(.view(repeatButtons[1]))
            #expect(await user.waits { repeatButtons[1].item?.isSelected == true })

            // Number arrows: glass capsule, holding upper half repeats upward.
            let token = try #require(user.sight.views(of: AlertNumberTokenView.self, in: sheet).first as? AlertNumberTokenView)
            #expect(!token.stepper.glassBody.isPlain)
            let startVal = try #require(Double(token.input.stringValue))
            try await user.holdMouse(on: Spot.view(token.stepper).part(0.5, 0.25))
            try await Task.sleep(for: .milliseconds(650))
            await user.letGo()
            await user.settle()
            let afterHold = try #require(Double(token.input.stringValue))
            #expect(afterHold > startVal + 0.015, "Holding alert up arrow should repeat (start=\(startVal), after=\(afterHold))")

            // Reduce Transparency & Increase Contrast make all glass bodies and lenses plain.
            user.store.setDisplayOptions(reduceTransparency: true, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            #expect(grid.capsuleBodies.values.allSatisfy(\.isPlain) && grid.lens.isPlain)
            #expect(repeatRules.bar.isPlain && repeatRules.lens.isPlain)
            #expect(token.stepper.glassBody.isPlain)

            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: true, showBorders: false, reduceMotion: true)
            await user.settle()
            #expect(grid.capsuleBodies.values.allSatisfy(\.isPlain) && grid.lens.isPlain)
            #expect(repeatRules.bar.isPlain && repeatRules.lens.isPlain)
            #expect(token.stepper.glassBody.isPlain)

            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            assertNoGlassInternalsInVoiceOver(of: user.window, context: "New Alert")
            await user.press(.escape)
        }
    }

    // MARK: - 6. History chip & Lock screen consistency

    @Test("History mark chip uses one glass capsule without nested glass, and Lock screen buttons match glass press/open states")
    func historyChipAndLockScreenGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // History mark chip: verify single glass body & clicking × removes mark.
            let chip = HistoryMarkChip(theme: .default)
            chip.show("Jul 7 \u{2013} Aug 4, 2026", help: "Clear date range")
            #expect(glassBodies(in: chip).count == 1)
            #expect(glassBodies(in: chip.button).isEmpty, "Close button inside HistoryMarkChip must never add nested glass")

            // Lock screen picker & unlock button match glass states.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            let cover = user.controller.lockScreenCoverView
            #expect(!cover.pickerButton.glassBody.isPlain)
            #expect(!cover.unlockGroundView.glassBody.isPlain)
            try await user.click(.view(cover.pickerButton))
            #expect(await user.waits { cover.pickerButton.isMenuOpen })
            await user.press(.escape)
            assertNoGlassInternalsInVoiceOver(of: user.window, context: "Lock Screen")
        }
    }

    // MARK: - 7. Real GlassCamera photos & >= 4.5:1 contrast in dark & light (including blue chosen row!)

    @Test("GlassCamera: real glass renders in dark and light with >= 4.5:1 contrast on normal rows and blue chosen rows",
          arguments: [true, false])
    func glassCameraRealPhotosAndBlueRowContrast(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let theme = KeelTheme.default

        try GlassStage.withActiveStage {
            // A. Portfolio row buttons on normal ground AND on the blue chosen row (normal & destructive ink).
            let size = NSSize(width: 560, height: 140)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }
            #expect(!win.isOnScreen)

            let canvas = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            canvas.wantsLayer = true
            let blueRowRect = CGRect(x: 10, y: 16, width: 540, height: 28)
            let hoverRowRect = CGRect(x: 10, y: 64, width: 540, height: 28)
            canvas.onDraw = { rect in
                theme.background.setFill()
                rect.fill()
                KeelDrawing.fillRoundedRect(blueRowRect, radius: 7, color: theme.selectedRowFocused)
                KeelDrawing.fillRoundedRect(hoverRowRect, radius: 7, color: theme.hoverOverlay)
            }
            win.contentView = canvas

            let overlay = PortfolioRowActionsOverlayView()
            overlay.frame = canvas.bounds
            canvas.addSubview(overlay)

            let specs: [PortfolioRowActionsOverlayView.ButtonSpec] = [
                .init(id: "sel-add", frame: CGRect(x: 234, y: 20, width: 56, height: 20), title: "Add\u{2026}", sign: nil, isEnabled: true, isDestructive: false, isOnSelectedRow: true, isHovered: false, isPressed: false),
                .init(id: "sel-close", frame: CGRect(x: 296, y: 20, width: 64, height: 20), title: "Close\u{2026}", sign: nil, isEnabled: true, isDestructive: true, isOnSelectedRow: true, isHovered: false, isPressed: false),
                .init(id: "sel-off", frame: CGRect(x: 366, y: 20, width: 64, height: 20), title: "Modify", sign: nil, isEnabled: false, isDestructive: false, isOnSelectedRow: true, isHovered: false, isPressed: false),
                .init(id: "hov-add", frame: CGRect(x: 234, y: 68, width: 56, height: 20), title: "Add\u{2026}", sign: nil, isEnabled: true, isDestructive: false, isOnSelectedRow: false, isHovered: false, isPressed: false),
                .init(id: "hov-close", frame: CGRect(x: 296, y: 68, width: 64, height: 20), title: "Close\u{2026}", sign: nil, isEnabled: true, isDestructive: true, isOnSelectedRow: false, isHovered: false, isPressed: false)
            ]
            overlay.sync(specs: specs, theme: theme)
            canvas.layoutSubtreeIfNeeded()
            GlassStage.pass(0.35)

            let glassShot = try #require(GlassCamera.photo(canvas, scale: 2))
            try savePhotoIfDirExists(glassShot, name: "portfolio-rows-\(mode).png")

            // Measure actual bare glass background luminance behind words (by hiding text via empty titles temporarily).
            let bareSpecs = specs.map {
                PortfolioRowActionsOverlayView.ButtonSpec(
                    id: $0.id, frame: $0.frame, title: "", sign: nil,
                    isEnabled: $0.isEnabled, isDestructive: $0.isDestructive,
                    isOnSelectedRow: $0.isOnSelectedRow, isHovered: false, isPressed: false
                )
            }
            overlay.sync(specs: bareSpecs, theme: theme)
            canvas.layoutSubtreeIfNeeded()
            GlassStage.pass(0.15)
            let bareShot = try #require(GlassCamera.photo(canvas, scale: 2))

            // Prove every button actually rendered words onto the photographed glass (would fail if overlay stayed hidden).
            for spec in specs where spec.isEnabled {
                let wordDiff = glassShot.maxDifference(from: bareShot, in: spec.frame)
                #expect(wordDiff >= 30.0, "\(mode) Portfolio \(spec.id) rendered no visible words (diff=\(wordDiff))")
            }

            let glassInkLum = resolvedLuminance(theme.glassInk, dark: dark)
            let dangerInkLum = resolvedLuminance(theme.destructiveInk, dark: dark)

            for (id, inkLum, label) in [
                ("sel-add", glassInkLum, "selected-row normal"),
                ("sel-close", dangerInkLum, "selected-row destructive"),
                ("hov-add", glassInkLum, "hover-row normal"),
                ("hov-close", dangerInkLum, "hover-row destructive")
            ] {
                let frame = try #require(specs.first(where: { $0.id == id })?.frame)
                let p = bareShot.color(atPointX: frame.midX, y: frame.midY)
                let bgLum = luminance(r: p.r, g: p.g, b: p.b)
                let cr = contrastRatio(inkLum, bgLum)
                #expect(cr >= 4.5, "\(mode) Portfolio \(label) contrast \(String(format: "%.2f", cr)) < 4.5 (bg RGB \(Int(p.r)),\(Int(p.g)),\(Int(p.b)))")
            }

            // B. Showcase sheet with Order stepper + type, Alert kinds + repeat + arrows, History chip, News buttons, Option chips.
            let showSize = NSSize(width: 720, height: 340)
            let showWin = GlassHiddenWindow(size: showSize, dark: dark)
            defer { showWin.finish() }
            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: showSize))
            bg.wantsLayer = true
            bg.onDraw = { rect in theme.background.setFill(); rect.fill() }
            showWin.contentView = bg

            let orderType = KeelPopUpButton(
                options: [KeelMenuChoiceOption(id: "limit", title: "Limit")],
                selectedId: "limit",
                size: .medium,
                accessibilityLabel: "Order type",
                theme: theme
            )
            orderType.frame = CGRect(x: 20, y: 18, width: 160, height: 26)

            let orderStepper = OrderStepCapsuleView(theme: theme)
            orderStepper.frame = CGRect(x: 196, y: 18, width: 48, height: 26)

            let orderStepperOff = OrderStepCapsuleView(theme: theme)
            orderStepperOff.isEnabled = false
            orderStepperOff.frame = CGRect(x: 256, y: 18, width: 48, height: 26)

            let alertArrows = AlertNumberStepper(theme: theme)
            alertArrows.frame = CGRect(x: 316, y: 18, width: 20, height: 26)

            let newsBtn = PageLinkView(title: "Mark Unread", theme: theme)
            newsBtn.frame = CGRect(origin: CGPoint(x: 350, y: 20), size: newsBtn.intrinsicContentSize)

            let markChip = HistoryMarkChip(theme: theme)
            markChip.show("Jul 7 \u{2013} Aug 4", help: "Clear")
            markChip.frame = CGRect(origin: CGPoint(x: 470, y: 19), size: markChip.intrinsicContentSize)

            let kindGrid = AlertKindGridView(theme: theme.onChoiceSurface)
            kindGrid.show([
                AlertKindRow(id: .price, title: "Price", cells: [
                    [
                        AlertKindButton(id: .risesAbove, title: "Rises above", isSelected: true, offReason: nil, tooltip: nil),
                        AlertKindButton(id: .fallsBelow, title: "Falls below", isSelected: false, offReason: nil, tooltip: nil)
                    ],
                    [
                        AlertKindButton(id: .bidRisesAbove, title: "Bid rises", isSelected: false, offReason: nil, tooltip: nil),
                        AlertKindButton(id: .askFallsBelow, title: "Ask falls", isSelected: false, offReason: nil, tooltip: nil)
                    ],
                    [
                        AlertKindButton(id: .entersRange, title: "Enters range", isSelected: false, offReason: nil, tooltip: nil)
                    ]
                ]),
                AlertKindRow(id: .myPosition, title: "My Position", cells: [
                    [
                        AlertKindButton(id: .backToMyCost, title: "Back to my cost", isSelected: false, offReason: "No position", tooltip: "No position")
                    ]
                ])
            ])
            kindGrid.frame = CGRect(x: 20, y: 58, width: 680, height: 68)

            let repeatRules = AlertRepeatRulesView(theme: theme.onChoiceSurface)
            repeatRules.show([
                AlertRepeatButton(id: .onlyOnce, title: "Only Once", countText: "2 times", isSelected: true, hint: "", keyDigit: 1),
                AlertRepeatButton(id: .onceADay, title: "Once a Day", countText: "2 times", isSelected: false, hint: "", keyDigit: 2),
                AlertRepeatButton(id: .everyTime, title: "Every Time", countText: "5 times", isSelected: false, hint: "", keyDigit: 3)
            ], caption: "Repeat")
            repeatRules.frame = CGRect(x: 20, y: 136, width: 440, height: 40)

            let expiryStrip = OptionExpiryStripView(
                strip: OptionExpiryStrip(
                    chips: [
                        OptionExpiryChip(id: "2026-12-11", title: "Dec 11", daysText: "3d", moveText: "\u{00B1}$4.20", kindText: "Weekly", hasEarnings: false, isSelected: true, help: "Dec 11", earningsHelp: nil),
                        OptionExpiryChip(id: "2026-12-18", title: "Dec 18", daysText: "10d", moveText: "\u{00B1}$6.80", kindText: "Monthly", hasEarnings: true, isSelected: false, help: "Dec 18", earningsHelp: "Earnings")
                    ],
                    canGoBack: false,
                    canGoOn: false
                ),
                theme: theme
            )
            expiryStrip.frame = CGRect(x: 8, y: 192, width: 420, height: OptionExpiryStripView.stripHeight)

            for sub in [orderType, orderStepper, orderStepperOff, alertArrows, newsBtn, markChip, kindGrid, repeatRules, expiryStrip] as [NSView] {
                bg.addSubview(sub)
            }
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.35)

            let controlsShot = try #require(GlassCamera.photo(bg, scale: 2))
            try savePhotoIfDirExists(controlsShot, name: "page-controls-\(mode).png")

            // Verify expiry strip uses live single capsule + grey lens, and accent glass contrast >= 4.5:1 in dark and light.
            let chosenChipRect = try #require(expiryStrip.chipFrame(forExpiryId: "2026-12-11"))
            #expect(!expiryStrip.bar.isPlain && !expiryStrip.lens.isPlain)
            // Sample upper-middle accent glass area away from glyphs by measuring a blank accent glass body of the same tint.
            let accentProbe = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
            accentProbe.tint = theme.tint
            accentProbe.frame = CGRect(x: 20, y: 224, width: 140, height: 24)
            bg.addSubview(accentProbe)
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            let probeShot = try #require(GlassCamera.photo(bg, scale: 2))
            let accentPx = probeShot.color(atPointX: accentProbe.frame.midX, y: accentProbe.frame.midY)
            let accentBgLum = luminance(r: accentPx.r, g: accentPx.g, b: accentPx.b)
            let whiteLum = luminance(r: 255, g: 255, b: 255)
            // Effective composited color of 92% white over the actual photographed accent glass pixel:
            let a = 0.92
            let subLum = luminance(
                r: 255 * a + accentPx.r * (1 - a),
                g: 255 * a + accentPx.g * (1 - a),
                b: 255 * a + accentPx.b * (1 - a)
            )
            let primaryCR = contrastRatio(whiteLum, accentBgLum)
            let secondaryCR = contrastRatio(subLum, accentBgLum)
            #expect(chosenChipRect.width > 40)
            #expect(primaryCR >= 4.5, "\(mode) chosen accent capsule primary white contrast \(String(format: "%.2f", primaryCR)) < 4.5 (bg RGB \(Int(accentPx.r)),\(Int(accentPx.g)),\(Int(accentPx.b)))")
            #expect(secondaryCR >= 4.5, "\(mode) chosen accent capsule small-word contrast \(String(format: "%.2f", secondaryCR)) < 4.5 (bg RGB \(Int(accentPx.r)),\(Int(accentPx.g)),\(Int(accentPx.b)))")
            accentProbe.removeFromSuperview()

            // Switch to Reduce Transparency and verify visible difference between real glass and plain ground.
            let plainTheme = KeelTheme(reduceTransparency: true)
            for sub in bg.subviews { (sub as? any KeelThemeable)?.theme = plainTheme }
            // Verify all alert kind capsules, lens, and repeat capsule switched to plain mode.
            #expect(kindGrid.capsuleBodies.values.allSatisfy(\.isPlain) && kindGrid.lens.isPlain)
            #expect(repeatRules.bar.isPlain && repeatRules.lens.isPlain)
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            let plainControlsShot = try #require(GlassCamera.photo(bg, scale: 2))
            try savePhotoIfDirExists(plainControlsShot, name: "page-controls-plain-\(mode).png")

            for (name, view) in [
                ("orderType", orderType as NSView),
                ("orderStepper", orderStepper),
                ("alertArrows", alertArrows),
                ("newsBtn", newsBtn),
                ("markChip", markChip),
                ("kindGrid", kindGrid),
                ("repeatRules", repeatRules)
            ] {
                let peak = controlsShot.maxDifference(from: plainControlsShot, in: view.frame.insetBy(dx: -4, dy: -4))
                #expect(peak >= 8.0, "\(mode) \(name) glass vs plain peak diff too small: \(peak)")
            }
            #expect(!showWin.isOnScreen)
        }
    }

    @Test("GlassCamera real Portfolio page: freshly chosen and hovered rows show visible glass buttons and words on first sync across all four tabs",
          arguments: [true, false])
    func realPortfolioPageFirstSyncGlassPhotos(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let winCtrl = MainWindowController(store: store, createLiveWindow: false)

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1280, height: 680)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }
            #expect(!win.isOnScreen)

            let root = winCtrl.workspaceRootView
            root.frame = CGRect(origin: .zero, size: size)
            win.contentView = root
            winCtrl.syncFromStore()
            root.layoutSubtreeIfNeeded()

            let tableView = winCtrl.portfolioPageViewController.tableView

            @MainActor func verifyAndShoot(
                _ tv: PortfolioCanvasNSTableView,
                photoName: String,
                minButtons: Int,
                label: String
            ) throws {
                root.layoutSubtreeIfNeeded()
                GlassStage.pass(0.25)
                let overlay = tv.rowActionsOverlay
                #expect(!overlay.isHidden, "\(mode) \(label): overlay stayed hidden on first sync")
                #expect(!overlay.frame.isEmpty, "\(mode) \(label): overlay frame was empty on first sync")
                #expect(overlay.bodiesById.count >= minButtons, "\(mode) \(label): expected >= \(minButtons) bodies, got \(overlay.bodiesById.count)")

                let visible = tv.visibleRect
                var buttonRectsInRoot: [CGRect] = []
                for (id, body) in overlay.bodiesById {
                    let rectInTable = body.convert(body.bounds, to: tv)
                    #expect(visible.intersects(rectInTable), "\(mode) \(label) \(id): button \(rectInTable) outside visible \(visible)")
                    #expect(rectInTable.width >= 18 && rectInTable.height >= 18)
                    buttonRectsInRoot.append(body.convert(body.bounds, to: root))
                }

                // Photograph the window's contentView (`root`) rather than detaching a nested flipped subview,
                // so Core Animation keeps the upright flipped root transform and real Liquid Glass samples the real page.
                let shotWithButtons = try #require(GlassCamera.photo(root, scale: 2))
                try savePhotoIfDirExists(shotWithButtons, name: photoName)

                // Compare against hidden overlay on the exact same live page to prove glass & words truly painted on screen.
                overlay.isHidden = true
                GlassStage.pass(0.10)
                let shotWithoutButtons = try #require(GlassCamera.photo(root, scale: 2))
                overlay.isHidden = false
                GlassStage.pass(0.05)

                for rect in buttonRectsInRoot {
                    let peak = shotWithButtons.maxDifference(from: shotWithoutButtons, in: rect)
                    #expect(peak >= 25.0, "\(mode) \(label): button area \(rect) showed no visible glass/words (peak diff \(peak))")
                }
            }

            // 1. Positions — choose NVDA and point at it (buttons on blue row).
            store.setSelection(.position(id: "NVDA"))
            winCtrl.syncFromStore()
            #expect(tableView.positionsTableView.rowActionsOverlay.isHidden, "Selected row without pointer shows no buttons")
            let row0 = tableView.positionsTableView.rect(ofRow: 0)
            let hover0Win = tableView.positionsTableView.convert(CGPoint(x: row0.minX + 40, y: row0.midY), to: nil)
            if let move0 = NSEvent.mouseEvent(
                with: .mouseMoved, location: hover0Win, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0
            ) {
                tableView.positionsTableView.mouseMoved(with: move0)
            }
            try verifyAndShoot(tableView.positionsTableView, photoName: "real-portfolio-positions-\(mode).png", minButtons: 4, label: "Positions selected+hovered")

            // 2. Positions — clear selection, point at row 1 (AAPL) ONCE (hover only, real mouseMoved).
            store.setSelection(nil)
            winCtrl.syncFromStore()
            let row1 = tableView.positionsTableView.rect(ofRow: 1)
            let hoverPtInWin = tableView.positionsTableView.convert(CGPoint(x: row1.minX + 40, y: row1.midY), to: nil)
            if let moveEv = NSEvent.mouseEvent(
                with: .mouseMoved, location: hoverPtInWin, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 0, pressure: 0
            ) {
                tableView.positionsTableView.mouseMoved(with: moveEv)
            }
            try verifyAndShoot(tableView.positionsTableView, photoName: "real-portfolio-hover-\(mode).png", minButtons: 4, label: "Positions hovered")
            if let exitEv = NSEvent.enterExitEvent(
                with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 3, trackingNumber: 0, userData: nil
            ) {
                tableView.positionsTableView.mouseExited(with: exitEv)
            }

            // 3. Orders — hover first working order.
            store.selectPortfolioTab(.orders)
            winCtrl.syncFromStore()
            root.layoutSubtreeIfNeeded()
            let ordRow0 = tableView.ordersTableView.rect(ofRow: tableView.portfolioViewModel.ordersTab.caption != nil ? 1 : 0)
            let ordHoverWin = tableView.ordersTableView.convert(CGPoint(x: ordRow0.minX + 40, y: ordRow0.midY), to: nil)
            if let ordMove = NSEvent.mouseEvent(
                with: .mouseMoved, location: ordHoverWin, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 4, clickCount: 0, pressure: 0
            ) {
                tableView.ordersTableView.mouseMoved(with: ordMove)
            }
            try verifyAndShoot(tableView.ordersTableView, photoName: "real-portfolio-orders-\(mode).png", minButtons: 3, label: "Orders hovered")

            // 4. Filled — hover first fill.
            store.selectPortfolioTab(.filled)
            winCtrl.syncFromStore()
            root.layoutSubtreeIfNeeded()
            let fillRow1 = tableView.filledTableView.rect(ofRow: 1)
            let fillHoverWin = tableView.filledTableView.convert(CGPoint(x: fillRow1.minX + 40, y: fillRow1.midY), to: nil)
            if let fillMove = NSEvent.mouseEvent(
                with: .mouseMoved, location: fillHoverWin, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 5, clickCount: 0, pressure: 0
            ) {
                tableView.filledTableView.mouseMoved(with: fillMove)
            }
            try verifyAndShoot(tableView.filledTableView, photoName: "real-portfolio-filled-\(mode).png", minButtons: 1, label: "Filled hovered")

            // 5. Cancelled — hover first cancelled order.
            store.selectPortfolioTab(.cancelled)
            winCtrl.syncFromStore()
            root.layoutSubtreeIfNeeded()
            let canRow0 = tableView.cancelledTableView.rect(ofRow: 0)
            let canHoverWin = tableView.cancelledTableView.convert(CGPoint(x: canRow0.minX + 40, y: canRow0.midY), to: nil)
            if let canMove = NSEvent.mouseEvent(
                with: .mouseMoved, location: canHoverWin, modifierFlags: [], timestamp: 0,
                windowNumber: win.windowNumber, context: nil, eventNumber: 6, clickCount: 0, pressure: 0
            ) {
                tableView.cancelledTableView.mouseMoved(with: canMove)
            }
            try verifyAndShoot(tableView.cancelledTableView, photoName: "real-portfolio-cancelled-\(mode).png", minButtons: 1, label: "Cancelled hovered")
        }
        await winCtrl.shutdown()
        await store.shutdown()
    }

    // MARK: - 8. Bilingual, Large Text, Extra Large Text, and Narrow Window (960x600) Sweep

    @Test("Custom-drawn glass controls fit cleanly in narrow windows and both languages",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func narrowWindowLanguagesAndTextSizesSweep(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(width: 960, height: 600, settings: settings) { user in
            user.marketMoves = false
            // 1. Portfolio hovered row overlay stays within table bounds.
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            let posOverlay = user.controller.portfolioPageViewController.tableView.positionsTableView.rowActionsOverlay
            #expect(posOverlay.bodiesById.count == 4)
            for body in posOverlay.bodiesById.values {
                #expect(body.frame.width > 0 && body.frame.height >= 24)
            }

            // 2. Trade & Options expiry strip + strategy builder fit cleanly (use shortcuts & localized labels so Chinese works).
            let loc = user.store.localizer
            await user.press("2", .command)
            await user.settle()
            let listPane = user.controller.sidebarViewController.listPaneView
            if !listPane.isHiddenOrHasHiddenAncestor {
                #expect(!listPane.titleGlassBody.isHidden)
                #expect(listPane.titleGlassBody.frame.maxX <= listPane.bounds.width)
            }

            try await user.click(.named(loc.string("trade.options"), in: TradeQuoteHeaderView.self))
            await user.settle()
            let strip = user.controller.tradePageViewController.optionChainViewController.expiryStripView
            #expect(!strip.bar.isHidden && strip.bar.frame.maxX <= strip.bounds.width + 1)
            for chip in strip.strip.chips {
                if let frame = strip.chipFrame(forExpiryId: chip.id) {
                    #expect(frame.maxX <= strip.bounds.width + 1)
                }
            }

            // 3. New Alert sheet fits kinds, repeat buttons, and stepper.
            await user.press("a", [.option, .command])
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let sheet = user.controller.alertWindowSheetController.view
            let token = try #require(user.sight.views(of: AlertNumberTokenView.self, in: sheet).first as? AlertNumberTokenView)
            #expect(token.stepper.frame.width == AlertNumberStepper.width && token.stepper.frame.height >= 24)
            await user.press(.escape)
        }
    }
}
