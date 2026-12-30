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

/// A195: "The Mark of an Option's Row Stays in Sight" — real-window tests across wide (1440, 1700, 960 hidden sidebar),
/// narrow (960 with sidebar), and docked preview (960, 1440) in English and Simplified Chinese for working orders,
/// exercises, lapses, partial exercises, combined exercise + working order, halted & adjusted contracts, and A166 press safety.
@Suite("Using the app: A195 option row mark stays in sight", .serialized)
@MainActor
struct UsingOptionRowMarkA195Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func pointInWindow(from table: PortfolioCanvasNSTableView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = table.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func setWindowSize(_ user: AppUser, width: CGFloat, height: CGFloat) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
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

    private func setPreviewDocked(_ user: AppUser, docked: Bool) async {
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

    /// Drawn texts recorded inside `table` directly (excluding glass overlay subviews) so every `frame` is in `table` coordinates.
    private func recordRowCanvasDrawn(
        in table: PortfolioCanvasNSTableView,
        row: Int
    ) -> [DrawnText] {
        let rowRect = table.rect(ofRow: row)
        guard rowRect.width > 0, rowRect.height > 0 else { return [] }
        let wasChipsHidden = table.orderChipsOverlay.isHidden
        let wasBtnsHidden = table.rowActionsOverlay.isHidden
        table.orderChipsOverlay.isHidden = true
        table.rowActionsOverlay.isHidden = true
        defer {
            table.orderChipsOverlay.isHidden = wasChipsHidden
            table.rowActionsOverlay.isHidden = wasBtnsHidden
        }
        DrawnTextRecorder.start()
        if let rep = table.bitmapImageRepForCachingDisplay(in: rowRect) {
            table.cacheDisplay(in: rowRect, to: rep)
        }
        let all = DrawnTextRecorder.stop()
        return all.filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
    }

    private func overlayButtonEntries(
        in table: PortfolioCanvasNSTableView,
        row: Int
    ) -> [(frame: CGRect, drawn: Set<DrawnText>)] {
        let rowRect = table.rect(ofRow: row)
        return table.rowActionsOverlay.bodiesById.values.compactMap { body in
            guard !body.isHidden else { return nil }
            let frame = table.convert(body.bounds, from: body)
            guard rowRect.intersects(frame) else { return nil }
            return (frame, recordDrawn(in: body))
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    private func overlayChipEntry(
        in table: PortfolioCanvasNSTableView,
        row: Int
    ) -> (frame: CGRect, drawn: Set<DrawnText>)? {
        let rowRect = table.rect(ofRow: row)
        guard let body = table.orderChipsOverlay.bodiesById.values.first(where: { b in
            !b.isHidden && rowRect.intersects(table.convert(b.bounds, from: b))
        }) else {
            return nil
        }
        return (table.convert(body.bounds, from: body), recordDrawn(in: body))
    }

    /// Actual inked rectangle of a drawn text inside `row` (left-aligned in Symbol column, right-aligned in numeric columns).
    private func inkedRect(for text: DrawnText, in table: PortfolioCanvasNSTableView, tv: PortfolioTableView) -> CGRect {
        _ = tv
        let drawnW = min(text.frame.width, text.neededSize.width)
        let drawnH = min(text.frame.height, max(12, text.neededSize.height))
        let y = text.frame.midY - drawnH * 0.5
        let symMaxX = table.numberOfColumns > 0 ? table.rect(ofColumn: 0).maxX : 0
        if symMaxX > 0 && text.frame.minX >= symMaxX - 2 {
            return CGRect(x: text.frame.maxX - drawnW, y: y, width: drawnW, height: drawnH)
        }
        return CGRect(x: text.frame.minX, y: y, width: drawnW, height: drawnH)
    }

    /// Asserts no two drawn texts or overlay controls overlap inside `row` (in `table` coordinates).
    private func assertNoOverlap(
        in table: PortfolioCanvasNSTableView,
        tv: PortfolioTableView,
        row: Int,
        context: String
    ) {
        let canvasTexts = recordRowCanvasDrawn(in: table, row: row)
        let inked = canvasTexts.map { ($0, inkedRect(for: $0, in: table, tv: tv)) }
        let buttons = overlayButtonEntries(in: table, row: row)
        let chip = overlayChipEntry(in: table, row: row)

        // 1. Canvas text vs canvas text (e.g. name vs tags vs non-overlay chip vs figures).
        for i in 0..<inked.count {
            for j in (i + 1)..<inked.count {
                let (a, rectA) = inked[i], (b, rectB) = inked[j]
                let inter = rectA.intersection(rectB)
                #expect(
                    inter.isNull || inter.width < 1 || inter.height < 1,
                    "\(context): canvas texts overlap: '\(a.text)' \(rectA) vs '\(b.text)' \(rectB)"
                )
            }
        }
        // 2. Overlay chip vs canvas texts.
        if let chip {
            for (text, textRect) in inked {
                let inter = chip.frame.intersection(textRect)
                #expect(
                    inter.isNull || inter.width < 1 || inter.height < 1,
                    "\(context): overlay chip \(chip.frame) overlaps canvas text '\(text.text)' \(textRect)"
                )
            }
        }
        // 3. Overlay buttons vs canvas texts and overlay chip.
        for btn in buttons {
            for (text, textRect) in inked {
                let inter = btn.frame.intersection(textRect)
                #expect(
                    inter.isNull || inter.width < 1 || inter.height < 1,
                    "\(context): button \(btn.frame) overlaps canvas text '\(text.text)' \(textRect)"
                )
            }
            if let chip {
                let inter = btn.frame.intersection(chip.frame)
                #expect(
                    inter.isNull || inter.width < 1 || inter.height < 1,
                    "\(context): button \(btn.frame) overlaps overlay chip \(chip.frame)"
                )
            }
        }
        // 4. Overlay buttons vs each other.
        for i in 0..<buttons.count {
            for j in (i + 1)..<buttons.count {
                let inter = buttons[i].frame.intersection(buttons[j].frame)
                #expect(
                    inter.isNull || inter.width < 1 || inter.height < 1,
                    "\(context): buttons overlap: \(buttons[i].frame) vs \(buttons[j].frame)"
                )
            }
        }
    }

    private func buyLongOption(
        _ user: AppUser,
        underlying: String = "NVDA",
        expiry: String = "20261211",
        strike: Double = 170,
        quantity: Int = 3
    ) async throws -> Position {
        let call = try Contract.option(underlying: underlying, expiry: expiry, strike: strike, right: .call, conId: nil)
        _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: quantity))
        await user.store.flushBrokerEvents()
        let ok = await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == strike && $0.contract.symbol == underlying } }
        try #require(ok, "Long option position did not arrive")
        await user.settle()
        return try #require(user.store.effectivePositions.first { $0.contract.option?.strike == strike && $0.contract.symbol == underlying })
    }

    private func addAdjustedOptionPosition(_ user: AppUser) async throws -> Position {
        if let existing = user.store.effectivePositions.first(where: { $0.contract.isAdjustedOption }) {
            return existing
        }
        let adjContract = try Contract.option(
            underlying: "NVDA", expiry: "20261211", strike: 175, right: .call,
            multiplier: 100, conId: 999_175, tradingClass: "NVDA1"
        )
        let accountId = try #require(user.store.shownAccount)
        let adjPos = try Position(
            id: adjContract.id,
            accountId: accountId,
            contract: adjContract,
            quantity: 2,
            averagePrice: 12.40,
            marketPrice: 13.10,
            previousClose: 12.80,
            dayPnL: 60.0,
            unrealizedPnL: 140.0
        )
        let updated = user.store.effectivePositions + [adjPos]
        user.broker.publishForTests([.positionsUpdated(accountId: accountId, positions: updated)])
        await user.store.flushBrokerEvents()
        let ok = await user.waits { user.store.effectivePositions.contains { $0.contract.isAdjustedOption } }
        try #require(ok, "Adjusted option position did not arrive")
        await user.settle()
        return try #require(user.store.effectivePositions.first { $0.contract.isAdjustedOption })
    }

    private func setHalted(_ user: AppUser, symbol: String, halted: Bool) async throws {
        let stock = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
        let last = user.store.quote(for: stock)?.last ?? 180.0
        user.broker.publishForTests([.quoteUpdated(contractId: stock.id, quote: Quote(
            symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 2,
            isHalted: halted, feedKind: .live, lastTradeTimestamp: user.clock.now
        ))])
        await user.store.flushBrokerEvents()
        _ = await user.waits { user.store.isTradingHalted(stock) == halted }
        await user.settle()
    }

    private func rowIndex(for positionId: String, in tv: PortfolioTableView) -> Int? {
        tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == positionId }
    }

    private func scrollRowIntoView(_ table: PortfolioCanvasNSTableView, row: Int) {
        table.scrollRowToVisible(row)
        table.enclosingScrollView?.layoutSubtreeIfNeeded()
    }

    private func clearAllSentExercises(_ user: AppUser) async {
        let existing = user.store.trading.sentExercises
        for item in existing {
            await user.store.forgetSentExercise(item)
        }
        await user.settle()
    }

    private func cancelWorkingOrders(for contract: Contract, in user: AppUser) async throws {
        let matching = user.store.liveOpenOrders.filter { $0.contract.holdingKey == contract.holdingKey && $0.status.isWorking }
        for ord in matching {
            try await user.broker.cancelOrder(id: ord.id)
        }
        await user.store.flushBrokerEvents()
        _ = await user.waits { !user.store.liveOpenOrders.contains { $0.contract.holdingKey == contract.holdingKey && $0.status.isWorking } }
        await user.settle()
    }

    private func allDrawnTextsInRow(_ table: PortfolioCanvasNSTableView, row: Int) -> [DrawnText] {
        var list = recordRowCanvasDrawn(in: table, row: row)
        if let chip = overlayChipEntry(in: table, row: row) {
            list.append(contentsOf: chip.drawn)
        }
        for btn in overlayButtonEntries(in: table, row: row) {
            list.append(contentsOf: btn.drawn)
        }
        return list
    }

    private enum WideScenario: CaseIterable {
        case workingOrder
        case exerciseSent
        case lapseSent
        case exercisePart
        case exerciseAndOrder
        case haltedAndExercise
        case adjustedAndExercise
    }

    // MARK: - 1. Wide window (1440 and 1700, sidebar shown & hidden, EN & ZH)

    @Test("1: Wide 1440 and 1700 (sidebar shown/hidden, EN/ZH) keep option marks whole, on line 2 of a 60 pt row where Symbol cannot hold them beside the name, line-1 buttons, click/tooltip/VoiceOver, no scroll jump")
    func wideOptionRowMarksRestored() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let expectedExercise = loc.string("portfolio.tag.exerciseSent")
            let expectedExercise1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            let expectedLapse = loc.string("portfolio.tag.lapseSent")
            let expectedButtons = [
                loc.string("portfolio.action.addEllipsis"),
                loc.string("portfolio.action.reduceEllipsis"),
                loc.string("portfolio.action.close"),
                loc.string("portfolio.action.options"),
            ]

            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView

                let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 3)

                for (width, height) in [(CGFloat(1440), CGFloat(900)), (CGFloat(1700), CGFloat(1000))] {
                    await setWindowSize(user, width: width, height: height)
                    for sidebarOn in [true, false] {
                        await setSidebarVisible(user, visible: sidebarOn)
                        await setPreviewDocked(user, docked: false)

                        // Wide must not depend on selection.
                        user.store.setSelection(nil)
                        await user.settle()
                        #expect(tv.isPositionsWide, "\(language) \(Int(width)) side=\(sidebarOn): must be wide with nil selection")

                        for scenario in WideScenario.allCases {
                            await clearAllSentExercises(user)
                            try await cancelWorkingOrders(for: held.contract, in: user)
                            try await setHalted(user, symbol: "NVDA", halted: false)

                            let targetPos: Position
                            let expectedMarkSubstring: String
                            let expectClickableChip: Bool

                            switch scenario {
                            case .workingOrder:
                                targetPos = held
                                _ = try await user.broker.placeOrder(BrokerOrderRequest(
                                    contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                                ))
                                await user.store.flushBrokerEvents()
                                _ = await user.waits {
                                    tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == held.id }?.workingOrderChipText != nil
                                }
                                expectedMarkSubstring = "60.00"
                                expectClickableChip = true
                            case .exerciseSent:
                                targetPos = held
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 3),
                                    held: 3
                                )
                                expectedMarkSubstring = expectedExercise
                                expectClickableChip = false
                            case .lapseSent:
                                targetPos = held
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .lapse, quantity: 3),
                                    held: 3
                                )
                                expectedMarkSubstring = expectedLapse
                                expectClickableChip = false
                            case .exercisePart:
                                targetPos = held
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 1),
                                    held: 3
                                )
                                expectedMarkSubstring = expectedExercise1
                                expectClickableChip = false
                            case .exerciseAndOrder:
                                targetPos = held
                                _ = try await user.broker.placeOrder(BrokerOrderRequest(
                                    contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                                ))
                                await user.store.flushBrokerEvents()
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 3),
                                    held: 3
                                )
                                expectedMarkSubstring = expectedExercise
                                expectClickableChip = true
                            case .haltedAndExercise:
                                targetPos = held
                                try await setHalted(user, symbol: "NVDA", halted: true)
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 3),
                                    held: 3
                                )
                                expectedMarkSubstring = expectedExercise
                                expectClickableChip = false
                            case .adjustedAndExercise:
                                let adj = try await addAdjustedOptionPosition(user)
                                targetPos = adj
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: adj.accountId, contract: adj.contract, action: .exercise, quantity: 2),
                                    held: 2
                                )
                                expectedMarkSubstring = expectedExercise
                                expectClickableChip = false
                            }
                            await user.settle()

                            let rIdx = try #require(rowIndex(for: targetPos.id, in: tv))
                            scrollRowIntoView(posTV, row: rIdx)
                            let ctx = "\(language.rawValue) w=\(Int(width)) side=\(sidebarOn) \(scenario)"

                            // Check not chosen, chosen, and pointer on it.
                            for state in ["unselected", "chosen", "hovered"] {
                                if state == "unselected" {
                                    // The pointer leaves the rows: a row under the pointer has its buttons (`ROW-BUTTONS.md` §2).
                                    try await user.hover(over: .kind(KeelTabBar.self))
                                    user.store.setSelection(nil)
                                    await user.settle()
                                } else if state == "chosen" {
                                    user.store.setSelection(.position(id: targetPos.id))
                                    await user.settle()
                                } else {
                                    user.store.setSelection(nil)
                                    await user.settle()
                                    let rr = posTV.rect(ofRow: rIdx)
                                    let pt = pointInWindow(from: posTV, point: CGPoint(x: rr.minX + 30, y: rr.minY + 18), user: user)
                                    try await user.hover(over: .at(pt.x, pt.y))
                                    await user.settle()
                                }

                                #expect(tv.isPositionsWide, "\(ctx) \(state): must stay wide")
                                let rowRect = posTV.rect(ofRow: rIdx)
                                // A245 P1: Symbol's minimum holds the whole name, tags, and order/exercise mark on line 1 (36 pt).
                                #expect(abs(rowRect.height - 36) <= 0.5,
                                        "\(ctx) \(state): A245 P1 wide option row must stay 36 pt with the mark on line 1, got \(rowRect.height)")
                                let isTwoLine = false
                                let markLineMinY = rowRect.minY
                                let markLineMaxY = rowRect.minY + 36.5

                                let drawn = allDrawnTextsInRow(posTV, row: rIdx)
                                let markDrawn = drawn.first { $0.text.contains(expectedMarkSubstring) }
                                #expect(markDrawn != nil, "\(ctx) \(state): missing mark '\(expectedMarkSubstring)', saw \(drawn.map(\.text))")
                                #expect(markDrawn?.isCutOff == false, "\(ctx) \(state): mark '\(markDrawn?.text ?? "")' cut off")
                                if scenario == .exerciseAndOrder {
                                    #expect(markDrawn?.text.contains("60.00") == true, "\(ctx) \(state): combined wide mark must show order whole, got '\(markDrawn?.text ?? "")'")
                                }

                                // Contract name on line 1: whole and uncut (uses short-name form when sharing 168 pt Symbol with Halted or Adj).
                                let nameText = tv.portfolioViewModel.positionsTab.rows[rIdx].symbolTitle
                                if scenario == .haltedAndExercise || scenario == .adjustedAndExercise {
                                    let strikeStr = scenario == .adjustedAndExercise ? "175" : "170"
                                    let nameDrawn = drawn.first { $0.text.contains("NVDA") && $0.text.contains(strikeStr) }
                                    #expect(nameDrawn != nil && nameDrawn?.isCutOff == false, "\(ctx) \(state): contract name must be uncut, saw \(drawn.map(\.text))")
                                    if scenario == .haltedAndExercise {
                                        let haltedTag = loc.string("trade.halted")
                                        #expect(drawn.contains { $0.text == haltedTag && !$0.isCutOff }, "\(ctx) \(state): Halted tag must be drawn uncut")
                                    } else {
                                        let adjTag = loc.string("options.tag.adjusted")
                                        #expect(drawn.contains { $0.text == adjTag && !$0.isCutOff }, "\(ctx) \(state): Adj tag must be drawn uncut")
                                    }
                                } else {
                                    let nameDrawn = drawn.first { $0.text == nameText }
                                    #expect(nameDrawn != nil && nameDrawn?.isCutOff == false, "\(ctx) \(state): contract name '\(nameText)' cut or missing")
                                }

                                // In-row buttons appear ONLY on hover (never on an unhovered selected/unselected row, `ROW-BUTTONS.md` §5).
                                let btns = overlayButtonEntries(in: posTV, row: rIdx)
                                if state == "hovered" {
                                    let titles = btns.flatMap { $0.drawn.map(\.text) }
                                    #expect(btns.count == 4, "\(ctx) \(state): all 4 buttons must be shown, got \(titles)")
                                    for expectedTitle in expectedButtons {
                                        #expect(titles.contains(expectedTitle), "\(ctx) \(state): missing button '\(expectedTitle)' in \(titles)")
                                    }
                                    for b in btns {
                                        #expect(b.frame.maxY <= rowRect.minY + 36.5, "\(ctx) \(state): hover buttons must stand in line 1, got \(b.frame) in \(rowRect)")
                                    }
                                } else {
                                    #expect(btns.isEmpty, "\(ctx) \(state): unhovered row must have no buttons")
                                }

                                // Chip position: line 2 (y >= rowRect.minY + 32).
                                if expectClickableChip {
                                    let chip = try #require(overlayChipEntry(in: posTV, row: rIdx), "\(ctx) \(state): clickable chip missing")
                                    #expect(chip.frame.minY >= markLineMinY && chip.frame.maxY <= markLineMaxY,
                                            "\(ctx) \(state): wide option chip must sit on line \(isTwoLine ? 2 : 1), got \(chip.frame) in \(rowRect)")
                                } else {
                                    #expect(overlayChipEntry(in: posTV, row: rIdx) == nil, "\(ctx) \(state): exercise-only mark must not be clickable order chip")
                                    let canvasMark = try #require(
                                        recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains(expectedMarkSubstring) },
                                        "\(ctx) \(state): canvas exercise mark missing"
                                    )
                                    #expect(canvasMark.frame.minY >= markLineMinY && canvasMark.frame.maxY <= markLineMaxY,
                                            "\(ctx) \(state): wide exercise mark must sit on line \(isTwoLine ? 2 : 1), got \(canvasMark.frame) in \(rowRect)")
                                }

                                // VoiceOver names contract and exercise/order.
                                let spoken = posTV.tableView(posTV, objectValueFor: posTV.tableColumns[0], row: rIdx) as? String ?? ""
                                if scenario != .workingOrder {
                                    #expect(spoken.contains(expectedMarkSubstring), "\(ctx) \(state): VoiceOver must speak '\(expectedMarkSubstring)', got '\(spoken)'")
                                }

                                assertNoOverlap(in: posTV, tv: tv, row: rIdx, context: "\(ctx) \(state)")
                            }

                            // Verify clearing & re-sending exercise in wide mode stays 36 pt (A245 P1) and never jumps the scroll origin.
                            if width == 1440 && sidebarOn && scenario == .exerciseSent {
                                await clearAllSentExercises(user)
                                await user.settle()
                                let originBefore = posTV.enclosingScrollView?.contentView.bounds.origin ?? .zero
                                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5, "\(ctx): cleared row must stay 36 pt")
                                await user.store.noteSentExercise(
                                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 3),
                                    held: 3
                                )
                                await user.settle()
                                let originAfter = posTV.enclosingScrollView?.contentView.bounds.origin ?? .zero
                                #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5, "\(ctx): A245 P1 re-sent exercise stays 36 pt on line 1")
                                #expect(abs(originAfter.y - originBefore.y) <= 0.5, "\(ctx): re-sent exercise must not jump list scroll origin: \(originBefore) -> \(originAfter)")
                            }

                            // Clicking working order chip jumps to Orders; exercise-only does not.
                            if width == 1440 && sidebarOn && (scenario == .workingOrder || scenario == .exerciseSent) {
                                user.store.setSelection(nil)
                                await user.settle()
                                user.clock.advance(by: .milliseconds(650))
                                let targetFrame: CGRect
                                if expectClickableChip {
                                    targetFrame = try #require(overlayChipEntry(in: posTV, row: rIdx)).frame
                                } else {
                                    targetFrame = try #require(
                                        recordRowCanvasDrawn(in: posTV, row: rIdx).first { $0.text.contains(expectedMarkSubstring) }
                                    ).frame
                                }
                                let chipPt = pointInWindow(from: posTV, point: CGPoint(x: targetFrame.midX, y: targetFrame.midY), user: user)
                                try await user.click(.at(chipPt.x, chipPt.y))
                                await user.settle()
                                if expectClickableChip {
                                    #expect(user.store.portfolioState.activeTab == .orders, "\(ctx): clicking working order chip must jump to Orders")
                                    user.store.selectPortfolioTab(.positions)
                                    await user.settle()
                                } else {
                                    #expect(user.store.portfolioState.activeTab == .positions, "\(ctx): clicking exercise-only mark must stay on Positions")
                                }
                            }
                        }
                        // Remove temporary adjusted option so subsequent wide iterations test standard unadjusted rows.
                        if user.store.effectivePositions.contains(where: { $0.contract.isAdjustedOption }),
                           let accountId = user.store.shownAccount {
                            let withoutAdj = user.store.effectivePositions.filter { !$0.contract.isAdjustedOption }
                            user.broker.publishForTests([.positionsUpdated(accountId: accountId, positions: withoutAdj)])
                            await user.store.flushBrokerEvents()
                            _ = await user.waits { !user.store.effectivePositions.contains { $0.contract.isAdjustedOption } }
                            await user.settle()
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. Narrow 960 (sidebar shown & hidden, EN & ZH)

    @Test("2: At 960 (sidebar shown/hidden, EN/ZH), working orders follow A165 when narrow and pre-A165 when wide, while sent exercise/lapse is always whole")
    func narrow960OptionRowMarksAndExerciseAlwaysShown() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let expectedExercise = loc.string("portfolio.tag.exerciseSent")
            let expectedExercise1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            let expectedLapse = loc.string("portfolio.tag.lapseSent")
            let expectedButtons = [
                loc.string("portfolio.action.addEllipsis"),
                loc.string("portfolio.action.reduceEllipsis"),
                loc.string("portfolio.action.close"),
                loc.string("portfolio.action.options"),
            ]

            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView

                let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 3)

                for sidebarOn in [true, false] {
                    await setSidebarVisible(user, visible: sidebarOn)
                    await setPreviewDocked(user, docked: false)

                    // A. Working order only
                    await clearAllSentExercises(user)
                    try await cancelWorkingOrders(for: held.contract, in: user)
                    try await setHalted(user, symbol: "NVDA", halted: false)
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(
                        contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                    ))
                    await user.store.flushBrokerEvents()
                    _ = await user.waits { tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == held.id }?.workingOrderChipText != nil }
                    await user.settle()

                    let rIdx = try #require(rowIndex(for: held.id, in: tv))
                    scrollRowIntoView(posTV, row: rIdx)
                    let ctxOrder = "\(language.rawValue) 960 side=\(sidebarOn) order"
                    user.store.setSelection(nil)
                    await user.settle()
                    // A245 P1: NVDA option + working order fits <= 60% of tableW at 960, so it stays on line 1 (36 pt).
                    #expect(abs(posTV.rect(ofRow: rIdx).height - 36) <= 0.5, "\(ctxOrder): A245 P1 option order row must stay 36 pt on line 1, got \(posTV.rect(ofRow: rIdx).height)")
                    let drawn = allDrawnTextsInRow(posTV, row: rIdx)
                    #expect(drawn.contains { $0.text.contains("60.00") && !$0.isCutOff }, "\(ctxOrder): working order 60.00 must be drawn whole")

                    // B. Exercise sent, Lapse sent, Exercise of 1 sent, Exercise + working order, Halted + exercise, Adjusted + exercise
                    let cases: [(name: String, useAdjusted: Bool, action: OptionExerciseAction, qty: Int, withOrder: Bool, halted: Bool, expectedWord: String)] = [
                        ("exercise", false, .exercise, 3, false, false, expectedExercise),
                        ("lapse", false, .lapse, 3, false, false, expectedLapse),
                        ("part1", false, .exercise, 1, false, false, expectedExercise1),
                        ("both", false, .exercise, 3, true, false, expectedExercise),
                        ("halted", false, .exercise, 3, false, true, expectedExercise),
                        ("adjusted", true, .exercise, 2, false, false, expectedExercise),
                    ]

                    for c in cases {
                        await clearAllSentExercises(user)
                        try await cancelWorkingOrders(for: held.contract, in: user)
                        try await setHalted(user, symbol: "NVDA", halted: c.halted)
                        let targetPos = c.useAdjusted ? try await addAdjustedOptionPosition(user) : held
                        if c.withOrder {
                            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                                contract: targetPos.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                            ))
                            await user.store.flushBrokerEvents()
                        }
                        await user.store.noteSentExercise(
                            OptionExerciseRequest(accountId: targetPos.accountId, contract: targetPos.contract, action: c.action, quantity: c.qty),
                            held: targetPos.quantity
                        )
                        await user.settle()

                        let idx = try #require(rowIndex(for: targetPos.id, in: tv))
                        scrollRowIntoView(posTV, row: idx)
                        let ctx = "\(language.rawValue) 960 side=\(sidebarOn) \(c.name)"

                        for state in ["unselected", "chosen", "hovered"] {
                            if state == "unselected" {
                                try await user.hover(over: .kind(KeelTabBar.self))
                                user.store.setSelection(nil)
                                await user.settle()
                            } else if state == "chosen" {
                                user.store.setSelection(.position(id: targetPos.id))
                                await user.settle()
                            } else {
                                user.store.setSelection(nil)
                                await user.settle()
                                let rr = posTV.rect(ofRow: idx)
                                let pt = pointInWindow(from: posTV, point: CGPoint(x: rr.minX + 30, y: rr.minY + 18), user: user)
                                try await user.hover(over: .at(pt.x, pt.y))
                                await user.settle()
                            }

                            let rowRect = posTV.rect(ofRow: idx)
                            // A245 P1: every case here is <= 60% of tableW at 960, so the mark stands whole on line 1 (36 pt).
                            let expectedH: CGFloat = 36
                            #expect(abs(rowRect.height - expectedH) <= 0.5, "\(ctx) \(state): expected height \(expectedH), got \(rowRect.height)")

                            let drawn = allDrawnTextsInRow(posTV, row: idx)
                            let markDrawn = drawn.first { $0.text.contains(c.expectedWord) }
                            #expect(markDrawn != nil, "\(ctx) \(state): exercise mark '\(c.expectedWord)' MUST be written on row, saw \(drawn.map(\.text))")
                            if !c.withOrder {
                                #expect(markDrawn?.isCutOff == false, "\(ctx) \(state): exercise mark '\(markDrawn?.text ?? "")' must NOT be cut off")
                            } else {
                                // Exercise part itself must be whole; only the working-order part may shorten or drop.
                                if let chip = overlayChipEntry(in: posTV, row: idx) {
                                    let minExerciseW = KeelTagView.measuredSize(for: KeelTagModel(text: c.expectedWord, tone: .orderChip)).width
                                    #expect(chip.frame.width + 0.5 >= minExerciseW, "\(ctx) \(state): chip width \(chip.frame.width) too small for '\(c.expectedWord)' (\(minExerciseW))")
                                }
                            }

                            // A225 FINAL: buttons appear ONLY on hover inside line 1 (never on unhovered selected rows, never growing rows).
                            let btns = overlayButtonEntries(in: posTV, row: idx)
                            if state == "hovered" {
                                let titles = btns.flatMap { $0.drawn.map(\.text) }
                                #expect(btns.count == 4, "\(ctx) \(state): all 4 buttons must be present, got \(titles)")
                                for expectedTitle in expectedButtons {
                                    #expect(titles.contains(expectedTitle), "\(ctx) \(state): missing button '\(expectedTitle)'")
                                }
                                for b in btns {
                                    #expect(b.frame.maxY <= rowRect.minY + 36.5, "\(ctx) \(state): hover buttons stand on line 1, got \(b.frame)")
                                }
                            } else {
                                #expect(btns.isEmpty, "\(ctx) \(state): unhovered row must show no buttons")
                            }

                            assertNoOverlap(in: posTV, tv: tv, row: idx, context: "\(ctx) \(state)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Docked preview at 960 and 1440 (EN & ZH), including chosen line-2 vs line-1 fallback

    @Test("3: Beside docked preview at 960 and 1440 (EN & ZH), sent exercise/lapse always stands whole with >= 8 pt gap or line-1 name fallback + tooltip")
    func dockedPreview960And1440OptionRowMarks() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let expectedExercise = loc.string("portfolio.tag.exerciseSent")
            let expectedExercise1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            let expectedExercise3 = loc.format("portfolio.tag.exerciseSentSome", "3")
            let expectedLapse = loc.string("portfolio.tag.lapseSent")
            let expectedButtons = [
                loc.string("portfolio.action.addEllipsis"),
                loc.string("portfolio.action.reduceEllipsis"),
                loc.string("portfolio.action.close"),
                loc.string("portfolio.action.options"),
            ]

            try await AppUser.opensKeel(width: 960, height: 868, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                let posTV = tv.positionsTableView

                let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 5)

                for (width, height) in [(CGFloat(960), CGFloat(868)), (CGFloat(1440), CGFloat(900))] {
                    await setWindowSize(user, width: width, height: height)
                    let colsUndocked = tv.visiblePositionColumns
                    let widthsUndocked = tv.positionsTrackWidths.map(\.width)
                    await setPreviewDocked(user, docked: true)
                    #expect(user.store.peekPanelViewModel().isDocked, "\(language) \(Int(width)): preview must be docked")
                    // A225 Part 2: docked preview covers the page directly without narrowing or dropping columns.
                    #expect(tv.visiblePositionColumns == colsUndocked)
                    #expect(tv.positionsTrackWidths.map(\.width) == widthsUndocked)
                    // A245 P1: NVDA option marks are <= 60% of tableW at 960 and 1440, so rows stay 36 pt on line 1.
                    let expectedRowH: CGFloat = 36

                    // A. Working order only keeps 36 pt on line 1, never changed by docked preview.
                    await clearAllSentExercises(user)
                    try await cancelWorkingOrders(for: held.contract, in: user)
                    try await setHalted(user, symbol: "NVDA", halted: false)
                    _ = try await user.broker.placeOrder(BrokerOrderRequest(
                        contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                    ))
                    await user.store.flushBrokerEvents()
                    _ = await user.waits { tv.portfolioViewModel.positionsTab.rows.first { $0.positionId == held.id }?.workingOrderChipText != nil }
                    await user.settle()
                    let ordIdx = try #require(rowIndex(for: held.id, in: tv))
                    user.store.setSelection(nil)
                    await user.settle()
                    #expect(abs(posTV.rect(ofRow: ordIdx).height - expectedRowH) <= 0.5, "\(language) \(Int(width)) docked working order height")
                    let ordDrawn = allDrawnTextsInRow(posTV, row: ordIdx)
                    #expect(ordDrawn.contains { $0.text.contains("60.00") && !$0.isCutOff }, "\(language) \(Int(width)) docked working order must be whole")

                    // B. Exercise / lapse variants
                    let cases: [(name: String, useAdjusted: Bool, action: OptionExerciseAction, qty: Int, withOrder: Bool, halted: Bool, expectedWord: String)] = [
                        ("exercise", false, .exercise, 5, false, false, expectedExercise),
                        ("lapse", false, .lapse, 5, false, false, expectedLapse),
                        ("part1", false, .exercise, 1, false, false, expectedExercise1),
                        ("part3", false, .exercise, 3, false, false, expectedExercise3),
                        ("both", false, .exercise, 5, true, false, expectedExercise),
                        ("halted", false, .exercise, 5, false, true, expectedExercise),
                        ("adjusted", true, .exercise, 2, false, false, expectedExercise),
                    ]

                    for c in cases {
                        await clearAllSentExercises(user)
                        try await cancelWorkingOrders(for: held.contract, in: user)
                        try await setHalted(user, symbol: "NVDA", halted: c.halted)
                        let targetPos = c.useAdjusted ? try await addAdjustedOptionPosition(user) : held
                        if c.withOrder {
                            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                                contract: targetPos.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                            ))
                            await user.store.flushBrokerEvents()
                        }
                        await user.store.noteSentExercise(
                            OptionExerciseRequest(accountId: targetPos.accountId, contract: targetPos.contract, action: c.action, quantity: c.qty),
                            held: targetPos.quantity
                        )
                        await user.settle()

                        let idx = try #require(rowIndex(for: targetPos.id, in: tv))
                        scrollRowIntoView(posTV, row: idx)
                        let ctx = "\(language.rawValue) docked w=\(Int(width)) \(c.name)"

                        for chosen in [false, true] {
                            user.store.setSelection(chosen ? .position(id: targetPos.id) : nil)
                            await user.settle()

                            let rowRect = posTV.rect(ofRow: idx)
                            #expect(abs(rowRect.height - expectedRowH) <= 0.5, "\(ctx) chosen=\(chosen): height must stay \(expectedRowH) pt, got \(rowRect.height)")

                            let drawn = allDrawnTextsInRow(posTV, row: idx)
                            let markDrawn = drawn.first { $0.text.contains(c.expectedWord) }
                            #expect(markDrawn != nil, "\(ctx) chosen=\(chosen): exercise mark '\(c.expectedWord)' missing, saw \(drawn.map(\.text))")
                            #expect(markDrawn?.isCutOff == false, "\(ctx) chosen=\(chosen): mark '\(markDrawn?.text ?? "")' must not be cut off")
                            if c.withOrder {
                                #expect(markDrawn?.text.contains("60.00") == true, "\(ctx) chosen=\(chosen): combined mark must show order whole on line 2, got '\(markDrawn?.text ?? "")'")
                            }

                            // Hovering the exposed left end of the row brings the 4 buttons onto line 1 without growing the row.
                            if chosen {
                                let hoverPt = pointInWindow(from: posTV, point: CGPoint(x: rowRect.minX + 24, y: rowRect.minY + 18), user: user)
                                try await user.hover(over: .at(hoverPt.x, hoverPt.y))
                                let btns = overlayButtonEntries(in: posTV, row: idx)
                                let titles = btns.flatMap { $0.drawn.map(\.text) }
                                #expect(btns.count == 4, "\(ctx): all 4 hover buttons must be shown, got \(titles)")
                                for expectedTitle in expectedButtons {
                                    #expect(titles.contains(expectedTitle), "\(ctx): missing button '\(expectedTitle)'")
                                }
                                for b in btns {
                                    #expect(b.frame.maxY <= rowRect.minY + 36.5, "\(ctx): hover buttons stand in line 1, got \(b.frame)")
                                }
                                // Move pointer away so next iteration starts unhovered.
                                try await user.hover(over: .at(20, 20))
                            }

                            assertNoOverlap(in: posTV, tv: tv, row: idx, context: "\(ctx) chosen=\(chosen)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. A166 press rules on exercise/order row growth and shrink

    @Test("4: A166 press rules (release-only, same-row, 0.6s post-move guard) hold when a >60% row grows or shrinks from exercise or working order, while normal 1440 rows stay 36 pt (A245 P1)")
    func a166PressSafetyOnExerciseAndOrderGrowthShrink() async throws {
        // A. Narrow 960 with sidebar: a single >60% exception row above grows 36 -> 66 on exercise/order and shrinks 66 -> 36 when cleared/worked on.
        try await AppUser.opensKeel(width: 960, height: 868) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)

            // Long adjusted option row (`~341 pt <= 60%` of 628 with orders alone, `~327 pt <= 60%` with lapse alone,
            // `~424–444 pt > 60%` when both are present) so adding/removing lapse or order grows 36 -> 66 and shrinks 66 -> 36.
            // Uses underlying NVDA with permanent `Adj` tag (`NVDA1`) so no transient halt quote is needed and AAPL/MSFT stand below it.
            let longOpt = try Contract.option(underlying: "NVDA", expiry: "20271218", strike: 1234.5, right: .call, conId: 919_234, tradingClass: "NVDA1")
            let held = try Position(
                id: longOpt.id, accountId: accountId, contract: longOpt, quantity: 15,
                averagePrice: 18.0, marketPrice: 19.2, previousClose: 18.5, dayPnL: 60, unrealizedPnL: 120
            )
            user.broker.publishForTests([
                .positionsUpdated(accountId: accountId, positions: user.store.effectivePositions + [held])
            ])
            await user.store.flushBrokerEvents()
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 999.00, tif: .gtc
            ))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1005.00, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            _ = await user.waits { rowIndex(for: held.id, in: tv).map { tv.portfolioViewModel.positionsTab.rows[$0].workingOrderMoreBadge == "+1" } == true }
            await user.settle()
            let heldIdx = try #require(rowIndex(for: held.id, in: tv))
            #expect(abs(posTV.rect(ofRow: heldIdx).height - 36) <= 0.5, "Base candidate row with orders alone starts 36 pt (<=60%)")
            // Pick a position row strictly below `held` so `held`'s growth/shrink shifts it vertically.
            let belowIdx = try #require(tv.portfolioViewModel.positionsTab.rows.indices.first {
                $0 > heldIdx && tv.portfolioViewModel.positionsTab.rows[$0].kind == .position
            })
            let belowId = try #require(tv.portfolioViewModel.positionsTab.rows[belowIdx].positionId)

            user.store.setSelection(.position(id: belowId))
            await user.settle()
            user.clock.advance(by: .milliseconds(650))

            // 1. Hover below row to reveal Add… on line 1, hold mouseDown, then send lapse on `held` above -> row shifts down 30 pt -> mouseUp must NOT fire!
            let belowRect1 = posTV.rect(ofRow: belowIdx)
            let belowHover1 = pointInWindow(from: posTV, point: CGPoint(x: belowRect1.minX + 30, y: belowRect1.midY), user: user)
            try await user.hover(over: .at(belowHover1.x, belowHover1.y))
            let addBtn1 = try #require(overlayButtonEntries(in: posTV, row: belowIdx).first)
            let pressPt1 = pointInWindow(from: posTV, point: CGPoint(x: addBtn1.frame.midX, y: addBtn1.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt1.x, pressPt1.y))
            let sent = await user.store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .lapse, quantity: 12),
                held: 15
            )
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx).height - 66) <= 0.5, "Lapse sent on >60% row must grow row above to 66 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while row above grew for exercise must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Row moving due to sent exercise must arm 0.6s guard")

            // Clicking within 0.6s is swallowed; after 0.61s acts.
            user.clock.advance(by: .milliseconds(300))
            let belowRectGrow = posTV.rect(ofRow: belowIdx)
            let belowHoverGrow = pointInWindow(from: posTV, point: CGPoint(x: belowRectGrow.minX + 30, y: belowRectGrow.midY), user: user)
            try await user.hover(over: .at(belowHoverGrow.x, belowHoverGrow.y))
            let addBtnAfterGrow = try #require(overlayButtonEntries(in: posTV, row: belowIdx).first)
            let clickPtGrow = pointInWindow(from: posTV, point: CGPoint(x: addBtnAfterGrow.frame.midX, y: addBtnAfterGrow.frame.midY), user: user)
            try await user.click(.at(clickPtGrow.x, clickPtGrow.y))
            await user.settle()
            #expect(tv.performedControlCount == 0, "Click within 0.6s after exercise growth must be guarded")

            user.clock.advance(by: .milliseconds(350))
            try await user.hover(over: .at(clickPtGrow.x, clickPtGrow.y))
            try await user.click(.at(clickPtGrow.x, clickPtGrow.y))
            #expect(await user.nowSees(.kind(OrderFormView.self)), "Click after 0.6s guard expires must act")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 2. Hold mouseDown on below row's Add… button, then exercise is refused (forgotten) -> row above shrinks 66 -> 36 -> mouseUp must NOT fire!
            user.clock.advance(by: .milliseconds(650))
            let heldIdx2 = try #require(rowIndex(for: held.id, in: tv))
            let belowIdx2 = try #require(rowIndex(for: belowId, in: tv))
            scrollRowIntoView(posTV, row: belowIdx2)
            let belowRect2 = posTV.rect(ofRow: belowIdx2)
            let belowHover2 = pointInWindow(from: posTV, point: CGPoint(x: belowRect2.minX + 30, y: belowRect2.midY), user: user)
            try await user.hover(over: .at(belowHover2.x, belowHover2.y))
            let addBtn2 = try #require(overlayButtonEntries(in: posTV, row: belowIdx2).first)
            let pressPt2 = pointInWindow(from: posTV, point: CGPoint(x: addBtn2.frame.midX, y: addBtn2.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt2.x, pressPt2.y))
            await user.store.forgetSentExercise(sent)
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx2).height - 36) <= 0.5, "Cleared exercise must shrink row above to 36 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while row above shrank after exercise refused must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Row moving due to cleared exercise must arm 0.6s guard")

            // 3. Exercise worked on by IBKR (broker reduces held quantity 15 -> 3 for a qty-12 lapse) -> row above shrinks 66 -> 36 -> mouseUp must NOT fire!
            _ = await user.store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .lapse, quantity: 12),
                held: 15
            )
            await user.settle()
            let heldIdx3 = try #require(rowIndex(for: held.id, in: tv))
            let belowIdx3 = try #require(rowIndex(for: belowId, in: tv))
            #expect(abs(posTV.rect(ofRow: heldIdx3).height - 66) <= 0.5, "Partial lapse on >60% row must grow row above to 66 pt")
            user.clock.advance(by: .milliseconds(650))
            scrollRowIntoView(posTV, row: belowIdx3)
            let belowRect3 = posTV.rect(ofRow: belowIdx3)
            let belowHover3 = pointInWindow(from: posTV, point: CGPoint(x: belowRect3.minX + 30, y: belowRect3.midY), user: user)
            try await user.hover(over: .at(belowHover3.x, belowHover3.y))
            let addBtn3 = try #require(overlayButtonEntries(in: posTV, row: belowIdx3).first)
            let pressPt3 = pointInWindow(from: posTV, point: CGPoint(x: addBtn3.frame.midX, y: addBtn3.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt3.x, pressPt3.y))
            let workedPositions = user.store.effectivePositions.map { pos -> Position in
                guard pos.id == held.id else { return pos }
                return (try? Position(
                    id: pos.id,
                    accountId: pos.accountId,
                    contract: pos.contract,
                    quantity: 3,
                    averagePrice: pos.averagePrice,
                    marketPrice: pos.marketPrice,
                    previousClose: pos.previousClose,
                    dayPnL: pos.dayPnL,
                    unrealizedPnL: pos.unrealizedPnL
                )) ?? pos
            }
            user.broker.publishForTests([.positionsUpdated(accountId: held.accountId, positions: workedPositions)])
            await user.store.flushBrokerEvents()
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx3).height - 36) <= 0.5, "Worked-on lapse (qty reduced 15 -> 3) must shrink row above to 36 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while row above shrank after exercise worked on must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Row moving when exercise is worked on must arm 0.6s guard")

            // 4. Working order arrives on >60% row (with lapse standing) while holding mouseDown on below row -> grows 36 -> 66 -> invalidated,
            //    and cancel shrinks 66 -> 36 -> invalidated!
            try await cancelWorkingOrders(for: held.contract, in: user)
            _ = await user.store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .lapse, quantity: 2),
                held: 3
            )
            await user.settle()
            let heldIdx4 = try #require(rowIndex(for: held.id, in: tv))
            let belowIdx4 = try #require(rowIndex(for: belowId, in: tv))
            #expect(abs(posTV.rect(ofRow: heldIdx4).height - 36) <= 0.5, "Candidate row with lapse alone stays 36 pt (<=60%)")
            user.clock.advance(by: .milliseconds(650))
            scrollRowIntoView(posTV, row: belowIdx4)
            let belowRect4 = posTV.rect(ofRow: belowIdx4)
            let belowHover4 = pointInWindow(from: posTV, point: CGPoint(x: belowRect4.minX + 30, y: belowRect4.midY), user: user)
            try await user.hover(over: .at(belowHover4.x, belowHover4.y))
            let addBtn4 = try #require(overlayButtonEntries(in: posTV, row: belowIdx4).first)
            let pressPt4 = pointInWindow(from: posTV, point: CGPoint(x: addBtn4.frame.midX, y: addBtn4.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt4.x, pressPt4.y))
            let placed = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 999.00, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            _ = await user.waits { tv.portfolioViewModel.positionsTab.rows[heldIdx4].workingOrderPartText != nil }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx4).height - 66) <= 0.5, "Working order on >60% row must grow row to 66 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while row above grew for working order must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Row moving due to arriving order must arm 0.6s guard")

            user.clock.advance(by: .milliseconds(650))
            scrollRowIntoView(posTV, row: belowIdx4)
            let belowRect5 = posTV.rect(ofRow: belowIdx4)
            let belowHover5 = pointInWindow(from: posTV, point: CGPoint(x: belowRect5.minX + 30, y: belowRect5.midY), user: user)
            try await user.hover(over: .at(belowHover5.x, belowHover5.y))
            let addBtn5 = try #require(overlayButtonEntries(in: posTV, row: belowIdx4).first)
            let pressPt5 = pointInWindow(from: posTV, point: CGPoint(x: addBtn5.frame.midX, y: addBtn5.frame.midY), user: user)
            tv.resetPerformedControlCount()
            try await user.holdMouse(on: .at(pressPt5.x, pressPt5.y))
            try await user.broker.cancelOrder(id: placed.id)
            await user.store.flushBrokerEvents()
            _ = await user.waits { tv.portfolioViewModel.positionsTab.rows[heldIdx4].workingOrderPartText == nil }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx4).height - 36) <= 0.5, "Cancelled working order on >60% row must shrink row to 36 pt")
            await user.letGo()
            await user.settle()
            #expect(tv.performedControlCount == 0, "Press held while row above shrank after order cancelled must NOT fire on release")
            #expect(tv.isControlPressGuarded, "Row moving due to cancelled order must arm 0.6s guard")
        }

        // B. Wide 1440: normal option row stays 36 pt when working order arrives or cancels (A245 P1).
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 3)
            let heldIdx = try #require(rowIndex(for: held.id, in: tv))
            let placed = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            _ = await user.waits { tv.portfolioViewModel.positionsTab.rows[heldIdx].workingOrderChipText != nil }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx).height - 36) <= 0.5, "A245 P1: 1440 wide working order stays 36 pt on line 1")

            try await user.broker.cancelOrder(id: placed.id)
            await user.store.flushBrokerEvents()
            _ = await user.waits { tv.portfolioViewModel.positionsTab.rows[heldIdx].workingOrderChipText == nil }
            await user.settle()
            #expect(abs(posTV.rect(ofRow: heldIdx).height - 36) <= 0.5, "Cancelled wide working order stays 36 pt")
        }
    }

    // MARK: - 5. Picture capture (`a195-*`) for visual inspection

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    @Test("5: Capture A195 pictures (1440, 1700, 960, 960 docked; order, exercise, both; chosen/not; dark/light; Chinese set)")
    func captureA195Pictures() async throws {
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

        // English set: 1440, 1700, 960, 960 docked; order, exercise, both; chosen and not; dark and light
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = table(user)
            let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 3)
            let tsla = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.kind == .option })

            // Working order on TSLA Put (`Sell limit 9.20`) & on NVDA Call (`Sell limit 60.00`)
            let layouts: [(tag: String, size: CGSize, sidebar: Bool, docked: Bool)] = [
                ("1440", CGSize(width: 1440, height: 900), true, false),
                ("1700", CGSize(width: 1700, height: 1000), true, false),
                ("960", CGSize(width: 960, height: 868), true, false),
                ("960-dock", CGSize(width: 960, height: 868), false, true),
            ]

            for layout in layouts {
                await setWindowSize(user, width: layout.size.width, height: layout.size.height)
                await setSidebarVisible(user, visible: layout.sidebar)
                await setPreviewDocked(user, docked: layout.docked)

                // A. Working order only
                await clearAllSentExercises(user)
                try await cancelWorkingOrders(for: held.contract, in: user)
                try await cancelWorkingOrders(for: tsla.contract, in: user)
                _ = try await user.broker.placeOrder(BrokerOrderRequest(
                    contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                ))
                _ = try await user.broker.placeOrder(BrokerOrderRequest(
                    contract: tsla.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 9.20, tif: .gtc
                ))
                await user.store.flushBrokerEvents()
                await user.settle()
                for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: held.id)))] {
                    user.store.setSelection(sel)
                    if let idx = rowIndex(for: held.id, in: tv) { scrollRowIntoView(tv.positionsTableView, row: idx) }
                    try await saveBoth("a195-\(layout.tag)-order-\(selTag)", size: layout.size, user: user)
                }

                // B. Exercise sent only
                try await cancelWorkingOrders(for: held.contract, in: user)
                try await cancelWorkingOrders(for: tsla.contract, in: user)
                await user.store.noteSentExercise(
                    OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 3),
                    held: 3
                )
                await user.settle()
                for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: held.id)))] {
                    user.store.setSelection(sel)
                    if let idx = rowIndex(for: held.id, in: tv) { scrollRowIntoView(tv.positionsTableView, row: idx) }
                    try await saveBoth("a195-\(layout.tag)-exercise-\(selTag)", size: layout.size, user: user)
                }

                // C. Exercise sent + working order
                _ = try await user.broker.placeOrder(BrokerOrderRequest(
                    contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
                ))
                await user.store.flushBrokerEvents()
                await user.settle()
                for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: held.id)))] {
                    user.store.setSelection(sel)
                    if let idx = rowIndex(for: held.id, in: tv) { scrollRowIntoView(tv.positionsTableView, row: idx) }
                    try await saveBoth("a195-\(layout.tag)-both-\(selTag)", size: layout.size, user: user)
                }

                // D. 960 docked chosen partial exercise (`Exercise of 1 sent` line-1 fallback visual check)
                if layout.tag == "960-dock" {
                    await clearAllSentExercises(user)
                    try await cancelWorkingOrders(for: held.contract, in: user)
                    await user.store.noteSentExercise(
                        OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 1),
                        held: 3
                    )
                    await user.settle()
                    user.store.setSelection(.position(id: held.id))
                    if let idx = rowIndex(for: held.id, in: tv) { scrollRowIntoView(tv.positionsTableView, row: idx) }
                    try await saveBoth("a195-960-dock-part1-chosen", size: layout.size, user: user)
                }
            }
        }

        // Chinese set: 1440, 960, 960 docked; exercise + working order, chosen and unselected; dark and light
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            let tv = table(user)
            let held = try await buyLongOption(user, underlying: "NVDA", expiry: "20261211", strike: 170, quantity: 3)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60.00, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            await user.store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 1),
                held: 3
            )
            await user.settle()

            let zhLayouts: [(tag: String, size: CGSize, sidebar: Bool, docked: Bool)] = [
                ("1440-zh", CGSize(width: 1440, height: 900), true, false),
                ("960-zh", CGSize(width: 960, height: 868), true, false),
                ("960-dock-zh", CGSize(width: 960, height: 868), false, true),
            ]
            for layout in zhLayouts {
                await setWindowSize(user, width: layout.size.width, height: layout.size.height)
                await setSidebarVisible(user, visible: layout.sidebar)
                await setPreviewDocked(user, docked: layout.docked)
                for (selTag, sel) in [("unselected", WorkspaceSelection?.none), ("chosen", Optional(WorkspaceSelection.position(id: held.id)))] {
                    user.store.setSelection(sel)
                    if let idx = rowIndex(for: held.id, in: tv) { scrollRowIntoView(tv.positionsTableView, row: idx) }
                    try await saveBoth("a195-\(layout.tag)-both-\(selTag)", size: layout.size, user: user)
                }
            }
        }
    }
}
