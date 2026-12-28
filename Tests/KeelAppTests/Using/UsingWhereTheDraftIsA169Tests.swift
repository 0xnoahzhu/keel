import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A169: "Where the Draft Is" — real-window user tests.
@Suite("Using the app: where the draft is (A169)")
@MainActor
struct UsingWhereTheDraftIsA169Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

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

    private func sizeFieldName(forOption: Bool, in user: AppUser) -> String {
        user.store.localizer.string(forOption ? "ticket.size.contracts" : "ticket.size.quantity")
    }

    private func limitPriceFieldName(in user: AppUser) -> String {
        user.store.localizer.string("ticket.change.limitPrice")
    }

    private func addMenuTitle(in user: AppUser) -> String {
        user.store.localizer.string("portfolio.menu.addToPosition")
    }

    private func reduceMenuTitle(in user: AppUser) -> String {
        user.store.localizer.string("portfolio.menu.reducePosition")
    }

    private func fillOrder(quantity: String, price: String? = nil, in user: AppUser) async throws {
        let isOption = user.draft?.isOption == true
        try await user.click(.named(sizeFieldName(forOption: isOption, in: user), in: OrderFormView.self))
        await user.press("a", .command)
        await user.type(quantity)
        if let price {
            let limitName = limitPriceFieldName(in: user)
            let limitField = try #require(
                user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view)
                    .first { $0.accessibilityLabel() == limitName }
            )
            try await user.click(.view(limitField))
            await user.press("a", .command)
            await user.type(price)
        }
        await user.press(.tab)
        await user.settle()
    }

    private func closeOrderWindow(byRoundClose: Bool, in user: AppUser) async throws {
        if byRoundClose {
            try await user.click(.kind(KeelPanelCloseButton.self))
        } else {
            await user.press(.escape)
            if user.sees(.kind(OrderFormView.self)) {
                await user.press(.escape)
            }
        }
        #expect(await user.nowMisses(.kind(OrderFormView.self)))
        await user.settle()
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
    }

    @Test("A169: Portfolio option Add keeps 7 and price across Add again and Reduce as a sale")
    func portfolioOptionAddAndReduceKeepDraft() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let call = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
            try await addLongOptionPosition(call, in: user)

            let rowName = user.store.tradingPhrases.contractName(call)
            let row = Spot.row(rowName, in: PortfolioTableView.self)

            // Open via Add… on the option row in Portfolio.
            try await user.rightClick(row)
            try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == call.id)
            #expect(user.draft?.side == .buy)

            // Fill in 7 and a price, then close.
            try await fillOrder(quantity: "7", price: "6.45", in: user)
            #expect(user.draft?.quantity == 7)
            #expect(user.draft?.limitPrice == 6.45)
            try await closeOrderWindow(byRoundClose: false, in: user)

            // Open with Add… again: 7 and 6.45 still stand there as a buy.
            try await user.rightClick(row)
            try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == call.id)
            #expect(user.draft?.side == .buy)
            #expect(user.draft?.quantity == 7)
            #expect(user.draft?.limitPrice == 6.45)
            // Kept note must not be repeated inside the reopened order window.
            let formTexts = user.drawnTexts(in: user.controller.orderWindowSheetController.view).map(\.text)
            #expect(!formTexts.contains { $0.contains("Draft kept") })
            try await closeOrderWindow(byRoundClose: false, in: user)

            // Open with Reduce…: 7 and 6.45 still stand there, now as a sale.
            try await user.rightClick(row)
            try await user.click(.named(reduceMenuTitle(in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == call.id)
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.quantity == 7)
            #expect(user.draft?.limitPrice == 6.45)
        }
    }

    @Test("A169: fill in 7, close, read the bell message, follow it, 7 stands there (stock & option, EN & ZH, Esc & round close)", arguments: languages, [false, true])
    func closeAndResumeStockAndOption(_ language: AppLanguageChoice, _ byRoundClose: Bool) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false

            // 1. Stock (NVDA)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let nvdaRow = Spot.row("NVDA", in: PortfolioTableView.self)
            try await user.click(nvdaRow)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", in: user)
            try await closeOrderWindow(byRoundClose: byRoundClose, in: user)

            #expect(await user.waits { user.capsule?.notice != nil })
            await user.settle()
            let stockNotice = try #require(user.capsule?.notice)
            #expect(stockNotice.title == expectedKeptTitle(for: nvda, in: user))
            #expect(stockNotice.text == expectedKeptText(in: user))

            // Follow the message: open its order window again; 7 stands there.
            try await user.click(nvdaRow)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.quantity == 7)
            try await closeOrderWindow(byRoundClose: byRoundClose, in: user)

            // 2. Option (TSLA Dec 18 340 Put)
            let tslaPut = CanonicalMarket.heldTSLAPutContract
            let optRowName = user.store.tradingPhrases.contractName(tslaPut)
            let optRow = Spot.row(optRowName, in: PortfolioTableView.self)
            let noticesBeforeOption = user.store.toldNotices.count
            try await user.rightClick(optRow)
            try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", in: user)
            try await closeOrderWindow(byRoundClose: byRoundClose, in: user)

            #expect(await user.waits { user.store.toldNotices.count > noticesBeforeOption && user.capsule?.notice != nil })
            await user.settle()
            let optNotice = try #require(user.capsule?.notice)
            #expect(optNotice.title == expectedKeptTitle(for: tslaPut, in: user))
            #expect(optNotice.text == expectedKeptText(in: user))

            // Follow the message: open its order window again; 7 stands there.
            try await user.rightClick(optRow)
            try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.id == tslaPut.id)
            #expect(user.draft?.quantity == 7)
        }
    }

    @Test("A169: untouched stock and option drafts and an unanswered draft show no kept message", arguments: languages)
    func untouchedAndUnansweredShowNoMessage(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false

            // 1. Untouched stock draft (Esc and round close)
            let nvdaRow = Spot.row("NVDA", in: PortfolioTableView.self)
            for byRoundClose in [false, true] {
                try await user.click(nvdaRow)
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await closeOrderWindow(byRoundClose: byRoundClose, in: user)
                #expect(user.store.toldNotices.isEmpty, "Untouched stock must not post kept notice: \(user.store.toldNotices.map(\.spoken))")
            }

            // 2. Untouched option draft from Portfolio Add… (Esc and round close)
            let tslaPut = CanonicalMarket.heldTSLAPutContract
            let optRowName = user.store.tradingPhrases.contractName(tslaPut)
            let optRow = Spot.row(optRowName, in: PortfolioTableView.self)
            for byRoundClose in [false, true] {
                try await user.rightClick(optRow)
                try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await closeOrderWindow(byRoundClose: byRoundClose, in: user)
                #expect(user.store.toldNotices.isEmpty, "Untouched option must not post kept notice: \(user.store.toldNotices.map(\.spoken))")
            }

            // 3. Unanswered draft: send loses answer, close via Esc / round close -> no kept message.
            try await user.click(nvdaRow)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", price: "170.50", in: user)
            try await user.click(.named(user.store.localizer.string("ticket.action.review")))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(await user.waits { !user.isReviewYoung })
            await user.broker.meetNextOrder(with: .answerLost(arrives: false))
            await user.press(.return)
            #expect(await user.waits { user.store.openedReview()?.review.isAnswerUnknown == true })
            let keptTitle = expectedKeptTitle(for: try #require(user.store.equityOrIndexContract(forSymbol: "NVDA")), in: user)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            await user.settle()
            #expect(!user.store.toldNotices.contains { $0.title == keptTitle }, "\(user.store.toldNotices.map(\.spoken))")
        }
    }

    @Test("A169: whole kept-draft message is unclipped in the bell capsule at 960 wide with the longest option name in both languages", arguments: languages, [960.0, 1440.0])
    func wholeSentenceSeenAt960WithLongestOption(_ language: AppLanguageChoice, _ width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 700, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            // Longest option name: 5-letter symbol ("GOOGL"), two-digit month & day ("Dec 18"), half-dollar strike ("172.5"), Put.
            let longest = try CanonicalMarket.optionContract(underlying: "GOOGL", expiry: "20261218", strike: 172.5, right: .put)
            #expect(await user.store.openOrderTicket(for: longest, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", in: user)
            try await closeOrderWindow(byRoundClose: false, in: user)

            let expectedTitle = expectedKeptTitle(for: longest, in: user)
            let expectedText = expectedKeptText(in: user)
            #expect(await user.waits { user.capsule?.notice != nil })
            await user.settle()
            let capsule = try #require(user.capsule)
            let notice = try #require(capsule.notice)
            #expect(notice.title == expectedTitle)
            #expect(notice.text == expectedText)
            let place = user.place(of: capsule)
            #expect(place.width <= (width < 1440 ? 268.5 : 400.5), "Capsule width \(place.width)")
            #expect(!place.intersects(user.place(of: user.bar.searchField)), "Capsule overlaps search field")

            let drawn = user.drawnTexts(in: capsule)
            #expect(!drawn.isEmpty)
            for text in drawn {
                #expect(!text.isCutOff, "Clipped at \(Int(width)) wide (\(language)): \(text)")
            }
            let joined = drawn.map(\.text).joined(separator: " ")
            #expect(joined.contains(expectedTitle), "Missing title '\(expectedTitle)' in \(joined)")
            #expect(joined.contains(expectedText), "Missing detail '\(expectedText)' in \(joined)")

            // Goes by itself after its stay.
            await user.waits(.seconds(6))
            #expect(await user.waits { user.capsule == nil })

            // Also verify 4-digit half-dollar strike option ("GOOGL Dec 18 1002.5 P") stays unclipped.
            let widest = try CanonicalMarket.optionContract(underlying: "GOOGL", expiry: "20261218", strike: 1002.5, right: .put)
            #expect(await user.store.openOrderTicket(for: widest, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", in: user)
            try await closeOrderWindow(byRoundClose: false, in: user)

            let widestTitle = expectedKeptTitle(for: widest, in: user)
            #expect(await user.waits { user.capsule?.notice?.title == widestTitle })
            await user.settle()
            let widestCapsule = try #require(user.capsule)
            for text in user.drawnTexts(in: widestCapsule) {
                #expect(!text.isCutOff, "Widest option clipped at \(Int(width)) wide (\(language)): \(text)")
            }
        }
    }

    @Test("A169: OrderFormView hides outside-window kept notes while still showing in-window draft notes")
    func orderFormHidesOutsideWindowNoteOnly() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let nvdaRow = Spot.row("NVDA", in: PortfolioTableView.self)
            try await user.click(nvdaRow)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillOrder(quantity: "7", price: "170.50", in: user)

            // Open review then mutate draft so review closes and posts the in-window stale-draft note.
            try await user.click(.named(user.store.localizer.string("ticket.action.review")))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            var edited = try #require(user.store.activeOrderDraft)
            edited.quantity = 8
            user.store.updateOrderDraft(edited)
            await user.settle()
            let staleText = user.store.localizer.string("review.stale.draft")
            #expect(await user.waits { user.store.draftNote(forContractId: nvda.id)?.text == staleText })
            await user.settle()
            let sheetView = user.controller.orderWindowSheetController.view
            let quietLines = user.sight.views(of: KeelQuietLineView.self, in: sheetView).compactMap { $0 as? KeelQuietLineView }
            #expect(quietLines.contains { $0.text == staleText })

            // Close and reopen: kept-draft note is outside-window and must NOT appear inside OrderFormView.
            try await closeOrderWindow(byRoundClose: false, in: user)
            #expect(await user.waits { user.capsule?.notice?.title == expectedKeptTitle(for: nvda, in: user) })
            try await user.click(nvdaRow)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.sight.views(of: KeelQuietLineView.self, in: sheetView).isEmpty)
            #expect(user.store.draftNote(forContractId: nvda.id) == nil)

            // Even if passed directly to OrderFormView, an outside-window draft note stays hidden.
            let formView = try #require(user.sight.views(of: OrderFormView.self, in: sheetView).compactMap { $0 as? OrderFormView }.first)
            let ticket = try #require(user.store.orderTicket())
            let outside = InlineNote(
                area: KeelStore.draftNotes,
                text: expectedKeptTitle(for: nvda, in: user),
                detail: expectedKeptText(in: user),
                isOutsideWindow: true
            )
            formView.configure(ticket: ticket, draftNote: outside, localizer: user.store.localizer)
            #expect(user.sight.views(of: KeelQuietLineView.self, in: formView).isEmpty)
        }
    }

    // MARK: - Second round: no torn words across the two drawn lines of NoticeCapsuleView

    private func assertCleanTwoLines(
        drawn: Set<DrawnText>,
        wholeTokens: [String],
        context: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(!drawn.isEmpty, "\(context): no drawn text", sourceLocation: sourceLocation)
        for item in drawn {
            #expect(!item.isCutOff, "\(context): cut off \(item)", sourceLocation: sourceLocation)
        }
        let lines = drawn.flatMap(\.lines)
        #expect(!lines.isEmpty && lines.count <= 2, "\(context): expected 1..2 lines, got \(lines.count): \(lines)", sourceLocation: sourceLocation)
        for token in wholeTokens {
            #expect(
                lines.contains { $0.contains(token) },
                "\(context): token '\(token)' was torn across lines \(lines)",
                sourceLocation: sourceLocation
            )
        }
    }

    @Test(
        "A169 R2: kept-draft capsule never tears right, date, strike, or symbol across lines (TSLA, GOOGL 172.5 & 1002.5, put/call, EN/ZH, 960/1280/1440)",
        arguments: languages, [960.0, 1280.0, 1440.0]
    )
    func keptDraftCapsuleNeverTearsWords(_ language: AppLanguageChoice, _ width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 700, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let specs: [(symbol: String, strike: Double, strikeText: String, right: OptionRight)] = [
                ("TSLA", 340, "340", .put),
                ("TSLA", 340, "340", .call),
                ("GOOGL", 172.5, "172.5", .put),
                ("GOOGL", 172.5, "172.5", .call),
                ("GOOGL", 1002.5, "1002.5", .put),
                ("GOOGL", 1002.5, "1002.5", .call)
            ]
            // Chinese option tokens: Dec 18, Put, Call
            let zhDate = "12\u{6708}18\u{65E5}"
            let zhPut = "\u{770B}\u{8DCC}"
            let zhCall = "\u{770B}\u{6DA8}"

            for spec in specs {
                let contract = try CanonicalMarket.optionContract(
                    underlying: spec.symbol,
                    expiry: "20261218",
                    strike: spec.strike,
                    right: spec.right
                )
                let title = expectedKeptTitle(for: contract, in: user)
                let text = expectedKeptText(in: user)
                user.store.tell(.info, "checkmark", title, text, goal: .orders, key: "draft")
                #expect(await user.waits { user.capsule?.notice?.title == title })
                await user.settle()
                let capsule = try #require(user.capsule)
                #expect(user.place(of: capsule).width <= (width < 1440 ? 268.5 : 400.5))
                let drawn = user.drawnTexts(in: capsule)
                let tokens: [String] = language == .simplifiedChinese
                    ? [spec.symbol, zhDate, spec.strikeText, spec.right == .put ? zhPut : zhCall]
                    : [spec.symbol, "Dec", "18", spec.strikeText, spec.right.rawValue]
                assertCleanTwoLines(
                    drawn: drawn,
                    wholeTokens: tokens,
                    context: "\(language) \(Int(width)) \(spec.symbol) \(spec.strikeText) \(spec.right.rawValue)"
                )
            }
        }
    }

    @Test("A169 R2: other two-line bell notices stay within two lines, unclipped, and keep tokens intact", arguments: [960.0, 1280.0, 1440.0])
    func otherTwoLineNoticesStayClean(_ width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 700) { user in
            user.marketMoves = false
            // Chinese tokens: Put, Call, Dec 18
            let zhPut = "\u{770B}\u{8DCC}"
            let zhCall = "\u{770B}\u{6DA8}"
            let zhDate = "12\u{6708}18\u{65E5}"
            let cases: [(name: String, tone: Notice.Tone, title: String, text: String, tokens: [String])] = [
                (
                    "EN option fill",
                    .good,
                    "Bought 2 of 10 TSLA Dec 18 340 Put",
                    "the last 1 at 9.07",
                    ["TSLA", "Dec", "18", "340", "Put", "9.07"]
                ),
                (
                    "ZH option fill",
                    .good,
                    // Bought 2 of 10 TSLA Dec 18 340 Put / the last 1 at 9.07
                    "\u{5DF2}\u{4E70}\u{5165} 2/10 TSLA \(zhDate) 340 \(zhPut)",
                    "\u{6700}\u{8FD1} 1 \u{5F20} 9.07",
                    ["TSLA", zhDate, "340", zhPut, "9.07"]
                ),
                (
                    "ZH no-stop option warning",
                    .error,
                    // GOOGL Dec 18 172.5 Call has no stop / Order cancelled
                    "GOOGL \(zhDate) 172.5 \(zhCall) \u{5DF2}\u{65E0}\u{6B62}\u{635F}",
                    "\u{8BA2}\u{5355}\u{5DF2}\u{64A4}\u{9500}",
                    ["GOOGL", zhDate, "172.5", zhCall]
                ),
                (
                    "EN single-string long option notice",
                    .warning,
                    "Order on GOOGL Dec 18 172.5 Put was modified to 5.40",
                    "",
                    ["GOOGL", "Dec", "18", "172.5", "Put", "5.40"]
                ),
                (
                    "ZH option date near line break",
                    .info,
                    // Sent: Sell 100 TSLA Dec 18 340 Put / Limit 9.07
                    "\u{5DF2}\u{53D1}\u{9001}\u{FF1A}\u{5356}\u{51FA} 100 \u{5F20} TSLA \(zhDate) 340 \(zhPut)",
                    "\u{9650}\u{4EF7} 9.07",
                    ["100", "TSLA", zhDate, "340", zhPut, "9.07"]
                ),
                (
                    "ZH single-string long option notice",
                    .warning,
                    // Order on TSLA Dec 18 340 Call was modified to 9.07
                    "TSLA \(zhDate) 340 \(zhCall) \u{8BA2}\u{5355}\u{5DF2}\u{6539}\u{4E3A} 9.07",
                    "",
                    ["TSLA", zhDate, "340", zhCall, "9.07"]
                )
            ]

            for item in cases {
                user.store.tell(item.tone, "checkmark", item.title, item.text, goal: .orders, key: "r2-test")
                #expect(await user.waits { user.capsule?.notice?.title == item.title })
                await user.settle()
                let capsule = try #require(user.capsule)
                #expect(user.place(of: capsule).width <= (width < 1440 ? 268.5 : 400.5))
                assertCleanTwoLines(
                    drawn: user.drawnTexts(in: capsule),
                    wholeTokens: item.tokens,
                    context: "\(Int(width)) \(item.name)"
                )
            }
        }
    }

    // MARK: - Visual review pictures (written to .build/pictures-of-mine when KEEL_A169_PICTURES=1)

    @Test("Capture A169 review pictures (EN & ZH, dark & light)")
    func captureA169Pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A169_PICTURES"] == "1" else { return }
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func saveBoth(_ name: String, user: AppUser, size: CGSize) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                let root = user.controller.workspaceRootView
                root.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(view: root, size: size, appearance: appearance)
                try data.write(to: outDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        for (lang, tag) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            // 1. Stock (NVDA) at 1440x900
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: lang)) { user in
                user.marketMoves = false
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await fillOrder(quantity: "7", in: user)
                try await closeOrderWindow(byRoundClose: false, in: user)
                #expect(await user.waits { user.capsule?.notice?.title == expectedKeptTitle(for: nvda, in: user) })
                await user.settle()
                try await saveBoth("a169-kept-stock-\(tag)", user: user, size: CGSize(width: 1440, height: 900))
            }

            // 2. Canonical option (TSLA Dec 18 340 P) at 1440x900
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: lang)) { user in
                user.marketMoves = false
                let tslaPut = CanonicalMarket.heldTSLAPutContract
                let optRowName = user.store.tradingPhrases.contractName(tslaPut)
                try await user.rightClick(.row(optRowName, in: PortfolioTableView.self))
                try await user.click(.named(addMenuTitle(in: user), in: KeelMenuView.self))
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await fillOrder(quantity: "7", in: user)
                try await closeOrderWindow(byRoundClose: false, in: user)
                #expect(await user.waits { user.capsule?.notice?.title == expectedKeptTitle(for: tslaPut, in: user) })
                await user.settle()
                try await saveBoth("a169-kept-option-\(tag)", user: user, size: CGSize(width: 1440, height: 900))
            }

            // 3. Longest option (GOOGL Dec 18 172.5 P) at 960x700
            try await AppUser.opensKeel(width: 960, height: 700, settings: KeelSettings(language: lang)) { user in
                user.marketMoves = false
                let longest = try CanonicalMarket.optionContract(underlying: "GOOGL", expiry: "20261218", strike: 172.5, right: .put)
                #expect(await user.store.openOrderTicket(for: longest, side: .buy))
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                try await fillOrder(quantity: "7", in: user)
                try await closeOrderWindow(byRoundClose: false, in: user)
                #expect(await user.waits { user.capsule?.notice?.title == expectedKeptTitle(for: longest, in: user) })
                await user.settle()
                try await saveBoth("a169-kept-longest-960-\(tag)", user: user, size: CGSize(width: 960, height: 700))
            }
        }
    }
}
