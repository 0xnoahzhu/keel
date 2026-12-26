// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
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

/// A180: Exercise and Do Not Exercise without a stock price and with an old price through the real window (`AppUser`).
@Suite("Using the app (A180): exercise review without a price and with an old price", .serialized)
@MainActor
struct UsingExerciseWithoutPriceA180Tests {
    private struct MissingConfirmButton: Error, CustomStringConvertible {
        var description: String { "no button Confirm" }
    }

    private var picturesOfMineDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: false)
    }

    private func findConfirmButton(in user: AppUser) -> Result<KeelButton, MissingConfirmButton> {
        let isLive = user.store.openedReview()?.review.isLive == true
        let expected = user.store.localizer.string(isLive ? "review.action.confirmLive" : "review.action.confirm")
        let buttons = user.sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }
        guard let found = buttons.last(where: { !$0.isHiddenOrHasHiddenAncestor && $0.title == expected }) else {
            return .failure(MissingConfirmButton())
        }
        return .success(found)
    }

    /// Finds the visible Confirm button in the open review; fails with the words `"no button Confirm"` when absent.
    private func confirmButton(in user: AppUser) throws -> KeelButton {
        switch findConfirmButton(in: user) {
        case .success(let found):
            return found
        case .failure(let error):
            Issue.record("\(error)")
            throw error
        }
    }

    private func seedLongOption(
        symbol: String = "NVDA",
        strike: Double = 185,
        right: OptionRight = .call,
        quantity: Int = 2,
        in user: AppUser
    ) async throws -> Position {
        let account = try #require(user.store.shownAccount)
        let opt = try Contract.option(underlying: symbol, expiry: "20261211", strike: strike, right: right, conId: nil)
        _ = try await user.broker.placeOrder(BrokerOrderRequest(
            accountId: account, contract: opt, side: .buy, orderType: "MKT", quantity: quantity
        ))
        for _ in 0..<3 { await user.marketMovesOnce() }
        #expect(await user.waits {
            user.store.effectivePositions.contains {
                $0.contract.symbol == symbol && $0.contract.option?.strike == strike && $0.contract.option?.right == right && $0.quantity >= Decimal(quantity)
            }
        })
        return try #require(user.store.effectivePositions.first {
            $0.contract.symbol == symbol && $0.contract.option?.strike == strike && $0.contract.option?.right == right
        })
    }

    private func clearStockAndOptionPrices(of held: Position, in user: AppUser) async throws {
        await user.broker.setHoldPrices(true)
        await user.waits(.seconds(6))
        await user.store.market.settled()
        await user.store.flushBrokerEvents()
        await user.settle()
        let stock = try #require(user.store.equityOrIndexContract(forSymbol: held.contract.symbol))
        await user.broker.say([
            .quoteUpdated(contractId: stock.id, quote: Quote(symbol: held.contract.symbol, last: nil)),
            .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: held.contract.symbol, last: nil))
        ])
        await user.store.flushBrokerEvents()
        await user.waits(.milliseconds(250))
        await user.settle()
    }

    private func renderedTexts(in view: NSView, dark: Bool) -> Set<DrawnText> {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var recorded: Set<DrawnText> = []
        let capture = {
            view.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
            }
            recorded = DrawnTextRecorder.stop()
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(capture)
        } else {
            capture()
        }
        return recorded
    }

    // MARK: 1. Without tick: button, Return, and VoiceOver press send nothing; with tick: one exercise

    @Test("Without the tick, clicking Confirm, pressing Return, and VoiceOver press send nothing; with the tick, one exercise reaches the broker")
    func gatesButtonReturnAndVoiceOver() async throws {
        for (action, live) in [
            (OptionExerciseAction.exercise, false),
            (.lapse, false),
            (.exercise, true),
            (.lapse, true)
        ] {
            let login: [AccountNumber] = live ? [CanonicalMarket.liveAccountId] : []
            try await AppUser.opensKeel(likeGateway: true, login: login) { user in
                user.marketMoves = false
                if case .failure(let missing) = findConfirmButton(in: user) {
                    #expect("\(missing)" == "no button Confirm")
                } else {
                    Issue.record("Confirm button should not exist before opening review")
                }
                let held = try await seedLongOption(strike: 185, right: .call, quantity: 2, in: user)
                let initialQty = held.quantity

                #expect(await user.store.openExerciseReview(held.contract, action: action, quantity: 1) == nil)
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                await user.settle()
                // Clear prices after the review's initial quote subscription has settled so SimulatedBroker does not immediately re-seed them.
                try await clearStockAndOptionPrices(of: held, in: user)

                // Wait well past 0.6s so only the unticked warnings hold Confirm back.
                await user.waits(.seconds(1))
                await user.settle()
                let confirm = try confirmButton(in: user)
                #expect(!confirm.isEnabled, "\(action) live=\(live): Confirm must be disabled without tick")

                let expectedLead = action == .exercise
                    ? "Keel has no price of NVDA now, so it cannot say whether exercising costs more than trading the shares in the market."
                    : "Keel has no price of NVDA now, so it cannot say whether letting the option lapse gives money away."
                let boxes = user.sight.things().filter { $0.role == "CheckBox" }
                #expect(boxes.contains { $0.name == expectedLead }, "\(boxes.map(\.name))")
                if live {
                    #expect(boxes.count >= 2, "Live account must show both no-price and live warnings: \(boxes.map(\.name))")
                }

                // 1) Click Confirm button: sends nothing.
                try await user.click(.view(confirm))
                await user.settle()
                #expect(user.store.trading.sentExercises.isEmpty)

                // 2) Press Return: sends nothing.
                await user.press(.return)
                await user.settle()
                #expect(user.store.trading.sentExercises.isEmpty)

                // 3) VoiceOver press on Confirm: returns false and sends nothing.
                #expect(!confirm.accessibilityPerformPress())
                await user.settle()
                #expect(user.store.trading.sentExercises.isEmpty)
                #expect(user.store.openedReview() != nil)

                // On live, ticking only the no-price line still blocks all three.
                try await user.click(.named(expectedLead, in: OrderReviewView.self))
                await user.settle()
                if live {
                    #expect(!confirm.isEnabled)
                    try await user.click(.view(confirm))
                    await user.press(.return)
                    #expect(!confirm.accessibilityPerformPress())
                    await user.settle()
                    #expect(user.store.trading.sentExercises.isEmpty)

                    let liveBox = try #require(user.sight.things().first { $0.role == "CheckBox" && $0.name != expectedLead })
                    try await user.click(.named(liveBox.name, in: OrderReviewView.self))
                    await user.settle()
                }

                // Now Confirm is enabled: click Confirm once -> exactly one exercise sent.
                #expect(await user.waits { confirm.isEnabled })
                try await user.click(.view(confirm))
                #expect(await user.waits { user.store.openedReview() == nil })
                await user.settle()
                #expect(user.store.trading.sentExercises.count == 1)
                let account = try #require(user.store.shownAccount)
                let afterQty = await user.broker.positions(of: account).first { $0.contract.id == held.contract.id }?.quantity ?? 0
                #expect(afterQty == initialQty - 1, "Exactly one contract should be exercised/lapsed.")
            }
        }
    }

    // MARK: 2. Price arrives in the exact moment of press (Button, Return, VoiceOver) + keyboard focus

    @Test("Price arriving at the moment of press stops Button, Return, and VoiceOver press and preserves keyboard focus")
    func priceArrivesAtPressAndFocusStays() async throws {
        enum TriggerKind { case button, returnKey, voiceOver }

        for trigger in [TriggerKind.button, .returnKey, .voiceOver] {
            try await AppUser.opensKeel(likeGateway: true) { user in
                user.marketMoves = false
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let held = try await seedLongOption(strike: 185, right: .call, quantity: 2, in: user)

                #expect(await user.store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                await user.settle()
                try await clearStockAndOptionPrices(of: held, in: user)

                let noPriceText = "Keel has no price of NVDA now, so it cannot say whether exercising costs more than trading the shares in the market."
                try await user.click(.named(noPriceText, in: OrderReviewView.self))
                await user.waits(.seconds(1))
                await user.settle()

                let confirm = try confirmButton(in: user)
                #expect(confirm.isEnabled)

                // Place keyboard focus in the Contracts field when testing Return (and verify it stays there).
                if trigger == .returnKey {
                    try await user.click(.kind(KeelTextField.self, in: ExerciseContractsView.self))
                    #expect(user.keyboardOwner.isIn(ExerciseContractsView.self))
                }

                // Emit an OTM stock price into the store BEFORE coalesced refreshReview() runs!
                await user.broker.say([.quoteUpdated(
                    contractId: nvda.id,
                    quote: Quote(symbol: "NVDA", last: 180.0, feedKind: .live, lastTradeTimestamp: user.clock.now)
                )])
                await user.store.flushBrokerEvents()

                switch trigger {
                case .button:
                    try await user.click(.view(confirm))
                case .returnKey:
                    await user.press(.return)
                case .voiceOver:
                    _ = confirm.accessibilityPerformPress()
                }
                await user.settle()

                // Nothing sent; the review stays open showing the new exerciseLoss warning unticked.
                #expect(user.store.trading.sentExercises.isEmpty, "\(trigger): must send nothing when price arrived at press")
                #expect(user.store.openedReview() != nil)
                let loss = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "exerciseLoss" })
                #expect(loss.mustTick && !loss.isTicked && !confirm.isEnabled)

                if trigger == .returnKey {
                    #expect(user.keyboardOwner.isIn(ExerciseContractsView.self), "Keyboard focus must stay in Contracts field.")
                }

                // Now tick the new warning, wait 0.6s, and confirm via the same mechanism -> sends exactly one exercise!
                try await user.click(.named(loss.text, in: OrderReviewView.self))
                await user.waits(.seconds(1))
                #expect(confirm.isEnabled)
                switch trigger {
                case .button:
                    try await user.click(.view(confirm))
                case .returnKey:
                    await user.press(.return)
                case .voiceOver:
                    #expect(confirm.accessibilityPerformPress())
                }
                #expect(await user.waits { user.store.openedReview() == nil })
                await user.settle()
                #expect(user.store.trading.sentExercises.count == 1)
            }
        }
    }

    @Test("Keyboard focus on an unchanged warning stays in place when stock price arrives")
    func focusStaysOnLiveWarningWhenPriceArrives() async throws {
        try await AppUser.opensKeel(likeGateway: true, login: [CanonicalMarket.liveAccountId]) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let held = try await seedLongOption(strike: 185, right: .call, quantity: 2, in: user)

            #expect(await user.store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.settle()
            try await clearStockAndOptionPrices(of: held, in: user)
            #expect(user.store.openedReview()?.review.warnings.contains { $0.id == OrderReviewViewModel.exerciseNoStockPriceId } == true)

            // Move keyboard focus onto the live warning checkbox.
            let liveWarnText = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "live" }?.text)
            #expect(await user.waits { user.sight.things().contains { $0.role == "CheckBox" && $0.name == liveWarnText } })
            let liveBox = try #require(user.sight.things().first { $0.role == "CheckBox" && $0.name == liveWarnText }?.view)
            user.window.makeFirstResponder(liveBox)
            #expect(user.window.firstResponder === liveBox)

            // Stock price arrives -> no-price swaps to exerciseLoss, live warning keeps keyboard focus!
            await user.broker.say([.quoteUpdated(
                contractId: nvda.id,
                quote: Quote(symbol: "NVDA", last: 180.0, feedKind: .live, lastTradeTimestamp: user.clock.now)
            )])
            await user.store.flushBrokerEvents()
            await user.waits(.milliseconds(250))
            await user.settle()

            #expect(user.store.openedReview()?.review.warnings.contains { $0.id == "exerciseLoss" } == true)
            #expect(user.window.firstResponder === liveBox, "Focus on the live warning must not move when stock price arrives.")
        }
    }

    // MARK: 3. Pictures (no price & old price, Exercise & Do Not Exercise, paper & live, light & dark, English & Chinese)

    @Test("Pictures of exercise reviews without a price and with an old price render cleanly with nothing cut off")
    func picturesAndNoClipping() async throws {
        try FileManager.default.createDirectory(at: picturesOfMineDir, withIntermediateDirectories: true)

        let fridayClose = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 16, minute: 0)

        struct PictureCase {
            let name: String
            let action: OptionExerciseAction
            let live: Bool
            let language: SupportedLanguage
            let oldPrice: Bool
        }

        let cases: [PictureCase] = [
            .init(name: "a180-noprice-exercise-paper-en", action: .exercise, live: false, language: .english, oldPrice: false),
            .init(name: "a180-noprice-lapse-paper-en", action: .lapse, live: false, language: .english, oldPrice: false),
            .init(name: "a180-noprice-exercise-live-en", action: .exercise, live: true, language: .english, oldPrice: false),
            .init(name: "a180-oldprice-exercise-paper-en", action: .exercise, live: false, language: .english, oldPrice: true),
            .init(name: "a180-oldprice-lapse-live-en", action: .lapse, live: true, language: .english, oldPrice: true),
            .init(name: "a180-noprice-exercise-paper-zh", action: .exercise, live: false, language: .simplifiedChinese, oldPrice: false),
            .init(name: "a180-noprice-lapse-live-zh", action: .lapse, live: true, language: .simplifiedChinese, oldPrice: false),
            .init(name: "a180-oldprice-exercise-live-zh", action: .exercise, live: true, language: .simplifiedChinese, oldPrice: true),
            .init(name: "a180-oldprice-lapse-paper-zh", action: .lapse, live: false, language: .simplifiedChinese, oldPrice: true),
        ]

        for item in cases {
            let login: [AccountNumber] = item.live ? [CanonicalMarket.liveAccountId] : []
            let settings = KeelSettings(language: item.language.appLanguageChoice, autoLockTimeout: .never)
            try await AppUser.opensKeel(settings: settings, likeGateway: true, login: login) { user in
                user.marketMoves = false
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                // Strike 185 call for Exercise (OTM at 180 -> loss) and strike 170 call for Lapse (ITM at 180 -> loss).
                let strike: Double = item.action == .exercise ? 185 : 170
                let held = try await seedLongOption(strike: strike, right: .call, quantity: 2, in: user)

                #expect(await user.store.openExerciseReview(held.contract, action: item.action, quantity: 1) == nil)
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                await user.settle()

                if item.oldPrice {
                    await user.broker.setHoldPrices(true)
                    user.clock.setNow(TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 11, minute: 0))
                    await user.settle()
                    await user.store.market.settled()
                    await user.store.flushBrokerEvents()
                    await user.settle()
                    await user.broker.say([
                        .quoteUpdated(
                            contractId: nvda.id,
                            quote: Quote(symbol: "NVDA", last: 180.0, feedKind: .frozen, lastTradeTimestamp: fridayClose)
                        ),
                        .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: "NVDA", last: nil))
                    ])
                    await user.store.flushBrokerEvents()
                    await user.waits(.milliseconds(250))
                    await user.settle()
                    let loss = try #require(user.store.openedReview()?.review.warnings.first { $0.id == "exerciseLoss" }, "\(item.name)")
                    #expect(!loss.text.contains("is at") && loss.text.contains("180.00"), "\(item.name): \(loss.text)")
                } else {
                    try await clearStockAndOptionPrices(of: held, in: user)
                    #expect(
                        user.store.openedReview()?.review.warnings.contains { $0.id == OrderReviewViewModel.exerciseNoStockPriceId } == true,
                        "\(item.name): \(user.store.openedReview()?.review.warnings ?? [])"
                    )
                }

                await user.waits(.seconds(1))
                await user.settle()

                // Verify Confirm button exists via our strict helper.
                let confirm = try confirmButton(in: user)
                #expect(!confirm.isEnabled, "\(item.name): Confirm must stay disabled until ticked")

                let sheetView = user.controller.orderWindowSheetController.view
                for dark in [false, true] {
                    let clipped = renderedTexts(in: sheetView, dark: dark).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(clipped.isEmpty, "\(item.name) dark=\(dark) clipped: \(clipped)")
                }

                guard let root = user.window.contentView else {
                    Issue.record("missing window contentView")
                    return
                }
                root.layoutSubtreeIfNeeded()
                _ = try OffscreenRenderer.renderLightAndDark(
                    view: root, size: root.bounds.size, scale: 2.0, to: picturesOfMineDir, name: item.name
                )
            }
        }
    }
}
