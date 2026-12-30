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

/// A245: The mark of an order never wraps, and the last column can stand further left.
/// Real window, real mouse events (`AppUser`) across 1440, 1280, and 1000 wide in English and Chinese.
@Suite("Using the app: A245 order mark stays on line 1 and last column moves left", .serialized)
@MainActor
struct UsingPositionsOrderMarkAndFreeRoomA245Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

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

    private func tableSpot(in tv: PortfolioTableView, ptInCanvas: CGPoint, user: AppUser) -> Spot {
        let winPt = tv.positionsTableView.convert(ptInCanvas, to: nil)
        return .at(winPt.x, user.window.frame.height - winPt.y)
    }

    private func setWindowWidth(_ user: AppUser, width: CGFloat, height: CGFloat = 900) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func expectEdgesUnchanged(
        _ actual: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        expected: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        tolerance: CGFloat = 0.1,
        context: String
    ) {
        #expect(actual.count == expected.count, "\(context): column count \(expected.count) -> \(actual.count)")
        for i in 0..<min(actual.count, expected.count) {
            #expect(actual[i].column == expected[i].column, "\(context): col[\(i)] changed")
            #expect(abs(actual[i].minX - expected[i].minX) <= tolerance,
                    "\(context): col \(actual[i].column) minX \(expected[i].minX) -> \(actual[i].minX)")
            #expect(abs(actual[i].maxX - expected[i].maxX) <= tolerance,
                    "\(context): col \(actual[i].column) maxX \(expected[i].maxX) -> \(actual[i].maxX)")
        }
    }

    /// The optional columns leave in their order before the table has to scroll sideways.
    private func expectFewerColumnsInsteadOfScrolling(
        _ tv: PortfolioTableView,
        _ shown: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        all: [(column: PortfolioColumnId, minX: CGFloat, maxX: CGFloat, width: CGFloat)],
        context: String
    ) {
        let left = all.map(\.column).filter { column in !shown.contains { $0.column == column } }
        let order = PortfolioColumnId.firstToLeave + [.averageCost, .dayPnL]
        #expect(Set(left) == Set(order.filter { column in all.contains { $0.column == column } }.prefix(left.count)),
                "\(context): \(left) left, not in the order \(order)")
        #expect(shown.map(\.width).reduce(0, +) <= visibleTableWidth(tv) + 0.5, "\(context): the table scrolls sideways")
    }

    private func recordDrawn(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    private func overlayChipEntry(in table: PortfolioCanvasNSTableView, row: Int) -> (frame: CGRect, drawn: Set<DrawnText>)? {
        let rowRect = table.rect(ofRow: row)
        guard let body = table.orderChipsOverlay.bodiesById.values.first(where: { b in
            !b.isHidden && rowRect.intersects(table.convert(b.bounds, from: b))
        }) else {
            return nil
        }
        return (table.convert(body.bounds, from: body), recordDrawn(in: body))
    }

    private func visibleTableWidth(_ tv: PortfolioTableView) -> CGFloat {
        let avail = tv.positionsTableView.enclosingScrollView?.contentSize.width ?? tv.positionsTableView.bounds.width
        return avail - 8
    }

    nonisolated static let widthAndLanguageCases: [(width: CGFloat, language: AppLanguageChoice)] = [
        (1440, .english),
        (1440, .simplifiedChinese),
        (1280, .english),
        (1280, .simplifiedChinese),
        (1000, .english),
        (1000, .simplifiedChinese),
    ]

    // MARK: - P1: Symbol minimum protects name + tags + whole order/exercise mark (including +2, placed order, 0.0.5 widths, untouched firstToLeave, 60% cap)

    @Test("1: P1 Symbol dragged as narrow as possible keeps every row 36 pt high with uncut 'Sell limit 238.00' and '+2', and widens when an order is placed at minimum",
          arguments: UsingPositionsOrderMarkAndFreeRoomA245Tests.widthAndLanguageCases)
    func symbolDragMinimumProtectsMarksAndPlacedOrder(width: CGFloat, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let tag = "w=\(Int(width)) \(language.rawValue)"

            // Drag Symbol as far left as possible (well past its minimum).
            let before = visualEdges(tv)
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: before[0].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: -300, dy: 0), steps: 8)
            await user.letGo()

            let atMin = visualEdges(tv)
            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "AAPL" })
            for rIdx in 0..<posTV.numberOfRows {
                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5,
                        "\(tag) at min: row \(rIdx) wrapped to height \(posTV.rect(ofRow: rIdx).height)")
            }
            let aaplChip = try #require(overlayChipEntry(in: posTV, row: aaplIdx), "\(tag): AAPL order chip missing")
            #expect(aaplChip.drawn.contains { $0.text.contains("238.00") && !$0.isCutOff },
                    "\(tag): AAPL 'Sell limit 238.00' shortened or missing: \(aaplChip.drawn.map(\.text))")
            #expect(aaplChip.frame.maxX <= atMin[0].maxX - 3.5,
                    "\(tag): AAPL chip overflows Symbol column (chipMaxX=\(aaplChip.frame.maxX), trackMaxX=\(atMin[0].maxX))")

            // While Symbol stands at its minimum, place two more working orders on AAPL so chip becomes "... +2".
            let aaplContract = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: aaplContract, side: .sell, orderType: "LMT", quantity: 10, limitPrice: 245.00, tif: .gtc
            ))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: aaplContract, side: .sell, orderType: "LMT", quantity: 10, limitPrice: 250.00, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            #expect(await user.waits {
                tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == "AAPL" }?.workingOrderMoreBadge == "+2"
            })
            await user.settle()

            let afterOrder = visualEdges(tv)
            if language == .english {
                #expect(afterOrder[0].width > atMin[0].width + 5,
                        "\(tag): placing +2 orders at minimum must widen Symbol (\(atMin[0].width) -> \(afterOrder[0].width))")
            }
            for rIdx in 0..<posTV.numberOfRows {
                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5,
                        "\(tag) after +2: row \(rIdx) wrapped to height \(posTV.rect(ofRow: rIdx).height)")
            }
            let chipPlus2 = try #require(overlayChipEntry(in: posTV, row: aaplIdx))
            #expect(chipPlus2.drawn.contains { $0.text.contains("238.00") && $0.text.contains("+2") && !$0.isCutOff },
                    "\(tag): AAPL '+2' chip shortened or missing: \(chipPlus2.drawn.map(\.text))")

            // Also place a working order on the widest row (TSLA Dec 18 340 Put) while Symbol stands at minimum:
            // must widen Symbol in BOTH English and Chinese and keep every row 36 pt with uncut mark.
            let tslaOpt = try #require(user.store.effectivePositions.first { $0.contract.kind == .option && $0.contract.symbol == "TSLA" })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: tslaOpt.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 12.50, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            #expect(await user.waits {
                tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == tslaOpt.id }?.workingOrderChipText != nil
            })
            await user.settle()
            let afterTslaOrder = visualEdges(tv)
            #expect(afterTslaOrder[0].width > afterOrder[0].width + 30,
                    "\(tag): placing order on widest option row at minimum must widen Symbol (\(afterOrder[0].width) -> \(afterTslaOrder[0].width))")
            for rIdx in 0..<posTV.numberOfRows {
                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5,
                        "\(tag) after TSLA opt order: row \(rIdx) wrapped to height \(posTV.rect(ofRow: rIdx).height)")
            }

            // Drag Symbol left again while "+2" and TSLA option order are present: must not wrap or shorten either mark.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: afterTslaOrder[0].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: -200, dy: 0), steps: 6)
            await user.letGo()
            for rIdx in 0..<posTV.numberOfRows {
                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5,
                        "\(tag) re-narrowed with +2: row \(rIdx) wrapped to \(posTV.rect(ofRow: rIdx).height)")
            }
            let chipPlus2Min = try #require(overlayChipEntry(in: posTV, row: aaplIdx))
            #expect(chipPlus2Min.drawn.contains { $0.text.contains("238.00") && $0.text.contains("+2") && !$0.isCutOff },
                    "\(tag): re-narrowed '+2' chip shortened")
            let tslaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == tslaOpt.id })
            let tslaChipMin = try #require(overlayChipEntry(in: posTV, row: tslaIdx))
            #expect(tslaChipMin.drawn.contains { $0.text.contains("12.50") && !$0.isCutOff },
                    "\(tag): re-narrowed TSLA option chip shortened")
        }
    }

    @Test("2: P1 Stored 0.0.5 widths with Symbol 60 still keep marks on line 1; untouched layout drops firstToLeave before trimming Symbol; >60% single row uses line 2 alone")
    func stored005WidthsUntouchedFirstToLeaveAndSixtyPercentCap() async throws {
        // A. 0.0.5 settings JSON (no leavesRoom field, Symbol = 60, Earnings = 340).
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a245-005")
        defer { try? FileManager.default.removeItem(at: folder) }
        let configDir = folder.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let old005Settings = #"""
            {"schemaVersion":1,"portfolioColumnLayout":{"visibleColumns":["sym","qty","avg","tc","last","day","unr","mv","pct","earn"],"customWidths":["sym",60,"qty",60,"avg",62,"tc",86,"last",58,"day",76,"unr",126,"mv",88,"pct",76,"earn",340],"defaults":3}}
            """#
        try Data(old005Settings.utf8).write(to: configDir.appendingPathComponent("settings.json"))

        try await AppUser.opensKeel(width: 1440, height: 900, folder: folder) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let edges = visualEdges(tv)
            // Symbol must be widened above 60 so AAPL's 'Sell limit 238.00' stays whole on 36 pt line 1.
            #expect(edges[0].width > 140, "0.0.5 Symbol=60 must be floored by mark width, got \(edges[0].width)")
            for rIdx in 0..<posTV.numberOfRows {
                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5, "0.0.5 layout must not wrap row \(rIdx)")
            }
            // P4 & P5: 0.0.5 layout fills the table without cutting Earnings off the right (Earnings gives up air first).
            let visibleW = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
            #expect(abs(tv.lastPositionTrackMaxX - (visibleW - 4)) <= 1.5,
                    "0.0.5 layout must fill table cleanly via P5 shrink (lastMaxX=\(tv.lastPositionTrackMaxX), expected \(visibleW - 4))")
            #expect(posTV.bounds.width <= visibleW + 0.5, "0.0.5 layout with air in Earnings must not scroll")
        }

        // B. Untouched layout counts Symbol's mark need when deciding firstToLeave before trimming Symbol,
        //    and a single row exceeding 60% of the table uses line 2 while other rows stay on line 1.
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)

            // Place a working order on TSLA Dec 18 340 Put -> Symbol needs ~250 pt (< 60% of 1108).
            let tslaOpt = try #require(user.store.effectivePositions.first { $0.contract.kind == .option && $0.contract.symbol == "TSLA" })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: tslaOpt.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 12.50, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            #expect(await user.waits {
                tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == tslaOpt.id }?.workingOrderChipText != nil
            })
            await user.settle()

            let tslaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == tslaOpt.id })
            #expect(abs(posTV.rect(ofRow: tslaIdx).height - 36) <= 0.5, "1440 untouched: TSLA option + order must stay on 1 line (36 pt)")
            // Optional columns leave before Symbol is trimmed, and table stays filled without scrolling.
            let vis1440 = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
            #expect(tv.lastPositionTrackMaxX <= vis1440 - 3.5, "1440 untouched: firstToLeave must drop before overflowing")

            // Now add a single super-long option row with Halted + Adj + Delayed + combined exercise & order mark (>60% at 960 with sidebar).
            let longOpt = try Contract.option(underlying: "GOOGL", expiry: "20271218", strike: 1234.5, right: .call, conId: 988_123, tradingClass: "GOOGL1")
            let longPos = try Position(
                id: longOpt.id, accountId: accountId, contract: longOpt, quantity: 15,
                averagePrice: 20.0, marketPrice: 22.0, previousClose: 21.0, dayPnL: 150, unrealizedPnL: 300
            )
            user.broker.publishForTests([
                .positionsUpdated(accountId: accountId, positions: user.store.effectivePositions + [longPos]),
                .quoteUpdated(contractId: longOpt.id, quote: Quote(
                    symbol: "GOOGL", last: 22.0, bid: 21.9, ask: 22.1, previousClose: 21.0,
                    isHalted: true, feedKind: .delayed, lastTradeTimestamp: user.clock.now
                ))
            ])
            await user.store.flushBrokerEvents()
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: longOpt, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 99.00, tif: .gtc))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: longOpt, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 105.00, tif: .gtc))
            await user.store.flushBrokerEvents()
            await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: longOpt, action: .lapse, quantity: 12), held: 15)
            await setWindowWidth(user, width: 960)
            await user.settle()

            let longIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == longOpt.id })
            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "AAPL" })
            #expect(posTV.rect(ofRow: longIdx).height > 50, "Single >60% row at 960 may use line 2")
            #expect(abs(posTV.rect(ofRow: aaplIdx).height - 36) <= 0.5, "Other rows stay 36 pt on line 1 despite >60% row")
        }
    }

    // MARK: - P2 & P3: Dragging every edge left leaves cumulative empty room; last column drag, Escape, Cmd+Z

    @Test("3: P2 & P3 Every edge dragged left in turn leaves cumulative empty room with no other column changed; dragging right uses empty room first, then shrinks right columns, then scrolls",
          arguments: UsingPositionsOrderMarkAndFreeRoomA245Tests.widthAndLanguageCases)
    func everyEdgeDraggedLeftLeavesFreeRoomAndRightDragUsesItFirst(width: CGFloat, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let tag = "w=\(Int(width)) \(language.rawValue)"
            let initial = visualEdges(tv)
            let tableW = visibleTableWidth(tv)

            // Drag every edge from first (0) to last (n - 1) to the left in turn.
            var totalGivenUp: CGFloat = 0
            for idx in 0..<initial.count {
                let before = visualEdges(tv)
                let edgeX = before[idx].maxX
                // For the last column at the window edge, grab slightly inside its right points (P3).
                let grabX = (idx == initial.count - 1) ? (edgeX - 3.0) : edgeX
                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: grabX, user: user))
                await user.dragPointer(by: CGVector(dx: -14, dy: 0), steps: 4)
                let beforeRelease = visualEdges(tv)
                await user.letGo()
                let after = visualEdges(tv)
                expectEdgesUnchanged(after, expected: beforeRelease, tolerance: 0.1, context: "\(tag) release col \(idx)")

                let givenUp = before[idx].width - after[idx].width
                #expect(givenUp >= -0.05, "\(tag) col \(idx): width grew on leftward drag")
                totalGivenUp += givenUp
                // No other column changed width!
                for j in 0..<after.count where j != idx {
                    #expect(abs(after[j].width - before[j].width) <= 0.15,
                            "\(tag) col \(idx) dragged left: col \(after[j].column) width changed \(before[j].width) -> \(after[j].width)")
                }
            }

            let afterAllLeft = visualEdges(tv)
            let freeRoom = tableW - afterAllLeft.map(\.width).reduce(0, +)
            #expect(totalGivenUp > 10, "\(tag): expected at least some columns to narrow (totalGivenUp=\(totalGivenUp))")
            #expect(abs(freeRoom - totalGivenUp) <= 0.5,
                    "\(tag): free room \(freeRoom) must equal sum of what was given up \(totalGivenUp)")

            // Now drag an interior edge (col 1) to the right by half the free room: uses empty room FIRST without shrinking right columns!
            let halfRoom = min(freeRoom * 0.5, 40)
            if halfRoom > 4, afterAllLeft.count >= 3 {
                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: afterAllLeft[1].maxX, user: user))
                await user.dragPointer(by: CGVector(dx: halfRoom, dy: 0), steps: 4)
                let midRight = visualEdges(tv)
                #expect(abs(midRight[1].width - (afterAllLeft[1].width + halfRoom)) <= 0.5,
                        "\(tag): col 1 should follow pointer into free room")
                for j in 2..<midRight.count {
                    #expect(abs(midRight[j].width - afterAllLeft[j].width) <= 0.15,
                            "\(tag): right col \(midRight[j].column) must NOT shrink while empty room remains")
                }
                await user.letGo()
            }
        }
    }

    @Test("4: P3 Last column drag left, right again to window edge (not overflowing), Escape, Cmd+Z, and right up to 640 when already wider",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func lastColumnDragLeftRightEscapeUndoAndOverflow640(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let initial = visualEdges(tv)
            let lastIdx = initial.count - 1
            let lastEdgeX = initial[lastIdx].maxX

            // 1. Grab last column inside its last points (edgeX - 3), drag left -30, then Escape -> reverts completely.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: lastEdgeX - 3, user: user))
            await user.dragPointer(by: CGVector(dx: -30, dy: 0), steps: 5)
            let duringEsc = visualEdges(tv)
            #expect(duringEsc[lastIdx].width < initial[lastIdx].width - 10, "\(language): last column must narrow when dragged left")
            await user.press(.escape)
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: initial, tolerance: 0.1, context: "\(language) last col Escape")

            // 2. Drag last column left -25 and release -> leaves empty room; no other column moved.
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: lastEdgeX - 3, user: user))
            await user.dragPointer(by: CGVector(dx: -25, dy: 0), steps: 5)
            let narrowed = visualEdges(tv)
            await user.letGo()
            expectEdgesUnchanged(visualEdges(tv), expected: narrowed, tolerance: 0.1, context: "\(language) last col release")
            let delta = initial[lastIdx].width - narrowed[lastIdx].width
            #expect(delta > 10, "\(language): expected last column to narrow (delta=\(delta))")
            for i in 0..<lastIdx {
                #expect(abs(narrowed[i].width - initial[i].width) <= 0.1)
            }

            // 3. Drag last column right past window edge (+120): stops at window edge (does not overflow) and fills table again!
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: narrowed[lastIdx].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: 120, dy: 0), steps: 6)
            let refilled = visualEdges(tv)
            await user.letGo()
            expectEdgesUnchanged(refilled, expected: initial, tolerance: 0.5, context: "\(language) last col refilled to window edge")
            #expect(!user.store.portfolioState.columnLayout.leavesRoom, "\(language): drag ending filled must turn leavesRoom off (P4)")

            // 4. Cmd+Z restores narrowed (with empty room), second Cmd+Z restores initial (filled).
            await user.press("z", .command)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: narrowed, tolerance: 0.2, context: "\(language) first Cmd+Z")
            #expect(user.store.portfolioState.columnLayout.leavesRoom, "\(language): Cmd+Z must restore leavesRoom=true")
            await user.press("z", .command)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: initial, tolerance: 0.2, context: "\(language) second Cmd+Z")
            #expect(!user.store.portfolioState.columnLayout.leavesRoom, "\(language): second Cmd+Z must restore leavesRoom=false")

            // 5. When table is already wider (14 columns at 1280), last column can drag right up to 640!
            await setWindowWidth(user, width: 1280)
            for extra in [PortfolioColumnId.bid, .ask, .volume, .beta] {
                await user.store.setPortfolioColumnVisible(extra, isVisible: true)
            }
            await user.settle()
            let canvas = tv.positionsTableView
            let clip = try #require(canvas.enclosingScrollView?.contentView)
            canvas.scroll(CGPoint(x: max(0, canvas.frame.width - clip.bounds.width), y: 0))
            await user.settle()
            let wideBefore = visualEdges(tv)
            let lastWideIdx = wideBefore.count - 1
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: wideBefore[lastWideIdx].maxX - 3, user: user))
            await user.dragPointer(by: CGVector(dx: 600, dy: 0), steps: 8)
            let wideAtMax = visualEdges(tv)
            await user.letGo()
            #expect(abs(wideAtMax[lastWideIdx].width - 640) <= 0.5,
                    "\(language): already-wider last column must reach 640, got \(wideAtMax[lastWideIdx].width)")
            expectEdgesUnchanged(visualEdges(tv), expected: wideAtMax, tolerance: 0.1, context: "\(language) last col 640 release")
        }
    }

    // MARK: - P4 & P5: Free room persists across restart, tab, wider window, price, sort, another Mac; P5 narrow & widen round-trip

    @Test("5: P4 & P5 Free room persists after restart, tab switch, price tick, sort, wider window, and another-Mac export; narrowing shrinks last column first then others down to min, and widening restores exact widths")
    func persistenceAnotherMacAndWindowNarrowWidenRoundTrip() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a245-persist")
        defer { try? FileManager.default.removeItem(at: folder) }

        var expectedNarrowedWidths: [CGFloat] = []
        var exportedData: PersonData?

        try await AppUser.opensKeel(width: 1440, height: 900, folder: folder) { user in
            user.marketMoves = false
            let tv = table(user)
            let initial = visualEdges(tv)
            let lastIdx = initial.count - 1

            // Drag Avg cost left -20 and Earnings left -25 -> empty room of ~45 pt.
            let avgIdx = try #require(initial.firstIndex { $0.column == .averageCost })
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: initial[avgIdx].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: -20, dy: 0), steps: 4)
            await user.letGo()

            let mid = visualEdges(tv)
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: mid[lastIdx].maxX - 2, user: user))
            await user.dragPointer(by: CGVector(dx: -25, dy: 0), steps: 4)
            await user.letGo()

            let steady = visualEdges(tv)
            expectedNarrowedWidths = steady.map(\.width)
            let freeAt1440 = visibleTableWidth(tv) - expectedNarrowedWidths.reduce(0, +)
            #expect(freeAt1440 > 20, "Expected free room > 20, got \(freeAt1440)")

            // Tab switch (Orders -> Positions) keeps exact widths & free room.
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "after tab switch")

            // Price tick & sort keep exact widths & free room.
            await user.marketMovesOnce()
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "after price tick")
            try await user.click(headerSpot(in: tv, xInHeader: (steady[4].minX + steady[4].maxX) * 0.5, user: user))
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "after sort")

            // Wider window (1440 -> 1700) keeps exact column widths and makes the empty room LARGER!
            await setWindowWidth(user, width: 1700)
            let at1700 = visualEdges(tv)
            expectEdgesUnchanged(at1700, expected: steady, tolerance: 0.1, context: "wider window 1700 keeps exact column widths")
            let freeAt1700 = visibleTableWidth(tv) - at1700.map(\.width).reduce(0, +)
            #expect(freeAt1700 > freeAt1440 + 200, "Wider window must grow free room (\(freeAt1440) -> \(freeAt1700))")

            // Back to 1440, then P5: narrow window to 1000 -> last column gives up air first, then others proportionally down to min!
            await setWindowWidth(user, width: 1440)
            await setWindowWidth(user, width: 1000)
            let at1000 = visualEdges(tv)
            expectFewerColumnsInsteadOfScrolling(tv, at1000, all: steady, context: "1000")
            for shown in at1000 {
                let before = try #require(steady.first { $0.column == shown.column })
                #expect(shown.width <= before.width + 0.1 || at1000.count < steady.count, "\(shown.column) grew in a narrower window")
            }
            // P5: During a drag while narrowed, widths begin with what is shown (no jump on press or +1 pt).
            if at1000.count >= 2 {
                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: at1000[1].maxX, user: user))
                await user.dragPointer(by: CGVector(dx: 1, dy: 0), steps: 1)
                expectEdgesUnchanged(visualEdges(tv), expected: at1000, tolerance: 0.1, context: "P5 drag start from shown at 1000")
                await user.press(.escape)
                await user.letGo()
            }
            // Stored widths did not change: widening back to 1440 restores EXACT `steady` widths!
            await setWindowWidth(user, width: 1440)
            expectEdgesUnchanged(visualEdges(tv), expected: steady, tolerance: 0.1, context: "widened back from 1000 to 1440")
            #expect(user.store.portfolioState.columnLayout.leavesRoom, "free room flag must stay true")

            // Export for another Mac.
            let savedSettings = try await user.store.settingsStore.current()
            #expect(savedSettings.portfolioColumnLayout.leavesRoom)
            exportedData = savedSettings.personData
        }

        // Restart Keel from the same disk folder: exact widths and free room stay!
        try await AppUser.opensKeel(width: 1440, height: 900, folder: folder) { user in
            user.marketMoves = false
            let tv = table(user)
            let restarted = visualEdges(tv)
            #expect(restarted.count == expectedNarrowedWidths.count)
            for i in 0..<min(restarted.count, expectedNarrowedWidths.count) {
                #expect(abs(restarted[i].width - expectedNarrowedWidths[i]) <= 0.15,
                        "After restart col \(restarted[i].column): got \(restarted[i].width), expected \(expectedNarrowedWidths[i])")
            }
            let freeAfterRestart = visibleTableWidth(tv) - restarted.map(\.width).reduce(0, +)
            #expect(freeAfterRestart > 20, "Free room lost after restart (\(freeAfterRestart))")

            // Import into a fresh KeelSettings (another Mac): must preserve free room too!
            let person = try #require(exportedData)
            var otherMac = KeelSettings()
            otherMac.take(person.settings, risks: person.riskPerTrade)
            let original = try await user.store.settingsStore.current()
            #expect(otherMac.portfolioColumnLayout == original.portfolioColumnLayout,
                    "Another-Mac export/import must preserve leavesRoom and widths")

            // Importing an older another-Mac file lacking `portfolioColumnsLeaveRoom` turns `leavesRoom` off.
            var oldMacSettings = person.settings
            oldMacSettings.removeValue(forKey: .portfolioColumnsLeaveRoom)
            var importedFromOld = otherMac
            importedFromOld.take(oldMacSettings, risks: person.riskPerTrade)
            #expect(!importedFromOld.portfolioColumnLayout.leavesRoom,
                    "Old another-Mac file without leavesRoom field must clear leavesRoom")
            #expect(importedFromOld.portfolioColumnLayout.customWidths == original.portfolioColumnLayout.customWidths)
        }
    }

    // MARK: - P6: Hit-testing, hover/selection/buttons, empty head click, and drop column behind last in empty room

    @Test("6: P6 Empty room supports full-width highlight, right-end hover buttons, click, double-click, right-click, drag, inert empty head click, and drop behind last column",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func emptyRoomInteractionsAndDropBehindLast(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // Hide 3 columns and drag all remaining columns left so there is > 350 pt of empty room clearly left of hover buttons.
            await user.store.setPortfolioColumnVisible(.earnings, isVisible: false)
            await user.store.setPortfolioColumnVisible(.percentOfNetLiq, isVisible: false)
            await user.store.setPortfolioColumnVisible(.marketValue, isVisible: false)
            await user.settle()
            let count = visualEdges(tv).count
            for idx in 0..<count {
                let cur = visualEdges(tv)
                let grabX = (idx == count - 1) ? (cur[idx].maxX - 3) : cur[idx].maxX
                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: grabX, user: user))
                await user.dragPointer(by: CGVector(dx: -160, dy: 0), steps: 4)
                await user.letGo()
            }

            let edges = visualEdges(tv)
            let lastMaxX = edges.last!.maxX
            let visibleW = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
            #expect(visibleW - lastMaxX > 320, "\(language): expected wide empty room left of buttons, got \(visibleW - lastMaxX)")

            // Empty room X coordinate (clearly past last column AND well left of right-end hover buttons).
            let metaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.underlyingSymbol == "META" })
            let metaRect = posTV.rect(ofRow: metaIdx)
            #expect(abs(metaRect.width - visibleW) <= 1.0, "\(language): row rect must span full window width")
            let emptyRoomX = lastMaxX + 24

            // 1. Hover in empty room highlights the row and keeps the 4 buttons at right end of window.
            try await user.hover(over: tableSpot(in: tv, ptInCanvas: CGPoint(x: emptyRoomX, y: metaRect.midY), user: user))
            #expect(tv.hoveredRowKey?.contains("META") == true, "\(language): hovering empty room must hover META")
            let btnInfo = try #require(tv.activeHoverButtonsInfo())
            #expect(btnInfo.buttons.count == 4)
            #expect(abs((btnInfo.buttons.last?.maxX ?? 0) - (visibleW - 8)) <= 1.5,
                    "\(language): hover buttons must keep their place at right end of window")
            #expect(emptyRoomX < (btnInfo.buttons.first?.minX ?? 0) - 10,
                    "\(language): emptyRoomX \(emptyRoomX) must stand left of hover buttons (first minX=\(btnInfo.buttons.first?.minX ?? 0))")
            if ProcessInfo.processInfo.environment["KEEL_A245_PICTURES"] != nil {
                let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                let langTag = language == .english ? "en" : "zh"
                for (themeTag, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                    let png = try OffscreenRenderer.renderPNGData(
                        view: user.controller.workspaceRootView,
                        size: CGSize(width: 1440, height: 900),
                        appearance: appearance
                    )
                    try png.write(to: outDir.appendingPathComponent("a245-free-room-\(langTag)-\(themeTag).png"))
                }
            }

            // 2. Click in empty room selects the row.
            user.clock.advance(by: .milliseconds(650))
            let clickSpot = tableSpot(in: tv, ptInCanvas: CGPoint(x: emptyRoomX, y: metaRect.midY), user: user)
            try await user.click(clickSpot)
            #expect(user.store.selection == .position(id: "META"), "\(language): click in empty room must select META")

            // 3. Drag in empty room behaves like drag elsewhere in row (does not move window).
            let winFrameBefore = user.window.frame
            try await user.drag(clickSpot, by: CGVector(dx: 20, dy: 0), steps: 3)
            #expect(user.window.frame == winFrameBefore, "\(language): drag in empty room must not move window")

            // 4. Right-click in empty room opens the row's context menu.
            try await user.rightClick(clickSpot)
            await user.settle()
            #expect(user.sees(.kind(KeelMenuView.self)), "\(language): right-click in empty room must open row context menu")
            await user.press(.escape)
            await user.settle()

            // 5. Double-click in empty room opens the symbol on Trade.
            user.clock.advance(by: .milliseconds(650))
            try await user.doubleClick(clickSpot)
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "META" },
                    "\(language): double-click in empty room must open META on Trade")
            await user.store.navigate(to: .portfolio)
            await user.settle()

            // 6. Click in empty head space sorts nothing.
            #expect(user.store.portfolioState.sort == nil)
            try await user.click(headerSpot(in: tv, xInHeader: emptyRoomX, user: user))
            await user.waits(.milliseconds(300))
            #expect(user.store.portfolioState.sort == nil, "\(language): click in empty head must sort nothing")

            // 7. Dragging a column head (Avg cost) into the empty head space drops it behind the last column!
            let edgesBeforeMove = visualEdges(tv)
            let avgIdx = try #require(edgesBeforeMove.firstIndex { $0.column == .averageCost })
            let avgMidX = (edgesBeforeMove[avgIdx].minX + edgesBeforeMove[avgIdx].maxX) * 0.5
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: avgMidX, user: user))
            await user.dragPointer(by: CGVector(dx: (emptyRoomX + 20) - avgMidX, dy: 0), steps: 8)
            await user.letGo()
            #expect(await user.waits { tv.visiblePositionColumns.last == .averageCost },
                    "\(language): column dropped in empty room must land behind last column (got \(tv.visiblePositionColumns))")
        }
    }

    // MARK: - Narrow windows after a drag

    @Test("7: Own widths in a narrower window: air goes first, then the optional columns leave, no scrolling sideways; the wide window has all of them again",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func ownWidthsInNarrowWindowsLoseColumnsBeforeTheyScroll(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            let first = visualEdges(tv)
            try await user.holdMouse(on: headerSpot(in: tv, xInHeader: first[2].maxX, user: user))
            await user.dragPointer(by: CGVector(dx: -14, dy: 0), steps: 4)
            await user.letGo()
            let own = visualEdges(tv)
            var counts: [Int] = []
            for width in [1280, 1100, 1000, 960] as [CGFloat] {
                await setWindowWidth(user, width: width)
                let shown = visualEdges(tv)
                expectFewerColumnsInsteadOfScrolling(tv, shown, all: own, context: "\(language.rawValue) \(Int(width))")
                counts.append(shown.count)
            }
            #expect(counts == counts.sorted(by: >), "a narrower window shows no more columns: \(counts)")
            await setWindowWidth(user, width: 1440)
            expectEdgesUnchanged(visualEdges(tv), expected: own, tolerance: 0.1, context: "\(language.rawValue) back at 1440")
        }
    }

    @Test("8: In a narrow window a drag neither brings a column nor takes one, and nothing jumps at its end", arguments: [960, 1000, 1100] as [CGFloat])
    func aDragInANarrowWindowChangesNoColumn(width: CGFloat) async throws {
        try await AppUser.opensKeel(width: width, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            for (idx, dx) in [(1, -10), (0, 24), (2, 12), (0, -40)] as [(Int, CGFloat)] {
                let before = visualEdges(tv)
                try await user.holdMouse(on: headerSpot(in: tv, xInHeader: before[idx].maxX, user: user))
                await user.dragPointer(by: CGVector(dx: dx, dy: 0), steps: 4)
                let held = visualEdges(tv)
                await user.letGo()
                #expect(held.map(\.column) == before.map(\.column))
                expectEdgesUnchanged(visualEdges(tv), expected: held, tolerance: 0.1, context: "\(Int(width)) col \(idx) by \(dx)")
            }
        }
    }
}
