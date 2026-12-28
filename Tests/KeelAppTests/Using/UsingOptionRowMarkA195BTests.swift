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

/// A195 Second Round: "Every mark stays, and the name stays readable" — narrow & docked tests across 960 (sidebar on/off
/// and docked) in English & Chinese for stocks, 1-/2-digit and long (`1,234.5`) strikes, 5-letter symbols, `Halted`, `Adj`,
/// `Delayed`, `Outside Keel`, `+2`, working orders, `Exercise sent`, `Exercise of 1 sent`, `Lapse of 12 sent`, combined marks,
/// 36/66/96 pt rows, immovable name/mark on selection, line-2 click to Orders, VoiceOver, A166 96 pt guard, last-row scroll,
/// and `a195b-*` visual screenshots.
@Suite("Using the app: A195 round 2 every mark stays and name stays readable", .serialized)
@MainActor
struct UsingOptionRowMarkA195BTests {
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
        } else if user.store.overlays.isPeekOpen {
            user.store.closePeek()
            _ = await user.waits { !user.store.overlays.isPeekOpen }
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

    private func allRowDrawn(_ table: PortfolioCanvasNSTableView, row: Int) -> [DrawnText] {
        var list = recordRowCanvasDrawn(in: table, row: row)
        if let chip = overlayChip(in: table, row: row) { list.append(contentsOf: chip.drawn) }
        for btn in overlayButtons(in: table, row: row) { list.append(contentsOf: btn.drawn) }
        return list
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

    private func assertCleanRowGeometry(in table: PortfolioCanvasNSTableView, row: Int, context: String) {
        let canvasTexts = recordRowCanvasDrawn(in: table, row: row)
        let inked = canvasTexts.map { ($0, inkedRect(for: $0, in: table)) }
        let buttons = overlayButtons(in: table, row: row)
        let chip = overlayChip(in: table, row: row)

        // Nothing cut off anywhere in row (canvas, chip, or buttons).
        for t in canvasTexts {
            #expect(!t.isCutOff, "\(context): canvas text cut off '\(t.text)' needs=\(t.neededSize) avail=\(t.availableSize)")
        }
        if let chip {
            for t in chip.drawn {
                #expect(!t.isCutOff, "\(context): chip text cut off '\(t.text)' needs=\(t.neededSize) avail=\(t.availableSize)")
            }
        }
        for btn in buttons {
            for t in btn.drawn {
                #expect(!t.isCutOff, "\(context): button text cut off '\(t.text)'")
            }
        }

        // No overlaps between canvas texts, chip, and buttons.
        for i in 0..<inked.count {
            for j in (i + 1)..<inked.count {
                let inter = inked[i].1.intersection(inked[j].1)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): canvas overlap '\(inked[i].0.text)' vs '\(inked[j].0.text)'")
            }
        }
        if let chip {
            for (t, r) in inked {
                let inter = chip.frame.intersection(r)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): chip \(chip.frame) overlaps '\(t.text)' \(r)")
            }
        }
        for btn in buttons {
            for (t, r) in inked {
                let inter = btn.frame.intersection(r)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): button \(btn.frame) overlaps '\(t.text)' \(r)")
            }
            if let chip {
                let inter = btn.frame.intersection(chip.frame)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): button \(btn.frame) overlaps chip \(chip.frame)")
                // If on same horizontal line, buttons must be >= 8 pt from mark.
                if abs(btn.frame.midY - chip.frame.midY) < 15 {
                    #expect(btn.frame.minX - chip.frame.maxX >= 7.5, "\(context): button \(btn.frame) < 8 pt from chip \(chip.frame)")
                }
            }
        }
        for i in 0..<buttons.count {
            for j in (i + 1)..<buttons.count {
                let inter = buttons[i].frame.intersection(buttons[j].frame)
                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context): buttons overlap \(buttons[i].frame) vs \(buttons[j].frame)")
            }
        }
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
            // Chinese full date uses month character (\u{6708}).
            return text.contains("\u{6708}") ? 0 : 3
        }
    }

    private func rightWord(for right: OptionRight, language: AppLanguageChoice) -> [String] {
        if language == .english {
            return right == .call ? ["Call", " C"] : ["Put", " P"]
        }
        // Simplified Chinese call / put words (escaped per Rule 9)
        return right == .call ? ["\u{770B}\u{6DA8}"] : ["\u{770B}\u{8DCC}"]
    }

    // MARK: - 1. Full Round-2 matrix: 960 (sidebar on/off, docked), EN & ZH, stocks, strikes (1-/2-digit, 1,234.5), 5-letter symbol, Halted, Adj, all marks, uniform form, immovable name/mark, click to Orders, VoiceOver

    @Test("1: Narrow 960 (sidebar on/off) and docked in EN/ZH keep readable uncut option names, whole marks, >=8pt gap or 96pt line 3, immovable name/mark on select, click to Orders, and full VoiceOver")
    func narrowAndDockedReadableNamesAndWholeMarks() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let expectedEx = loc.string("portfolio.tag.exerciseSent")
            let expectedEx1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            let expectedLapse12 = loc.format("portfolio.tag.lapseSentSome", "12")
            let haltedWord = loc.string("trade.halted")
            let adjWord = loc.string("options.tag.adjusted")

            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView
                let accountId = try #require(user.store.shownAccount)

                // Add rich option contracts: 1-digit strike (`5`), 2-digit strike (`45`), 5-letter symbol (`GOOGL`) with long strike (`1234.5`) & adjusted (`GOOGL1`).
                let optOneDigit = try Contract.option(underlying: "AMD", expiry: "20261211", strike: 5, right: .call, conId: 910_005)
                let optTwoDigit = try Contract.option(underlying: "META", expiry: "20261218", strike: 45, right: .put, conId: 910_045)
                let optLongFive = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 910_234)
                let optAdj = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 175, right: .call, conId: 910_175, tradingClass: "NVDA1")

                let extraPositions: [Position] = [
                    try Position(id: optOneDigit.id, accountId: accountId, contract: optOneDigit, quantity: 20, averagePrice: 12.0, marketPrice: 12.5, previousClose: 12.2, dayPnL: 60, unrealizedPnL: 100),
                    try Position(id: optTwoDigit.id, accountId: accountId, contract: optTwoDigit, quantity: 15, averagePrice: 4.5, marketPrice: 4.2, previousClose: 4.4, dayPnL: -30, unrealizedPnL: -45),
                    try Position(id: optLongFive.id, accountId: accountId, contract: optLongFive, quantity: 20, averagePrice: 18.0, marketPrice: 19.2, previousClose: 18.5, dayPnL: 140, unrealizedPnL: 240),
                    try Position(id: optAdj.id, accountId: accountId, contract: optAdj, quantity: 5, averagePrice: 11.0, marketPrice: 11.5, previousClose: 11.2, dayPnL: 15, unrealizedPnL: 25),
                ]
                await publishPositions(user.store.effectivePositions + extraPositions, accountId: accountId, user: user)

                let layouts: [(tag: String, sidebar: Bool, docked: Bool)] = [
                    ("960-side", true, false),
                    ("960-noside", false, false),
                    ("960-dock", false, true),
                ]

                for layout in layouts {
                    await setLayout(user, width: 960, height: 868, sidebar: layout.sidebar, docked: layout.docked)
                    let isWide = !tv.isPreviewDocked && !tv.positionsActionsHaveOwnLine

                    // A. Stock row (`NVDA`, already has `Sell stop 172.00`): whole mark uncut, name & mark do not move when chosen, click on mark opens Orders.
                    user.store.setSelection(nil)
                    await user.settle()
                    let nvdaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "NVDA" })
                    posTV.scrollRowToVisible(nvdaIdx)
                    let nvdaNameBefore = try #require(recordRowCanvasDrawn(in: posTV, row: nvdaIdx).first { $0.text == "NVDA" }).frame
                    let nvdaChipBefore = try #require(overlayChip(in: posTV, row: nvdaIdx))
                    #expect(nvdaChipBefore.drawn.contains { $0.text.contains("172.00") && !$0.isCutOff }, "\(language) \(layout.tag) NVDA unselected: 172.00 must be whole")
                    assertCleanRowGeometry(in: posTV, row: nvdaIdx, context: "\(language) \(layout.tag) NVDA unselected")

                    user.store.setSelection(.position(id: "NVDA"))
                    await user.settle()
                    let nvdaNameAfter = try #require(recordRowCanvasDrawn(in: posTV, row: nvdaIdx).first { $0.text == "NVDA" }).frame
                    let nvdaChipAfter = try #require(overlayChip(in: posTV, row: nvdaIdx))
                    #expect(abs(nvdaNameAfter.minX - nvdaNameBefore.minX) <= 0.5 && abs(nvdaNameAfter.minY - nvdaNameBefore.minY) <= 0.5, "\(language) \(layout.tag) NVDA: name moved on select")
                    #expect(abs(nvdaChipAfter.frame.minX - nvdaChipBefore.frame.minX) <= 0.5 && abs(nvdaChipAfter.frame.minY - nvdaChipBefore.frame.minY) <= 0.5, "\(language) \(layout.tag) NVDA: mark moved on select")
                    assertCleanRowGeometry(in: posTV, row: nvdaIdx, context: "\(language) \(layout.tag) NVDA chosen")

                    // Click NVDA chip (on line 2 when docked, line 1 when wider) -> opens Orders!
                    user.clock.advance(by: .milliseconds(650))
                    let clickChipPt = pointInWindow(from: posTV, point: CGPoint(x: nvdaChipAfter.frame.midX, y: nvdaChipAfter.frame.midY), user: user)
                    try await user.click(.at(clickChipPt.x, clickChipPt.y))
                    await user.settle()
                    #expect(user.store.portfolioState.activeTab == .orders, "\(language) \(layout.tag): clicking working order chip must lead to Orders")
                    user.store.selectPortfolioTab(.positions)
                    await user.settle()

                    // B. Check all option rows in table use the SAME short-name form, and every option shows symbol + strike + right uncut,
                    //    with Halted & Adj tags uncut and VoiceOver speaking the full name.
                    let nvdaStock = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                    await setHalted(user, contract: nvdaStock, halted: true)

                    let targets: [(pos: Position, strikeText: String, expectHalted: Bool, expectAdj: Bool)] = [
                        (extraPositions[0], "5", false, false),
                        (extraPositions[1], "45", false, false),
                        (extraPositions[2], "1234.5", false, false),
                        (extraPositions[3], "175", true, true),
                    ]

                    // Verify uniform form across all option rows (same form index in `symbolTitleForms`).
                    var observedFormIndices: Set<Int> = []
                    for t in targets {
                        let rIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == t.pos.id })
                        posTV.scrollRowToVisible(rIdx)
                        let rowVM = tv.portfolioViewModel.positionsTab.rows[rIdx]
                        let canvas = recordRowCanvasDrawn(in: posTV, row: rIdx)
                        let nameEntry = try #require(
                            canvas.first { $0.text.contains(t.pos.contract.symbol) && $0.text.contains(t.strikeText) },
                            "\(language) \(layout.tag) \(t.pos.contract.symbol) \(t.strikeText): symbol & strike missing, saw \(canvas.map(\.text))"
                        )
                        #expect(!nameEntry.isCutOff, "\(language) \(layout.tag) \(nameEntry.text): option name cut off")
                        let rights = rightWord(for: t.pos.contract.option!.right, language: language)
                        #expect(rights.contains { nameEntry.text.contains($0) }, "\(language) \(layout.tag): right missing in '\(nameEntry.text)'")
                        observedFormIndices.insert(optionNameFormKind(of: nameEntry.text, language: language))
                        if t.expectHalted {
                            #expect(
                                canvas.contains { $0.text == haltedWord && !$0.isCutOff },
                                "\(language) \(layout.tag): Halted tag missing/cut on \(nameEntry.text) (haltedHelp=\(rowVM.haltedHelp ?? "nil"), isHalted=\(user.store.isTradingHalted(t.pos.contract)), symColW=\(posTV.tableColumns.first?.width ?? -1), canvas=\(canvas.map { "\($0.text)[\($0.isCutOff)]" }))"
                            )
                        }
                        if t.expectAdj {
                            #expect(canvas.contains { $0.text == adjWord && !$0.isCutOff }, "\(language) \(layout.tag): Adj tag missing/cut on \(nameEntry.text)")
                        }
                        // VoiceOver ALWAYS says the full contract name!
                        let spoken = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: rIdx) as? String ?? ""
                        #expect(spoken.contains(rowVM.symbolTitle), "\(language) \(layout.tag): VoiceOver must speak full name '\(rowVM.symbolTitle)', got '\(spoken)'")
                        // Tooltip carries full name whenever shortened!
                        if nameEntry.text != rowVM.symbolTitle {
                            let rr = posTV.rect(ofRow: rIdx)
                            let hPt = pointInWindow(from: posTV, point: CGPoint(x: rr.minX + 16, y: rr.minY + 18), user: user)
                            try await user.hover(over: .at(hPt.x, hPt.y))
                            #expect(posTV.toolTip?.contains(rowVM.symbolTitle) == true, "\(language) \(layout.tag): shortened tooltip must carry full name '\(rowVM.symbolTitle)', got '\(posTV.toolTip ?? "nil")'")
                        }
                        assertCleanRowGeometry(in: posTV, row: rIdx, context: "\(language) \(layout.tag) \(t.pos.contract.symbol) base")
                    }
                    // Rows that fit Form 2 share one uniform form (0..2); only rows that cannot fit Form 2 drop to Form 3 alone (`A195` round 3).
                    #expect(observedFormIndices.filter { $0 != 3 }.count <= 1, "\(language) \(layout.tag): option rows keeping their date must share one uniform form, got \(observedFormIndices)")
                    // Group subtotal rows (e.g. NVDA subtotal) must also stay uncut at narrow/docked widths.
                    for (subIdx, subRow) in tv.portfolioViewModel.positionsTab.rows.enumerated() where subRow.kind == .groupSubtotal {
                        posTV.scrollRowToVisible(subIdx)
                        assertCleanRowGeometry(in: posTV, row: subIdx, context: "\(language) \(layout.tag) subtotal \(subRow.symbolTitle)")
                    }
                    await setHalted(user, contract: nvdaStock, halted: false)

                    // C. Marks matrix on `optLongFive` (`GOOGL 1234.5 Call`):
                    //    1. Working order + second working order (`+1` badge)
                    //    2. `Exercise sent`
                    //    3. `Exercise of 1 sent`
                    //    4. `Lapse of 12 sent`
                    //    5. Combined `Exercise sent · Sell limit 99.00`
                    //    6. Combined `Lapse of 12 sent · Sell limit 99.00 +1`
                    let markCases: [(label: String, orders: Int, action: OptionExerciseAction?, qty: Int, expectedSubstrings: [String])] = [
                        ("order+more", 2, nil, 0, ["99.00", "+1"]),
                        ("exercise", 0, .exercise, 20, [expectedEx]),
                        ("exercise1", 0, .exercise, 1, [expectedEx1]),
                        ("lapse12", 0, .lapse, 12, [expectedLapse12]),
                        ("both", 1, .exercise, 20, [expectedEx, "99.00"]),
                        ("lapse12+order+more", 2, .lapse, 12, [expectedLapse12, "99.00", "+1"]),
                    ]

                    for mc in markCases {
                        await clearExercises(user)
                        try await cancelAllOrders(for: optLongFive, in: user)
                        if mc.orders >= 1 {
                            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: optLongFive, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 99.00, tif: .gtc))
                        }
                        if mc.orders >= 2 {
                            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: optLongFive, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 105.00, tif: .gtc))
                        }
                        await user.store.flushBrokerEvents()
                        if let act = mc.action {
                            await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: optLongFive, action: act, quantity: mc.qty), held: 20)
                        }
                        await user.settle()

                        let rIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == optLongFive.id })
                        posTV.scrollRowToVisible(rIdx)
                        let ctx = "\(language.rawValue) \(layout.tag) \(mc.label)"

                        // Unselected first
                        user.store.setSelection(nil)
                        await user.settle()
                        let hUn = posTV.rect(ofRow: rIdx).height
                        let expectedUnH: CGFloat = isWide ? 60 : 66
                        #expect(abs(hUn - expectedUnH) <= 0.5, "\(ctx) unselected: expected \(expectedUnH) pt, got \(hUn)")
                        let nameBefore = try #require(recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains("GOOGL") && $0.text.contains("1234.5") }).frame
                        let markFrameBefore: CGRect
                        if mc.orders > 0 {
                            let c = try #require(overlayChip(in: posTV, row: rIdx), "\(ctx) unselected: clickable chip missing")
                            markFrameBefore = c.frame
                            for sub in mc.expectedSubstrings {
                                #expect(c.drawn.contains { $0.text.contains(sub) && !$0.isCutOff }, "\(ctx) unselected: missing uncut '\(sub)' in \(c.drawn.map(\.text))")
                            }
                        } else {
                            let m = try #require(recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains(mc.expectedSubstrings[0]) }, "\(ctx) unselected: canvas mark missing")
                            markFrameBefore = m.frame
                            #expect(!m.isCutOff, "\(ctx) unselected: canvas mark cut off")
                        }
                        assertCleanRowGeometry(in: posTV, row: rIdx, context: "\(ctx) unselected")

                        // Chosen: name & mark MUST NOT move! Row stays 66 pt (or 60 wide) if buttons fit >= 8 pt away, else 96 pt with buttons on line 3!
                        user.store.setSelection(.position(id: optLongFive.id))
                        await user.settle()
                        posTV.scrollRowToVisible(rIdx)
                        let hCh = posTV.rect(ofRow: rIdx).height
                        if isWide {
                            #expect(abs(hCh - 60) <= 0.5, "\(ctx) chosen wide: expected 60 pt, got \(hCh)")
                        } else {
                            #expect(abs(hCh - 66) <= 0.5 || abs(hCh - 96) <= 0.5, "\(ctx) chosen narrow/docked: expected 66 or 96 pt, got \(hCh)")
                        }
                        let nameAfter = try #require(recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains("GOOGL") && $0.text.contains("1234.5") }).frame
                        let markFrameAfter: CGRect
                        if mc.orders > 0 {
                            let c = try #require(overlayChip(in: posTV, row: rIdx), "\(ctx) chosen: clickable chip missing")
                            markFrameAfter = c.frame
                            for sub in mc.expectedSubstrings {
                                #expect(c.drawn.contains { $0.text.contains(sub) && !$0.isCutOff }, "\(ctx) chosen: missing uncut '\(sub)' in \(c.drawn.map(\.text))")
                            }
                        } else {
                            let m = try #require(recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains(mc.expectedSubstrings[0]) }, "\(ctx) chosen: canvas mark missing")
                            markFrameAfter = m.frame
                            #expect(!m.isCutOff, "\(ctx) chosen: canvas mark cut off")
                        }
                        #expect(abs(nameAfter.minX - nameBefore.minX) <= 0.5 && abs(nameAfter.minY - nameBefore.minY) <= 0.5, "\(ctx): name moved on select \(nameBefore) -> \(nameAfter)")
                        #expect(abs(markFrameAfter.minX - markFrameBefore.minX) <= 0.5 && abs(markFrameAfter.minY - markFrameBefore.minY) <= 0.5, "\(ctx): mark moved on select \(markFrameBefore) -> \(markFrameAfter)")
                        let btns = overlayButtons(in: posTV, row: rIdx)
                        #expect(btns.count == 4, "\(ctx) chosen: all 4 buttons must be shown")
                        assertCleanRowGeometry(in: posTV, row: rIdx, context: "\(ctx) chosen")

                        // VoiceOver names full contract AND mark!
                        let rowVM = tv.portfolioViewModel.positionsTab.rows[rIdx]
                        let spoken = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: rIdx) as? String ?? ""
                        #expect(spoken.contains(rowVM.symbolTitle), "\(ctx): VoiceOver missing full name")
                        if mc.action != nil {
                            #expect(spoken.contains(mc.expectedSubstrings[0]), "\(ctx): VoiceOver missing exercise mark")
                        }
                        if mc.orders > 0 {
                            let spokenChips = (posTV.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
                            #expect(spokenChips.contains { ($0.accessibilityLabel() ?? "").contains("99.00") }, "\(ctx): VoiceOver chip missing order text")
                        }
                    }
                    await clearExercises(user)
                    try await cancelAllOrders(for: optLongFive, in: user)
                }
            }
        }
    }

    // MARK: - 2. A166 press rules on growth to 96 pt & shrinking, and scrolling to a chosen 96 pt last row

    @Test("2: A166 press rules hold for growth to 96 pt and shrinking, and scrolling to a chosen 96 pt last row shows all three lines")
    func a166GuardAt96PtAndLastRowScroll() async throws {
        try await AppUser.opensKeel(width: 960, height: 640) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)
            await setLayout(user, width: 960, height: 640, sidebar: false, docked: true)

            // 1. Last row (`TSLA Dec 18 340 Put`): give it a working order wider than 111 pt (`Sell limit 1,105.00`, the chips are narrower since A209) so chosen height = 96 pt!
            let tsla = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.kind == .option })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: tsla.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1105.00, tif: .gtc))
            await user.store.flushBrokerEvents()
            _ = await user.waits { tv.portfolioViewModel.positionsTab.rows.last?.workingOrderChipText != nil }
            await user.settle()
            let lastIdx = tv.portfolioViewModel.positionsTab.rows.count - 1
            #expect(tv.portfolioViewModel.positionsTab.rows[lastIdx].positionId == tsla.id)
            // Selecting last row grows it 66 -> 96 pt (`Sell limit 1,105.00` on line 2 + buttons on line 3) and scrolling shows ALL 3 lines!
            user.store.setSelection(.position(id: tsla.id))
            await user.settle()
            posTV.scrollRowToVisible(lastIdx)
            await user.settle()
            let lastRect = posTV.rect(ofRow: lastIdx)
            #expect(abs(lastRect.height - 96) <= 0.5, "Docked TSLA with working order chosen must be 96 pt, got \(lastRect.height)")
            #expect(posTV.visibleRect.minY <= lastRect.minY + 0.5 && posTV.visibleRect.maxY >= lastRect.maxY - 0.5, "Scrolling to chosen 96 pt last row must show all 3 lines: row=\(lastRect) vis=\(posTV.visibleRect)")
            let lastBtns = overlayButtons(in: posTV, row: lastIdx)
            #expect(lastBtns.count == 4 && lastBtns.allSatisfy { posTV.visibleRect.contains($0.frame) }, "All 4 line-3 buttons on last row must be fully visible")

            // 2. A166 press rules when row above grows 66 -> 96 pt (on selection or order arrival) and shrinks 96 -> 66 / 66 -> 36!
            // Choose row 1 (`AAPL`, 96 pt when chosen at 960 docked because `Sell limit 238.00` > 111 pt left of buttons).
            posTV.scrollRowToVisible(0)
            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "AAPL" })
            let msftIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == "MSFT" })
            user.store.setSelection(.position(id: "MSFT"))
            await user.settle()
            posTV.scrollRowToVisible(msftIdx)
            await user.settle()
            user.clock.advance(by: .milliseconds(650))

            // Hold mouseDown on MSFT's `Add…` button while `NVDA` (row 0, already 66 pt with order) grows or `AAPL` shrinks/grows:
            // Give `MSFT` (chosen, 66 pt) a working order while holding press on MSFT's line-2 `Add…` button -> MSFT grows 66 -> 96 pt (buttons drop to line 3!) -> press MUST NOT fire!
            let msftAddBtn = try #require(overlayButtons(in: posTV, row: msftIdx).first)
            let pressPt = pointInWindow(from: posTV, point: CGPoint(x: msftAddBtn.frame.midX, y: msftAddBtn.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt.x, pressPt.y))
            let msftContract = try #require(user.store.effectivePositions.first { $0.contract.symbol == "MSFT" }?.contract)
            let msftOrd = try await user.broker.placeOrder(BrokerOrderRequest(contract: msftContract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1520.00, tif: .gtc))
            await user.store.flushBrokerEvents()
            _ = await user.waits { abs(posTV.rect(ofRow: msftIdx).height - 96) <= 0.5 }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: msftIdx).height - 96) <= 0.5, "Chosen MSFT receiving working order at 960 docked must grow 66 -> 96 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while chosen row grew 66 -> 96 pt must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Growth to 96 pt moving buttons to line 3 must arm 0.6s guard")

            // Now hold mouseDown on MSFT's line-3 `Add…` button while cancelling its working order -> shrinks 96 -> 66 pt -> press MUST NOT fire!
            user.clock.advance(by: .milliseconds(650))
            let msftAddBtn3 = try #require(overlayButtons(in: posTV, row: msftIdx).first)
            let pressPt3 = pointInWindow(from: posTV, point: CGPoint(x: msftAddBtn3.frame.midX, y: msftAddBtn3.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt3.x, pressPt3.y))
            try await user.broker.cancelOrder(id: msftOrd.id)
            await user.store.flushBrokerEvents()
            _ = await user.waits { abs(posTV.rect(ofRow: msftIdx).height - 66) <= 0.5 }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: msftIdx).height - 66) <= 0.5, "Cancelling MSFT order must shrink 96 -> 66 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while chosen row shrank 96 -> 66 pt must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Shrinking from 96 -> 66 pt must arm 0.6s guard")
            _ = (accountId, aaplIdx)
        }
    }

    // MARK: - 3. Other marks audit: Outside Keel (narrow/docked Orders), Delayed (narrow/docked Positions)

    @Test("3: Outside Keel on narrow/docked Orders and Delayed on narrow/docked Positions stay visible whole (moving to line 2 when line 1 has no room)")
    func otherMarksStayVisibleInNarrowAndDocked() async throws {
        try await AppUser.opensKeel(width: 960, height: 868) { user in
            user.marketMoves = false
            let tv = table(user)
            let accountId = try #require(user.store.shownAccount)
            let loc = user.store.localizer
            let outsideWord = loc.string("portfolio.outsideKeelTag")
            let delayedWord = loc.string("phrase.delayed")

            // 1. Mark `TSLA` delayed and check Positions docked at 960: `Delayed` tag must be drawn whole (on line 2 if line 1 is full)!
            let tslaStock = try #require(user.store.equityOrIndexContract(forSymbol: "TSLA"))
            let tslaLast = user.store.quote(for: tslaStock)?.last ?? 346.0
            user.broker.publishForTests([.quoteUpdated(contractId: tslaStock.id, quote: Quote(
                symbol: "TSLA", last: tslaLast, bid: tslaLast - 0.1, ask: tslaLast + 0.1, previousClose: tslaLast - 2,
                feedKind: .delayed, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents()

            // 2. Add an outside-Keel working order (`clientId: 77 != 0`) and check Orders at 960 sidebar & 960 docked!
            let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let outsideOrd = try Order(
                id: "outside-keel-test", orderId: 99901, clientId: 77, accountId: accountId,
                contract: nvda, side: .sell, orderType: "LMT", totalQuantity: 10, limitPrice: 250.00,
                tif: .gtc, status: .submitted
            )
            user.broker.publishForTests([.orderUpdated(outsideOrd)])
            await user.store.flushBrokerEvents()
            await user.settle()

            for (label, sidebar, docked) in [("960-side", true, false), ("960-dock", false, true)] {
                await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)

                user.store.selectPortfolioTab(.positions)
                await user.settle()
                let tslaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.symbolTitle.contains("TSLA") })
                tv.positionsTableView.scrollRowToVisible(tslaIdx)
                let posDrawn = allRowDrawn(tv.positionsTableView, row: tslaIdx)
                #expect(posDrawn.contains { $0.text == delayedWord && !$0.isCutOff }, "\(label): Delayed tag must be drawn uncut on TSLA option, saw \(posDrawn.map(\.text))")

                user.store.selectPortfolioTab(.orders)
                await user.settle()
                let ordIdx = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.orderId == "outside-keel-test" })
                let ordDrawn = recordRowCanvasDrawn(in: tv.ordersTableView, row: ordIdx)
                #expect(ordDrawn.contains { $0.text == outsideWord && !$0.isCutOff }, "\(label): Outside Keel tag must be drawn uncut on Orders, saw \(ordDrawn.map(\.text))")
            }
        }
    }

    // MARK: - 4. Pictures `a195b-*` for visual inspection

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    @Test("4: Capture a195b-* pictures (960 and 960 docked, EN and ZH, dark and light, stocks and options with all marks, chosen and not)")
    func captureA195BPictures() async throws {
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

                // Add long NVDA Call, 5-letter GOOGL 1234.5 Call (Halted/Adj test), and 1-digit AMD 5 Call.
                let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: 920_170)
                let googlCall = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 920_234, tradingClass: "GOOGL1")
                let extras = [
                    try Position(id: nvdaCall.id, accountId: accountId, contract: nvdaCall, quantity: 15, averagePrice: 15.18, marketPrice: 15.05, previousClose: 15.20, dayPnL: -225, unrealizedPnL: -195),
                    try Position(id: googlCall.id, accountId: accountId, contract: googlCall, quantity: 15, averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 1050, unrealizedPnL: 1800),
                ]
                await publishPositions(user.store.effectivePositions + extras, accountId: accountId, user: user)

                for (placeTag, sidebar, docked) in [("960", true, false), ("960-dock", false, true)] {
                    await setLayout(user, width: 960, height: 868, sidebar: sidebar, docked: docked)

                    // 1. Order only (NVDA Call `Sell limit 60.00 +1`, GOOGL 1234.5 Adj `Sell limit 99.00`)
                    await clearExercises(user)
                    try await cancelAllOrders(for: nvdaCall, in: user)
                    try await cancelAllOrders(for: googlCall, in: user)
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc))
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 65.00, tif: .gtc))
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: googlCall, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 99.00, tif: .gtc))
                    await user.store.flushBrokerEvents()
                    await user.settle()
                    for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: nvdaCall.id)))] {
                        user.store.setSelection(sel)
                        if let idx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.positionId == nvdaCall.id }) {
                            tv.positionsTableView.scrollRowToVisible(idx)
                        }
                        try await saveBoth("a195b-\(placeTag)-\(langTag)-order-\(selTag)", size: size, user: user)
                    }

                    // 2. Exercise of 1 sent (NVDA Call) & Lapse of 12 sent (GOOGL 1234.5 Adj)
                    try await cancelAllOrders(for: nvdaCall, in: user)
                    try await cancelAllOrders(for: googlCall, in: user)
                    await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: nvdaCall, action: .exercise, quantity: 1), held: 15)
                    await user.store.noteSentExercise(OptionExerciseRequest(accountId: accountId, contract: googlCall, action: .lapse, quantity: 12), held: 15)
                    await user.settle()
                    for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: nvdaCall.id)))] {
                        user.store.setSelection(sel)
                        if let idx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.positionId == nvdaCall.id }) {
                            tv.positionsTableView.scrollRowToVisible(idx)
                        }
                        try await saveBoth("a195b-\(placeTag)-\(langTag)-exercise-\(selTag)", size: size, user: user)
                    }

                    // 3. Both together (`Exercise of 1 sent · Sell limit 60.00` -> 96 pt when chosen!)
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc))
                    await user.store.flushBrokerEvents()
                    await user.settle()
                    for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: nvdaCall.id)))] {
                        user.store.setSelection(sel)
                        if let idx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.positionId == nvdaCall.id }) {
                            tv.positionsTableView.scrollRowToVisible(idx)
                        }
                        try await saveBoth("a195b-\(placeTag)-\(langTag)-both-\(selTag)", size: size, user: user)
                    }
                }
            }
        }
    }
}
