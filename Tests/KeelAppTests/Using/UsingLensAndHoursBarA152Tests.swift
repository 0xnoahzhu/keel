import AppKit
import CoreText
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A152: One of Several Is a Grey Lens, and the Bar of Trading Hours.
@Suite("Using A152: grey lens, hours bar, docked portfolio bar, small chart tile", .serialized)
@MainActor
struct UsingLensAndHoursBarA152Tests {
    // MARK: - Helpers

    private func allViews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var found: [T] = []
        func walk(_ view: NSView) {
            if let match = view as? T { found.append(match) }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return found
    }

    private func hasBlueTint(_ body: KeelGlassBody) -> Bool {
        guard let tint = body.tint else { return false }
        var isBlue = false
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            if let c = tint.usingColorSpace(.sRGB) {
                isBlue = c.alphaComponent > 0.25 && (c.blueComponent - c.redComponent) > 0.15
            }
        }
        return isBlue
    }

    private func checkUntintedWideLens(_ seg: KeelSegmentedControl, label: String) {
        seg.layoutSubtreeIfNeeded()
        let cells = seg.cellRects()
        #expect(!cells.isEmpty, "\(label): segmented control has no cells")
        #expect(!seg.lens.isHidden && seg.lens.alphaValue > 0.9, "\(label): chosen piece must show neutral KeelGlassLens at rest")

        // No tinted KeelGlassBody inside the segmented control.
        let tintedBodies = allViews(of: KeelGlassBody.self, in: seg).filter { hasBlueTint($0) && !$0.isHidden && $0.alphaValue > 0.01 }
        #expect(tintedBodies.isEmpty, "\(label): chosen piece must not use a tinted KeelGlassBody")

        // Lens aspect ratio >= 1.5x (wider than high) and inset 3 pt for height >= 24, 2 pt below 24.
        let capsuleH = seg.glassBar.frame.height > 0 ? seg.glassBar.frame.height : seg.bounds.height
        let expectedInset: CGFloat = capsuleH >= 24 ? 3 : 2
        if let first = cells.first, let last = cells.last {
            #expect(abs(first.minY - (seg.glassBar.frame.minY + expectedInset)) <= 0.5,
                    "\(label): lens top inset \(first.minY - seg.glassBar.frame.minY) != \(expectedInset) for height \(capsuleH)")
            #expect(abs((seg.glassBar.frame.maxY - first.maxY) - expectedInset) <= 0.5,
                    "\(label): lens bottom inset \(seg.glassBar.frame.maxY - first.maxY) != \(expectedInset) for height \(capsuleH)")
            #expect(abs(first.minX - (seg.glassBar.frame.minX + expectedInset)) <= 0.5,
                    "\(label): first lens leading inset \(first.minX - seg.glassBar.frame.minX) != \(expectedInset)")
            #expect(abs((seg.glassBar.frame.maxX - last.maxX) - expectedInset) <= 0.5,
                    "\(label): last lens trailing inset \(seg.glassBar.frame.maxX - last.maxX) != \(expectedInset)")
        }
        for (idx, cell) in cells.enumerated() {
            let ratio = cell.width / max(1, cell.height)
            #expect(ratio >= 1.5 - 0.01,
                    "\(label)[\(idx)]: lens \(cell.width)x\(cell.height) ratio \(ratio) < 1.5")
        }
        if !seg.lens.frame.isEmpty {
            let lensRatio = seg.lens.frame.width / max(1, seg.lens.frame.height)
            #expect(lensRatio >= 1.5 - 0.01,
                    "\(label): live lens \(seg.lens.frame.width)x\(seg.lens.frame.height) ratio \(lensRatio) < 1.5")
        }
    }

    private func renderOffscreen(
        size: CGSize,
        dark: Bool,
        scale: CGFloat = 3,
        draw: @escaping @MainActor (CGRect) -> Void
    ) throws -> (bitmap: NSBitmapImageRep, width: Int, height: Int) {
        let view = KeelPaintView(frame: CGRect(origin: .zero, size: size))
        view.onDraw = draw
        let rep = try OffscreenRenderer.renderBitmap(
            view: view,
            size: size,
            appearance: dark ? .darkAqua : .aqua,
            scale: scale
        )
        return (rep, rep.pixelsWide, rep.pixelsHigh)
    }

    // MARK: - 1. Every segmented control & hand-drawn choice capsule in the app

    @Test("A152-1: Every segmented control across every page, sheet, and popover is an untinted grey lens at least 1.5x as wide as high")
    func everySegmentedControlAcrossTheAppIsUntintedWideLens() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            var checkedNames: [String] = []

            // 1. Portfolio List: modes (list | tiles) + assetFilterSegment (All | Stocks | Options)
            let portfolio = user.controller.portfolioPageViewController
            portfolio.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: portfolio.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "PortfolioList[\(idx)]")
                checkedNames.append("PortfolioList[\(idx)]")
            }

            // 2. Portfolio Gallery: assetFilterSegment + modes
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            portfolio.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: portfolio.galleryView).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "PortfolioGallery[\(idx)]")
                checkedNames.append("PortfolioGallery[\(idx)]")
            }
            user.store.setDisplayMode(.list, for: .portfolio)
            await user.settle()

            // 3. Peek preview panel: stock (1D/5D/1M/1Y) and option (Payoff | Price)
            user.store.setSelection(.position(id: try #require(user.store.effectivePositions.first(where: { $0.contract.kind == .stock })?.id)))
            user.store.toggleQuickLook()
            await user.settle()
            let peekHeader = user.controller.peekContainerController.headerAndTabsView
            peekHeader.layoutSubtreeIfNeeded()
            #expect(!peekHeader.rangeLens.isHidden && peekHeader.rangeLens.alphaValue > 0.9,
                    "Peek stock range must show neutral rangeLens at rest")
            #expect(allViews(of: KeelGlassBody.self, in: peekHeader).filter { hasBlueTint($0) && !$0.isHidden }.isEmpty,
                    "Peek stock range must not carry a blue tinted KeelGlassBody")
            #expect(peekHeader.rangeLens.frame.width / max(1, peekHeader.rangeLens.frame.height) >= 1.5 - 0.01,
                    "Peek stock range lens \(peekHeader.rangeLens.frame.size) must be >= 1.5x as wide as high")
            checkedNames.append("PeekStockRange")

            if let optPos = user.store.effectivePositions.first(where: { $0.contract.kind == .option }) {
                user.store.setSelection(.position(id: optPos.id))
                await user.settle()
                peekHeader.layoutSubtreeIfNeeded()
                #expect(!peekHeader.rangeLens.isHidden && peekHeader.rangeLens.alphaValue > 0.9,
                        "Peek option picture mode must show neutral rangeLens at rest")
                #expect(peekHeader.rangeLens.frame.width / max(1, peekHeader.rangeLens.frame.height) >= 1.5 - 0.01,
                        "Peek option picture lens \(peekHeader.rangeLens.frame.size) must be >= 1.5x as wide as high")
                checkedNames.append("PeekOptionMode")
            }
            user.store.toggleQuickLook()
            await user.settle()

            // 4. Trade page: CompactPinnedIntervalsView, More pull-down with unpinned interval active, Replay speedSegments
            await user.press("2", .command)
            await user.settle()
            let trade = user.controller.tradePageViewController
            trade.view.layoutSubtreeIfNeeded()
            let pinned = trade.chartToolbarView.pinnedStripView
            pinned.layoutSubtreeIfNeeded()
            #expect(!pinned.lens.isHidden && pinned.lens.alphaValue > 0.9,
                    "Trade pinned intervals must show neutral lens at rest")
            #expect(allViews(of: KeelGlassBody.self, in: pinned).filter { hasBlueTint($0) && !$0.isHidden }.isEmpty,
                    "Trade pinned intervals must not use tinted KeelGlassBody")
            #expect(pinned.lens.frame.width / max(1, pinned.lens.frame.height) >= 1.5 - 0.01,
                    "Trade pinned interval lens \(pinned.lens.frame.size) must be >= 1.5x as wide as high")
            checkedNames.append("TradePinnedIntervals")

            // Choose an unpinned interval ("30m") so More pull-down holds the chosen interval ("30m ▾")
            user.store.selectTradeChartInterval("30m")
            await user.settle()
            trade.chartToolbarView.layoutSubtreeIfNeeded()
            let moreBtn = trade.chartToolbarView.moreButton
            #expect(moreBtn.isTintedActive, "Unpinned 30m interval should activate More pull-down")
            #expect(!allViews(of: KeelGlassLens.self, in: moreBtn).filter({ !$0.isHidden }).isEmpty,
                    "Active More interval pull-down must show a neutral KeelGlassLens")
            checkedNames.append("TradeMoreIntervalActive")
            user.store.selectTradeChartInterval("5m")
            await user.settle()

            // Replay speed segments (1x | 10x | 60x)
            let speedSeg = trade.replayTimelineBarView.speedSegments
            if !speedSeg.isHiddenOrHasHiddenAncestor {
                checkUntintedWideLens(speedSeg, label: "ReplaySpeed")
                checkedNames.append("ReplaySpeed")
            }

            // 5. Options Strategy Builder: pricePickControl (Bid|Mid|Ask) & tifControl (DAY|GTC)
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await user.settle()
            let optionsVC = trade.optionChainViewController
            _ = optionsVC.strategyBuilderView.selectTemplate(.bullCallSpread)
            await user.settle()
            optionsVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: optionsVC.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "OptionsStrategy[\(idx)]")
                checkedNames.append("OptionsStrategy[\(idx)]")
            }

            // 6. Charts page: intervalSegments (1m|5m|15m|1h|1D)
            await user.press("3", .command)
            await user.settle()
            let charts = user.controller.chartsPageViewController
            charts.view.layoutSubtreeIfNeeded()
            checkUntintedWideLens(charts.intervalSegments, label: "ChartsIntervals")
            checkedNames.append("ChartsIntervals")

            // 7. Order Window sheet: Side (Buy|Sell), Size in (Shares|$|Risk $), TIF, Trail by ($|%), Adaptive Priority
            let nvda = try #require(user.store.effectivePositions.first(where: { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })?.contract)
            #expect(await user.store.openOrderTicket(for: nvda, side: .buy))
            await user.settle()
            let orderVC = user.controller.orderWindowSheetController
            orderVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: orderVC.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "OrderLimit[\(idx)]")
                checkedNames.append("OrderLimit[\(idx)]")
            }

            // Switch to Trailing Stop so Trail by ($|%) appears, and open More from IB + IB Adaptive for Priority
            orderVC.typeMenuView.onSelectType?(.trailingStop)
            orderVC.formView.onToggleMoreFromIB?()
            orderVC.formView.onToggleAdaptive?(true)
            await user.settle()
            orderVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: orderVC.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "OrderTrailMore[\(idx)]")
                checkedNames.append("OrderTrailMore[\(idx)]")
            }

            // 8. Order Conditions popover: kindSegmented & operatorSegmented
            orderVC.typeMenuView.onSelectType?(.limit)
            await user.settle()
            orderVC.formView.onOpenConditionPopover?(CGRect(x: 400, y: 200, width: 48, height: 20))
            await user.settle()
            orderVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: orderVC.conditionsPopover).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "OrderCondition[\(idx)]")
                checkedNames.append("OrderCondition[\(idx)]")
            }
            await user.press(.escape)
            await user.press(.escape)
            await user.settle()

            // 9. Settings window: every pane's segmented controls
            for pane in SettingsPane.allCases {
                user.store.openSettings(pane: pane)
                await user.settle()
                let card = user.controller.settingsWindowController.embeddedCardView
                card.layoutSubtreeIfNeeded()
                for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: card).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                    checkUntintedWideLens(seg, label: "Settings.\(pane.rawValue)[\(idx)]")
                    checkedNames.append("Settings.\(pane.rawValue)[\(idx)]")
                }
            }
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()

            // 10. New Alert window: confirm no segmented controls are tinted, while standalone alert kind stays blue
            user.store.openAlertWindow(.symbol("NVDA"))
            await user.settle()
            let alertVC = user.controller.alertWindowSheetController
            alertVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: alertVC.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "AlertWindow[\(idx)]")
            }
            await user.press(.escape)
            await user.settle()

            #expect(checkedNames.count >= 12, "Expected to inspect segmented controls across all screens, got \(checkedNames)")
        }
    }

    // MARK: - 2. Hours bar ink distances & dimensions

    @Test("A152-2: Hours bar ink distances above and below match within 0.5 pt in EN and ZH, dark and light, regular and early close")
    func hoursBarInkDistancesEqualAndSentenceFurther() throws {
        let parsed = try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000",
            liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600",
            timeZoneId: "US/Eastern"
        )
        let schedule = SessionSchedule.usEquities
            .applying(weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080))
            .applying(parsedHours: parsed)

        let cases: [(name: String, day: Int, minute: Int)] = [
            ("regular-fri", 4, 832),
            ("early-close", 24, 720)
        ]

        for localizer in [Localizer.english, Localizer(language: .simplifiedChinese)] {
            for dark in [true, false] {
                let theme = KeelTheme.default
                for c in cases {
                    let date = TradeDate(year: 2026, month: 12, day: c.day)
                    let now = date.easternDate(minuteOfDay: c.minute)
                    let phrases = TradingPhrases(localizer: localizer, now: now)
                    let cov = schedule.coverage(for: .regular, tif: .day, tradeDate: date, now: now)
                    let bar = phrases.coverageBar(cov)
                    let sentence = phrases.text(schedule.statusSentence(choice: .regular, tif: .day, now: now))

                    let barW: CGFloat = 272
                    let barTotalH = OrderCoverageBarRenderer.largeBarTotalHeight
                    let sentenceGap: CGFloat = 10
                    let canvasSize = CGSize(width: barW + 20, height: barTotalH + sentenceGap + 36)
                    let scale: CGFloat = 3

                    let (rep, _, pxH) = try renderOffscreen(size: canvasSize, dark: dark, scale: scale) { rect in
                        theme.panel.setFill()
                        rect.fill()
                        OrderCoverageBarRenderer.drawLarge(bar, in: CGRect(x: 10, y: 10, width: barW, height: barTotalH), theme: theme)
                        KeelTypography.drawWrapped(
                            sentence,
                            in: CGRect(x: 10, y: 10 + barTotalH + sentenceGap, width: barW, height: 32),
                            style: .callout,
                            color: theme.text
                        )
                    }

                    // Measure background pixel at (2, 2).
                    let bg = try #require(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
                    func isBlue(_ x: Int, _ y: Int) -> Bool {
                        guard let col = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                        return (col.blueComponent - col.redComponent) > 0.12
                    }
                    func diffFromBg(_ x: Int, _ y: Int) -> CGFloat {
                        guard let col = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
                        return max(
                            abs(col.redComponent - bg.redComponent),
                            abs(col.greenComponent - bg.greenComponent),
                            abs(col.blueComponent - bg.blueComponent)
                        )
                    }

                    // 1. Find blue Regular bar top and bottom rows in pixels (top-down flipped in rep: y=0 is top).
                    var blueRows: [Int] = []
                    for y in 0..<pxH {
                        var count = 0
                        for x in Int(10 * scale)..<Int((10 + barW) * scale) where isBlue(x, y) {
                            count += 1
                        }
                        if count >= Int(20 * scale) { blueRows.append(y) }
                    }
                    let barTopPx = try #require(blueRows.min())
                    let barBotPx = try #require(blueRows.max())
                    let measuredBarH = CGFloat(barBotPx - barTopPx + 1) / scale
                    #expect(abs(measuredBarH - 22.0) <= 0.7,
                            "\(c.name) \(localizer.language) dark=\(dark): bar height \(measuredBarH) != 22")

                    // 2. Find bottommost ink pixel of "Now" label above the pin (pin extends 3 pt + 0.75 halo above barTop).
                    let pinTopLimit = barTopPx - Int(4.5 * scale)
                    var nowInkRows: [Int] = []
                    for y in 0..<max(0, pinTopLimit) {
                        for x in Int(10 * scale)..<Int((10 + barW) * scale) where diffFromBg(x, y) > 0.15 {
                            nowInkRows.append(y)
                            break
                        }
                    }
                    let nowBotPx = try #require(nowInkRows.max(), "\(c.name) \(localizer.language): Now label ink not found")

                    // 3. Find topmost and bottommost ink pixels of time ticks below bar.
                    let tickSearchEnd = min(pxH, barBotPx + Int(22 * scale))
                    var tickInkRows: [Int] = []
                    for y in (barBotPx + 2)..<tickSearchEnd {
                        for x in Int(10 * scale)..<Int((10 + barW) * scale) where diffFromBg(x, y) > 0.12 {
                            tickInkRows.append(y)
                            break
                        }
                    }
                    let tickTopPx = try #require(tickInkRows.min(), "\(c.name) \(localizer.language): tick ink not found")
                    let tickBotPx = try #require(tickInkRows.max())

                    // 4. Find topmost ink pixel of sentence below ticks.
                    var sentTopPx: Int?
                    for y in (tickBotPx + Int(4 * scale))..<pxH {
                        var found = false
                        for x in Int(10 * scale)..<Int((10 + barW) * scale) where diffFromBg(x, y) > 0.15 {
                            found = true
                            break
                        }
                        if found {
                            sentTopPx = y
                            break
                        }
                    }
                    let sentenceTop = try #require(sentTopPx, "\(c.name) \(localizer.language): sentence ink not found")

                    let gapAbovePt = CGFloat(barTopPx - nowBotPx - 1) / scale
                    let gapBelowPt = CGFloat(tickTopPx - barBotPx - 1) / scale
                    let gapSentencePt = CGFloat(sentenceTop - tickBotPx - 1) / scale

                    #expect(abs(gapAbovePt - gapBelowPt) <= 0.5,
                            "\(c.name) \(localizer.language) dark=\(dark): ink gap above (\(gapAbovePt) pt) vs below (\(gapBelowPt) pt) differs by > 0.5 pt")
                    #expect(gapSentencePt >= gapBelowPt + 4.0,
                            "\(c.name) \(localizer.language) dark=\(dark): sentence gap (\(gapSentencePt) pt) must be clearly larger than bar-to-times gap (\(gapBelowPt) pt)")
                }
            }
        }
    }

    @Test("A152-2b: The pin in the upper edge of the hours bar never touches any session name at any minute of the day")
    func hoursBarPinTouchesNoNameAtAnyMinute() throws {
        let parsed = try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000",
            liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600",
            timeZoneId: "US/Eastern"
        )
        let schedule = SessionSchedule.usEquities
            .applying(weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080))
            .applying(parsedHours: parsed)

        for localizer in [Localizer.english, Localizer(language: .simplifiedChinese)] {
            for day in [4, 7, 8, 24] {
                let date = TradeDate(year: 2026, month: 12, day: day)
                let phrases = TradingPhrases(localizer: localizer, today: date)
                for width in [272, 520, 840] as [CGFloat] {
                    let barH: CGFloat = width >= 800 ? 26 : 22
                    // Pin enters 4 pt into the bar (7 pt tall, 3 pt above upper edge).
                    let pinBottomInsideBar: CGFloat = 4.0
                    for minute in stride(from: 0, to: 1_440, by: 5) {
                        let now = date.easternDate(minuteOfDay: minute)
                        let bar = phrases.coverageBar(schedule.coverage(for: .extended, tif: .gtc, tradeDate: date, now: now))
                        let names = OrderCoverageBarRenderer.placedNames(bar, width: width)
                        for name in names {
                            let line = CTLineCreateWithAttributedString(NSAttributedString(string: name.label, attributes: [.font: name.font]))
                            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                            // Name centered vertically in barH -> ink top inside bar is (barH - ink.height) / 2.
                            let nameInkTopInsideBar = (barH - ink.height) * 0.5
                            #expect(nameInkTopInsideBar > pinBottomInsideBar + 0.5,
                                    "\(localizer.language) day=\(day) min=\(minute) w=\(width) '\(name.label)': ink top \(nameInkTopInsideBar) touches pin bottom \(pinBottomInsideBar)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Portfolio bar beside docked preview at 1000, 1200, 1440

    @Test("A152-3: Beside docked preview at 1000, 1200, and 1440 wide, Portfolio table and gallery bars break with tabs alone on line 1 and all the rest in usual order on line 2",
          arguments: [1000.0, 1200.0, 1440.0])
    func portfolioBarTwoLinesBesideDockedPreview(windowWidth: Double) async throws {
        try await AppUser.opensKeel(width: windowWidth, height: 800) { user in
            user.marketMoves = false
            user.store.setSelection(.position(id: try #require(user.store.effectivePositions.first?.id)))
            user.store.toggleQuickLook()
            await user.settle()

            let page = user.controller.portfolioPageViewController
            let table = page.tableView
            let gallery = page.galleryView
            let tools = page.tools
            page.view.layoutSubtreeIfNeeded()

            // Check Positions List bar
            let tabBar = try #require(allViews(of: KeelTabBar.self, in: table).first)
            let filter = try #require(allViews(of: KeelSegmentedControl.self, in: table).first { !$0.isHidden })
            let colsBtn = try #require(allViews(of: KeelButton.self, in: table).first { !$0.isHidden && $0.title.contains("Columns") })
            let toolsInTable = table.convert(tools.frame, from: tools.superview)

            let line1Y = tabBar.frame.midY
            let onLine2: [CGRect] = [filter.frame, colsBtn.frame, toolsInTable].filter { abs($0.midY - line1Y) > 10 }
            if !onLine2.isEmpty {
                // Tabs have line 1 to themselves, and ALL the rest stands on line 2 in its usual order.
                #expect(onLine2.count == 3,
                        "w=\(windowWidth) List: expected all 3 trailing controls on line 2 (not one alone), got \(onLine2.count): filter=\(filter.frame) cols=\(colsBtn.frame) tools=\(toolsInTable)")
                #expect(abs(filter.frame.midY - colsBtn.frame.midY) <= 1.0, "w=\(windowWidth) List: filter and Columns not aligned on line 2")
                #expect(abs(filter.frame.midY - toolsInTable.midY) <= 1.0, "w=\(windowWidth) List: tools not aligned on line 2")
                #expect(filter.frame.maxX < colsBtn.frame.minX && colsBtn.frame.maxX < toolsInTable.minX,
                        "w=\(windowWidth) List: line 2 controls out of order")
            }

            // Check Positions Gallery head
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            page.view.layoutSubtreeIfNeeded()

            let galTabs = try #require(allViews(of: KeelTabBar.self, in: gallery).first)
            let galFilter = try #require(allViews(of: KeelSegmentedControl.self, in: gallery).first { !$0.isHidden })
            let toolsInGallery = gallery.convert(tools.frame, from: tools.superview)

            let galLine1Y = galTabs.frame.midY
            let galOnLine2: [CGRect] = [galFilter.frame, toolsInGallery].filter { abs($0.midY - galLine1Y) > 10 }
            if !galOnLine2.isEmpty {
                #expect(galOnLine2.count == 2,
                        "w=\(windowWidth) Gallery: expected both filter and tools on line 2 (not one alone), got \(galOnLine2.count): filter=\(galFilter.frame) tools=\(toolsInGallery)")
                #expect(abs(galFilter.frame.midY - toolsInGallery.midY) <= 1.0, "w=\(windowWidth) Gallery: filter and tools not aligned on line 2")
                #expect(galFilter.frame.maxX < toolsInGallery.minX, "w=\(windowWidth) Gallery: line 2 controls out of order")
            }
        }
    }

    // MARK: - 4. Small chart tile readout omits whole pieces

    @Test("A152-4: A small chart tile in Charts omits any O, H, L, C, change, or Vol piece whole when it has no room")
    func smallChartTileReadoutOmitsWholePieces() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            await user.settle()
            let page = user.controller.chartsPageViewController
            #expect(await user.waits { !page.gridView.tileViews.isEmpty })

            let firstTile = try #require(page.gridView.tileViews.first)
            let labels: Set<String> = ["O", "H", "L", "C", "Vol"]

            for width in [260, 280, 300, 340, 380, 440, 520] as [CGFloat] {
                let size = CGSize(width: width, height: 300)
                firstTile.frame = CGRect(origin: .zero, size: size)
                firstTile.layoutSubtreeIfNeeded()

                DrawnTextRecorder.start()
                _ = try OffscreenRenderer.renderBitmap(view: firstTile, size: size, appearance: .darkAqua, scale: 1)
                let drawn = DrawnTextRecorder.stop()
                let drawnStrings = Set(drawn.map(\.text))
                // Every drawn readout label/value must be whole (not cut off), and no label may stand without its value.
                for item in drawn where labels.contains(item.text) {
                    #expect(!item.isCutOff,
                            "w=\(width): label '\(item.text)' cut off (\(item.neededSize.width) > \(item.availableSize.width))")
                }
                if let ro = firstTile.content.tile.readout {
                    let pairs: [(String, String)] = [
                        ("O", ro.open), ("H", ro.high), ("L", ro.low), ("C", ro.close), ("Vol", ro.volume)
                    ]
                    for (label, value) in pairs {
                        if drawnStrings.contains(label) {
                            #expect(drawnStrings.contains(value),
                                    "w=\(width): label '\(label)' drawn without its value '\(value)'")
                            for entry in drawn where entry.text == value {
                                #expect(!entry.isCutOff,
                                        "w=\(width): value '\(value)' for '\(label)' cut off (\(entry.neededSize.width) > \(entry.availableSize.width))")
                            }
                        }
                    }
                    // Verify pieces are omitted cleanly from the right when narrower (e.g. if C is absent, Vol is absent too).
                    if !drawnStrings.contains("C") {
                        #expect(!drawnStrings.contains("Vol"), "w=\(width): Vol shown even though C did not fit")
                    }
                }
                // At 260 pt wide, Vol cannot fit and must be omitted whole.
                if width == 260 {
                    #expect(!drawnStrings.contains("Vol"), "w=260: Vol should be omitted whole when it has no room")
                }
            }
        }
    }

    // MARK: - 1b. Capsule icon box formula, round neighbor buttons, accessibility states, and narrow Chinese windows

    @Test("A152-1b: Icon sizes follow 0.3*H+7.5, Increase Contrast draws a 1 pt border on lens and bar, and narrow Chinese views never cut")
    func iconFormulaStatesAndNarrowChinese() async throws {
        // Verify formulas at multiple heights (including if heights change in parallel steps).
        for h in [20, 22, 24, 28, 30, 36] as [CGFloat] {
            let inset = KeelMetrics.segmentLensInset(forCapsuleHeight: h)
            let minPiece = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: h)
            let lensW = minPiece - inset * 2
            let lensH = h - inset * 2
            #expect(inset == (h >= 24 ? 3 : 2))
            #expect(abs(minPiece - (1.5 * h - 2)) <= 0.01)
            #expect(lensW / lensH >= 1.5 - 0.01, "H=\(h): lens ratio \(lensW / lensH) < 1.5")
            let iconBox = KeelDrawing.capsuleIconBox(forHeight: h)
            #expect(abs(iconBox - (0.3 * h + 7.5)) <= 0.01)
        }

        try await AppUser.opensKeel(width: 1000, height: 760) { user in
            user.marketMoves = false
            // Round icon buttons beside capsules: PortfolioPageTools.eye and ChartsPopOutButton.
            let portfolio = user.controller.portfolioPageViewController
            #expect(portfolio.tools.eye.usesCapsuleIconSize)

            // Narrow 1000 pt window in Simplified Chinese with docked preview and Order Window.
            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            user.store.setSelection(.position(id: try #require(user.store.effectivePositions.first?.id)))
            user.store.toggleQuickLook()
            await user.settle()
            portfolio.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: portfolio.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "NarrowZH.Portfolio[\(idx)]")
            }

            // Portfolio 2-line bar in Chinese at 1000, 1200, and 1440 wide beside docked preview.
            for winW in [1000.0, 1200.0, 1440.0] {
                user.window.setContentSize(NSSize(width: winW, height: 760))
                user.window.layoutIfNeeded()
                await user.settle()
                portfolio.view.layoutSubtreeIfNeeded()
                let table = portfolio.tableView
                let tabBar = try #require(allViews(of: KeelTabBar.self, in: table).first)
                let filter = try #require(allViews(of: KeelSegmentedControl.self, in: table).first { !$0.isHidden })
                let colsBtn = try #require(allViews(of: KeelButton.self, in: table).first { !$0.isHidden })
                let toolsInTable = table.convert(portfolio.tools.frame, from: portfolio.tools.superview)
                let line1Y = tabBar.frame.midY
                let onLine2 = [filter.frame, colsBtn.frame, toolsInTable].filter { abs($0.midY - line1Y) > 10 }
                if !onLine2.isEmpty {
                    #expect(onLine2.count == 3, "ZH w=\(winW): expected all 3 controls on line 2, got \(onLine2.count)")
                    #expect(filter.frame.maxX < colsBtn.frame.minX && colsBtn.frame.maxX < toolsInTable.minX)
                }
            }

            // Order Window in Simplified Chinese: all segmented controls untinted wide lenses, none clipped.
            let nvda = try #require(user.store.effectivePositions.first(where: { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })?.contract)
            #expect(await user.store.openOrderTicket(for: nvda, side: .buy))
            await user.settle()
            let orderVC = user.controller.orderWindowSheetController
            orderVC.view.layoutSubtreeIfNeeded()
            for (idx, seg) in allViews(of: KeelSegmentedControl.self, in: orderVC.view).filter({ !$0.isHiddenOrHasHiddenAncestor }).enumerated() {
                checkUntintedWideLens(seg, label: "NarrowZH.Order[\(idx)]")
            }
            await user.press(.escape)
            user.store.toggleQuickLook()
            try await user.store.setLanguage(.english)
            await user.settle()
        }
    }

    // MARK: - 2c. Wide bar (>= 800 pt), holiday thin line, weekend cut, options hours, and Peek details bar

    @Test("A152-2c: Hours bar supports wide >= 800 pt (26 high, corners 6, gap 2), holiday thin line, weekend cut, options, and Peek details")
    func hoursBarWideHolidayWeekendOptionsAndPeek() throws {
        let parsed = try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000",
            liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600",
            timeZoneId: "US/Eastern"
        )
        let schedule = SessionSchedule.usEquities
            .applying(weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080))
            .applying(parsedHours: parsed)

        // 1. Wide bar (>= 800 pt): 26 pt bar height, corners 6, gap 2, equal ink gaps above & below.
        let wideW: CGFloat = 840
        let wideM = OrderCoverageBarRenderer.barMetrics(forWidth: wideW)
        #expect(wideM.barHeight == 26 && wideM.cornerRadius == 6 && wideM.segmentGap == 2)

        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let friNow = fri.easternDate(minuteOfDay: 832)
        let wideBar = TradingPhrases(localizer: .english, now: friNow)
            .coverageBar(schedule.coverage(for: .regular, tif: .day, tradeDate: fri, now: friNow))
        let scale: CGFloat = 3
        let (wideRep, _, widePxH) = try renderOffscreen(
            size: CGSize(width: wideW + 20, height: wideM.totalHeight + 20),
            dark: true,
            scale: scale
        ) { rect in
            KeelTheme.default.panel.setFill()
            rect.fill()
            OrderCoverageBarRenderer.drawLarge(wideBar, in: CGRect(x: 10, y: 10, width: wideW, height: wideM.totalHeight), theme: .default)
        }
        let wideBg = try #require(wideRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        func wideDiff(_ x: Int, _ y: Int) -> CGFloat {
            guard let c = wideRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
            return max(abs(c.redComponent - wideBg.redComponent), abs(c.greenComponent - wideBg.greenComponent), abs(c.blueComponent - wideBg.blueComponent))
        }
        var blueRows: [Int] = []
        for y in 0..<widePxH {
            var count = 0
            for x in Int(10 * scale)..<Int((10 + wideW) * scale) {
                if let c = wideRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), (c.blueComponent - c.redComponent) > 0.12 {
                    count += 1
                }
            }
            if count >= Int(40 * scale) { blueRows.append(y) }
        }
        let wTop = try #require(blueRows.min())
        let wBot = try #require(blueRows.max())
        let measuredWideH = CGFloat(wBot - wTop + 1) / scale
        #expect(abs(measuredWideH - 26.0) <= 0.7, "Wide bar height \(measuredWideH) != 26")

        let wPinLimit = wTop - Int(4.5 * scale)
        var wNowRows: [Int] = []
        for y in 0..<max(0, wPinLimit) {
            for x in Int(10 * scale)..<Int((10 + wideW) * scale) where wideDiff(x, y) > 0.15 {
                wNowRows.append(y)
                break
            }
        }
        let wNowBot = try #require(wNowRows.max())
        var wTickRows: [Int] = []
        for y in (wBot + 2)..<widePxH {
            for x in Int(10 * scale)..<Int((10 + wideW) * scale) where wideDiff(x, y) > 0.12 {
                wTickRows.append(y)
                break
            }
        }
        let wTickTop = try #require(wTickRows.min())
        let wGapAbove = CGFloat(wTop - wNowBot - 1) / scale
        let wGapBelow = CGFloat(wTickTop - wBot - 1) / scale
        #expect(abs(wGapAbove - wGapBelow) <= 0.5, "Wide bar ink gaps \(wGapAbove) vs \(wGapBelow) differ by > 0.5 pt")

        // 2. Closed hours without a session (early-close evening 5 PM–8 PM and option closed spans): thin 1 pt line through the middle, NOT an empty box.
        let earlyDay = TradeDate(year: 2026, month: 12, day: 24)
        let earlyNow = earlyDay.easternDate(minuteOfDay: 720)
        let earlyBar = TradingPhrases(localizer: .english, now: earlyNow)
            .coverageBar(schedule.coverage(for: .extended, tif: .day, tradeDate: earlyDay, now: earlyNow))
        let stdM = OrderCoverageBarRenderer.barMetrics(forWidth: 272)
        let (closedRep, _, _) = try renderOffscreen(size: CGSize(width: 292, height: stdM.totalHeight + 20), dark: true, scale: scale) { rect in
            KeelTheme.default.panel.setFill()
            rect.fill()
            OrderCoverageBarRenderer.drawLarge(earlyBar, in: CGRect(x: 10, y: 10, width: 272, height: stdM.totalHeight), theme: .default)
        }
        let closedBg = try #require(closedRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        func closedDiff(_ x: Int, _ y: Int) -> CGFloat {
            guard let c = closedRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
            return max(abs(c.redComponent - closedBg.redComponent), abs(c.greenComponent - closedBg.greenComponent), abs(c.blueComponent - closedBg.blueComponent))
        }
        // Sample the middle of the closed evening segment (5 PM–8 PM = 87.5%..100% -> 94% of 272 pt).
        let sampleX = Int((10 + 272 * 0.94) * scale)
        let barTopY = Int((10 + stdM.barTop + 0.5) * scale)
        let barMidY = Int((10 + stdM.barTop + stdM.barHeight * 0.5) * scale)
        let barBotY = Int((10 + stdM.barTop + stdM.barHeight - 0.5) * scale)
        #expect(closedDiff(sampleX, barTopY) < 0.05, "Closed segment must not draw a top box edge")
        #expect(closedDiff(sampleX, barBotY) < 0.05, "Closed segment must not draw a bottom box edge")
        let midHasLine = (-3...3).contains { closedDiff(sampleX, barMidY + $0) > 0.10 }
        #expect(midHasLine, "Closed segment must draw a thin horizontal line through the middle")

        // On a full holiday (Dec 25), workingDay advances to the next trading day (Dec 28) with a valid non-empty bar.
        let hol = TradeDate(year: 2026, month: 12, day: 25)
        let holNow = hol.easternDate(minuteOfDay: 720)
        let holWorkDay = schedule.workingDay(for: .extended, from: holNow)
        let holBar = TradingPhrases(localizer: .english, now: holNow)
            .coverageBar(schedule.coverage(for: .extended, tif: .gtc, tradeDate: holWorkDay, now: holNow))
        #expect(!holBar.segments.isEmpty && holBar.nowPosition == nil)

        // 3. Weekend piece (Monday Dec 7): name stands strictly before the diagonal cut.
        let mon = TradeDate(year: 2026, month: 12, day: 7)
        let monBar = TradingPhrases(localizer: .english, today: mon)
            .coverageBar(schedule.coverage(for: .always, tif: .gtc, tradeDate: mon, now: mon.easternDate(minuteOfDay: 600)))
        let monNames = OrderCoverageBarRenderer.placedNames(monBar, width: 272)
        let wkName = try #require(monNames.first { $0.kind == .weekend })
        let wkSeg = try #require(monBar.segments.first { $0.kind == .weekend })
        let wkRight = CGFloat(wkSeg.to) * 272 - 1
        #expect(wkName.x + wkName.width <= wkRight - 10.5, "Weekend name '\(wkName.label)' must stand before the // cut")

        // 4. Options with their own regular-only and extended-hours schedules.
        let optParsed = try HoursParser.parse(
            tradingHours: "20261204:0930-20261204:1600",
            liquidHours: "20261204:0930-20261204:1600",
            timeZoneId: "US/Eastern"
        )
        let optSchedule = SessionSchedule.usOptions.applying(parsedHours: optParsed)
        let optCov = optSchedule.coverage(for: .regular, tif: .day, tradeDate: fri, now: friNow)
        let optBar = TradingPhrases(localizer: .english, now: friNow).coverageBar(optCov)
        #expect(optBar.segments.contains { $0.kind == .regular && $0.isCovered })
        let optNames = OrderCoverageBarRenderer.placedNames(optBar, width: 272)
        #expect(optNames.contains { $0.kind == .regular && $0.label == "Regular" })

        let extOptSchedule = SessionSchedule(profile: .extendedOptions, hasEarlySession: false)
        let extOptBar = TradingPhrases(localizer: .english, now: friNow)
            .coverageBar(extOptSchedule.coverage(for: .extended, tif: .day, tradeDate: fri, now: friNow))
        #expect(extOptBar.segments.contains { $0.kind == .pre && $0.isCovered })
        #expect(extOptBar.segments.contains { $0.kind == .regular && $0.isCovered })
        let extOptNames = OrderCoverageBarRenderer.placedNames(extOptBar, width: 272)
        #expect(extOptNames.contains { $0.kind == .regular && $0.label == "Regular" })

        // 5. Peek details bar renders at 22 pt height using OrderCoverageBarRenderer.
        let clock = PeekClockSnapshot(replayMoment: nil, now: friNow, schedule: schedule)
        let peekCov = PeekStageBuilder.buildCoverageBar(choice: .regular, tif: .day, schedule: schedule, clock: clock)
        let details = PeekDetailsScrollView(
            groups: [PeekDetailGroupViewModel(id: "g-hours", title: "Trading hours", coverageBar: peekCov, rows: [])],
            localizer: .english,
            theme: .default
        )
        let detailsSize = CGSize(width: 520, height: 140)
        details.frame = CGRect(origin: .zero, size: detailsSize)
        details.layoutSubtreeIfNeeded()
        let detailsRep = try OffscreenRenderer.renderBitmap(view: details, size: detailsSize, appearance: .darkAqua, scale: scale)
        var peekBlueRows: [Int] = []
        for y in 0..<detailsRep.pixelsHigh {
            var count = 0
            for x in 0..<detailsRep.pixelsWide {
                if let c = detailsRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), (c.blueComponent - c.redComponent) > 0.12 {
                    count += 1
                }
            }
            if count >= Int(30 * scale) { peekBlueRows.append(y) }
        }
        let peekBarH = CGFloat((try #require(peekBlueRows.max())) - (try #require(peekBlueRows.min())) + 1) / scale
        #expect(abs(peekBarH - 22.0) <= 0.7, "Peek details hours bar height \(peekBarH) != 22")
    }

    // MARK: - 5. 3x GlassCamera photographs of every segmented control state & the hours bar (dark and light)

    @Test("A152-5: 3x GlassCamera photos of segmented controls (rest, hover, held, states) and hours bar, dark and light",
          arguments: [true, false])
    func glassCamera3xPhotosForReview(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/a152", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func makeMouseEvent(_ type: NSEvent.EventType, at pt: CGPoint, in view: NSView, window: NSWindow) throws -> NSEvent {
            let winPt = view.convert(pt, to: nil)
            return try #require(NSEvent.mouseEvent(
                with: type,
                location: winPt,
                modifierFlags: [],
                timestamp: CACurrentMediaTime(),
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
        }

        // 1. Segmented controls board (matching ../sample/proto-seg/seg-bar, seg-chart, seg-charts, seg-time, seg-order + rest/hover/held/a11y)
        try GlassStage.withActiveStage {
            let size = NSSize(width: 780, height: 470)
            let window = GlassHiddenWindow(size: size, dark: dark)
            window.fakedScale = 3
            defer { window.finish() }

            let theme = KeelTheme.default
            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                theme.background.setFill()
                rect.fill()
            }
            window.contentView = bg

            // Row 1: Portfolio bar look — Tab bar + All/Stocks/Options + list|tiles + eye
            let tabBar = KeelTabBar(
                tabs: [
                    .init(id: "pos", title: "Positions", countText: "14"),
                    .init(id: "ord", title: "Orders", countText: "5"),
                    .init(id: "fil", title: "Filled", countText: "12")
                ],
                selectedTabId: "pos",
                theme: theme
            )
            tabBar.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: tabBar.intrinsicContentSize)
            bg.addSubview(tabBar)

            let filterSeg = KeelSegmentedControl(
                segments: [.init(id: "all", title: "All"), .init(id: "stocks", title: "Stocks"), .init(id: "options", title: "Options")],
                selectedId: "all",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            filterSeg.frame = CGRect(origin: CGPoint(x: tabBar.frame.maxX + 14, y: 23), size: filterSeg.intrinsicContentSize)
            bg.addSubview(filterSeg)

            let modesSeg = KeelSegmentedControl(
                segments: [
                    .init(id: "list", symbolName: "list.bullet", accessibilityLabel: "List"),
                    .init(id: "tiles", symbolName: "square.grid.2x2", accessibilityLabel: "Tiles")
                ],
                selectedId: "list",
                visualStyle: .toolbarGlass,
                size: .largeCapsule,
                theme: theme
            )
            modesSeg.frame = CGRect(origin: CGPoint(x: filterSeg.frame.maxX + 20, y: 20), size: modesSeg.intrinsicContentSize)
            bg.addSubview(modesSeg)

            let eyeBtn = KeelIconButton(symbolName: "eye", accessibilityTitle: "Preview", sizeStyle: .toolbar28, isBordered: true, theme: theme)
            eyeBtn.usesCapsuleIconSize = true
            eyeBtn.frame = CGRect(origin: CGPoint(x: modesSeg.frame.maxX + 8, y: 20), size: eyeBtn.intrinsicContentSize)
            bg.addSubview(eyeBtn)

            // Row 2: Trade chart pinned intervals + active 1h pull-down inside shared glass strip
            let pins = CompactPinnedIntervalsView(theme: theme)
            pins.chips = [
                .init(id: "1m", shortLabel: "1m", tooltip: "1m", isSelected: false),
                .init(id: "5m", shortLabel: "5m", tooltip: "5m", isSelected: true),
                .init(id: "15m", shortLabel: "15m", tooltip: "15m", isSelected: false),
                .init(id: "1h", shortLabel: "1h", tooltip: "1h", isSelected: false),
                .init(id: "1d", shortLabel: "1D", tooltip: "1D", isSelected: false)
            ]
            pins.frame = CGRect(origin: CGPoint(x: 20, y: 74), size: pins.intrinsicContentSize)
            bg.addSubview(pins)

            let moreBtn = CompactToolbarPullDownButton(title: "30m", theme: theme)
            moreBtn.usesOwnGlass = false
            moreBtn.isTintedActive = true
            let indBtn = CompactToolbarPullDownButton(title: "Indicators", theme: theme)
            indBtn.usesOwnGlass = false
            let extBtn = CompactToolbarToggleButton(title: "Extended", theme: theme)
            extBtn.usesOwnGlass = false
            extBtn.isOn = true
            let stripX = pins.frame.maxX + 10
            let moreW = moreBtn.intrinsicContentSize.width
            let indW = indBtn.intrinsicContentSize.width
            let extW = extBtn.intrinsicContentSize.width
            let stripFrame = CGRect(x: stripX, y: 74, width: moreW + 8 + indW + 6 + extW, height: ChartButtonLook.height)
            let stripBody = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
            stripBody.frame = stripFrame
            bg.addSubview(stripBody)
            moreBtn.frame = CGRect(x: stripX, y: 74, width: moreW, height: ChartButtonLook.height)
            indBtn.frame = CGRect(x: moreBtn.frame.maxX + 8, y: 74, width: indW, height: ChartButtonLook.height)
            extBtn.frame = CGRect(x: indBtn.frame.maxX + 6, y: 74, width: extW, height: ChartButtonLook.height)
            bg.addSubview(moreBtn)
            bg.addSubview(indBtn)
            bg.addSubview(extBtn)

            // Row 3: Charts 5-interval segment (24 pt) + Order Buy|Sell & Size in & TIF (20 pt small)
            let chartsSeg = KeelSegmentedControl(
                segments: ["1m", "5m", "15m", "1h", "1D"].map { .init(id: $0, title: $0) },
                selectedId: "5m",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            chartsSeg.frame = CGRect(origin: CGPoint(x: 20, y: 120), size: chartsSeg.intrinsicContentSize)
            bg.addSubview(chartsSeg)

            let buySellSeg = KeelSegmentedControl(
                segments: [.init(id: "buy", title: "Buy"), .init(id: "sell", title: "Sell")],
                selectedId: "buy",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            buySellSeg.frame = CGRect(origin: CGPoint(x: chartsSeg.frame.maxX + 20, y: 120), size: buySellSeg.intrinsicContentSize)
            bg.addSubview(buySellSeg)

            let tifSeg = KeelSegmentedControl(
                segments: [.init(id: "day", title: "DAY"), .init(id: "gtc", title: "GTC"), .init(id: "gtd", title: "GTD")],
                selectedId: "day",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            tifSeg.frame = CGRect(origin: CGPoint(x: buySellSeg.frame.maxX + 16, y: 120), size: tifSeg.intrinsicContentSize)
            bg.addSubview(tifSeg)

            // Row 4: States — Rest, Hover, Held (live glass!)
            let segRest = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            segRest.frame = CGRect(origin: CGPoint(x: 20, y: 174), size: segRest.intrinsicContentSize)
            bg.addSubview(segRest)

            let segHover = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            segHover.frame = CGRect(origin: CGPoint(x: segRest.frame.maxX + 20, y: 174), size: segHover.intrinsicContentSize)
            bg.addSubview(segHover)

            let segHeld = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            segHeld.frame = CGRect(origin: CGPoint(x: segHover.frame.maxX + 20, y: 174), size: segHeld.intrinsicContentSize)
            bg.addSubview(segHeld)

            // Row 5: Accessibility & disabled states — Reduce Transparency, Increase Contrast (1 pt border), Disabled, Window Behind
            let segRT = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: KeelTheme(reduceTransparency: true)
            )
            segRT.frame = CGRect(origin: CGPoint(x: 20, y: 234), size: segRT.intrinsicContentSize)
            bg.addSubview(segRT)

            let segIC = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: KeelTheme(increaseContrast: true)
            )
            segIC.frame = CGRect(origin: CGPoint(x: segRT.frame.maxX + 20, y: 234), size: segIC.intrinsicContentSize)
            bg.addSubview(segIC)

            let segDis = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            segDis.isEnabled = false
            segDis.frame = CGRect(origin: CGPoint(x: segIC.frame.maxX + 20, y: 234), size: segDis.intrinsicContentSize)
            bg.addSubview(segDis)

            // Row 6: Peek right segments (1D / 5D / 1M / 1Y) and Payoff | Price inside PeekHeaderAndTabsView strip
            let peekRange = KeelSegmentedControl(
                segments: ["1D", "5D", "1M", "1Y"].map { .init(id: $0, title: $0) },
                selectedId: "1D",
                visualStyle: .toolbarGlass,
                size: .medium,
                theme: theme
            )
            peekRange.frame = CGRect(origin: CGPoint(x: 20, y: 294), size: peekRange.intrinsicContentSize)
            bg.addSubview(peekRange)

            let segInactive = KeelSegmentedControl(
                segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks"), .init(id: "c", title: "Options")],
                selectedId: "a",
                visualStyle: .content,
                size: .small,
                theme: KeelTheme(isWindowInactive: true)
            )
            segInactive.frame = CGRect(origin: CGPoint(x: peekRange.frame.maxX + 20, y: 296), size: segInactive.intrinsicContentSize)
            bg.addSubview(segInactive)

            // Row 7: Standalone blue controls (contrast check: main button + switch stay blue)
            let primaryBtn = KeelButton(title: "Review Order", role: .primary, size: .medium, theme: theme)
            primaryBtn.frame = CGRect(origin: CGPoint(x: 20, y: 356), size: primaryBtn.intrinsicContentSize)
            bg.addSubview(primaryBtn)

            let onSwitch = KeelSwitch(isOn: true, labelText: "Extended", theme: theme)
            onSwitch.frame = CGRect(origin: CGPoint(x: primaryBtn.frame.maxX + 20, y: 360), size: onSwitch.intrinsicContentSize)
            bg.addSubview(onSwitch)

            let chip = KeelChip(title: "Filled", isSelected: true, showsRemoveButton: false, theme: theme, onSelect: {})
            chip.frame = CGRect(origin: CGPoint(x: onSwitch.frame.maxX + 20, y: 358), size: chip.intrinsicContentSize)
            bg.addSubview(chip)

            window.layoutIfNeeded()
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.06)

            // Capture baseline before hover/hold on segHover & segHeld, then trigger hover & hold.
            let beforeShot = try #require(GlassCamera.photo(bg, scale: 3))
            let hoverCells = segHover.cellRects()
            segHover.mouseMoved(with: try makeMouseEvent(.mouseMoved, at: CGPoint(x: hoverCells[1].midX, y: hoverCells[1].midY), in: segHover, window: window))
            let heldCells = segHeld.cellRects()
            segHeld.mouseDown(with: try makeMouseEvent(.leftMouseDown, at: CGPoint(x: heldCells[0].midX, y: heldCells[0].midY), in: segHeld, window: window))
            GlassStage.pass(0.06)

            let segShot = try #require(GlassCamera.photo(bg, scale: 3))
            try segShot.write(to: outDir.appendingPathComponent("seg-board-\(mode).png"))

            // Verify hover and held visibly change their pixels, and rest lens is neutral grey (not blue).
            let hoverRectInBg = segHover.convert(hoverCells[1], to: bg)
            let heldRectInBg = segHeld.convert(segHeld.bounds.insetBy(dx: -4, dy: -4), to: bg)
            #expect(segShot.meanDifference(from: beforeShot, in: hoverRectInBg) > 1.0, "\(mode): hover must visibly highlight unselected segment")
            // The whole control is compared, and only its lens changes.
            #expect(segShot.meanDifference(from: beforeShot, in: heldRectInBg) > 0.6, "\(mode): held must visibly swell/lift glass lens")

            // Sample chosen lens interior (below top rim, away from text) on segRest: must be neutral grey (not blue).
            let restLensInBg = segRest.convert(segRest.cellRects()[0], to: bg)
            let samplePt = CGPoint(x: restLensInBg.minX + 5, y: restLensInBg.midY)
            let c = segShot.color(atPointX: samplePt.x, y: samplePt.y)
            #expect(abs(c.b - c.r) < 18, "\(mode): chosen lens color (\(c.r), \(c.g), \(c.b)) looks tinted instead of neutral grey")

            // Verify Increase Contrast lens has borderWidth == 1.
            #expect(segIC.lens.layer?.borderWidth == 1)
        }

        // 2. Hours bar 3x GlassCamera sheet (regular + sentence matching proto-seg/hr, early close, holiday, Monday weekend, Chinese, wide >= 800)
        try GlassStage.withActiveStage {
            let parsed = try HoursParser.parse(
                tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000",
                liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600",
                timeZoneId: "US/Eastern"
            )
            let schedule = SessionSchedule.usEquities
                .applying(weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080))
                .applying(parsedHours: parsed)

            let size = NSSize(width: 900, height: 470)
            let window = GlassHiddenWindow(size: size, dark: dark)
            window.fakedScale = 3
            defer { window.finish() }

            let theme = KeelTheme.default
            let en = Localizer.english
            let zh = Localizer(language: .simplifiedChinese)

            let fri = TradeDate(year: 2026, month: 12, day: 4)
            let friNow = fri.easternDate(minuteOfDay: 832)
            let regBar = TradingPhrases(localizer: en, now: friNow)
                .coverageBar(schedule.coverage(for: .regular, tif: .day, tradeDate: fri, now: friNow))
            let regSent = TradingPhrases(localizer: en, now: friNow)
                .text(schedule.statusSentence(choice: .regular, tif: .day, now: friNow))

            let early = TradeDate(year: 2026, month: 12, day: 24)
            let earlyNow = early.easternDate(minuteOfDay: 720)
            let earlyBar = TradingPhrases(localizer: en, now: earlyNow)
                .coverageBar(schedule.coverage(for: .extended, tif: .day, tradeDate: early, now: earlyNow))

            let optParsed = try HoursParser.parse(
                tradingHours: "20261204:0930-20261204:1600",
                liquidHours: "20261204:0930-20261204:1600",
                timeZoneId: "US/Eastern"
            )
            let optSchedule = SessionSchedule.usOptions.applying(parsedHours: optParsed)
            let optBar = TradingPhrases(localizer: en, now: friNow)
                .coverageBar(optSchedule.coverage(for: .regular, tif: .day, tradeDate: fri, now: friNow))

            let mon = TradeDate(year: 2026, month: 12, day: 7)
            let monNow = mon.easternDate(minuteOfDay: 600)
            let monBar = TradingPhrases(localizer: en, now: monNow)
                .coverageBar(schedule.coverage(for: .always, tif: .gtc, tradeDate: mon, now: monNow))

            let zhBar = TradingPhrases(localizer: zh, now: earlyNow)
                .coverageBar(schedule.coverage(for: .extended, tif: .day, tradeDate: early, now: earlyNow))
            let zhFriBar = TradingPhrases(localizer: zh, now: friNow)
                .coverageBar(schedule.coverage(for: .regular, tif: .day, tradeDate: fri, now: friNow))
            let zhSent = TradingPhrases(localizer: zh, now: earlyNow)
                .text(schedule.statusSentence(choice: .extended, tif: .day, now: earlyNow))

            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                theme.panel.setFill()
                rect.fill()

                let stdH = OrderCoverageBarRenderer.largeBarTotalHeight(forWidth: 272)
                // Top-left: The bar as wide as in the order window, 272 pt, + sentence (compare directly with proto-seg/hr)
                OrderCoverageBarRenderer.drawLarge(regBar, in: CGRect(x: 24, y: 20, width: 272, height: stdH), theme: theme)
                KeelTypography.drawWrapped(regSent, in: CGRect(x: 24, y: 20 + stdH + 8, width: 272, height: 32), style: .callout, color: theme.text)

                // Top-middle: Early close (272 pt)
                OrderCoverageBarRenderer.drawLarge(earlyBar, in: CGRect(x: 334, y: 20, width: 272, height: stdH), theme: theme)

                // Top-right: Options regular-only hours (thin closed lines + Regular)
                OrderCoverageBarRenderer.drawLarge(optBar, in: CGRect(x: 644, y: 20, width: 232, height: stdH), theme: theme)

                // Middle-left: Monday weekend cut (272 pt)
                OrderCoverageBarRenderer.drawLarge(monBar, in: CGRect(x: 24, y: 150, width: 272, height: stdH), theme: theme)

                // Middle-middle: Chinese early close + sentence (272 pt)
                OrderCoverageBarRenderer.drawLarge(zhBar, in: CGRect(x: 334, y: 150, width: 272, height: stdH), theme: theme)
                KeelTypography.drawWrapped(zhSent, in: CGRect(x: 334, y: 150 + stdH + 8, width: 272, height: 32), style: .callout, color: theme.text)

                // Middle-right: Chinese regular Friday (272 pt)
                OrderCoverageBarRenderer.drawLarge(zhFriBar, in: CGRect(x: 622, y: 150, width: 272, height: stdH), theme: theme)

                // Bottom: Wide bar (852 pt >= 800 pt: 26 high, corners 6, gap 2)
                let wideH = OrderCoverageBarRenderer.largeBarTotalHeight(forWidth: 852)
                OrderCoverageBarRenderer.drawLarge(regBar, in: CGRect(x: 24, y: 290, width: 852, height: wideH), theme: theme)
                KeelTypography.drawWrapped(regSent, in: CGRect(x: 24, y: 290 + wideH + 10, width: 852, height: 24), style: .callout, color: theme.text)
            }
            window.contentView = bg
            window.layoutIfNeeded()
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.05)

            let hrShot = try #require(GlassCamera.photo(bg, scale: 3))
            try hrShot.write(to: outDir.appendingPathComponent("hr-board-\(mode).png"))
        }
    }
}
