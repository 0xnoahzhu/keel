import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A181: "Add Stop Keeps the Way Back" — real-window tests in English and Simplified Chinese.
@Suite("Using the app: add stop keeps the way back (A181)")
@MainActor
struct UsingAddStopKeepsTheWayBackA181Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func loc(_ key: String, in user: AppUser) -> String {
        user.store.localizer.string(key)
    }

    private func expectedDiscardedText(for contract: Contract, in user: AppUser) -> String {
        let label = user.store.tradingPhrases.contractLabel(contract)
        switch user.store.localizer.language {
        case .english:
            return "Discarded the \(label) draft."
        case .simplifiedChinese:
            // Discarded the %@ draft.
            return "\u{5DF2}\u{4E22}\u{5F03} \(label) \u{8349}\u{7A3F}\u{3002}"
        }
    }

    private func expectedUndoMenuTitle(in user: AppUser) -> String {
        switch user.store.localizer.language {
        case .english:
            return "Undo Discard Draft"
        case .simplifiedChinese:
            // Undo Discard Draft
            return "\u{64A4}\u{9500}\u{4E22}\u{5F03}\u{8349}\u{7A3F}"
        }
    }

    private func expectedRedoMenuTitle(in user: AppUser) -> String {
        switch user.store.localizer.language {
        case .english:
            return "Redo Discard Draft"
        case .simplifiedChinese:
            // Redo Discard Draft
            return "\u{91CD}\u{505A}\u{4E22}\u{5F03}\u{8349}\u{7A3F}"
        }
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

    private func closeOrderWindow(in user: AppUser) async throws {
        await user.press(.escape)
        if user.sees(.kind(OrderFormView.self)) {
            await user.press(.escape)
        }
        #expect(await user.nowMisses(.kind(OrderFormView.self)))
        await user.settle()
    }

    private func fillEditedAmznDraft(in user: AppUser) async throws {
        try await user.click(.named(loc("ticket.size.mode.shares", in: user), in: OrderFormView.self))
        await user.settle()
        try await setField(loc("ticket.size.quantity", in: user), to: "250", in: user)
        try await setField(loc("ticket.change.limitPrice", in: user), to: "215.00", in: user)
        if user.draft?.hasBracket != true {
            try await user.click(.named(loc("ticket.bracket.title", in: user), in: OrderFormView.self))
            await user.settle()
        }
        try await setField(loc("ticket.field.bracketStop", in: user), to: "210.00", in: user)
        try await setField(loc("ticket.field.bracketTarget", in: user), to: "230.00", in: user)
        try await user.click(.named("GTC", in: OrderFormView.self))
        await user.settle()
    }

    @Test("A181: preview of non-held AMZN + Add Stop replaces parked draft; Undo in window and Cmd-Z after closing restore it in both languages", arguments: languages)
    func previewNonHeldStockAddStopAndUndoBothLanguages(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let amzn = try #require(user.store.equityOrIndexContract(forSymbol: "AMZN"))
            #expect(!user.store.effectivePositions.contains { $0.contract.symbol == "AMZN" && $0.contract.kind != .option })

            // 1. Open AMZN from the sidebar watchlist, enter a rich touched draft, and close so it is kept.
            try await user.click(.row("AMZN", in: ListPaneView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await fillEditedAmznDraft(in: user)
            let originalDraft = try #require(user.draft)
            #expect(originalDraft.side == .buy)
            #expect(originalDraft.quantity == 250)
            #expect(originalDraft.limitPrice == 215.00)
            #expect(originalDraft.bracketStopPrice == 210.00)
            #expect(originalDraft.bracketTargetPrice == 230.00)
            #expect(originalDraft.tif == .gtc)
            try await closeOrderWindow(in: user)
            #expect(user.store.parkedOrderDraftsByKey[amzn.id] == originalDraft)

            // 2. Open the preview of AMZN (no position held) and invoke Add Stop...
            try await user.click(.row("AMZN", in: ListPaneView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(await user.store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.settle()

            let stopDraft = try #require(user.draft)
            #expect(stopDraft.orderType == "STP")
            #expect(stopDraft.side == .sell)
            #expect(stopDraft.quantity == 80)
            #expect(stopDraft.stopPrice == 212.00)
            #expect(stopDraft.tif == .gtc)

            // 3. Discarded note stands in the store in the active language, and Edit › Undo names Discard Draft.
            let expectedNote = expectedDiscardedText(for: amzn, in: user)
            #expect(user.store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedNote)
            #expect(user.store.draftNote(forContractId: amzn.id)?.text == expectedNote)
            #expect(CommandRouter.find(.undo, in: user.store.menus())?.title == expectedUndoMenuTitle(in: user))
            // Consistent with A124 / N70: undoable discard leaves no bell capsule toast or inline Undo bar.
            #expect(user.notes(expectedNote).isEmpty)

            // 4. Undo while the order window is open restores every field in the form, and Redo restores the stop.
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft == originalDraft)
            #expect(try field(labelled: loc("ticket.size.quantity", in: user), in: user).stringValue == "250")
            #expect(try field(labelled: loc("ticket.change.limitPrice", in: user), in: user).stringValue == "215.00")

            #expect(await user.store.performRedo())
            await user.settle()
            #expect(user.draft == stopDraft)
            #expect(try field(labelled: loc("ticket.size.quantity", in: user), in: user).stringValue == "80")

            // 5. Close the order window (and Peek), then press real Cmd-Z with the window closed!
            try await closeOrderWindow(in: user)
            if user.store.overlays.isPeekOpen {
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            }
            // Nothing was changed in the stop that Keel filled in: it leaves no draft (`A212`).
            #expect(user.store.parkedOrderDraftsByKey[amzn.id] == nil)
            let undoItem = try #require(CommandRouter.find(.undo, in: user.store.menus()))
            #expect(undoItem.isEnabled)
            #expect(undoItem.title == expectedUndoMenuTitle(in: user))

            await user.press("z", .command)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[amzn.id] == originalDraft })

            // Reopen AMZN in the order window and confirm every field is back on screen.
            try await user.click(.row("AMZN", in: ListPaneView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft == originalDraft)
            #expect(try field(labelled: loc("ticket.size.quantity", in: user), in: user).stringValue == "250")
            #expect(try field(labelled: loc("ticket.change.limitPrice", in: user), in: user).stringValue == "215.00")

            // Close again and press real Shift-Cmd-Z (or Edit › Redo) to confirm Redo brings back the stop draft.
            try await closeOrderWindow(in: user)
            let redoItem = try #require(CommandRouter.find(.redo, in: user.store.menus()))
            #expect(redoItem.isEnabled)
            #expect(redoItem.title == expectedRedoMenuTitle(in: user))
            await user.press("z", [.command, .shift])
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[amzn.id] == stopDraft })
        }
    }

    @Test("A181: clicking Fix and Send Again in rejected-stop preview replaces draft and restores via Undo and Cmd-Z", arguments: languages)
    func rejectedStopPreviewPrimaryButtonAndUndo(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))

            // 1. Park an edited AAPL draft.
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named(loc("ticket.size.mode.shares", in: user), in: OrderFormView.self))
            await user.settle()
            try await setField(loc("ticket.size.quantity", in: user), to: "175", in: user)
            try await setField(loc("ticket.change.limitPrice", in: user), to: "216.50", in: user)
            let originalDraft = try #require(user.draft)
            try await closeOrderWindow(in: user)
            #expect(user.store.parkedOrderDraftsByKey[aapl.id] == originalDraft)

            // 2. Navigate to Notifications, preview the canonical rejected AAPL stop ("n1"), and click Fix and Send Again...
            await user.store.navigate(to: .notifications)
            await user.settle()
            user.store.setSelection(.notification(id: "n1"))
            await user.settle()
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            let fixTitle = loc("peek.fact.b.fixSend", in: user)
            try await user.click(.named(fixTitle, in: PeekCommandBarView.self))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.settle()

            let stopDraft = try #require(user.draft)
            #expect(stopDraft.orderType == "STP" && stopDraft.side == .sell && stopDraft.quantity == 50 && stopDraft.stopPrice == 220.00)
            let expectedNote = expectedDiscardedText(for: aapl, in: user)
            #expect(user.store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedNote)
            #expect(user.store.draftNote(forContractId: aapl.id)?.text == expectedNote)

            // 3. Undo in the order window restores AAPL 175 @ 216.50; Redo restores STP 50 @ 220.00.
            #expect(await user.store.performUndo())
            await user.settle()
            #expect(user.draft == originalDraft)
            #expect(await user.store.performRedo())
            await user.settle()
            #expect(user.draft == stopDraft)

            // 4. Close the order window and press real Cmd-Z -> restores AAPL 175 @ 216.50 as parked draft.
            try await closeOrderWindow(in: user)
            #expect(user.store.parkedOrderDraftsByKey[aapl.id] == nil)
            await user.press("z", .command)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[aapl.id] == originalDraft })
        }
    }
}
