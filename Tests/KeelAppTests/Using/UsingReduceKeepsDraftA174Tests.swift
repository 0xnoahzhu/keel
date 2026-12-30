import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A174: "Reduce... Keeps the Draft of a Stock" — real-window user tests.
/// Note: Keel has no separate Inspector panel (Show Inspector was removed in A90 and replaced by Preview/Peek).
@Suite("Using the app: reduce keeps the draft of a stock (A174)")
@MainActor
struct UsingReduceKeepsDraftA174Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private enum ReduceWay: String, CaseIterable, Sendable {
        case rowButton
        case rowMenu
        case galleryTile
        case previewButton
        case previewKey
    }

    private enum DraftKind: String, Sendable {
        case none
        case parkedTouched
        case openTouched
        case openUntouched
    }

    private struct TableCase: Sendable {
        let way: ReduceWay
        let symbol: String
        let isLong: Bool
        let expectedReduceSide: OrderSide
        let suggestedQuantity: Int
        let draftKind: DraftKind
        let settingsSizeMode: OrderSizeMode
        let editedQuantity: String
        let editedLimit: String
        let editedStop: String?
        let editedTarget: String?
    }

    private func expectedKeptTitle(for contract: Contract, in user: AppUser) -> String {
        let label = user.store.tradingPhrases.contractLabel(contract)
        switch user.store.localizer.language {
        case .english:
            return "Draft kept: \(label)"
        case .simplifiedChinese:
            // Draft kept: %@
            return "\u{8349}\u{7A3F}\u{5DF2}\u{4FDD}\u{7559}\u{FF1A}\(label)"
        }
    }

    private func expectedKeptText(in user: AppUser) -> String {
        switch user.store.localizer.language {
        case .english:
            return "Open its order window to continue"
        case .simplifiedChinese:
            // Open its order window to continue
            return "\u{6253}\u{5F00}\u{5B83}\u{7684}\u{4E0B}\u{5355}\u{7A97}\u{53E3}\u{5373}\u{53EF}\u{7EE7}\u{7EED}"
        }
    }

    private func loc(_ key: String, in user: AppUser) -> String {
        user.store.localizer.string(key)
    }

    private func field(labelled label: String, in user: AppUser) throws -> NSTextField {
        let fields = user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view)
            .compactMap { $0 as? NSTextField }
        return try #require(
            fields.first { $0.accessibilityLabel() == label || $0.cell?.accessibilityLabel() == label },
            "Missing text field labelled '\(label)' among \(fields.compactMap { $0.accessibilityLabel() })"
        )
    }

    private func setField(_ label: String, to value: String, in user: AppUser) async throws {
        let f = try field(labelled: label, in: user)
        try await user.click(.view(f))
        await user.press("a", .command)
        await user.type(value)
        await user.press(.tab)
        await user.settle()
    }

    private func fillEditedOrder(
        quantity: String,
        limit: String,
        stop: String?,
        target: String?,
        tif: String = "GTC",
        in user: AppUser
    ) async throws {
        let isOption = user.draft?.isOption == true
        let qtyLabel = loc(isOption ? "ticket.size.contracts" : "ticket.size.quantity", in: user)
        try await setField(qtyLabel, to: quantity, in: user)
        try await setField(loc("ticket.change.limitPrice", in: user), to: limit, in: user)
        if !isOption, let stop, let target {
            if user.draft?.hasBracket != true {
                try await user.click(.named(loc("ticket.bracket.title", in: user), in: OrderFormView.self))
                await user.settle()
            }
            try await setField(loc("ticket.field.bracketStop", in: user), to: stop, in: user)
            try await setField(loc("ticket.field.bracketTarget", in: user), to: target, in: user)
        }
        try await user.click(.named(tif, in: OrderFormView.self))
        await user.settle()
    }

    private func closeOrderWindow(in user: AppUser) async throws {
        await user.press(.escape)
        if user.sees(.kind(OrderFormView.self)) {
            await user.press(.escape)
        }
        #expect(await user.nowMisses(.kind(OrderFormView.self)))
        await user.settle()
    }

    private func closePeekIfOpen(in user: AppUser) async throws {
        if user.store.overlays.isPeekOpen {
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            await user.settle()
        }
    }

    private func ensurePortfolioList(in user: AppUser) async throws {
        if user.store.navigation.portfolioDisplayMode != .list {
            try await user.click(.named(loc("a11y.viewModeList", in: user)))
            #expect(await user.nowSees(.kind(PortfolioTableView.self)))
            await user.settle()
        }
    }

    private func ensurePortfolioGallery(in user: AppUser) async throws {
        if user.store.navigation.portfolioDisplayMode != .gallery {
            try await user.click(.named(loc("a11y.viewModeGallery", in: user)))
            #expect(await user.nowSees(.kind(PortfolioGalleryView.self)))
            await user.settle()
        }
    }

    private func positionRowIndex(for positionId: String, in user: AppUser) throws -> Int {
        let rows = user.controller.portfolioPageViewController.tableView.portfolioViewModel.positionsTab.rows
        return try #require(
            rows.firstIndex { $0.kind == .position && $0.positionId == positionId },
            "Missing position row for \(positionId)"
        )
    }

    private func clickRowReduceButton(rowName: String, positionId: String, in user: AppUser) async throws {
        try await ensurePortfolioList(in: user)
        let rowSpot = Spot.row(rowName, in: PortfolioTableView.self)
        try await user.hover(over: rowSpot)
        await user.settle()
        let table = user.controller.portfolioPageViewController.tableView
        let posTV = table.positionsTableView
        let rowIndex = try positionRowIndex(for: positionId, in: user)
        let (_, buttons) = table.shownActionRects(ofRow: rowIndex)
        #expect(buttons.count >= 2, "Expected at least Add and Reduce buttons on row \(rowName)")
        let reduceRectInWindow = posTV.convert(buttons[1], to: nil)
        let pt = CGPoint(x: reduceRectInWindow.midX, y: user.window.frame.height - reduceRectInWindow.midY)
        try await user.click(.at(pt.x, pt.y))
        await user.settle()
    }

    private func invokeReduce(
        way: ReduceWay,
        contract: Contract,
        positionId: String,
        rowName: String,
        galleryName: String,
        expectedReduceSide: OrderSide,
        in user: AppUser
    ) async throws {
        if user.sees(.kind(OrderFormView.self)) {
            // While an order draft is already open, trigger the exact entry point for this way.
            switch way {
            case .rowButton, .rowMenu, .galleryTile:
                user.controller.portfolioPageViewController.tableView.onPositionRowAction?(positionId, .reduce)
            case .previewButton:
                let pos = try #require(user.store.effectivePositions.first { $0.id == positionId })
                let qty = max(1, min(100, abs(pos.quantity.wholeShares)))
                _ = await user.store.executePeekCommand(.reducePosition(symbol: contract.symbol, side: expectedReduceSide, quantity: qty))
            case .previewKey:
                // In an open order window, pressing S (long) or B (short) turns the side directly.
                await user.press(expectedReduceSide == .sell ? "s" : "b")
            }
            await user.settle()
            return
        }

        switch way {
        case .rowButton:
            try await clickRowReduceButton(rowName: rowName, positionId: positionId, in: user)
        case .rowMenu:
            try await ensurePortfolioList(in: user)
            try await user.rightClick(.row(rowName, in: PortfolioTableView.self))
            try await user.click(.named(loc("portfolio.menu.reducePosition", in: user), in: KeelMenuView.self))
        case .galleryTile:
            try await ensurePortfolioGallery(in: user)
            try await user.rightClick(.row(galleryName, in: PortfolioGalleryView.self))
            try await user.click(.named(loc("portfolio.menu.reducePosition", in: user), in: KeelMenuView.self))
        case .previewButton:
            try await ensurePortfolioList(in: user)
            try await user.click(.row(rowName, in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            try await user.click(.named(loc("portfolio.action.reduceEllipsis", in: user), in: PeekCommandBarView.self))
        case .previewKey:
            try await ensurePortfolioList(in: user)
            try await user.click(.row(rowName, in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.press(expectedReduceSide == .sell ? "s" : "b")
        }
        #expect(await user.nowSees(.kind(OrderFormView.self)))
        await user.settle()
    }

    private func expectReviewDisabled(in user: AppUser, tag: String) async throws {
        let controller = user.controller.orderWindowSheetController
        #expect(controller.isReviewButtonEnabled == false, "\(tag): Review button must be disabled")
        let title = loc("ticket.action.review", in: user)
        let keelButtons = user.sight.views(of: KeelButton.self, in: controller.view)
            .compactMap { $0 as? KeelButton }
        let review = try #require(
            keelButtons.first { $0.title == title || $0.accessibilityTitle() == title },
            "\(tag): Missing Review KeelButton '\(title)'"
        )
        #expect(review.isEnabled == false, "\(tag): Review KeelButton must be disabled")
        try await user.click(.view(review))
        #expect(!user.sees(.kind(OrderReviewView.self)), "\(tag): pressing disabled Review must not open Review")
    }

    private func addLongOptionPosition(_ contract: Contract, in user: AppUser) async throws {
        _ = try await user.broker.placeOrder(BrokerOrderRequest(
            contract: contract,
            side: .buy,
            orderType: "MKT",
            quantity: 2
        ))
        for _ in 0..<4 { await user.marketMovesOnce() }
        await user.store.flushBrokerEvents()
        await user.settle()
        #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.id == contract.id && $0.quantity > 0 } })
        // Let the setup fill notice clear the bell capsule before the table assertions begin.
        user.clock.advance(by: .seconds(15))
        await user.settle()
    }

    // MARK: - Complete table of ways x long/short x draft state x stocks/options x EN/ZH

    @Test("A174: table of Reduce ways across stocks (long & short, >=100 & <100, none / parked / open, untouched or not, both languages)", arguments: languages)
    func stockReduceWaysTable(_ language: AppLanguageChoice) async throws {
        let cases: [TableCase] = [
            // 1. Row button — long NVDA (600) parked touched, long META (40) none, short QQQ (-40) none, short AMD (-200) open touched
            TableCase(way: .rowButton, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .rowButton, symbol: "META", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),
            TableCase(way: .rowButton, symbol: "QQQ", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),
            TableCase(way: .rowButton, symbol: "AMD", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 100, draftKind: .openTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "145.00", editedStop: "152.00", editedTarget: "130.00"),

            // 2. Row menu — long NVDA open touched, short AMD parked touched, long META open untouched
            TableCase(way: .rowMenu, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .openTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .rowMenu, symbol: "AMD", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "145.00", editedStop: "152.00", editedTarget: "130.00"),
            TableCase(way: .rowMenu, symbol: "META", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 40, draftKind: .openUntouched, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),

            // 3. Gallery tile — long NVDA parked touched, short AMD parked touched, long META none, short QQQ none
            TableCase(way: .galleryTile, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .galleryTile, symbol: "AMD", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "145.00", editedStop: "152.00", editedTarget: "130.00"),
            TableCase(way: .galleryTile, symbol: "META", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),
            TableCase(way: .galleryTile, symbol: "QQQ", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),

            // 4. Preview button — long NVDA parked & open touched, short AMD parked touched, long META none
            TableCase(way: .previewButton, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .previewButton, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .openTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .previewButton, symbol: "AMD", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "145.00", editedStop: "152.00", editedTarget: "130.00"),
            TableCase(way: .previewButton, symbol: "META", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),

            // 5. S and B in preview — long NVDA parked & open touched, short AMD parked touched, short QQQ none
            TableCase(way: .previewKey, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .previewKey, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .openTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "180.50", editedStop: "175.00", editedTarget: "195.00"),
            TableCase(way: .previewKey, symbol: "AMD", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 100, draftKind: .parkedTouched, settingsSizeMode: .shares, editedQuantity: "250", editedLimit: "145.00", editedStop: "152.00", editedTarget: "130.00"),
            TableCase(way: .previewKey, symbol: "QQQ", isLong: false, expectedReduceSide: .buy, suggestedQuantity: 40, draftKind: .none, settingsSizeMode: .shares, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),

            // 6. Settings defaultQuantityMode = $ and Risk $ with no draft (must keep suggested 100 shares, untouched)
            TableCase(way: .rowButton, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .none, settingsSizeMode: .dollars, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil),
            TableCase(way: .previewButton, symbol: "NVDA", isLong: true, expectedReduceSide: .sell, suggestedQuantity: 100, draftKind: .none, settingsSizeMode: .riskDollars, editedQuantity: "0", editedLimit: "0", editedStop: nil, editedTarget: nil)
        ]

        try await AppUser.opensKeel(settings: KeelSettings(language: language), held: ["AMD": -200, "QQQ": -40]) { user in
            user.marketMoves = false

            for item in cases {
                let tag = "\(language.rawValue) \(item.way.rawValue) \(item.symbol) \(item.draftKind.rawValue) \(item.settingsSizeMode.rawValue)"
                try await closePeekIfOpen(in: user)
                if user.sees(.kind(OrderFormView.self)) {
                    try await closeOrderWindow(in: user)
                }
                // Reset any parked draft on this symbol before setting up the table row.
                let contract = try #require(user.store.equityOrIndexContract(forSymbol: item.symbol))
                if user.store.parkedOrderDraftsByKey[contract.id] != nil {
                    _ = await user.store.discardOrderDraft(key: contract.id)
                    await user.settle()
                }
                if user.store.settings.defaultQuantityMode != item.settingsSizeMode {
                    var next = user.store.settings
                    next.defaultQuantityMode = item.settingsSizeMode
                    user.store.applyLoadedSettings(next)
                    await user.settle()
                }

                let initialSide: OrderSide = item.isLong ? .buy : .sell
                switch item.draftKind {
                case .none:
                    break
                case .parkedTouched:
                    try await ensurePortfolioList(in: user)
                    try await user.click(.row(item.symbol, in: PortfolioTableView.self))
                    await user.press(initialSide == .buy ? "b" : "s")
                    #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                    try await fillEditedOrder(
                        quantity: item.editedQuantity,
                        limit: item.editedLimit,
                        stop: item.editedStop,
                        target: item.editedTarget,
                        in: user
                    )
                    try await closeOrderWindow(in: user)
                    #expect(user.store.parkedOrderDraftsByKey[contract.id]?.quantity == Int(item.editedQuantity), "\(tag)")
                case .openTouched:
                    try await ensurePortfolioList(in: user)
                    try await user.click(.row(item.symbol, in: PortfolioTableView.self))
                    await user.press(initialSide == .buy ? "b" : "s")
                    #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                    try await fillEditedOrder(
                        quantity: item.editedQuantity,
                        limit: item.editedLimit,
                        stop: item.editedStop,
                        target: item.editedTarget,
                        in: user
                    )
                case .openUntouched:
                    try await ensurePortfolioList(in: user)
                    try await user.click(.row(item.symbol, in: PortfolioTableView.self))
                    await user.press(initialSide == .buy ? "b" : "s")
                    #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                    #expect(user.store.isActiveOrderDraftTouched == false, "\(tag)")
                }

                let noticesBeforeClose = user.store.toldNotices.count
                try await invokeReduce(
                    way: item.way,
                    contract: contract,
                    positionId: item.symbol,
                    rowName: item.symbol,
                    galleryName: item.symbol,
                    expectedReduceSide: item.expectedReduceSide,
                    in: user
                )

                let draft = try #require(user.draft, "\(tag)")
                #expect(draft.contract.id == contract.id, "\(tag)")
                #expect(draft.side == item.expectedReduceSide, "\(tag)")

                switch item.draftKind {
                case .parkedTouched, .openTouched:
                    #expect(draft.quantity == Int(item.editedQuantity), "\(tag)")
                    #expect(draft.orderType == "LMT", "\(tag)")
                    #expect(draft.limitPrice == Double(item.editedLimit), "\(tag)")
                    #expect(draft.hasBracket == true, "\(tag)")
                    #expect(draft.bracketStopPrice == item.editedStop.flatMap(Double.init), "\(tag)")
                    #expect(draft.bracketTargetPrice == item.editedTarget.flatMap(Double.init), "\(tag)")
                    #expect(draft.tif == .gtc, "\(tag)")
                    #expect(user.store.isActiveOrderDraftTouched == true, "\(tag)")

                    // Rule 5: wrong-side stop and target shown in red and Review... disabled; nothing auto-corrected.
                    let drawn = user.drawnTexts(in: user.controller.orderWindowSheetController.view).map(\.text)
                    #expect(drawn.contains(loc("ticket.fact.stopWrongSide", in: user)), "\(tag): missing stop wrong-side text")
                    #expect(drawn.contains(loc("ticket.fact.targetWrongSide", in: user)), "\(tag): missing target wrong-side text")
                    try await expectReviewDisabled(in: user, tag: tag)

                    // Close -> kept, and the capsule shows Draft kept: one that was written in this window with its turned side, one that
                    // was only opened as it was kept (`A212`).
                    let beforeCloseCount = user.store.toldNotices.count
                    try await closeOrderWindow(in: user)
                    let parked = try #require(user.store.parkedOrderDraftsByKey[contract.id], "\(tag): must keep draft on close")
                    #expect(parked.side == (item.draftKind == .openTouched ? item.expectedReduceSide : initialSide), "\(tag)")
                    #expect(parked.quantity == Int(item.editedQuantity), "\(tag)")
                    #expect(parked.limitPrice == Double(item.editedLimit), "\(tag)")
                    #expect(parked.bracketStopPrice == item.editedStop.flatMap(Double.init), "\(tag)")
                    #expect(parked.bracketTargetPrice == item.editedTarget.flatMap(Double.init), "\(tag)")
                    #expect(parked.tif == .gtc, "\(tag)")
                    let expectedTitle = expectedKeptTitle(for: contract, in: user)
                    #expect(await user.waits { user.store.toldNotices.count > beforeCloseCount && user.capsule?.notice?.title == expectedTitle }, "\(tag)")
                    await user.settle()
                    #expect(user.capsule?.notice?.title == expectedTitle, "\(tag)")
                    #expect(user.capsule?.notice?.text == expectedKeptText(in: user), "\(tag)")

                case .none, .openUntouched:
                    #expect(draft.sizeMode == .shares, "\(tag): must use suggested shares, not Settings size mode")
                    #expect(draft.quantity == item.suggestedQuantity, "\(tag)")
                    #expect(draft.orderType == "LMT", "\(tag)")
                    #expect(draft.hasBracket == false, "\(tag)")
                    #expect(draft.tif == user.store.settings.defaultTimeInForce, "\(tag)")
                    #expect(draft.isTouched == false, "\(tag)")
                    #expect(user.store.isActiveOrderDraftTouched == false, "\(tag)")

                    // Close without edit -> leaves NO draft and says NOTHING.
                    try await closeOrderWindow(in: user)
                    #expect(user.store.parkedOrderDraftsByKey[contract.id] == nil, "\(tag): untouched Reduce must leave no draft")
                    #expect(user.store.toldNotices.count == noticesBeforeClose, "\(tag): untouched Reduce must post no notice")
                }

                try await closePeekIfOpen(in: user)
            }
        }
    }

    @Test("A174: table of Reduce ways across options (long GOOGL call & short TSLA put, none / parked / open, both languages)", arguments: languages)
    func optionReduceWaysTable(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let shortPut = CanonicalMarket.heldTSLAPutContract
            let longCall = try CanonicalMarket.optionContract(underlying: "GOOGL", expiry: "20261218", strike: 175, right: .call)
            try await addLongOptionPosition(longCall, in: user)

            let shortPos = try #require(user.store.effectivePositions.first { $0.contract.id == shortPut.id })
            let longPos = try #require(user.store.effectivePositions.first { $0.contract.id == longCall.id })
            let shortRowName = user.store.tradingPhrases.contractName(shortPut)
            let longRowName = user.store.tradingPhrases.contractName(longCall)

            // Verify option position preview has no Reduce button (only Close / Open Chain / Alert); S/B keys reduce/add.
            try await user.click(.row(shortRowName, in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(!user.sees(.named(loc("portfolio.action.reduceEllipsis", in: user), in: PeekCommandBarView.self)))
            try await closePeekIfOpen(in: user)

            let optionWays: [ReduceWay] = [.rowButton, .rowMenu, .galleryTile, .previewKey]
            let subjects: [(contract: Contract, posId: String, rowName: String, galleryName: String, isLong: Bool, reduceSide: OrderSide, price: String)] = [
                (shortPut, shortPos.id, shortRowName, "TSLA", false, .buy, "12.35"),
                (longCall, longPos.id, longRowName, "GOOGL", true, .sell, "6.45")
            ]

            for sub in subjects {
                for way in optionWays {
                    for kind in [DraftKind.none, .parkedTouched, .openTouched, .openUntouched] {
                        let tag = "\(language.rawValue) opt \(way.rawValue) \(sub.galleryName) \(kind.rawValue)"
                        try await closePeekIfOpen(in: user)
                        if user.sees(.kind(OrderFormView.self)) { try await closeOrderWindow(in: user) }
                        if user.store.parkedOrderDraftsByKey[sub.contract.id] != nil {
                            _ = await user.store.discardOrderDraft(key: sub.contract.id)
                            await user.settle()
                        }

                        switch kind {
                        case .none:
                            break
                        case .parkedTouched:
                            try await ensurePortfolioList(in: user)
                            try await user.rightClick(.row(sub.rowName, in: PortfolioTableView.self))
                            try await user.click(.named(loc("portfolio.menu.addToPosition", in: user), in: KeelMenuView.self))
                            #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                            try await fillEditedOrder(quantity: "7", limit: sub.price, stop: nil, target: nil, in: user)
                            try await closeOrderWindow(in: user)
                        case .openTouched:
                            try await ensurePortfolioList(in: user)
                            try await user.rightClick(.row(sub.rowName, in: PortfolioTableView.self))
                            try await user.click(.named(loc("portfolio.menu.addToPosition", in: user), in: KeelMenuView.self))
                            #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                            try await fillEditedOrder(quantity: "7", limit: sub.price, stop: nil, target: nil, in: user)
                        case .openUntouched:
                            try await ensurePortfolioList(in: user)
                            try await user.rightClick(.row(sub.rowName, in: PortfolioTableView.self))
                            try await user.click(.named(loc("portfolio.menu.addToPosition", in: user), in: KeelMenuView.self))
                            #expect(await user.nowSees(.kind(OrderFormView.self)), "\(tag)")
                            #expect(user.store.isActiveOrderDraftTouched == false, "\(tag)")
                        }

                        let noticesBefore = user.store.toldNotices.count
                        try await invokeReduce(
                            way: way,
                            contract: sub.contract,
                            positionId: sub.posId,
                            rowName: sub.rowName,
                            galleryName: sub.galleryName,
                            expectedReduceSide: sub.reduceSide,
                            in: user
                        )

                        let draft = try #require(user.draft, "\(tag)")
                        #expect(draft.contract.id == sub.contract.id, "\(tag)")
                        #expect(draft.side == sub.reduceSide, "\(tag)")

                        switch kind {
                        case .parkedTouched, .openTouched:
                            #expect(draft.quantity == 7, "\(tag)")
                            #expect(draft.orderType == "LMT", "\(tag)")
                            #expect(draft.limitPrice == Double(sub.price), "\(tag)")
                            #expect(draft.tif == .gtc, "\(tag)")
                            #expect(user.store.isActiveOrderDraftTouched == true, "\(tag)")
                            let beforeClose = user.store.toldNotices.count
                            try await closeOrderWindow(in: user)
                            let parked = try #require(user.store.parkedOrderDraftsByKey[sub.contract.id], "\(tag)")
                            let keptSide: OrderSide = kind == .openTouched ? sub.reduceSide : sub.reduceSide == .buy ? .sell : .buy
                            #expect(parked.side == keptSide && parked.quantity == 7 && parked.limitPrice == Double(sub.price) && parked.tif == .gtc, "\(tag)")
                            let expectedTitle = expectedKeptTitle(for: sub.contract, in: user)
                            #expect(await user.waits { user.store.toldNotices.count > beforeClose && user.capsule?.notice?.title == expectedTitle }, "\(tag)")
                            await user.settle()
                            #expect(user.capsule?.notice?.title == expectedTitle, "\(tag)")
                            #expect(user.capsule?.notice?.text == expectedKeptText(in: user), "\(tag)")
                        case .none, .openUntouched:
                            #expect(draft.quantity == 1, "\(tag)")
                            #expect(draft.orderType == "LMT", "\(tag)")
                            #expect(draft.isTouched == false, "\(tag)")
                            #expect(user.store.isActiveOrderDraftTouched == false, "\(tag)")
                            try await closeOrderWindow(in: user)
                            #expect(user.store.parkedOrderDraftsByKey[sub.contract.id] == nil, "\(tag)")
                            #expect(user.store.toldNotices.count == noticesBefore, "\(tag)")
                        }
                        try await closePeekIfOpen(in: user)
                    }
                }
            }
        }
    }

    // MARK: - Rule 4 in the real window: Buy Again / Sell Again, Close, Add Stop, Place Again, Refused Stop

    @Test("A174: explicit-quantity commands replace a parked stock draft in the real window (Buy Again, Sell Again, Close, Add Stop, Place Again, refused stop)")
    func explicitQuantityCommandsReplaceDraftInRealWindow() async throws {
        var settings = KeelSettings()
        settings.defaultQuantityMode = .dollars
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))

            // Create parked drafts of 250 shares for NVDA and AAPL.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named(loc("ticket.size.mode.shares", in: user), in: OrderFormView.self))
            await user.settle()
            try await fillEditedOrder(quantity: "250", limit: "180.50", stop: "175.00", target: "195.00", in: user)
            try await closeOrderWindow(in: user)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named(loc("ticket.size.mode.shares", in: user), in: OrderFormView.self))
            await user.settle()
            try await fillEditedOrder(quantity: "250", limit: "210.00", stop: "205.00", target: "225.00", in: user)
            try await closeOrderWindow(in: user)

            // 1. Sell Again on AAPL 50-share fill (f1) and Buy Again on NVDA 100-share fill (f2) in preview.
            try await user.click("Filled 3")
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            try await user.click(.named("Sell Again\u{2026}", in: PeekCommandBarView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == aapl.id)
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.sizeMode == .shares)
            #expect(user.draft?.quantity == 50)
            #expect(user.draft?.hasBracket == false)
            // Undo restores the replaced 250-share AAPL draft.
            #expect(await user.waits { user.store.undoSnapshot.canUndo })
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft?.quantity == 250)
            #expect(user.draft?.limitPrice == 210.00)
            try await closeOrderWindow(in: user)
            try await closePeekIfOpen(in: user)

            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            try await user.click(.named("Buy Again\u{2026}", in: PeekCommandBarView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == nvda.id)
            #expect(user.draft?.side == .buy)
            #expect(user.draft?.sizeMode == .shares)
            #expect(user.draft?.quantity == 100)
            #expect(user.draft?.hasBracket == false)
            #expect(await user.waits { user.store.undoSnapshot.canUndo })
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft?.quantity == 250)
            try await closeOrderWindow(in: user)
            try await closePeekIfOpen(in: user)

            // 2. Place Again... on cancelled NVDA order replaces 250 with 100 @ 195.00; Undo restores 250.
            try await user.click("Cancelled 2")
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Place Again\u{2026}"))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.quantity == 100)
            #expect(user.draft?.limitPrice == 195.00)
            #expect(await user.waits { user.store.undoSnapshot.canUndo })
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft?.quantity == 250)
            try await closeOrderWindow(in: user)

            // 3. Close... on NVDA reviews full 600 shares, not 250.
            try await user.click("Positions 8")
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.named(loc("portfolio.menu.closePosition", in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.store.openedReview()?.review.ticket?.draft.quantity == 600)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))

            // 4. Add Stop... via Trade menu on AAPL (300 shares, no working stop) replaces 250 with STP 300 GTC; Undo restores 250.
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Add Stop\u{2026}")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.orderType == "STP")
            #expect(user.draft?.quantity == 300)
            #expect(user.draft?.tif == .gtc)
            #expect(await user.waits { user.store.undoSnapshot.canUndo })
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft?.quantity == 250)
            try await closeOrderWindow(in: user)

            // 5. Refused stop replaces parked AAPL 250 draft with refused stop quantity; Undo restores 250.
            let rejected = try #require(RejectedStop(notificationTitle: "Order rejected \u{00B7} Sell 75 AAPL stop 208.00"))
            #expect(user.store.openReplacementStopTicket(symbol: "AAPL", rejected: rejected))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.orderType == "STP")
            #expect(user.draft?.quantity == 75)
            #expect(await user.waits { user.store.undoSnapshot.canUndo })
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft?.quantity == 250)
            try await closeOrderWindow(in: user)
        }
    }

    @Test("A174: non-Limit stock draft (Stop Limit) stays whole on Reduce across parked and open states in both languages", arguments: languages)
    func stopLimitDraftKeptOnReduce(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            user.controller.orderWindowSheetController.openOrderTypeMenu()
            #expect(await user.nowSees(.kind(OrderTypeMenuView.self)))
            try await user.click(.named(loc("ticket.type.stopLimit", in: user), in: OrderTypeMenuView.self))
            #expect(await user.waits { user.draft?.menuEntryId == .stopLimit })
            await user.settle()

            try await setField(loc("ticket.size.quantity", in: user), to: "150", in: user)
            try await setField(loc("ticket.change.stopPrice", in: user), to: "186.00", in: user)
            try await setField(loc("ticket.change.limitPrice", in: user), to: "186.50", in: user)
            try await user.click(.named("GTC", in: OrderFormView.self))
            await user.settle()

            // 1. Open Stop Limit draft turned via Reduce keeps type, qty, stop, limit, and TIF.
            try await invokeReduce(
                way: .previewButton, contract: nvda, positionId: "NVDA",
                rowName: "NVDA", galleryName: "NVDA", expectedReduceSide: .sell, in: user
            )
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.orderType == "STP LMT")
            #expect(user.draft?.quantity == 150)
            #expect(user.draft?.stopPrice == 186.00)
            #expect(user.draft?.limitPrice == 186.50)
            #expect(user.draft?.tif == .gtc)

            // Flip back to Buy, close to park, then Reduce via row button.
            await user.press("b")
            await user.settle()
            #expect(user.draft?.side == .buy)
            let beforeClose = user.store.toldNotices.count
            try await closeOrderWindow(in: user)
            let expectedTitle = expectedKeptTitle(for: nvda, in: user)
            #expect(await user.waits { user.store.toldNotices.count > beforeClose && user.capsule?.notice?.title == expectedTitle })

            try await clickRowReduceButton(rowName: "NVDA", positionId: "NVDA", in: user)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.orderType == "STP LMT")
            #expect(user.draft?.quantity == 150)
            #expect(user.draft?.stopPrice == 186.00)
            #expect(user.draft?.limitPrice == 186.50)
            #expect(user.draft?.tif == .gtc)
        }
    }

    // MARK: - Visual review pictures matching sample/proto-bell/reduce-draft-{dark,light}.png (KEEL_A174_PICTURES=1)

    @Test("Capture A174 review pictures (EN & ZH, dark & light)")
    func captureA174Pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A174_PICTURES"] == "1" else { return }
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        for (lang, tag) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: lang)) { user in
                user.marketMoves = false
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))

                // 1. Open Buy NVDA, fill Qty 250, Limit 180.50, GTC, Stop 175.00, Target 195.00, then close so bell capsule appears.
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await fillEditedOrder(
                    quantity: "250",
                    limit: "180.50",
                    stop: "175.00",
                    target: "195.00",
                    tif: "GTC",
                    in: user
                )
                try await closeOrderWindow(in: user)
                #expect(await user.waits { user.capsule?.notice?.title == expectedKeptTitle(for: nvda, in: user) })
                await user.settle()

                // 2. Click Reduce... on NVDA's row so Sell NVDA opens with 250, 180.50, GTC, Stop 175 red, Target 195 red, Review disabled.
                try await clickRowReduceButton(rowName: "NVDA", positionId: "NVDA", in: user)
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                #expect(user.draft?.side == .sell)
                #expect(user.draft?.quantity == 250)
                #expect(user.draft?.limitPrice == 180.50)
                #expect(user.draft?.bracketStopPrice == 175.00)
                #expect(user.draft?.bracketTargetPrice == 195.00)
                #expect(user.draft?.tif == .gtc)
                try await expectReviewDisabled(in: user, tag: "picture-\(tag)")
                await user.settle()

                for theme in [AppearanceThemeChoice.dark, .light] {
                    try await user.store.setTheme(theme)
                    await user.settle()
                    let root = user.controller.workspaceRootView
                    root.layoutSubtreeIfNeeded()
                    let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                    let data = try OffscreenRenderer.renderPNGData(
                        view: root,
                        size: CGSize(width: 1440, height: 900),
                        appearance: appearance
                    )
                    try data.write(to: outDir.appendingPathComponent("a174-reduce-draft-\(tag)-\(theme.rawValue).png"))
                }
            }
        }
    }
}
