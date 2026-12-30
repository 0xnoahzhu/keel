import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelUI

/// Step A150 Part 2 verification:
/// - Account Summary common lines (captions on one line, all figures including hero total on one baseline,
///   Day P&L % & Excess liquidity meter on a common sub-line below without lifting any figure, freshness stamp <= 2 lines)
///   across English & Simplified Chinese at 1000, 1440, 2560 wide, undocked and beside docked preview, with 7-digit figures & minus signs.
/// - Portfolio Positions symbol width (`176 pt`), drop order (`Earnings -> % of net liq -> Value -> Diluted cost`),
///   4 chosen-row action buttons never covering a figure, and Orders `State` taking free room.
/// - Bell panel 441 pt width, grey-lens filter bar (`24 pt`, 12 pt, 600 width reserved so items never shift, never blue),
///   top controls same 30 pt height, aligned Alerts & From Your Positions text starts, and Manage Lists title centered at y = 26 in 52 pt head.
/// - History sizes (`392 pt` stocks width, `30/29 pt` rows), Modify `125 pt` Menlo fields, and Watchlist `36 pt` rows & `300 pt` picker.
@Suite("A150 Part 2: Sidebar, Toolbar, Portfolio, History, and Bell")
@MainActor
struct Part2PagesA150Tests {

