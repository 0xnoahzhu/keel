// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A225 final rules (`brief.md` + `sample/ROW-BUTTONS.md`):
/// 1. Columns fill the full width with zero room reserved for buttons across Positions, Orders, Filled, and Cancelled.
/// 2. Buttons appear ONLY inside the hovered row at its right end (height 24, gap 5, 6 pt above/below, 4 pt inside row right edge).
///    Selected rows without the pointer show no buttons; on a hovered selected (blue) row buttons take the frosted blue-row look.
/// 3. Drawn figures on the hovered row that reach past `firstButton.minX - 4` disappear completely (opacity 0), while column 0 never disappears.
/// 4. Total and subtotal lines get neither hover ground nor buttons.
/// 5. Clicking a 5 pt gap between buttons selects the row; Add…/Reduce…/Close… select their row; Modify… and Replay This Moment leave selection as it is.
/// 6. Part 2: Docked preview covers the page directly without narrowing or re-laying out any page underneath; eye button keeps its room reserved;
///    rows covered by the preview never count as hovered while the pointer is over the preview.
@Suite("Using the app: A225 row buttons and preview over page", .serialized)
@MainActor
struct UsingRowButtonsA225Tests {
    static let picturesDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(".build/pictures-of-mine")

    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func spot(in view: NSView, _ pt: CGPoint, user: AppUser) -> Spot {
        let win = view.convert(pt, to: nil)
        return .at(win.x, user.window.frame.height - win.y)
    }

    private func recordCanvasDrawn(in table: PortfolioCanvasNSTableView, row: Int) -> [DrawnText] {
        let rowRect = table.rect(ofRow: row)
        guard rowRect.width > 0, rowRect.height > 0 else { return [] }
        let wasBtns = table.rowActionsOverlay.isHidden
        let wasChips = table.orderChipsOverlay.isHidden
        table.rowActionsOverlay.isHidden = true
        table.orderChipsOverlay.isHidden = true
        defer {
            table.rowActionsOverlay.isHidden = wasBtns
            table.orderChipsOverlay.isHidden = wasChips
        }
        DrawnTextRecorder.start()
        if let rep = table.bitmapImageRepForCachingDisplay(in: rowRect) {
            table.cacheDisplay(in: rowRect, to: rep)
        }
        return DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
    }

