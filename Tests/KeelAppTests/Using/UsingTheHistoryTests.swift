import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Portfolio, tab History, with mouse and keyboard (`PLAN.md` A42). Every statement is an invented file that the test writes itself.
@Suite("Using the app: the history of trades")
@MainActor
struct UsingTheHistoryTests {
    private typealias Row = StatementWriter.Row

    private static let twoTrades = [
        Row(symbol: "NVDA", time: "2026-12-01, 10:15:00", quantity: "10", price: "180.5", commission: "-0.35"),
        Row(symbol: "NVDA", time: "2026-12-02, 11:00:00", quantity: "-10", price: "182", commission: "-0.35", profit: "14.3", code: "C")
    ]

    private static func file(_ text: Data, _ name: String = "statement.csv") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try text.write(to: file)
        return file
    }

    private static func statement(_ rows: [Row], account: String = "DU0000000") throws -> URL {
        try file(StatementWriter(account: account, period: "December 1, 2026 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST", rows: rows).data)
    }

    private func opensImport(_ user: AppUser) async throws -> ImportStatementSheet {
        try await user.click("History 99")
        try await user.click(.named("Import Statement…", in: HistoryView.self))
        #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
        return try #require(user.sight.views(of: ImportStatementSheet.self).first as? ImportStatementSheet)
    }

    // MARK: - The List

    @Test("Click, arrow keys, Space and Escape: the preview shows each trade that the keys reach")
    func listAndPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
            try await user.click(.row("AMD", in: HistoryTableView.self).part(0.3, 0.5))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            #expect(await user.nowSees("Sold 100 @ 131.20"))
            await user.press(.down)
            #expect(await user.nowSees("Bought 100 @ 571.30"))
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            #expect(user.keyboardOwner.responder is HistoryTableView)
        }
    }

    @Test("Replay This Moment at the end of the row: the replay stands at the trade, and Portfolio says one sentence")
    func replayFromTheRow() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            let row = Spot.row("AMD", in: HistoryTableView.self)
            try await user.click(row.part(0.3, 0.5))
            let table = try #require(user.sight.views(of: HistoryTableView.self).first as? HistoryTableView)
            let id = try #require(table.selectedId)
            #expect(await user.waits { user.store.replayRefusal(of: id) == nil })
            let place = try #require((0..<table.numberOfRows).compactMap { table.replayRect(ofRow: $0) }.first)
            let point = table.convert(CGPoint(x: place.midX, y: place.midY), to: nil)
            try await user.click(.at(point.x, point.y))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            #expect(await user.nowSees("Back to Today"))
            try await user.click("Portfolio")
            #expect(await user.waits { !user.store.isPortfolioKnown })
        }
    }

    @Test("The search field shows one symbol; Escape shows all of them again")
    func search() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            try await user.click(.kind(NSTextField.self, in: HistoryView.self))
            await user.type("tsla")
            #expect(await user.nowMisses(.row("AMD", in: HistoryTableView.self)))
            #expect(user.sees(.row("TSLA", in: HistoryTableView.self)))
            await user.press(.escape)
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
        }
    }

    @Test("The right-click menu of a trade: only its symbol, and all of them again")
    func menu() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            try await user.rightClick(.row("AMD", in: HistoryTableView.self))
            #expect(await user.nowSees(.row("Replay This Moment")))
            try await user.click(.row("Show Only AMD"))
            #expect(await user.nowMisses(.row("SPY", in: HistoryTableView.self)))
            try await user.rightClick(.row("AMD", in: HistoryTableView.self))
            try await user.click(.row("Show All Symbols"))
            #expect(await user.nowSees(.row("SPY", in: HistoryTableView.self)))
        }
    }

    @Test("The gallery has one tile per trade date; Right goes to the trades of the next one")
    func gallery() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            try await user.click("Show as a gallery of tiles")
            #expect(await user.nowSees(.kind(HistoryGalleryView.self)))
            let gallery = try #require(user.sight.views(of: HistoryGalleryView.self).first as? HistoryGalleryView)
            try await user.click(Spot.view(gallery).part(0.05, 0.02))
            let first = try #require(gallery.selectedId)
            await user.press(.right)
            #expect(await user.waits { gallery.selectedId != nil && gallery.selectedId != first })
        }
    }

    // MARK: - Import

    @Test("Import Statement…, Choose File…: the window closes, a line says what came, History has it instead of the invented trades")
    func importByChoosing() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.statement(Self.twoTrades)
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
            #expect(await user.nowSees("History 2"))
            #expect(!user.notes("2 new trades.").isEmpty)
            #expect(await user.nowSees(.row("NVDA", in: HistoryTableView.self)))
            #expect(!user.sees(.row("AMD", in: HistoryTableView.self)))
        }
    }

    @Test("A wrong file is named in the window, the step that helps is marked, and Escape closes the window")
    func wrongFile() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.file(Data("Statement,Header,Field Name,Field Value\nTransaction History,Header,Date,Account\n".utf8))
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.waits { user.store.tradeHistory.problem != nil })
            #expect(user.sees(.kind(ImportStatementSheet.self)))
            #expect(user.store.tradeHistory.importViewModel(localizer: user.store.localizer).markedStep == 2)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
            #expect(user.sees("History 99"))
        }
    }

    @Test("A file dropped on the list is imported; two files at once and a folder are not taken")
    func dropOnTheList() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let file = try Self.statement(Self.twoTrades), other = try Self.statement([])
            #expect(view.draggingEntered(FileDrag([file, other])) == [])
            #expect(view.draggingEntered(FileDrag([file.deletingLastPathComponent()])) == [])
            let drag = FileDrag([file])
            #expect(view.draggingEntered(drag) == .copy)
            #expect(view.performDragOperation(drag))
            #expect(await user.nowSees("History 2"))
        }
    }

    @Test("The statement of another account goes into that account, and the line above the list says so")
    func otherAccount() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("History 99")
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            let own = FileDrag([try Self.statement(Self.twoTrades)])
            _ = view.draggingEntered(own)
            #expect(view.performDragOperation(own))
            #expect(await user.nowSees("History 2"))
            let other = FileDrag([try Self.statement(Self.twoTrades, account: "U0001234")])
            _ = view.draggingEntered(other)
            #expect(view.performDragOperation(other))
            #expect(await user.waits { !user.notes("LIVE U\u{2022}\u{2022}\u{2022}1234").isEmpty })
            #expect(!user.describesWindow().contains("U0001234"))
        }
    }

    @Test("The statements of an account that is only looked at: a trade has its preview, and the button above the list leads back")
    func lookedAtAccount() async throws {
        try await AppUser.opensKeel { user in
            let other = AccountNumber("U0000000")
            let file = try Self.statement(Self.twoTrades, account: other.text)
            #expect(await user.store.tradeHistory.importStatement(try Data(contentsOf: file)))
            user.store.tradeHistory.closeNote()
            await user.store.lookAtHistory(of: other)
            #expect(await user.nowSees("History 2"))
            try await user.click(.row("NVDA", in: HistoryTableView.self).part(0.3, 0.5))
            await user.press(.space)
            #expect(await user.nowSees("Sold 10 @ 182.00"))
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })

            let connected = try #require(user.store.shownAccount)
            try await user.click(.named("Back to \(user.store.fullName(of: connected))", in: HistoryView.self))
            #expect(await user.nowSees("History 92"))
            #expect(user.store.tradeHistory.lookedAt == nil && user.store.shownAccount == connected)
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(view.lookedAtBar == nil)
        }
    }

    @Test("Remove in the list of statements takes the trades away, Undo brings them back")
    func removeAndUndo() async throws {
        try await AppUser.opensKeel { user in
            let sheet = try await opensImport(user)
            let file = try Self.statement(Self.twoTrades)
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File…")
            #expect(await user.nowSees("History 2"))
            let view = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            try await user.click(.view(view.periodButton))
            #expect(await user.nowSees("Imported Statements"))
            try await user.click(.kind(KeelButton.self, in: HistoryStatementsPopover.self))
            #expect(await user.nowSees("No Trades Imported"))
            await user.press("z", .command)
            #expect(await user.nowSees("History 2"))
        }
    }

    // MARK: - A Past Day

    @Test("While an earlier day plays, Positions, Orders, Filled and Cancelled are one sentence and have no preview; History stays", arguments: [
        "Positions", "Orders", "Filled", "Cancelled"
    ])
    func pastDay(tab: String) async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.enterReplay(dayOffset: -1, relativeMinuteET: 800))
            #expect(await user.nowSees("Back to Today"))
            try await user.click(.named(tab, in: HistoryView.self))
            #expect(await user.nowSees("IB keeps no portfolio of past days"))
            #expect(!user.sees(.kind(AccountSummaryView.self)))
            await user.press(.space)
            #expect(!user.store.overlays.isPeekOpen)
            try await user.click("History 99")
            #expect(await user.nowSees(.row("AMD", in: HistoryTableView.self)))
            try await user.click("Back to Today")
            #expect(await user.nowSees(.kind(AccountSummaryView.self)))
        }
    }
}

/// Files that somebody holds over the window. The pasteboard is one of its own, not the user's.
private final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    @MainActor init(_ files: [URL]) {
        draggingPasteboard = NSPasteboard.withUniqueName()
        super.init()
        draggingPasteboard.writeObjects(files.map { $0 as NSURL })
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