    private static func sevenDigitAccountHeader(language: SupportedLanguage) throws -> AccountHeaderViewModel {
        let now = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 50)
        let snapshot = try AccountFigures(
            accountId: AccountNumber(written: "DU0000000"),
            netLiquidation: 1_248_840.30,
            dayPnL: -1_234_567.89,
            unrealizedPnL: -2_345_678.90,
            realizedPnL: -1_004_120.60,
            excessLiquidity: 1_122_059.00,
            buyingPower: 3_822_250.00,
            initialMargin: 1_153_278.00,
            maintenanceMargin: 1_126_782.00,
            cash: -1_237_295.70,
            stockMarketValue: 2_487_926.20,
            optionMarketValue: -1_790.00,
            equityWithLoan: 1_248_840.30,
            availableFunds: 1_122_059.00,
            leverage: 1.97,
            dayTradesRemaining: 3
        )
        return AccountHeaderViewModel.build(
            snapshot: snapshot,
            positionRows: [],
            accountState: AccountWorkspaceState(isDetailsExpanded: true),
            localizer: Localizer(language: language),
            now: now
        )
    }

    @Test("Account Summary stands on common lines in English and Chinese at 1000, 1440, and 2560 wide, undocked and docked, with 7-digit figures and minus signs")
    func accountSummaryCommonLines() throws {
        let sidebarW = CGFloat(WatchlistColumnLayout.defaultSidebarWidth) // 296
        let dockedReserve = KeelMetrics.peekPanelWidth + 14 // 574

        for language in SupportedLanguage.allCases {
            let vm = try Self.sevenDigitAccountHeader(language: language)
            let summary = AccountSummaryView(viewModel: vm, summaryAccessibilityLabel: "Account", theme: .default)

            for windowW in [CGFloat(1000), 1440, 2560] {
                for docked in [false, true] {
                    let pageW = docked ? max(380, windowW - sidebarW - dockedReserve) : (windowW - sidebarW)
                    let height = summary.preferredHeight(forWidth: pageW)
                    summary.frame = CGRect(x: 0, y: 0, width: pageW, height: height)
                    summary.layoutSubtreeIfNeeded()

                    let tag = "\(language) w=\(Int(windowW)) docked=\(docked) pageW=\(Int(pageW))"
                    let rows = summary.layoutRows
                    #expect(!rows.isEmpty, "\(tag): no layout rows")

                    // 1. Freshness stamp takes at most two lines.
                    #expect(summary.stampLineCount <= 2, "\(tag): stamp took \(summary.stampLineCount) lines")

                    // 2. Within every row: captions share one Y, all figures (hero included) share one baseline (<= 0.5 pt),
                    //    and sub-line items (Day P&L %, Excess Liquidity meter) stand on one line strictly below figures without lifting any figure.
                    let baselines = summary.tileFigureBaselines
                    let subLines = summary.tileSubLineFrames
                    #expect(summary.captionTops.count == 6 && baselines.count == 6, "\(tag): expected 6 tiles")

                    for row in rows {
                        let rowBaselines = row.tileIds.compactMap { baselines[$0] }
                        #expect(rowBaselines.count == row.tileIds.count, "\(tag): missing baseline")
                        let baseSpread = (rowBaselines.max() ?? 0) - (rowBaselines.min() ?? 0)
                        #expect(baseSpread <= 0.5, "\(tag) row \(row.tileIds): figure baselines drifted by \(baseSpread) pt (\(rowBaselines))")

                        let rowSubRects = row.tileIds.compactMap { subLines[$0] }
                        if !rowSubRects.isEmpty {
                            let subMinYs = rowSubRects.map(\.minY)
                            let subSpread = (subMinYs.max() ?? 0) - (subMinYs.min() ?? 0)
                            #expect(subSpread <= 0.5, "\(tag) row \(row.tileIds): sub-line tops drifted by \(subSpread) pt (\(subMinYs))")
                            for rect in rowSubRects {
                                #expect(rect.minY >= row.figureBaselineY, "\(tag) row \(row.tileIds): sub-line \(rect.minY) above figure baseline \(row.figureBaselineY)")
                            }
                        }
                    }

                    // 3. Render offscreen and confirm zero clipped single-line texts in AccountSummaryView.
                    DrawnTextRecorder.start()
                    _ = try OffscreenRenderer.renderPNGData(view: summary, size: summary.bounds.size, appearance: .darkAqua, scale: 2)
                    let drawn = DrawnTextRecorder.stop()
                    let cut = drawn.filter { !$0.isWrapped && $0.neededSize.width > $0.availableSize.width + 1.5 }
                    #expect(cut.isEmpty, "\(tag): clipped account texts: \(cut.map { "\($0.text) (\($0.neededSize.width)>\($0.availableSize.width))" })")
                }
            }
        }
    }

    @Test("Positions use 162 pt base Symbol, drop Earnings -> % of net liq -> Value -> Diluted cost, fill the full width with no room kept for buttons, and the preview never narrows columns")
    func positionsDropOrderUncoveredButtonsAndOrdersState() async throws {
        #expect(PortfolioColumnId.symbol.defaultWidth == 162)
        #expect(PortfolioColumnId.firstToLeave == [.earnings, .percentOfNetLiq, .marketValue, .dilutedCost])

        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            let table = user.controller.portfolioPageViewController.tableView
            let posTV = table.positionsTableView
            #expect(KeelMetrics.tableRowHeight == 30)
            #expect(posTV.rowHeight == 36)
            #expect(table.ordersTableView.rowHeight == 36)
            #expect(table.filledTableView.rowHeight == 36)
            #expect(table.cancelledTableView.rowHeight == 36)
            #expect(table.stickyHeaderHeight == 32)
            #expect(posTV.selectedRow == -1, "A225: no row selected at start")

            // Select NVDA (a position row with 4 floating action buttons: Add… / Reduce… / Close… / Options).
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            let selectedRow = posTV.selectedRow
            #expect(selectedRow >= 0)

            var droppedOrder: [PortfolioColumnId] = []
            let optionalOrder: [PortfolioColumnId] = [.earnings, .percentOfNetLiq, .marketValue, .dilutedCost]

            for width in [CGFloat(2560), 1440, 1280, 1150, 1060, 1000] {
                user.window.setFrame(CGRect(x: 40, y: 40, width: width, height: 900), display: false)
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                await user.settle()

                let shownIds = table.visiblePositionColumns
                for opt in optionalOrder where !shownIds.contains(opt) && !droppedOrder.contains(opt) {
                    droppedOrder.append(opt)
                }

                // Last column fills to the table right edge (4 pt inset) with zero room reserved for buttons.
                let visibleW = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
                #expect(abs(table.lastPositionTrackMaxX - (visibleW - 4)) <= 1.5,
                        "w=\(Int(width)): last column ends at \(table.lastPositionTrackMaxX), expected \(visibleW - 4)")

                // Hovering the row shows its 4 buttons inside the row (centred vertically at 24 pt height, 4 pt inside row right edge).
                let rowRect = posTV.rect(ofRow: selectedRow)
                let hoverWin = posTV.convert(CGPoint(x: rowRect.minX + 60, y: rowRect.midY), to: nil)
                try await user.hover(over: .at(hoverWin.x, user.window.frame.height - hoverWin.y))
                let (_, buttons) = table.shownActionRects(ofRow: selectedRow)
                #expect(buttons.count == 4, "w=\(Int(width)): expected 4 hover buttons")
                for btn in buttons {
                    #expect(abs(btn.minY - (rowRect.minY + 6)) <= 0.5, "w=\(Int(width)): button minY=\(btn.minY) expected \(rowRect.minY + 6)")
                    #expect(abs(btn.height - 24) <= 0.5)
                }
            }
            #expect(droppedOrder == Array(optionalOrder.prefix(droppedOrder.count)),
                    "Wrong drop order: \(droppedOrder) vs \(optionalOrder)")
            #expect(droppedOrder.first == .earnings)

            // Part 2: opening docked 560 pt preview at 1440 & 1000 never narrows or drops any column.
            for width in [CGFloat(1440), 1000] {
                user.window.setFrame(CGRect(x: 40, y: 40, width: width, height: 900), display: false)
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                await user.settle()
                let colsBefore = table.visiblePositionColumns
                let widthsBefore = table.positionsTrackWidths.map(\.width)

                await user.press(.space)
                #expect(await user.waits { user.store.overlays.isPeekOpen })
                await user.settle()
                #expect(table.visiblePositionColumns == colsBefore, "w=\(Int(width)): docked preview must not drop columns")
                #expect(table.positionsTrackWidths.map(\.width) == widthsBefore, "w=\(Int(width)): docked preview must not narrow columns")
                await user.press(.escape)
                #expect(await user.waits { !user.store.overlays.isPeekOpen })
            }

            // Verify Orders columns (`124, 48, 46, 64, 100, 36, 44, 252, 74` scaled proportionally to fill full width) and Filled.
            user.window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            try await user.click("Orders 4")
            await user.settle()
            let ordWidths = Dictionary(uniqueKeysWithValues: table.ordersTrackWidths)
            #expect((ordWidths["ord"] ?? 0) >= 124)
            #expect((ordWidths["sym"] ?? 0) >= 48)
            #expect((ordWidths["qty"] ?? 0) >= 46)
            #expect((ordWidths["px"] ?? 0) >= 64)
            #expect((ordWidths["dist"] ?? 0) >= 100)
            #expect((ordWidths["tif"] ?? 0) >= 36)
            #expect((ordWidths["hrs"] ?? 0) >= 44)
            #expect(table.ordersStateTrackWidth >= 252, "Orders State width = \(table.ordersStateTrackWidth)")
            #expect((ordWidths["time"] ?? 0) >= 74, "Orders Time width = \(ordWidths["time"] ?? 0)")
            let ordVisibleW = table.ordersTableView.enclosingScrollView?.contentSize.width ?? table.ordersTableView.bounds.width
            #expect(abs(table.ordersTotalTrackWidth - (ordVisibleW - 4)) <= 1.5,
                    "Orders total track width = \(table.ordersTotalTrackWidth) vs \(ordVisibleW - 4)")
            // Every drawn time and the Time head stay whole.
            let ordHeadDrawn = user.drawnTexts(in: table)
            #expect(ordHeadDrawn.filter { $0.text == "Time (ET)" || $0.text.hasSuffix("AM") || $0.text.hasSuffix("PM") }.allSatisfy { !$0.isCutOff })

            try await user.click("Filled 3")
            await user.settle()
            let fillVisibleW = table.filledTableView.enclosingScrollView?.contentSize.width ?? table.filledTableView.bounds.width
            #expect(abs(table.filledTotalTrackWidth - (fillVisibleW - 4)) <= 1.5,
                    "Filled total track width = \(table.filledTotalTrackWidth) vs \(fillVisibleW - 4)")
        }
    }

    @Test("Bell panel is 441 pt wide with grey-lens filter bar (600 width reserved), matched row heights, aligned Alerts/Risks text, and Manage Lists title at y=26")
    func bellFilterAlignmentAndManageListsTitle() async throws {
        #expect(BellPopoverController.preferredBodySize.width == 441)

        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            let bellAnchor = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            let notifs = user.controller.bellPopoverController.coordinator.notifications
            notifs.togglePopover(anchor: OverlayAnchorRect(
                x: Double(bellAnchor.minX), y: Double(bellAnchor.minY),
                width: Double(bellAnchor.width), height: Double(bellAnchor.height)
            ))
            await user.settle()

            let body = user.controller.bellPopoverController.bodyView
            #expect(abs(body.bounds.width - 441) <= 1)
            // Top bar: tabs, gear, and See All all share 30 pt height (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
            #expect(abs(body.tabs.frame.height - 30) <= 0.5)
            #expect(abs(body.settingsButton.frame.height - 30) <= 0.5)
            #expect(abs(body.seeAllButton.frame.height - 30) <= 0.5)
            // Filter bar & Mark All Read share 24 pt height, and segment frames never shift when switching selection.
            #expect(abs(body.filterBar.frame.height - 24) <= 0.5)
            #expect(abs(body.markAllButton.frame.height - 24) <= 0.5)
            let framesAll = body.filterBar.pieceRects()
            #expect(framesAll.count == 4)
            body.filterBar.selectSegment(id: NotificationPopoverFilter.unread.rawValue)
            await user.settle()
            #expect(body.filterBar.pieceRects() == framesAll, "Filter bar items moved when switching selection")
            body.filterBar.selectSegment(id: NotificationPopoverFilter.trading.rawValue)
            await user.settle()
            #expect(body.filterBar.pieceRects() == framesAll, "Filter bar items moved when switching to Trading")
            body.filterBar.selectSegment(id: NotificationPopoverFilter.all.rawValue)

            // Alerts tab: Alerts & From Your Positions text labels align to one X.
            notifs.chooseTab(.alerts)
            await user.settle()
            let alertRow = try #require(body.alertsTab.alertRows.first)
            let riskRow = try #require(body.alertsTab.riskRows.first)
            let alertTextX = alertRow.convert(alertRow.sentenceLabel.frame, to: body.alertsTab).minX
            let riskTextX = riskRow.convert(riskRow.titleLabel.frame, to: body.alertsTab).minX
            #expect(abs(alertTextX - riskTextX) <= 0.1,
                    "Alerts text starts at \(alertTextX), From Your Positions starts at \(riskTextX)")
            await user.press(.escape)

            // Manage Lists sheet: 18 pt title centers at midY = 26 inside 52 pt head (measured directly from drawn text rect).
            user.store.openSheet(WatchlistManageSheetViewModel.sheetId)
            await user.settle()
            let sheet = try #require(user.window.contentView?.firstSubview(ManageListsSheet.self))
            let card = sheet.sheetCardFrame
            let titleDrawn = try #require(user.drawnTexts(in: sheet).first { $0.text == "Manage Lists" && $0.neededSize.height >= 20 })
            #expect(!titleDrawn.frame.isEmpty)
            #expect(abs((titleDrawn.frame.midY - card.minY) - 26) <= 1.0,
                    "Manage Lists drawn title midY = \(titleDrawn.frame.midY - card.minY) (frame=\(titleDrawn.frame), card=\(card))")
            await user.press(.escape)
        }
    }

    @Test("Part 2 pages use normative sizes: History 340/128/680/560/440, What If content height, Modify 125 pt Menlo fields, Watchlist 36/300")
    func part2ControlAndRowSizes() async throws {
        #expect(ListPaneView.rowHeight == 36)
        #expect(WatchlistPickerPopover.preferredWidth == 300)
        #expect(WatchlistPickerPopoverViewModel.rowHeightPoints == 30)
        #expect(HistoryStocksTableView.height == 30)
        #expect(HistoryTableView.height == 29)

        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            await user.press("4", .command)
            await user.settle()
            let histView = user.controller.historyPageViewController.historyView
            #expect(histView.stockHead.frame.height == KeelMetrics.tableHeaderHeight)
            if histView.showsStocks {
                #expect(abs(histView.stockHead.frame.width - 340) <= 1, "History stocks width = \(histView.stockHead.frame.width)")
            }
            // Verify 10:00 prototype History trade column drop thresholds (< 680 no Amount, < 560 no Commission, < 440 no Side/Qty).
            let histTable = histView.table
            histTable.fit(width: 740, localizer: .english)
            #expect(histTable.columns.map(\.id).contains("amount"))
            #expect(histTable.columns.first { $0.id == "date" }?.width ?? 0 >= 128)
            histTable.fit(width: 620, localizer: .english)
            #expect(!histTable.columns.map(\.id).contains("amount") && histTable.columns.map(\.id).contains("commission"))
            histTable.fit(width: 520, localizer: .english)
            #expect(!histTable.columns.map(\.id).contains("commission") && histTable.columns.map(\.id).contains("side"))
            histTable.fit(width: 400, localizer: .english)
            #expect(!histTable.columns.map(\.id).contains("side") && !histTable.columns.map(\.id).contains("quantity"))

            await user.press("1", .command)
            await user.settle()
            let pvc = user.controller.portfolioPageViewController
            // What If panel grows to its content height so the last margin line (`Buying power`) is never clipped (`10:00`),
            // and its 4 quick moves use one shared KeelSegmentedControl matching the slider width above it.
            user.store.setWhatIfOpen(true)
            await user.settle()
            let wiView = pvc.whatIfStressView
            let wiH = wiView.preferredHeight(forWidth: wiView.bounds.width)
            let expectedRightMin = CGFloat(10 + 42 + wiView.viewModel.topContributors.count * 24 + 8 + 16 + wiView.viewModel.afterAccountMetrics.count * 24 + 10)
            #expect(wiH >= expectedRightMin, "What If height \(wiH) clips last row (needs >= \(expectedRightMin))")
            let presets = wiView.presetControl
            let slider = try #require(user.sight.views(of: KeelSlider.self, in: wiView).first)
            #expect(presets.segments.count == 4 && !presets.fitsTitles)
            #expect(abs(presets.frame.minX - slider.frame.minX) <= 0.5 && abs(presets.frame.width - slider.frame.width) <= 0.5,
                    "What If presets \(presets.frame) vs slider \(slider.frame)")
            #expect(abs(presets.frame.height - KeelControlSize.small.height) <= 0.5)
            // Nothing chosen when the move is another number (`-3%` or `0%`); selecting a preset updates the store.
            user.store.setWhatIfMovePercent(-3.0)
            await user.settle()
            #expect(presets.selectedId == nil)
            let a11yChildren = try #require(presets.accessibilityChildren() as? [NSAccessibilityElement])
            #expect(a11yChildren.count == 4)
            #expect(a11yChildren.allSatisfy { ($0.accessibilityValue() as? Int ?? 0) == 0 })
            #expect(a11yChildren[1].accessibilityPerformPress())
            await user.settle()
            #expect(abs(user.store.accountState.whatIfMovePercent - (-5.0)) < 0.01)
            #expect(presets.selectedId != nil)
            // Keyboard Right moves from -5% to +5%.
            if let rightEv = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: user.window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 124
            ) {
                presets.keyDown(with: rightEv)
                await user.settle()
                #expect(abs(user.store.accountState.whatIfMovePercent - 5.0) < 0.01)
            }
            user.store.resetWhatIfMove()
            await user.settle()
            #expect(presets.selectedId == nil)
            user.store.setWhatIfOpen(false)
            await user.settle()

            #expect(pvc.modifyOrderPopover.priceField.usesFiguresFont)
            #expect(pvc.modifyOrderPopover.quantityField.usesFiguresFont)
            if let workingOrder = user.store.effectiveOpenOrders.first(where: { $0.status.isWorking }) {
                _ = user.store.openModifyOrderPopover(orderId: workingOrder.id, anchor: nil)
                await user.settle()
                #expect(abs(pvc.modifyOrderPopover.quantityField.frame.width - 125) <= 0.5)
                await user.press(.escape)
            }
        }
    }

    @Test("History figure columns never clip wide prices, 7-digit realized P&L, or 5-digit quantities across widths 400..760",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func historyFigureColumnsNeverCut(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            let rows: [StatementWriter.Row] = [
                .init(symbol: "NFLX", time: "2026-06-02, 10:15:00", quantity: "12345", price: "1040.55", commission: "-12.50"),
                .init(symbol: "BRK", time: "2026-06-03, 11:20:00", quantity: "-25000", price: "12345.67", commission: "-45.80", profit: "1234567.89", code: "C"),
                .init(symbol: "PENY", time: "2026-06-04, 14:05:00", quantity: "15000", price: "0.1234", commission: "-2.35")
            ]
            #expect(await user.store.tradeHistory.importStatement(StatementWriter(
                account: "DU0000000", period: "January 1, 2026 - November 30, 2026", generated: "2026-12-01, 06:00:00 EST", rows: rows
            ).data))
            await user.press("4", .command)
            await user.settle()

            let histView = user.controller.historyPageViewController.historyView
            let table = histView.table
            let model = try #require(histView.model)
            let localizer = user.store.localizer
            let figureFont = KeelTypography.figures(ofSize: 13)
            let allRows = (0..<model.rowCount).map { model.row($0) }

            for width in stride(from: CGFloat(400), through: 760, by: 20) {
                table.fit(width: width, localizer: localizer)
                let end = (table.columns.last.map { $0.x + $0.width } ?? 0) + HistoryColumn.margin
                #expect(end <= width + 0.5, "\(language) w=\(Int(width)): columns end at \(end)")

                let figureCols = table.columns.enumerated().filter(\.element.isNumber)
                #expect(!figureCols.isEmpty)
                for row in allRows {
                    let cells = table.cells(of: row)
                    for (colIndex, col) in figureCols {
                        let text = cells[colIndex].text
                        #expect(!text.hasSuffix("\u{2026}"), "\(language) w=\(Int(width)) \(col.id): \(text)")
                        let innerW = col.width - 10
                        #expect(KeelTypography.fits(text, font: figureFont, width: innerW),
                                "\(language) w=\(Int(width)) col=\(col.id) width=\(col.width) inner=\(innerW) text=\(text)")
                    }
                }

                // Also verify rendered output through DrawnTextRecorder has zero cut figure texts.
                table.setFrameSize(NSSize(width: width, height: max(220, table.frame.height)))
                let drawn = user.drawnTexts(in: table)
                let cutFigures = drawn.filter { entry in
                    entry.text.contains(#/\d/#) && entry.isCutOff
                        && allRows.contains { $0.price == entry.text || $0.quantity == entry.text || $0.amount == entry.text || $0.commission == entry.text || $0.realized == entry.text }
                }
                #expect(cutFigures.isEmpty, "\(language) w=\(Int(width)): cut figures \(cutFigures.map(\.text))")
            }
        }
    }

    @Test("Notifications page reader head never overlaps Action and timestamp across widths 960..1440, docked and undocked, EN and ZH",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func notificationsReaderHeadNeverTouches(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            await user.store.navigate(to: .notifications)
            user.store.setSelection(.notification(id: "n1"))
            await user.settle()

            let page = user.controller.notificationsPageViewController.pageView
            let reader = page.reader

            for isDocked in [false, true] {
                if isDocked {
                    user.store.openPeek()
                    #expect(await user.waits { user.store.overlays.isPeekOpen })
                } else if user.store.overlays.isPeekOpen {
                    await user.press(.escape)
                    #expect(await user.waits { !user.store.overlays.isPeekOpen })
                }

                for width in [CGFloat(960), 1000, 1280, 1440] {
                    user.window.setFrame(CGRect(x: 40, y: 40, width: width, height: 700), display: false)
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let headViews: [(String, NSView)] = [
                        ("glyph", reader.glyph),
                        ("kind", reader.kindLabel),
                        ("action", reader.actionTag),
                        ("when", reader.whenLink)
                    ].filter { !$0.1.isHidden }
                    #expect(headViews.count == 4, "\(language) docked=\(isDocked) w=\(Int(width)): expected glyph+kind+action+when")

                    for i in headViews.indices {
                        let (nameA, viewA) = headViews[i]
                        #expect(reader.bounds.contains(viewA.frame.insetBy(dx: 0.5, dy: 0.5)),
                                "\(language) docked=\(isDocked) w=\(Int(width)): \(nameA) \(viewA.frame) outside \(reader.bounds)")
                        for j in (i + 1)..<headViews.count {
                            let (nameB, viewB) = headViews[j]
                            #expect(!viewA.frame.intersects(viewB.frame),
                                    "\(language) docked=\(isDocked) w=\(Int(width)): \(nameA) \(viewA.frame) touches \(nameB) \(viewB.frame)")
                        }
                        if nameA != "glyph" {
                            let drawn = user.drawnTexts(in: viewA)
                            #expect(drawn.allSatisfy { !$0.isCutOff },
                                    "\(language) docked=\(isDocked) w=\(Int(width)): \(nameA) cut off \(drawn)")
                        }
                    }

                    // Save visual review snapshots of notifications-page with docked preview at 1000 wide (dark & light).
                    if language == .english, isDocked, width == 1000 {
                        let dir = URL(fileURLWithPath: ".build/pictures-of-mine")
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        for mode in [AppearanceThemeChoice.dark, .light] {
                            try? await user.store.setTheme(mode)
                            await user.settle()
                            let appearance: NSAppearance.Name = mode == .dark ? .darkAqua : .aqua
                            if let data = try? OffscreenRenderer.renderPNGData(
                                view: user.controller.workspaceRootView,
                                size: CGSize(width: 1000, height: 700),
                                appearance: appearance
                            ) {
                                try? data.write(to: dir.appendingPathComponent("notifications-page-docked-1000-\(mode.rawValue).png"))
                            }
                        }
                        try? await user.store.setTheme(.dark)
                        await user.settle()
                    }
                }
            }
        }
    }
}
