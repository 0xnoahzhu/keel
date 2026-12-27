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

/// A199: Orders, Cancelled, and Filled keep their buttons inline in the row in wide windows (1280, 1440, 1700),
/// using pre-A165 `fitted` column give-way order (`Distance` -> two-line `Order` -> `TIF`+`Hours` on Orders;
/// `TIF` -> two-line `Order` on Cancelled with `Reason >= 160` and full-reason tooltip; actual Replay width on Filled),
/// falling back to A165 second-line buttons only when a button would otherwise cover text or beside a docked preview.
@Suite("Using the app: A199 wide Orders, Cancelled, and Filled inline row buttons", .serialized)
@MainActor
struct UsingPortfolioWideButtonsA199Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func pointInWindow(from view: NSView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = view.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func overlayButtonFrames(in tv: PortfolioCanvasNSTableView, row: Int) -> [CGRect] {
        let rowRect = tv.rect(ofRow: row)
        return tv.rowActionsOverlay.bodiesById.values
            .filter { !$0.isHidden }
            .map { tv.convert($0.bounds, from: $0) }
            .filter { $0.intersects(rowRect) }
    }

    private func recordRowDrawn(in tv: PortfolioCanvasNSTableView, row: Int) -> [DrawnText] {
        let rowRect = tv.rect(ofRow: row)
        guard rowRect.width > 0, rowRect.height > 0 else { return [] }
        let wasBtns = tv.rowActionsOverlay.isHidden
        tv.rowActionsOverlay.isHidden = true
        defer { tv.rowActionsOverlay.isHidden = wasBtns }
        DrawnTextRecorder.start()
        if let rep = tv.bitmapImageRepForCachingDisplay(in: rowRect) {
            tv.cacheDisplay(in: rowRect, to: rep)
        }
        return DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
    }

    private func assertButtonsDoNotCoverText(in tv: PortfolioCanvasNSTableView, row: Int, context: String) {
        let btns = overlayButtonFrames(in: tv, row: row)
        #expect(!btns.isEmpty, "\(context): expected inline row buttons")
        let texts = recordRowDrawn(in: tv, row: row)
        for btn in btns {
            for t in texts {
                let drawnW = min(t.frame.width, t.neededSize.width)
                let symMaxX = tv.numberOfColumns > 0 ? tv.rect(ofColumn: 0).maxX : 0
                let inked: CGRect
                if symMaxX > 0 && t.frame.minX >= symMaxX - 2 && t.text.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." || $0 == "+" || $0 == "\u{2212}" || $0 == "-" }) {
                    inked = CGRect(x: t.frame.maxX - drawnW, y: t.frame.minY, width: drawnW, height: t.frame.height)
                } else {
                    inked = CGRect(x: t.frame.minX, y: t.frame.minY, width: drawnW, height: t.frame.height)
                }
                let inter = btn.intersection(inked)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): button \(btn) covers '\(t.text)' (\(inked))")
            }
        }
    }

    @Test("1: Wide Orders with long option, Outside Keel, and Halted keeps buttons inline on hover without moving rows, keeps TIF & Hours, and covers no text")
    func wideOrdersKeepsInlineButtonsAndTimes() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let accountId = try #require(user.store.shownAccount)
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
                let nvdaOpt = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 192.5, right: .call, conId: 993_192)

                let optOrd = try Order(
                    id: "a199-t1-opt", orderId: 4_195, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: nvdaOpt, side: .sell, orderType: "LMT",
                    totalQuantity: 3, limitPrice: 9.60, tif: .gtc, status: .submitted
                )
                let outsideOrd = try Order(
                    id: "a199-t1-out", orderId: 0, clientId: 0,
                    accountId: accountId, contract: msft, side: .sell, orderType: "LMT",
                    totalQuantity: 40, limitPrice: 474.15, tif: .gtc, status: .submitted
                )
                await user.broker.say([
                    .ordersSnapshot(accountId: accountId, open: user.store.effectiveOpenOrders + [optOrd, outsideOrd], completed: user.store.liveCompletedOrders),
                    .quoteUpdated(contractId: aapl.id, quote: Quote(
                        symbol: aapl.symbol, last: 221.26, bid: 221.25, ask: 221.27, previousClose: 223.40,
                        isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
                    )),
                ])
                await user.store.flushBrokerEvents()
                user.store.selectPortfolioTab(.orders)
                await user.settle()

                for w in [CGFloat(1280), 1440, 1700] {
                    user.window.setContentSize(CGSize(width: w, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: 900)
                    user.store.setSelection(nil)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let ordTV = tv.ordersTableView
                    let ctx = "\(language) orders w=\(Int(w))"
                    #expect(!tv.ordersActionsHaveOwnLine, "\(ctx): wide Orders must keep buttons inline")

                    let trackIds = tv.ordersTrackWidths.map(\.id)
                    #expect(trackIds.contains("tif") && trackIds.contains("hrs"), "\(ctx): TIF & Hours must stay, got \(trackIds)")

                    let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                    let metaIdx = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.underlyingSymbol == "META" }) + cap
                    let rectBefore = ordTV.rect(ofRow: metaIdx)
                    #expect(abs(rectBefore.height - 36) <= 0.5, "\(ctx): row must be 36 pt before hover")

                    let hoverPt = pointInWindow(from: ordTV, point: CGPoint(x: rectBefore.minX + 60, y: rectBefore.midY), user: user)
                    try await user.hover(over: .at(hoverPt.x, hoverPt.y))
                    let rectAfter = ordTV.rect(ofRow: metaIdx)
                    #expect(rectAfter == rectBefore, "\(ctx): hovering must not move or resize META row")
                    #expect(overlayButtonFrames(in: ordTV, row: metaIdx).count == 3, "\(ctx): hovering META must show 3 inline buttons")
                    assertButtonsDoNotCoverText(in: ordTV, row: metaIdx, context: ctx)
                }
            }
        }
    }

    private func workingRowTableIndex(in tv: PortfolioTableView, offset: Int) -> Int {
        (tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0) + offset
    }

    private func doneRowTableIndex(in tv: PortfolioTableView, offset: Int) -> Int {
        let tab = tv.portfolioViewModel.ordersTab
        let workingSlots = tab.workingRows.isEmpty ? 1 : ((tab.caption != nil ? 1 : 0) + tab.workingRows.count)
        return workingSlots + 1 + offset
    }

    @Test("1b: Wide TRAIL LIMIT keeps TIF & Hours and inline buttons at 1280/1440/1700 without covering Done today Time (ET)")
    func wideTrailLimitPreservesTimesAndProtectsDoneTodayTime() async throws {
        let widths: [CGFloat] = [1280, 1440, 1700]
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                _ = try await user.store.placeOrder(BrokerOrderRequest(
                    contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100,
                    auxPrice: 2.35, trailStopPrice: 170.05, limitPriceOffset: 0.15, tif: .gtc
                ))
                await user.store.flushBrokerEvents()
                user.store.selectPortfolioTab(.orders)
                await user.settle()

                for w in widths {
                    user.window.setContentSize(CGSize(width: w, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: 900)
                    user.store.setSelection(nil)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let ordTV = tv.ordersTableView
                    let ctx = "\(language) TRAIL LIMIT w=\(Int(w))"
                    let trackIds = tv.ordersTrackWidths.map(\.id)
                    #expect(trackIds.contains("tif") && trackIds.contains("hrs"), "\(ctx): TIF & Hours must stay, got \(trackIds)")
                    #expect(!tv.ordersActionsHaveOwnLine, "\(ctx): wide TRAIL LIMIT must keep working buttons inline")

                    let metaOffset = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.underlyingSymbol == "META" })
                    let metaIdx = workingRowTableIndex(in: tv, offset: metaOffset)
                    let rectBefore = ordTV.rect(ofRow: metaIdx)
                    #expect(abs(rectBefore.height - 36) <= 0.5, "\(ctx): working row must be 36 pt")
                    let hoverPt = pointInWindow(from: ordTV, point: CGPoint(x: rectBefore.minX + 60, y: rectBefore.midY), user: user)
                    try await user.hover(over: .at(hoverPt.x, hoverPt.y))
                    #expect(ordTV.rect(ofRow: metaIdx) == rectBefore, "\(ctx): hovering must not move META row")
                    #expect(overlayButtonFrames(in: ordTV, row: metaIdx).count == 3, "\(ctx): hovering META must show 3 inline buttons")
                    assertButtonsDoNotCoverText(in: ordTV, row: metaIdx, context: ctx)

                    if let doneOffset = tv.portfolioViewModel.ordersTab.doneTodayRows.firstIndex(where: { $0.happenedAt != nil }) {
                        let doneIdx = doneRowTableIndex(in: tv, offset: doneOffset)
                        let doneRectBefore = ordTV.rect(ofRow: doneIdx)
                        #expect(abs(doneRectBefore.height - 36) <= 0.5, "\(ctx): done row must be 36 pt")
                        let donePt = pointInWindow(from: ordTV, point: CGPoint(x: doneRectBefore.minX + 60, y: doneRectBefore.midY), user: user)
                        try await user.hover(over: .at(donePt.x, donePt.y))
                        #expect(ordTV.rect(ofRow: doneIdx) == doneRectBefore, "\(ctx): hovering done row must not move it")
                        assertButtonsDoNotCoverText(in: ordTV, row: doneIdx, context: "\(ctx) done")
                    }
                }
            }
        }
    }

    private func assertNotTruncated(_ texts: [DrawnText], matching predicate: (DrawnText) -> Bool, context: String) {
        let matched = texts.filter(predicate)
        #expect(!matched.isEmpty, "\(context): expected matching drawn text")
        for t in matched {
            #expect(!t.text.hasSuffix("\u{2026}"), "\(context): '\(t.text)' must not be truncated")
            #expect(t.neededSize.width <= t.frame.width + 0.75, "\(context): '\(t.text)' needed \(t.neededSize.width) > frame \(t.frame.width)")
        }
    }

    @Test("3: Wide Orders at 1280/1440/1700 (sidebar shown) with TRAIL LIMIT, long option, Outside Keel, Halted, and all Done today kinds keeps buttons inline with no overlap and nothing cut")
    func wideOrdersAllKindsKeepInlineButtonsAndNoOverlap() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let accountId = try #require(user.store.shownAccount)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let googlLong = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 995_234)

                _ = try await user.store.placeOrder(BrokerOrderRequest(
                    contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100,
                    auxPrice: 2.35, trailStopPrice: 170.05, limitPriceOffset: 0.15, tif: .gtc
                ))
                await user.store.flushBrokerEvents()

                let googlOrd = try Order(
                    id: "a199r2-googl-opt", orderId: 4_501, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: googlLong, side: .sell, orderType: "LMT",
                    totalQuantity: 5, limitPrice: 22.50, tif: .gtc, status: .submitted
                )
                let outsideOrd = try Order(
                    id: "a199r2-msft-outside", orderId: 0, clientId: 0,
                    accountId: accountId, contract: msft, side: .sell, orderType: "LMT",
                    totalQuantity: 40, limitPrice: 474.15, tif: .gtc, status: .submitted
                )
                let canOrd = try Order(
                    id: "a199r2-done-can", orderId: 4_502, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: msft, side: .buy, orderType: "LMT",
                    totalQuantity: 25, limitPrice: 455.00, tif: .day, status: .cancelled
                )
                let rejOrd = try Order(
                    id: "a199r2-done-rej", orderId: 4_503, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: aapl, side: .buy, orderType: "LMT",
                    totalQuantity: 500, limitPrice: 220.00, tif: .day, status: .inactive,
                    rejectReason: "Insufficient buying power"
                )
                let doneCan = CompletedOrder(
                    order: canOrd, completedAt: user.clock.now.addingTimeInterval(-420),
                    outcome: .cancelled, statusText: "Cancelled by user"
                )
                let doneRej = CompletedOrder(
                    order: rejOrd, completedAt: user.clock.now.addingTimeInterval(-180),
                    outcome: .rejected, statusText: "Insufficient buying power"
                )
                let googlFill = try OrderExecution(
                    id: "a199r2-googl-fill", execId: "a199r2-googl-exec", orderId: 5_501,
                    accountId: accountId, contract: googlLong, side: .sell, quantity: 5,
                    price: 21.80, venue: "CBOE", timestamp: user.clock.now.addingTimeInterval(-600),
                    commission: 3.25, realizedPnL: 1_925.50
                )
                await user.broker.say([.executionRecorded(googlFill)])
                await user.store.flushBrokerEvents()
                await user.broker.say([
                    .ordersSnapshot(
                        accountId: accountId,
                        open: user.store.effectiveOpenOrders + [googlOrd, outsideOrd],
                        completed: user.store.liveCompletedOrders + [doneCan, doneRej]
                    ),
                    .quoteUpdated(contractId: aapl.id, quote: Quote(
                        symbol: aapl.symbol, last: 221.26, bid: 221.25, ask: 221.27, previousClose: 223.40,
                        isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
                    )),
                ])
                await user.store.flushBrokerEvents()
                user.store.selectPortfolioTab(.orders)
                await user.settle()

                let doneRows = tv.portfolioViewModel.ordersTab.doneTodayRows
                #expect(doneRows.contains { $0.kind == .fill && $0.happenedAt != nil })
                #expect(doneRows.contains { $0.kind == .cancelled && $0.happenedAt != nil })
                #expect(doneRows.contains { $0.kind == .rejected && $0.isRejected && $0.timeLabel != nil })

                let localizer = Localizer(language: language == .english ? .english : .simplifiedChinese)
                let haltedText = localizer.string("trade.halted")
                let outsideText = localizer.string("portfolio.outsideKeelTag")

                let widths: [CGFloat] = [1280, 1440, 1700]
                for w in widths {
                    user.window.setContentSize(CGSize(width: w, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: 900)
                    user.store.setSelection(nil)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let ordTV = tv.ordersTableView
                    let ctx = "\(language) all-kinds w=\(Int(w))"
                    #expect(!tv.ordersActionsHaveOwnLine, "\(ctx): wide Orders must keep working buttons inline")
                    let trackIds = tv.ordersTrackWidths.map(\.id)
                    #expect(trackIds.contains("tif") && trackIds.contains("hrs"), "\(ctx): TIF & Hours must stay, got \(trackIds)")
                    #expect(trackIds.contains("time"), "\(ctx): Time (ET) must stay, got \(trackIds)")

                    // Working rows: TRAIL LIMIT, long GOOGL option, Outside Keel MSFT, Halted AAPL, META
                    let workingRows = tv.portfolioViewModel.ordersTab.workingRows
                    let workingTargets: [(String, (PortfolioWorkingOrderRowViewModel) -> Bool)] = [
                        ("TRAIL", { $0.titleText.lowercased().contains("trail") || $0.titleText.contains("\u{8DDF}\u{8E2A}") }),
                        ("GOOGL-opt", { $0.orderId == googlOrd.id }),
                        ("Outside", { $0.orderId == outsideOrd.id }),
                        ("Halted-AAPL", { $0.underlyingSymbol == "AAPL" }),
                        ("META", { $0.underlyingSymbol == "META" }),
                    ]
                    for (label, match) in workingTargets {
                        let offset = try #require(workingRows.firstIndex(where: match), "\(ctx): missing working row \(label)")
                        let idx = workingRowTableIndex(in: tv, offset: offset)
                        let rowVM = workingRows[offset]
                        let rectBefore = ordTV.rect(ofRow: idx)
                        #expect(abs(rectBefore.height - 36) <= 0.5, "\(ctx) \(label): row must be 36 pt")
                        let pt = pointInWindow(from: ordTV, point: CGPoint(x: rectBefore.minX + 60, y: rectBefore.midY), user: user)
                        try await user.hover(over: .at(pt.x, pt.y))
                        #expect(ordTV.rect(ofRow: idx) == rectBefore, "\(ctx) \(label): hover must not move or resize row")
                        let btns = overlayButtonFrames(in: ordTV, row: idx)
                        #expect(btns.count == 3, "\(ctx) \(label): expected 3 inline buttons on hover")
                        for b in btns {
                            #expect(b.maxX <= ordTV.bounds.maxX + 0.5, "\(ctx) \(label): button \(b) clipped past \(ordTV.bounds.maxX)")
                        }
                        assertButtonsDoNotCoverText(in: ordTV, row: idx, context: "\(ctx) \(label)")

                        let texts = recordRowDrawn(in: ordTV, row: idx)
                        // Symbol stays whole (nothing cut)
                        assertNotTruncated(texts, matching: { $0.text == rowVM.instrumentDisplayLabel }, context: "\(ctx) \(label) symbol")
                        if label == "Halted-AAPL" {
                            assertNotTruncated(texts, matching: { $0.text == haltedText }, context: "\(ctx) \(label) halted tag")
                        }
                        if label == "Outside" {
                            assertNotTruncated(texts, matching: { $0.text == outsideText }, context: "\(ctx) \(label) outside tag")
                        }
                        if label == "TRAIL" {
                            let ordColRect = ordTV.rect(ofColumn: 0)
                            let ordLines = texts
                                .filter { $0.frame.minX < ordColRect.maxX - 1 }
                                .sorted { $0.frame.minY < $1.frame.minY }
                            assertNotTruncated(ordLines, matching: { _ in true }, context: "\(ctx) TRAIL title")
                            let joined = ordLines.map(\.text).joined(separator: " ")
                            #expect(joined.replacingOccurrences(of: " ", with: "") == rowVM.titleText.replacingOccurrences(of: " ", with: ""),
                                    "\(ctx) TRAIL title incomplete: '\(joined)' vs '\(rowVM.titleText)'")
                        }
                        assertNotTruncated(texts, matching: { $0.text == rowVM.tifText }, context: "\(ctx) \(label) TIF")
                    }

                    // Done today rows of all three kinds: fill, cancelled, rejected (Clear)
                    let curDoneRows = tv.portfolioViewModel.ordersTab.doneTodayRows
                    let doneKinds: [(String, PortfolioDoneTodayRowViewModel.EntryKind)] = [
                        ("done-fill", .fill),
                        ("done-cancelled", .cancelled),
                        ("done-rejected", .rejected),
                    ]
                    for (label, kind) in doneKinds {
                        let offset = try #require(curDoneRows.firstIndex { $0.kind == kind }, "\(ctx): missing \(label)")
                        let idx = doneRowTableIndex(in: tv, offset: offset)
                        let doneVM = curDoneRows[offset]
                        let rectBefore = ordTV.rect(ofRow: idx)
                        #expect(abs(rectBefore.height - 36) <= 0.5, "\(ctx) \(label): done row must be 36 pt")
                        let pt = pointInWindow(from: ordTV, point: CGPoint(x: rectBefore.minX + 60, y: rectBefore.midY), user: user)
                        try await user.hover(over: .at(pt.x, pt.y))
                        #expect(ordTV.rect(ofRow: idx) == rectBefore, "\(ctx) \(label): hover must not move done row")
                        let btns = overlayButtonFrames(in: ordTV, row: idx)
                        #expect(btns.count == 1, "\(ctx) \(label): expected 1 inline button on hover")
                        for b in btns {
                            #expect(b.maxX <= ordTV.bounds.maxX + 0.5, "\(ctx) \(label): button \(b) clipped past \(ordTV.bounds.maxX)")
                        }
                        assertButtonsDoNotCoverText(in: ordTV, row: idx, context: "\(ctx) \(label)")
                        if let tm = doneVM.timeLabel {
                            let texts = recordRowDrawn(in: ordTV, row: idx)
                            assertNotTruncated(texts, matching: { $0.text == tm }, context: "\(ctx) \(label) time")
                            for t in texts where t.text == tm {
                                #expect(t.frame.minX + t.neededSize.width <= ordTV.bounds.maxX + 0.5, "\(ctx) \(label): time '\(tm)' clipped past edge")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("4: When an extreme wide Orders table still leaves no room right of Time (ET) for a done row button, only that done row's button moves left of Time (ET) and working buttons stay inline")
    func extremeDoneRowMovesOnlyOwnButtonLeftOfTime() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1280, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let accountId = try #require(user.store.shownAccount)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let googlLong = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 995_999)

                _ = try await user.store.placeOrder(BrokerOrderRequest(
                    contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100,
                    auxPrice: 2.35, trailStopPrice: 170.05, limitPriceOffset: 0.15, tif: .gtc
                ))
                await user.store.flushBrokerEvents()

                let haltedOptOrd = try Order(
                    id: "a199r2-extreme-opt", orderId: 4_601, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: googlLong, side: .sell, orderType: "LMT",
                    totalQuantity: 5, limitPrice: 22.50, tif: .gtc, status: .submitted
                )
                let longRejOrd = try Order(
                    id: "a199r2-extreme-rej", orderId: 4_602, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: googlLong, side: .buy, orderType: "LMT",
                    totalQuantity: 10, limitPrice: 24.50, tif: .day, status: .inactive,
                    rejectReason: "Insufficient buying power for this option margin requirement under intraday stress limits"
                )
                let doneRej = CompletedOrder(
                    order: longRejOrd, completedAt: user.clock.now.addingTimeInterval(-120),
                    outcome: .rejected, statusText: "Insufficient buying power for this option margin requirement under intraday stress limits"
                )
                await user.broker.say([
                    .ordersSnapshot(
                        accountId: accountId,
                        open: user.store.effectiveOpenOrders + [haltedOptOrd],
                        completed: user.store.liveCompletedOrders + [doneRej]
                    ),
                    .quoteUpdated(contractId: googlLong.id, quote: Quote(
                        symbol: googlLong.symbol, last: 22.10, bid: 22.00, ask: 22.20, previousClose: 21.80,
                        isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
                    )),
                ])
                await user.store.flushBrokerEvents()
                user.store.selectPortfolioTab(.orders)
                await user.settle()

                let testWidths: [CGFloat] = language == .english ? [1280, 1180] : [1280]
                for w in testWidths {
                    user.window.setContentSize(CGSize(width: w, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: 900)
                    user.store.setSelection(nil)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let ordTV = tv.ordersTableView
                    let ctx = "\(language) extreme-\(Int(w))"
                    #expect(!tv.ordersActionsHaveOwnLine, "\(ctx): working buttons must stay inline even when done row needs moved button")

                    let metaOffset = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.underlyingSymbol == "META" })
                    let metaIdx = workingRowTableIndex(in: tv, offset: metaOffset)
                    let metaRect = ordTV.rect(ofRow: metaIdx)
                    let metaPt = pointInWindow(from: ordTV, point: CGPoint(x: metaRect.minX + 60, y: metaRect.midY), user: user)
                    try await user.hover(over: .at(metaPt.x, metaPt.y))
                    #expect(overlayButtonFrames(in: ordTV, row: metaIdx).count == 3, "\(ctx): working order must show 3 inline buttons")
                    assertButtonsDoNotCoverText(in: ordTV, row: metaIdx, context: "\(ctx) working")

                    let timeColIdx = try #require(tv.ordersTrackWidths.firstIndex { $0.id == "time" })
                    let timeTrackX = 4 + tv.ordersTrackWidths.prefix(timeColIdx).reduce(CGFloat(0)) { $0 + $1.width }
                    let expectMovedLeft = (language == .simplifiedChinese) || (w <= 1180)
                    for kind in [PortfolioDoneTodayRowViewModel.EntryKind.fill, .rejected] {
                        if let doneOffset = tv.portfolioViewModel.ordersTab.doneTodayRows.firstIndex(where: {
                            $0.kind == kind && ($0.isRejected || $0.happenedAt != nil)
                        }) {
                            let doneIdx = doneRowTableIndex(in: tv, offset: doneOffset)
                            let doneRect = ordTV.rect(ofRow: doneIdx)
                            let donePt = pointInWindow(from: ordTV, point: CGPoint(x: doneRect.minX + 60, y: doneRect.midY), user: user)
                            try await user.hover(over: .at(donePt.x, donePt.y))
                            #expect(ordTV.rect(ofRow: doneIdx) == doneRect, "\(ctx) \(kind): hovering done row must not move it")
                            let btns = overlayButtonFrames(in: ordTV, row: doneIdx)
                            #expect(btns.count == 1, "\(ctx) \(kind): expected 1 inline button")
                            if kind == .rejected, expectMovedLeft, let btn = btns.first {
                                #expect(btn.maxX <= timeTrackX - 3, "\(ctx) rejected: Clear (\(btn)) must move left of Time track (\(timeTrackX)) when tight")
                            }
                            assertButtonsDoNotCoverText(in: ordTV, row: doneIdx, context: "\(ctx) \(kind)")
                        }
                    }
                }
            }
        }
    }

    @Test("2: Wide Cancelled with a long reason keeps Replay This Moment inline on hover with >= 160 pt for Reason and full reason in tooltip; wide Filled with long option fills keeps Replay inline")
    func wideCancelledLongReasonAndWideFilledLongOptions() async throws {
        let longReason = "Cancelled by exchange: volatility circuit breaker triggered during regular trading hours before routing completed"
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let accountId = try #require(user.store.shownAccount)
                let googlLong = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 994_234)

                let canOrd = try Order(
                    id: "a199-can-long-2", orderId: 4_399, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: googlLong, side: .sell, orderType: "LMT",
                    totalQuantity: 5, limitPrice: 22.50, tif: .gtc, status: .cancelled
                )
                let completed = CompletedOrder(
                    order: canOrd,
                    completedAt: user.clock.now.addingTimeInterval(-900),
                    outcome: .cancelled,
                    statusText: longReason
                )
                let longFill = try OrderExecution(
                    id: "a199-long-opt-fill",
                    execId: "a199-long-opt-exec",
                    orderId: 5_399,
                    accountId: accountId,
                    contract: googlLong,
                    side: .sell,
                    quantity: 5,
                    price: 21.80,
                    venue: "CBOE",
                    timestamp: user.clock.now.addingTimeInterval(-600),
                    commission: 3.25,
                    realizedPnL: 1_925.50
                )
                await user.broker.say([
                    .ordersSnapshot(accountId: accountId, open: user.store.effectiveOpenOrders, completed: user.store.liveCompletedOrders + [completed]),
                    .executionRecorded(longFill),
                ])
                await user.store.flushBrokerEvents()
                await user.settle()

                for w in [CGFloat(1280), 1440, 1700] {
                    user.window.setContentSize(CGSize(width: w, height: 900))
                    user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: 900)
                    user.store.setSelection(nil)

                    // A. Cancelled: inline Replay on hover, no button overlap, full reason in tooltip.
                    user.store.selectPortfolioTab(.cancelled)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let canTV = tv.cancelledTableView
                    let canCtx = "\(language) cancelled w=\(Int(w))"
                    #expect(!tv.cancelledActionsHaveOwnLine, "\(canCtx): wide Cancelled must keep Replay inline even with a long reason")

                    let longRowIdx = try #require(tv.portfolioViewModel.cancelledTab.rows.firstIndex { $0.orderId == canOrd.id })
                    let canRectBefore = canTV.rect(ofRow: longRowIdx)
                    let reasonColIdx = canTV.numberOfColumns - 1
                    let reasonColRect = canTV.rect(ofColumn: reasonColIdx)
                    #expect(reasonColRect.width >= 160, "\(canCtx): Reason track must stay >= 160 pt, got \(reasonColRect.width)")

                    let reasonPt = pointInWindow(from: canTV, point: CGPoint(x: reasonColRect.minX + 20, y: canRectBefore.midY), user: user)
                    try await user.hover(over: .at(reasonPt.x, reasonPt.y))
                    #expect(canTV.rect(ofRow: longRowIdx) == canRectBefore, "\(canCtx): hovering Cancelled row must not move or resize it")
                    #expect(overlayButtonFrames(in: canTV, row: longRowIdx).count == 1, "\(canCtx): hovering Cancelled row must show inline Replay")
                    assertButtonsDoNotCoverText(in: canTV, row: longRowIdx, context: canCtx)
                    #expect(canTV.toolTip == longReason, "\(canCtx): hovering Reason must show full reason in tooltip, got \(canTV.toolTip ?? "nil")")

                    // B. Filled: long option fill keeps Replay inline on hover at 1280/1440/1700 in both EN and ZH without covering Realized P&L.
                    user.store.selectPortfolioTab(.filled)
                    user.controller.syncFromStore()
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    await user.settle()

                    let fillTV = tv.filledTableView
                    let fillCtx = "\(language) filled w=\(Int(w))"
                    #expect(!tv.filledActionsHaveOwnLine, "\(fillCtx): wide Filled with long option name must keep Replay inline")
                    let fillRowIdx = 1
                    let fillRectBefore = fillTV.rect(ofRow: fillRowIdx)
                    let fillPt = pointInWindow(from: fillTV, point: CGPoint(x: fillRectBefore.minX + 60, y: fillRectBefore.midY), user: user)
                    try await user.hover(over: .at(fillPt.x, fillPt.y))
                    #expect(fillTV.rect(ofRow: fillRowIdx) == fillRectBefore, "\(fillCtx): hovering Filled row must not move or resize it")
                    #expect(overlayButtonFrames(in: fillTV, row: fillRowIdx).count == 1, "\(fillCtx): hovering Filled row must show inline Replay")
                    assertButtonsDoNotCoverText(in: fillTV, row: fillRowIdx, context: fillCtx)
                }
            }
        }
    }
}