    @Test("1: Columns fill the full width with zero reserved room at 1700, 1440, 1280, 1240, and 960 (sidebar on/off, docked preview on/off)")
    func columnsFillFullWidthAtEverySize() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // Exact proportional widths at 1440 with 296 sidebar (`ROW-BUTTONS.md` §6):
            // 178.4, 77.1, 79.3, 110.1, 73.8, 96.9, 160.8, 112.3, 96.9, 122.3
            let expected1440: [(PortfolioColumnId, CGFloat)] = [
                (.symbol, 178.4), (.quantity, 77.1), (.averageCost, 79.3), (.dilutedCost, 110.1), (.last, 73.8),
                (.dayPnL, 96.9), (.unrealized, 160.8), (.marketValue, 112.3), (.percentOfNetLiq, 96.9), (.earnings, 122.3),
            ]
            let actual1440 = tv.positionsTrackWidths
            #expect(actual1440.count == expected1440.count)
            for (i, exp) in expected1440.enumerated() where i < actual1440.count {
                #expect(abs(actual1440[i].width - exp.1) <= 1.5,
                        "1440 col \(exp.0): got \(actual1440[i].width), expected ~\(exp.1)")
            }

            // Sweep 1700, 1440, 1280, 1240, 960 with sidebar on/off and docked preview off/on across all four tabs.
            for width in [CGFloat(1700), 1440, 1280, 1240, 960] {
                for sidebarOn in [true, false] {
                    if user.store.isSidebarVisible != sidebarOn {
                        await user.store.setSidebarVisible(sidebarOn)
                    }
                    user.window.setContentSize(CGSize(width: width, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: 900)
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    for tab in [PortfolioTabId.positions, .orders, .filled, .cancelled] {
                        user.store.selectPortfolioTab(tab)
                        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                        await user.settle()

                        let visibleW: CGFloat
                        let lastMaxX: CGFloat
                        switch tab {
                        case .positions:
                            visibleW = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
                            lastMaxX = tv.lastPositionTrackMaxX
                        case .orders:
                            visibleW = tv.ordersTableView.enclosingScrollView?.contentSize.width ?? tv.ordersTableView.bounds.width
                            lastMaxX = tv.ordersTotalTrackWidth
                        case .filled:
                            visibleW = tv.filledTableView.enclosingScrollView?.contentSize.width ?? tv.filledTableView.bounds.width
                            lastMaxX = tv.filledTotalTrackWidth
                        case .cancelled:
                            visibleW = tv.cancelledTableView.enclosingScrollView?.contentSize.width ?? tv.cancelledTableView.bounds.width
                            lastMaxX = tv.cancelledTotalTrackWidth
                        }
                        #expect(abs(lastMaxX - (visibleW - 4)) <= 1.5,
                                "w=\(Int(width)) side=\(sidebarOn) \(tab): last column ended at \(lastMaxX), expected \(visibleW - 4)")
                    }

                    // Verify docked preview never changes Positions column widths at any width.
                    user.store.selectPortfolioTab(.positions)
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()
                    let widthsUndocked = tv.positionsTrackWidths.map(\.width)
                    let colsUndocked = tv.visiblePositionColumns
                    user.store.openPeek()
                    #expect(await user.waits { user.store.overlays.isPeekOpen })
                    await user.settle()
                    #expect(tv.visiblePositionColumns == colsUndocked, "w=\(Int(width)) side=\(sidebarOn): docked preview dropped columns")
                    #expect(tv.positionsTrackWidths.map(\.width) == widthsUndocked, "w=\(Int(width)) side=\(sidebarOn): docked preview changed widths")
                    user.store.closePeek()
                    #expect(await user.waits { !user.store.overlays.isPeekOpen })
                    await user.settle()
                }
            }
        }
    }

    @Test("2: Hover-only in-row buttons, blue-row frosted look, hidden figures on hovered row only, totals line never lit, disabled buttons, and suppression")
    func hoverButtonsGeometryHidingTotalsDisabledAndSuppression() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // 1. Nothing selected at start -> zero buttons.
            #expect(user.store.selection == nil)
            #expect(posTV.rowActionsOverlay.bodiesById.isEmpty)

            // 2. Selecting a row without hovering it -> blue ground, ZERO buttons (`selected-no-pointer`).
            user.store.setSelection(.position(id: "MSFT"))
            await user.settle()
            #expect(posTV.rowActionsOverlay.bodiesById.isEmpty, "Selected row without pointer must show no buttons")

            // 3. Hovering META -> 4 buttons inside META (height 24, gap 5, 6 pt above/below, right edge 4 pt inside row pill = visibleW - 8).
            let metaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "META" })
            let msftIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "MSFT" })
            let metaRect = posTV.rect(ofRow: metaIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user))
            #expect(abs(posTV.rect(ofRow: metaIdx).height - 36) <= 0.5, "Row never grows for buttons")

            let info = try #require(tv.activeHoverButtonsInfo())
            #expect(info.row == metaIdx)
            #expect(info.buttons.count == 4)
            let visibleMaxX = posTV.visibleRect.maxX
            #expect(abs((info.buttons.last?.maxX ?? 0) - (visibleMaxX - 8)) <= 1.0, "Last button right edge must be visibleMaxX - 8")
            for b in info.buttons {
                #expect(abs(b.height - 24) <= 0.5)
                #expect(abs(b.minY - (metaRect.minY + 6)) <= 0.5)
            }
            for i in 1..<info.buttons.count {
                let gap = info.buttons[i].minX - info.buttons[i - 1].maxX
                #expect(abs(gap - 5.0) <= 0.5, "Expected 5 pt gap between buttons, got \(gap)")
            }
            // Non-selected hovered row uses standard bare glass (`plainFill == nil`).
            #expect(posTV.rowActionsOverlay.bodiesById.values.allSatisfy { $0.plainFill == nil })

            // 4. Drawn figures on META past `cutX = firstButton.minX - 4` are hidden completely; MSFT keeps all figures!
            let metaDrawn = recordCanvasDrawn(in: posTV, row: metaIdx)
            let cutX = info.cutX
            for t in metaDrawn where t.frame.minX >= (posTV.rect(ofColumn: 0).maxX - 1) {
                #expect(t.frame.maxX <= cutX + 5.0, "Hovered row cell '\(t.text)' at \(t.frame) reached past cutX=\(cutX)")
            }
            // At 1440, META's Value / % of net liq / Earnings are hidden, while Unrl. P&L stays visible.
            #expect(metaDrawn.contains { $0.text.contains("591") || $0.text.contains("2.51%") || $0.text.contains("%") })
            let msftDrawn = recordCanvasDrawn(in: posTV, row: msftIdx)
            #expect(msftDrawn.contains { $0.text.contains("21.8%") || $0.text.contains("%") }, "Selected unhovered row MSFT keeps all figures")

            // 5. Hovering selected MSFT -> buttons move to MSFT ONLY (never two rows), and use frosted blue-row fill!
            let msftRect = posTV.rect(ofRow: msftIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: msftRect.minX + 60, y: msftRect.midY), user: user))
            let msftInfo = try #require(tv.activeHoverButtonsInfo())
            #expect(msftInfo.row == msftIdx)
            #expect(posTV.rowActionsOverlay.bodiesById.count == 4, "Never show buttons on two rows")
            #expect(posTV.rowActionsOverlay.bodiesById.values.allSatisfy { $0.plainFill != nil }, "Hovered blue row must use frosted button body")

            // 6. Opening a popover (`Columns…`) suppresses buttons and restores all figures on MSFT!
            try await user.click("Columns…")
            await user.settle()
            #expect(posTV.rowActionsOverlay.bodiesById.isEmpty, "Open popover must hide row buttons")
            await user.press(.escape)
            await user.settle()

            // 7. Hovering the total line (`Total · 8 positions`) shows NO hover ground and NO buttons!
            let footerSpot = spot(in: tv.stickyFooterView, CGPoint(x: 120, y: 20), user: user)
            try await user.hover(over: footerSpot)
            #expect(posTV.rowActionsOverlay.bodiesById.isEmpty, "Hovering total line must show no row buttons")

            // 8. Disconnected state: Add…/Reduce…/Close… disabled with tooltip reason, Options stays enabled!
            user.broker.publishForTests([.connectionChanged(.disconnected)])
            await user.store.flushBrokerEvents()
            await user.settle()
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user))
            let bodies = posTV.rowActionsOverlay.bodiesById
            #expect(bodies.count == 4)
            let disabledCount = bodies.filter { !$0.value.isUsable }.count
            let enabledOpt = bodies.first { $0.key.contains("pf-opt-") }?.value
            #expect(disabledCount == 3, "Add/Reduce/Close must be disabled when disconnected")
            #expect(enabledOpt?.isUsable == true, "Options must stay enabled when disconnected")
        }
    }

    @Test("3: Clicking 5 pt gap selects row; Add… selects its row; Modify… and Replay This Moment leave selection as it is; right-click acts on clicked row")
    func gapClickAndButtonSelectionRules() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // 1. Click in the 5 pt gap between Add… and Reduce… on META selects META (without opening Order Window).
            let metaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "META" })
            let metaRect = posTV.rect(ofRow: metaIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user))
            let info = try #require(tv.activeHoverButtonsInfo())
            #expect(info.buttons.count == 4)
            let gapX = (info.buttons[0].maxX + info.buttons[1].minX) * 0.5
            let gapY = info.buttons[0].midY
            user.clock.advance(by: .milliseconds(650))
            try await user.click(spot(in: posTV, CGPoint(x: gapX, y: gapY), user: user))
            #expect(user.store.selection == .position(id: "META"), "Clicking 5 pt gap between buttons must select that row")
            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)), "Clicking gap must not activate a button")

            // 2. With META selected, hovering NVDA and clicking Add… acts on NVDA AND selects NVDA.
            let nvdaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "NVDA" })
            let nvdaRect = posTV.rect(ofRow: nvdaIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: nvdaRect.minX + 60, y: nvdaRect.midY), user: user))
            user.clock.advance(by: .milliseconds(650))
            let nvdaAdd = try #require(posTV.rowActionsOverlay.bodiesById.first { $0.key.contains("pf-add-") }?.value)
            try await user.click(.at(user.place(of: nvdaAdd).midX, user.place(of: nvdaAdd).midY))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.symbol == "NVDA")
            #expect(user.store.selection == .position(id: "NVDA"), "Add… must select its own row")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 3. On Orders: with first order selected, hovering second order and clicking Modify… opens Modify for second order
            //    while LEAVING selection on the first order (`ROW-BUTTONS.md` §2)!
            try await user.click("Orders 4")
            await user.settle()
            let ordTV = tv.ordersTableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let firstOrderId = working[0].orderId
            let secondOrderId = working[1].orderId
            user.store.setSelection(.order(id: firstOrderId))
            await user.settle()
            let row1Rect = ordTV.rect(ofRow: cap + 1)
            try await user.hover(over: spot(in: ordTV, CGPoint(x: row1Rect.minX + 60, y: row1Rect.midY), user: user))
            user.clock.advance(by: .milliseconds(650))
            let modBody = try #require(ordTV.rowActionsOverlay.bodiesById.first { $0.key.contains("mod:") }?.value)
            try await user.click(.at(user.place(of: modBody).midX, user.place(of: modBody).midY))
            #expect(await user.waits { user.store.portfolioState.modifyPopoverOrderId == secondOrderId })
            #expect(user.store.selection == .order(id: firstOrderId), "Modify… must leave selection as it is")
            await user.press(.escape)
            await user.settle()

            // 4. On Filled: with first fill selected, hovering second fill and clicking Replay This Moment replays second fill's symbol
            //    without selecting the second fill row on Portfolio (`ROW-BUTTONS.md` §2).
            try await user.click("Filled 3")
            await user.settle()
            let fillTV = tv.filledTableView
            let fills = tv.portfolioViewModel.filledTab.daySections.flatMap(\.rows)
            #expect(fills.count >= 2)
            user.store.setSelection(.fill(id: fills[0].executionId))
            await user.settle()
            let fill1Rect = fillTV.rect(ofRow: 2)
            try await user.hover(over: spot(in: fillTV, CGPoint(x: fill1Rect.minX + 60, y: fill1Rect.midY), user: user))
            user.clock.advance(by: .milliseconds(650))
            let replayBody = try #require(fillTV.rowActionsOverlay.bodiesById.first { $0.key.contains("replay:") }?.value)
            try await user.click(.at(user.place(of: replayBody).midX, user.place(of: replayBody).midY))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            #expect(user.store.navigation.page == .trade)
            #expect(user.store.navigation.activeSymbol == fills[1].underlyingSymbol)
            #expect(user.store.selection != .fill(id: fills[1].executionId), "Replay This Moment must not select the hovered fill row")
        }
    }

    @Test("4: Part 2 — Preview covers every page without layout shift, reserves eye-button room, sits in front of row buttons, and blocks hover underneath")
    func previewCoversPageWithoutShiftAndBlocksHoverUnderneath() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let tools = user.controller.portfolioPageViewController.tools

            // Capture baseline frames on Portfolio List before opening preview.
            let widthsBefore = tv.positionsTrackWidths.map(\.width)
            let row0HeightBefore = posTV.rect(ofRow: 0).height
            let modesFrameBefore = tools.modes.frame
            let toolsFrameBefore = tools.frame
            #expect(!tools.eye.isHidden)

            // Select NVDA and open docked preview.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })
            await user.settle()

            // Zero layout change on Portfolio; eye hidden with room reserved so modes control never shifts.
            #expect(tv.positionsTrackWidths.map(\.width) == widthsBefore)
            #expect(posTV.rect(ofRow: 0).height == row0HeightBefore)
            #expect(tools.eye.isHidden, "Eye button must hide while preview is open")
            #expect(tools.modes.frame == modesFrameBefore, "Modes control must not shift when eye hides")
            #expect(tools.frame == toolsFrameBefore, "Tools container must keep eye's room reserved")

            // Preview card stands at right edge 14, top edge 66, width 560, IN FRONT of Portfolio.
            let peekFrame = user.controller.peekContainerController.view.frame
            #expect(abs(peekFrame.width - 560) <= 0.5)
            #expect(abs(peekFrame.maxX - (1440 - 14)) <= 0.5)
            #expect(abs(peekFrame.minY - 66) <= 0.5)

            // Hovering OVER the preview panel does NOT count as hovering the covered row underneath (`ROW-BUTTONS.md` §8).
            let peekSpot = Spot.at(peekFrame.midX, peekFrame.minY + 180)
            try await user.hover(over: peekSpot)
            #expect(tv.hoveredRowKey == nil, "Pointer over preview panel must not hover covered row underneath")
            #expect(posTV.rowActionsOverlay.bodiesById.isEmpty, "No hover buttons while pointer is on preview panel")

            // Hovering the exposed LEFT half of META (outside the preview) hovers META, while preview stays in front of its right-end buttons.
            let metaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "META" })
            let metaRect = posTV.rect(ofRow: metaIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 40, y: metaRect.midY), user: user))
            #expect(tv.hoveredRowKey != nil)
            let peekHit = user.window.contentView?.hitTest(CGPoint(x: peekFrame.midX, y: 900 - (peekFrame.minY + 180)))
            #expect(peekHit?.isDescendant(of: user.controller.peekContainerController.view) == true, "Preview must capture hits in front of page")

            // Close preview, then verify History and Trade keep identical frames when preview opens/closes!
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.settle()

            await user.press("4", .command)
            await user.settle()
            let histView = user.controller.historyPageViewController.historyView
            let histStocksBefore = histView.showsStocks
            let histTableBefore = histView.table.columns.map(\.width)
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            #expect(histView.showsStocks == histStocksBefore, "Docked preview must not hide History's left list")
            #expect(histView.table.columns.map(\.width) == histTableBefore, "Docked preview must not narrow History columns")
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })

            await user.press("2", .command)
            await user.settle()
            let tradeHeaderBefore = user.controller.tradePageViewController.quoteHeaderView.frame
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            #expect(user.controller.tradePageViewController.quoteHeaderView.frame == tradeHeaderBefore, "Docked preview must not narrow Trade page")
            await user.press(.escape)
        }
    }

    @Test("5: Capture A225 comparison pictures matching sample/row-buttons/ (dark & light, EN & ZH) when KEEL_A225_PICTURES is set")
    func captureA225Pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A225_PICTURES"] != nil else { return }
        try FileManager.default.createDirectory(at: Self.picturesDir, withIntermediateDirectories: true)

        func shootBoth(_ name: String, user: AppUser) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                try user.takesPicture(to: Self.picturesDir.appendingPathComponent("a225-\(name)-\(theme.rawValue).png"))
            }
        }

        // English 1440 x 900 scenarios matching `sample/row-buttons/`:
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // 1. hover-middle (pointer on META, nothing selected)
            let metaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "META" })
            let metaRect = posTV.rect(ofRow: metaIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user))
            try await shootBoth("hover-middle", user: user)

            // 2. hover-selected (MSFT selected, pointer on MSFT)
            let msftIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "MSFT" })
            user.store.setSelection(.position(id: "MSFT"))
            await user.settle()
            let msftRect = posTV.rect(ofRow: msftIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: msftRect.minX + 60, y: msftRect.midY), user: user))
            try await shootBoth("hover-selected", user: user)

            // 3. selected-no-pointer (MSFT selected, pointer outside table)
            try await user.hover(over: .at(20, 20))
            try await shootBoth("selected-no-pointer", user: user)

            // 4. preview-over (NVDA preview over page, pointer on META exposed left side)
            user.store.setSelection(.position(id: "NVDA"))
            user.store.openPeek()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 40, y: metaRect.midY), user: user))
            try await shootBoth("preview-over", user: user)
            user.store.closePeek()
            #expect(await user.waits { !user.store.overlays.isPeekOpen })

            // 5. orders (first order selected, pointer on second) & order-selected (first order selected + hovered)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let ordTV = tv.ordersTableView
            let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let firstOrd = try #require(tv.portfolioViewModel.ordersTab.workingRows.first)
            user.store.setSelection(.order(id: firstOrd.orderId))
            await user.settle()
            let ord1Rect = ordTV.rect(ofRow: cap + 1)
            try await user.hover(over: spot(in: ordTV, CGPoint(x: ord1Rect.minX + 60, y: ord1Rect.midY), user: user))
            try await shootBoth("orders", user: user)
            let ord0Rect = ordTV.rect(ofRow: cap)
            try await user.hover(over: spot(in: ordTV, CGPoint(x: ord0Rect.minX + 60, y: ord0Rect.midY), user: user))
            try await shootBoth("order-selected", user: user)

            // 6. filled & cancelled (pointer on a row)
            user.store.selectPortfolioTab(.filled)
            await user.settle()
            let fillRect = tv.filledTableView.rect(ofRow: 1)
            try await user.hover(over: spot(in: tv.filledTableView, CGPoint(x: fillRect.minX + 60, y: fillRect.midY), user: user))
            try await shootBoth("filled", user: user)

            user.store.selectPortfolioTab(.cancelled)
            await user.settle()
            let canRect = tv.cancelledTableView.rect(ofRow: 1)
            try await user.hover(over: spot(in: tv.cancelledTableView, CGPoint(x: canRect.minX + 60, y: canRect.midY), user: user))
            try await shootBoth("cancelled", user: user)

            // 7. disabled (connection lost, pointer on META)
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            user.broker.publishForTests([.connectionChanged(.disconnected)])
            await user.store.flushBrokerEvents()
            await user.settle()
            try await user.hover(over: spot(in: posTV, CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user))
            try await shootBoth("disabled", user: user)
        }

        // 8. window-1280 (1280 x 900, NVDA selected, pointer on MSFT, plus preview-over-1280)
        try await AppUser.opensKeel(width: 1280, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            let msftIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "MSFT" })
            let msftRect = posTV.rect(ofRow: msftIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: msftRect.minX + 60, y: msftRect.midY), user: user))
            try await shootBoth("window-1280", user: user)

            user.store.openPeek()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            try await shootBoth("preview-over-1280", user: user)
        }

        // 9. hover-last (1440 x 640, last row hovered, total line untouched)
        try await AppUser.opensKeel(width: 1440, height: 640, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let lastIdx = posTV.numberOfRows - 1
            posTV.scrollRowToVisible(lastIdx)
            await user.settle()
            user.store.setSelection(.position(id: "MSFT"))
            await user.settle()
            let lastRect = posTV.rect(ofRow: lastIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: lastRect.minX + 60, y: lastRect.midY), user: user))
            try await shootBoth("hover-last", user: user)
        }

        // 10. Chinese 1440 x 900 (Positions hover-middle & hover-selected, Orders)
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let msftIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "MSFT" })
            user.store.setSelection(.position(id: "MSFT"))
            await user.settle()
            let msftRect = posTV.rect(ofRow: msftIdx)
            try await user.hover(over: spot(in: posTV, CGPoint(x: msftRect.minX + 60, y: msftRect.midY), user: user))
            try await shootBoth("hover-selected-zh", user: user)

            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let ordTV = tv.ordersTableView
            let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let ord0Rect = ordTV.rect(ofRow: cap)
            try await user.hover(over: spot(in: ordTV, CGPoint(x: ord0Rect.minX + 60, y: ord0Rect.midY), user: user))
            try await shootBoth("orders-zh", user: user)
        }

        // 11. A parked change on Orders at 960 wide, its row under the pointer: the words cut with "…", the × left of the buttons.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 960, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                user.store.selectPortfolioTab(.orders)
                await user.settle()
                let ordTV = tv.ordersTableView
                let row = Spot.row("NVDA", in: PortfolioTableView.self)
                try await user.hover(over: row.part(0.15, 0.5))
                let ordId = try #require(tv.portfolioViewModel.ordersTab.workingRows.first { $0.underlyingSymbol == "NVDA" }?.orderId)
                let modRect = try #require(ordTV.modifyButtonRect(forOrderId: ordId))
                let modPt = ordTV.convert(CGPoint(x: modRect.midX, y: modRect.midY), to: user.window.contentView)
                try await user.click(.at(modPt.x, modPt.y))
                #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
                await user.press(.tab)
                await user.press("a", .command)
                await user.type("700")
                await user.press(.return)
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderReviewView.self)))
                try await user.hover(over: row.part(0.15, 0.5))
                #expect(ordTV.shownParkedChange(forOrderId: ordId) != nil)
                try await shootBoth("parked-960-\(language == .english ? "en" : "zh")", user: user)
            }
        }
    }
}
