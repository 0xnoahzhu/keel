// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
@testable import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A241: Positions, Watchlist, and shared table column resize follows the pointer, and nothing jumps.
/// Real mouse events through the window, inspecting every column edge after each event:
/// press, +1 pt, +10 pt, back, release, limits, scrolled 14 columns, docked preview, both languages.
@Suite("Using the app: A241 column resize follows the pointer", .serialized)
@MainActor
struct UsingColumnResizeA241Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    /// Visual `(column, minX, maxX, width)` of every visible Positions column in `stickyHeaderView` coordinates.
    private func visualEdges(_ tv: PortfolioTableView) -> [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)] {
        let cols = tv.visiblePositionColumns
        let widths = tv.positionsTrackWidths
        let sx = tv.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        var docX: CGFloat = 4
        var out: [(PortfolioColumnId, CGFloat, CGFloat, CGFloat)] = []
        for i in 0..<min(cols.count, widths.count) {
            let w = widths[i].width
            let visMinX = (i == 0) ? docX : (docX - sx)
            out.append((cols[i], visMinX, visMinX + w, w))
            docX += w
        }
        return out
    }

    private func headerSpot(in tv: PortfolioTableView, xInHeader: CGFloat, user: AppUser) -> Spot {
        let header = tv.stickyHeaderView
        let yInHeader = header.bounds.height - 14
        let winPt = header.convert(CGPoint(x: xInHeader, y: yInHeader), to: nil)
        return .at(winPt.x, user.window.frame.height - winPt.y)
    }

    private func expectEdgesUnchanged(
        _ actual: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        expected: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        tolerance: CGFloat = 0.05,
        context: String
    ) {
        #expect(actual.count == expected.count, "\(context): column count changed \(expected.count) -> \(actual.count)")
        for i in 0..<min(actual.count, expected.count) {
            #expect(actual[i].column == expected[i].column, "\(context): column[\(i)] changed \(expected[i].column) -> \(actual[i].column)")
            #expect(abs(actual[i].minX - expected[i].minX) <= tolerance,
                    "\(context): col \(actual[i].column) minX jumped \(expected[i].minX) -> \(actual[i].minX)")
            #expect(abs(actual[i].maxX - expected[i].maxX) <= tolerance,
                    "\(context): col \(actual[i].column) maxX jumped \(expected[i].maxX) -> \(actual[i].maxX)")
        }
    }

    private func expectTableFilled(_ tv: PortfolioTableView, context: String) {
        let visibleW = tv.positionsTableView.enclosingScrollView?.contentSize.width ?? tv.positionsTableView.bounds.width
        #expect(abs(tv.lastPositionTrackMaxX - (visibleW - 4)) <= 1.0,
                "\(context): last edge \(tv.lastPositionTrackMaxX) != table right edge \(visibleW - 4)")
    }

    private func setWindowWidth(_ user: AppUser, width: CGFloat, height: CGFloat = 900) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    nonisolated static let widthAndLanguageCases: [(width: CGFloat, language: AppLanguageChoice)] = [
        (1440, .english),
        (1440, .simplifiedChinese),
        (1280, .english),
        (1280, .simplifiedChinese),
        (1000, .english),
        (1000, .simplifiedChinese)
    ]

    // MARK: - P1, P2, P3: Step-by-step across 3 window widths & both languages (default columns)

    @Test("1: Press, +1 pt, +10 pt, back, +24 pt, release, and Undo across three window widths and both languages",
          arguments: UsingColumnResizeA241Tests.widthAndLanguageCases)
    func pressMoveBackReleaseAndUndo(width: CGFloat, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let tag = "w=\(Int(width)) \(language.rawValue)"

            let before = visualEdges(tv)
            let targetCol: PortfolioColumnId = .averageCost
            let dragIdx = try #require(before.firstIndex { $0.column == targetCol })
            let startEdgeX = before[dragIdx].maxX

            // 1. Press on the edge: NOT A SINGLE POINT of any column moves.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: startEdgeX, user: user))
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: before, context: "\(tag) after press")

            // 2. Move +1 pt (<= 2 pt threshold): STILL nothing moves.
            await user.dragPointer(by: CGVector(dx: 1, dy: 0), steps: 1)
            expectEdgesUnchanged(visualEdges(tv), expected: before, context: "\(tag) after +1 pt")

            // 3. Move to +10 pt total (+9 pt more): left stands still, dragged edge moved +10 pt, right gave way to stay filled.
            await user.dragPointer(by: CGVector(dx: 9, dy: 0), steps: 3)
            let atPlus10 = visualEdges(tv)
            #expect(atPlus10.count == before.count, "\(tag) +10 pt must keep same visible columns")
            for i in 0..<dragIdx {
                #expect(abs(atPlus10[i].minX - before[i].minX) <= 0.05 && abs(atPlus10[i].maxX - before[i].maxX) <= 0.05,
                        "\(tag) +10 pt: left col \(before[i].column) moved")
            }
            #expect(abs(atPlus10[dragIdx].maxX - (startEdgeX + 10)) <= 0.5,
                    "\(tag) +10 pt: dragged edge at \(atPlus10[dragIdx].maxX), expected \(startEdgeX + 10)")
            expectTableFilled(tv, context: "\(tag) +10 pt")

            // 4. Move back -10 pt (back to start, still holding mouse): every edge returns to before.
            await user.dragPointer(by: CGVector(dx: -10, dy: 0), steps: 4)
            expectEdgesUnchanged(visualEdges(tv), expected: before, tolerance: 0.5, context: "\(tag) back to 0")

            // 5. Move +24 pt and check before release, then release: RELEASE MOVES NOTHING.
            await user.dragPointer(by: CGVector(dx: 24, dy: 0), steps: 6)
            let beforeRelease = visualEdges(tv)
            #expect(abs(beforeRelease[dragIdx].maxX - (startEdgeX + 24)) <= 0.5,
                    "\(tag) +24 pt: edge at \(beforeRelease[dragIdx].maxX), expected \(startEdgeX + 24)")
            expectTableFilled(tv, context: "\(tag) before release")

            await user.letGo()
            let afterRelease = visualEdges(tv)
            expectEdgesUnchanged(afterRelease, expected: beforeRelease, tolerance: 0.1, context: "\(tag) after release")
            expectTableFilled(tv, context: "\(tag) after release")

            // 6. One step of Cmd+Z restores exact pre-drag layout.
            await user.press("z", .command)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: before, tolerance: 0.1, context: "\(tag) after Cmd+Z")
        }
    }

    // MARK: - P1: Press and release on edge sorts head it is in; double-click resets without sorting in between

    @Test("2: Edge click without movement sorts the head it is in with zero width change and zero Undo; double-click resets without sorting in between")
    func edgeClickSortsAndDoubleClickResetsWithoutSorting() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let before = visualEdges(tv)
            let avgIdx = try #require(before.firstIndex { $0.column == .averageCost })
            let nextCol = before[avgIdx + 1].column
            let edgeX = before[avgIdx].maxX

            // Press & release 2 pt LEFT of the edge (inside Avg cost) with no movement:
            // moves nothing, pushes no Undo, and sorts by Avg cost.
            #expect(user.store.portfolioState.sort == nil)
            try await user.click(headerSpot(in: tv, xInHeader: edgeX - 2.0, user: user))
            expectEdgesUnchanged(visualEdges(tv), expected: before, context: "after click left of edge")
            #expect(user.store.portfolioState.columnLayout.customWidths.isEmpty, "click on edge must not store custom widths")
            #expect(await user.waits { user.store.portfolioState.sort?.column == .averageCost },
                    "click on left side of edge must sort the head it is in (Avg cost)")
            expectEdgesUnchanged(visualEdges(tv), expected: before, context: "after sort arrow appears on Avg cost")
            #expect(await user.store.performUndo() == false, "click on edge without movement must not push Undo")

            // Press & release 2 pt RIGHT of the edge (inside Diluted cost) with <= 1 pt jitter:
            // sorts the head it is in (Diluted cost), not Avg cost.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: edgeX + 2.0, user: user))
            await user.dragPointer(by: CGVector(dx: 1, dy: 0), steps: 1)
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: before, context: "after 1pt jitter right of edge")
            #expect(await user.waits { user.store.portfolioState.sort?.column == nextCol },
                    "click on right side of edge must sort \(nextCol)")

            // Clear sort back to nil, then drag Avg cost +36 pt wider and release.
            user.store.portfolioState.sort = nil
            user.controller.syncFromStore()
            await user.settle()
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: edgeX, user: user))
            await user.dragPointer(by: CGVector(dx: 36, dy: 0), steps: 6)
            await user.letGo()
            let widened = visualEdges(tv)
            #expect(abs(widened[avgIdx].maxX - (edgeX + 36)) <= 0.5)

            // Double-click the resized edge: resets Avg cost back to default width AND NEVER sorts in between!
            let newEdgeX = widened[avgIdx].maxX
            var sortedInBetween = false
            try await user.doubleClick(
                headerSpot(in: tv, xInHeader: newEdgeX, user: user),
                between: {
                    if user.store.portfolioState.sort != nil { sortedInBetween = true }
                }
            )
            await user.waits(.milliseconds(350))
            #expect(!sortedInBetween, "double-click on edge must NOT sort between click 1 and click 2")
            #expect(user.store.portfolioState.sort == nil, "double-click on edge must leave sort unchanged")
            #expect(user.store.portfolioState.columnLayout.customWidths[.averageCost] == nil,
                    "double-click on edge must reset Avg cost's own width")
        }
    }

    // MARK: - P2: Limits (narrower than default down to need, wait at limit & resume, push right & scroll, max 640)

    @Test("3: Limits allow narrowing below default to head+figures need, wait at min/max and resume when pointer returns, and push right to scroll")
    func limitsWaitAndOverflowScroll() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let before = visualEdges(tv)

            // 1. Narrow `Symbol` (default 162, shown ~178) left: under A245 P1/P2 its minimum protects
            //    AAPL's whole order mark (`Sell limit 238.00`, ~159 pt) and dragging left leaves empty room behind the last column.
            let symStartEdge = before[0].maxX
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: symStartEdge, user: user))
            await user.dragPointer(by: CGVector(dx: -12, dy: 0), steps: 4)
            let narrowed = visualEdges(tv)
            #expect(abs(narrowed[0].maxX - (symStartEdge - 12)) <= 0.5,
                    "Symbol edge should follow pointer to \(symStartEdge - 12), got \(narrowed[0].maxX)")
            for i in 1..<narrowed.count {
                #expect(abs(narrowed[i].width - before[i].width) <= 0.15,
                        "A245 P2: dragging Symbol left must keep right column \(narrowed[i].column) width unchanged")
            }

            // Drag far left past minimum: edge stops at min (protecting the order mark, A245 P1) and WAITS;
            // moving back while still past min stays waiting; moving past the limit back right resumes following pointer.
            await user.dragPointer(by: CGVector(dx: -158, dy: 0), steps: 6) // total dx = -170 (past min)
            let atMin = visualEdges(tv)
            let minWidth = atMin[0].width
            #expect(minWidth >= 140 && minWidth < 170, "A245 P1: Symbol min must protect AAPL's whole order mark (~159 pt), got \(minWidth)")

            // Move right +20 pt (total dx = -150, still below minWidth): edge must STILL wait at minWidth.
            await user.dragPointer(by: CGVector(dx: 20, dy: 0), steps: 2)
            #expect(abs(visualEdges(tv)[0].width - minWidth) <= 0.5, "edge must wait at min limit until pointer comes back")

            // Move right back to dx = -10 (above minWidth): edge resumes following pointer!
            await user.dragPointer(by: CGVector(dx: 140, dy: 0), steps: 6) // total dx = -10
            #expect(abs(visualEdges(tv)[0].maxX - (symStartEdge - 10)) <= 0.5,
                    "edge must resume following pointer once back from min limit")

            // Drag far right to push all right columns to their mins and scroll, up to 640 max limit!
            await user.dragPointer(by: CGVector(dx: 540, dy: 0), steps: 12) // total dx = +530 -> past 640
            let atMax = visualEdges(tv)
            #expect(abs(atMax[0].width - 640) <= 0.5, "Symbol must clamp at 640 max (got \(atMax[0].width))")
            let visibleW = tv.positionsTableView.enclosingScrollView?.contentSize.width ?? tv.positionsTableView.bounds.width
            #expect(tv.lastPositionTrackMaxX > visibleW, "pushing past right columns' mins must scroll the table")

            // Release while scrolled: NOTHING moves on release!
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: atMax, tolerance: 0.1, context: "release at 640 overflow")

            // Verify no head or numeric cell on any column is cut at those minimum right-column widths (`A198`),
            // and that a right column (`Avg cost`, default 88) narrows below defaultWidth down to its head+figures need.
            let headFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
            let cols = tv.positionsTableView.tableColumns
            for i in 1..<cols.count {
                let titleW = KeelTypography.measureSingleLine(cols[i].title, font: headFont).width
                #expect(titleW <= cols[i].width - 16, "header '\(cols[i].title)' cut at width \(cols[i].width)")
            }
            let avgCol = try #require(atMax.first { $0.column == .averageCost })
            #expect(avgCol.width < CGFloat(PortfolioColumnId.averageCost.defaultWidth) - 5,
                    "Avg cost must be allowed narrower than defaultWidth 88 down to head+figures need (got \(avgCol.width))")
        }
    }

    // MARK: - P2 & P3: 14 columns wider than table and scrolled sideways, in both languages

    @Test("4: 14 columns wider than the table and scrolled sideways follow the pointer and never jump",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func fourteenColumnsScrolledSideways(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1280, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            for extra in [PortfolioColumnId.bid, .ask, .volume, .beta] {
                await user.store.setPortfolioColumnVisible(extra, isVisible: true)
            }
            await user.settle()
            #expect(tv.visiblePositionColumns.count == 14)

            let canvas = tv.positionsTableView
            let clip = try #require(canvas.enclosingScrollView?.contentView)
            #expect(canvas.frame.width > clip.bounds.width + 100, "14 columns must be wider than the table")

            // Scroll sideways to ~halfway and then to the far right, testing drag at both scroll positions.
            for scrollShare in [CGFloat(0.45), CGFloat(1.0)] {
                let targetX = ((canvas.frame.width - clip.bounds.width) * scrollShare).rounded()
                canvas.scroll(CGPoint(x: targetX, y: 0))
                await user.settle()
                let scrolledX = clip.bounds.origin.x
                #expect(scrolledX > 50, "table must be scrolled sideways")

                let before = visualEdges(tv)
                let headerW = tv.stickyHeaderView.bounds.width
                let symRight = before[0].maxX
                // Pick a visible non-pinned interior column whose right edge is well inside the viewport.
                let dragIdx = try #require(before.indices.first { idx in
                    idx > 0 && idx < before.count - 1
                        && before[idx].maxX > symRight + 60
                        && before[idx].maxX < headerW - 60
                })
                let startEdgeX = before[dragIdx].maxX
                let tag = "\(language.rawValue) scroll=\(scrollShare) col=\(before[dragIdx].column)"

                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: startEdgeX, user: user))
                await user.settle()
                expectEdgesUnchanged(visualEdges(tv), expected: before, context: "\(tag) press")

                await user.dragPointer(by: CGVector(dx: 1, dy: 0), steps: 1)
                expectEdgesUnchanged(visualEdges(tv), expected: before, context: "\(tag) +1 pt")

                await user.dragPointer(by: CGVector(dx: 19, dy: 0), steps: 5) // total +20
                let atPlus20 = visualEdges(tv)
                for i in 0..<dragIdx {
                    #expect(abs(atPlus20[i].maxX - before[i].maxX) <= 0.1, "\(tag) +20: left col \(before[i].column) shifted")
                }
                #expect(abs(atPlus20[dragIdx].maxX - (startEdgeX + 20)) <= 0.5,
                        "\(tag) +20: edge at \(atPlus20[dragIdx].maxX), expected \(startEdgeX + 20)")

                // A245 P5 shrinks overflowing columns down to their mins initially, so drag back +10 (left from +20) then back to 0.
                await user.dragPointer(by: CGVector(dx: -10, dy: 0), steps: 4) // total +10
                let atPlus10 = visualEdges(tv)
                for i in 0..<dragIdx {
                    #expect(abs(atPlus10[i].maxX - before[i].maxX) <= 0.1, "\(tag) +10: left col \(before[i].column) shifted")
                }
                #expect(abs(atPlus10[dragIdx].maxX - (startEdgeX + 10)) <= 0.5,
                        "\(tag) +10: edge at \(atPlus10[dragIdx].maxX), expected \(startEdgeX + 10)")

                await user.dragPointer(by: CGVector(dx: -10, dy: 0), steps: 3) // back to 0
                expectEdgesUnchanged(visualEdges(tv), expected: before, tolerance: 0.5, context: "\(tag) back")

                await user.dragPointer(by: CGVector(dx: 15, dy: 0), steps: 4) // +15
                let beforeRelease = visualEdges(tv)
                await user.letGo()
                expectEdgesUnchanged(visualEdges(tv), expected: beforeRelease, tolerance: 0.1, context: "\(tag) release")
            }
        }
    }

    // MARK: - P4 & P5: Stability after drag, docked preview, window resize, Esc, column ops, What-If, last column, export

    @Test("5: After resize nothing moves on price tick, sort, hover, row add/remove, window resize round-trip, or docked preview; P5 keeps working",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func stabilityAndRestKeepWorking(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let before = visualEdges(tv)
            let avgIdx = try #require(before.firstIndex { $0.column == .averageCost })

            // 1. Drag Avg cost +30 pt and release.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: before[avgIdx].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: 30, dy: 0), steps: 6)
            await user.letGo()
            let steady = visualEdges(tv)
            #expect(abs(steady[avgIdx].maxX - (before[avgIdx].maxX + 30)) <= 0.5)

            // 2. New price ticks move nothing.
            for _ in 0..<3 { await user.marketMovesOnce() }
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after price ticks")

            // 3. Clicking a head to sort (and showing sort arrow) moves nothing.
            let lastMid = (steady[4].minX + steady[4].maxX) * 0.5
            try await user.click(headerSpot(in: tv, xInHeader: lastMid, user: user))
            #expect(user.store.portfolioState.sort?.column == steady[4].column)
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after sort click")

            // 4. Hovering a row moves nothing.
            let posTV = tv.positionsTableView
            let rowRect = posTV.rect(ofRow: 1)
            let winRowPt = posTV.convert(CGPoint(x: rowRect.minX + 60, y: rowRect.midY), to: nil)
            try await user.hover(over: .at(winRowPt.x, user.window.frame.height - winRowPt.y))
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after row hover")

            // 5. A row coming and going (filter Stocks -> All) moves nothing.
            user.store.setPortfolioAssetFilter(.stocks)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after filter Stocks")
            user.store.setPortfolioAssetFilter(.all)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after filter All")

            // 6. Window resize (1440 -> 1700 -> 1440): custom widths grow with window, then return to EXACT same widths!
            await setWindowWidth(user, width: 1700)
            let at1700 = visualEdges(tv)
            #expect(at1700[avgIdx].width > steady[avgIdx].width + 10,
                    "stored width must grow with window (not nailed to fixed points)")
            expectTableFilled(tv, context: "\(language) at 1700")
            await setWindowWidth(user, width: 1440)
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "\(language) back to 1440")

            // 7. Opening docked preview, dragging while docked, and closing preview:
            user.store.setSelection(.position(id: "NVDA"))
            user.store.openPeek()
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) with docked preview open")

            // Drag Symbol +18 pt while preview is docked, then Undo back to `steady`.
            let symEdge = steady[0].maxX
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: symEdge, user: user))
            await user.dragPointer(by: CGVector(dx: 18, dy: 0), steps: 4)
            let dockedBeforeRelease = visualEdges(tv)
            #expect(abs(dockedBeforeRelease[0].maxX - (symEdge + 18)) <= 0.5)
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: dockedBeforeRelease, tolerance: 0.1, context: "\(language) docked release")
            await user.press("z", .command)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "\(language) docked undo")

            user.store.closePeek()
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, context: "\(language) after closing docked preview")

            // 8. Escape during a drag restores everything as before the press, with zero Undo step.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: steady[avgIdx].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: 40, dy: 0), steps: 5)
            #expect(abs(visualEdges(tv)[avgIdx].maxX - (steady[avgIdx].maxX + 40)) <= 0.5)
            await user.press(.escape)
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "\(language) after Esc cancel")

            // 9. Last column ALWAYS has a resize grip while filled (A245 P3), reachable inside its last points;
            //    dragging it left narrows it down to its minimum (leaving empty room), and Cmd+Z restores `steady`.
            let lastEdgeX = steady[steady.count - 1].maxX
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: lastEdgeX - 2, user: user))
            await user.dragPointer(by: CGVector(dx: -30, dy: 0), steps: 5)
            await user.letGo()
            #expect(visualEdges(tv)[steady.count - 1].width < steady[steady.count - 1].width - 5,
                    "\(language): A245 P3 last column must resize left from inside its right edge while filled")
            await user.press("z", .command)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "\(language) after Undo of last-col drag")

            // 10. Showing a new column gives it its default share; What-If opens/closes cleanly; Export/Import round-trips.
            let savedSettings = try await user.store.settingsStore.current()
            let exported = savedSettings.personData
            var imported = KeelSettings()
            imported.take(exported.settings, risks: exported.riskPerTrade)
            #expect(imported.portfolioColumnLayout == savedSettings.portfolioColumnLayout,
                    "export to another Mac must preserve column widths")

            await user.store.setPortfolioColumnVisible(.beta, isVisible: true)
            await user.settle()
            let withBeta = visualEdges(tv)
            let betaEdge = try #require(withBeta.first { $0.column == .beta })
            #expect(betaEdge.width >= CGFloat(PortfolioColumnId.beta.defaultWidth) - 1,
                    "newly shown column Beta must get its default share (got \(betaEdge.width))")

            user.store.setWhatIfOpen(true)
            await user.settle()
            user.store.setWhatIfOpen(false)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: withBeta, tolerance: 0.1, context: "\(language) after What-If")

            await user.store.resetAllPortfolioColumns()
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: before, tolerance: 0.1, context: "\(language) after Reset")
        }
    }

    // MARK: - P6: Watchlist header resize & click-to-sort

    @Test("6: Watchlist column edge obeys P1-P3 (press moves nothing, >2pt drag follows pointer, click sorts without undo, double-click resets without sorting)")
    func watchlistColumnEdgeObeysP1ToP3() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let list = user.controller.sidebarViewController.listPaneView
            let framesBefore = list.columnHeaderFrames
            let colsBefore = list.visibleColumns
            #expect(framesBefore.count == 4 && colsBefore.count == 4)
            let lastIdx = try #require(colsBefore.firstIndex { $0 == .last })
            let gripPtInList = CGPoint(x: framesBefore[lastIdx].minX + 2, y: framesBefore[lastIdx].midY)
            let winPt = list.convert(gripPtInList, to: nil)
            let gripSpot = Spot.at(winPt.x, user.window.frame.height - winPt.y)

            // 1. Press on Last's left edge grip: moves nothing, does not open resize session.
            try await user.holdMouse(on: gripSpot)
            await user.settle()
            #expect(list.columnHeaderFrames == framesBefore, "watchlist press moved columns")
            #expect(user.store.watchlistUIState.columnResize == nil, "watchlist press started resize before >2 pt movement")

            // 2. Move 1 pt: STILL moves nothing, still no resize session.
            await user.dragPointer(by: CGVector(dx: -1, dy: 0), steps: 1)
            #expect(list.columnHeaderFrames == framesBefore, "watchlist 1pt move moved columns")
            #expect(user.store.watchlistUIState.columnResize == nil, "watchlist 1pt move started resize")

            // 3. Release without exceeding 2 pt: no custom width stored, no Undo, and sorts by Last!
            await user.letGo()
            #expect(list.columnLayout.customWidths.isEmpty, "watchlist edge click without drag must not write customWidths")
            #expect(await user.store.performUndo() == false, "watchlist edge click without drag must not push Undo")
            #expect(await user.waits { list.sortStateByListId[list.activeList.id]?.column == .last }, "watchlist edge click without drag must sort Last")

            // Reset sort back to My Order.
            list.cycleSort(on: .last)
            list.cycleSort(on: .last)
            await user.settle()
            #expect(list.sortStateByListId[list.activeList.id] == nil)

            // 4. Drag Last's left edge leftward by -16 pt (widening Last by +16 pt):
            try await user.holdMouse(on: gripSpot)
            await user.dragPointer(by: CGVector(dx: -16, dy: 0), steps: 4)
            let duringDrag = list.columnHeaderFrames
            #expect(abs(duringDrag[lastIdx].minX - (framesBefore[lastIdx].minX - 16)) <= 1.0,
                    "watchlist dragged edge left pointer: got \(duringDrag[lastIdx].minX), expected \(framesBefore[lastIdx].minX - 16)")
            await user.letGo()
            let afterRelease = list.columnHeaderFrames
            #expect(afterRelease == duringDrag, "watchlist release moved columns")

            // 5. Double-click on the resized left edge resets width AND does not sort in between.
            let newGripPt = CGPoint(x: afterRelease[lastIdx].minX + 2, y: afterRelease[lastIdx].midY)
            let newWinPt = list.convert(newGripPt, to: nil)
            let newGripSpot = Spot.at(newWinPt.x, user.window.frame.height - newWinPt.y)
            var sortedInBetween = false
            try await user.doubleClick(newGripSpot, between: {
                if list.sortStateByListId[list.activeList.id] != nil { sortedInBetween = true }
            })
            await user.waits(.milliseconds(350))
            #expect(!sortedInBetween, "watchlist double-click on edge sorted in between")
            #expect(list.sortStateByListId[list.activeList.id] == nil, "watchlist double-click on edge must not sort")
            #expect(list.columnLayout.customWidths[.last] == nil, "watchlist double-click on edge must reset width")
        }
    }

    // MARK: - Drag step speed measurement

    @Test("7: Measure cost of one column-resize drag step")
    func measureDragStepSpeed() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let before = visualEdges(tv)
            let avgIdx = try #require(before.firstIndex { $0.column == .averageCost })
            let startX = before[avgIdx].maxX
            let winStart = tv.stickyHeaderView.convert(CGPoint(x: startX, y: tv.stickyHeaderView.bounds.height - 14), to: nil)

            let winNum = user.window.windowNumber
            @MainActor func makeEvent(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: winStart.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: winNum,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
            }

            tv.stickyHeaderView.mouseDown(with: try makeEvent(.leftMouseDown, x: winStart.x))
            // Warm past threshold.
            tv.stickyHeaderView.mouseDragged(with: try makeEvent(.leftMouseDragged, x: winStart.x + 5))
            user.window.contentView?.layoutSubtreeIfNeeded()

            let steps = 40
            let t0 = ContinuousClock.now
            for s in 1...steps {
                let offset: CGFloat = 5 + CGFloat(s % 2 == 0 ? 12 : 24)
                tv.stickyHeaderView.mouseDragged(with: try makeEvent(.leftMouseDragged, x: winStart.x + offset))
                user.window.contentView?.layoutSubtreeIfNeeded()
            }
            let elapsed = t0.duration(to: ContinuousClock.now)
            tv.stickyHeaderView.mouseUp(with: try makeEvent(.leftMouseUp, x: winStart.x + 17))
            await user.settle()

            let msPerStep = (Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15) / Double(steps)
            print(String(format: "A241_DRAG_STEP_MS: %.3f ms/step over %d steps", msPerStep, steps))
            #expect(msPerStep < 50.0)
        }
    }
}
