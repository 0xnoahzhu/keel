import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// The whole window without a screen, on simulated data.
@MainActor
private final class PageFixture {
    let store: KeelStore
    let window: MainWindowController
    private let tempDir: URL

    init() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let made = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        store = made.0
        tempDir = made.1
        try await store.start()
        window = MainWindowController(store: store, createLiveWindow: false)
        resize(to: KeelMetrics.windowDefaultSize)
    }

    var trade: TradePageViewController { window.tradePageViewController }
    var charts: ChartsPageViewController { window.chartsPageViewController }

    func resize(to size: CGSize) {
        window.workspaceRootView.frame = CGRect(origin: .zero, size: size)
        refresh()
    }

    func refresh() {
        window.syncFromStore()
        window.workspaceRootView.layoutSubtreeIfNeeded()
    }

    /// Waits for what the window has asked the market for, and draws it.
    func settle() async {
        await store.market.settled()
        refresh()
    }

    func cleanUp() { try? FileManager.default.removeItem(at: tempDir) }

    @discardableResult
    func press(_ key: ShortcutKey, _ modifiers: KeyModifiers = []) async -> KeyDispatchOutcome {
        let outcome = await store.handleKeyEvent(KeyInputEvent(key: key, modifiers: modifiers))
        refresh()
        return outcome
    }

    func openTrade(_ tab: TradeDetailTabId) async {
        _ = await store.dispatchCommand(.trade)
        store.selectTradeDetailTab(tab)
        refresh()
        // The pane has asked for what it shows; the broker answers.
        await store.market.settled()
        refresh()
    }

    func openCharts(_ setId: String) async {
        _ = await store.dispatchCommand(.charts)
        store.selectChartsGridSet(id: setId)
        refresh()
    }

    /// Buttons start their work in a task of their own; this waits until its result is there.
    func wait(for what: String, until isDone: () -> Bool) async throws {
        for _ in 0..<400 {
            refresh()
            if isDone() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out: \(what)")
    }
}

/// No two of the visible views share a place, and none leaves `area`.
@MainActor
private func expectNoOverlap(_ views: [NSView], in area: CGRect, _ name: String, sourceLocation: SourceLocation = #_sourceLocation) {
    let shown = views.filter { !$0.isHidden && $0.frame.width > 0 }
    var faults: [String] = []
    for (index, view) in shown.enumerated() {
        let box = view.frame.insetBy(dx: 0.5, dy: 0.5)
        if box.minX < area.minX || box.maxX > area.maxX {
            faults.append("\(type(of: view)) leaves its place")
        }
        for other in shown[(index + 1)...] where box.intersects(other.frame.insetBy(dx: 0.5, dy: 0.5)) {
            faults.append("\(type(of: view)) lies on \(type(of: other))")
        }
    }
    #expect(faults.isEmpty, "\(name)", sourceLocation: sourceLocation)
}

/// How many pixels of `area` have about the color `color`: whether a text can be seen there.
@MainActor
private func dots(of color: NSColor, in area: CGRect, of view: NSView) throws -> Int {
    let picture = try #require(view.bitmapImageRepForCachingDisplay(in: area))
    view.cacheDisplay(in: area, to: picture)
    let wanted = try #require(color.usingColorSpace(.sRGB))
    var count = 0
    for x in 0..<picture.pixelsWide {
        for y in 0..<picture.pixelsHigh {
            guard let dot = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), dot.alphaComponent > 0.5 else { continue }
            let distance = abs(dot.redComponent - wanted.redComponent)
                + abs(dot.greenComponent - wanted.greenComponent)
                + abs(dot.blueComponent - wanted.blueComponent)
            if distance < 0.6 { count += 1 }
        }
    }
    return count
}

@MainActor
private func keyDown(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: flags,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false,
        keyCode: keyCode
    ))
}

private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

@Suite("KeelApp A04: Replay Bar, Book, News, Facts, Activity, Trade Gallery")
@MainActor
struct TradeDetailsPageTests {
    @Test("Shift-Command-Y and the chevron hide the details and give their room to the chart, Shift-Command-R folds the replay bar into one line")
    func detailsAndReplayBarCollapse() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let bar = page.trade.replayTimelineBarView
        let details = page.trade.detailViewController.view
        let barTop = bar.frame.minY
        let detailsHeight = details.frame.height
        #expect(detailsHeight >= 300)
        #expect(bar.frame.height == 42)

        #expect(await page.press(.letter("Y"), [.shift, .command]) == .executedCommand(.details))
        #expect(details.isHidden)
        #expect(bar.frame.minY == barTop + detailsHeight)
        #expect(bar.detailsButton.isToggled == false)

        #expect(bar.detailsButton.trigger())
        try await page.wait(for: "the details to come back") { !details.isHidden }
        #expect(bar.frame.minY == barTop)

