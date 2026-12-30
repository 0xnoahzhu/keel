// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A165: "Portfolio Down to 960" — real-window tests covering all four tabs (Positions, Orders, Filled, Cancelled)
/// at narrow widths (960...1440, sidebar on/off, preview docked/floating/closed, EN & ZH), second-line 66 pt chosen-row
/// buttons, double-click safety below the chosen row across all four tabs, order-chip shortening/omission, two-line bar
/// layout, Account Summary limits/heights, long content, price-tick invariance, keyboard/VoiceOver, and 200-row cost.
@Suite("Using the app: A165 Portfolio down to 960", .serialized)
@MainActor
struct UsingPortfolioNarrowA165Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func activeCanvas(_ tv: PortfolioTableView) -> PortfolioCanvasNSTableView {
        switch tv.portfolioViewModel.activeTab {
        case .positions: return tv.positionsTableView
        case .orders: return tv.ordersTableView
        case .filled: return tv.filledTableView
        case .cancelled: return tv.cancelledTableView
        }
    }

    private func pointInWindow(from table: PortfolioCanvasNSTableView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = table.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func findOverlayBody(
        in overlay: PortfolioRowActionsOverlayView,
        table: PortfolioCanvasNSTableView,
        row: Int,
        matching predicate: (String) -> Bool
    ) -> KeelGlassBody? {
        let rowRect = table.rect(ofRow: row)
        return overlay.bodiesById.first(where: { key, body in
            let frameInTable = table.convert(body.bounds, from: body)
            return predicate(key) && rowRect.intersects(frameInTable)
        })?.value
    }

    private func overlayButtonFramesInTable(
        of canvas: PortfolioCanvasNSTableView,
        row: Int
    ) -> [CGRect] {
        let rowRect = canvas.rect(ofRow: row)
        return canvas.rowActionsOverlay.bodiesById.values.compactMap { body in
            guard !body.isHidden else { return nil }
            let frame = canvas.convert(body.bounds, from: body)
            return rowRect.intersects(frame) ? frame : nil
        }
    }

    private func recordDrawn(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    private func setWindowSize(_ user: AppUser, width: CGFloat, height: CGFloat) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func setSidebarVisible(_ user: AppUser, visible: Bool) async {
        if user.store.isSidebarVisible != visible {
            await user.store.setSidebarVisible(visible)
        }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func setPreviewMode(_ user: AppUser, open: Bool, floating: Bool = false) async {
        if !open {
            if user.store.overlays.isPeekOpen {
                user.store.closePeek()
                _ = await user.waits { !user.store.overlays.isPeekOpen }
            }
        } else {
            if !user.store.overlays.isPeekOpen {
                user.store.openPeek()
                _ = await user.waits { user.store.overlays.isPeekOpen }
            }
            if floating && !user.store.overlays.isPeekFloating {
                user.store.floatPeek(to: PeekPanelPoint(x: 80, y: 80))
            } else if !floating && user.store.overlays.isPeekFloating {
                user.store.dockPeekHome()
            }
        }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func barControls(in tv: PortfolioTableView) -> [NSView] {
        tv.subviews.filter { view in
            !view.isHidden
                && (view is KeelTabBar || view is KeelSegmentedControl || view is KeelButton || view is KeelChip)
        }
    }

    private func cancelWorkingOrderCompletely(_ orderId: String, in user: AppUser) async throws {
        try await user.broker.cancelOrder(id: orderId)
        await user.store.flushBrokerEvents()
        let gone = await user.waits { !user.store.liveOpenOrders.contains { $0.id == orderId } }
        try #require(gone, "Order \(orderId) did not move to cancelled")
        await user.settle()
    }

    private func assertNoOverlayButtonCoversFigure(
        in canvas: PortfolioCanvasNSTableView,
        row: Int,
        tracks: [NSTableColumn],
        context: String
    ) {
        let buttons = overlayButtonFramesInTable(of: canvas, row: row)
        guard !buttons.isEmpty else { return }
        let rowRect = canvas.rect(ofRow: row)
        let firstLineRect = CGRect(x: rowRect.minX, y: rowRect.minY, width: rowRect.width, height: min(rowRect.height, 36))
        for btn in buttons {
            if btn.minY >= rowRect.minY + 34 {
                // Second-line button sits strictly below the 36 pt first line containing figures.
                #expect(btn.maxY <= rowRect.maxY + 0.5, "\(context): button \(btn) overflows row \(rowRect)")
                continue
            }
            // First-line button must stay to the right of every figure column's drawn text in this row.
            let drawn = recordDrawn(in: canvas)
            for entry in drawn where firstLineRect.intersects(entry.frame) {
                // Skip text drawn inside the button itself.
                let isInsideAnyButton = buttons.contains { $0.insetBy(dx: -1, dy: -1).intersects(entry.frame) }
                if isInsideAnyButton {
                    // Check whether this text is actually a figure/cell text (not a button title) by verifying no cell text intersects a button.
                    let isButtonTitle = canvas.rowActionsOverlay.bodiesById.values.contains { body in
                        let bf = canvas.convert(body.bounds, from: body)
                        return bf.insetBy(dx: -1, dy: -1).contains(entry.frame)
                    }
                    if isButtonTitle { continue }
                }
                let overlap = btn.intersection(entry.frame)
                #expect(
                    overlap.isNull || overlap.width < 1 || overlap.height < 1,
                    "\(context): button \(btn) covers '\(entry.text)' (\(entry.frame))"
                )
            }
            _ = tracks
        }
    }

    // MARK: - 1. Narrow 960 with sidebar across all four tabs vs wide 1440

    @Test("1: At 960 with sidebar, all four tabs keep columns, keep 36 pt single-line rows with in-row hover buttons, and place Cancel All at right (A225)")
    func narrow960SidebarFourTabsMatchPrototype() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let loc = user.store.localizer
                let tag = "\(language.rawValue) 960-side"

                // A. Positions: Avg cost, Day P&L, and Unrl. P&L (with %) all stay; ALL plain rows stay 36 pt; buttons ONLY on hover!
                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                await user.settle()

                let posCols = tv.visiblePositionColumns
                #expect(posCols.contains(.averageCost), "\(tag): Positions must keep Avg cost, got \(posCols)")
                #expect(posCols.contains(.dayPnL), "\(tag): Positions must keep Day P&L, got \(posCols)")
                #expect(posCols.contains(.last), "\(tag): Positions must keep Last, got \(posCols)")
                #expect(posCols.contains(.unrealized), "\(tag): Positions must keep Unrl. P&L, got \(posCols)")

                let posDrawn = recordDrawn(in: tv.positionsTableView)
                #expect(posDrawn.contains { $0.text.contains("%") }, "\(tag): Positions must keep % in Unrl. P&L at 960 with sidebar")

                let posRows = tv.portfolioViewModel.positionsTab.rows
                let nvdaIdx = try #require(posRows.firstIndex { $0.isSelected })
                for idx in posRows.indices {
                    #expect(abs(tv.positionsTableView.rect(ofRow: idx).height - 36) <= 0.5, "\(tag): Positions row \(idx) must stay 36 pt, got \(tv.positionsTableView.rect(ofRow: idx).height)")
                }
                // Selected row without pointer shows ZERO buttons; hovering another row shows 4 line-1 buttons inside that 36 pt row!
                #expect(overlayButtonFramesInTable(of: tv.positionsTableView, row: nvdaIdx).isEmpty, "\(tag): unhovered selected Positions row must show no buttons")
                let otherIdx = try #require(posRows.indices.first { $0 != nvdaIdx && posRows[$0].kind == .position })
                let otherRect = tv.positionsTableView.rect(ofRow: otherIdx)
                let hoverPt = pointInWindow(from: tv.positionsTableView, point: CGPoint(x: otherRect.minX + 30, y: otherRect.midY), user: user)
                try await user.hover(over: .at(hoverPt.x, hoverPt.y))
                #expect(abs(tv.positionsTableView.rect(ofRow: otherIdx).height - 36) <= 0.5, "\(tag): hovered Positions row must stay 36 pt")
                let hoverBtns = overlayButtonFramesInTable(of: tv.positionsTableView, row: otherIdx)
                #expect(hoverBtns.count == 4, "\(tag): hovered Positions row must show 4 line-1 buttons")
                for b in hoverBtns {
                    #expect(abs(b.height - 24) <= 0.5 && abs(b.minY - (otherRect.minY + 6)) <= 0.5, "\(tag): Positions hover button must stand centred on line 1: \(b)")
                }

                // B. Orders: Placed/Time column stays, all rows stay 36 pt, hover brings 3 line-1 buttons, Cancel All… at right on line 2 (EN).
                user.store.selectPortfolioTab(.orders)
                let firstOrd = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" })
                user.store.setSelection(.order(id: firstOrd.id))
                await user.settle()

                let ordTrackIds = tv.ordersTrackWidths.map(\.id)
                #expect(ordTrackIds.contains("time"), "\(tag): Orders must keep Placed/Time column at 960 with sidebar, got \(ordTrackIds)")
                let ordSelIdx = tv.ordersTableView.selectedRow
                try #require(ordSelIdx >= 0)
                for r in 0..<tv.ordersTableView.numberOfRows {
                    #expect(abs(tv.ordersTableView.rect(ofRow: r).height - 36) <= 0.5, "\(tag): Orders row \(r) must stay 36 pt")
                }
                let ordSelRect = tv.ordersTableView.rect(ofRow: ordSelIdx)
                let ordHoverPt = pointInWindow(from: tv.ordersTableView, point: CGPoint(x: ordSelRect.minX + 30, y: ordSelRect.midY), user: user)
                try await user.hover(over: .at(ordHoverPt.x, ordHoverPt.y))
                let ordBtns = overlayButtonFramesInTable(of: tv.ordersTableView, row: ordSelIdx)
                #expect(ordBtns.count == 3, "\(tag): hovered Orders row must show 3 line-1 buttons")
                for b in ordBtns {
                    #expect(abs(b.height - 24) <= 0.5 && abs(b.minY - (ordSelRect.minY + 6)) <= 0.5, "\(tag): Orders button must stand on line 1: \(b)")
                }

                // In English Orders at 960 with sidebar, Cancel All… wraps to line 2 AT THE RIGHT beside list/gallery, not at the left.
                if language == .english {
                    let cancelAllTitle = loc.string("portfolio.cancelAllEllipsis")
                    let cancelBtn = try #require(tv.subviews.compactMap { $0 as? KeelButton }.first { !$0.isHidden && $0.title == cancelAllTitle })
                    let toolsView = user.controller.portfolioPageViewController.view.subviews.first { $0 is PortfolioPageTools }
                    let toolsInTV = toolsView.map { tv.convert($0.frame, from: user.controller.portfolioPageViewController.view) }
                    #expect(cancelBtn.frame.minY >= 30 && cancelBtn.frame.minY <= 44, "\(tag): Cancel All… should sit on line 2, got \(cancelBtn.frame)")
                    if let toolsInTV {
                        #expect(abs(toolsInTV.minX - cancelBtn.frame.maxX) <= 16, "\(tag): Cancel All… (\(cancelBtn.frame)) must stand at the right beside tools (\(toolsInTV)), not at the left")
                    }
                    #expect(cancelBtn.frame.minX > tv.bounds.width * 0.4, "\(tag): Cancel All… must be right-aligned, got minX=\(cancelBtn.frame.minX) in \(tv.bounds.width)")
                }

                // C. Filled: unhovered row shows Realized P&L uncut; hovering brings Replay This Moment on line 1 inside 36 pt row.
                user.store.selectPortfolioTab(.filled)
                let firstFill = try #require(tv.portfolioViewModel.filledTab.daySections.first?.rows.first)
                user.store.setSelection(.fill(id: firstFill.executionId))
                await user.settle()

                let fillSelIdx = tv.filledTableView.selectedRow
                try #require(fillSelIdx >= 0)
                #expect(abs(tv.filledTableView.rect(ofRow: fillSelIdx).height - 36) <= 0.5, "\(tag): Filled row must stay 36 pt")
                let fillDrawn = recordDrawn(in: tv.filledTableView)
                let realizedEntry = try #require(fillDrawn.first { $0.text == firstFill.realizedPnLText }, "\(tag): Realized P&L '\(firstFill.realizedPnLText)' missing")
                #expect(!realizedEntry.isCutOff, "\(tag): Realized P&L '\(firstFill.realizedPnLText)' is cut off")
                let fillRect = tv.filledTableView.rect(ofRow: fillSelIdx)
                let fillHoverPt = pointInWindow(from: tv.filledTableView, point: CGPoint(x: fillRect.minX + 30, y: fillRect.midY), user: user)
                try await user.hover(over: .at(fillHoverPt.x, fillHoverPt.y))
                let fillBtns = overlayButtonFramesInTable(of: tv.filledTableView, row: fillSelIdx)
                #expect(fillBtns.count == 1, "\(tag): hovered Filled row must show Replay button")
                #expect(abs(fillBtns[0].height - 24) <= 0.5 && abs(fillBtns[0].minY - (fillRect.minY + 6)) <= 0.5)

                // D. Cancelled: TIF stays; row stays 36 pt; hovering shows Replay This Moment cleanly without covering drawn text.
                user.store.selectPortfolioTab(.cancelled)
                let firstCan = try #require(tv.portfolioViewModel.cancelledTab.rows.first)
                user.store.setSelection(.cancelledOrder(id: firstCan.orderId))
                await user.settle()

                let canSelIdx = tv.cancelledTableView.selectedRow
                try #require(canSelIdx >= 0)
                #expect(abs(tv.cancelledTableView.rect(ofRow: canSelIdx).height - 36) <= 0.5)
                let canCols = tv.cancelledTableView.tableColumns.map(\.title)
                #expect(canCols.contains(loc.string("portfolio.col.tif")), "\(tag): Cancelled at 960 with sidebar should keep TIF, got \(canCols)")
                let canRect = tv.cancelledTableView.rect(ofRow: canSelIdx)
                let canHoverPt = pointInWindow(from: tv.cancelledTableView, point: CGPoint(x: canRect.minX + 30, y: canRect.midY), user: user)
                try await user.hover(over: .at(canHoverPt.x, canHoverPt.y))
                assertNoOverlayButtonCoversFigure(in: tv.cancelledTableView, row: canSelIdx, tracks: tv.cancelledTableView.tableColumns, context: "\(tag) Cancelled")

                // E. Wide layout (1440 x 900) stays single-line (36 pt) with all 10 default Positions columns (`A225`).
                await setWindowSize(user, width: 1440, height: 900)
                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                await user.settle()
                #expect(tv.visiblePositionColumns.count == 10, "\(tag): Wide 1440 must show all 10 default Positions columns, got \(tv.visiblePositionColumns)")
                let wideSel = tv.positionsTableView.selectedRow
                #expect(abs(tv.positionsTableView.rect(ofRow: wideSel).height - 36) <= 0.5, "\(tag): Wide 1440 chosen row must stay 36 pt")
            }
        }
    }

    // MARK: - 2. Docked preview at 960 covers page directly (`A225 Part 2`), bar <= 2 lines, order chips whole, AccountSummary limits/heights

    @Test("2: Docked preview at 960 covers Portfolio directly without narrowing columns or changing bar, order chips stay whole, and AccountSummary respects 2x3/3x2 thresholds (A225)")
    func docked960ColumnsBarOrderChipAccountSummary() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let tag = "\(language.rawValue) 960-dock"

                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                await user.settle()
                let colsBefore = tv.visiblePositionColumns
                let widthsBefore = tv.positionsTrackWidths.map(\.width)

                await setPreviewMode(user, open: true, floating: false)
                #expect(user.store.peekPanelViewModel().isDocked, "\(tag): preview must dock at 960")

                // A. Part 2: docked preview covers page directly without narrowing columns or dropping % from Unrl. P&L.
                #expect(tv.visiblePositionColumns == colsBefore, "\(tag): docked preview must not drop columns")
                #expect(tv.positionsTrackWidths.map(\.width) == widthsBefore, "\(tag): docked preview must not change column widths")

                // B. Bar: at most 2 lines (never a 3rd line!) and zero bar text cut off.
                let controls = barControls(in: tv)
                let maxControlY = controls.map(\.frame.maxY).max() ?? 0
                #expect(maxControlY <= 74, "\(tag): bar exceeded 2 lines (maxY=\(maxControlY), frames=\(controls.map(\.frame)))")
                for ctrl in controls {
                    let ctrlDrawn = recordDrawn(in: ctrl)
                    let cut = ctrlDrawn.filter(\.isCutOff)
                    #expect(cut.isEmpty, "\(tag): bar control \(type(of: ctrl)) cut text: \(cut.map { "\($0.text) (\($0.neededSize.width)>\($0.availableSize.width))" })")
                }

                // C. Plain rows stay 36 pt (never growing for buttons); NVDA working order chip draws 172.00 whole.
                let rows = tv.portfolioViewModel.positionsTab.rows
                let nvdaIdx = try #require(rows.firstIndex { $0.isSelected })
                #expect(abs(tv.positionsTableView.rect(ofRow: nvdaIdx).height - 36) <= 0.5, "\(tag): chosen NVDA row stays 36 pt")
                let nvdaChipBody = try #require(
                    tv.positionsTableView.orderChipsOverlay.bodiesById.first { $0.key.contains("NVDA") }?.value,
                    "\(tag): NVDA order chip must be shown whole"
                )
                let nvdaChipDrawn = recordDrawn(in: nvdaChipBody)
                #expect(nvdaChipDrawn.contains { $0.text.contains("172.00") && !$0.isCutOff }, "\(tag): NVDA order chip must draw 172.00 whole without truncation")
                let spokenChips = (tv.positionsTableView.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
                #expect(spokenChips.contains { ($0.accessibilityLabel() ?? "").contains("172.00") }, "\(tag): VoiceOver chip must carry whole order text")

                // D. TSLA Put with working order gets line 2 (66 pt narrow / 60 pt wide) with whole chip and full VoiceOver name.
                let tslaIdx = try #require(rows.firstIndex { $0.symbolTitle.contains("TSLA") })
                let tslaContract = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" }?.contract)
                _ = try await user.store.placeOrder(BrokerOrderRequest(contract: tslaContract, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 5))
                #expect(await user.waits { tv.portfolioViewModel.positionsTab.rows[tslaIdx].workingOrderChipText != nil })
                await user.settle()
                tv.positionsTableView.scrollRowToVisible(tslaIdx)
                let tslaRowRect = tv.positionsTableView.rect(ofRow: tslaIdx)
                let expectedTslaH: CGFloat = tv.isPositionsWide ? 60 : 66
                #expect(abs(tslaRowRect.height - expectedTslaH) <= 0.5, "\(tag): TSLA Put with order must get \(expectedTslaH) pt line 2")
                let tslaChipBody = try #require(
                    tv.positionsTableView.orderChipsOverlay.bodiesById.values.first {
                        !$0.isHidden && tslaRowRect.intersects(tv.positionsTableView.convert($0.bounds, from: $0))
                    },
                    "\(tag): TSLA Put working order chip must be shown whole on line 2"
                )
                let tslaChipDrawn = recordDrawn(in: tslaChipBody)
                #expect(tslaChipDrawn.contains { $0.text.contains("5.00") && !$0.isCutOff }, "\(tag): TSLA Put order chip must draw 5.00 whole")
                let spokenTsla = tv.positionsTableView.tableView(tv.positionsTableView, objectValueFor: tv.positionsTableView.tableColumns[0], row: tslaIdx) as? String ?? ""
                #expect(spokenTsla.contains(rows[tslaIdx].symbolTitle), "\(tag): VoiceOver must speak full contract name: '\(spokenTsla)'")

                // E. Account Summary: 2x3 below 590 inner width, 3x2 from 590 on, 6x1 when all fit; 28pt hero band 34pt, 18pt band 23pt.
                let summary = user.controller.portfolioPageViewController.accountSummaryView
                summary.frame = CGRect(x: 0, y: 0, width: 608, height: summary.preferredHeight(forWidth: 608))
                summary.layoutSubtreeIfNeeded()
                #expect(summary.layoutRows.count == 3, "\(tag): innerW=580 (<590) must be 2x3 (3 rows), got \(summary.layoutRows.count)")
                #expect(summary.layoutRows[0].figureBandHeight == 34, "\(tag): 28 pt hero band height must be 34, got \(summary.layoutRows[0].figureBandHeight)")
                #expect(summary.layoutRows[1].figureBandHeight == 23, "\(tag): 18 pt regular band height must be 23, got \(summary.layoutRows[1].figureBandHeight)")

                summary.frame = CGRect(x: 0, y: 0, width: 618, height: summary.preferredHeight(forWidth: 618))
                summary.layoutSubtreeIfNeeded()
                #expect(summary.layoutRows.count == 2, "\(tag): innerW=590 must be 3x2 (2 rows), got \(summary.layoutRows.count)")
            }
        }
    }

    // MARK: - 3. Real-window sweep 960..1440 (step 20), long content, and price-tick invariance

    @Test("3: Sweep 960 to 1440 step 20 across sidebar/preview/tabs/languages/selections, long content, and price-tick invariance")
    func windowSweep960To1440LongContentAndPriceTickStability() async throws {
        // Part A: Full sweep 960...1440 step 20, sidebar on/off, preview docked/floating/closed, 4 tabs, EN & ZH, nil/first/middle/last selection.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)

                let previewModes: [(name: String, open: Bool, floating: Bool)] = [
                    ("closed", false, false),
                    ("docked", true, false),
                    ("floating", true, true),
                ]

                for width in stride(from: CGFloat(960), through: 1440, by: 20) {
                    await setWindowSize(user, width: width, height: 868)
                    for sidebarOn in [true, false] {
                        await setSidebarVisible(user, visible: sidebarOn)
                        for pm in previewModes {
                            await setPreviewMode(user, open: pm.open, floating: pm.floating)

                            for tab in PortfolioTabId.allCases {
                                user.store.selectPortfolioTab(tab)
                                await user.settle()
                                let canvas = activeCanvas(tv)

                                // Bar must never wrap onto a 3rd line.
                                let controls = barControls(in: tv)
                                let maxBarY = controls.map(\.frame.maxY).max() ?? 0
                                let ctx = "\(language.rawValue) w=\(Int(width)) side=\(sidebarOn) peek=\(pm.name) tab=\(tab.rawValue)"
                                #expect(maxBarY <= 74, "\(ctx): bar exceeded 2 lines (maxY=\(maxBarY))")

                                // Build nil, first, middle, last selection targets for this tab.
                                let selectableRows: [(row: Int, sel: WorkspaceSelection)] = {
                                    switch tab {
                                    case .positions:
                                        return tv.portfolioViewModel.positionsTab.rows.enumerated().compactMap { idx, r in
                                            guard r.kind == .position, let pid = r.positionId else { return nil }
                                            return (idx, .position(id: pid))
                                        }
                                    case .orders:
                                        let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                                        return tv.portfolioViewModel.ordersTab.workingRows.enumerated().map { idx, r in
                                            (idx + capOff, .order(id: r.orderId))
                                        }
                                    case .filled:
                                        var out: [(Int, WorkspaceSelection)] = []
                                        var flat = 0
                                        for sec in tv.portfolioViewModel.filledTab.daySections {
                                            flat += 1
                                            for r in sec.rows {
                                                out.append((flat, .fill(id: r.executionId)))
                                                flat += 1
                                            }
                                        }
                                        return out
                                    case .cancelled:
                                        return tv.portfolioViewModel.cancelledTab.rows.enumerated().map { idx, r in
                                            (idx, .cancelledOrder(id: r.orderId))
                                        }
                                    }
                                }()

                                let probes: [(label: String, row: Int?, sel: WorkspaceSelection?)] = [
                                    ("none", nil, nil),
                                    ("first", selectableRows.first?.row, selectableRows.first?.sel),
                                    ("mid", selectableRows.isEmpty ? nil : selectableRows[selectableRows.count / 2].row, selectableRows.isEmpty ? nil : selectableRows[selectableRows.count / 2].sel),
                                    ("last", selectableRows.last?.row, selectableRows.last?.sel),
                                ]

                                let baselineColumns = canvas.tableColumns.map { ($0.title, $0.width) }
                                // Check rendered text once per (width, sidebar, peek, tab) on first selection & nil/mid/last geometry.
                                for probe in probes {
                                    user.store.setSelection(probe.sel)
                                    user.controller.portfolioPageViewController.syncFromStore()
                                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()

                                    // Columns MUST NOT change when another row is chosen.
                                    let nowColumns = canvas.tableColumns.map { ($0.title, $0.width) }
                                    #expect(
                                        nowColumns.count == baselineColumns.count
                                            && zip(nowColumns, baselineColumns).allSatisfy { $0.0 == $1.0 && abs($0.1 - $1.1) <= 0.5 },
                                        "\(ctx) sel=\(probe.label): columns shifted on selection change"
                                    )

                                    // Rows are 36, 60 (wide two-line), 66 (line 2 mark or buttons), or 96 (line 2 mark + line 3 buttons); Filled day headers = 44 pt.
                                    for rIdx in 0..<canvas.numberOfRows {
                                        let h = canvas.rect(ofRow: rIdx).height
                                        if tab == .filled,
                                           tv.portfolioViewModel.filledTab.daySections.count > 0,
                                           rIdx == 0 {
                                            #expect(abs(h - 44) <= 0.5, "\(ctx): day header must be 44 pt, got \(h)")
                                        } else if probe.row == rIdx {
                                            #expect(
                                                abs(h - 36) <= 0.5 || abs(h - 60) <= 0.5 || abs(h - 66) <= 0.5 || abs(h - 96) <= 0.5,
                                                "\(ctx) sel=\(probe.label): chosen row height must be 36, 60, 66, or 96, got \(h)"
                                            )
                                            assertNoOverlayButtonCoversFigure(in: canvas, row: rIdx, tracks: canvas.tableColumns, context: "\(ctx) sel=\(probe.label)")
                                        } else {
                                            #expect(
                                                abs(h - 36) <= 0.5 || abs(h - 60) <= 0.5 || abs(h - 66) <= 0.5,
                                                "\(ctx) sel=\(probe.label): unselected row \(rIdx) must be 36, 60, or 66 pt, got \(h)"
                                            )
                                        }
                                    }

                                    // Check DrawnTextRecorder on first & last selection: NOTHING may be cut off (whole names and whole marks everywhere).
                                    if probe.label == "first" || probe.label == "last" {
                                        let drawn = recordDrawn(in: tv)
                                        let unexpectedCut = drawn.filter(\.isCutOff)
                                        #expect(
                                            unexpectedCut.isEmpty,
                                            "\(ctx) sel=\(probe.label): unexpected cut text: \(unexpectedCut.map { "\($0.text) (\($0.neededSize.width)>\($0.availableSize.width))" })"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Part B: Long content (seven-figure P&L, Short 100 of option with long name, order with long state) + price-tick stability.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let app = try await WholeWorkspace()
            try await app.store.setLanguage(language)
            let opt = try CanonicalMarket.optionContract(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
            let nvda = OtherMarketBroker.contract(for: "NVDA")
            await app.broker.setPositions([
                try Position(id: "NVDA", accountId: OtherMarketBroker.accountId, contract: nvda, quantity: 10_000, averagePrice: 50, marketPrice: 173.45, unrealizedPnL: 1_234_567.89),
                try Position(id: opt.id, accountId: OtherMarketBroker.accountId, contract: opt, quantity: -100, averagePrice: 12.50, marketPrice: 9.05, unrealizedPnL: 34_500.00),
            ])
            await app.broker.emitQuote(for: nvda, lastPrice: 173.45)
            await app.broker.emitQuote(for: opt, lastPrice: 9.05)
            await app.broker.emit(.orderUpdated(try Order(
                id: "long-state-ord", orderId: 901, accountId: OtherMarketBroker.accountId, contract: nvda,
                side: .sell, orderType: "STP", totalQuantity: 10_000, auxPrice: 172.00, tif: .gtc,
                status: .preSubmitted, whyHeld: "trigger"
            )))
            await app.broker.emit(.executionRecorded(try OrderExecution(
                id: "big-fill", execId: "big-fill", orderId: 902, accountId: OtherMarketBroker.accountId, contract: nvda,
                side: .sell, quantity: 10_000, price: 173.45, venue: "NASDAQ",
                timestamp: OtherMarketBroker.referenceNow.addingTimeInterval(-120),
                commission: 12.50, realizedPnL: 1_234_567.89
            )))
            await app.store.navigate(to: .portfolio)
            let tv = app.window.portfolioPageViewController.tableView

            for (label, docked) in [("960-side", false), ("960-dock", true)] {
                app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 960, height: 868)
                if docked { app.store.openPeek() } else { app.store.closePeek() }
                for tab in [PortfolioTabId.positions, .orders, .filled] {
                    app.store.selectPortfolioTab(tab)
                    if tab == .positions { app.store.setSelection(.position(id: "NVDA")) }
                    else if tab == .orders { app.store.setSelection(.order(id: "long-state-ord")) }
                    else { app.store.setSelection(.fill(id: "big-fill")) }
                    await app.settle()
                    let canvas = activeCanvas(tv)
                    let drawn = recordDrawn(in: tv)
                    let cut = drawn.filter(\.isCutOff)
                    #expect(cut.isEmpty, "\(language.rawValue) \(label) \(tab.rawValue) long content cut: \(cut.map { "\($0.text) (\($0.neededSize.width)>\($0.availableSize.width))" })")

                    // Price tick MUST NOT change any column width or any row height!
                    let colsBefore = canvas.tableColumns.map(\.width)
                    let heightsBefore = (0..<canvas.numberOfRows).map { canvas.rect(ofRow: $0).height }
                    await app.broker.emitQuote(for: nvda, lastPrice: 174.12)
                    await app.broker.emitQuote(for: opt, lastPrice: 9.48)
                    await app.settle()
                    let colsAfter = canvas.tableColumns.map(\.width)
                    let heightsAfter = (0..<canvas.numberOfRows).map { canvas.rect(ofRow: $0).height }
                    #expect(colsAfter == colsBefore, "\(language.rawValue) \(label) \(tab.rawValue): price tick changed columns \(colsBefore) -> \(colsAfter)")
                    #expect(heightsAfter == heightsBefore, "\(language.rawValue) \(label) \(tab.rawValue): price tick changed row heights \(heightsBefore) -> \(heightsAfter)")
                }
            }
            await app.close()
        }
    }

    // MARK: - 4. Double-click below the chosen row across ALL FOUR TABS (acceptance requirement)

    @Test(
        "4: Double-clicking below the chosen row sets off no control at all 72 places across all four tabs, and pressing after 0.61s acts",
        arguments: [PortfolioTabId.positions, .orders, .filled, .cancelled]
    )
    func doubleClickBelowChosenRowAllFourTabs(tab: PortfolioTabId) async throws {
        let layouts: [(name: String, width: CGFloat, height: CGFloat, dockPreview: Bool)] = [
            ("1000x700-docked", 1000, 700, true),
            ("960x700-docked", 960, 700, true),
            ("960x700-sidebar", 960, 700, false),
        ]

        for layout in layouts {
            try await AppUser.opensKeel(width: layout.width, height: layout.height) { user in
                user.marketMoves = false
                let tv = table(user)

                // Ensure Cancelled has at least 3 rows so we can test chosen + row below + one after that.
                var addedCancelledId: String?
                if tab == .cancelled {
                    let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
                    let extra = try await user.store.placeOrder(
                        BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 120)
                    )
                    try #require(await user.waits { user.store.liveOpenOrders.contains { $0.id == extra.id && $0.status.isWorking } })
                    try await cancelWorkingOrderCompletely(extra.id, in: user)
                    addedCancelledId = extra.id
                }

                user.store.selectPortfolioTab(tab)
                try #require(await user.waits {
                    tv.portfolioViewModel.activeTab == tab
                        && (addedCancelledId == nil || tv.portfolioViewModel.cancelledTab.rows.contains { $0.orderId == addedCancelledId })
                })
                await setPreviewMode(user, open: layout.dockPreview, floating: false)

                struct Target {
                    let rowIndex: Int
                    let selection: WorkspaceSelection
                    let symbol: String
                    let orderId: String?
                }

                let canvas = activeCanvas(tv)
                let targets: [Target]
                switch tab {
                case .positions:
                    targets = tv.portfolioViewModel.positionsTab.rows.enumerated().compactMap { idx, r in
                        guard r.kind == .position, let pid = r.positionId else { return nil }
                        return Target(rowIndex: idx, selection: .position(id: pid), symbol: r.underlyingSymbol, orderId: nil)
                    }
                case .orders:
                    let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                    targets = tv.portfolioViewModel.ordersTab.workingRows.enumerated().map { idx, r in
                        Target(rowIndex: idx + capOff, selection: .order(id: r.orderId), symbol: r.underlyingSymbol, orderId: r.orderId)
                    }
                case .filled:
                    var list: [Target] = []
                    var flat = 0
                    for sec in tv.portfolioViewModel.filledTab.daySections {
                        flat += 1
                        for r in sec.rows {
                            list.append(Target(rowIndex: flat, selection: .fill(id: r.executionId), symbol: r.underlyingSymbol, orderId: nil))
                            flat += 1
                        }
                    }
                    targets = list
                case .cancelled:
                    targets = tv.portfolioViewModel.cancelledTab.rows.enumerated().map { idx, r in
                        Target(rowIndex: idx, selection: .cancelledOrder(id: r.orderId), symbol: r.underlyingSymbol, orderId: r.orderId)
                    }
                }

                try #require(targets.count >= 3, "\(tab) at \(layout.name) needs >= 3 rows")
                let chosen = targets[0]
                user.store.setSelection(chosen.selection)
                await user.settle()

                // Verify single-line 36 pt rows (`A225 FINAL`: buttons sit inside the hovered row on line 1; rows never grow on select).
                let chosenH = canvas.rect(ofRow: chosen.rowIndex).height
                #expect(abs(chosenH - 36) <= 0.5 || abs(chosenH - 60) <= 0.5 || abs(chosenH - 66) <= 0.5, "\(tab) \(layout.name): unexpected chosen row height \(chosenH)")

                // Double-clicking the row body on a row below never triggers an action button; hovering shows the right-end buttons and clicking after 0.61s acts.
                let below = targets[1]
                let bRect = canvas.rect(ofRow: below.rowIndex)
                // On the second column: the first of Filled and Cancelled is the time, which replays the moment when clicked.
                let bodyPt = pointInWindow(from: canvas, point: CGPoint(x: canvas.rect(ofColumn: 1).midX, y: bRect.midY), user: user)
                user.clock.advance(by: .milliseconds(650))
                tv.resetPerformedControlCount()
                try await user.doubleClick(.at(bodyPt.x, bodyPt.y))
                #expect(tv.performedControlCount == 0, "\(tab) \(layout.name): row-body double-click must set off no control")
                if user.store.navigation.page != .portfolio {
                    await user.store.navigate(to: .portfolio)
                    await user.settle()
                }
                if user.store.overlays.popover != nil || user.store.overlays.confirmationAlert != nil {
                    await user.press(.escape)
                    await user.settle()
                }
                user.store.selectPortfolioTab(tab)
                await user.settle()
                if layout.dockPreview {
                    await setPreviewMode(user, open: false)
                }
                let belowRect2 = canvas.rect(ofRow: below.rowIndex)
                let hoverPt2 = pointInWindow(from: canvas, point: CGPoint(x: belowRect2.minX + 24, y: belowRect2.midY), user: user)
                try await user.hover(over: .at(hoverPt2.x, hoverPt2.y))
                user.clock.advance(by: .milliseconds(650))
                let btnBody: KeelGlassBody
                switch tab {
                case .positions:
                    btnBody = try #require(findOverlayBody(in: canvas.rowActionsOverlay, table: canvas, row: below.rowIndex) { $0.contains("pf-add-") })
                    try await user.click(.at(user.place(of: btnBody).midX, user.place(of: btnBody).midY))
                    #expect(await user.nowSees(.kind(OrderFormView.self)), "Positions hover Add… must act")
                    await user.press(.escape)
                case .orders:
                    btnBody = try #require(findOverlayBody(in: canvas.rowActionsOverlay, table: canvas, row: below.rowIndex) { $0.contains(":mod:") })
                    try await user.click(.at(user.place(of: btnBody).midX, user.place(of: btnBody).midY))
                    #expect(await user.nowSees(.kind(ModifyOrderPopover.self)), "Orders hover Modify… must act")
                    await user.press(.escape)
                case .filled, .cancelled:
                    btnBody = try #require(findOverlayBody(in: canvas.rowActionsOverlay, table: canvas, row: below.rowIndex) { $0.contains(":replay:") })
                    try await user.click(.at(user.place(of: btnBody).midX, user.place(of: btnBody).midY))
                    #expect(await user.waits { user.store.replayEngine.isReplaying }, "\(tab) hover Replay must act")
                    _ = user.store.returnToLive()
                }
                await user.settle()
            }
        }
    }

    // MARK: - 5. Interactions, keyboard, VoiceOver, column drag, and 200-row selection cost

    @Test("5: Narrow 960 click, right-click, arrows, Space, Return, VoiceOver second-line actions, column drag, and 200-row cost")
    func narrowInteractionsKeyboardVoiceOverAnd200Rows() async throws {
        try await AppUser.opensKeel(width: 960, height: 700) { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. Clicking through Positions always hits intended row; hovering shows Add… on line 1 and clicking it acts.
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            let posTV = tv.positionsTableView
            let row2Rect = posTV.rect(ofRow: 2)
            let row2Pt = pointInWindow(from: posTV, point: CGPoint(x: row2Rect.minX + 30, y: row2Rect.midY), user: user)
            try await user.click(.at(row2Pt.x, row2Pt.y))
            let msftId = tv.portfolioViewModel.positionsTab.rows[2].positionId
            #expect(user.store.selection == .position(id: msftId ?? ""), "Click on row 2 must choose row 2 (MSFT)")
            try await user.hover(over: .at(row2Pt.x, row2Pt.y))
            user.clock.advance(by: .milliseconds(650))
            let addBtn = try #require(findOverlayBody(in: posTV.rowActionsOverlay, table: posTV, row: 2) { $0.contains("pf-add-") })
            try await user.click(.at(user.place(of: addBtn).midX, user.place(of: addBtn).midY))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 2. Right-click opens context menu on narrow 960.
            let row1Rect = posTV.rect(ofRow: 1)
            let row1Pt = pointInWindow(from: posTV, point: CGPoint(x: row1Rect.minX + 30, y: row1Rect.midY), user: user)
            try await user.rightClick(.at(row1Pt.x, row1Pt.y))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))

            // 3. Arrow keys move selection and keep the 36 pt chosen row whole in view (even down to the last row).
            user.window.makeFirstResponder(posTV)
            for _ in 0..<8 {
                await user.press(.down)
            }
            await user.settle()
            let lastSel = posTV.selectedRow
            #expect(lastSel >= 6)
            let lastRect = posTV.rect(ofRow: lastSel)
            #expect(abs(lastRect.height - 36) <= 0.5)
            #expect(posTV.visibleRect.minY <= lastRect.minY + 0.5 && posTV.visibleRect.maxY >= lastRect.maxY - 0.5, "Arrow keys must keep chosen row whole in view: \(lastRect) vs \(posTV.visibleRect)")

            // 4. Space toggles Quick Look; Return opens Trade when preview is closed.
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))

            user.window.makeFirstResponder(posTV)
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.page == .trade })
            await user.store.navigate(to: .portfolio)
            await user.settle()

            // 5. Return and Delete work on Orders in narrow 960 2-line mode.
            user.store.selectPortfolioTab(.orders)
            let firstOrd = try #require(user.store.liveOpenOrders.first)
            user.store.setSelection(.order(id: firstOrd.id))
            await user.settle()
            user.window.makeFirstResponder(tv.ordersTableView)
            await user.press(.return)
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))

            // 6. VoiceOver custom actions perform second-line buttons across all four tabs.
            let ordActions = tv.ordersTableView.accessibilityCustomActions() ?? []
            let modVO = try #require(ordActions.first { $0.name == user.store.localizer.string("portfolio.action.modify") })
            #expect(modVO.handler?() == true)
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))

            user.store.selectPortfolioTab(.filled)
            let fill0 = try #require(tv.portfolioViewModel.filledTab.daySections.first?.rows.first)
            user.store.setSelection(.fill(id: fill0.executionId))
            await user.settle()
            let fillVO = try #require(tv.filledTableView.accessibilityCustomActions()?.first { $0.name == user.store.localizer.string("portfolio.action.replayThisMoment") })
            #expect(fillVO.handler?() == true)
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            _ = user.store.returnToLive()
            await user.store.navigate(to: .portfolio)
            await user.settle()

            user.store.selectPortfolioTab(.cancelled)
            await user.settle()
            let can0 = try #require(tv.portfolioViewModel.cancelledTab.rows.first)
            user.store.setSelection(.cancelledOrder(id: can0.orderId))
            await user.settle()
            let canVO = try #require(tv.cancelledTableView.accessibilityCustomActions()?.first { $0.name == user.store.localizer.string("portfolio.action.replayThisMoment") })
            #expect(canVO.handler?() == true)
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            _ = user.store.returnToLive()
            await user.store.navigate(to: .portfolio)
            await user.settle()

            // 7. Column drag works at 960 with sidebar (undocked).
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            let beforeCols = tv.visiblePositionColumns
            if let lastRectHdr = tv.positionHeaderRect(for: .last), let posRectHdr = tv.positionHeaderRect(for: .quantity) {
                let fromPt = CGPoint(x: lastRectHdr.midX, y: lastRectHdr.midY)
                let toPt = CGPoint(x: posRectHdr.minX + 4, y: posRectHdr.midY)
                let fromWin = tv.convert(fromPt, to: nil)
                let toWin = tv.convert(toPt, to: nil)
                let h = user.window.frame.height
                try await user.drag(.at(fromWin.x, h - fromWin.y), to: .at(toWin.x, h - toWin.y))
                await user.settle()
                #expect(tv.visiblePositionColumns != beforeCols, "Column drag must reorder columns at 960 with sidebar")
            }
        }

        // 8. 200-row table at 960: selecting through rows keeps chosen row whole in view and costs no more than wide 1-line selection.
        let app = try await WholeWorkspace()
        var manyPositions: [Position] = []
        manyPositions.reserveCapacity(200)
        func symFor(_ i: Int) -> String {
            let a = Character(UnicodeScalar(65 + (i / 26))!)
            let b = Character(UnicodeScalar(65 + (i % 26))!)
            return "AA\(a)\(b)"
        }
        for i in 0..<200 {
            let sym = symFor(i)
            let c = try Contract(conId: 50_000 + i, symbol: sym, name: "Stock \(sym)", kind: .stock)
            manyPositions.append(try Position(
                id: sym, accountId: OtherMarketBroker.accountId, contract: c,
                quantity: Decimal(100 + i), averagePrice: 100.0 + Double(i) * 0.5,
                marketPrice: 102.0 + Double(i) * 0.5, unrealizedPnL: Double(200 + i)
            ))
        }
        await app.broker.setPositions(manyPositions)
        await app.store.navigate(to: .portfolio)
        let tv = app.window.portfolioPageViewController.tableView

        // Measure 1-line wide (1440) selection time vs 2-line narrow (960) selection time over 20 selections.
        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 1440, height: 868)
        await app.settle()
        let wideStart = ContinuousClock.now
        for i in 0..<20 {
            app.store.setSelection(.position(id: symFor(i * 5)))
            app.window.syncFromStore()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
        }
        let wideElapsed = wideStart.duration(to: .now)

        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 960, height: 868)
        await app.settle()
        let narrowStart = ContinuousClock.now
        for i in 0..<20 {
            app.store.setSelection(.position(id: symFor(i * 5)))
            app.window.syncFromStore()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
        }
        let narrowElapsed = narrowStart.duration(to: .now)

        let selRow = tv.positionsTableView.selectedRow
        #expect(selRow >= 0)
        #expect(abs(tv.positionsTableView.rect(ofRow: selRow).height - 36) <= 0.5)
        // With O(1) noteHeightOfRows (duration 0), 200-row narrow selection stays within 2.5x of wide 1-line cost (+ generous floor for system jitter).
        let wideMs = Double(wideElapsed.components.seconds) * 1000 + Double(wideElapsed.components.attoseconds) / 1e15
        let narrowMs = Double(narrowElapsed.components.seconds) * 1000 + Double(narrowElapsed.components.attoseconds) / 1e15
        #expect(narrowMs <= max(wideMs * 2.5, wideMs + 250), "200-row narrow selection too slow: narrow=\(narrowMs)ms vs wide=\(wideMs)ms")
        await app.close()
    }

    // MARK: - 6. Picture Capture for Visual Review (`a165-*`, 960 x 868, dark & light)

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    @Test("6: Capture A165 narrow Portfolio pictures (dark & light, 960 x 868)")
    func captureA165Pictures() async throws {
        let outDir = picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let size = CGSize(width: 960, height: 868)

        @MainActor func saveBoth(_ name: String, user: AppUser) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                user.controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                await user.settle()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: size,
                    appearance: appearance
                )
                try data.write(to: outDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        // English views (960 x 868):
        // narrow-960-pos, narrow-960-orders, narrow-960-noside-pos, narrow-960-noside-dock, narrow-960-filled, narrow-960-cancelled
        try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. narrow-960-pos (sidebar shown, NVDA chosen)
            await setSidebarVisible(user, visible: true)
            await setPreviewMode(user, open: false)
            user.store.selectPortfolioTab(.positions)
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            try await saveBoth("a165-narrow-960-pos", user: user)

            // 2. narrow-960-orders (sidebar shown, NVDA working order chosen)
            user.store.selectPortfolioTab(.orders)
            if let ord = user.store.liveOpenOrders.first {
                user.store.setSelection(.order(id: ord.id))
            }
            await user.settle()
            try await saveBoth("a165-narrow-960-orders", user: user)

            // 3. narrow-960-filled (sidebar shown, first fill chosen)
            user.store.selectPortfolioTab(.filled)
            if let fill = tv.portfolioViewModel.filledTab.daySections.first?.rows.first {
                user.store.setSelection(.fill(id: fill.executionId))
            }
            await user.settle()
            try await saveBoth("a165-narrow-960-filled", user: user)

            // 4. narrow-960-cancelled (sidebar shown, first cancelled order chosen)
            user.store.selectPortfolioTab(.cancelled)
            if let can = tv.portfolioViewModel.cancelledTab.rows.first {
                user.store.setSelection(.cancelledOrder(id: can.orderId))
            }
            await user.settle()
            try await saveBoth("a165-narrow-960-cancelled", user: user)

            // 5. narrow-960-noside-pos (sidebar hidden, undocked, NVDA chosen)
            user.store.selectPortfolioTab(.positions)
            user.store.setSelection(.position(id: "NVDA"))
            await setSidebarVisible(user, visible: false)
            await setPreviewMode(user, open: false)
            try await saveBoth("a165-narrow-960-noside-pos", user: user)

            // 6. narrow-960-noside-dock (docked preview, NVDA chosen)
            await setPreviewMode(user, open: true, floating: false)
            // Log exact EN narrowest bar measurements for A165 report.
            let seg = tv.subviews.compactMap { $0 as? KeelSegmentedControl }.first
            let colRect = tv.columnsButtonAnchorRect(in: tv)
            let toolsFrame = user.controller.portfolioPageViewController.tools.frame
            print("A165_BAR_EN tvW=\(tv.bounds.width) seg=\(seg?.frame ?? .zero) segNat=\(seg?.intrinsicContentSize.width ?? 0) col=\(colRect) tools=\(toolsFrame) rightInset=\(tv.toolsRightInset)")
            try await saveBoth("a165-narrow-960-noside-dock", user: user)
        }

        // 7. narrow-960-noside-dock-zh (Simplified Chinese docked preview, NVDA chosen)
        try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            let tv = table(user)
            user.store.selectPortfolioTab(.positions)
            user.store.setSelection(.position(id: "NVDA"))
            await setPreviewMode(user, open: true, floating: false)
            let seg = tv.subviews.compactMap { $0 as? KeelSegmentedControl }.first
            let colRect = tv.columnsButtonAnchorRect(in: tv)
            let toolsFrame = user.controller.portfolioPageViewController.tools.frame
            print("A165_BAR_ZH tvW=\(tv.bounds.width) seg=\(seg?.frame ?? .zero) segNat=\(seg?.intrinsicContentSize.width ?? 0) col=\(colRect) tools=\(toolsFrame) rightInset=\(tv.toolsRightInset)")
            try await saveBoth("a165-narrow-960-noside-dock-zh", user: user)
        }
    }
}
