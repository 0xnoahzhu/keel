import AppKit
@testable import KeelSimulate
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A102 through the real window: symbols one after the other, the head of Trade, the gallery and the knob of the day.
@Suite("Using Trade after the rehearsal", .serialized)
@MainActor
struct UsingTradeAfterTheRehearsalTests {
    @Test("REH-T7: symbols typed one after the other, each with Return, are all added in their order, and the field is free at once")
    func symbolsInARow() async throws {
        try await AppUser.opensKeel { user in
            // Longer than the typing takes, also on a busy computer.
            await user.broker.answerSearches(.takes(.seconds(3)))
            await user.press("a")
            #expect(await user.waits { user.store.watchlistUIState.isAddFieldActive })
            let before = user.symbolsOfList
            for symbol in ["pld", "mu", "v"] {
                await user.type(symbol)
                await user.press(.return)
                #expect(user.store.watchlistUIState.addQuery.isEmpty, "\(symbol)")
            }
            #expect(user.symbolsOfList == before, "\(user.store.waitingAdds.entries) \(user.store.waitingAddsText ?? "")")
            #expect(user.controller.addSymbolPopoverView?.emptyText == "Searching IB for PLD, MU, V\u{2026}")
            #expect(await user.waits { user.symbolsOfList.suffix(3) == ["PLD", "MU", "V"] }, "\(user.symbolsOfList)")
            #expect(user.symbolsOfList == before + ["PLD", "MU", "V"])
            #expect(await user.waits { user.store.overlays.popover == nil }, "nothing waits any more")
            #expect(user.store.watchlistUIState.isAddFieldActive, "for the next symbol")

            // One that nobody knows takes nothing with it, and the line says so.
            await user.broker.answerSearches(.takes(.seconds(1)))
            let known = user.symbolsOfList
            for symbol in ["qqzz", "wmt"] {
                await user.type(symbol)
                await user.press(.return)
            }
            #expect(await user.waits { user.controller.addSymbolPopoverView?.emptyText.contains("qqzz") == true })
            #expect(await user.waits { user.symbolsOfList == known + ["WMT"] }, "\(user.symbolsOfList)")
        }
    }

