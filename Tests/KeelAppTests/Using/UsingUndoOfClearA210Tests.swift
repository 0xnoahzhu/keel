import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A210 through the real window, with real clicks and keys: ⌘Z in the order window takes back the Clear of its own draft, and nothing else.
@Suite("Using the app: ⌘Z right after Clear in the order window (A210)", .serialized)
@MainActor
struct UsingUndoOfClearA210Tests {
    nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func say(_ key: String, _ user: AppUser) -> String { user.store.localizer.string(key) }

    private struct Item: Equatable { let title: String, isLit: Bool }

    /// Undo or Redo of the menu Edit, as macOS shows it at this moment.
    private func edit(_ id: CommandId, _ user: AppUser) throws -> Item {
        for menu in user.menuController.mainMenu.items.compactMap(\.submenu) {
            guard let item = menu.items.first(where: { $0.action == id.standardAction }) else { continue }
            menu.update()
            return Item(title: item.title, isLit: item.isEnabled)
        }
        throw AppUserCannot.choose(id.rawValue, "it is in no menu")
    }

    private func undoClear(_ user: AppUser) -> String {
        user.store.localizer.language == .english ? "Undo Clear Ticket" : "\u{64A4}\u{9500}\u{6E05}\u{7A7A}\u{4E0B}\u{5355}\u{7A97}\u{53E3}"
    }

