import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// `PLAN.md` `A101`: a day that is over, in the opened app.
@Suite("Using a day that is over", .serialized, .timeLimit(.minutes(3)))
@MainActor
struct UsingADayThatIsOverTests {
    @Test("A half day replayed to its end keeps its price, its own close and the shade of its sessions")
    func endOfAHalfDay() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            for _ in 0..<5 { try await user.click("Previous trading day") }
            let engine = user.store.replayEngine
            #expect(await user.waits { engine.moment.tradeDate == TradeDate(year: 2026, month: 11, day: 27) })
            let page = user.controller.tradePageViewController
            _ = engine.stepMinutes(1_440)
            #expect(engine.moment.relativeMinuteET == 1_200)
            #expect(await user.waits { page.quoteHeaderView.displayModel?.extendedCloseComparisonLine?.contains("Closed") == true })
            let line = try #require(page.quoteHeaderView.displayModel?.extendedCloseComparisonLine)
            #expect(line.contains("1:00 PM") && !line.contains("4:00 PM"), "\(line)")
            let last = try #require(page.chartCanvasView.model.bars.last)
            #expect(line.contains(KeelFormat.price(last.close)), "\(line)")
            #expect(Set(page.chartCanvasView.model.bars.compactMap(\.session)).isSuperset(of: ["overnight", "pre", "regular", "after"]))
        }
    }

    @Test("After the close the order window and the preview of a waiting order are those of Monday")
    func afterTheClose() async throws {
        // Nobody touches the Mac for hours: it must not lock itself.
        try await AppUser.opensKeel(settings: KeelSettings(autoLockTimeout: .never)) { user in
            user.clock.setNow(TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 977))
            for _ in 0..<3 { await user.marketMovesOnce() }
            // The stop for NVDA has regular hours: it waits for Monday.
            // The day order for META ended with the session.
            try await user.click(.named("Orders \(user.store.effectiveOpenOrders.count)"))
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            let panel = user.controller.peekContainerController
            #expect(await user.waits { panel.viewModel.detailGroups.contains { $0.coverageBar != nil } })
            let bar = try #require(panel.viewModel.detailGroups.compactMap(\.coverageBar).first)
            #expect(bar.nowPercent == nil, "Now is not on Monday\u{2019}s bar.")
            await user.press(.escape)

            try await user.chooses("View", "Trade")
            try await user.click("Buy")
            #expect(await user.waits { user.seesText("Day: Cancelled at the end of the session on Monday.") })
            #expect(user.seesText("Starts Monday 9:30 AM ET."))
            #expect(user.seesText("regular hours (Monday 9:30 AM to 4:00 PM ET)"))
        }
    }
}

extension AppUser {
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
