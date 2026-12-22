import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// A15 in the window: the work depends on what is on screen and on the clock, not on the number of messages.
@Suite("KeelApp A15 — Refresh Only What Is on Screen, the Menu Bar, and Rows Chosen Through Accessibility")
@MainActor
struct RefreshScopeTests {

    @MainActor
    private final class Fixture {
        let store: KeelStore
        let window: MainWindowController
        let broker: SimulatedBroker
        let clock = TestClock()
        private let tempDir: URL

        init() async throws {
            OffscreenRenderer.prepareHeadlessApplication()
            broker = SimulatedBroker(clock: clock)
            (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
                clock: clock,
                broker: broker,
                refreshInterval: .milliseconds(200)
            )
            try await store.start()
            window = MainWindowController(store: store, createLiveWindow: false)
            window.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            await settle()
        }

        /// Lets everything that was started finish, and tells what was still collected.
        func settle() async {
            for _ in 0..<3 {
                await store.flushBrokerEvents()
                clock.advance(by: .milliseconds(200))
                await store.flushBrokerEvents()
                window.workspaceRootView.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        /// One quote of NVDA every `step`; the store reads each before the next one comes.
        func sendQuotes(_ count: Int, every step: Duration = .milliseconds(10)) async {
            for index in 0..<count {
                let last = 184.0 + Double(index) * 0.01
                broker.publishForTests([
                    .quoteUpdated(
                        contractId: "stock:NVDA",
                        quote: Quote(symbol: "NVDA", last: last, bid: last - 0.01, ask: last + 0.01, previousClose: 176.24)
                    )
                ])
                await store.flushBrokerEvents(cycles: 3)
                clock.advance(by: step)
                await store.flushBrokerEvents(cycles: 3)
                window.workspaceRootView.layoutSubtreeIfNeeded()
            }
        }

        func close() async {
            await window.shutdown()
            await store.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @Test("One hundred quotes in a second build the models of five refreshes, on Portfolio, on Trade, and on Charts with nine tiles")
    func modelsForOneHundredQuotes() async throws {
        let f = try await Fixture()
        for page in [CommandId.portfolio, .trade, .charts] {
            _ = await f.store.dispatchCommand(page)
            var tiles = 0
            if page == .charts {
                for list in f.store.watchlists where tiles != 9 {
                    f.store.selectChartsGridSet(id: list.id)
                    tiles = await f.store.chartsGridViewModel().tileCount
                }
                #expect(tiles == 9)
            }
            await f.settle()
            f.store.resetPerformanceCounters()
            await f.sendQuotes(100)
            let builds = f.store.viewModelBuildCount
            print("A15 view models for 100 quotes, \(page.rawValue): \(builds)")
            // Before A15: 1700 on Portfolio, 1900 on Trade, 1800 on Charts.
            #expect(builds >= 5, "\(page.rawValue): the numbers on screen must move")
            #expect(builds <= 60, "\(page.rawValue): \(builds)")
        }
        await f.close()
    }

    @Test("A closed page and a closed panel are left alone, and show the last price when they open")
    func whatOpensIsUpToDate() async throws {
        let f = try await Fixture()
        await f.sendQuotes(40)
        await f.settle()
        let last = try #require(f.store.equityOrIndexQuote(forSymbol: "NVDA")?.last)

        await f.store.selectSymbol("NVDA", page: .trade)
        await f.settle()
        // The chart asks for its bars in a task of its own. The test only waits for it: no clock moves, nothing is refreshed
        // from here, so a chart that kept an old price would keep it.
        let trade = f.window.tradePageViewController
        for _ in 0..<2000 where trade.currentChartViewModel?.lastPriceTag?.price != last {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(trade.currentChartViewModel?.symbol == "NVDA")
        #expect(trade.currentChartViewModel?.lastPriceTag?.price == last)
        await f.close()
    }

    @Test("A popover that lies over the window goes away with its page and with the lock")
    func popoversGoWithTheirPage() async throws {
        let f = try await Fixture()
        func columnPopoverIsUp() -> Bool {
            f.window.workspaceRootView.subviews.contains { $0 is ColumnChooserPopover }
        }
        f.store.togglePortfolioColumnChooser(anchor: nil)
        #expect(columnPopoverIsUp())
        await f.store.navigate(to: .trade)
        #expect(!columnPopoverIsUp())

        await f.store.navigate(to: .portfolio)
        if !columnPopoverIsUp() { f.store.togglePortfolioColumnChooser(anchor: nil) }
        #expect(await f.store.lockWorkspace())
        #expect(!columnPopoverIsUp())
        await f.close()
    }

    @Test("An open menu keeps its place, its highlighted row and its submenu while prices arrive")
    func openMenuOverPrices() async throws {
        let f = try await Fixture()
        f.store.setOpenMenu(.view)
        await f.settle()
        let menu = try #require(f.window.openMenuOverlayView)
        let row = try #require(menu.rows.firstIndex { if case .item(let item) = $0 { item.submenuRows != nil } else { false } })
        #expect(menu.openSubmenu(atRow: row, focusFirstItem: true))
        let place = menu.frame
        let submenuPlace = try #require(menu.openSubmenuView?.frame)
        #expect(place.width > 0 && submenuPlace.width > 0)

        await f.sendQuotes(60)
        let later = try #require(f.window.openMenuOverlayView)
        #expect(later.frame == place)
        #expect(later.openSubmenuRowIndex == row)
        #expect(later.openSubmenuView?.frame == submenuPlace)
        #expect(later.highlightedRowIndex == menu.highlightedRowIndex)
        await f.close()
    }

    @Test("A changed language and the display options of macOS reach what can be seen at once, although prices leave the theme alone")
    func languageAndDisplayOptions() async throws {
        let f = try await Fixture()
        let portfolio = f.window.portfolioPageViewController
        try await f.store.setLanguage(.simplifiedChinese)
        #expect(portfolio.tableView.localizer.language == .simplifiedChinese)
        #expect(portfolio.view.accessibilityLabel() == f.store.localizer.string("page.portfolio"))

        f.store.setDisplayOptions(reduceTransparency: true, increaseContrast: true, showBorders: true, reduceMotion: true)
        #expect(f.window.theme.increaseContrast)
        #expect(portfolio.tableView.theme.increaseContrast)
        #expect(f.window.toolbarController.toolbarView.theme.reduceTransparency)
        #expect(f.window.sidebarViewController.listPaneView.theme.showBorders)
        await f.close()
    }

    // MARK: - The Menu Bar

    @Test("Prices leave the menu bar alone; it is replaced when its content changes, and not while a menu is open")
    func theMenuBar() async throws {
        let f = try await Fixture()
        let controller = MenuController(store: f.store, attachToApplicationMenuBar: false)
        let first = controller.mainMenu
        await f.sendQuotes(60)
        #expect(controller.mainMenu === first)
        #expect(controller.menuReplacementCount == 1)

        let view = try #require(first.items.first { $0.submenu != nil }?.submenu)
        let delegate = try #require(view.delegate)
        delegate.menuWillOpen?(view)
        #expect(controller.isAnyMenuOpen)
        _ = await f.store.dispatchCommand(.trade)
        await f.settle()
        #expect(controller.mainMenu === first)

        delegate.menuDidClose?(view)
        await f.settle()
        #expect(controller.mainMenu !== first)
        #expect(controller.menuReplacementCount == 2)
        await f.close()
    }

    // MARK: - The Table

    @Test("The tables answer what NSTableView asks of a data source")
    func dataSource() async throws {
        let f = try await Fixture()
        let table = f.window.portfolioPageViewController.tableView.positionsTableView
        #expect(table.responds(to: NSSelectorFromString("numberOfRowsInTableView:")))
        #expect(table.responds(to: NSSelectorFromString("tableView:objectValueForTableColumn:row:")))
        #expect(table.dataSource === table)
        #expect(table.numberOfRows > 0)
        await f.close()
    }

    @Test("The tables leave their background to the page behind them")
    func tablesPaintNoBackground() throws {
        let table = PortfolioCanvasNSTableView(tabKind: .positions)
        table.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        table.backgroundColor = .red
        let bitmap = try #require(table.bitmapImageRepForCachingDisplay(in: table.bounds))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        table.drawBackground(inClipRect: table.bounds)
        NSGraphicsContext.restoreGraphicsState()
        #expect(bitmap.colorAt(x: 20, y: 20)?.alphaComponent == 0)
    }

    @Test("A row chosen through accessibility becomes the selected row of the store")
    func accessibilitySelection() async throws {
        let f = try await Fixture()
        let page = f.window.portfolioPageViewController
        let table = page.tableView.positionsTableView
        let rows = page.tableView.portfolioViewModel.positionsTab.rows
        let selectedNow = f.store.selection
        let index = try #require(rows.firstIndex { row in
            guard row.kind == .position, let id = row.positionId else { return false }
            return selectedNow != .position(id: id)
        })
        let id = try #require(rows[index].positionId)

        // AppKit's own row element, chosen through the table. Setting AXSelected on the element itself comes to the same, but
        // only until a text view of the process was asked for its label: then AppKit drops the call, for any NSTableView.
        let elements = try #require(table.perform(NSSelectorFromString("accessibilityRows"))?.takeUnretainedValue() as? NSArray)
        _ = table.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: [elements.object(at: index)] as NSArray,
            with: NSAccessibility.Attribute.selectedRows.rawValue
        )
        #expect(
            f.store.selection == .position(id: id),
            "\(String(describing: f.store.selection)), row \(index) of \(elements.count), table row \(table.selectedRow) of \(table.numberOfRows)"
        )

        // A refresh keeps it, and a row chosen in the store becomes the row of the table.
        await f.sendQuotes(25)
        #expect(f.store.selection == .position(id: id))
        #expect(table.selectedRow == index)
        await f.close()
    }
}
