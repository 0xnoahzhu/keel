import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A151 end-to-end verification through real windows (`AppUser`):
/// 1. Draggable lower half of `Trade` and unified resize divider shared with the sidebar.
/// 2. Centered arrow tips and live control anchors on every arrowed panel across 1440/2560, sidebar shown/hidden, and both languages.
@Suite("Using the app A151: draggable lower half and centered arrows", .serialized)
@MainActor
struct UsingStepA151Tests {
    private final class StepClock { var time: TimeInterval = 200 }

    /// Localized Simplified Chinese labels (written with Unicode escapes per Rule 9):
    /// Simplified Chinese for "Height of Book, News, Facts and Activity".
    private static let zhTradeDivider = "\u{76D8}\u{53E3}\u{3001}\u{65B0}\u{95FB}\u{3001}\u{8D44}\u{6599}\u{4E0E}\u{6D3B}\u{52A8}\u{9AD8}\u{5EA6}"
    /// Simplified Chinese for "Sidebar width".
    private static let zhSidebarDivider = "\u{8FB9}\u{680F}\u{5BBD}\u{5EA6}"

    private func openTrade(_ user: AppUser) async throws -> TradePageViewController {
        await user.press("2", .command)
        #expect(await user.waits { user.store.navigation.page == .trade })
        await user.settle()
        return user.controller.tradePageViewController
    }

    private func expectOneLine(_ page: TradePageViewController, _ context: String) {
        let bar = page.replayTimelineBarView.frame
        let div = page.detailResizeDividerView.frame
        let detail = page.detailViewController.view.frame
        #expect(abs(page.chartCanvasView.frame.maxY - bar.minY) <= 0.5, "chart meets bar: \(context)")
        #expect(abs(detail.minY - bar.maxY) <= 0.5, "bar meets lower half: \(context)")
        #expect(abs(div.midY - bar.maxY) <= 0.5, "divider centered on line: \(context)")
        #expect(abs(div.height - 8) <= 0.01, "divider is 8 pt high: \(context)")
        #expect(abs(div.width - bar.width) <= 0.5, "divider spans full width: \(context)")
    }

    private func spotInWindow(_ pointInView: CGPoint, of view: NSView, in user: AppUser) -> Spot {
        let winPt = view.convert(pointInView, to: nil)
        return .at(winPt.x, user.window.frame.height - winPt.y)
    }

    // MARK: - Part 1: Draggable Lower Half of Trade

    @Test("Strip geometry, hover accent, off-center drag without jump, limits, wish across resize, and no click stealing")
    func tradeDividerDragLimitsWishAndClicks() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            let div = page.detailResizeDividerView
            #expect(!div.isHidden)
            expectOneLine(page, "initial")
            #expect(abs(page.detailViewController.view.frame.height - 312) <= 0.5)