        #expect(await page.press(.letter("R"), [.shift, .command]) == .executedCommand(.timeline))
        #expect(bar.frame.height == 30)
        #expect(bar.trackView.isHidden)
        #expect(bar.speedSegments.isHidden)
        #expect(!bar.dateButton.isHidden)
        #expect(!bar.detailsButton.isHidden)
        await page.press(.letter("R"), [.shift, .command])
        #expect(bar.frame.height == 42)
        #expect(!bar.trackView.isHidden)
    }

    @Test("The date stays readable while its calendar is open, and a click on it reaches the button")
    func dateOfOpenCalendar() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let bar = page.trade.replayTimelineBarView
        let area = bar.dateButton.frame
        let closed = try dots(of: bar.theme.text, in: area, of: bar)
        #expect(closed > 40)

        // The glass inside the button is hit first and hands the click on to the button.
        let hit = try #require(bar.hitTest(bar.convert(center(area), to: bar.superview)))
        #expect(hit.isDescendant(of: bar.dateButton))
        #expect(bar.dateButton.trigger())
        page.refresh()
        #expect(bar.calendarPopover.superview != nil)
        #expect(bar.dateButton.isAccessibilityExpanded())
        #expect(try dots(of: bar.theme.text, in: area, of: bar) > closed / 2)
    }

    @Test("In every language and width the parts of the replay bar stand beside each other, live and in a replay")
    func replayBarInNarrowWindows() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let bar = page.trade.replayTimelineBarView
        for language in AppLanguageChoice.supportedBundleLanguages {
            try await page.store.setLanguage(language)
            for isReplay in [false, true] {
                if isReplay {
                    page.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
                } else {
                    page.store.returnToLive()
                }
                for isCollapsed in [false, true] {
                    await page.store.setReplayTimelineCollapsed(isCollapsed)
                    page.refresh()
                    for width in [440, 620, 696, 836, 1178] as [CGFloat] {
                        bar.frame.size.width = width
                        bar.needsLayout = true
                        bar.layoutSubtreeIfNeeded()
                        let name = "\(language) \(width) replay \(isReplay) collapsed \(isCollapsed)"
                        expectNoOverlap(bar.subviews.filter { $0 !== bar.dateButton }, in: bar.bounds, name)
                        #expect(bar.trackView.isHidden || bar.trackView.trackRect.width >= 44, "\(name)")
                    }
                }
                await page.store.setReplayTimelineCollapsed(false)
            }
        }
    }

    @Test("In a low pane the lines under the ladder come after its rungs, and in a high one at the foot")
    func bookFooterBelowLadder() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let book = page.trade.detailViewController.bookAndTapeView.bookPane
        for size in [KeelMetrics.windowDefaultSize, CGSize(width: 1100, height: 700), CGSize(width: 960, height: 600)] {
            page.resize(to: size)
            let lastRung = try #require(book.rowPlacements.map(\.frame.maxY).max())
            let lines = book.footerPlacements
            // In the smallest window one rung and the spread have room; the lines about the venues give way whole (`A153`).
            #expect(!lines.isEmpty || size.height == 600, "\(size): \(book.bounds.height) high, \(book.rowPlacements.count) rungs")
            #expect(lines.allSatisfy { $0.frame.minY >= lastRung }, "\(size)")
            if size == KeelMetrics.windowDefaultSize {
                #expect(lines.last?.frame.maxY == book.bounds.maxY - 8)
            }
        }
    }

    @Test("A large trade at a high price is shown whole: its columns grow with their figures")
    func tapeColumnsFollowFigures() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        page.resize(to: CGSize(width: 960, height: 600))
        await page.openTrade(.book)
        let tape = page.trade.detailViewController.bookAndTapeView.tapePane
        let usual = tape.columnWidths
        #expect(usual == [78, 76, 46], "the Menlo widths of the design are enough for the usual trade")

        let vm = try #require(tape.viewModel)
        let row = try #require(vm.rows.first)
        let large = TradeTapePrintRowViewModel(
            id: row.id,
            timeText: row.timeText,
            price: 125_012.34,
            priceWithGlyphText: "\u{25BC} 125,012.34",
            sideGlyph: row.sideGlyph,
            sideWord: row.sideWord,
            tone: row.tone,
            colorRole: row.colorRole,
            size: 1_250_300,
            sizeText: "1,250,300",
            venueName: row.venueName,
            tooltip: row.tooltip
        )
        tape.viewModel = TradeTapeViewModel(
            isPausedOnHover: false,
            caption: vm.caption,
            queuedPrintsCount: 0,
            isHalted: false,
            isDelayed: false,
            isUnavailable: false,
            unavailableMessage: nil,
            bannerNotes: [],
            rows: [large] + vm.rows.dropFirst()
        )
        let widths = tape.columnWidths
        #expect(widths[0] == usual[0])
        for (width, text) in [(widths[1], large.priceWithGlyphText), (widths[2], large.sizeText)] {
            #expect(width >= KeelTypography.measureSingleLine(text, font: KeelTypography.font(.body)).width)
        }
    }

    @Test("Beside a scroll bar that is always shown the rows keep all their figures")
    func rowsBesideWideScrollBar() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.facts)
        let facts = page.trade.detailViewController.factsView
        let list = try #require(facts.subviews.compactMap { $0 as? PageRowList }.first)
        for style in [NSScroller.Style.legacy, .overlay] {
            list.scrollView.scrollerStyle = style
            list.needsLayout = true
            page.refresh()
            let free = list.scrollView.contentView.frame
            let row = try #require(list.frame(ofItem: list.items[0].id))
            #expect(row.width == free.width)
            #expect(row.maxX <= free.maxX)
            #expect((free.width < list.bounds.width) == (style == .legacy))
        }
    }

    @Test("A day chosen in the calendar is replayed: no trading until Back to Today; closed days cannot be chosen; half days are marked")
    func calendarDayGatesTrading() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.activity)
        let bar = page.trade.replayTimelineBarView
        #expect(page.store.currentTradeGate(forSymbol: "NVDA").isAllowed)
        #expect(page.window.toolbarController.toolbarView.backToTodayGroup.isHidden)

        #expect(bar.dateButton.trigger())
        page.refresh()
        let calendar = bar.calendarPopover
        #expect(page.store.overlays.popover?.id == ReplayTimelineBarView.calendarPopoverId)
        #expect(calendar.superview === page.window.workspaceRootView)
        #expect(page.window.workspaceRootView.bounds.contains(calendar.frame))
        #expect(calendar.nextMonthButton.isEnabled == false)

        // November 2026: Thanksgiving on the 26th is closed, the 27th is a half day.
        #expect(calendar.previousMonthButton.trigger())
        page.refresh()
        #expect(calendar.viewModel.month == 11)
        let days = calendar.viewModel.weeks.flatMap { $0 }.filter { $0.cell.isInDisplayedMonth }
        let thanksgiving = try #require(days.first { $0.cell.dayOfMonth == 26 })
        let halfDay = try #require(days.first { $0.cell.dayOfMonth == 27 })
        #expect(!thanksgiving.isSelectable)
        #expect(halfDay.cell.isHalfDay)
        #expect(calendar.monthView.pick(dayOffset: thanksgiving.dayOffset) == false)
        #expect(page.store.replayEngine.moment.isLive)

        #expect(calendar.monthView.pick(dayOffset: halfDay.dayOffset))
        page.refresh()
        #expect(calendar.superview == nil)
        #expect(!page.store.replayEngine.moment.isLive)
        #expect(page.store.replayEngine.moment.tradeDayOffset == halfDay.dayOffset)
        let gate = page.store.currentTradeGate(forSymbol: "NVDA")
        #expect(!gate.isAllowed)
        #expect(!gate.reason.isEmpty)
        #expect(!page.window.toolbarController.toolbarView.backToTodayGroup.isHidden)

        // A click in the book of that day must not start an order.
        page.store.selectTradeDetailTab(.book)
        page.refresh()
        let book = page.trade.detailViewController.bookAndTapeView.bookPane
        if let row = book.rowPlacements.first { book.press(at: center(row.frame)) }
        #expect(page.store.activeOrderDraft == nil)
        await page.press(.escape)

        page.store.returnToLive()
        page.refresh()
        #expect(page.store.replayEngine.moment.isLive)
        #expect(page.store.currentTradeGate(forSymbol: "NVDA").isAllowed)
        #expect(page.window.toolbarController.toolbarView.backToTodayGroup.isHidden)
    }

    @Test("Option-Left and Option-Right step over closed days, and the day arrows do the same")
    func dayStepsSkipClosedDays() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let bar = page.trade.replayTimelineBarView
        #expect(bar.nextDayButton.isEnabled == false)
        let friday = page.store.replayEngine.moment.tradeDayOffset

        // Friday, December 4 → Thursday, Wednesday, Tuesday, Monday → Friday, November 27.
        var offsets: [Int] = []
        for _ in 0..<5 {
            await page.press(.arrowLeft, .option)
            offsets.append(page.store.replayEngine.moment.tradeDayOffset)
        }
        #expect(offsets == [friday - 1, friday - 2, friday - 3, friday - 4, friday - 7])
        #expect(bar.nextDayButton.isEnabled)
        #expect(bar.nextDayButton.trigger())
        page.refresh()
        #expect(page.store.replayEngine.moment.tradeDayOffset == friday - 4)
        await page.press(.arrowRight, .option)
        #expect(page.store.replayEngine.moment.tradeDayOffset == friday - 3)
    }

    @Test("Time & Sales stands still under the pointer, counts what waits, and catches up when the pointer leaves")
    func tapePausesUnderThePointer() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let tape = page.trade.detailViewController.bookAndTapeView.tapePane
        let before = try #require(tape.viewModel).rows
        #expect(!before.isEmpty)
        #expect(tape.queuedBadgeText == nil)

        tape.onHoverChanged?(true)
        page.refresh()
        await page.store.stepSimulatedTick(count: 4)
        page.refresh()
        let paused = try #require(tape.viewModel)
        #expect(paused.isPausedOnHover)
        #expect(paused.rows == before)
        #expect(paused.queuedPrintsCount >= 4)
        let badge = try #require(tape.queuedBadgeText)
        #expect(badge.contains("\(paused.queuedPrintsCount)"))

        tape.onHoverChanged?(false)
        page.refresh()
        let after = try #require(tape.viewModel)
        #expect(!after.isPausedOnHover)
        #expect(tape.queuedBadgeText == nil)
        #expect(after.rows.first != before.first)
    }

    @Test("A click on an ask starts a buy limit at that price, a click on a bid a sell")
    func bookLevelStartsALimitOrder() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.book)
        let book = page.trade.detailViewController.bookAndTapeView.bookPane
        let ask = try #require(book.rowPlacements.first { $0.row.side == .ask })
        book.press(at: center(ask.frame))
        var draft = try #require(page.store.activeOrderDraft)
        #expect(draft.side == .buy)
        #expect(draft.limitPrice == ask.row.price)

        page.store.closeOrderWindowParkingDraft()
        page.refresh()
        let bid = try #require(book.rowPlacements.first { $0.row.side == .bid })
        book.press(at: center(bid.frame))
        draft = try #require(page.store.activeOrderDraft)
        #expect(draft.side == .sell)
        #expect(draft.limitPrice == bid.row.price)
    }

    @Test("News: the provider filter narrows the list, Return opens the article, one Escape closes it and nothing else")
    func newsFilterReaderAndEscape() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.news)
        let details = page.trade.detailViewController
        let news = details.newsView
        let all = try #require(news.viewModel).headlines
        #expect(all.count > 1)

        // Headlines about the symbol come first, then the market's, each part newest first.
        let about = Array(all.prefix { $0.directlyMentionsSymbol })
        let market = Array(all.dropFirst(about.count))
        #expect(!about.isEmpty && !market.isEmpty)
        #expect(market.allSatisfy { !$0.directlyMentionsSymbol })
        // The times begin anew below the symbol's own headlines: each of the market's says what it is (`PRF-chinese-21`).
        #expect(market.allSatisfy { $0.metadataLine.hasSuffix(" \u{00B7} Market") } && about.allSatisfy { !$0.metadataLine.hasSuffix(" \u{00B7} Market") })
        for part in [about, market] {
            let moments = part.map { $0.dayOffset * 1440 + $0.minuteET }
            #expect(moments == moments.sorted(by: >))
        }

        // Peek is open underneath: the first Escape belongs to the article.
        _ = await page.store.dispatchCommand(.quickLook)
        page.refresh()
        let wasPeekOpen = page.store.overlays.isPeekOpen
        #expect(wasPeekOpen)
        await details.openArticle(id: all[0].id)
        page.refresh()
        #expect(news.viewModel?.openArticle?.id == all[0].id)
        #expect(!news.articleView.isHidden)
        #expect(news.list.isHidden)
        #expect(!news.articleView.plainText.isEmpty)
        await page.press(.escape)
        #expect(news.viewModel?.openArticle == nil)
        #expect(!news.list.isHidden)
        #expect(page.store.overlays.isPeekOpen == wasPeekOpen)

        let provider = try #require(all.first?.providerCode)
        news.onProviderMenu?(news.providerButton.frame)
        page.refresh()
        #expect(page.store.overlays.popover?.id == NewsReaderView.providerMenuId)
        details.runMenuItem(provider)
        page.refresh()
        let filtered = try #require(news.viewModel).headlines
        #expect(filtered.allSatisfy { $0.providerCode == provider })
        #expect(filtered.count == all.filter { $0.providerCode == provider }.count)
    }

    @Test("Activity lists today's orders, fills and alerts; a replayed day shows no canceled orders")
    func activityOfADay() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.activity)
        let details = page.trade.detailViewController
        page.refresh()
        let today = try #require(details.activityView.viewModel)
        let todayRows = today.dayGroups.flatMap(\.rows)
        #expect(!todayRows.isEmpty)
        #expect(details.activityView.list.items.count >= todayRows.count)

        let working = try #require(todayRows.first { $0.kind == .order })
        details.activityView.onRowMenu?(working, CGRect(x: 40, y: 40, width: 1, height: 1))
        page.refresh()
        let rows = try #require(details.openMenuRows())
        #expect(!rows.isEmpty)
        page.store.closePopover()

        await page.press(.arrowLeft, .option)
        page.refresh()
        let past = try #require(details.activityView.viewModel)
        #expect(!past.dayGroups.flatMap(\.rows).contains { $0.kind == .cancelled })
    }

    @Test("Facts: the hours bar has the five sessions of the day and the weekend after a Friday, and marks the one that is on")
    func factsHoursBar() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.facts)
        let facts = page.trade.detailViewController.factsView
        let model = try #require(facts.viewModel)
        #expect(!model.sections.isEmpty)
        let bar = model.tradingHoursCoverageBar
        #expect(bar.segments.map(\.kind.rawValue) == ["early", "overnight", "pre", "regular", "after", "weekend"])
        let now = try #require(bar.nowPosition)
        #expect(bar.segments.first { $0.from <= now && now < $0.to }?.kind == .regular)
        #expect(facts.list.items.contains { $0.id == SymbolFactsAndHoursView.hoursBarId })
    }

    @Test("The Trade gallery walks with the arrows, opens with Return and offers no orders for an index")
    func galleryWalksAndOpens() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        _ = await page.store.dispatchCommand(.trade)
        page.store.setDisplayMode(.gallery, for: .trade)
        page.refresh()
        let gallery = page.trade.galleryView
        #expect(!gallery.isHidden)
        let symbols = gallery.viewModel.tiles.map(\.symbol)
        let columns = gallery.columnsCount
        #expect(columns >= 4)
        #expect(symbols.count > columns)

        await page.store.selectSymbol(symbols[0], page: .trade)
        page.store.setDisplayMode(.gallery, for: .trade)
        page.refresh()
        gallery.tilesView.keyDown(with: try keyDown(124))
        try await page.wait(for: "the next tile") { page.store.selection == .symbol(symbols[1]) }
        gallery.tilesView.keyDown(with: try keyDown(125))
        try await page.wait(for: "the tile below") { page.store.selection == .symbol(symbols[1 + columns]) }
        #expect(page.store.navigation.activeSymbol == symbols[0], "walking opens nothing")

        // TSLA is held through an option only: it has the dot of a position but no number of shares.
        let tesla = try #require(gallery.tilesView.tiles.first { $0.model.symbol == "TSLA" })
        #expect(tesla.isHeld)
        #expect(tesla.heldShares == nil)

        let stockIds = itemIds(gallery.tileMenuRows(forSymbol: "NVDA"))
        #expect(stockIds.contains("buy") && stockIds.contains("sell"))
        let indexIds = itemIds(gallery.tileMenuRows(forSymbol: "SPX"))
        #expect(!indexIds.contains("buy") && !indexIds.contains("sell"))

        gallery.tilesView.keyDown(with: try keyDown(36))
        try await page.wait(for: "the chart of the tile") { page.store.navigation.tradeDisplayMode == .list }
        #expect(page.store.navigation.activeSymbol == symbols[1 + columns])
        #expect(gallery.isHidden)
    }
}