    private func field(_ key: String, _ user: AppUser) throws -> NSTextField {
        let label = say(key, user)
        return try #require(
            user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view).compactMap { $0 as? NSTextField }
                .first { $0.accessibilityLabel() == label || $0.cell?.accessibilityLabel() == label }, "\(label)"
        )
    }

    private func set(_ key: String, to value: String, _ user: AppUser) async throws {
        try await user.click(.view(try field(key, user)))
        await user.press("a", .command)
        await user.type(value)
    }

    private func size(_ isOption: Bool) -> String { isOption ? "ticket.size.contracts" : "ticket.size.quantity" }

    private func open(_ contract: Contract, _ user: AppUser) async throws {
        user.store.setSelection(.position(id: try #require(user.store.livePositions.first { $0.contract.id == contract.id }).id))
        await user.settle()
        await user.press("b")
        #expect(await user.nowSees(.kind(OrderFormView.self)))
        await user.settle()
    }

    private func contract(isOption: Bool, _ user: AppUser) throws -> Contract {
        try #require(user.store.livePositions.first { isOption ? $0.contract.kind == .option : $0.contract.symbol == "MSFT" }).contract
    }

    /// A list without META: the older change that stands behind the window. Ends on Portfolio.
    private func changeAList(_ user: AppUser) async throws {
        await user.press("2", .command)
        try await user.click(.row("META", in: ListPaneView.self))
        await user.press(.delete)
        #expect(await user.nowMisses(.row("META", in: ListPaneView.self)))
        await user.press("1", .command)
        await user.settle()
    }

    /// An order of 25, GTC, at a limit; the keyboard stays in the quantity, whose last letters nobody has taken yet.
    private func write(isOption: Bool, _ user: AppUser) async throws -> OrderDraft {
        try await open(try contract(isOption: isOption, user), user)
        try await set("ticket.change.limitPrice", to: isOption ? "12.35" : "380.00", user)
        try await user.click(.named("GTC", in: OrderFormView.self))
        try await set(size(isOption), to: "25", user)
        let draft = try #require(user.draft), limit = isOption ? 12.35 : 380.0
        #expect(draft.quantity == 25 && draft.tif == .gtc && draft.limitPrice == limit && draft.isTouched)
        return draft
    }

    private func clear(_ user: AppUser) async throws {
        try await user.click(user.button(say("ticket.action.clear", user)))
        #expect(user.draft?.isTouched == false && user.sees(.kind(OrderFormView.self)))
    }

    /// Everything that Undo could take back behind the window.
    private struct Behind: Equatable {
        let lists: [[String]], settings: KeelSettings, rules: Int, kept: [String: OrderDraft]
        @MainActor init(_ user: AppUser) {
            lists = user.store.watchlists.map(\.symbols)
            settings = user.store.settings
            rules = user.store.alertEngineState.rules.count
            kept = user.store.parkedOrderDraftsByKey
        }
    }

    // MARK: - The Three Cases

    @Test("Clear, then ⌘Z: the whole draft is back in the open window, and the change behind it stays", arguments: languages, [false, true])
    func clearThenUndo(language: AppLanguageChoice, isOption: Bool) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await everyOrder(user)
            try await changeAList(user)
            let behind = Behind(user)
            let draft = try await write(isOption: isOption, user)
            #expect(try edit(.undo, user) == Item(title: say("menu.item.undo", user), isLit: true), "the typing")

            try await clear(user)
            #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.text != "25")
            #expect(try edit(.undo, user) == Item(title: undoClear(user), isLit: true))
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            #expect(try field(size(isOption), user).stringValue == "25" && user.keyboardOwner.text == "25")
            #expect(user.sees(.kind(OrderFormView.self)) && !user.store.isOrderReviewOpen && user.store.trading.review == nil)

            // What is older stays behind the window: nothing more to take back here.
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            #expect(user.draft == draft && Behind(user) == behind)
            #expect(await everyOrder(user) == orders)
        }
    }

    @Test("Clear, typing, ⌘Z: the typing goes first, then the draft is back; ⇧⌘Z writes the typing again", arguments: [false, true])
    func typingGoesFirst(isOption: Bool) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let orders = await everyOrder(user)
            let draft = try await write(isOption: isOption, user)
            try await clear(user)
            let empty = try #require(user.keyboardOwner.text)
            await user.press("a", .command)
            await user.type("7")
            #expect(user.draft?.quantity == 7)
            #expect(try edit(.undo, user) == Item(title: "Undo", isLit: true))
            await user.press("z", .command)
            #expect(user.keyboardOwner.text == empty && user.draft?.quantity == Int(empty) && user.draft?.limitPrice != draft.limitPrice)
            await pressRedo(user)
            #expect(user.keyboardOwner.text == "7" && user.draft?.quantity == 7)
            await user.press("z", .command)
            #expect(user.keyboardOwner.text == empty)

            #expect(try edit(.undo, user) == Item(title: undoClear(user), isLit: true))
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            #expect(user.keyboardOwner.text == "25")
            // The typing of the other draft is gone from the field: ⇧⌘Z writes no 7 into this one.
            await pressRedo(user)
            #expect(user.keyboardOwner.text != "7" && user.draft?.quantity != 7)
            #expect(await everyOrder(user) == orders)
        }
    }

    /// Where the keyboard is when ⌘Z is pressed.
    enum Place: String, CaseIterable, Sendable { case field, button, nothing }

    private func puts(keyboard place: Place, isOption: Bool = false, _ user: AppUser) async throws {
        switch place {
        case .field: try await user.click(.view(try field(size(isOption), user)))
        case .button:
            for _ in 0..<40 where !(user.window.firstResponder is KeelButton) { await user.press(.tab) }
            #expect(user.window.firstResponder is KeelButton)
        case .nothing:
            // Without a field and without a button the window itself has the keyboard, as in the review.
            let window = user.controller.orderWindowSheetController.view
            user.window.makeFirstResponder(window)
            #expect(user.window.firstResponder === window)
        }
        await user.settle()
        #expect(user.keyboardOwner.isEditingText == (place == .field))
    }

    @Test("Without a Clear ⌘Z does nothing in the order window: list and kept draft behind it stay", arguments: Place.allCases)
    func olderChangeStays(place: Place) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // A Clear of another contract, and the change of a list after it.
            _ = try await write(isOption: true, user)
            try await clear(user)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            for isListNewest in [false, true] {
                if isListNewest { try await changeAList(user) }
                try await open(try contract(isOption: false, user), user)
                try await puts(keyboard: place, user)
                let behind = Behind(user), draft = user.draft, steps = user.store.undoSnapshot.undoEntries
                #expect(try !edit(.undo, user).isLit && !edit(.redo, user).isLit)
                await user.press("z", .command)
                await pressRedo(user)
                #expect(user.draft == draft && Behind(user) == behind && user.store.undoSnapshot.undoEntries == steps)
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)))
            }
        }
    }

    // MARK: - Where the Keyboard Is, and What Is Newer

    @Test("The window closes after ⌘Z: a draft of the person is kept as it was, also one that was opened again and not changed", arguments: [false, true])
    func theDraftThatCameBackIsKept(isOption: Bool) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let orders = await everyOrder(user), draft = try await write(isOption: isOption, user), id = draft.contract.id
            for round in ["written", "opened again"] {
                try await clear(user)
                await user.press("z", .command)
                #expect(await user.waits { user.draft == draft }, "\(round)")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)), "\(round)")
                #expect(user.store.parkedOrderDraftsByKey[id] == draft, "\(round)")
                try await open(draft.contract, user)
                #expect(user.draft == draft, "\(round)")
            }
            #expect(await everyOrder(user) == orders)
        }
    }

    @Test("With the keyboard on a button or on nothing ⌘Z does the same as in the field", arguments: [Place.button, .nothing])
    func outsideAField(place: Place) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let draft = try await write(isOption: false, user)
            try await clear(user)
            try await puts(keyboard: place, user)
            #expect(try edit(.undo, user) == Item(title: undoClear(user), isLit: true))
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            #expect(!user.store.isOrderReviewOpen)
        }
    }

    @Test("Clear pressed with the space bar: no letter of the old draft comes back in a field, the whole draft does")
    func clearWithTheKeyboard() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let draft = try await write(isOption: false, user)
            let button = try #require(user.button("Clear"))
            for _ in 0..<40 where user.window.firstResponder !== button { await user.press(.tab) }
            #expect(user.window.firstResponder === button)
            await user.press(.space)
            #expect(user.draft?.isTouched == false)
            let empty = user.draft
            try await user.click(.view(try field(size(false), user)))
            #expect(try edit(.undo, user) == Item(title: undoClear(user), isLit: true))
            #expect(user.draft == empty)
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
        }
    }

    @Test("A change that is newer than Clear, and a window that was closed in between: ⌘Z does nothing in the order window")
    func newerChange() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            _ = try await write(isOption: false, user)
            try await clear(user)
            try await user.store.changeSetting(.attachBracket(!user.store.settings.attachBracketByDefault))
            await user.settle()
            var behind = Behind(user), empty = user.draft
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            #expect(user.draft == empty && Behind(user) == behind)

            #expect(await user.store.performUndo())
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            try await open(try contract(isOption: false, user), user)
            (behind, empty) = (Behind(user), user.draft)
            #expect(user.store.undoSnapshot.topUndo?.area == KeelStore.draftNotes)
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            #expect(user.draft == empty && Behind(user) == behind)
        }
    }

    /// Every order that the broker knows: one that was filled at once is no open order any more.
    private func everyOrder(_ user: AppUser) async -> Set<Int> {
        let open = await user.broker.openOrders().map(\.orderId), filled = await user.broker.executions().map(\.orderId)
        return Set(open + filled).union(await user.broker.completedOrders().map(\.order.orderId))
    }

    /// ⇧⌘Z as macOS makes it from the key: "z", and "Z" without the modifiers. The menu bar does not know the press that `AppUser` makes.
    private func pressRedo(_ user: AppUser) async {
        guard let made = CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: true) else { fatalError("macOS makes no event") }
        made.flags = [.maskCommand, .maskShift]
        guard let press = NSEvent(cgEvent: made) else { fatalError("AppKit makes no event for this key") }
        if !user.window.performKeyEquivalent(with: press), !user.menuController.mainMenu.performKeyEquivalent(with: press) {
            user.window.sendEvent(press)
        }
        await user.settle()
        if user.marketMoves { await user.marketMovesOnce() }
    }

    // MARK: - The Market of Now, and the Newer Draft

    @Test("Typed prices come back as they were, a proposed one at the market of now, with the sums and Review of now", arguments: [false, true])
    func marketOfNow(isOption: Bool) async throws {
        try await AppUser.opensKeel { user in
            let contract = try contract(isOption: isOption, user)
            try await open(contract, user)
            if !isOption {
                if user.draft?.hasBracket != true { try await user.click(.named("Stop and target", in: OrderFormView.self)) }
                try await set("ticket.field.bracketStop", to: "300.00", user)
            }
            try await set(size(isOption), to: "25", user)
            let draft = try #require(user.draft)
            #expect(draft.proposedPrices.contains(.limit) && draft.quantity == 25)
            try await clear(user)
            for _ in 0..<400 where user.draft?.limitPrice == draft.limitPrice { await user.marketMovesOnce() }
            user.marketMoves = false
            // What the emptied window proposes: the ask of now on the grid of prices.
            let proposed = user.draft?.limitPrice
            #expect(proposed != draft.limitPrice)
            await user.press("z", .command)
            #expect(await user.waits { user.draft?.quantity == 25 })
            let back = try #require(user.draft)
            #expect(back.limitPrice == proposed)
            #expect(back.bracketStopPrice == draft.bracketStopPrice && back.isSameOrder(as: draft))
            let shown = try #require(user.controller.orderWindowSheetController.currentTicketViewModel)
            let now = try #require(user.store.orderTicket())
            #expect(shown.draft == now.draft && shown.footer == now.footer && shown.metrics == now.metrics)
            #expect(shown.reviewDisabledReason == now.reviewDisabledReason)
            #expect(user.controller.orderWindowSheetController.isReviewButtonEnabled == (now.reviewDisabledReason == nil))
        }
    }

    @Test("Changed with the mouse after Clear: ⌘Z brings the old draft, ⇧⌘Z the newer one, ⌘Z the old one again", arguments: languages, [false, true])
    func newerDraftIsKept(language: AppLanguageChoice, isOption: Bool) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await everyOrder(user)
            let draft = try await write(isOption: isOption, user)
            try await clear(user)
            try await user.click(.named("GTC", in: OrderFormView.self))
            try await user.click(.named(say("ticket.side.sell", user), in: OrderFormView.self))
            let newer = try #require(user.draft)
            #expect(newer.side == .sell && newer.tif == .gtc && newer.isTouched)
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            let redo = language == .english ? "Redo Clear Ticket" : "\u{91CD}\u{505A}\u{6E05}\u{7A7A}\u{4E0B}\u{5355}\u{7A97}\u{53E3}"
            #expect(try edit(.redo, user) == Item(title: redo, isLit: true))
            await pressRedo(user)
            #expect(await user.waits { user.draft == newer })
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })

            // Whoever has worked on in the old draft does not lose that to ⇧⌘Z.
            try await user.click(.named("DAY", in: OrderFormView.self))
            let further = user.draft
            #expect(further?.tif == .day)
            #expect(try !edit(.redo, user).isLit)
            await pressRedo(user)
            #expect(user.draft == further)
            #expect(await everyOrder(user) == orders)
        }
    }

    /// Everything in the window that names the side: title, segment, sentence beside Review, and the line of the draft on the chart.
    private func allSay(_ side: OrderSide, _ contract: Contract, _ user: AppUser) throws {
        let window = user.controller.orderWindowSheetController, ticket = try #require(window.currentTicketViewModel)
        let buys = say("ticket.side.buy", user), sells = say("ticket.side.sell", user)
        let word = side == .buy ? buys : sells, other = side == .buy ? sells : buys
        #expect(user.draft?.side == side && user.draft?.contract == contract && ticket.draft.contract == contract)
        let title = window.view.accessibilityLabel() ?? ""
        #expect(title.contains(word) && !title.contains(other), "\(title)")
        let segment = user.sight.views(of: KeelSegmentedControl.self, in: window.formView).compactMap { $0 as? KeelSegmentedControl }
            .first { $0.accessibilityLabel() == say("ticket.ui.side", user) }
        #expect(segment?.selectedId == side.rawValue)
        let sentence = ticket.footer.sentence
        #expect(sentence.contains(word) && !sentence.contains(other), "\(sentence)")
        #expect((window.view.accessibilityValue() as? String)?.contains(sentence) == true)
        let line = window.leftColumnView.chartCanvasView.model.lines.first { $0.id == "draft.entry" }
        #expect(contract.kind == .option || line != nil)
        // The line is black and white for both sides; the first word of its tag says which (A209).
        #expect(line == nil || (line?.tone == .draftEntry && line?.label.hasPrefix(word) == true), "\(String(describing: line))")
    }

    @Test("The draft that comes back has its own side and contract, and the whole window says so", arguments: languages, [false, true])
    func ownSide(language: AppLanguageChoice, isOption: Bool) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let draft = try await write(isOption: isOption, user)
            try allSay(.buy, draft.contract, user)
            try await clear(user)
            try await user.click(.named(say("ticket.side.sell", user), in: OrderFormView.self))
            try allSay(.sell, draft.contract, user)
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            try allSay(.buy, draft.contract, user)
            await pressRedo(user)
            #expect(await user.waits { user.draft?.side == .sell })
            try allSay(.sell, draft.contract, user)
        }
    }

    @Test("Two Clears of one draft come back one after the other; with the window closed Redo leaves no draft that nobody has written")
    func twoClears() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let first = try await write(isOption: false, user), id = first.contract.id
            try await clear(user)
            try await set(size(false), to: "3", user)
            let second = try #require(user.draft)
            try await clear(user)
            await user.press("z", .command)
            #expect(await user.waits { user.draft == second })
            await user.press("z", .command)
            #expect(await user.waits { user.draft == first })
            #expect(try !edit(.undo, user).isLit)
            await pressRedo(user)
            #expect(await user.waits { user.draft == second })
            await pressRedo(user)
            #expect(await user.waits { user.draft?.isTouched == false })
            await user.press("z", .command)
            #expect(await user.waits { user.draft == second })

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            #expect(user.store.parkedOrderDraftsByKey == [id: second])
            await pressRedo(user)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey.isEmpty })
            await user.press("z", .command)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey == [id: second] })
            #expect(user.draft == nil)
        }
    }

    // MARK: - Review, Sending, Lock, Changed Orders

    @Test("In the review, while the order is being sent and behind the lock ⌘Z does nothing; back in the form it does")
    func reviewSendingAndLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let draft = try await write(isOption: false, user)
            try await clear(user)
            try await set(size(false), to: "3", user)
            let newer = try #require(user.draft), orders = await everyOrder(user)

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.press("z", .command)
            #expect(user.draft == newer)
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            #expect(user.draft == newer)
            // Keys do nothing for up to a second after the PIN (A176): what ⌘Z does in the review shows only afterwards.
            try await Task.sleep(for: .seconds(PostPinKeyGuard.maxDuration + 0.5))

            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            #expect(user.draft == newer && user.store.isOrderReviewOpen && user.sees(.kind(OrderReviewView.self)))

            await user.press(.escape)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press("z", .command)
            #expect(await user.waits { user.draft == draft })
            #expect(await everyOrder(user) == orders)

            // Sent by the hand of the person, and IBKR has not answered yet.
            await pressRedo(user)
            #expect(await user.waits { user.draft == newer })
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.broker.meetNextOrder(with: .late)
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(user.store.isReviewBeingSent)
            #expect(try !edit(.undo, user).isLit && !edit(.redo, user).isLit)
            await user.press("z", .command)
            await pressRedo(user)
            #expect(user.store.isReviewBeingSent && user.draft == newer)
            for _ in 0..<2_000 where !user.store.trading.onTheirWay.isEmpty {
                await user.broker.answerLateOrder()
                try? await Task.sleep(for: .milliseconds(1))
            }
            await user.settle()
            let sent = await everyOrder(user).subtracting(orders)
            #expect(sent.count == 1, "\(sent)")
        }
    }

    @Test("The change of a working order has no Clear, and ⌘Z leaves it as it is")
    func changeOfAnOrder() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            _ = try await write(isOption: false, user)
            try await clear(user)
            await user.press(.escape)
            let orders = await everyOrder(user)
            let order = try #require(user.store.effectiveOpenOrders.first { $0.contract.symbol == "AAPL" && $0.limitPrice != nil })
            #expect(await user.store.openOrderChange(id: order.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.button("Clear") == nil)
            await user.settle()
            let ticket = user.controller.orderWindowSheetController.currentTicketViewModel?.draft
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            #expect(user.controller.orderWindowSheetController.currentTicketViewModel?.draft == ticket)
            #expect(user.draft == nil && user.store.parkedOrderDraftsByKey.isEmpty)
            #expect(await everyOrder(user) == orders)
        }
    }

    // MARK: - Every Other Field

    /// Fields that have nothing to do with the order window.
    enum Other: String, CaseIterable, Sendable { case search, alert, list, settings }

    @Test("⌘Z in another field is about its own typing only, also right after a Clear", arguments: Other.allCases)
    func otherFields(other: Other) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let main = user.window
            if other == .settings {
                #expect(await user.store.dispatchCommand(.settings))
                _ = try #require(await user.opensWindow("settings"))
            }
            _ = try await write(isOption: false, user)
            try await clear(user)
            if other != .settings { await user.press(.escape) }
            switch other {
            case .search: await user.press("k", .command)
            case .alert:
                try await user.chooses("Trade", "Add Alert…")
                try await user.click(.kind(AlertInputField.self))
            case .list: try await user.chooses("File", "New List…")
            case .settings:
                // The order window stays open in the main window.
                await user.turns(to: try #require(await user.opensWindow("settings")))
                let strip = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
                strip.scrollToVisible(strip.bounds)
                await user.settle()
                try await user.click(.named("Add\u{2026}", in: MarketStripReorderView.self))
            }
            #expect(await user.waits { user.keyboardOwner.isEditingText })
            let behind = Behind(user), draft = user.draft, steps = user.store.undoSnapshot.undoEntries
            #expect(steps.last?.area == (other == .list ? UndoArea.lists : KeelStore.draftNotes))
            let before = user.keyboardOwner.text
            #expect(try !edit(.undo, user).isLit)
            await user.press("z", .command)
            await user.type("5")
            #expect(user.keyboardOwner.text != before)
            #expect(try edit(.undo, user) == Item(title: "Undo", isLit: true))
            await user.press("z", .command)
            #expect(user.keyboardOwner.text == before)
            await user.press("z", .command)
            #expect(user.draft == draft && Behind(user) == behind && user.store.undoSnapshot.undoEntries == steps)
            if other == .settings { await user.turns(to: main) }
        }
    }
}
