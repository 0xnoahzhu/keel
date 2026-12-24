import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// A75 (`NUM-X4`): a sum of Portfolio that lacks a position says so where a person looks for it.
@Suite("Using the app: sums that lack a part")
@MainActor
struct UsingSumsWithGapsTests {
    private static let words = "2 positions have no figure yet and are not in this sum."

    /// The page as it is, with a mark and its words at every sum, as `buildTotalsRow` writes them.
    private func marked(_ page: PortfolioViewModel) throws -> PortfolioViewModel {
        var whole = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(page)) as? [String: Any])
        var tab = try #require(whole["positionsTab"] as? [String: Any])
        func mark(_ row: [String: Any]) throws -> [String: Any] {
            var row = row
            row["cells"] = try #require(row["cells"] as? [[String: Any]]).map { cell in
                guard let text = cell["text"] as? String, !text.isEmpty else { return cell }
                return cell.merging(["text": "* " + text, "tooltip": Self.words]) { $1 }
            }
            return row
        }
        tab["totalFooterRow"] = try mark(try #require(tab["totalFooterRow"] as? [String: Any]))
        whole["positionsTab"] = tab
        return try JSONDecoder().decode(PortfolioViewModel.self, from: JSONSerialization.data(withJSONObject: whole))
    }

    @Test("The mark is drawn whole in every size of the text, the pointer and VoiceOver get the words", arguments: [TextSizeChoice.default, .large])
    func marks(textSize: TextSizeChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(textSize: textSize)) { user in
            let table = user.controller.portfolioPageViewController.tableView
            let footer = try #require(user.sight.views(of: PortfolioStickyFooterView.self).first)
            #expect(footer.accessibilityLabel()?.contains("Market value 486,") == true, "\(footer.accessibilityLabel() ?? "nothing")")
            #expect(footer.accessibilityLabel()?.contains(Self.words) == false)

            table.portfolioViewModel = try marked(table.portfolioViewModel)
            table.layoutSubtreeIfNeeded()
            let drawn = user.drawnTexts(in: footer).filter { $0.text.hasPrefix("* ") }
            #expect(drawn.count == 4, "\(drawn.map(\.text))")
            for text in drawn {
                #expect(text.neededSize.width <= text.availableSize.width + 0.5, "\(text.text) is cut")
            }
            #expect(footer.accessibilityLabel()?.contains(Self.words) == true)

            // The pointer on a sum, on the title and on a sum again.
            @MainActor func point(at x: CGFloat) throws {
                let place = footer.convert(NSPoint(x: x, y: footer.bounds.midY), to: nil)
                let event = try #require(NSEvent.mouseEvent(
                    with: .mouseMoved, location: place, modifierFlags: [], timestamp: 0, windowNumber: user.window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 0, pressure: 0
                ))
                footer.mouseMoved(with: event)
            }
            let list = table.positionsTableView
            let column = try #require(list.tableColumns.firstIndex { $0.title == "Market value" })
            try point(at: list.rect(ofColumn: column).midX)
            #expect(footer.toolTip == Self.words)
            try point(at: 20)
            #expect(footer.toolTip == nil)
        }
    }
}