private func itemIds(_ rows: [KeelMenuView.Row]) -> [String] {
    rows.compactMap { row in
        if case .item(let item) = row { return item.id }
        return nil
    }
}

@Suite("KeelApp A04: Charts Page")
@MainActor
struct ChartsPageTests {
    @Test("Up to four charts are candles, more are lines; a last row that is not full fills the width")
    func gridShapesAndLastRow() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let grid = page.charts.gridView
        #expect(grid.tileViews.count == 4)
        #expect(grid.tileViews.allSatisfy { $0.showsCandles && $0.canvas != nil })
        #expect(Set(grid.tileViews.map(\.frame.minX)).count == 2)

        await page.openCharts("mine")
        #expect(grid.tileViews.count == 9)
        #expect(grid.tileViews.allSatisfy { !$0.showsCandles && $0.canvas == nil })
        let row = grid.tileViews[0].frame.width

        for symbol in page.charts.viewModel.tiles.suffix(2).map(\.symbol) {
            _ = await page.store.removeSymbolFromActiveChartsSet(symbol)
        }
        page.refresh()
        #expect(grid.tileViews.count == 7)
        let last = try #require(grid.tileViews.last)
        #expect(last.frame.width > row * 2.9)
        #expect(abs(last.frame.maxX - grid.tileViews[2].frame.maxX) < 1)
        #expect(grid.tileViews.allSatisfy { grid.bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) })
        for (index, tile) in grid.tileViews.enumerated() {
            for other in grid.tileViews.dropFirst(index + 1) {
                #expect(!tile.tileRectInGrid.intersects(other.tileRectInGrid))
            }
        }
    }

    @Test("The Lens grows the chart under the pointer, a click keeps it, and Escape takes one step at a time")
    func lensFollowsPinsAndUnpins() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("mine")
        let charts = page.charts
        let grid = charts.gridView
        let small = grid.tileViews[4].frame.width

        grid.pointerMoved(to: center(grid.tileViews[4].frame))
        page.refresh()
        #expect(grid.tileViews[4].frame.width == small, "the Lens is off")

        charts.lensSwitch.onToggle?(true)
        try await page.wait(for: "the Lens") { page.store.chartsGridState.isLensEnabled }
        grid.pointerMoved(to: nil)
        grid.pointerMoved(to: center(grid.tileViews[4].frame))
        page.refresh()
        #expect(grid.tileViews[4].frame.width > small * 1.3)
        #expect(grid.tileViews[4].showsCandles)
        #expect(!grid.tileViews[0].showsCandles)
        #expect(charts.unpinButton.isHidden)

        grid.pointerMoved(to: nil)
        page.refresh()
        #expect(grid.tileViews[4].frame.width == small)

        grid.pointerMoved(to: center(grid.tileViews[1].frame))
        page.refresh()
        grid.tileViews[1].onSelect?(grid.tileViews[1].content.tile)
        try await page.wait(for: "the pin") { !charts.unpinButton.isHidden }
        grid.pointerMoved(to: center(grid.tileViews[8].frame))
        grid.pointerMoved(to: nil)
        page.refresh()
        #expect(grid.tileViews[1].frame.width > small * 1.3, "a pinned lens stays")
        #expect(page.store.overlays.activeTransientToolId == ChartsPageViewController.lensToolId)

        await page.press(.escape)
        #expect(charts.unpinButton.isHidden)
        #expect(page.store.chartsGridState.pinnedLensIndex == nil)
        #expect(page.store.chartsGridState.isLensEnabled, "Escape only unpins")
        #expect(page.store.selection != nil, "the selection is the next step")
    }

    @Test("The crosshair marks the same moment in charts of other intervals, and not when Crosshair is not linked")
    func crosshairAcrossIntervals() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        page.store.setChartsIntervalSync(false)
        page.refresh()
        let grid = charts.gridView
        grid.tileViews[1].intervalButton.onAction?()
        page.refresh()
        charts.runMenuItem("interval:15m")
        await page.settle()
        #expect(grid.tileViews[0].content.tile.interval == .minute5)
        #expect(grid.tileViews[1].content.tile.interval == .minute15)

        let canvas = try #require(grid.tileViews[0].canvas)
        canvas.simulateHover(at: CGPoint(x: canvas.bounds.width * 0.7, y: 90))
        let hovered = try #require(grid.tileViews[0].hoveredBar)
        let moment = grid.tileViews[0].content.tile.bars[hovered].timestamp
        #expect(grid.tileViews[0].linkedBar == hovered)
        let latest = try #require(grid.tileViews[0].content.tile.readout)
        #expect(grid.tileViews[0].readout?.time != latest.time, "the readout follows the pointer")
        for (view, length) in [(grid.tileViews[1], 900.0), (grid.tileViews[2], 300.0)] {
            let linked = try #require(view.linkedBar)
            let start = view.content.tile.bars[linked].timestamp
            #expect(start <= moment && moment < start.addingTimeInterval(length))
        }

        // The menu of Sync turns the link off.
        charts.syncButton.onPress?(charts.syncButton.bounds)
        page.refresh()
        #expect(itemIds(charts.openMenuRows()) == ["interval", "crosshair"])
        charts.runMenuItem("crosshair")
        page.refresh()
        canvas.simulateHover(at: CGPoint(x: canvas.bounds.width * 0.6, y: 90))
        #expect(grid.tileViews.allSatisfy { $0.linkedBar == nil })
    }

    @Test("Interval Sync: the tools row sets every chart; without it a chart keeps its own interval")
    func intervalsTogetherAndApart() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        charts.intervalSegments.onSelect?("1h")
        page.refresh()
        #expect(charts.gridView.tileViews.allSatisfy { $0.content.tile.interval == .hour1 })

        page.store.setChartsIntervalSync(false)
        page.refresh()
        let tile = charts.gridView.tileViews[2].content.tile
        charts.gridView.onMenu?(tile, .zero)
        page.refresh()
        charts.runMenuItem("interval:1D")
        page.refresh()
        #expect(charts.gridView.tileViews.map { $0.content.tile.interval } == [.hour1, .hour1, .day1, .hour1])
    }

    @Test("In every language the tools give way to the tabs in a small window, and nothing in the bar shares a place")
    func barInSmallWindows() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        let views: [NSView] = [
            charts.setTabs, charts.rangeButton, charts.intervalSegments, charts.toolsGroupView,
            charts.endGroupView, charts.replayTag
        ]
        func check(_ state: String) {
            for (width, sidebar) in [(1100, 264), (960, 264), (960, 340)] as [(CGFloat, CGFloat)] {
                page.window.setSidebarWidth(sidebar)
                page.resize(to: CGSize(width: width, height: 600))
                expectNoOverlap(views, in: charts.setTabs.superview?.bounds ?? .zero, "\(state) \(width) sidebar \(sidebar)")
            }
        }
        for language in AppLanguageChoice.supportedBundleLanguages {
            try await page.store.setLanguage(language)
            check("\(language) live")
            // What does not fit gets shorter, or moves as whole groups to a second row (`A186`).
            func hasSecondRow() -> Bool { charts.endGroupView.frame.midY > charts.intervalSegments.frame.midY + 10 }
            #expect(charts.addButton.isCompact || hasSecondRow())

            page.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
            page.refresh()
            #expect(charts.replayTag.isHidden || hasSecondRow(), "the title of the window says it too")
            page.window.setSidebarWidth(264)
            page.resize(to: KeelMetrics.windowDefaultSize)
            #expect(!charts.replayTag.isHidden)
            #expect(!charts.addButton.isCompact)
            #expect(charts.lensSwitch.labelText == page.store.localizer.string("charts.lens"))

            charts.lensSwitch.onToggle?(true)
            try await page.wait(for: "the Lens") { page.store.chartsGridState.isLensEnabled }
            page.store.pinChartsLens(at: 0)
            page.refresh()
            #expect(!charts.unpinButton.isHidden)
            check("\(language) pinned Lens in a replay")

            page.store.unpinChartsLens()
            charts.lensSwitch.onToggle?(false)
            try await page.wait(for: "the Lens to go") { !page.store.chartsGridState.isLensEnabled }
            page.store.returnToLive()
        }
    }

    @Test("Set tabs that do not fit are in the pull-down, only those, and nothing runs into the tools")
    func overflowingTabs() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        // At 1440 with the 296 pt sidebar and 30 pt controls, overflow shows `+N` (as in the prototype); at 1720 every tab fits.
        page.resize(to: CGSize(width: 1720, height: 900))
        #expect(charts.setTabs.overflowLabel == nil)

        // The tag of a replay needs room of its own.
        page.resize(to: CGSize(width: 1520, height: 900))
        page.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
        page.refresh()
        #expect(!charts.replayTag.isHidden)
        #expect(charts.setTabs.overflowLabel != nil)
        #expect(charts.setTabs.frame.maxX <= charts.replayTag.frame.minX)
        page.store.returnToLive()
        page.resize(to: CGSize(width: 1720, height: 900))
        page.refresh()
        #expect(charts.replayTag.isHidden)
        #expect(charts.setTabs.overflowLabel == nil)

        page.resize(to: CGSize(width: 1100, height: 760))
        let shown = charts.viewModel.visibleTabSets.map(\.setId)
        let hidden = charts.viewModel.overflowSets.map(\.setId)
        #expect(shown.contains("semis"), "the set on show always has its tab")
        #expect(!hidden.isEmpty)
        #expect(charts.setTabs.overflowLabel == "+\(hidden.count)")
        #expect(Set(shown).isDisjoint(with: hidden))
        #expect(Set(shown + hidden) == Set(page.store.watchlists.filter { !$0.isHidden }.map(\.id)))
        #expect(charts.setTabs.frame.maxX <= charts.intervalSegments.frame.minX)

        let rect = try #require(charts.setTabs.overflowFrame)
        charts.setTabs.onOverflow?(rect)
        page.refresh()
        #expect(itemIds(charts.openMenuRows()) == hidden)
        // Not the list that the sidebar shows by itself.
        let sidebarList = page.store.selectedWatchlistId
        let chosen = try #require(hidden.first { $0 != sidebarList })
        charts.runMenuItem(chosen)
        page.refresh()
        #expect(page.store.chartsGridState.activeSetId == chosen)
        #expect(charts.viewModel.visibleTabSets.contains { $0.setId == chosen })
        #expect(page.store.selectedWatchlistId == sidebarList, "the sidebar keeps its list")
    }

    @Test("A set tab is dragged into its place, hidden sets keep theirs, one Undo takes it back and Escape drops nothing")
    func draggingASetTab() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        await page.store.setWatchlistHidden(id: "macro", isHidden: true)
        page.refresh()
        let tabs = page.charts.setTabs
        let before = page.store.watchlists.map(\.id)
        let shown = page.charts.viewModel.visibleTabSets.map(\.setId)
        let from = try #require(shown.firstIndex(of: "etfs"))
        let to = try #require(shown.firstIndex(of: "mine"))

        tabs.press(at: center(tabs.frame(ofTab: from)))
        tabs.drag(to: CGPoint(x: center(tabs.frame(ofTab: from)).x - 30, y: 14))
        #expect(page.store.overlays.activeTransientToolId == ChartsPageViewController.tabDragToolId)
        await page.press(.escape)
        tabs.release(at: center(tabs.frame(ofTab: to)))
        #expect(page.store.watchlists.map(\.id) == before)
        #expect(page.store.overlays.activeTransientToolId == nil)
        #expect(page.store.chartsGridState.activeSetId == "semis", "a dropped drag is no click")

        // A tab takes the place of the one whose middle its leading edge has passed.
        let start = center(tabs.frame(ofTab: from))
        let end = CGPoint(x: start.x - tabs.frame(ofTab: from).minX + tabs.frame(ofTab: to).midX - 3, y: 14)
        tabs.press(at: start)
        tabs.drag(to: CGPoint(x: start.x - 30, y: 14))
        tabs.drag(to: end)
        tabs.release(at: end)
        try await page.wait(for: "the new order") { page.charts.viewModel.visibleTabSets.map(\.setId) != shown }
        let after = page.store.watchlists.map(\.id)
        #expect(page.charts.viewModel.visibleTabSets.map(\.setId)[to] == "etfs")
        #expect(after.filter { $0 != "etfs" } == before.filter { $0 != "etfs" }, "the hidden set stays where it was")

        _ = await page.store.dispatchCommand(.undo)
        page.refresh()
        #expect(page.store.watchlists.map(\.id) == before)
    }

    @Test("A opens Add Symbol under its button; Return adds, the field stays open, and sixteen are the limit")
    func addingSymbols() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        #expect(charts.addButton.countText == "4/16")
        await page.press(.letter("A"))
        let popover = charts.addPopover
        #expect(popover.superview === page.window.workspaceRootView)
        let button = popover.convert(charts.addButton.bounds, from: charts.addButton)
        #expect(popover.bounds.minY < button.maxY + 20)

        popover.onQuery?("msft")
        await page.settle()
        #expect(popover.resultsView.candidates.map(\.symbol).contains("MSFT"))
        popover.onAdd?(nil)
        try await page.wait(for: "the fifth chart") { charts.gridView.tileViews.count == 5 }
        #expect(popover.superview != nil, "the field stays open")
        #expect(charts.addButton.countText == "5/16")
        #expect(page.store.watchlists.first { $0.id == "semis" }?.symbols.last == "MSFT")
        await page.press(.escape)
        #expect(popover.superview == nil)

        let present = Set(charts.viewModel.tiles.map(\.symbol))
        for symbol in CanonicalMarket.allSymbols where !present.contains(symbol) {
            _ = await page.store.commitChartsAddSymbol(symbol)
        }
        page.refresh()
        #expect(charts.gridView.tileViews.count <= 16)
        if charts.gridView.tileViews.count == 16 {
            #expect(!charts.addButton.isEnabled)
            #expect(charts.addButton.trigger() == false)
        }
    }

    @Test("Delete takes the selected chart out of the set, one Undo brings it back; an automatic set gives nothing up")
    func removingACharts() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let grid = page.charts.gridView
        grid.onSelect?(grid.tileViews[0].content.tile)
        try await page.wait(for: "the first chart to be selected") { grid.tileViews[0].content.tile.isSelected }
        grid.keyDown(with: try keyDown(124))
        try await page.wait(for: "the second chart to be selected") { grid.tileViews[1].content.tile.isSelected }
        grid.keyDown(with: try keyDown(51))
        // The list changes a moment before its Undo is recorded; quotes that arrive in between refresh the page already.
        try await page.wait(for: "three charts and their Undo") {
            grid.tileViews.count == 3 && !page.store.undoSnapshot.undoEntries.isEmpty
        }
        #expect(grid.tileViews.map { $0.content.tile.symbol } == ["NVDA", "AVGO", "TSM"])
        _ = await page.store.dispatchCommand(.undo)
        try await page.wait(for: "the fourth chart") { grid.tileViews.count == 4 }
        #expect(grid.tileViews.map { $0.content.tile.symbol } == ["NVDA", "AMD", "AVGO", "TSM"])

        await page.openCharts(Watchlist.automaticHeldId)
        let count = grid.tileViews.count
        #expect(count > 0)
        let tile = grid.tileViews[0].content.tile
        #expect(!tile.canRemoveFromSet)
        grid.keyDown(with: try keyDown(51))
        try await Task.sleep(for: .milliseconds(40))
        page.refresh()
        #expect(grid.tileViews.count == count)
        #expect(!page.charts.addButton.isEnabled)
        page.charts.gridView.onMenu?(tile, .zero)
        page.refresh()
        let remove = page.charts.openMenuRows().compactMap { row -> Bool? in
            if case .item(let item) = row, item.id == "remove" { return item.isEnabled }
            return nil
        }
        #expect(remove == [false])
    }

    @Test("Return opens the selected chart on Trade, a double click too")
    func openingOnTrade() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let grid = page.charts.gridView
        page.store.setSelection(.symbol("NVDA"))
        page.refresh()
        #expect(grid.tileViews.map { $0.content.tile.isSelected } == [true, false, false, false])
        grid.keyDown(with: try keyDown(125))
        try await page.wait(for: "the chart below") { grid.tileViews[2].content.tile.isSelected }
        grid.keyDown(with: try keyDown(36))
        try await page.wait(for: "the Trade page") { page.store.navigation.page == .trade }
        #expect(page.store.navigation.activeSymbol == "AVGO")

        await page.openCharts("semis")
        grid.onOpen?(grid.tileViews[3].content.tile)
        try await page.wait(for: "the Trade page") { page.store.navigation.page == .trade }
        #expect(page.store.navigation.activeSymbol == "TSM")
    }

    @Test("A popped-out set keeps its tab with a mark, follows the quotes, can stay on top and comes back")
    func popOutAndBack() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        charts.popOutButton.onAction?()
        try await page.wait(for: "the window of the set") { charts.popOutPanes["semis"] != nil }
        let pane = try #require(charts.popOutPanes["semis"])
        #expect(charts.popOutWindows.isEmpty, "a test opens no window")
        #expect(charts.viewModel.visibleTabSets.first { $0.setId == "semis" }?.isPoppedOut == true)
        pane.frame = CGRect(x: 0, y: 0, width: 620, height: 420)
        page.refresh()
        #expect(pane.gridView.tileViews.count == 4)
        #expect(pane.titleLabel.text.contains("Semis"))
        #expect(pane.keepOnTopButton.accessibilityValue() as? Int == 0)
        #expect(pane.keepOnTopButton.trigger())
        page.refresh()
        // The title says it; the button looks as before.
        #expect(pane.keepOnTopButton.accessibilityValue() as? Int == 1)
        #expect(pane.keepOnTopButton.title == "Keep on Top: On")
        #expect(page.store.chartsGridState.poppedOutWindows.first?.keepOnTop == true)

        // The main window goes on with another set and another page; the window keeps its own.
        await page.openCharts("mine")
        _ = await page.store.dispatchCommand(.portfolio)
        await page.store.stepSimulatedTick(count: 3)
        page.refresh()
        #expect(charts.popOutPanes["semis"] === pane)
        let quote = try #require(page.store.equityOrIndexQuote(forSymbol: "NVDA")?.last)
        #expect(pane.gridView.tileViews[0].content.tile.lastText == quote.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US"))))

        #expect(pane.backButton.trigger())
        try await page.wait(for: "the set on the page") { charts.popOutPanes.isEmpty }
        #expect(page.store.navigation.page == .charts)
        #expect(page.store.chartsGridState.activeSetId == "semis")
    }

    @Test("The window of a set: its close button tells the page, a set taken back closes it quietly, Keep on Top raises it")
    func popOutWindow() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        let frame = NSRect(x: 100, y: 100, width: 620, height: 420)
        func makeWindow() -> ChartPopoutWindowController {
            let pane = ChartPopoutContentView(localizer: page.store.localizer, theme: page.charts.theme)
            return ChartPopoutWindowController(setId: "semis", pane: pane, frame: frame)
        }
        var closed: [String] = []
        let first = makeWindow()
        first.onClose = { closed.append($0) }
        let window = try #require(first.window)
        #expect(!window.isVisible, "a test shows no window")
        #expect(window.contentView is ChartPopoutContentView)
        first.update(title: "Semis · Charts", isOnTop: true)
        #expect(window.title == "Semis · Charts")
        #expect(window.level == .floating)
        first.update(title: "Semis · Charts", isOnTop: false)
        #expect(window.level == .normal)
        window.close()
        #expect(closed == ["semis"])

        let second = makeWindow()
        second.onClose = { closed.append($0) }
        second.closeFromStore()
        #expect(closed == ["semis"])
    }

    @Test("The menus of a set: Rename and Delete Set only where the set is the person's own; Delete asks first")
    func setMenus() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let charts = page.charts
        charts.setTabs.onMenu?(Watchlist.automaticHeldId, .zero)
        page.refresh()
        #expect(itemIds(charts.openMenuRows()) == ["popOut", "hide"])
        page.store.closePopover()
        charts.setTabs.onMenu?("semis", .zero)
        page.refresh()
        #expect(itemIds(charts.openMenuRows()) == ["rename", "popOut", "delete"])

        charts.runMenuItem("rename")
        try await page.wait(for: "the name field") { charts.setTabs.renameField != nil }
        charts.setTabs.onRenameText?("Chips")
        charts.setTabs.onCommitRename?()
        try await page.wait(for: "the new name") { page.store.watchlists.first { $0.id == "semis" }?.name == "Chips" }
        #expect(charts.setTabs.renameField == nil)

        charts.setTabs.onMenu?("semis", .zero)
        charts.runMenuItem("delete")
        try await page.wait(for: "the question") { page.store.overlays.confirmationAlert != nil }
        let alert = try #require(page.store.overlays.confirmationAlert)
        let buttons = alert.buttons
        #expect(page.store.watchlists.contains { $0.id == "semis" })
        let delete = try #require(buttons.firstIndex { $0.id == "deleteSet" })
        _ = await page.store.answerConfirmationAlert(id: alert.id, buttonIndex: delete)
        page.refresh()
        #expect(!page.store.watchlists.contains { $0.id == "semis" })
        #expect(page.store.chartsGridState.activeSetId != "semis")
        #expect(!charts.gridView.tileViews.isEmpty)
        _ = await page.store.dispatchCommand(.undo)
        page.refresh()
        #expect(page.store.watchlists.first { $0.id == "semis" }?.symbols == ["NVDA", "AMD", "AVGO", "TSM"])
    }

    @Test("Escape while a set is renamed keeps the old name")
    func escapeInTheNameField() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        let tabs = page.charts.setTabs
        tabs.onBeginRename?("semis")
        try await page.wait(for: "the name field") { tabs.renameField != nil }
        tabs.onRenameText?("Nonsense")
        await page.press(.escape)
        #expect(tabs.renameField == nil)
        #expect(page.store.chartsGridState.renamingSetId == nil)
        #expect(page.store.watchlists.first { $0.id == "semis" }?.name == "Semis")
    }

    @Test("Without a connection every chart is marked Frozen and comes back with the connection")
    func frozenCharts() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("mine")
        let grid = page.charts.gridView
        #expect(grid.tileViews.allSatisfy { !$0.content.tile.isFrozen })
        await page.store.setSimulatedConnection(up: false)
        page.refresh()
        #expect(grid.tileViews.count == 9)
        #expect(grid.tileViews.allSatisfy { $0.content.tile.isFrozen })
        await page.store.setSimulatedConnection(up: true)
        page.refresh()
        #expect(grid.tileViews.allSatisfy { !$0.content.tile.isFrozen })
    }

    @Test("Arrange changes the order on the page and leaves the list as it is")
    func arrangingTheTiles() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("mine")
        let charts = page.charts
        let listed = page.store.watchlists.first { $0.id == "mine" }?.symbols
        #expect(charts.gridView.tileViews.map { $0.content.tile.symbol } == listed)
        charts.arrangeButton.onPress?(charts.arrangeButton.bounds)
        page.refresh()
        let modes = itemIds(charts.openMenuRows())
        #expect(modes == GridArrangeMode.allCases.map(\.rawValue))
        charts.runMenuItem(GridArrangeMode.byChange.rawValue)
        page.refresh()
        let changes = charts.viewModel.tiles.compactMap {
            page.store.equityOrIndexQuote(forSymbol: $0.symbol)?.changePercent
        }
        #expect(changes == changes.sorted(by: >))
        #expect(page.store.watchlists.first { $0.id == "mine" }?.symbols == listed)
    }

    @Test("A14: the last-price label of a tile carries the countdown of its candle")
    func tileCountdown() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        await page.settle()
        let texts = page.charts.gridView.tileViews.map { $0.canvas?.model.countdownText ?? "" }
        #expect(texts.count == 4)
        #expect(texts.allSatisfy { !$0.isEmpty }, "\(texts)")
    }

    @Test("A14: a window of its own opens in the visible frame of the screen it stands on")
    func popOutPlacement() {
        let first = NSRect(x: 0, y: 70, width: 2_560, height: 1_340)
        let second = NSRect(x: 2_560, y: 0, width: 1_512, height: 944)
        func place(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 620, _ h: CGFloat = 420) -> NSRect {
            ChartPopoutWindowController.placement(
                of: NSRect(x: x, y: y, width: w, height: h), visibleFrames: [first, second], home: first
            )
        }
        // Right of 1440 points on a wide screen, and on the second screen: left where it is.
        #expect(place(1_800, 300) == NSRect(x: 1_800, y: 300, width: 620, height: 420))
        #expect(place(3_000, 200) == NSRect(x: 3_000, y: 200, width: 620, height: 420))
        // Over an edge: moved in, below the menu bar and above the Dock.
        #expect(place(-100, 1_300) == NSRect(x: 0, y: 990, width: 620, height: 420))
        #expect(place(300, 0).minY == 70)
        // Larger than its screen: made to fit. On no screen at all: back beside the main window.
        #expect(place(2_600, -300, 2_000, 1_200) == second)
        #expect(first.contains(place(9_000, 9_000)))
    }

    @Test("A chart that was taken out says nothing and takes no room, also without the sidebar; Undo brings it back")
    func removalTakesNoRoom() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openCharts("semis")
        page.refresh()
        let top = page.charts.gridView.frame.minY
        _ = await page.store.removeSymbolFromActiveChartsSet("TSM")
        _ = await page.store.dispatchCommand(.sidebar)
        page.refresh()
        #expect(page.charts.gridView.frame.minY == top && page.store.toldNotices.isEmpty)
        #expect(await page.store.performUndo())
        try await page.wait(for: "the chart to come back") { page.charts.gridView.tileViews.count == 4 }
    }
}

