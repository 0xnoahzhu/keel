import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The button beside Live folds the lower half of Trade, and one height moves (`PLAN.md` `A125`, 4). The clock of the fold is the test's.
@Suite("Using A125: the fold of the lower half")
@MainActor
struct UsingTheFoldTests {
    private final class FoldClock { var time: TimeInterval = 100 }

    private static let hide = "Hide Book, News, Facts and Activity"
    private static let show = "Show Book, News, Facts and Activity"

    /// Opens Trade with a fold that moves although nobody sees the window, and only when the test says so.
    private func opensTrade(_ work: @MainActor (AppUser, TradePageViewController, FoldClock) async throws -> Void) async throws {
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.press("2", .command)
            await user.settle()
            let page = user.controller.tradePageViewController
            let clock = FoldClock()
            page.fold.now = { clock.time }
            page.fold.isWanted = { _, theme in !theme.reduceMotion }
            page.fold.drivesItself = false
            try await work(user, page, clock)
        }
    }

    /// Clicks the button and waits until the choice is kept: it goes to the disk first, and a busy Mac takes its time for that.
    private func clicks(_ button: String, _ user: AppUser) async throws {
        try await user.click(.named(button))
        #expect(await user.waits { user.store.settings.showTradeDetails == (button == Self.show) }, "the click on \(button) counts")
        await user.settle()
    }

    private func frame(_ page: TradePageViewController) {
        page.fold.onFrame?()
    }

    /// The three edges are one line, and the chart is drawn as high as it stands.
    private func expectOneLine(_ page: TradePageViewController, _ place: String) {
        let bar = page.replayTimelineBarView.frame
        #expect(abs(page.chartCanvasView.frame.maxY - bar.minY) < 0.01, "chart and bar, \(place)")
        if !page.detailViewController.view.isHidden {
            #expect(abs(page.detailViewController.view.frame.minY - bar.maxY) < 0.01, "bar and lower half, \(place)")
        }
        #expect(page.chartCanvasView.bounds.height == page.chartCanvasView.frame.height)
    }

    @Test("At every frame the chart, the bar and the lower half meet, on the way down and on the way up, and both ends are right")
    func oneLine() async throws {
        try await opensTrade { user, page, clock in
            let open = page.chartCanvasView.frame.height
            for (button, isFolding) in [(Self.hide, true), (Self.show, false)] {
                try await clicks(button, user)
                #expect(page.fold.isMoving && !page.detailViewController.view.isHidden)
                var last = page.chartCanvasView.frame.height
                let first = last
                for step in 1...9 {
                    clock.time += 0.02
                    frame(page)
                    let height = page.chartCanvasView.frame.height
                    #expect(isFolding ? height > last : height < last, "step \(step)")
                    expectOneLine(page, "step \(step)")
                    last = height
                }
                clock.time += 0.03
                frame(page)
                expectOneLine(page, "the end")
                #expect(!page.fold.isMoving)
                #expect(page.detailViewController.view.isHidden == isFolding)
                #expect(page.currentChartBox.height == Double(page.chartCanvasView.frame.maxY - page.chartToolbarView.frame.minY))
                if isFolding {
                    #expect(page.chartCanvasView.frame.height > first + 200)
                    #expect(abs(page.replayTimelineBarView.frame.maxY - page.view.bounds.maxY) < 0.01)
                } else {
                    #expect(abs(page.chartCanvasView.frame.height - open) < 0.01)
                }
            }
        }
    }

    @Test("A second click on the way turns round from where it stands")
    func turnsRound() async throws {
        try await opensTrade { user, page, clock in
            let open = page.chartCanvasView.frame.height
            try await clicks(Self.hide, user)
            clock.time += 0.1
            frame(page)
            let middle = page.chartCanvasView.frame.height
            #expect(middle > open + 50)
            try await clicks(Self.show, user)
            #expect(abs(page.chartCanvasView.frame.height - middle) < 0.01, "no jump")
            clock.time += 0.05
            frame(page)
            #expect(page.chartCanvasView.frame.height < middle)
            expectOneLine(page, "on the way back")
            clock.time += 0.2
            frame(page)
            #expect(abs(page.chartCanvasView.frame.height - open) < 0.01 && !page.fold.isMoving)
        }
    }

    @Test("Another size of the window ends the fold at once")
    func resize() async throws {
        try await opensTrade { user, page, clock in
            try await clicks(Self.hide, user)
            clock.time += 0.05
            frame(page)
            #expect(page.fold.isMoving)
            user.window.setContentSize(CGSize(width: 1_380, height: 860))
            await user.settle()
            #expect(!page.fold.isMoving && page.detailViewController.view.isHidden)
            #expect(abs(page.replayTimelineBarView.frame.maxY - page.view.bounds.maxY) < 0.01)
            expectOneLine(page, "after the window has another size")
        }
    }

    @Test("With Reduce Motion, and in a window that nobody sees, everything stands in its new place at once")
    func atOnce() async throws {
        try await opensTrade { user, page, _ in
            // Reduce Motion; the fold itself would move in this window.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            try await clicks(Self.hide, user)
            #expect(!page.fold.isMoving && page.detailViewController.view.isHidden)
            expectOneLine(page, "folded")
            // As the app asks: nobody sees the window of a test.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()
            page.fold.isWanted = PageFold().isWanted
            try await clicks(Self.show, user)
            #expect(!page.fold.isMoving && !page.detailViewController.view.isHidden)
            expectOneLine(page, "open again")
        }
    }

    @Test("A price that comes in on the way does not end it")
    func priceOnTheWay() async throws {
        try await opensTrade { user, page, clock in
            try await clicks(Self.hide, user)
            clock.time += 0.08
            frame(page)
            await user.marketMovesOnce()
            #expect(page.fold.isMoving && !page.detailViewController.view.isHidden)
            expectOneLine(page, "after a price")
        }
    }

    @Test("With the clock of the Mac the fold ends by itself, also when no screen asks for frames")
    func endsByItself() async throws {
        try await opensTrade { user, page, _ in
            page.fold.now = { CACurrentMediaTime() }
            page.fold.drivesItself = true
            try await clicks(Self.hide, user)
            #expect(await user.waits { !page.fold.isMoving && page.detailViewController.view.isHidden })
            expectOneLine(page, "at the end")
        }
    }
}
