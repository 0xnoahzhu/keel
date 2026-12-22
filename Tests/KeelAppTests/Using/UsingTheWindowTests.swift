import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelUI

/// The window itself: questions, the search panel, the list in the sidebar. S1 to S5 are findings of `docs/dev/reviews/WALK-1.md`;
/// whoever repairs one takes its `withKnownIssue` away.
@Suite("Using the app: the window, the search panel and the sidebar list")
@MainActor
struct UsingTheWindowTests {
    @Test("S1: Keep Orders closes the question, Cancel All Orders cancels them")
    func questionAnswersClick() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Cancel All Orders…")
            try await user.click("Keep Orders")
            await withKnownIssue("S1", isIntermittent: true) {
                #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            }
            #expect(!user.store.liveOpenOrders.isEmpty)
        }
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Cancel All Orders…")
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            await withKnownIssue("S1", isIntermittent: true) {
                #expect(await user.waits { user.store.liveOpenOrders.isEmpty })
            }
        }
    }

    @Test("S1: Delete List deletes the list")
    func deleteList() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "Manage Lists…")
            try await user.click("Delete this list")
            #expect(await user.nowSees(.named("Delete List", in: KeelConfirmationAlertView.self)))
            let before = user.store.watchlists.count
            try await user.click(.named("Delete List", in: KeelConfirmationAlertView.self))
            await withKnownIssue("S1", isIntermittent: true) {
                #expect(await user.waits { user.store.watchlists.count == before - 1 })
            }
        }
    }

    @Test("S2: Command-K and Command-F open the search panel ready to type", arguments: ["k", "f"])
    func searchPanelTakesTyping(key: Character) async throws {
        try await AppUser.opensKeel { user in
            await user.press(Key(key), .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            await withKnownIssue("S2", isIntermittent: true) {
                #expect(await user.waits { user.keyboardOwner.isEditingText })
                await user.type("aap")
                #expect(user.keyboardOwner.text == "aap")
                #expect(user.sees(.kind(CommandPalettePopover.self)))
            }
        }
    }

    @Test("S3: after the key A the symbol can be typed at once")
    func addFieldTakesTyping() async throws {
        try await AppUser.opensKeel { user in
            await user.press("a")
            #expect(await user.nowSees(.kind(NSTextField.self, in: ListPaneView.self)))
            await withKnownIssue("S3", isIntermittent: true) {
                #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ListPaneView.self))
                await user.type("s")
                #expect(user.draft == nil)
                #expect(user.keyboardOwner.text == "s")
            }
        }
    }

    @Test("S3: after New List the name can be typed at once")
    func nameFieldTakesTyping() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "New List…")
            await withKnownIssue("S3", isIntermittent: true) {
                #expect(user.keyboardOwner.isEditingText && user.keyboardOwner.isIn(ListPaneView.self))
                await user.type("Watch")
                await user.press(.return)
                #expect(await user.waits { user.store.watchlists.contains { $0.name == "Watch" } })
            }
        }
    }

    @Test("S4: Esc closes the field of a list and adds nothing")
    func escapeAddsNothing() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await user.type("DIS")
            await user.press(.escape)
            withKnownIssue("S4", isIntermittent: true) {
                #expect(user.symbolsOfList == before)
            }
            #expect(await user.nowMisses(.kind(NSTextField.self, in: ListPaneView.self)))
        }
    }

    @Test("S4: a click elsewhere closes the field of a list and adds nothing")
    func clickElsewhereAddsNothing() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await user.type("NF")
            try await user.click(.at(800, 700))
            withKnownIssue("S4", isIntermittent: true) {
                #expect(user.symbolsOfList == before)
            }
        }
    }

    // Every change of the store sets the grey text of the field again (ListPaneView.syncTitleFields). AppKit then begins the editing
    // anew, the field reports that the editing has ended, and that is taken for Return. So it happens at the first symbol already.
    @Test("S5: a symbol is added by Return and not by a letter")
    func onlyReturnAdds() async throws {
        try await AppUser.opensKeel { user in
            let before = user.symbolsOfList
            await user.press("a")
            try await user.click(.kind(NSTextField.self, in: ListPaneView.self))
            await withKnownIssue("S5", isIntermittent: true) {
                await user.type("PLTR")
                #expect(user.symbolsOfList == before)
                await user.press(.return)
                #expect(await user.waits { user.symbolsOfList == before + ["PLTR"] })
                await user.type("S")
                #expect(user.symbolsOfList == before + ["PLTR"])
            }
        }
    }
}

extension AppUser {
    /// The symbols of the list in the sidebar.
    var symbolsOfList: [String] {
        store.watchlists.first { $0.id == store.selectedWatchlistId }?.symbols ?? []
    }
}
