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

/// A195 Third Round: "The day of expiry, and the right edge" — two contracts never read the same,
/// only rows that cannot fit Form 2 leave out the date (alone), duplicate-word / other-year expiries
/// keep their date (from slack or first on line 2 before the mark, carrying short year like `1/15/27`
/// when they would read the same without it), every figure and header ends >= 4 pt before the chosen row
/// right edge with no widening beyond slack, 40-position price-tick stability & timing, and `a195c-*` pictures.
@Suite("Using the app: A195 round 3 expiry disambiguation and right edge", .serialized)
@MainActor
struct UsingOptionRowMarkA195CTests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func pointInWindow(from table: PortfolioCanvasNSTableView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = table.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func setLayout(_ user: AppUser, width: CGFloat = 960, height: CGFloat = 868, sidebar: Bool, docked: Bool) async {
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

    private func overlayButtons(in table: PortfolioCanvasNSTableView, row: Int) -> [(frame: CGRect, drawn: Set<DrawnText>)] {
        let rowRect = table.rect(ofRow: row)
        return table.rowActionsOverlay.bodiesById.values.compactMap { body in
            guard !body.isHidden else { return nil }
            let frame = table.convert(body.bounds, from: body)
            guard rowRect.intersects(frame) else { return nil }
            return (frame, recordDrawn(in: body))
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    private func overlayChip(in table: PortfolioCanvasNSTableView, row: Int) -> (frame: CGRect, drawn: Set<DrawnText>)? {
        let rowRect = table.rect(ofRow: row)
        guard let body = table.orderChipsOverlay.bodiesById.values.first(where: { b in
            !b.isHidden && rowRect.intersects(table.convert(b.bounds, from: b))
        }) else {
            return nil
        }
        return (table.convert(body.bounds, from: body), recordDrawn(in: body))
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

    private func publishPositions(_ positions: [Position], accountId: AccountNumber, user: AppUser) async {
        user.broker.publishForTests([.positionsUpdated(accountId: accountId, positions: positions)])
        await user.store.flushBrokerEvents()
        await user.settle()
    }

    private func clearExercises(_ user: AppUser) async {
        for item in user.store.trading.sentExercises {
            await user.store.forgetSentExercise(item)
        }
        await user.settle()
    }

    private func cancelAllOrders(for contract: Contract, in user: AppUser) async throws {
        for ord in user.store.liveOpenOrders where ord.contract.holdingKey == contract.holdingKey && ord.status.isWorking {
            try await user.broker.cancelOrder(id: ord.id)
        }
        await user.store.flushBrokerEvents()
        _ = await user.waits { !user.store.liveOpenOrders.contains { $0.contract.holdingKey == contract.holdingKey && $0.status.isWorking } }
        await user.settle()
    }

    private func setHalted(_ user: AppUser, contract: Contract, halted: Bool) async {
        let last = user.store.quote(for: contract)?.last ?? 180.0
        _ = await user.waits {
            if user.store.isTradingHalted(contract) == halted { return true }
            user.broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: contract.symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 1,
                isHalted: halted, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            return false
        }
        await user.store.flushBrokerEvents()
        await user.settle()
    }

    private func optionNameFormKind(of text: String, language: AppLanguageChoice) -> Int {
        if text.contains("/") { return 2 }
        if language == .english {
            let months = ["Jan ", "Feb ", "Mar ", "Apr ", "May ", "Jun ", "Jul ", "Aug ", "Sep ", "Oct ", "Nov ", "Dec "]
            let hasMonth = months.contains { text.contains($0) }
            if hasMonth {
                return (text.hasSuffix(" Call") || text.hasSuffix(" Put")) ? 0 : 1
            }
            return 3
        } else {
            return text.contains("\u{6708}") ? 0 : 3
        }
    }

    /// Verifies that the Positions table does not widen past its scroll viewport and that every drawn figure
    /// and every column header ends at least 4 pt before the right edge of the chosen row pill (8 pt before viewport edge).
    private func assertRightEdgeAndCleanRows(in tv: PortfolioTableView, context: String) {
        let posTV = tv.positionsTableView
        let viewportW = posTV.enclosingScrollView?.contentSize.width ?? posTV.bounds.width
        let pillMaxX = viewportW - 4
        #expect(
            posTV.bounds.width <= viewportW + 0.5,
            "\(context): table widened past viewport (\(posTV.bounds.width) > \(viewportW))"
        )
        #expect(
            tv.lastPositionTrackMaxX <= pillMaxX + 0.5,
            "\(context): last column track (\(tv.lastPositionTrackMaxX)) overflows chosen row pill (\(pillMaxX))"
        )

        // Sticky column headers: uncut and ending >= 4 pt before pillMaxX.
        let headerView = tv.subviews.first { $0 is PortfolioStickyHeaderView }
        if let headerView {
            let headDrawn = recordDrawn(in: headerView)
            for h in headDrawn {
                #expect(!h.isCutOff, "\(context): header cut off '\(h.text)'")
                #expect(
                    h.frame.maxX <= pillMaxX - 3.5,
                    "\(context): header '\(h.text)' ends too close to right edge (frame.maxX=\(h.frame.maxX), pillMaxX=\(pillMaxX))"
                )
            }
        }

        // Every row: uncut, zero overlap, >= 8 pt chip/button gap, and every drawn figure ends >= 4 pt before pillMaxX.
        let rows = tv.portfolioViewModel.positionsTab.rows
        for rIdx in rows.indices {
            posTV.scrollRowToVisible(rIdx)
            let canvasTexts = recordRowCanvasDrawn(in: posTV, row: rIdx)
            let inked = canvasTexts.map { ($0, inkedRect(for: $0, in: posTV)) }
            let buttons = overlayButtons(in: posTV, row: rIdx)
            let chip = overlayChip(in: posTV, row: rIdx)

            for (t, r) in inked {
                #expect(!t.isCutOff, "\(context) row \(rIdx): cut off '\(t.text)'")
                #expect(
                    r.maxX <= pillMaxX - 3.5,
                    "\(context) row \(rIdx): '\(t.text)' touches right edge (inked.maxX=\(r.maxX), pillMaxX=\(pillMaxX))"
                )
            }
            if let chip {
                for t in chip.drawn {
                    #expect(!t.isCutOff, "\(context) row \(rIdx): chip cut off '\(t.text)'")
                }
            }
            for btn in buttons {
                for t in btn.drawn {
                    #expect(!t.isCutOff, "\(context) row \(rIdx): button cut off '\(t.text)'")
                }
                if let chip, abs(btn.frame.midY - chip.frame.midY) < 15 {
                    #expect(btn.frame.minX - chip.frame.maxX >= 7.5, "\(context) row \(rIdx): button < 8 pt from chip")
                }
            }
            for i in 0..<inked.count {
                for j in (i + 1)..<inked.count {
                    let inter = inked[i].1.intersection(inked[j].1)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx): overlap '\(inked[i].0.text)' vs '\(inked[j].0.text)'")
                }
            }
            if let chip {
                for (t, r) in inked {
                    let inter = chip.frame.intersection(r)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx): chip overlaps '\(t.text)'")
                }
            }
            for btn in buttons {
                for (t, r) in inked {
                    let inter = btn.frame.intersection(r)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx): button overlaps '\(t.text)'")
                }
                if let chip {
                    let inter = btn.frame.intersection(chip.frame)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx): button overlaps chip")
                }
            }
        }
    }

    // MARK: - 1. Same-strike expiries stay distinct alongside a long contract, and right edge keeps >= 4 pt margin

    @Test("1: Two NVDA 170 Calls with different expiries keep distinct dates alongside long GOOGL 1234.5 C Adj at 960 and docked (EN & ZH), and right edge keeps >= 4 pt")
    func sameStrikeExpiriesStayDistinctAlongsideLongContract() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView
                let accountId = try #require(user.store.shownAccount)

                let nvdaDec11 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: 930_111)
                let nvdaDec18 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 170, right: .call, conId: 930_118)
                let googlLong = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 930_234, tradingClass: "GOOGL1")

                let extras: [Position] = [
                    try Position(id: nvdaDec11.id, accountId: accountId, contract: nvdaDec11, quantity: 15, averagePrice: 15.18, marketPrice: 15.05, previousClose: 15.20, dayPnL: -225, unrealizedPnL: -195),
                    try Position(id: nvdaDec18.id, accountId: accountId, contract: nvdaDec18, quantity: 10, averagePrice: 16.40, marketPrice: 16.80, previousClose: 16.50, dayPnL: 300, unrealizedPnL: 400),
                    try Position(id: googlLong.id, accountId: accountId, contract: googlLong, quantity: 15, averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 1050, unrealizedPnL: 1800),
                ]
                await publishPositions(user.store.effectivePositions + extras, accountId: accountId, user: user)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: nvdaDec11, action: .exercise, quantity: 1), held: 15)
                await user.settle()

                for (tag, sidebar, docked) in [("960-side", true, false), ("960-noside", false, false), ("960-dock", false, true)] {
                    await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)
                    user.store.setSelection(.position(id: nvdaDec11.id))
                    await user.settle()

                    let idx11 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == nvdaDec11.id })
                    let idx18 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == nvdaDec18.id })
                    let idxGoogl = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == googlLong.id })

                    posTV.scrollRowToVisible(idx11)
                    let c11 = recordRowCanvasDrawn(in: posTV, row: idx11)
                    let name11 = try #require(c11.first { $0.text.contains("NVDA") && $0.text.contains("170") })
                    posTV.scrollRowToVisible(idx18)
                    let c18 = recordRowCanvasDrawn(in: posTV, row: idx18)
                    let name18 = try #require(c18.first { $0.text.contains("NVDA") && $0.text.contains("170") })
                    posTV.scrollRowToVisible(idxGoogl)
                    let cGoogl = recordRowCanvasDrawn(in: posTV, row: idxGoogl)
                    let nameGoogl = try #require(cGoogl.first { $0.text.contains("GOOGL") && $0.text.contains("1234.5") })

                    // Two NVDA contracts MUST NOT read the same — both keep their expiry day!
                    #expect(name11.text != name18.text, "\(language) \(tag): NVDA Dec 11 and Dec 18 read the same: '\(name11.text)'")
                    #expect(name11.text.contains("11"), "\(language) \(tag): NVDA Dec 11 lost its day: '\(name11.text)'")
                    #expect(name18.text.contains("18"), "\(language) \(tag): NVDA Dec 18 lost its day: '\(name18.text)'")
                    #expect(optionNameFormKind(of: name11.text, language: language) == optionNameFormKind(of: name18.text, language: language), "\(language) \(tag): date-keeping rows must share one form ('\(name11.text)' vs '\(name18.text)')")
                    #expect(!nameGoogl.isCutOff, "\(language) \(tag): GOOGL cut off '\(nameGoogl.text)'")

                    // VoiceOver always says full name for all three.
                    for idx in [idx11, idx18, idxGoogl] {
                        let rowVM = tv.portfolioViewModel.positionsTab.rows[idx]
                        let spoken = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: idx) as? String ?? ""
                        #expect(spoken.contains(rowVM.symbolTitle), "\(language) \(tag): VoiceOver missing full name '\(rowVM.symbolTitle)', got '\(spoken)'")
                    }

                    // Right edge >= 4 pt margin for ALL rows & headers, in both EN and ZH!
                    assertRightEdgeAndCleanRows(in: tv, context: "\(language.rawValue) \(tag) same-strike")
                }
            }
        }
    }

    // MARK: - 2. Expiry one year later carries year (`12/11/26` / `12/11/27`) and moves date to line 2 before mark when no slack remains

    @Test("2: Expiries one year later carry the year, and long duplicate-strike contracts place their year-date first on line 2 before the mark when no slack remains")
    func expiryOneYearLaterCarriesYearAndLine2DateWhenTight() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let expectedEx1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            let expectedLapse12 = loc.format("portfolio.tag.lapseSentSome", "12")

            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView
                let accountId = try #require(user.store.shownAccount)

                // A. Two NVDA 170 Calls 1 year apart (`20261211` and `20271211`) + two long GOOGL 1234.5 Adj Calls 1 year apart (`20261218` and `20271218`)
                let nvda26 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: 931_026)
                let nvda27 = try Contract.option(underlying: "NVDA", expiry: "20271211", strike: 170, right: .call, conId: 931_027)
                let googl26 = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 931_226, tradingClass: "GOOGL1")
                let googl27 = try Contract.option(underlying: "GOOGL", expiry: "20271218", strike: 1234.5, right: .call, conId: 931_227, tradingClass: "GOOGL1")

                let extras: [Position] = [
                    try Position(id: nvda26.id, accountId: accountId, contract: nvda26, quantity: 15, averagePrice: 15.18, marketPrice: 15.05, previousClose: 15.20, dayPnL: -225, unrealizedPnL: -195),
                    try Position(id: nvda27.id, accountId: accountId, contract: nvda27, quantity: 10, averagePrice: 24.50, marketPrice: 25.10, previousClose: 24.80, dayPnL: 300, unrealizedPnL: 600),
                    try Position(id: googl26.id, accountId: accountId, contract: googl26, quantity: 15, averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 1050, unrealizedPnL: 1800),
                    try Position(id: googl27.id, accountId: accountId, contract: googl27, quantity: 15, averagePrice: 28.00, marketPrice: 29.40, previousClose: 28.50, dayPnL: 1350, unrealizedPnL: 2100),
                ]
                await publishPositions(user.store.effectivePositions + extras, accountId: accountId, user: user)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: googl26, action: .lapse, quantity: 12), held: 15)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: googl27, action: .exercise, quantity: 1), held: 15)
                await user.settle()

                for (tag, sidebar, docked) in [("960-side", true, false), ("960-dock", false, true)] {
                    await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)

                    let iN26 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == nvda26.id })
                    let iN27 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == nvda27.id })
                    let iG26 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == googl26.id })
                    let iG27 = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == googl27.id })

                    // Check NVDA 2026 vs NVDA 2027: distinct, carrying year!
                    posTV.scrollRowToVisible(iN26)
                    let dN26 = recordRowCanvasDrawn(in: posTV, row: iN26)
                    posTV.scrollRowToVisible(iN27)
                    let dN27 = recordRowCanvasDrawn(in: posTV, row: iN27)
                    let txtN26 = dN26.map(\.text).joined(separator: " ")
                    let txtN27 = dN27.map(\.text).joined(separator: " ")
                    #expect(txtN26.contains("26"), "\(language) \(tag): NVDA 2026 must carry year 26/2026, saw \(dN26.map(\.text))")
                    #expect(txtN27.contains("27"), "\(language) \(tag): NVDA 2027 must carry year 27/2027, saw \(dN27.map(\.text))")

                    // VoiceOver distinguishes 2026 vs 2027 too!
                    let spokenN26 = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: iN26) as? String ?? ""
                    let spokenN27 = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: iN27) as? String ?? ""
                    #expect(spokenN26.contains("2026") && spokenN27.contains("2027"), "\(language) \(tag): VoiceOver must distinguish years ('\(spokenN26)' vs '\(spokenN27)')")

                    // Check GOOGL 2026 vs GOOGL 2027: both carry year (`12/18/26` / `12/18/27`), and at 960-dock where no slack fits Form 2 on line 1,
                    // the date stands FIRST on line 2 before the mark (`Lapse of 12 sent` / `Exercise of 1 sent`), staying unmoved when chosen!
                    user.store.setSelection(nil)
                    await user.settle()
                    posTV.scrollRowToVisible(iG26)
                    let dG26Un = recordRowCanvasDrawn(in: posTV, row: iG26)
                    let rG26Un = posTV.rect(ofRow: iG26)
                    #expect(dG26Un.contains { $0.text.contains("12/18/26") || $0.text.contains("2026") }, "\(language) \(tag): GOOGL 2026 missing year date, saw \(dG26Un.map(\.text))")

                    posTV.scrollRowToVisible(iG27)
                    let dG27Un = recordRowCanvasDrawn(in: posTV, row: iG27)
                    let rG27Un = posTV.rect(ofRow: iG27)
                    #expect(dG27Un.contains { $0.text.contains("12/18/27") || $0.text.contains("2027") }, "\(language) \(tag): GOOGL 2027 missing year date, saw \(dG27Un.map(\.text))")

                    if docked {
                        let date26 = try #require(dG26Un.first { $0.text == "12/18/26" }, "\(language) \(tag): GOOGL 2026 short year date must stand on line 2, saw \(dG26Un.map(\.text))")
                        let mark26 = try #require(dG26Un.first { $0.text.contains(expectedLapse12) }, "\(language) \(tag): GOOGL 2026 lapse mark missing")
                        #expect(date26.frame.minY >= rG26Un.minY + 35, "\(language) \(tag): GOOGL 2026 date must sit on line 2")
                        #expect(date26.frame.maxX < mark26.frame.minX, "\(language) \(tag): GOOGL 2026 date must stand before mark")

                        let date27Before = try #require(dG27Un.first { $0.text == "12/18/27" }, "\(language) \(tag): GOOGL 2027 short year date must stand on line 2, saw \(dG27Un.map(\.text))")
                        let mark27Before = try #require(dG27Un.first { $0.text.contains(expectedEx1) }, "\(language) \(tag): GOOGL 2027 exercise mark missing")
                        #expect(date27Before.frame.minY >= rG27Un.minY + 35 && date27Before.frame.maxX < mark27Before.frame.minX, "\(language) \(tag): GOOGL 2027 date must stand first on line 2 before mark")

                        // Select GOOGL 2027: date and mark must NOT move; buttons sit cleanly on line 2 (>=8 pt) or line 3 (96 pt)!
                        user.store.setSelection(.position(id: googl27.id))
                        await user.settle()
                        posTV.scrollRowToVisible(iG27)
                        let dG27Ch = recordRowCanvasDrawn(in: posTV, row: iG27)
                        let date27After = try #require(dG27Ch.first { $0.text == "12/18/27" })
                        let mark27After = try #require(dG27Ch.first { $0.text.contains(expectedEx1) })
                        #expect(abs(date27After.frame.minX - date27Before.frame.minX) <= 0.5 && abs(date27After.frame.minY - date27Before.frame.minY) <= 0.5, "\(language) \(tag): line-2 date moved on select")
                        #expect(abs(mark27After.frame.minX - mark27Before.frame.minX) <= 0.5 && abs(mark27After.frame.minY - mark27Before.frame.minY) <= 0.5, "\(language) \(tag): line-2 mark moved on select")
                    }

                    // Right edge & clean geometry across all rows and headers!
                    user.store.setSelection(.position(id: nvda26.id))
                    await user.settle()
                    assertRightEdgeAndCleanRows(in: tv, context: "\(language.rawValue) \(tag) next-year")
                }
            }
        }
    }

    // MARK: - 3. 40 positions (12 options, 2 halted): price ticks never move any column width & timing check

    @Test("3: Incoming price ticks across 40 positions (12 options, 2 halted) at 960 docked and 1440 never move a column width")
    func priceTicksFortyPositionsNoColumnMove() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)

            var positions: [Position] = []
            var stockContracts: [Contract] = []
            // 28 stocks/ETFs
            let stockSyms = [
                "NVDA", "AAPL", "MSFT", "META", "AMZN", "GOOGL", "TSLA", "AMD", "SPY", "QQQ",
                "AVGO", "ORCL", "NFLX", "CRM", "ADBE", "INTC", "QCOM", "TXN", "AMAT", "MU",
                "JPM", "BAC", "GS", "V", "MA", "UNH", "JNJ", "XOM",
            ]
            for (i, sym) in stockSyms.enumerated() {
                let c = try Contract.stock(sym, conId: 940_000 + i)
                stockContracts.append(c)
                let px = 50.0 + Double(i) * 17.25
                positions.append(try Position(
                    id: sym, accountId: accountId, contract: c, quantity: Decimal(50 + i * 10),
                    averagePrice: px - 2.0, marketPrice: px, previousClose: px - 0.5,
                    dayPnL: Double(50 + i * 10) * 0.5, unrealizedPnL: Double(50 + i * 10) * 2.0
                ))
            }
            // 12 options (incl. same-strike multi-expiry and next-year contracts)
            let optionSpecs: [(String, String, Double, OptionRight, String?)] = [
                ("NVDA", "20261211", 170, .call, nil),
                ("NVDA", "20261218", 170, .call, nil),
                ("NVDA", "20271211", 170, .call, nil),
                ("AAPL", "20261218", 220, .call, nil),
                ("AAPL", "20261218", 215, .put, nil),
                ("MSFT", "20261218", 450, .call, nil),
                ("META", "20261218", 600, .put, nil),
                ("TSLA", "20261218", 340, .put, nil),
                ("GOOGL", "20261218", 1234.5, .call, "GOOGL1"),
                ("AMD", "20261211", 140, .call, nil),
                ("SPY", "20261218", 610, .put, nil),
                ("QQQ", "20261218", 535, .call, nil),
            ]
            for (i, spec) in optionSpecs.enumerated() {
                let c = try Contract.option(
                    underlying: spec.0, expiry: spec.1, strike: spec.2, right: spec.3,
                    conId: 941_000 + i, tradingClass: spec.4
                )
                positions.append(try Position(
                    id: c.id, accountId: accountId, contract: c, quantity: 10,
                    averagePrice: 12.0, marketPrice: 12.8, previousClose: 12.2,
                    dayPnL: 600, unrealizedPnL: 800
                ))
            }

            await publishPositions(positions, accountId: accountId, user: user)
            await setHalted(user, contract: stockContracts[0], halted: true)
            await setHalted(user, contract: stockContracts[1], halted: true)

            let clock = ContinuousClock()
            var benchLines: [String] = []
            for (label, width, sidebar, docked) in [("960-dock", CGFloat(960), false, true), ("1440-wide", CGFloat(1440), true, false)] {
                await setLayout(user, width: width, height: 900, sidebar: sidebar, docked: docked)
                user.store.setSelection(.position(id: "NVDA"))
                await user.settle()
                posTV.displayIfNeeded()

                let widthsBefore = posTV.tableColumns.map(\.width)
                let lastMaxBefore = tv.lastPositionTrackMaxX
                let targetContract = stockContracts[2] // MSFT (not halted)
                var samplesMs: [Double] = []
                samplesMs.reserveCapacity(40)

                // Warm up one tick so `drawnPositions` matches the laid-out frame.
                user.broker.publishForTests([.quoteUpdated(contractId: targetContract.id, quote: Quote(
                    symbol: targetContract.symbol, last: 450.87, bid: 450.86, ask: 450.88,
                    previousClose: 450.0, isHalted: false, feedKind: .live, lastTradeTimestamp: user.clock.now
                ))])
                await user.store.flushBrokerEvents()
                user.controller.syncFromStore()
                posTV.displayIfNeeded()

                for step in 0..<40 {
                    let price = 451.00 + Double(step) * 0.13
                    let t0 = clock.now
                    user.broker.publishForTests([.quoteUpdated(contractId: targetContract.id, quote: Quote(
                        symbol: targetContract.symbol, last: price, bid: price - 0.01, ask: price + 0.01,
                        previousClose: 450.0, isHalted: false, feedKind: .live, lastTradeTimestamp: user.clock.now
                    ))])
                    await user.store.flushBrokerEvents()
                    user.controller.syncFromStore()
                    posTV.displayIfNeeded()
                    let dt = t0.duration(to: clock.now)
                    let ms = Double(dt.components.seconds) * 1000.0 + Double(dt.components.attoseconds) / 1e15
                    samplesMs.append(ms)

                    #expect(tv.placesDrawnAgain != nil, "\(label) tick \(step): incoming price must take cell-only redraw fast path")
                    let widthsNow = posTV.tableColumns.map(\.width)
                    #expect(widthsNow == widthsBefore, "\(label) tick \(step): column widths moved from \(widthsBefore) to \(widthsNow)")
                    #expect(abs(tv.lastPositionTrackMaxX - lastMaxBefore) <= 0.001, "\(label) tick \(step): last track maxX moved")
                }

                let sorted = samplesMs.sorted()
                let median = (sorted[19] + sorted[20]) * 0.5
                benchLines.append("A195C_BENCH \(label) median_ms=\(String(format: "%.3f", median)) p90_ms=\(String(format: "%.3f", sorted[35]))")
            }
            if let outPath = ProcessInfo.processInfo.environment["KEEL_A195C_BENCH"], !outPath.isEmpty {
                try (benchLines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - 4. Pictures `a195c-*` for visual inspection

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    @Test("4: Capture a195c-* pictures for same-strike expiries, next-year expiries, line-2 year-date, and right-edge margin (EN & ZH, dark & light)")
    func captureA195CPictures() async throws {
        let outDir = picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        @MainActor func saveBoth(_ name: String, size: CGSize, user: AppUser) async throws {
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
                try data.write(to: outDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        let size = CGSize(width: 960, height: 868)
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let langTag = language == .english ? "en" : "zh"
            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let accountId = try #require(user.store.shownAccount)
                let basePositions = user.store.effectivePositions

                // Scenario 1: Same-strike NVDA Dec 11 + NVDA Dec 18 + long GOOGL 1234.5 C Adj
                let nvda11 = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: 932_111)
                let nvda18 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 170, right: .call, conId: 932_118)
                let googl1 = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 932_234, tradingClass: "GOOGL1")
                let s1Extras = [
                    try Position(id: nvda11.id, accountId: accountId, contract: nvda11, quantity: 15, averagePrice: 15.18, marketPrice: 15.05, previousClose: 15.20, dayPnL: -225, unrealizedPnL: -195),
                    try Position(id: nvda18.id, accountId: accountId, contract: nvda18, quantity: 10, averagePrice: 16.40, marketPrice: 16.80, previousClose: 16.50, dayPnL: 300, unrealizedPnL: 400),
                    try Position(id: googl1.id, accountId: accountId, contract: googl1, quantity: 15, averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 1050, unrealizedPnL: 1800),
                ]
                await publishPositions(basePositions + s1Extras, accountId: accountId, user: user)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: nvda11, action: .exercise, quantity: 1), held: 15)
                await user.settle()

                for (placeTag, sidebar, docked) in [("960", true, false), ("960-dock", false, true)] {
                    await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)
                    user.store.setSelection(.position(id: nvda11.id))
                    if let idx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.positionId == nvda11.id }) {
                        tv.positionsTableView.scrollRowToVisible(idx)
                    }
                    try await saveBoth("a195c-\(placeTag)-\(langTag)-same-strike", size: size, user: user)
                }

                // Scenario 2: One year later — NVDA Dec 11 2026 + Dec 11 2027, AND long GOOGL Dec 18 2026 + Dec 18 2027 Adj
                await clearExercises(user)
                let nvda27 = try Contract.option(underlying: "NVDA", expiry: "20271211", strike: 170, right: .call, conId: 932_127)
                let googl27 = try Contract.option(underlying: "GOOGL", expiry: "20271218", strike: 1234.5, right: .call, conId: 932_227, tradingClass: "GOOGL1")
                let s2Extras = [
                    try Position(id: nvda11.id, accountId: accountId, contract: nvda11, quantity: 15, averagePrice: 15.18, marketPrice: 15.05, previousClose: 15.20, dayPnL: -225, unrealizedPnL: -195),
                    try Position(id: nvda27.id, accountId: accountId, contract: nvda27, quantity: 10, averagePrice: 24.50, marketPrice: 25.10, previousClose: 24.80, dayPnL: 300, unrealizedPnL: 600),
                    try Position(id: googl1.id, accountId: accountId, contract: googl1, quantity: 15, averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 1050, unrealizedPnL: 1800),
                    try Position(id: googl27.id, accountId: accountId, contract: googl27, quantity: 15, averagePrice: 28.00, marketPrice: 29.40, previousClose: 28.50, dayPnL: 1350, unrealizedPnL: 2100),
                ]
                await publishPositions(basePositions + s2Extras, accountId: accountId, user: user)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: googl1, action: .lapse, quantity: 12), held: 15)
                await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: googl27, action: .exercise, quantity: 1), held: 15)
                await user.settle()

                for (placeTag, sidebar, docked) in [("960", true, false), ("960-dock", false, true)] {
                    await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)
                    user.store.setSelection(.position(id: googl27.id))
                    if let idx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.positionId == googl27.id }) {
                        tv.positionsTableView.scrollRowToVisible(idx)
                    }
                    try await saveBoth("a195c-\(placeTag)-\(langTag)-next-year", size: size, user: user)
                }
            }
        }
    }
}
