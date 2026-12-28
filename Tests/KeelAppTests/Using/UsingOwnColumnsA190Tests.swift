// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A190, part 2: with columns of one's own the buttons of the chosen row of Positions take its second line, as with the usual ones (A165),
/// and stand in sight however far the table is scrolled sideways.
@Suite("Using the app: A190 the buttons of the chosen row beside columns of one's own", .serialized)
@MainActor
struct UsingOwnColumnsA190Tests {
    nonisolated static let looks: [(width: CGFloat, language: AppLanguageChoice)] = [
        (1440, .english), (1440, .simplifiedChinese), (1000, .english), (1000, .simplifiedChinese)
    ]

    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }

    private func showsEveryColumn(_ user: AppUser) async {
        for id in PortfolioColumnId.allCases { await user.store.setPortfolioColumnVisible(id, isVisible: true) }
        await user.settle()
    }

    private func row(_ symbol: String, _ tv: PortfolioTableView) throws -> Int {
        try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .position && $0.underlyingSymbol == symbol })
    }

    private func heights(_ tv: PortfolioTableView) -> [CGFloat] {
        (0..<tv.positionsTableView.numberOfRows).map { tv.positionsTableView.rect(ofRow: $0).height }
    }

    /// The glass of the buttons as it stands in the row, in the coordinates of the table.
    private func bodies(_ tv: PortfolioTableView, row: Int) -> [CGRect] {
        let canvas = tv.positionsTableView, rect = canvas.rect(ofRow: row)
        return canvas.rowActionsOverlay.bodiesById.values.filter { !$0.isHidden }.map { canvas.convert($0.bounds, from: $0) }.filter { $0.intersects(rect) }
    }

    private func spot(_ user: AppUser, _ canvas: NSView, _ point: CGPoint) -> Spot {
        let place = canvas.convert(point, to: nil)
        return .at(place.x, user.window.frame.height - place.y)
    }

    private func scrollsTo(_ part: CGFloat, _ user: AppUser, _ tv: PortfolioTableView) async throws {
        let canvas = tv.positionsTableView, clip = try #require(canvas.enclosingScrollView?.contentView)
        let wanted = ((canvas.frame.width - clip.bounds.width) * part).rounded()
        // The wheel goes no further than some thousand points at a time.
        for _ in 0..<12 where abs(clip.bounds.minX - wanted) > 1 {
            try await user.scroll(over: .row("AAPL", in: PortfolioTableView.self), right: min(2_000, max(-2_000, wanted - clip.bounds.minX)))
        }
        #expect(await user.waits { abs(clip.bounds.minX - wanted) <= 1 }, "scrolled to \(clip.bounds.minX) instead of \(wanted)")
    }

    @Test("Every column on: the chosen row alone grows to 66, its buttons stand on the second line in sight, and scrolling changes no height", arguments: UsingOwnColumnsA190Tests.looks)
    func secondLineWithOwnColumns(width: CGFloat, language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: width, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView
            await showsEveryColumn(user)
            #expect(tv.visiblePositionColumns.count == PortfolioColumnId.allCases.count)
            user.store.setSelection(nil)
            await user.settle()
            let clip = try #require(canvas.enclosingScrollView?.contentView)
            #expect(canvas.frame.width > clip.bounds.width + 1_000, "the table goes on scrolling sideways")
            let calm = heights(tv), widths = canvas.tableColumns.map(\.width), aapl = try row("AAPL", tv), msft = try row("MSFT", tv)

            for part in [CGFloat(0), 0.5, 1] {
                try await scrollsTo(part, user, tv)
                #expect(heights(tv) == calm, "scrolled to \(part)")
                // The pointer alone lets no row grow and brings no button over a figure.
                try await user.hover(over: spot(user, canvas, CGPoint(x: clip.bounds.midX, y: canvas.rect(ofRow: msft).midY)))
                #expect(bodies(tv, row: msft).isEmpty, "scrolled to \(part)")
                #expect(heights(tv) == calm)
            }

            try await scrollsTo(0, user, tv)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            #expect(canvas.tableColumns.map(\.width) == widths, "no column goes and none changes its width")
            var grown = calm
            grown[aapl] = 66
            for part in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                try await scrollsTo(part, user, tv)
                #expect(heights(tv) == grown, "scrolled to \(part)")
                let place = canvas.rect(ofRow: aapl), buttons = bodies(tv, row: aapl)
                #expect(buttons.count == 4, "scrolled to \(part)")
                for button in buttons {
                    #expect(button.minY >= place.minY + 36 && button.maxY <= place.maxY, "\(button) in \(place)")
                    #expect(button.minX >= clip.bounds.minX && button.maxX <= clip.bounds.maxX, "\(button) in \(clip.bounds)")
                }
                #expect(abs((buttons.map(\.maxX).max() ?? 0) - (clip.bounds.maxX - 8)) <= 1)
            }

            // Where the table is scrolled to, a press on a button counts for this row.
            user.clock.advance(by: .milliseconds(650))
            let add = try #require(canvas.rowActionsOverlay.bodiesById.first { $0.key.contains("pf-add-") }?.value)
            try await user.click(.at(user.place(of: add).midX, user.place(of: add).midY))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.symbol == "AAPL")
        }
    }

    @Test("One line or two hangs on the widths: with few columns of one's own the buttons stay behind the last figure", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func oneLineWhereTheyFit(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView
            for id in [PortfolioColumnId.dilutedCost, .marketValue, .percentOfNetLiq] {
                await user.store.setPortfolioColumnVisible(id, isVisible: false)
            }
            await user.settle()
            #expect(!tv.portfolioViewModel.positionsTab.hasDefaultColumns)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let aapl = try row("AAPL", tv), place = canvas.rect(ofRow: aapl)
            #expect(place.height == 36)
            #expect(!tv.positionsActionsHaveOwnLine)
            #expect(bodies(tv, row: aapl).count == 4)
            #expect(bodies(tv, row: aapl).allSatisfy { $0.minX >= tv.lastPositionTrackMaxX })
        }
    }

    @Test("A row that has a second line for the order on an option keeps its 60 points and its mark, and takes 66 when it is chosen", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func optionWithAMark(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            await user.store.flushBrokerEvents()
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == 170 } })
            let option = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 170 })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: option.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            @MainActor func index() -> Int? { tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.positionId == option.id && $0.workingOrderChipText != nil } }
            #expect(await user.waits { index() != nil })
            user.store.setSelection(nil)
            await user.settle()
            let before = heights(tv)
            await showsEveryColumn(user)
            #expect(heights(tv) == before, "without a chosen row nothing grows")
            let place = try #require(index())
            #expect(before[place] == 60)
            @MainActor func mark() -> CGRect? {
                canvas.orderChipsOverlay.bodiesById.values.map { canvas.convert($0.bounds, from: $0) }.first { $0.intersects(canvas.rect(ofRow: place)) }
            }
            let markBefore = try #require(mark())
            user.store.setSelection(.position(id: option.id))
            await user.settle()
            #expect(canvas.rect(ofRow: place).height == 66)
            let markAfter = try #require(mark()), buttons = bodies(tv, row: place)
            #expect(markAfter == markBefore)
            #expect(!buttons.isEmpty && buttons.allSatisfy { $0.minY >= canvas.rect(ofRow: place).minY + 36 && $0.minX >= markAfter.maxX + 8 })
            if ProcessInfo.processInfo.environment["KEEL_A190_PICTURES"] != nil {
                try user.takesPicture(to: UsingRowWordsA190Tests.pictures.appendingPathComponent("a190-mark-1440-\(language == .english ? "en" : "zh").png"))
            }
        }
    }

    @Test("A double click below the chosen row presses none of the buttons that come under the pointer, with columns of one's own too", arguments: [CGFloat(1440), 1000])
    func doubleClickBelow(width: CGFloat) async throws {
        try await AppUser.opensKeel(width: width) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.positionsTableView
            await showsEveryColumn(user)
            let rows = tv.portfolioViewModel.positionsTab.rows
            let places = rows.indices.filter { rows[$0].kind == .position && rows[$0].positionId != nil }
            let chosen = places[0], below = places[1]
            var guarded = 0
            for part in [CGFloat(0), 0.5, 1] {
                for height in [CGFloat(6), 18, 30] {
                    for offset in stride(from: CGFloat(12), through: 180, by: 28) {
                        user.store.setSelection(.position(id: try #require(rows[chosen].positionId)))
                        await user.settle()
                        try await scrollsTo(part, user, tv)
                        user.clock.advance(by: .milliseconds(650))
                        let place = canvas.rect(ofRow: below), point = CGPoint(x: canvas.visibleRect.maxX - offset, y: place.minY + height)
                        let target = spot(user, canvas, point), inWindow = canvas.convert(point, to: nil)
                        tv.resetPerformedControlCount()
                        try await user.doubleClick(target)
                        #expect(tv.performedControlCount == 0, "part \(part) height \(height) offset \(offset)")
                        #expect(user.draft == nil && user.store.overlays.confirmationAlert == nil)
                        if tv.hasShownControl(atWindowPoint: inWindow) { guarded += 1 }
                        if user.store.navigation.page != .portfolio {
                            await user.store.navigate(to: .portfolio)
                            await user.settle()
                        }
                    }
                }
            }
            #expect(guarded > 0, "the buttons do come under the pointer")
        }
    }

    @Test("Pictures: every column on, 1440 and 1000, left end, middle and right end (KEEL_A190_PICTURES)")
    func pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A190_PICTURES"] != nil else { return }
        try FileManager.default.createDirectory(at: UsingRowWordsA190Tests.pictures, withIntermediateDirectories: true)
        for (width, language) in Self.looks {
            try await AppUser.opensKeel(width: width, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let tv = table(user)
                await showsEveryColumn(user)
                try await user.click(.row("AAPL", in: PortfolioTableView.self))
                for theme in [AppearanceThemeChoice.dark, .light] {
                    try await user.store.setTheme(theme)
                    await user.settle()
                    for (name, part) in [("left", CGFloat(0)), ("middle", 0.5), ("right", 1)] {
                        try await scrollsTo(part, user, tv)
                        let file = "a190-columns-\(Int(width))-\(name)-\(language == .english ? "en" : "zh")-\(theme.rawValue).png"
                        try user.takesPicture(to: UsingRowWordsA190Tests.pictures.appendingPathComponent(file))
                    }
                }
            }
        }
    }
}
