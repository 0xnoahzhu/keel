import AppKit
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Heads and sums that are drawn beside a table go along when it is scrolled sideways, or every figure stands under the name of another column.
/// A picture of a test draws all views anew and does not show such a fault. So these tests listen to what the window draws by itself.
@Suite("Using the app: heads and sums go along with a table that is scrolled sideways", .serialized)
@MainActor
struct UsingHeadsBesideTablesTests {
    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }

    /// What the window draws because of `work`: only views that have to be drawn again draw, as on the screen.
    private func drawnAnew(_ user: AppUser, after work: () -> Void) -> Set<DrawnText> {
        @MainActor func display() {
            user.window.displayIfNeeded()
            CATransaction.flush()
        }
        display()
        DrawnTextRecorder.start()
        work()
        display()
        return DrawnTextRecorder.stop()
    }

    private func expectsNewHeads(_ user: AppUser, _ tv: PortfolioTableView, _ words: String, after work: () -> Void) {
        let drawn = drawnAnew(user, after: work)
        expectsHeadsOverColumns(tv, drawn, words)
        let total = user.drawnTexts(in: tv.stickyFooterView)
        #expect(total.count > 1 && total.isSubset(of: drawn), "sums \(words): \(total.subtracting(drawn).map(\.text))")
    }

    /// Every head that is whole in sight is drawn over the column of its figures.
    private func expectsHeadsOverColumns(_ tv: PortfolioTableView, _ drawn: Set<DrawnText>, _ words: String) {
        let clip = tv.positionsScrollView.contentView, canvas = tv.positionsTableView
        var seen = 0
        for (index, id) in tv.visiblePositionColumns.enumerated() where index > 0 {
            let place = canvas.rect(ofColumn: index).offsetBy(dx: -clip.bounds.minX, dy: 0)
            guard place.minX > canvas.rect(ofColumn: 0).width + 4, place.maxX < clip.bounds.width - 4 else { continue }
            guard let title = tv.portfolioViewModel.positionsTab.headers.first(where: { $0.columnId == id })?.label else { continue }
            let isOver = drawn.contains { text in text.text == title && text.frame.minX >= place.minX - 2 && text.frame.maxX <= place.maxX + 2 }
            #expect(isOver, "\(title) \(words): \(place), \(drawn.filter { $0.text == title }.map(\.frame))")
            seen += 1
        }
        #expect(seen > 3, "\(words)")
    }

    @Test("Positions: to the right, back, in a window of another width and after another tab, heads and sums are drawn anew over their columns")
    func positions() async throws {
        try await AppUser.opensKeel(width: 1440) { user in
            user.marketMoves = false
            let tv = table(user), clip = tv.positionsScrollView.contentView
            for id in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(id, isVisible: true) }
            await user.settle()
            for x in [CGFloat(1), 200, 900, 0] {
                expectsNewHeads(user, tv, "at \(x)") { clip.scroll(to: CGPoint(x: x, y: clip.bounds.minY)) }
                #expect(clip.bounds.minX == x)
                expectsHeadsOverColumns(tv, user.drawnTexts(in: tv.stickyHeaderView), "at \(x)")
            }
            // At the far end a wider window pushes the table back.
            let end = tv.positionsTableView.frame.width - clip.bounds.width
            clip.scroll(to: CGPoint(x: end, y: clip.bounds.minY))
            await user.settle()
            expectsNewHeads(user, tv, "in a wider window") {
                user.window.setContentSize(CGSize(width: 1700, height: 900))
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            }
            await user.settle()
            #expect(clip.bounds.minX < end)
            expectsHeadsOverColumns(tv, user.drawnTexts(in: tv.stickyHeaderView), "in a wider window")
            for tab in [PortfolioTabId.orders, .filled, .cancelled, .positions] {
                user.store.selectPortfolioTab(tab)
                await user.settle()
            }
            expectsNewHeads(user, tv, "after the other tabs") { clip.scroll(to: CGPoint(x: clip.bounds.minX == 300 ? 400 : 300, y: clip.bounds.minY)) }
            await user.settle()
            expectsHeadsOverColumns(tv, user.drawnTexts(in: tv.stickyHeaderView), "back on Positions")
        }
    }

    @Test("Scrolled to the side, the ground of the chosen row has no gap where the Symbol column meets the others", arguments: [AppearanceThemeChoice.light, .dark])
    func chosenRowIsWhole(_ appearance: AppearanceThemeChoice) async throws {
        try await AppUser.opensKeel(width: 1440, settings: KeelSettings(theme: appearance)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView, clip = tv.positionsScrollView.contentView
            for id in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(id, isVisible: true) }
            await user.settle()
            clip.scroll(to: CGPoint(x: 200, y: clip.bounds.minY))
            await user.settle()
            // A row without an order: no mark and no button stands near the place where the columns meet.
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            #expect(clip.bounds.minX == 200)
            let index = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.isSelected })
            #expect(tv.portfolioViewModel.positionsTab.rows[index].symbolTitle == "QQQ")
            let edge = 200 + canvas.rect(ofColumn: 0).maxX
            let strip = canvas.rect(ofRow: index).intersection(CGRect(x: edge - 20, y: 0, width: 40, height: .greatestFiniteMagnitude))
            let rep = try #require(canvas.bitmapImageRepForCachingDisplay(in: strip))
            canvas.cacheDisplay(in: strip, to: rep)
            for y in [0, rep.pixelsHigh - 1] {
                let ground = try #require(rep.colorAt(x: 0, y: y)?.usingColorSpace(.sRGB))
                let others = (0..<rep.pixelsWide).filter { x in
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return true }
                    return abs(color.redComponent - ground.redComponent) + abs(color.greenComponent - ground.greenComponent)
                        + abs(color.blueComponent - ground.blueComponent) > 0.03
                }
                #expect(others.isEmpty, "line \(y): \(others.count) pixels of another color, the first at \(others.first ?? 0) of \(rep.pixelsWide)")
            }
        }
    }

    @Test("History: the heads of both lists go along")
    func history() async throws {
        try await AppUser.opensKeel(width: 1440) { user in
            await user.press("4", .command)
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(await user.waits { page.table.count > 0 && page.showsStocks })
            for (scroll, rows, head) in [(page.stockScroll, page.stocks as NSView, page.stockHead), (page.tradeScroll, page.table, page.tradeHead)] {
                // Both lists are laid out as wide as their frames; this one is made wider to have a way to the side.
                rows.setFrameSize(NSSize(width: scroll.contentSize.width + 300, height: rows.frame.height))
                for x in [CGFloat(60), 0] {
                    let drawn = drawnAnew(user) { scroll.contentView.scroll(to: CGPoint(x: x, y: scroll.contentView.bounds.minY)) }
                    let heads = user.drawnTexts(in: head)
                    #expect(scroll.contentView.bounds.minX == x && head.offset == x)
                    #expect(heads.count > 1 && heads.isSubset(of: drawn), "at \(x): \(heads.subtracting(drawn).map(\.text))")
                }
            }
        }
    }

    @Test("Everywhere else a list is as wide as its frame and has no way to the side", arguments: [960.0, 1440.0], [false, true])
    func nowhereElse(_ width: Double, _ showsScrollBars: Bool) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            let tv = table(user)
            var seen = 0
            @MainActor func check(_ words: String) async throws {
                await user.settle()
                if showsScrollBars { await user.showsScrollBarsAlways() }
                for scroll in user.sight.views(of: NSScrollView.self).compactMap({ $0 as? NSScrollView }) where scroll !== tv.positionsScrollView {
                    if let history = user.sight.views(of: HistoryView.self).first as? HistoryView, scroll === history.tradeScroll { continue }
                    guard let content = scroll.documentView else { continue }
                    #expect(content.frame.width <= scroll.contentSize.width + 0.5, "\(words): \(type(of: content)) \(content.frame.width) in \(scroll.contentSize.width)")
                    seen += 1
                }
            }
            for tab in [PortfolioTabId.orders, .filled, .cancelled] {
                user.store.selectPortfolioTab(tab)
                try await check("\(tab)")
            }
            await user.press("2", .command)
            try await check("Trade")
            try await user.click("Options")
            #expect(await user.waits { !user.sight.views(of: OptionChainTableView.self).isEmpty })
            try await check("Options")
            await user.press("3", .command)
            try await check("Charts")
            await user.press("4", .command)
            try await check("History")
            #expect(seen >= 8)
        }
    }
}
