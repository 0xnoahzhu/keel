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

/// A195 Fourth Round: "A figure that grows is never cut."
/// Reproduces and verifies live-price growth (+1, +2, +4 chars) across 1440 / 960 / 960 docked, EN & ZH,
/// all four tabs (Positions, Orders, Filled, Cancelled), rows / subtotals / total footer, and user custom
/// columns & widths; one-way monotonic growth on live price ticks (never shrinking back on pullback);
/// A166 guard when a price relayout shifts content under a resting pointer; and 6-digit P&L `a195d-*` pictures.
@Suite("Using the app: A195 round 4 growing figures never cut", .serialized)
@MainActor
struct UsingOptionRowMarkA195DTests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func pointInWindow(from view: NSView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = view.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func setLayout(_ user: AppUser, width: CGFloat, height: CGFloat, sidebar: Bool, docked: Bool) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if !docked && user.store.overlays.isPeekOpen {
            user.store.closePeek()
            _ = await user.waits { !user.store.overlays.isPeekOpen }
        }
        if user.store.isSidebarVisible != sidebar {
            await user.store.setSidebarVisible(sidebar)
        }
        if docked {
            if !user.store.overlays.isPeekOpen {
                user.store.openPeek()
                _ = await user.waits { user.store.overlays.isPeekOpen }
            }
            if user.store.overlays.isPeekFloating {
                user.store.dockPeekHome()
            }
        }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func recordDrawn(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    private func recordRowCanvasDrawn(in table: PortfolioCanvasNSTableView, row: Int) -> [DrawnText] {
        let rowRect = table.rect(ofRow: row)
        guard rowRect.width > 0, rowRect.height > 0 else { return [] }
        let wasChips = table.orderChipsOverlay.isHidden
        let wasBtns = table.rowActionsOverlay.isHidden
        table.orderChipsOverlay.isHidden = true
        table.rowActionsOverlay.isHidden = true
        defer {
            table.orderChipsOverlay.isHidden = wasChips
            table.rowActionsOverlay.isHidden = wasBtns
        }
        DrawnTextRecorder.start()
        if let rep = table.bitmapImageRepForCachingDisplay(in: rowRect) {
            table.cacheDisplay(in: rowRect, to: rep)
        }
        return DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
    }

    private func inkedRect(for text: DrawnText, in table: PortfolioCanvasNSTableView) -> CGRect {
        let drawnW = min(text.frame.width, text.neededSize.width)
        let drawnH = min(text.frame.height, max(12, text.neededSize.height))
        let y = text.frame.midY - drawnH * 0.5
        let symMaxX = table.numberOfColumns > 0 ? table.rect(ofColumn: 0).maxX : 0
        if symMaxX > 0 && text.frame.minX >= symMaxX - 2 {
            return CGRect(x: text.frame.maxX - drawnW, y: y, width: drawnW, height: drawnH)
        }
        return CGRect(x: text.frame.minX, y: y, width: drawnW, height: drawnH)
    }

    private func pushMarketPrice(_ user: AppUser, contract: Contract, price: Double) async {
        await user.broker.setPriceOverride(price, for: contract)
        await user.marketMovesOnce()
        user.controller.syncFromStore()
        await user.settle()
    }

    private func buyTSLASharesForSubtotal(_ user: AppUser, price: Double) async throws {
        let accountId = try #require(user.store.shownAccount)
        let tsla = try #require(user.store.equityOrIndexContract(forSymbol: "TSLA"))
        await user.broker.setPriceOverride(price, for: tsla)
        let req = BrokerOrderRequest(
            accountId: accountId,
            contract: tsla,
            side: .buy,
            orderType: "MKT",
            quantity: 100,
            tif: .day,
            tradingHours: .regular
        )
        _ = try await user.broker.placeOrder(req)
        await user.marketMovesOnce()
        await user.marketMovesOnce()
        user.controller.syncFromStore()
        await user.settle()
    }

    private func assertNoCutOrOverlap(
        in tv: PortfolioTableView,
        tab: PortfolioTabId,
        checkRightEdge: Bool,
        context: String
    ) {
        let canvas: PortfolioCanvasNSTableView
        switch tab {
        case .positions: canvas = tv.positionsTableView
        case .orders: canvas = tv.ordersTableView
        case .filled: canvas = tv.filledTableView
        case .cancelled: canvas = tv.cancelledTableView
        }
        let min11PtFigH = KeelTypography.measureSingleLine("0", font: KeelTypography.figures(ofSize: 11)).height
        let min11PtSysH = KeelTypography.measureSingleLine("0", font: KeelTypography.systemFont(ofSize: 11, weight: .regular)).height
        let minAllowedTextH = min(min11PtFigH, min11PtSysH) - 0.5

        let viewportW = canvas.enclosingScrollView?.contentSize.width ?? canvas.bounds.width
        let pillMaxX = viewportW - 4
        if checkRightEdge {
            #expect(canvas.bounds.width <= viewportW + 0.5, "\(context): table widened past viewport (\(canvas.bounds.width) > \(viewportW))")
            if tab == .positions {
                #expect(tv.lastPositionTrackMaxX <= pillMaxX + 0.5, "\(context): last track \(tv.lastPositionTrackMaxX) > pillMaxX \(pillMaxX)")
            }
        }

        if let header = tv.subviews.first(where: { $0 is PortfolioStickyHeaderView }) {
            for h in recordDrawn(in: header) {
                #expect(!h.isCutOff, "\(context) header: cut off '\(h.text)' needs=\(h.neededSize) avail=\(h.availableSize)")
                #expect(h.neededSize.height >= minAllowedTextH, "\(context) header: font < 11pt '\(h.text)' h=\(h.neededSize.height)")
                if checkRightEdge {
                    #expect(h.frame.maxX <= pillMaxX - 3.5, "\(context) header: '\(h.text)' too close to right edge (\(h.frame.maxX) vs \(pillMaxX))")
                }
            }
        }

        let rowCount = canvas.numberOfRows
        for rIdx in 0..<rowCount {
            canvas.scrollRowToVisible(rIdx)
            let drawn = recordRowCanvasDrawn(in: canvas, row: rIdx)
            let inked = drawn.map { ($0, inkedRect(for: $0, in: canvas)) }
            for (t, r) in inked {
                #expect(!t.isCutOff, "\(context) row \(rIdx): cut off '\(t.text)' needs=\(t.neededSize) avail=\(t.availableSize)")
                #expect(t.neededSize.height >= minAllowedTextH, "\(context) row \(rIdx): font < 11pt '\(t.text)' h=\(t.neededSize.height)")
                if checkRightEdge {
                    #expect(r.maxX <= pillMaxX - 3.5, "\(context) row \(rIdx): '\(t.text)' touches right edge (\(r.maxX) vs \(pillMaxX))")
                }
            }
            for i in 0..<inked.count {
                for j in (i + 1)..<inked.count {
                    let inter = inked[i].1.intersection(inked[j].1)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx): overlap '\(inked[i].0.text)' vs '\(inked[j].0.text)'")
                }
            }
        }

        // Total footer on Positions (`PortfolioStickyFooterView`)
        if tab == .positions, let footer = tv.subviews.first(where: { $0 is PortfolioStickyFooterView }), !footer.isHidden {
            let fDrawn = recordDrawn(in: footer)
            let fInked = fDrawn.map { ($0, CGRect(x: $0.frame.maxX - min($0.frame.width, $0.neededSize.width), y: $0.frame.minY, width: min($0.frame.width, $0.neededSize.width), height: $0.frame.height)) }
            for t in fDrawn {
                #expect(!t.isCutOff, "\(context) footer: cut off '\(t.text)' needs=\(t.neededSize) avail=\(t.availableSize)")
                #expect(t.neededSize.height >= minAllowedTextH, "\(context) footer: font < 11pt '\(t.text)' h=\(t.neededSize.height)")
            }
            let sumItems = fInked.filter { $0.0.frame.minX > (canvas.numberOfColumns > 0 ? canvas.rect(ofColumn: 0).maxX - 4 : 100) }
            for i in 0..<sumItems.count {
                for j in (i + 1)..<sumItems.count {
                    let inter = sumItems[i].1.intersection(sumItems[j].1)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) footer: sums overlap '\(sumItems[i].0.text)' vs '\(sumItems[j].0.text)'")
                }
            }
        }
    }

    // MARK: - 1. Reproduce & verify growing figures (+1, +2, +4 chars) across 1440 / 960 / 960 docked, EN & ZH, all 4 tabs, default & user columns

    @Test("1: Figures gaining +1, +2, and +4 chars via real simulated prices across 1440, 960, and 960 docked (EN & ZH) in Positions, Orders, Filled, Cancelled, subtotals, total, and custom columns are never cut or overlapping")
    func growingFiguresAcrossSizesTabsAndCustomColumns() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                // Create a genuine TSLA stock + option group with a live `TSLA subtotal` row inside SimulatedBroker.
                try await buyTSLASharesForSubtotal(user, price: 346.77)

                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let tsla = try #require(user.store.equityOrIndexContract(forSymbol: "TSLA"))
                let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))

                let layouts: [(tag: String, w: CGFloat, h: CGFloat, sidebar: Bool, docked: Bool)] = [
                    ("1440", 1440, 900, true, false),
                    ("960", 960, 868, true, false),
                    ("960-dock", 960, 868, false, true),
                ]

                for l in layouts {
                    // Reset modest real prices BEFORE laying out this width so columns start tight!
                    await user.broker.setPriceOverride(184.35, for: nvda)
                    await user.broker.setPriceOverride(98.50, for: msft)
                    await user.broker.setPriceOverride(346.77, for: tsla)
                    await user.broker.setPriceOverride(221.26, for: aapl)
                    await user.marketMovesOnce()
                    user.store.selectPortfolioTab(.positions)
                    await setLayout(user, width: l.w, height: l.h, sidebar: l.sidebar, docked: l.docked)
                    user.store.setSelection(.position(id: "NVDA"))
                    await user.settle()

                    // +1 char: MSFT Last 98.50 -> 102.50 (+1ch); NVDA Day/Unrl cross 10k (+1ch); TSLA subtotal +1ch
                    await user.broker.setPriceOverride(102.50, for: msft)
                    await user.broker.setPriceOverride(205.50, for: nvda)
                    await user.broker.setPriceOverride(365.00, for: tsla)
                    await user.marketMovesOnce()
                    user.controller.syncFromStore()
                    await user.settle()
                    assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: l.docked || l.w == 960, context: "\(language) \(l.tag) pos +1ch")

                    // +2 chars: NVDA Last 184.35 -> 1,084.35 (+2ch; Day/Unrl/Value/total jump +2/+3ch); TSLA -> 1,250.00 (subtotal +2ch)
                    await user.broker.setPriceOverride(1_084.35, for: nvda)
                    await user.broker.setPriceOverride(1_250.00, for: tsla)
                    await user.marketMovesOnce()
                    user.controller.syncFromStore()
                    await user.settle()
                    assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: l.docked || l.w == 960, context: "\(language) \(l.tag) pos +2ch")

                    // +4 chars: NVDA Last -> 12,345.67, MSFT -> 123,456.78, TSLA -> 12,345.67 (7-digit P&L, 8-digit Value, subtotal & total!)
                    await user.broker.setPriceOverride(12_345.67, for: nvda)
                    await user.broker.setPriceOverride(123_456.78, for: msft)
                    await user.broker.setPriceOverride(12_345.67, for: tsla)
                    await user.marketMovesOnce()
                    user.controller.syncFromStore()
                    await user.settle()
                    assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: l.docked || l.w == 960, context: "\(language) \(l.tag) pos +4ch")

                    // 4-decimal Last price alignment (sub-penny quote arriving on live tick)
                    user.broker.publishForTests([.quoteUpdated(contractId: msft.id, quote: Quote(
                        symbol: msft.symbol, last: 0.4567, bid: 0.4566, ask: 0.4568, previousClose: 450.0,
                        isHalted: false, feedKind: .live, lastTradeTimestamp: user.clock.now
                    ))])
                    await user.store.flushBrokerEvents(cycles: 2)
                    user.controller.syncFromStore()
                    await user.settle()
                    assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: l.docked || l.w == 960, context: "\(language) \(l.tag) pos 4dec")

                    // Orders tab: AAPL drops from 221.26 to 0.50 (stays below Sell LMT 238, so o3 stays working and distance jumps to 47,500.0% above last!)
                    user.store.selectPortfolioTab(.orders)
                    await user.settle()
                    await pushMarketPrice(user, contract: aapl, price: 221.26)
                    await pushMarketPrice(user, contract: aapl, price: 0.50)
                    assertNoCutOrOverlap(in: tv, tab: .orders, checkRightEdge: false, context: "\(language) \(l.tag) orders extreme dist")
                    await pushMarketPrice(user, contract: aapl, price: 221.26)

                    // Filled & Cancelled tabs: live simulated quotes do not cut or shift anything
                    for tab in [PortfolioTabId.filled, .cancelled] {
                        user.store.selectPortfolioTab(tab)
                        await user.settle()
                        await pushMarketPrice(user, contract: nvda, price: 12_345.67)
                        assertNoCutOrOverlap(in: tv, tab: tab, checkRightEdge: false, context: "\(language) \(l.tag) \(tab)")
                    }
                }

                // User's own columns & custom widths at 1440, 960, and 960 docked (hide Earnings so hasDefaultColumns == false;
                // keep Value & Diluted cost visible; widen Symbol by 20 pt so customWidths is non-empty).
                user.store.selectPortfolioTab(.positions)
                await user.broker.setPriceOverride(184.35, for: nvda)
                await user.broker.setPriceOverride(98.50, for: msft)
                await user.broker.setPriceOverride(346.77, for: tsla)
                await user.marketMovesOnce()
                await user.store.setPortfolioColumnVisible(.earnings, isVisible: false)
                await user.store.setPortfolioColumnVisible(.marketValue, isVisible: true)
                await user.store.setPortfolioColumnVisible(.dilutedCost, isVisible: true)
                user.store.beginPortfolioColumnResize(column: .symbol, startX: 100)
                user.store.updatePortfolioColumnResize(currentX: 120)
                await user.store.endPortfolioColumnResize(cancelled: false)

                for l in layouts {
                    await user.broker.setPriceOverride(184.35, for: nvda)
                    await user.broker.setPriceOverride(98.50, for: msft)
                    await user.broker.setPriceOverride(346.77, for: tsla)
                    await user.marketMovesOnce()
                    await setLayout(user, width: l.w, height: l.h, sidebar: l.sidebar, docked: l.docked)
                    await user.broker.setPriceOverride(12_345.67, for: nvda)
                    await user.broker.setPriceOverride(123_456.78, for: msft)
                    await user.broker.setPriceOverride(12_345.67, for: tsla)
                    await user.marketMovesOnce()
                    user.controller.syncFromStore()
                    await user.settle()
                    assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: false, context: "\(language) \(l.tag) custom cols +4ch")
                }

                await user.broker.clearPriceOverrides()
                await user.store.resetAllPortfolioColumns()
                await user.settle()
            }
        }
    }

    /// A217: a bar that always shows takes a strip of the table, and the names are cut last.
    @Test("1b: The same amounts with bars that always show, beside the docked preview at 960 and 1000: no name is cut", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func widestAmountsBesideWideBars(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user)
            try await buyTSLASharesForSubtotal(user, price: 346.77)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
            let tsla = try #require(user.store.equityOrIndexContract(forSymbol: "TSLA"))
            for width in [960.0, 1_000] {
                for (contract, price) in [(nvda, 184.35), (msft, 98.5), (tsla, 346.77)] { await user.broker.setPriceOverride(price, for: contract) }
                await user.marketMovesOnce()
                user.store.selectPortfolioTab(.positions)
                await setLayout(user, width: width, height: 868, sidebar: false, docked: true)
                user.store.setSelection(.position(id: "NVDA"))
                await user.showsScrollBarsAlways()
                for (contract, price) in [(nvda, 12_345.67), (msft, 123_456.78), (tsla, 12_345.67)] { await user.broker.setPriceOverride(price, for: contract) }
                await user.marketMovesOnce()
                user.controller.syncFromStore()
                await user.settle()
                assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: true, context: "\(language) \(width) wide bars")
                if let place = ProcessInfo.processInfo.environment["KEEL_A217_PICTURES"] {
                    let root = try #require(user.window.contentView)
                    _ = try OffscreenRenderer.renderLightAndDark(
                        view: root, size: root.bounds.size, scale: 2.0, to: URL(fileURLWithPath: place), name: "a217-positions-\(Int(width))-\(language.rawValue)"
                    )
                }
            }
            await user.broker.clearPriceOverrides()
        }
    }

    /// A217: the buttons of the chosen row stand under its name or behind the figures, never on the name and never in its place.
    @Test("1c: The chosen row beside the docked preview shows its whole name, clear of its buttons, with usual and with very large amounts", arguments: [AppLanguageChoice.english, .simplifiedChinese], [960.0, 1_000])
    func nameOfTheChosenRowIsClearOfItsButtons(language: AppLanguageChoice, width: Double) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView
            try await buyTSLASharesForSubtotal(user, price: 346.77)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
            let tsla = try #require(user.store.equityOrIndexContract(forSymbol: "TSLA"))
            let usual = [(nvda, 184.35), (msft, 451.55), (tsla, 346.77)], large = [(nvda, 12_345.67), (msft, 123_456.78), (tsla, 12_345.67)]
            for (amounts, prices) in [("usual", usual), ("large", large)] {
                for (contract, price) in usual { await user.broker.setPriceOverride(price, for: contract) }
                await user.marketMovesOnce()
                user.store.selectPortfolioTab(.positions)
                await setLayout(user, width: width, height: 868, sidebar: false, docked: true)
                await user.showsScrollBarsAlways()
                for (contract, price) in prices { await user.broker.setPriceOverride(price, for: contract) }
                await user.marketMovesOnce()
                user.controller.syncFromStore()
                await user.settle()
                let option = try #require(user.store.effectivePositions.first { $0.contract.option != nil })
                for (name, id) in [("stop", "NVDA"), ("option", option.id), ("stock", "MSFT")] {
                    let context = "\(language.rawValue) \(Int(width)) \(amounts) \(name)"
                    // From the top of the list, and no further down than the row needs to be seen and clicked.
                    canvas.scroll(.zero)
                    let place = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex {
                        $0.kind == .position && (name == "option" ? $0.symbolTitle.contains("340") : $0.symbolTitle.hasPrefix(id))
                    }, "\(context): no such row")
                    canvas.scrollRowToVisible(place)
                    user.store.setSelection(.position(id: id))
                    await user.settle()
                    let index = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.isSelected }, "\(context): nothing is chosen")
                    let row = canvas.rect(ofRow: index), seen = canvas.visibleRect
                    #expect(seen.minY <= row.minY + 0.5 && row.maxY <= seen.maxY + 0.5, "\(context): the row \(row) is not whole in \(seen)")
                    // Hover the exposed left end of the row to reveal its 4 in-row hover buttons (`A225 FINAL`).
                    let hoverPt = pointInWindow(from: canvas, point: CGPoint(x: row.minX + 20, y: row.minY + 18), user: user)
                    try await user.hover(over: .at(hoverPt.x, hoverPt.y))
                    // The name begins with the symbol and is the first text of its row.
                    let title = try #require(recordRowCanvasDrawn(in: canvas, row: index).min { $0.frame.minX < $1.frame.minX }, "\(context): the row has no text")
                    #expect(title.text.hasPrefix(name == "option" ? "TSLA" : id) && !title.isCutOff, "\(context): \(title.text)")
                    let ink = inkedRect(for: title, in: canvas), overlay = canvas.rowActionsOverlay
                    #expect(row.contains(ink), "\(context): the name \(ink) is not in its row \(row)")
                    let buttons = overlay.bodiesById.values.map { canvas.convert($0.bounds, from: $0) }
                    #expect(!overlay.isHidden && buttons.count == 4, "\(context): \(buttons.count) buttons")
                    for button in buttons {
                        #expect(!button.intersects(ink), "\(context): a button \(button) stands on the name \(ink)")
                        #expect(row.contains(button) && button.minX >= seen.minX, "\(context): a button \(button) is not in its row \(row)")
                    }
                    if let folder = ProcessInfo.processInfo.environment["KEEL_A217_PICTURES"] {
                        let root = try #require(user.window.contentView)
                        _ = try OffscreenRenderer.renderLightAndDark(
                            view: root, size: root.bounds.size, scale: 2.0, to: URL(fileURLWithPath: folder),
                            name: "a217-chosen-\(Int(width))-\(amounts)-\(name)-\(language.rawValue)"
                        )
                    }
                }
            }
            await user.broker.clearPriceOverrides()
        }
    }

    // MARK: - 2. Monotonic growth on price ticks: grows once, never shrinks back on oscillation, fits-in-place changes nothing

    @Test("2: Column widths grow immediately when a price exceeds them, never shrink back or tremble on pullback, reset only on structural change, and leave fitting ticks untouched")
    func monotonicGrowthNeverShrinksOnPricePullback() async throws {
        try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))

            await user.broker.setPriceOverride(184.35, for: nvda)
            await user.broker.setPriceOverride(98.50, for: msft)
            await user.marketMovesOnce()
            await setLayout(user, width: 960, height: 868, sidebar: false, docked: true)
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()

            // A. Fitting tick changes NO width and NO height and stays on cell-only fast path.
            let widthsInit = posTV.tableColumns.map(\.width)
            let heightsInit = (0..<posTV.numberOfRows).map { posTV.rect(ofRow: $0).height }
            await pushMarketPrice(user, contract: msft, price: 98.65)
            #expect(posTV.tableColumns.map(\.width) == widthsInit, "Fitting price must not change column widths")
            #expect((0..<posTV.numberOfRows).map { posTV.rect(ofRow: $0).height } == heightsInit, "Fitting price must not change row heights")
            #expect(tv.placesDrawnAgain != nil, "Fitting price must take cell-only redraw fast path")

            // B. Huge jump (+4 chars, 6-digit P&L) widens Last/Unrl immediately before draw (nothing cut, right edge clean).
            await pushMarketPrice(user, contract: nvda, price: 12_345.67)
            let widthsPeak = posTV.tableColumns.map(\.width)
            #expect(widthsPeak != widthsInit, "6-digit P&L / 5-digit price must trigger one layout growth")
            assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: true, context: "docked peak")

            // C. Pull back and oscillate across a thousand 10 times: widths MUST NEVER shrink back or tremble!
            for i in 0..<10 {
                let px = (i % 2 == 0) ? 184.35 : 1_084.35
                await pushMarketPrice(user, contract: nvda, price: px)
                #expect(posTV.tableColumns.map(\.width) == widthsPeak, "Tick \(i): column widths must never shrink or tremble on price pullback")
            }

            // D. Structural change (window resize out and back) resets high-water marks cleanly.
            await pushMarketPrice(user, contract: nvda, price: 184.35)
            await setLayout(user, width: 1440, height: 900, sidebar: true, docked: false)
            await setLayout(user, width: 960, height: 868, sidebar: false, docked: true)
            let widthsReset = posTV.tableColumns.map(\.width)
            #expect(widthsReset == widthsInit, "Window change must reset price high-water widths back to \(widthsInit), got \(widthsReset)")
        }
    }

    // MARK: - 3. A166 guard arms if a price-driven relayout moves content under a resting pointer

    @Test("3: If a growing price causes a new layout that shifts a row or control under a resting pointer, A166 guard arms for 0.6s")
    func priceRelayoutArmsA166GuardWhenRowMovesUnderPointer() async throws {
        try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)

            // Put two same-strike NVDA options at the top + NVDA stock; at docked 960 with modest prices,
            // NVDA 12/11 & 12/18 fit Form 2 on line 1 (36 pt unselected). When NVDA jumps to 12,345.67,
            // Last & Unrl widen from Symbol's room, pushing duplicate-strike NVDA dates onto line 2 (66 pt),
            // shifting lower rows down under the resting pointer!
            let nvda11 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: 961_111)
            let nvda18 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 170, right: .call, conId: 961_118)
            let extra = [
                try Position(id: nvda11.id, accountId: accountId, contract: nvda11, quantity: 10, averagePrice: 15.0, marketPrice: 15.0, previousClose: 15.0, dayPnL: 0, unrealizedPnL: 0),
                try Position(id: nvda18.id, accountId: accountId, contract: nvda18, quantity: 10, averagePrice: 16.0, marketPrice: 16.0, previousClose: 16.0, dayPnL: 0, unrealizedPnL: 0),
            ]
            user.broker.publishForTests([.positionsUpdated(accountId: accountId, positions: user.store.effectivePositions + extra)])
            await user.store.flushBrokerEvents()
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            await pushMarketPrice(user, contract: nvda, price: 184.35)
            await setLayout(user, width: 960, height: 868, sidebar: false, docked: true)

            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "AAPL" })
            user.store.setSelection(.position(id: "AAPL"))
            await user.settle()
            posTV.scrollRowToVisible(aaplIdx)
            user.clock.advance(by: .milliseconds(650))

            // Rest pointer over AAPL's row before price spike.
            let aaplRectBefore = posTV.rect(ofRow: aaplIdx)
            let restPt = pointInWindow(from: posTV, point: CGPoint(x: aaplRectBefore.maxX - 30, y: aaplRectBefore.midY), user: user)
            try await user.hover(over: .at(restPt.x, restPt.y))
            let topBefore = aaplRectBefore.minY
            #expect(!tv.isControlPressGuarded, "Guard must be quiet before price spike")

            // Spike NVDA price so Symbol widens/re-lays out cleanly; if any row shifts under the resting pointer, A166 guard arms for 0.6s.
            await pushMarketPrice(user, contract: nvda, price: 12_345.67)
            let aaplRectAfter = posTV.rect(ofRow: aaplIdx)
            if abs(aaplRectAfter.minY - topBefore) > 0.5 {
                #expect(tv.isControlPressGuarded, "Price relayout moving row under resting pointer must arm A166 0.6s guard")
                user.clock.advance(by: .milliseconds(610))
                #expect(!tv.isControlPressGuarded, "Guard must clear after 0.6s")
            }
            assertNoCutOrOverlap(in: tv, tab: .positions, checkRightEdge: true, context: "A166 price relayout")
        }
    }

    // MARK: - 4. Two pictures `a195d-*` (6-digit P&L, docked, EN & ZH, dark & light)

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    @Test("4: Capture a195d-* pictures showing a 6-digit P&L docked in English and Chinese (dark & light)")
    func captureA195DPictures() async throws {
        let outDir = picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let size = CGSize(width: 960, height: 868)
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let langTag = language == .english ? "en" : "zh"
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                await setLayout(user, width: 960, height: 868, sidebar: false, docked: true)
                user.store.setSelection(.position(id: "NVDA"))
                await user.settle()

                // Grow NVDA to a 6-digit unrealized P&L (`+123,456.00` via 600 shares at 381.96 over 176.20 avg cost -> +123,456.00!)
                await pushMarketPrice(user, contract: nvda, price: 381.96)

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
                    try data.write(to: outDir.appendingPathComponent("a195d-960-dock-\(langTag)-\(theme.rawValue).png"))
                }
            }
        }
    }
}
