import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A133 end-to-end tests through a real hidden window (`AppUser`) across Portfolio, Trade, Charts, Options and History.
@Suite("Using the app: glass of tabs, segments, switches and page buttons", .serialized)
@MainActor
struct UsingGlassControls2Tests {
    private func glassBodies(in view: NSView) -> [KeelGlassBody] {
        var found: [KeelGlassBody] = []
        if let body = view as? KeelGlassBody { found.append(body) }
        for child in view.subviews { found.append(contentsOf: glassBodies(in: child)) }
        return found
    }

    private func glassLenses(in view: NSView) -> [KeelGlassLens] {
        var found: [KeelGlassLens] = []
        if let lens = view as? KeelGlassLens { found.append(lens) }
        for child in view.subviews { found.append(contentsOf: glassLenses(in: child)) }
        return found
    }

    private func findButtons(in view: NSView) -> [KeelButton] {
        var found: [KeelButton] = []
        if let btn = view as? KeelButton { found.append(btn) }
        for child in view.subviews { found.append(contentsOf: findButtons(in: child)) }
        return found
    }

    @Test("Portfolio: glass tabs, drag-and-cancel segments, glass page buttons, plain on Accessibility, and What-If NSSlider")
    func portfolioGlassControlsAndInteractions() async throws {
        try await AppUser.opensKeel { user in
            let page = user.controller.portfolioPageViewController
            let table = page.tableView
            let tabBar = try #require(user.sight.views(of: KeelTabBar.self, in: table).first as? KeelTabBar)
            let filter = try #require(user.sight.views(of: KeelSegmentedControl.self, in: table).first as? KeelSegmentedControl)

            // Live glass bar and lens on Portfolio tabs.
            #expect(!tabBar.bar.isPlain && !tabBar.lens.isPlain)
            #expect(tabBar.bar.frame == tabBar.bounds)

            // Drag asset filter from "All" to "Options" -> selects on release (not press).
            try await user.holdMouse(on: .named("All", in: PortfolioTableView.self))
            #expect(user.store.portfolioState.assetFilter == .all)
            let optionsSpot = try await user.frame(of: .named("Options", in: PortfolioTableView.self))
            let startFrame = try await user.frame(of: .named("All", in: PortfolioTableView.self))
            await user.dragPointer(by: CGVector(dx: optionsSpot.midX - startFrame.midX, dy: 0))
            #expect(user.store.portfolioState.assetFilter == .all)
            await user.letGo()
            #expect(user.store.portfolioState.assetFilter == .options)
            #expect(filter.selectedId == PortfolioAssetFilter.options.rawValue)

            // Dragging > 32 pt above the segmented control cancels and changes nothing.
            try await user.holdMouse(on: .named("Options", in: PortfolioTableView.self))
            await user.dragPointer(by: CGVector(dx: startFrame.midX - optionsSpot.midX, dy: -48))
            await user.letGo()
            #expect(user.store.portfolioState.assetFilter == .options)

            // Clicking the middle of glass Columns… opens the column chooser popover.
            let columnsBtn = try #require(findButtons(in: table).first { $0.title.hasPrefix("Columns") })
            #expect(columnsBtn.glass == .regular)
            #expect(glassBodies(in: columnsBtn).first?.isPlain == false)
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))