    @Test("REH-T7: what the list has already and what nobody knows leave the field free and are named, and known symbols wait for their turn")
    func symbolsThatAddNothing() async throws {
        try await AppUser.opensKeel { user in
            await user.press("a")
            #expect(await user.waits { user.store.watchlistUIState.isAddFieldActive })
            let before = user.symbolsOfList
            let there = try #require(before.first)
            @MainActor func says() -> String { user.controller.addSymbolPopoverView?.emptyText ?? "closed" }
            await user.type(there.lowercased())
            await user.press(.return)
            #expect(user.store.watchlistUIState.addQuery.isEmpty)
            #expect(await user.waits { says().hasPrefix("\(there): already in ") }, "\(says())")
            // The first one is not known here, and those after it are or are not.
            for symbol in ["pld", "qqzz", there, "mu", "xxqq"] {
                await user.type(symbol)
                await user.press(.return)
                #expect(user.store.watchlistUIState.addQuery.isEmpty, "\(symbol)")
            }
            #expect(await user.waits { user.store.waitingAdds.entries.isEmpty })
            #expect(user.symbolsOfList == before + ["PLD", "MU"], "\(user.symbolsOfList)")
            for name in ["qqzz", "xxqq"] { #expect(says().lowercased().contains(name), "\(says())") }
        }
    }

    @Test("Beside the docked preview the change in the head of Trade is whole or absent, never half behind a button")
    func changeBesidePreview() async throws {
        try await AppUser.opensKeel(width: 960) { user in
            await user.press("2", .command)
            let head = try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
            #expect(await user.waits { head.shownChange.contains(head.displayModel?.changeText ?? "?") })
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            head.display()
            let model = try #require(head.displayModel)
            #expect(["", model.changePercentText, "\(model.changeText) \(model.changePercentText)"].contains(head.shownChange))
            #expect(head.drawnEnd <= head.trailingControlsStartX, "\(head.shownChange) ends at \(head.drawnEnd)")
        }
    }

    @Test("REH-T12, REH-X25: a halt stands in the head of Trade, in place of the countdown and in the preview, and goes when trading goes on")
    func halt() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let head = try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
            let store = user.store
            let box = ChartBox(x: 0, y: 0, width: 900, height: 350)
            let symbol = store.navigation.activeSymbol
            let contract = try #require(store.equityOrIndexContract(forSymbol: symbol))
            let option = try Contract.option(underlying: symbol, expiry: "20270115", strike: 180, right: .call)
            #expect(await user.waits { store.tradeChartViewModelImmediate(box: box).lastPriceTag?.countdownOrStatusText?.contains(":") == true })
            await user.press(.space)
            #expect(await user.waits { store.overlays.isPeekOpen })
            for isHalted in [true, false] {
                let last = try #require(store.quote(for: contract)?.last)
                let quote = Quote(
                    symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 2, isHalted: isHalted,
                    lastTradeTimestamp: user.clock.now
                )
                // The market of the simulation goes on beside it, so the halt is said again with every look.
                @MainActor func isSaid() -> Bool {
                    let tag = store.tradeChartViewModelImmediate(box: box).lastPriceTag
                    let column = store.peekPanelViewModel().head.quoteColumn
                    let says = [
                        store.isTradingHalted(contract), store.isTradingHalted(option), head.displayModel?.haltedText == "Halted",
                        head.accessibilityLabel()?.contains("Halted") == true, tag?.countdownOrStatusText == "Halted",
                        tag?.tooltip == store.localizer.haltedHelp(symbol), column?.isHalted == true, column?.sessionLabel == "Halted"
                    ]
                    if !says.allSatisfy({ $0 == isHalted }) { user.broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: quote)]) }
                    return says.allSatisfy { $0 == isHalted }
                }
                #expect(await user.waits { isSaid() }, "halted: \(isHalted)")
            }
        }
    }

    @Test("REH-T8: bid and ask stand in the head of Trade", arguments: [1440.0, 1024, 960])
    func bidAndAsk(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 700) { user in
            await user.press("2", .command)
            let bar = try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
            #expect(await user.waits { bar.displayModel?.bidAskText?.contains("\u{2014}") == false })
            await user.settle()
            #expect(bar.shownFigures.contains { $0 == bar.displayModel?.bidAskText }, "\(bar.shownFigures) in \(bar.bounds.width)")
        }
    }

    @Test("REH-R18: a figure keeps its room when it gets a digit more, and the one that has no room takes the next ones with it")
    func roomOfFigures() {
        #expect(HeadFigures.widest("6 \u{00D7} 13") == "000 \u{00D7} 000")
        #expect(HeadFigures.widest("184.16 \u{00D7} 184.17") == HeadFigures.widest("185.20 \u{00D7} 99.99"))
        #expect(HeadFigures.widest("41.25M") == "000.00M")
    }

    @Test("REH-T9: Return opens a tile of the gallery without a click before, also after a preview")
    func returnInGallery() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            for looksFirst in [false, true] {
                user.store.setDisplayMode(.gallery, for: .trade)
                let tiles = try #require(user.sight.views(of: TradeGalleryView.self).first as? TradeGalleryView)
                #expect(await user.waits { !tiles.isHiddenOrHasHiddenAncestor && !tiles.viewModel.tiles.isEmpty })
                await user.settle()
                if looksFirst {
                    await user.press(.space)
                    #expect(await user.waits { user.store.overlays.isPeekOpen })
                    await user.press(.space)
                    #expect(await user.waits { !user.store.overlays.isPeekOpen })
                }
                await user.press(.return)
                #expect(await user.waits { user.store.navigation.tradeDisplayMode == .list }, "looked first: \(looksFirst)")
            }
        }
    }

    @Test("REH-T9: the button in the head of the list opens the gallery with the keyboard in it, also when a row of the list had it")
    func galleryByItsButton() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let symbol = try #require(user.symbolsOfList.last)
            try await user.click(.row(symbol, in: ListPaneView.self))
            await user.settle()
            for _ in 0..<2 {
                #expect(user.window.firstResponder is ListPaneView, "\(String(describing: user.window.firstResponder))")
                try await user.click(.view(user.controller.sidebarViewController.listPaneView.tilesButton))
                let tiles = user.controller.tradePageViewController.galleryView.tilesView
                #expect(await user.waits { !tiles.isHiddenOrHasHiddenAncestor && user.window.firstResponder === tiles }, "\(String(describing: user.window.firstResponder))")
                await user.settle()
                await user.press(.return)
                #expect(await user.waits { user.store.navigation.tradeDisplayMode == .list })
                try await user.click(.row(symbol, in: ListPaneView.self))
                await user.settle()
            }
        }
    }

    @Test("REH-C20: the knob of the day is pulled away from a mark under it; a click without a movement chooses the mark")
    func knobOverMark() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let bar = try #require(user.sight.views(of: ReplayTimelineBarView.self).first as? ReplayTimelineBarView)
            #expect(await user.waits { !bar.trackView.isHidden && !bar.trackView.markPositions.isEmpty })
            let track = bar.trackView
            let y = track.trackRect.midY / track.bounds.height
            let mark = try #require(track.markPositions.last)
            let spot = Spot.view(track).part(mark.x / track.bounds.width, y)
            try await user.drag(spot, by: CGVector(dx: -120, dy: 0))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            #expect(track.selectedEventId == nil)
            let knob = track.trackRect.minX + CGFloat(track.viewModel.playheadX)
            #expect(abs(knob - (mark.x - 120)) < 4, "\(knob), pulled from \(mark.x)")
            try await user.click(spot)
            #expect(await user.waits { mark.mark.pins.contains { $0.event.id == track.selectedEventId } })
        }
    }

    @Test("A99: the strip shades the times without a connection from the data of their entry")
    func timesWithoutConnection() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let bar = try #require(user.sight.views(of: ReplayTimelineBarView.self).first as? ReplayTimelineBarView)
            #expect(await user.waits { !bar.trackView.isHidden && !bar.trackView.markPositions.isEmpty })
            let track = bar.trackView.trackRect
            // The market of the simulation lost its connection for 42 seconds at 11:00.
            let gap = try #require(bar.trackView.connectionGaps(in: track).first)
            let eleven = track.minX + CGFloat(bar.viewModel.axis.xPosition(forRelativeMinute: 660, trackWidth: Double(track.width)))
            #expect(abs(gap.minX - eleven) < 1.5 && gap.width < 5, "seconds, not 42 minutes: \(gap)")
        }
    }

    @Test("REH-X13: preview covers Portfolio directly at 960 without narrowing columns, and hovered row buttons fit inside the 36 pt row (A225)")
    func portfolioBesidePreview() async throws {
        try await AppUser.opensKeel(width: 960) { user in
            let table = user.controller.portfolioPageViewController.tableView
            let posTV = table.positionsTableView
            let widthsBefore = table.positionsTrackWidths.map(\.width)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            // Part 2: preview covers the page directly without changing column widths.
            #expect(table.positionsTrackWidths.map(\.width) == widthsBefore)
            // Hovering the exposed left end of the selected row shows its 4 buttons inside the 36 pt row.
            let index = try #require(table.portfolioViewModel.positionsTab.rows.firstIndex { $0.isSelected })
            let rowRect = posTV.rect(ofRow: index)
            let hoverWin = posTV.convert(CGPoint(x: rowRect.minX + 30, y: rowRect.midY), to: nil)
            try await user.hover(over: .at(hoverWin.x, user.window.frame.height - hoverWin.y))
            let shown = table.shownActionRects(ofRow: index)
            #expect(shown.buttons.count == 4)
            for button in shown.buttons {
                #expect(shown.row.contains(button) && abs(button.height - 24) <= 0.5, "\(button) in \(shown.row)")
            }
        }
    }

    @Test("REH-X13: a sum that is wider than its column takes the space beside it")
    func widthOfSums() {
        let font = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        func width(_ text: String) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width }
        let sums = [
            PortfolioSumPlaces.Sum(minX: 100, maxX: 160, text: "+1.20"), .init(minX: 168, maxX: 228, text: "+10,267.45"),
            .init(minX: 236, maxX: 330, text: "+5.10")
        ]
        let places = PortfolioSumPlaces.places(sums, from: 80, to: 340, font: font)
        #expect(places[0].minX == 100 && places[0].width == 60)
        #expect(places[1].width >= width("+10,267.45"))
        #expect(places[1].minX >= 160 + 6 - 0.5)
        #expect(places[1].minX + places[1].width <= 330 - width("+5.10") - 5)
        #expect(places[2].minX == 236 && places[2].width == 94)
        let alone = PortfolioSumPlaces.places([sums[1]], from: 80, to: 240, font: font)
        #expect(alone[0].minX + alone[0].width == 228, "to the left first: the digits stay under those of the column")
    }
}