extension ChartTileView {
    fileprivate var tileRectInGrid: CGRect { frame.insetBy(dx: ChartTileView.outset, dy: ChartTileView.outset) }
}

/// What the charts of the window ask the market for (`PLAN.md` A17).
@MainActor
@Suite("Charts ask for what is on screen", .serialized)
struct ChartNeedsOfTheWindowTests {
    private func seriesSymbols(_ surface: MarketSurface, _ store: KeelStore) -> Set<String> {
        Set(store.market.needs(for: surface).compactMap { need in
            guard case .bars(let key, _) = need else { return nil }
            return key.contract.symbol
        })
    }

    @Test("Each page needs the bars of its own charts while it is shown, and none while it is hidden or Keel is locked")
    func needsFollowThePage() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        let market = page.store.market
        #expect(market.needs(for: .tradeChart).isEmpty && market.needs(for: .chartsGrid).isEmpty)

        await page.openTrade(.facts)
        #expect(seriesSymbols(.tradeChart, page.store) == ["NVDA"])
        #expect(seriesSymbols(.chartsGrid, page.store).isEmpty)
        await page.settle()
        #expect(!page.trade.chartCanvasView.model.bars.isEmpty)

        await page.openCharts("semis")
        #expect(market.needs(for: .tradeChart).isEmpty)
        #expect(seriesSymbols(.chartsGrid, page.store) == ["NVDA", "AMD", "AVGO", "TSM"])
        await page.settle()
        #expect(page.charts.gridView.tileViews.allSatisfy { !$0.content.tile.bars.isEmpty })

