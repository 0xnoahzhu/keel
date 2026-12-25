import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// macOS keeps a picture of every view that paints itself, two or three while it changes: 56 MB each for a view as large as a window of
/// 2560 x 1424 points. Grounds lie in the layer (`KeelGroundView`); only what has something to show everywhere is painted.
@Suite("Using the app: what is painted")
@MainActor
struct UsingTheGroundsTests {
    /// Charts and the rows of tables show something everywhere.
    private static let full = ["Canvas", "Document", "Rows", "Tiles", "LockCandleChart"]

    /// The views of Keel that paint more than a third of the window themselves.
    private func largePaintings(_ user: AppUser) -> [String] {
        let painter = class_getMethodImplementation(NSView.self, #selector(NSView.draw(_:)))
        let least = user.window.frame.width * user.window.frame.height / 3
        var found: [String] = []
        func look(_ view: NSView) {
            guard !view.isHidden else { return }
            let kind = String(describing: type(of: view)), seen = view.visibleRect.intersection(view.bounds)
            if !view.wantsUpdateLayer, NSStringFromClass(type(of: view)).contains("Keel"), seen.width * seen.height > least,
               class_getMethodImplementation(type(of: view), #selector(NSView.draw(_:))) != painter,
               !Self.full.contains(where: kind.contains) {
                found.append("\(kind) \(Int(view.frame.width)) x \(Int(view.frame.height))")
            }
            view.subviews.forEach(look)
        }
        user.window.contentView.map(look)
        return found
    }

    @Test("No page, no pane and no sheet paints its ground")
    func paintsNoGround() async throws {
        try await AppUser.opensKeel { user in
            for page in WorkspacePageId.allCases {
                await user.store.navigate(to: page)
                await user.settle()
                #expect(largePaintings(user) == [], "\(page)")
            }
            // Portfolio in past-day replay shows PortfolioMessageView across the page.
            await user.store.navigate(to: .portfolio)
            user.store.stepReplayDay(-1)
            await user.settle()
            #expect(largePaintings(user) == [], "portfolio past day")
            user.store.returnToLive()
            await user.settle()

            // Charts with a single large candle tile: neither the tile nor its outline paints the whole tile.
            await user.store.navigate(to: .charts)
            let oneList = try await user.store.watchlistStore.createList(name: "One", symbols: ["NVDA"])
            await user.store.refreshT16UndoAndWatchlists()
            user.store.selectChartsGridSet(id: oneList.id)
            await user.settle()
            #expect(largePaintings(user) == [], "single-tile charts")

            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await user.settle()
            #expect(largePaintings(user) == [], "the option chain")

            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            await user.press("b")
            await user.settle()
            #expect(user.draft != nil)
            // The card with its shadow, not the dimmed window around it.
            #expect(largePaintings(user) == ["KeelGroundPart 1228 x 874"], "the order window")
            await user.store.closeOrderWindow()
            await user.settle()
        }
    }
}