            // Quick Look eye icon button is regular glass and clicking its middle opens Preview.
            #expect(page.tools.eye.glass == .regular)
            #expect(glassBodies(in: page.tools.eye).first?.isPlain == false)
            try await user.click(.view(page.tools.eye))
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekHeaderAndTabsView.self)))

            // Clicking Orders tab moves the lens there; Cancel All… has a breath of red in its glass and red words.
            try await user.click("Orders 4")
            #expect(user.store.portfolioState.activeTab == .orders)
            let ordersFrame = tabBar.tabFrames()[1]
            #expect(abs(tabBar.lens.place.middle - ordersFrame.midX) < 1)

            let cancelAll = try #require(findButtons(in: table).first { $0.title.hasPrefix("Cancel All") })
            #expect(cancelAll.role == .destructive && cancelAll.glass == .regular)
            let cancelBody = try #require(glassBodies(in: cancelAll).first)
            #expect(!cancelBody.isPlain && cancelBody.tint != nil)
            try await user.click("Cancel All\u{2026}")
            #expect(await user.nowSees("Keep Orders"))
            try await user.click("Keep Orders")
            #expect(await user.nowMisses("Keep Orders"))

            // Switching to Gallery sets Gallery's tab bar lens down via `put` (no glide animation) on the same active tab.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()
            try await user.click(.named("Show as a gallery of tiles", in: PortfolioPageTools.self))
            #expect(await user.nowSees(.kind(PortfolioGalleryView.self)))
            let galleryTabs = try #require(user.sight.views(of: KeelTabBar.self, in: page.galleryView).first as? KeelTabBar)
            let galleryOrders = galleryTabs.tabFrames()[1]
            #expect(abs(galleryTabs.lens.place.middle - galleryOrders.midX) < 1)
            #expect(galleryTabs.lens.layer?.animation(forKey: "keel.drop") == nil)
            try await user.click(.named("Show as a list", in: PortfolioPageTools.self))
            #expect(await user.nowMisses(.kind(PortfolioGalleryView.self)))

            // Reduce Transparency and Increase Contrast make every glass body and lens on Portfolio plain.
            user.store.setDisplayOptions(reduceTransparency: true, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            #expect(glassBodies(in: page.view).allSatisfy { $0.isPlain })
            #expect(glassLenses(in: page.view).allSatisfy { $0.isPlain })

            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: true, showBorders: false, reduceMotion: true)
            await user.settle()
            #expect(glassBodies(in: page.view).allSatisfy { $0.isPlain })
            #expect(glassLenses(in: page.view).allSatisfy { $0.isPlain })

            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            #expect(!tabBar.bar.isPlain && !tabBar.lens.isPlain)

            // What-If slider is a genuine NSSlider with neutralValue 0 and theme trackFillColor.
            try await user.chooses("Trade", "What-If\u{2026}")
            #expect(await user.nowSees(.kind(WhatIfStressView.self)))
            let slider = try #require(user.sight.views(of: NSSlider.self, in: page.whatIfStressView).first as? NSSlider)
            #expect(slider.minValue == -20 && slider.maxValue == 20)
            #expect(slider.neutralValue == 0)
            #expect(slider.trackFillColor != nil)
            slider.doubleValue = -10
            if let action = slider.action { _ = NSApp.sendAction(action, to: slider.target, from: slider) }
            await user.settle()
            #expect(Int(user.store.accountState.whatIfMovePercent.rounded()) == -10)
        }
    }

    @Test("Trade: quote header glass, lifted single tools glass strip, pinned intervals drag/cancel, and full-chart glass Auto")
    func tradeGlassControlsStripAndFit() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            let page = user.controller.tradePageViewController
            let head = page.quoteHeaderView
            let toolbar = page.chartToolbarView
            let readout = page.chartReadoutView

            // Quote header buttons: Buy/Sell tinted glass, Options/Show SPY regular glass, Alert… own glass.
            #expect(head.buyButton.glass == .tinted && head.sellButton.glass == .tinted)
            #expect(head.optionsButton.glass == .regular && head.showProxyButton.glass == .regular)
            #expect(head.alertButton.usesOwnGlass && glassBodies(in: head.alertButton).first?.isPlain == false)
            #expect(head.alertCountButton.usesOwnGlass)

            // Clicking middle of Alert… opens the alert window.
            try await user.click(.view(head.alertButton))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))

            // ChartToolbarView is lifted above ChartReadoutView so shadows are not clipped.
            #expect((toolbar.layer?.zPosition ?? 0) > (readout.layer?.zPosition ?? 0))

            // Four isolated glass bodies (A157): Range, Interval+More, Tools, Extended Hours; no divider line, 16 pt gaps.
            let groups = toolbar.visibleGroupFrames
            #expect(groups.count == 4)
            for idx in 0..<3 {
                let gap = groups[idx + 1].minX - groups[idx].maxX
                #expect(abs(gap - 16) <= 0.5, "Expected 16 pt gap between group \(idx) and \(idx + 1), got \(gap)")
            }
            let groupRangeBody = toolbar.rangePullButton.isHidden ? toolbar.rangeStripView.bar : glassBodies(in: toolbar.rangePullButton).first
            #expect(groupRangeBody?.isPlain == false && groupRangeBody?.cornerRadius == nil)
            #expect(!toolbar.pinnedStripView.bar.isPlain && toolbar.pinnedStripView.bar.cornerRadius == nil)
            #expect(!toolbar.toolsGroupView.bar.isPlain && toolbar.toolsGroupView.bar.cornerRadius == nil)
            #expect(toolbar.extendedHoursButton.usesOwnGlass)
            #expect(glassBodies(in: toolbar.extendedHoursButton).first?.isPlain == false)
            #expect(toolbar.clearToolButton.glass == .regular)

            // Clicking Extended Hours on the shared glass strip toggles it.
            let wasExt = user.store.tradeChartState.showExtendedHours
            try await user.click("Extended Hours")
            #expect(user.store.tradeChartState.showExtendedHours != wasExt)

            // Pinned time frames strip has live glass bar + neutral grey glass lens (A152), supports drag & > 32 pt cancel.
            let pinned = toolbar.pinnedStripView
            #expect(!pinned.bar.isPlain && !pinned.lens.isPlain)
            #expect(!pinned.lens.isHidden && pinned.lens.alphaValue == 1)
            try await user.click("5 minutes")
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
            let from5m = try await user.frame(of: "5 minutes")
            let to15m = try await user.frame(of: "15 minutes")
            try await user.holdMouse(on: "5 minutes")
            #expect(pinned.isHeld && !pinned.lens.isHidden && pinned.lens.alphaValue == 1)
            await user.dragPointer(by: CGVector(dx: to15m.midX - from5m.midX, dy: 0))
            #expect(user.store.tradeChartState.instance().intervalId == "5m")
            await user.letGo()
            #expect(user.store.tradeChartState.instance().intervalId == "15m")
            #expect(!pinned.isHeld && !pinned.lens.isHidden && pinned.lens.alphaValue == 1)

            // Releasing > 32 pt above returns home without changing interval.
            try await user.holdMouse(on: "15 minutes")
            await user.dragPointer(by: CGVector(dx: from5m.midX - to15m.midX, dy: -48))
            await user.letGo()
            #expect(user.store.tradeChartState.instance().intervalId == "15m")

            // Full Trade chart's Auto (ChartFitButton) mounts a live glass capsule when visible.
            let canvas = page.chartCanvasView
            let axis = canvas.currentLayout.priceAxisRect
            try await user.drag(.kind(ChartCanvasView.self).part(axis.midX / canvas.bounds.width, 0.3), by: CGVector(dx: 0, dy: 80))
            let fitButton = try #require(user.sight.views(of: ChartFitButton.self, in: canvas).first as? ChartFitButton)
            #expect(!fitButton.isHidden)
            #expect(glassBodies(in: fitButton).first?.isPlain == false)
            try await user.click("Auto")
            #expect(canvas.shownPart.prices == nil)
        }
    }

    @Test("Charts: glass set tabs, tinted value intervals, pull-downs, switch drag, small-tile glass plate and pop-out buttons")
    func chartsGlassControlsTilesAndPopout() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            let page = user.controller.chartsPageViewController
            #expect(await user.waits { !page.gridView.tileViews.isEmpty })

            // Five isolated 30 pt glass groups (`CHART-BAR.md` §4, `A186`): Sets, Range, Intervals, Tools compound, End compound.
            #expect(!page.setTabs.bar.isPlain && !page.setTabs.lens.isPlain)
            #expect(page.rangeButton.usesOwnGlass && glassBodies(in: page.rangeButton).first?.isPlain == false)
            #expect(!page.toolsGroupView.glassBody.isPlain)
            #expect(!page.endGroupView.glassBody.isPlain)
            #expect(!page.addButton.usesOwnGlass && page.addButton.theme.isOnGlass)
            #expect(!page.popOutButton.usesOwnGlass && page.popOutButton.theme.isOnGlass)

            // Interval segments use `.content` neutral grey glass lens (A152) matching KeelTabBar; > 32 pt cancels.
            #expect(page.intervalSegments.visualStyle == .content)
            #expect(!page.intervalSegments.glassBar.isPlain && !page.intervalSegments.lens.isPlain)
            #expect(!page.intervalSegments.lens.isHidden && page.intervalSegments.lens.alphaValue == 1)
            let intervalBefore = page.intervalSegments.selectedId
            let segRects = page.intervalSegments.cellRects()
            let segW = max(1, page.intervalSegments.bounds.width)
            let targetIdx = page.intervalSegments.segments.firstIndex { $0.id != intervalBefore } ?? 1
            let startIdx = page.intervalSegments.segments.firstIndex { $0.id == intervalBefore } ?? 0
            try await user.holdMouse(on: .view(page.intervalSegments).part(segRects[startIdx].midX / segW, 0.5))
            await user.dragPointer(by: CGVector(dx: segRects[targetIdx].midX - segRects[startIdx].midX, dy: 0))
            await user.letGo()
            #expect(page.intervalSegments.selectedId == page.intervalSegments.segments[targetIdx].id)
            // Dragging > 32 pt above cancels and keeps selection.
            let chosenNow = page.intervalSegments.selectedId
            try await user.holdMouse(on: .view(page.intervalSegments).part(segRects[targetIdx].midX / segW, 0.5))
            await user.dragPointer(by: CGVector(dx: segRects[startIdx].midX - segRects[targetIdx].midX, dy: -48))
            await user.letGo()
            #expect(page.intervalSegments.selectedId == chosenNow)

            // Sync, Arrange, and Unpin sit plain on-glass inside the shared `toolsGroupView` glass capsule (`A186`).
            #expect(page.syncButton.glass == .none && page.syncButton.theme.isOnGlass)
            #expect(page.arrangeButton.glass == .none && page.arrangeButton.theme.isOnGlass)
            #expect(page.unpinButton.glass == .none && page.unpinButton.theme.isOnGlass)

            // Dragging Lens switch across midpoint toggles Lens mode.
            let wasLens = user.store.chartsGridState.isLensEnabled
            let swWidth = max(1, page.lensSwitch.bounds.width)
            let startShare = (wasLens ? 28.0 : 8.0) / swWidth
            try await user.holdMouse(on: .view(page.lensSwitch).part(startShare, 0.5))
            await user.dragPointer(by: CGVector(dx: wasLens ? -22 : 22, dy: 0))
            await user.letGo()
            #expect(user.store.chartsGridState.isLensEnabled != wasLens)

            // Small tile (default 9-up grid) puts plain open/remove icon buttons on ONE shared glass plate.
            let smallTile = try #require(page.gridView.tileViews.first { !$0.showsCandles })
            try await user.hover(over: .view(smallTile).part(0.5, 0.5))
            #expect(!smallTile.actionGlassPlate.isHidden)
            #expect(!smallTile.actionGlassPlate.isPlain)
            #expect(smallTile.openButton.glass == .none && smallTile.openButton.theme.isOnGlass)
            #expect(smallTile.removeButton.glass == .none && smallTile.removeButton.theme.isOnGlass)

            // Clicking a set tab moves the set tabs lens; popped-out window Keep on Top and Back are regular glass.
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { page.gridView.tileViews.count == 4 })
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { !page.popOutWindows.isEmpty })
            let popoutWindow = try #require(page.popOutWindows.values.first)
            let popoutPane = try #require(page.popOutPanes.values.first)
            await user.turns(to: try #require(popoutWindow.window))
            #expect(popoutPane.keepOnTopButton.glass == .regular && glassBodies(in: popoutPane.keepOnTopButton).first?.isPlain == false)
            #expect(popoutPane.backButton.glass == .regular && glassBodies(in: popoutPane.backButton).first?.isPlain == false)
        }
    }

    @Test("Options and History: page bar buttons including text buttons use regular and tinted glass")
    func optionsAndHistoryGlassControls() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // Options page via Trade -> Options.
            try await user.chooses("View", "Trade")
            try await user.click(.named("Options", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))

            let chain = user.controller.tradePageViewController.optionChainViewController
            let buttons = findButtons(in: chain.view)
            let buyShares = try #require(buttons.first { $0.title == "Buy Shares" })
            let sellShares = try #require(buttons.first { $0.title == "Sell Shares" })
            let chainColumns = try #require(buttons.first { $0.title.hasPrefix("Columns") })
            // Buy Shares / Sell Shares are green and red tinted glass (`proto-size/options-{dark,light}.png`, `design/docs/LIQUID-GLASS-RULES.md`, section 0).
            #expect(buyShares.role == .buy && buyShares.glass == .tinted && glassBodies(in: buyShares).first?.isPlain == false)
            #expect(sellShares.role == .sell && sellShares.glass == .tinted && glassBodies(in: sellShares).first?.isPlain == false)
            #expect(chainColumns.glass == .regular && glassBodies(in: chainColumns).first?.isPlain == false)

            let review = chain.strategyBuilderView.reviewButton
            #expect(review.glass == .tinted)
            // Disabled Review has plain ground; after selecting a strategy template it becomes live tinted glass.
            #expect(!review.isEnabled && glassBodies(in: review).first?.isPlain == true)
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { review.isEnabled })
            #expect(glassBodies(in: review).first?.isPlain == false)

            // History page.
            try await user.chooses("View", "History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let history = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(history.importButton.glass == .regular)
            #expect(history.cardButton.glass == .regular)
            #expect(history.emptyButton.glass == .tinted)
            #expect(history.statementsButton.glass == .regular && glassBodies(in: history.statementsButton).first?.isPlain == false)

            // Clicking middle of glass Import Statement… opens the import sheet.
            try await user.click(.named("Import Statement\u{2026}", in: HistoryView.self))
            #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
        }
    }
}
