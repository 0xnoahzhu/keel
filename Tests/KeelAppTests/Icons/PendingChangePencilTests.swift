import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// A change that waits in a cell of Portfolio: the prototype's pencil stands before the words, and the words stay where they were when the
/// pencil was their first letter.
@MainActor
@Suite(.serialized)
struct PendingChangePencilTests {
    @Test("The pencil of a change that waits, dark and light", arguments: [true, false])
    func pencilStandsBeforeTheWords(dark: Bool) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let controller = MainWindowController(store: store, createLiveWindow: false)
        let page = controller.portfolioPageViewController
        store.setPortfolioInlineEditMode(true)
        page.syncFromStore()
        let position = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" })
        #expect(page.tableView.onBeginCellEdit?(position.id, .stop) == true)
        page.tableView.onUpdateCellEditText?("173.50")
        _ = await page.commitCellEditAndHandoff(openOrderWindowAfterCommit: false)
        page.syncFromStore()
        let cell = try #require(page.viewModel.positionsTab.rows.flatMap { $0.cells }.first { $0.hasPendingChange })
        #expect(cell.pendingFromText == "172.00" && cell.pendingToText == "173.50")

        // As a letter the pencil and its space took this room; the words begin behind it, also where the column is too narrow for them.
        let font = KeelTypography.figures(ofSize: 12, weight: .medium), words = "172.00 \u{2192} 173.50"
        let asLetter = KeelTypography.measureSingleLine("\u{270E} \(words)", font: font).width - KeelTypography.measureSingleLine(words, font: font).width
        #expect(abs(asLetter - PortfolioCanvasNSTableView.pencilRoom) < 0.01, "\(asLetter)")

        let picture = try OffscreenRenderer.renderPNGData(
            view: page.view, size: CGSize(width: 1144, height: 700), appearance: dark ? .darkAqua : .aqua, scale: 2
        )
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try picture.write(to: folder.appendingPathComponent("a194-place-pending-\(dark ? "dark" : "light").png"))
        await store.shutdown()
    }
}
