import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import Testing
@testable import KeelApp

/// The owner, 2026-12-30: a double click on the quantity of a position does not edit it. It opens the stock, as on the rest of the row.
@MainActor
@Suite("A244: a double click on the quantity of a position opens the stock and writes no draft", .serialized)
struct UsingDoubleClickOnQuantityA244Tests {
    @Test("A real double click on Qty and on Last does the same, and a figure typed after it goes nowhere",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func opensTheStock(language: AppLanguageChoice) async throws {
        for column in [PortfolioColumnId.quantity, .last] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = user.controller.portfolioPageViewController.tableView
                let rows = tv.portfolioViewModel.positionsTab.rows
                let position = try #require(user.store.livePositions.first { $0.contract.symbol == "MSFT" && $0.contract.kind != .option })
                let index = try #require(rows.firstIndex { $0.kind == .position && $0.positionId == position.id })
                let cellIndex = try #require(rows[index].cells.firstIndex { $0.columnKey == column.rawValue })
                if column == .quantity {
                    #expect(!rows[index].cells[cellIndex].isEditable)
                    #expect((rows[index].cells[cellIndex].tooltip ?? "").isEmpty, "no word of editing at the quantity")
                }

                let track = try #require(tv.visiblePositionColumns.firstIndex(of: column))
                let x = 4 + tv.positionsTrackWidths[..<track].reduce(CGFloat(0)) { $0 + $1.width } + tv.positionsTrackWidths[track].width / 2
                let row = tv.positionsTableView.rect(ofRow: index)
                let point = tv.positionsTableView.convert(CGPoint(x: x, y: row.minY + 14), to: nil)

                try await user.doubleClick(.at(point.x, user.window.frame.height - point.y))
                #expect(await user.waits { user.store.navigation.page == .trade })
                #expect(user.store.navigation.activeSymbol == "MSFT")
                #expect(user.store.portfolioState.activeCellEdit == nil)

                await user.type("150")
                await user.press(.return)
                #expect(user.store.parkedOrderDraftsByKey.isEmpty && user.store.activeOrderDraft == nil)
            }
        }
    }
}