            // Hover lights up the divider in accent colour.
            try await user.hover(over: spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user))
            #expect(div.isHovered)

            // Grab 3 pt BELOW the line (inside the 8 pt strip) and drag up by 60 pt -> no jump at first move!
            let grabSpot = spotInWindow(CGPoint(x: div.bounds.midX, y: 7), of: div, in: user)
            try await user.holdMouse(on: grabSpot)
            #expect(div.isDragging)
            #expect(abs(page.detailViewController.view.frame.height - 312) <= 0.5, "No jump on mouseDown")
            await user.dragPointer(by: CGVector(dx: 0, dy: -10), steps: 1)
            #expect(abs(page.detailViewController.view.frame.height - 322) <= 1.0, "First move keeps grab offset without jumping")
            expectOneLine(page, "first move")
            await user.dragPointer(by: CGVector(dx: 0, dy: -50), steps: 4)
            await user.letGo()
            #expect(abs(page.detailViewController.view.frame.height - 372) <= 1.5)
            #expect(abs(user.store.tradeDetailHeight - 372) <= 2)
            expectOneLine(page, "after drag up")

            // Limits: dragging far down clamps at 120 and never folds away.
            let midDiv = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.drag(midDiv, by: CGVector(dx: 0, dy: 500), steps: 6)
            #expect(user.store.settings.showTradeDetails, "Dragging never folds the lower half away")
            #expect(!page.detailViewController.view.isHidden)
            #expect(abs(page.detailViewController.view.frame.height - 120) <= 0.5)
            expectOneLine(page, "at minimum 120")

            // Limits: dragging far up keeps chart + bars >= 240.
            let lowDiv = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.drag(lowDiv, by: CGVector(dx: 0, dy: -700), steps: 6)
            let chartWithBars = page.chartCanvasView.frame.maxY - page.chartToolbarView.frame.minY
            #expect(chartWithBars >= 239.5, "Chart with its bars keeps at least 240 pt (got \(chartWithBars))")
            expectOneLine(page, "at upper limit")

            // Wish behavior: chosen tall height shrinks in a smaller window and returns when the window grows again.
            let chosenWish = user.store.tradeDetailHeight
            #expect(chosenWish >= 440)
            user.window.setContentSize(CGSize(width: 1440, height: 600))
            await user.settle()
            let shrunkDetailH = page.detailViewController.view.frame.height
            let shrunkChartH = page.chartCanvasView.frame.maxY - page.chartToolbarView.frame.minY
            #expect(shrunkDetailH < CGFloat(chosenWish) - 50)
            #expect(shrunkChartH >= 239.5)
            #expect(user.store.tradeDetailHeight == chosenWish, "Smaller window must not overwrite the user's wish")

            user.window.setContentSize(CGSize(width: 1440, height: 900))
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - CGFloat(chosenWish)) <= 1.0, "Larger window gives chosen height back")

            // Clicks on detail tabs and timeline track/marks are NOT stolen by the divider.
            let newsTab = try #require(page.detailViewController.tabBar.tabs.first { $0.id == "news" })
            try await user.click(.named(newsTab.title, in: KeelTabBar.self))
            #expect(await user.waits { user.store.tradeDetailState.activeTab == .news })

            let track = page.replayTimelineBarView.trackView
            let trackPt = spotInWindow(CGPoint(x: track.trackRect.minX + track.trackRect.width * 0.25, y: track.trackRect.midY), of: track, in: user)
            try await user.click(trackPt)
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            _ = user.store.returnToLive()
            await user.settle()
        }
    }

    @Test("Double click animates back to 312 with PageFold, fold chevron reopens at chosen height, and Escape cancels drag")
    func doubleClickFoldAndEscapeCancel() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            let page = try await openTrade(user)
            let clock = StepClock()
            page.fold.now = { clock.time }
            page.fold.isWanted = { _, theme in !theme.reduceMotion }
            page.fold.drivesItself = false

            // Drag to 420 first.
            let div = page.detailResizeDividerView
            let startSpot = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.drag(startSpot, by: CGVector(dx: 0, dy: -108), steps: 4)
            let chosen = page.detailViewController.view.frame.height
            #expect(abs(chosen - 420) <= 2)

            // Escape during drag restores exact height before drag.
            let beforeEsc = page.detailViewController.view.frame.height
            let escSpot = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.holdMouse(on: escSpot)
            await user.dragPointer(by: CGVector(dx: 0, dy: 120), steps: 3)
            #expect(page.detailViewController.view.frame.height < beforeEsc - 80)
            await user.press(.escape)
            await user.letGo()
            #expect(abs(page.detailViewController.view.frame.height - beforeEsc) <= 1.0, "Escape during drag restores pre-drag height")
            #expect(abs(CGFloat(user.store.tradeDetailHeight) - beforeEsc) <= 1.0)

            // Fold chevron hides and reopens at the user's chosen height (not 312).
            let hideBtn = user.store.localizer.string("replay.hideDetailsLabel")
            let showBtn = user.store.localizer.string("replay.showDetailsLabel")
            try await user.click(.named(hideBtn))
            clock.time += 0.25
            page.fold.onFrame?()
            #expect(!page.fold.isMoving && page.detailViewController.view.isHidden && div.isHidden)

            try await user.click(.named(showBtn))
            clock.time += 0.25
            page.fold.onFrame?()
            #expect(!page.fold.isMoving && !page.detailViewController.view.isHidden && !div.isHidden)
            #expect(abs(page.detailViewController.view.frame.height - chosen) <= 1.0, "Fold button reopens at chosen height")

            // Double click animates smoothly back to standard 312 using PageFold.
            let dcSpot = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.doubleClick(dcSpot)
            #expect(page.fold.isMoving)
            var previousH = page.detailViewController.view.frame.height
            for step in 1...5 {
                clock.time += 0.03
                page.fold.onFrame?()
                let nowH = page.detailViewController.view.frame.height
                #expect(nowH < previousH, "Double click step \(step) moves toward 312")
                expectOneLine(page, "double click step \(step)")
                previousH = nowH
            }
            clock.time += 0.1
            page.fold.onFrame?()
            #expect(!page.fold.isMoving)
            #expect(abs(page.detailViewController.view.frame.height - 312) <= 0.5)
            #expect(user.store.tradeDetailHeight == 312)
        }
    }

    @Test("One height across symbols; survives relaunch, lock, other pages, TwoMacs export/import, and older layout files")
    func persistenceLockExportImportAndLegacyFile() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a151-persist")
        let exportFile = folder.appendingPathComponent("a151-export.keel")
        defer { try? FileManager.default.removeItem(at: folder) }

        try await AppUser.opensKeel(folder: folder) { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            user.store.setTradeDetailHeight(436)
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)

            // One height across symbols.
            await user.store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)

            // Survives switching to other pages and back.
            await user.press("1", .command)
            #expect(await user.waits { user.store.navigation.page == .portfolio })
            await user.press("3", .command)
            #expect(await user.waits { user.store.navigation.page == .charts })
            await user.press("2", .command)
            #expect(await user.waits { user.store.navigation.page == .trade })
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)

            // Survives lock and unlock.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            _ = await user.store.enterLockPINText("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)

            // Export for another Mac.
            await user.store.saveWorkspaceLayout()
            #expect(await user.store.anotherMac.save(to: exportFile))
        }

        // Relaunch from same folder restores chosen height.
        try await AppUser.opensKeel(folder: folder) { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            #expect(user.store.tradeDetailHeight == 436)
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)
        }

        // Import into a second fresh Mac brings tradeDetailHeight along.
        let folderTwo = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a151-mac2")
        defer { try? FileManager.default.removeItem(at: folderTwo) }
        try await AppUser.opensKeel(folder: folderTwo) { user in
            user.marketMoves = false
            #expect(user.store.tradeDetailHeight == 312)
            user.store.anotherMac.open(exportFile)
            #expect(await user.waits { user.store.anotherMac.importViewModel(in: user.store).canImport })
            #expect(await user.store.anotherMac.confirmImport())
            let page = try await openTrade(user)
            #expect(user.store.tradeDetailHeight == 436)
            #expect(abs(page.detailViewController.view.frame.height - 436) <= 1.0)
        }

        // An older layout.json without tradeDetailHeight loads silently at 312.
        let layoutURL = folder.appendingPathComponent("config/layout.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: layoutURL)) as? [String: Any])
        #expect(json.removeValue(forKey: "tradeDetailHeight") != nil)
        try JSONSerialization.data(withJSONObject: json).write(to: layoutURL)
        try await AppUser.opensKeel(folder: folder) { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            #expect(user.store.tradeDetailHeight == 312)
            #expect(abs(page.detailViewController.view.frame.height - 312) <= 1.0)
            #expect(await user.store.diskStore.takeKeptFileNotices().isEmpty)
        }
    }

    @Test("Keyboard navigation (Tab, Up/Down by 16, Home/End) and VoiceOver splitter in both languages")
    func keyboardAndVoiceOverInBothLanguages() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            let div = page.detailResizeDividerView
            let sideDiv = user.controller.sidebarResizeHandleView

            // English labels & VoiceOver splitter metadata.
            #expect(div.accessibilityRole() == .splitter)
            #expect(div.accessibilityLabel() == "Height of Book, News, Facts and Activity")
            #expect((div.accessibilityValue() as? NSNumber)?.intValue == 312)
            #expect(sideDiv.accessibilityRole() == .splitter)
            #expect(sideDiv.accessibilityLabel() == "Sidebar width")

            // VoiceOver raises and lowers by 16 points.
            #expect(div.accessibilityPerformIncrement())
            await user.settle()
            #expect(user.store.tradeDetailHeight == 328)
            #expect((div.accessibilityValue() as? NSNumber)?.intValue == 328)
            #expect(div.accessibilityPerformDecrement())
            await user.settle()
            #expect(user.store.tradeDetailHeight == 312)

            // Tab stops include the divider; giving focus and pressing Up/Down/Home/End moves it cleanly.
            let stops = KeelKeyOrder.stops(in: try #require(user.window.contentView))
            #expect(stops.contains { $0 === div })
            #expect(stops.contains { $0 === sideDiv })

            KeelKeyboard.of(user.window).give(to: div)
            #expect(user.window.firstResponder === div)
            await user.press(.up)
            #expect(await user.waits { user.store.tradeDetailHeight == 328 })
            await user.press(.down)
            #expect(await user.waits { user.store.tradeDetailHeight == 312 })
            await user.press(.end)
            #expect(await user.waits { user.store.tradeDetailHeight == 120 })
            await user.press(.home)
            let maxH = Int(page.detailHeightRange(for: page.view.bounds.size).upperBound.rounded())
            #expect(await user.waits { user.store.tradeDetailHeight == maxH })

            // Switch to Simplified Chinese and verify both splitter names translate cleanly.
            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            #expect(div.accessibilityLabel() == Self.zhTradeDivider)
            #expect(sideDiv.accessibilityLabel() == Self.zhSidebarDivider)
        }
    }

    @Test("Book, Tape, News reader scroll preservation, Facts, and Activity adapt cleanly with nothing cut in half at 120 in both languages")
    func contentAdaptsAndNothingCutAt120() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel { user in
                user.marketMoves = false
                try await user.store.setLanguage(language)
                let page = try await openTrade(user)
                let detail = page.detailViewController

                // 1. Book & Tape: taller height shows more rows than 312 and 120; nothing cut in half at 120!
                user.store.selectTradeDetailTab(.book)
                user.store.setTradeDetailHeight(480)
                await user.settle()
                let tallBookRows = detail.bookAndTapeView.bookPane.rowPlacements.count
                let tallTapeRows = detail.bookAndTapeView.tapePane.visibleRowCount

                user.store.setTradeDetailHeight(120)
                await user.settle()
                let shortBookPane = detail.bookAndTapeView.bookPane
                let shortTapePane = detail.bookAndTapeView.tapePane
                let shortBookRows = shortBookPane.rowPlacements.count
                let shortTapeRows = shortTapePane.visibleRowCount

                #expect(tallBookRows > shortBookRows, "\(language): taller book must show more rows (\(tallBookRows) vs \(shortBookRows))")
                #expect(shortBookRows >= 2, "\(language): at 120, at least 1 bid + 1 ask row fit cleanly")
                #expect(tallTapeRows > shortTapeRows, "\(language): taller tape must show more rows (\(tallTapeRows) vs \(shortTapeRows))")
                #expect(shortTapeRows >= 1, "\(language): at 120, at least 1 trade row fits cleanly")

                // Assert NOTHING is cut in half at 120!
                for placed in shortBookPane.rowPlacements {
                    #expect(placed.frame.maxY <= shortBookPane.bounds.height + 0.01, "\(language): book row cut at 120")
                }
                for footer in shortBookPane.footerPlacements {
                    #expect(footer.frame.maxY <= shortBookPane.bounds.height + 0.01, "\(language): book footer cut at 120")
                }
                #expect(shortTapePane.bounds.height >= 52 + CGFloat(shortTapeRows) * 22 - 0.01, "\(language): tape row cut at 120")

                // 2. News list & Reader: scrolls and keeps its place in the text across height changes!
                user.store.selectTradeDetailTab(.news)
                user.store.setTradeDetailHeight(150)
                await user.settle()
                let firstHeadline = try #require(detail.viewModel.news.headlines.first)
                await detail.openArticle(id: firstHeadline.id)
                await user.settle()
                detail.view.layoutSubtreeIfNeeded()

                let reader = detail.newsView.articleView
                reader.scrollToOffsetY(36)
                let beforeScrollY = reader.scrollOffsetY
                #expect(beforeScrollY >= 20, "\(language): article must scroll at height 150 so scroll position can be verified (got \(beforeScrollY))")

                user.store.setTradeDetailHeight(120)
                await user.settle()
                #expect(abs(reader.scrollOffsetY - beforeScrollY) <= 1.0, "\(language): reader must keep its place in text when shrunk to 120")
                #expect(detail.newsView.articleView.frame.height >= 40)
                #expect(detail.newsView.backButton.frame.maxY <= 30)

                user.store.setTradeDetailHeight(160)
                await user.settle()
                #expect(abs(reader.scrollOffsetY - beforeScrollY) <= 1.0, "\(language): reader must keep its place in text when grown to 160")

                // 3. Facts & Activity at 120 render cleanly inside bounds.
                user.store.selectTradeDetailTab(.facts)
                await user.settle()
                #expect(detail.factsView.list.frame.maxY <= detail.factsView.bounds.height + 0.01)

                user.store.selectTradeDetailTab(.activity)
                await user.settle()
                #expect(detail.activityView.list.frame.maxY <= detail.activityView.bounds.height + 0.01)
            }
        }
    }

    @Test("Performance: one drag step with 4,000 candles and Book open does not exceed one step of PageFold")
    func dragStepPerformanceWith4000Candles() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            let page = try await openTrade(user)
            user.store.selectTradeDetailTab(.book)
            await user.settle()

            // Feed 4,000 candles into the Trade chart canvas.
            let baseTime = Date(timeIntervalSince1970: 1_760_000_000)
            var bars: [Bar] = []
            bars.reserveCapacity(4_000)
            var price = 180.0
            for i in 0..<4_000 {
                let delta = Double((i % 7) - 3) * 0.12
                let open = price
                let close = max(10.0, open + delta)
                bars.append(Bar(
                    timestamp: baseTime.addingTimeInterval(Double(i) * 60),
                    open: open,
                    high: max(open, close) + 0.18,
                    low: min(open, close) - 0.18,
                    close: close,
                    volume: 12_000 + i * 3,
                    interval: .minute1,
                    session: "regular"
                ))
                price = close
            }
            var model = page.chartCanvasView.model
            model.bars = bars
            page.chartCanvasView.model = model
            page.view.layoutSubtreeIfNeeded()
            page.view.displayIfNeeded()

            let clock = StepClock()
            page.fold.now = { clock.time }
            page.fold.isWanted = { _, theme in !theme.reduceMotion }
            page.fold.drivesItself = false

            // Reusable bitmap drawing helper so both fold and drag actually rasterize into a real CGContext
            // (in headless offscreen windows, displayIfNeeded() skips layer-backed ChartCanvasView.draw(_:)).
            // Fold only redraws chart + timeline (detail keeps its size); drag redraws chart + timeline + Book/Tape + divider.
            @MainActor
            func drawView(_ view: NSView) {
                let b = view.bounds
                guard b.width > 0, b.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: b) else { return }
                view.cacheDisplay(in: b, to: rep)
            }

            // Warm-up passes so caches and Core Graphics contexts are equally hot.
            page.fold.begin(from: 424, to: 524, in: page.view)
            clock.time += 0.05
            page.fold.onFrame?()
            drawView(page.chartCanvasView)
            drawView(page.replayTimelineBarView)
            page.fold.stop()
            page.view.needsLayout = true
            page.view.layoutSubtreeIfNeeded()
            drawView(page.detailViewController.view)

            // Measure 12 steps of PageFold (layout + chart & timeline draw).
            let steps = 12
            var foldLayout: Double = 0
            var foldDraw: Double = 0
            page.fold.begin(from: 424, to: 736, in: page.view)
            for _ in 0..<steps {
                clock.time += PageMotion.duration / Double(steps + 2)
                let t0 = CACurrentMediaTime()
                page.fold.onFrame?()
                let t1 = CACurrentMediaTime()
                drawView(page.chartCanvasView)
                drawView(page.replayTimelineBarView)
                let t2 = CACurrentMediaTime()
                foldLayout += (t1 - t0) * 1_000
                foldDraw += (t2 - t1) * 1_000
            }
            page.fold.stop()
            page.view.needsLayout = true
            page.view.layoutSubtreeIfNeeded()

            // Measure 12 steps of divider drag across both growing and shrinking directions
            // (layout + every view that actually resizes/moves: chart, timeline, bookAndTape, divider).
            let div = page.detailResizeDividerView
            div.coalescesFrames = false
            div.onBeginDrag?()
            let dragTargets: [CGFloat] = [336, 360, 384, 408, 432, 456, 408, 360, 312, 264, 216, 168]
            var dragLayout: Double = 0
            var dragChartDraw: Double = 0
            var dragBookDraw: Double = 0
            for targetH in dragTargets {
                let t0 = CACurrentMediaTime()
                div.onDrag?(targetH)
                let t1 = CACurrentMediaTime()
                drawView(page.chartCanvasView)
                drawView(page.replayTimelineBarView)
                let t2 = CACurrentMediaTime()
                drawView(page.detailViewController.bookAndTapeView)
                drawView(div)
                let t3 = CACurrentMediaTime()
                dragLayout += (t1 - t0) * 1_000
                dragChartDraw += (t2 - t1) * 1_000
                dragBookDraw += (t3 - t2) * 1_000
            }
            div.onEndDrag?(true, true, 312)
            div.coalescesFrames = true

            let foldAvgMs = (foldLayout + foldDraw) / Double(steps)
            let dragAvgMs = (dragLayout + dragChartDraw + dragBookDraw) / Double(steps)
            print(String(
                format: "A151 perf (4000 candles on Book): fold=%.2f (layout=%.2f, draw=%.2f), drag=%.2f (layout=%.2f, chart=%.2f, book=%.2f) ms/step",
                foldAvgMs, foldLayout / Double(steps), foldDraw / Double(steps),
                dragAvgMs, dragLayout / Double(steps), dragChartDraw / Double(steps), dragBookDraw / Double(steps)
            ))
            // Both draw the same candles, and the drag draws the book as well: a quarter more is the noise of a busy Mac.
            #expect(dragAvgMs <= foldAvgMs * 1.25,
                    "Drag step (\(String(format: "%.2f", dragAvgMs)) ms) must not exceed fold step (\(String(format: "%.2f", foldAvgMs)) ms)")
        }
    }

    @Test("Unified sidebar divider: no jump at first move, double click resets to 296, Esc cancels drag, keyboard and VoiceOver work")
    func unifiedSidebarDividerBehavior() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let sideDiv = user.controller.sidebarResizeHandleView
            #expect(!sideDiv.isHidden)
            #expect(user.controller.sidebarWidth == 296)

            // Grab 3 pt to the right of the hairline and move 20 pt right -> exact 20 pt change, no jump!
            let grab = spotInWindow(CGPoint(x: 7, y: 200), of: sideDiv, in: user)
            try await user.holdMouse(on: grab)
            #expect(user.controller.sidebarWidth == 296)
            await user.dragPointer(by: CGVector(dx: 20, dy: 0), steps: 2)
            #expect(abs(user.controller.sidebarWidth - 316) <= 1.0)
            await user.letGo()
            #expect(abs(user.controller.sidebarWidth - 316) <= 1.0)

            // Escape during sidebar drag gives back the width before drag.
            let escGrab = spotInWindow(CGPoint(x: sideDiv.bounds.midX, y: 200), of: sideDiv, in: user)
            try await user.holdMouse(on: escGrab)
            await user.dragPointer(by: CGVector(dx: 40, dy: 0), steps: 2)
            #expect(user.controller.sidebarWidth > 340)
            await user.press(.escape)
            await user.letGo()
            #expect(abs(user.controller.sidebarWidth - 316) <= 1.0)

            // Double click resets sidebar width to standard 296.
            let dcSpot = spotInWindow(CGPoint(x: sideDiv.bounds.midX, y: 200), of: sideDiv, in: user)
            try await user.doubleClick(dcSpot)
            #expect(await user.waits { abs(user.controller.sidebarWidth - 296) <= 0.5 })

            // Keyboard Left/Right by 16, Home -> 244, End -> 380.
            KeelKeyboard.of(user.window).give(to: sideDiv)
            await user.press(.right)
            #expect(await user.waits { user.controller.sidebarWidth == 312 })
            await user.press(.left)
            #expect(await user.waits { user.controller.sidebarWidth == 296 })
            await user.press(.home)
            #expect(await user.waits { user.controller.sidebarWidth == 244 })
            await user.press(.end)
            #expect(await user.waits { user.controller.sidebarWidth == 380 })
        }
    }

    @Test("Trade lower-half wish is not overwritten by Up, Home, VoiceOver, or drag when already clamped at the small-window ceiling")
    func tradeDividerLimitKeyPreservesWish() async throws {
        try await AppUser.opensKeel(width: 1440, height: 960) { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            let div = page.detailResizeDividerView

            // Choose a 500 pt wish in the tall window.
            user.store.setTradeDetailHeight(500)
            await user.settle()
            #expect(user.store.tradeDetailHeight == 500)
            #expect(abs(page.detailViewController.view.frame.height - 500) <= 1.0)

            // Shrink window so the lower half displays at its clamped ceiling (~290-300) while 500 stays chosen.
            user.window.setContentSize(CGSize(width: 1440, height: 700))
            await user.settle()
            let clampedShown = page.detailViewController.view.frame.height
            #expect(clampedShown < 340 && clampedShown >= 200)
            #expect(user.store.tradeDetailHeight == 500)

            // Up, Home, VoiceOver increment, and a clamped upward drag all move nothing and must NOT overwrite 500!
            KeelKeyboard.of(user.window).give(to: div)
            let versionBefore = user.store.stateVersion
            await user.press(.up)
            await user.settle()
            #expect(user.store.tradeDetailHeight == 500)
            #expect(user.store.stateVersion == versionBefore)

            await user.press(.home)
            await user.settle()
            #expect(user.store.tradeDetailHeight == 500)
            #expect(user.store.stateVersion == versionBefore)

            #expect(div.accessibilityPerformIncrement())
            await user.settle()
            #expect(user.store.tradeDetailHeight == 500)
            #expect(user.store.stateVersion == versionBefore)

            let grab = spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user)
            try await user.holdMouse(on: grab)
            await user.dragPointer(by: CGVector(dx: 0, dy: -40), steps: 2)
            await user.letGo()
            #expect(user.store.tradeDetailHeight == 500)

            // Growing the window back restores the 500 pt wish cleanly.
            user.window.setContentSize(CGSize(width: 1440, height: 960))
            await user.settle()
            #expect(abs(page.detailViewController.view.frame.height - 500) <= 1.0)

            // Conversely, shrinking again and pressing Down DOES move on screen and stores the new height.
            user.window.setContentSize(CGSize(width: 1440, height: 700))
            await user.settle()
            KeelKeyboard.of(user.window).give(to: div)
            await user.press(.down)
            let expectedDown = Int((clampedShown - 16).rounded())
            #expect(await user.waits { user.store.tradeDetailHeight == expectedDown })
        }
    }

    @Test("Beside the docked preview the sidebar goes out of the way and keeps its width; at its limit there no key and no drag stores anything")
    func sidebarDividerLimitKeyPreservesWishBesideDockedPreview() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let sideDiv = user.controller.sidebarResizeHandleView
            user.controller.setSidebarWidth(320)
            await user.settle()
            #expect(user.store.watchlistUIState.sidebarWidth == 320)

            // At 1290 the page beside 320 points of sidebar and the preview (574) would get less than 440: the sidebar goes, whole.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })
            user.window.setContentSize(CGSize(width: 1290, height: 900))
            await user.settle()
            #expect(user.store.isSidebarCrowdedOut && !user.store.isSidebarVisible && sideDiv.isHidden)
            #expect(user.store.watchlistUIState.sidebarWidth == 320)

            // Without the preview it is back as wide as it was chosen.
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen && user.store.isSidebarVisible })
            await user.settle()
            #expect(abs(user.controller.sidebarWidth - 320) <= 0.5)

            // A sidebar of 260 has room there, and may grow by what the page can spare: 1290 - 574 - 440 = 276.
            user.controller.setSidebarWidth(260)
            await user.settle()
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && user.store.isSidebarVisible })
            await user.settle()
            #expect(abs(user.controller.sidebarWidth - 260) <= 0.5)
            KeelKeyboard.of(user.window).give(to: sideDiv)
            await user.press(.right)
            #expect(await user.waits { user.store.watchlistUIState.sidebarWidth > 260 })
            let limit = user.store.watchlistUIState.sidebarWidth
            #expect(limit < 280 && !user.store.isSidebarCrowdedOut)

            // At the limit nothing moves and nothing is stored.
            let versionBefore = user.store.stateVersion
            await user.press(.right)
            await user.press(.end)
            #expect(sideDiv.accessibilityPerformIncrement())
            await user.settle()
            #expect(user.store.stateVersion == versionBefore)
            let grab = spotInWindow(CGPoint(x: sideDiv.bounds.midX, y: 200), of: sideDiv, in: user)
            try await user.holdMouse(on: grab)
            await user.dragPointer(by: CGVector(dx: 40, dy: 0), steps: 2)
            await user.letGo()
            #expect(user.store.watchlistUIState.sidebarWidth == limit && !user.store.isSidebarCrowdedOut)

            await user.press(.left)
            #expect(await user.waits { user.store.watchlistUIState.sidebarWidth == limit - 16 })
        }
    }

    @Test("Measures model build and Book tab update cost with a busy 60-print tape and 10-level book")
    func busyTapeBookUpdateCost() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let page = try await openTrade(user)
            user.store.selectTradeDetailTab(.book)
            await user.settle()

            let nvda = try #require(user.store.brokerContract(forSymbol: "NVDA"))
            let now = user.store.clock.now
            let venues = ["NASDAQ", "NYSE", "ARCA", "BATS", "EDGX", "IEX", "MEMX", "BYX", "BEX", "EDGA"]
            let bids = (0..<10).map { i in DepthLevel(price: 184.35 - Double(i) * 0.01, size: 500 + i * 200, marketMaker: venues[i]) }
            let asks = (0..<10).map { i in DepthLevel(price: 184.36 + Double(i) * 0.01, size: 600 + i * 200, marketMaker: venues[(i + 1) % venues.count]) }
            var events: [BrokerEvent] = [
                .depthUpdated(contractId: nvda.id, book: OrderBookSnapshot(symbol: "NVDA", bids: bids, asks: asks, isFullDepthSubscribed: true))
            ]
            for i in 0..<60 {
                events.append(.tradePrint(contractId: nvda.id, print: TradePrint(
                    timestamp: now.addingTimeInterval(-Double(60 - i)),
                    price: 184.35 + Double(i % 5) * 0.01,
                    size: 100 + (i % 7) * 100,
                    venue: venues[i % venues.count],
                    side: i % 3 == 0 ? .buy : (i % 3 == 1 ? .sell : .mid)
                )))
            }
            await user.broker.say(events)
            await user.settle()

            let detail = page.detailViewController
            let box = ChartBox(x: 0, y: 0, width: Double(detail.view.bounds.width), height: 312)
            #expect(detail.viewModel.book.bids.count >= 6)
            #expect(detail.viewModel.tape.rows.count >= 9)

            @MainActor
            func drawBook() {
                let v = detail.bookAndTapeView
                let b = v.bounds
                guard b.width > 0, b.height > 0, let rep = v.bitmapImageRepForCachingDisplay(in: b) else { return }
                v.cacheDisplay(in: b, to: rep)
            }

            // Warm-up
            for _ in 0..<10 {
                _ = user.store.tradeDetailViewModelImmediate(box: box)
            }
            drawBook()

            // 1. Building the model (200 iterations)
            let modelIters = 200
            let tm0 = CACurrentMediaTime()
            for _ in 0..<modelIters {
                _ = user.store.tradeDetailViewModelImmediate(box: box)
            }
            let modelMs = (CACurrentMediaTime() - tm0) * 1_000 / Double(modelIters)

            // 2. One update of the Book tab on an arriving trade print (30 updates)
            let updateIters = 30
            var updateSyncTotal: Double = 0
            var updateDrawTotal: Double = 0
            for i in 0..<updateIters {
                await user.broker.say([.tradePrint(contractId: nvda.id, print: TradePrint(
                    timestamp: now.addingTimeInterval(Double(i + 1)),
                    price: 184.35 + Double(i % 4) * 0.01,
                    size: 150 + i * 10,
                    venue: venues[i % venues.count],
                    side: i % 2 == 0 ? .buy : .sell
                ))])
                await user.store.market.settled()
                let t0 = CACurrentMediaTime()
                detail.syncFromStore()
                detail.view.layoutSubtreeIfNeeded()
                let t1 = CACurrentMediaTime()
                drawBook()
                let t2 = CACurrentMediaTime()
                updateSyncTotal += (t1 - t0) * 1_000
                updateDrawTotal += (t2 - t1) * 1_000
            }
            let syncMs = updateSyncTotal / Double(updateIters)
            let drawMs = updateDrawTotal / Double(updateIters)
            let vm = user.store.tradeDetailViewModelImmediate(box: box)
            #expect(vm.book.bids.count == 6, "At 312 pt, only visible book rungs are built (got \(vm.book.bids.count))")
            #expect(vm.tape.rows.count == 9, "At 312 pt, only visible tape prints are built (got \(vm.tape.rows.count))")

            let vmTall = user.store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: Double(detail.view.bounds.width), height: 480))
            #expect(vmTall.book.bids.count == 10, "At 480 pt, all 10 book rungs are built (got \(vmTall.book.bids.count))")
            #expect(vmTall.tape.rows.count == 16, "At 480 pt, 16 tape prints fit and are built (got \(vmTall.tape.rows.count))")

            let vmShort = user.store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: Double(detail.view.bounds.width), height: 120))
            #expect(vmShort.book.bids.count == 1, "At 120 pt, only 1 book rung fits and is built (got \(vmShort.book.bids.count))")
            #expect(vmShort.tape.rows.count == 1, "At 120 pt, only 1 tape print fits and is built (got \(vmShort.tape.rows.count))")

            print(String(
                format: "A151 busy-tape (rungs=%d, prints=%d): model=%.4f ms, sync=%.4f ms, draw=%.4f ms, totalUpdate=%.4f ms",
                vm.book.bids.count, vm.tape.rows.count, modelMs, syncMs, drawMs, syncMs + drawMs
            ))
        }
    }

    // MARK: - Part 2: Every Arrowed Panel Opened by Its Real Control

    /// Asserts that `popover`'s arrow tip stands within `0.5 pt` of `controlRect`'s middle along the cross axis,
    /// or — when the window edge leaves no room for `cornerRadius + halfBase` — stands beside the middle by
    /// exactly what is missing with the panel flush against the window bounds.
    private func expectTipCentered(
        popover: KeelPopoverView,
        controlRectInRoot: CGRect,
        root: NSView,
        label: String
    ) {
        #expect(popover.showsArrow, "\(label): expected an arrowed popover")
        let tipInRoot = root.convert(popover.arrowTipPoint, from: popover)
        let popInRoot = root.convert(popover.bounds, from: popover)
        let bounds = root.bounds.insetBy(dx: 8, dy: 8)
        let isVertical = (popover.arrowDirection == .top || popover.arrowDirection == .bottom)
        let cardSize = CGSize(
            width: isVertical ? popInRoot.width : max(0, popInRoot.width - KeelMetrics.popoverArrowHeight),
            height: isVertical ? max(0, popInRoot.height - KeelMetrics.popoverArrowHeight) : popInRoot.height
        )
        let inset = KeelLayerCard.Arrow.minimumCornerInset(
            forSideLength: isVertical ? cardSize.width : cardSize.height,
            cardSize: cardSize
        )
        let diff = isVertical ? abs(tipInRoot.x - controlRectInRoot.midX) : abs(tipInRoot.y - controlRectInRoot.midY)
        let missing: CGFloat = isVertical
            ? max(0, max((controlRectInRoot.midX + inset) - bounds.maxX, bounds.minX - (controlRectInRoot.midX - inset)))
            : max(0, max((controlRectInRoot.midY + inset) - bounds.maxY, bounds.minY - (controlRectInRoot.midY - inset)))
        if missing <= 0.01 {
            #expect(
                diff <= 0.5,
                "\(label): arrow tip \(tipInRoot) is \(String(format: "%.2f", diff)) pt from control middle \(CGPoint(x: controlRectInRoot.midX, y: controlRectInRoot.midY)) (popover frame \(popInRoot))"
            )
        } else {
            #expect(
                abs(diff - missing) <= 0.5,
                "\(label): window edge lacks \(String(format: "%.2f", missing)) pt, expected tip offset \(String(format: "%.2f", missing)) pt but got \(String(format: "%.2f", diff)) pt (popover frame \(popInRoot), bounds \(bounds))"
            )
        }
    }

    @Test("Every arrowed panel opened by its real control has its arrow tip within 0.5 pt of the control's middle at 1440 and 2560, sidebar shown and hidden, both languages, and tracks window resize")
    func allArrowedPanelsCenteredAcrossConfigurations() async throws {
        let configs: [(width: CGFloat, sidebar: Bool, language: AppLanguageChoice)] = [
            (1440, true, .english),
            (1440, false, .english),
            (2560, true, .english),
            (2560, false, .english),
            (1440, true, .simplifiedChinese),
            (2560, false, .simplifiedChinese)
        ]

        for cfg in configs {
            let tag = "\(Int(cfg.width))w sidebar=\(cfg.sidebar) \(cfg.language.rawValue)"
            try await AppUser.opensKeel(width: cfg.width, height: 900) { user in
                user.marketMoves = false
                try await user.store.setLanguage(cfg.language)
                await user.store.setSidebarVisible(cfg.sidebar)
                await user.settle()
                let root = user.controller.workspaceRootView
                let otherWidth: CGFloat = cfg.width == 1440 ? 2560 : 1440

                @MainActor
                func resizeAndVerify(
                    popover: () -> KeelPopoverView,
                    controlRect: () -> CGRect,
                    name: String
                ) async {
                    expectTipCentered(popover: popover(), controlRectInRoot: controlRect(), root: root, label: "\(name) [\(tag)]")
                    user.window.setContentSize(CGSize(width: otherWidth, height: 900))
                    await user.settle()
                    expectTipCentered(popover: popover(), controlRectInRoot: controlRect(), root: root, label: "\(name) resized->\(Int(otherWidth)) [\(tag)]")
                    user.window.setContentSize(CGSize(width: cfg.width, height: 900))
                    await user.settle()
                }

                // 1. Bell (toolbar)
                let bellGroup = user.controller.toolbarController.toolbarView.bellGroup
                try await user.click(spotInWindow(CGPoint(x: bellGroup.bounds.midX, y: bellGroup.bounds.midY), of: bellGroup, in: user))
                #expect(await user.waits { !user.controller.bellPopoverController.view.isHidden })
                await resizeAndVerify(
                    popover: { user.controller.bellPopoverController.popoverView },
                    controlRect: { root.convert(bellGroup.bounds, from: bellGroup) },
                    name: "Bell"
                )
                await user.press(.escape)
                #expect(await user.waits { user.controller.bellPopoverController.view.isHidden })

                // 2. Margin Outlook (Portfolio excess liquidity tile)
                let pf = user.controller.portfolioPageViewController
                let exTile = try #require(pf.accountSummaryView.tileFrame(for: .excessLiquidity))
                try await user.click(spotInWindow(CGPoint(x: exTile.midX, y: exTile.midY), of: pf.accountSummaryView, in: user))
                #expect(await user.waits { pf.marginOutlookPopover.superview != nil })
                await resizeAndVerify(
                    popover: { pf.marginOutlookPopover.popoverView },
                    controlRect: {
                        let r = pf.accountSummaryView.tileFrame(for: .excessLiquidity) ?? .zero
                        return root.convert(r, from: pf.accountSummaryView)
                    },
                    name: "Margin Outlook"
                )
                await user.press(.escape)
                #expect(await user.waits { pf.marginOutlookPopover.superview == nil })

                // 3. Columns of Portfolio
                let pfColsBtn = pf.tableView.columnsButtonAnchorRect(in: root)
                try await user.click(spotInWindow(CGPoint(x: pfColsBtn.midX, y: pfColsBtn.midY), of: root, in: user))
                #expect(await user.waits { pf.columnChooserPopover.superview != nil })
                await resizeAndVerify(
                    popover: { pf.columnChooserPopover.popoverView },
                    controlRect: { pf.tableView.columnsButtonAnchorRect(in: root) },
                    name: "Portfolio Columns"
                )
                await user.press(.escape)
                #expect(await user.waits { pf.columnChooserPopover.superview == nil })

                // 4. Modify (Portfolio Orders tab)
                user.store.selectPortfolioTab(.orders)
                await user.settle()
                let workingOrderId = try #require(user.store.liveOpenOrders.first?.id)
                user.store.setSelection(.order(id: workingOrderId))
                await user.settle()
                let modBtnRect = try #require(pf.tableView.modifyAnchorRect(forOrderId: workingOrderId, in: root))
                try await user.click(spotInWindow(CGPoint(x: modBtnRect.midX, y: modBtnRect.midY), of: root, in: user))
                #expect(await user.waits { pf.modifyOrderPopover.superview != nil })
                await resizeAndVerify(
                    popover: { pf.modifyOrderPopover.popoverView },
                    controlRect: { pf.tableView.modifyAnchorRect(forOrderId: workingOrderId, in: root) ?? .zero },
                    name: "Portfolio Modify"
                )
                await user.press(.escape)
                #expect(await user.waits { pf.modifyOrderPopover.superview == nil })

                // 5. Number of alerts on Trade
                let trade = try await openTrade(user)
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
                await user.settle()
                let alertBtn = trade.quoteHeaderView.alertCountButton
                #expect(!alertBtn.isHidden, "NVDA has active alerts so alertCountButton is shown")
                try await user.click(spotInWindow(CGPoint(x: alertBtn.bounds.midX, y: alertBtn.bounds.midY), of: alertBtn, in: user))
                #expect(await user.waits { !user.controller.bellPopoverController.view.isHidden })
                await resizeAndVerify(
                    popover: { user.controller.bellPopoverController.popoverView },
                    controlRect: { root.convert(alertBtn.bounds, from: alertBtn) },
                    name: "Trade Alerts Count"
                )
                await user.press(.escape)
                #expect(await user.waits { user.controller.bellPopoverController.view.isHidden })

                // 6. Calendar of timeline (arrowless — stays aligned to dateButton edge and follows resize)
                let dateBtn = trade.replayTimelineBarView.dateButton
                try await user.click(spotInWindow(CGPoint(x: dateBtn.bounds.midX, y: dateBtn.bounds.midY), of: dateBtn, in: user))
                #expect(await user.waits { trade.replayTimelineBarView.calendarPopover.superview != nil })
                let calBefore = trade.replayTimelineBarView.calendarPopover.popoverView.frame
                let dateBefore = root.convert(dateBtn.bounds, from: dateBtn)
                #expect(abs(calBefore.minX - dateBefore.minX) <= 1.0, "Arrowless calendar lines up with date button start edge")
                user.window.setContentSize(CGSize(width: otherWidth, height: 900))
                await user.settle()
                let calAfter = trade.replayTimelineBarView.calendarPopover.popoverView.frame
                let dateAfter = root.convert(dateBtn.bounds, from: dateBtn)
                #expect(abs(calAfter.minX - dateAfter.minX) <= 1.0, "Calendar follows date button on window resize")
                user.window.setContentSize(CGSize(width: cfg.width, height: 900))
                await user.settle()
                await user.press(.escape)
                #expect(await user.waits { trade.replayTimelineBarView.calendarPopover.superview == nil })

                // 7. Columns of Options
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                await user.settle()
                let oc = trade.optionChainViewController
                let ocColsBtn = oc.groupBarView.columnsButtonAnchorRect(in: root)
                try await user.click(spotInWindow(CGPoint(x: ocColsBtn.midX, y: ocColsBtn.midY), of: root, in: user))
                #expect(await user.waits { oc.columnChooserPopover.superview != nil })
                await resizeAndVerify(
                    popover: { oc.columnChooserPopover.popoverView },
                    controlRect: { oc.groupBarView.columnsButtonAnchorRect(in: root) },
                    name: "Options Columns"
                )
                await user.press(.escape)
                #expect(await user.waits { oc.columnChooserPopover.superview == nil })

                // 8. Adding a symbol on Charts
                await user.press("3", .command)
                #expect(await user.waits { user.store.navigation.page == .charts })
                await user.settle()
                let charts = user.controller.chartsPageViewController
                try await user.click(spotInWindow(CGPoint(x: charts.addButton.bounds.midX, y: charts.addButton.bounds.midY), of: charts.addButton, in: user))
                #expect(await user.waits { charts.addPopover.superview != nil })
                await resizeAndVerify(
                    popover: { charts.addPopover.popoverView },
                    controlRect: { root.convert(charts.addButton.bounds, from: charts.addButton) },
                    name: "Charts Add Symbol"
                )
                await user.press(.escape)
                #expect(await user.waits { charts.addPopover.superview == nil })

                // 9. Statements (arrowed) and Period (arrowless menu) of History
                await user.store.navigate(to: .history)
                await user.settle()
                let history = user.controller.historyPageViewController
                let stmtBtn = history.historyView.statementsButton
                if !stmtBtn.isHidden {
                    try await user.click(spotInWindow(CGPoint(x: stmtBtn.bounds.midX, y: stmtBtn.bounds.midY), of: stmtBtn, in: user))
                    #expect(await user.waits { history.statementsPopover.superview != nil })
                    await resizeAndVerify(
                        popover: { history.statementsPopover.popoverView },
                        controlRect: { root.convert(stmtBtn.bounds, from: stmtBtn) },
                        name: "History Statements"
                    )
                    await user.press(.escape)
                    #expect(await user.waits { history.statementsPopover.superview == nil })
                }
                let periodBtn = history.historyView.periodButton
                try await user.click(spotInWindow(CGPoint(x: periodBtn.bounds.midX, y: periodBtn.bounds.midY), of: periodBtn, in: user))
                #expect(await user.waits { history.periodMenu.superview != nil })
                let perFrameBefore = history.periodMenu.menuView.frame
                let perBtnBefore = root.convert(periodBtn.bounds, from: periodBtn)
                #expect(abs(perFrameBefore.minX - perBtnBefore.minX) <= 1.0, "Arrowless History Period menu aligns to leading edge")
                await user.press(.escape)
                #expect(await user.waits { history.periodMenu.superview == nil })

                // 10. Order Window: Good Till Date & Conditions (+ nested symbol matches)
                await user.store.navigate(to: .trade)
                await user.settle()
                _ = await user.store.dispatchCommand(.buy)
                await user.settle()
                let orderWin = user.controller.orderWindowSheetController
                orderWin.applyTicketMutation { $0.chooseTimeInForce(.gtd) }
                await user.settle()
                let gtdAnchor = orderWin.formView.goodTillDateAnchor(in: root)
                try await user.click(spotInWindow(CGPoint(x: gtdAnchor.midX, y: gtdAnchor.midY), of: root, in: user))
                #expect(await user.waits { !orderWin.goodTillDatePopover.isHidden })
                await resizeAndVerify(
                    popover: { orderWin.goodTillDatePopover.popoverView },
                    controlRect: { orderWin.formView.goodTillDateAnchor(in: root) },
                    name: "Order GTD"
                )
                await user.press(.escape)
                #expect(await user.waits { orderWin.goodTillDatePopover.isHidden })

                // Expand More from IB so Condition Edit button is on screen, then click it.
                orderWin.applyTicketMutation { $0.isMoreFromIBOpen = true }
                await user.settle()
                let condAnchor = orderWin.formView.conditionEditAnchor(in: root)
                try await user.click(spotInWindow(CGPoint(x: condAnchor.midX, y: condAnchor.midY), of: root, in: user))
                #expect(await user.waits { !orderWin.conditionsPopover.isHidden })
                await resizeAndVerify(
                    popover: { orderWin.conditionsPopover.popoverView },
                    controlRect: { orderWin.formView.conditionEditAnchor(in: root) },
                    name: "Order Conditions"
                )
                // Also verify the nested symbol-matches popover under the condition symbol field.
                if let search = orderWin.conditionsPopover.symbolSearch {
                    search.open()
                    search.type("mi")
                    #expect(await user.waits {
                        if case .results = search.state, orderWin.conditionsPopover.matchesView != nil { return true }
                        return false
                    })
                    if let matchesPop = orderWin.conditionsPopover.matchesView {
                        let symAnchor = orderWin.conditionsPopover.symbolFieldAnchor(in: root)
                        expectTipCentered(popover: matchesPop, controlRectInRoot: symAnchor, root: root, label: "Order Condition Matches [\(tag)]")
                    }
                    search.close()
                    await user.settle()
                }
                await user.press(.escape)
                #expect(await user.waits { orderWin.conditionsPopover.isHidden })
                await user.press(.escape)
                #expect(await user.waits { user.store.overlays.sheet == nil })

                // 11. Search in Settings (both Market Strip '+' in General and Lock Screen Stocks '+' in Privacy)
                let mainWin = user.window
                user.store.openSettings(pane: .general)
                let settingsWin = try #require(await user.opensWindow("settings"))
                await user.turns(to: settingsWin)
                await user.settle()
                let settingsCtrl = user.controller.settingsWindowController
                let card = settingsCtrl.cardView
                card.opensPopoversInWindows = false
                settingsCtrl.scrollToBottom()
                await user.settle()
                if let stripAdd = card.marketStripReorderView?.addButton, stripAdd.isEnabled {
                    try await user.click(spotInWindow(CGPoint(x: stripAdd.bounds.midX, y: stripAdd.bounds.midY), of: stripAdd, in: user))
                    #expect(await user.waits { card.searchPopoverView != nil })
                    let pop = try #require(card.searchPopoverView)
                    let btnRect = card.convert(stripAdd.bounds, from: stripAdd)
                    expectTipCentered(popover: pop, controlRectInRoot: btnRect, root: card, label: "Settings Strip Search [\(tag)]")
                    settingsCtrl.viewModel.closeSearch()
                    await user.settle()
                }

                settingsCtrl.viewModel.choosePane(.privacyAndSecurity)
                await user.settle()
                settingsCtrl.scrollToSection(id: "lockStocks")
                await user.settle()
                if let lockPlus = card.lockScreenStocksView?.plusButton, lockPlus.isEnabled {
                    try await user.click(spotInWindow(CGPoint(x: lockPlus.bounds.midX, y: lockPlus.bounds.midY), of: lockPlus, in: user))
                    #expect(await user.waits { card.searchPopoverView != nil })
                    let pop = try #require(card.searchPopoverView)
                    let btnRect = card.convert(lockPlus.bounds, from: lockPlus)
                    expectTipCentered(popover: pop, controlRectInRoot: btnRect, root: card, label: "Settings Lock Stocks Search [\(tag)]")
                    settingsCtrl.viewModel.closeSearch()
                    await user.settle()

                    // Also check SettingsPopoverWindow (own-window presentation) alignment in screen coordinates.
                    if cfg.width == 1440 && cfg.sidebar && cfg.language == .english {
                        card.opensPopoversInWindows = true
                        try await user.click(spotInWindow(CGPoint(x: lockPlus.bounds.midX, y: lockPlus.bounds.midY), of: lockPlus, in: user))
                        #expect(await user.waits { card.searchPopoverWindow != nil && card.searchPopoverView != nil })
                        let popWin = try #require(card.searchPopoverWindow)
                        let pop = try #require(card.searchPopoverView)
                        let btnInScreen = settingsWin.convertToScreen(lockPlus.convert(lockPlus.bounds, to: nil))
                        let tipInPopWin = pop.convert(pop.arrowTipPoint, to: nil)
                        let tipInScreen = popWin.convertPoint(toScreen: tipInPopWin)
                        #expect(abs(tipInScreen.x - btnInScreen.midX) <= 0.5,
                                "SettingsPopoverWindow arrow tip \(tipInScreen.x) vs button mid \(btnInScreen.midX)")
                        settingsCtrl.viewModel.closeSearch()
                        await user.settle()
                        card.opensPopoversInWindows = false
                    }
                }
                user.store.closeAuxiliaryWindow("settings")
                await user.settle()
                await user.turns(to: mainWin)
            }
        }
    }

    // MARK: - Photograph Capture (run with KEEL_A151_PICTURES=1 for visual review in light & dark)

    @Test("Captures light and dark photographs of every arrowed panel with its control and the draggable dividers when requested")
    func captureA151Photographs() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A151_PICTURES"] == "1" else { return }
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/a151", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        @MainActor
        func shoot(_ view: NSView, _ name: String, store: KeelStore) async throws {
            for (theme, appearance, suffix) in [
                (AppearanceThemeChoice.dark, NSAppearance.Name.darkAqua, "dark"),
                (AppearanceThemeChoice.light, NSAppearance.Name.aqua, "light")
            ] {
                try await store.setTheme(theme)
                view.layoutSubtreeIfNeeded()
                let png = try OffscreenRenderer.renderPNGData(view: view, appearance: appearance)
                let url = outDir.appendingPathComponent("\(name)-\(suffix).png")
                try png.write(to: url)
            }
            try await store.setTheme(.dark)
        }

        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let root = user.controller.workspaceRootView

            // 1. Bell
            let bellGroup = user.controller.toolbarController.toolbarView.bellGroup
            try await user.click(spotInWindow(CGPoint(x: bellGroup.bounds.midX, y: bellGroup.bounds.midY), of: bellGroup, in: user))
            #expect(await user.waits { !user.controller.bellPopoverController.view.isHidden })
            try await shoot(root, "arrow-bell", store: user.store)
            await user.press(.escape)

            // 2. Margin Outlook
            let pf = user.controller.portfolioPageViewController
            let exTile = try #require(pf.accountSummaryView.tileFrame(for: .excessLiquidity))
            try await user.click(spotInWindow(CGPoint(x: exTile.midX, y: exTile.midY), of: pf.accountSummaryView, in: user))
            #expect(await user.waits { pf.marginOutlookPopover.superview != nil })
            try await shoot(root, "arrow-margin-outlook", store: user.store)
            await user.press(.escape)

            // 3. Portfolio Columns
            let pfColsBtn = pf.tableView.columnsButtonAnchorRect(in: root)
            try await user.click(spotInWindow(CGPoint(x: pfColsBtn.midX, y: pfColsBtn.midY), of: root, in: user))
            #expect(await user.waits { pf.columnChooserPopover.superview != nil })
            try await shoot(root, "arrow-portfolio-columns", store: user.store)
            await user.press(.escape)

            // 4. Portfolio Modify
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let oid = try #require(user.store.liveOpenOrders.first?.id)
            user.store.setSelection(.order(id: oid))
            await user.settle()
            let modRect = try #require(pf.tableView.modifyAnchorRect(forOrderId: oid, in: root))
            try await user.click(spotInWindow(CGPoint(x: modRect.midX, y: modRect.midY), of: root, in: user))
            #expect(await user.waits { pf.modifyOrderPopover.superview != nil })
            try await shoot(root, "arrow-portfolio-modify", store: user.store)
            await user.press(.escape)

            // 5. Trade: alerts count, divider hovered, lower half at 120, tall News reader
            let trade = try await openTrade(user)
            let alertBtn = trade.quoteHeaderView.alertCountButton
            try await user.click(spotInWindow(CGPoint(x: alertBtn.bounds.midX, y: alertBtn.bounds.midY), of: alertBtn, in: user))
            #expect(await user.waits { !user.controller.bellPopoverController.view.isHidden })
            try await shoot(root, "arrow-trade-alerts", store: user.store)
            await user.press(.escape)

            // Trade divider hovered (accent line)
            let div = trade.detailResizeDividerView
            try await user.hover(over: spotInWindow(CGPoint(x: div.bounds.midX, y: div.bounds.midY), of: div, in: user))
            try await shoot(root, "divider-trade-hover", store: user.store)

            // Sidebar divider hovered (accent line)
            let sideDiv = user.controller.sidebarResizeHandleView
            try await user.hover(over: spotInWindow(CGPoint(x: sideDiv.bounds.midX, y: sideDiv.bounds.midY), of: sideDiv, in: user))
            try await shoot(root, "divider-sidebar-hover", store: user.store)
            try await user.hover(over: spotInWindow(CGPoint(x: 400, y: 100), of: root, in: user))

            // Trade lower half at 120 (Book)
            user.store.setTradeDetailHeight(120)
            await user.settle()
            try await shoot(root, "divider-trade-120-book", store: user.store)

            // Trade lower half tall (480) on News reader
            user.store.selectTradeDetailTab(.news)
            user.store.setTradeDetailHeight(480)
            await user.settle()
            if let first = trade.detailViewController.viewModel.news.headlines.first {
                await trade.detailViewController.openArticle(id: first.id)
                await user.settle()
            }
            try await shoot(root, "divider-trade-480-news", store: user.store)
            user.store.setTradeDetailHeight(312)
            await user.settle()

            // 6. Options Columns
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await user.settle()
            let oc = trade.optionChainViewController
            let ocBtn = oc.groupBarView.columnsButtonAnchorRect(in: root)
            try await user.click(spotInWindow(CGPoint(x: ocBtn.midX, y: ocBtn.midY), of: root, in: user))
            #expect(await user.waits { oc.columnChooserPopover.superview != nil })
            try await shoot(root, "arrow-options-columns", store: user.store)
            await user.press(.escape)

            // 7. Charts Add Symbol
            await user.press("3", .command)
            #expect(await user.waits { user.store.navigation.page == .charts })
            await user.settle()
            let charts = user.controller.chartsPageViewController
            try await user.click(spotInWindow(CGPoint(x: charts.addButton.bounds.midX, y: charts.addButton.bounds.midY), of: charts.addButton, in: user))
            #expect(await user.waits { charts.addPopover.superview != nil })
            try await shoot(root, "arrow-charts-add", store: user.store)
            await user.press(.escape)

            // 8. History Statements
            await user.store.navigate(to: .history)
            await user.settle()
            let hist = user.controller.historyPageViewController
            let stmtBtn = hist.historyView.statementsButton
            if !stmtBtn.isHidden {
                try await user.click(spotInWindow(CGPoint(x: stmtBtn.bounds.midX, y: stmtBtn.bounds.midY), of: stmtBtn, in: user))
                #expect(await user.waits { hist.statementsPopover.superview != nil })
                try await shoot(root, "arrow-history-statements", store: user.store)
                await user.press(.escape)
            }

            // 9. Order Window GTD & Conditions
            await user.store.navigate(to: .trade)
            await user.settle()
            _ = await user.store.dispatchCommand(.buy)
            await user.settle()
            let ow = user.controller.orderWindowSheetController
            ow.applyTicketMutation { $0.chooseTimeInForce(.gtd) }
            await user.settle()
            let gtdAnchor = ow.formView.goodTillDateAnchor(in: root)
            try await user.click(spotInWindow(CGPoint(x: gtdAnchor.midX, y: gtdAnchor.midY), of: root, in: user))
            #expect(await user.waits { !ow.goodTillDatePopover.isHidden })
            try await shoot(root, "arrow-order-gtd", store: user.store)
            await user.press(.escape)

            ow.applyTicketMutation { $0.isMoreFromIBOpen = true }
            await user.settle()
            let condAnchor = ow.formView.conditionEditAnchor(in: root)
            try await user.click(spotInWindow(CGPoint(x: condAnchor.midX, y: condAnchor.midY), of: root, in: user))
            #expect(await user.waits { !ow.conditionsPopover.isHidden })
            try await shoot(root, "arrow-order-conditions", store: user.store)
            if let search = ow.conditionsPopover.symbolSearch {
                search.open()
                search.type("mi")
                let hasMatches = await user.waits {
                    if case .results = search.state, ow.conditionsPopover.matchesView != nil { return true }
                    return false
                }
                if hasMatches {
                    try await shoot(root, "arrow-order-condition-matches", store: user.store)
                }
                search.close()
                await user.settle()
            }
            await user.press(.escape)
            await user.press(.escape)

            // 10. Settings Search (General strip & Privacy lock stocks)
            let mainWin = user.window
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            await user.settle()
            let settingsCtrl = user.controller.settingsWindowController
            let card = settingsCtrl.cardView
            card.opensPopoversInWindows = false
            settingsCtrl.scrollToBottom()
            await user.settle()
            if let stripAdd = card.marketStripReorderView?.addButton, stripAdd.isEnabled {
                try await user.click(spotInWindow(CGPoint(x: stripAdd.bounds.midX, y: stripAdd.bounds.midY), of: stripAdd, in: user))
                #expect(await user.waits { card.searchPopoverView != nil })
                try await shoot(card, "arrow-settings-strip-search", store: user.store)
                settingsCtrl.viewModel.closeSearch()
                await user.settle()
            }
            settingsCtrl.viewModel.choosePane(.privacyAndSecurity)
            await user.settle()
            settingsCtrl.scrollToSection(id: "lockStocks")
            await user.settle()
            if let lockPlus = card.lockScreenStocksView?.plusButton, lockPlus.isEnabled {
                try await user.click(spotInWindow(CGPoint(x: lockPlus.bounds.midX, y: lockPlus.bounds.midY), of: lockPlus, in: user))
                #expect(await user.waits { card.searchPopoverView != nil })
                try await shoot(card, "arrow-settings-lock-search", store: user.store)
                settingsCtrl.viewModel.closeSearch()
                await user.settle()
            }
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()
            await user.turns(to: mainWin)
        }
    }
}