        #expect(await page.store.lockWorkspace())
        page.refresh()
        #expect(market.needs(for: .chartsGrid).isEmpty)
        #expect(market.needs(for: .tradeChart).isEmpty)
    }

    @Test("Scrolled to the left edge, the chart of the Trade page gets older bars and stays at the place it was scrolled to")
    func leftEdge() async throws {
        let page = try await PageFixture()
        defer { page.cleanUp() }
        await page.openTrade(.facts)
        await page.settle()
        let canvas = page.trade.chartCanvasView
        let first = try #require(canvas.model.bars.first?.timestamp)
        let count = canvas.model.bars.count
        // Zoomed in at the left end: the first bar is in sight.
        canvas.simulateMagnify(0.5, at: CGPoint(x: 4, y: 100))
        await page.settle()
        await page.settle()
        #expect(canvas.model.bars.count > count)
        #expect(canvas.model.bars[canvas.currentLayout.frame.fromIndex].timestamp == first)
    }

    @Test("An interval that IB does not have for the contract is dimmed, says why, and cannot be chosen")
    func dimmedInterval() throws {
        let strip = CompactPinnedIntervalsView(theme: .default)
        strip.frame = CGRect(x: 0, y: 0, width: 200, height: 22)
        strip.chips = [
            ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5 minutes", isSelected: false),
            ChartPinnedChipDisplayItem(id: "1D", shortLabel: "1D", tooltip: "IB has none", isSelected: false, isAvailable: false)
        ]
        var chosen: [String] = []
        strip.onSelectInterval = { chosen.append($0) }
        let elements = try #require(strip.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(elements.map { $0.accessibilityLabel() } == ["5 minutes", "IB has none", "More"])
        elements.forEach { _ = $0.accessibilityPerformPress() }
        #expect(chosen == ["5m"])
    }
}
