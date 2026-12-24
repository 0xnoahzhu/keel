import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelSimulate
import KeelUI

/// Every place that shows a price says since when and why it stands still (`PLAN.md` A98), in the real window.
@Suite("Using the app: prices that stand still", .timeLimit(.minutes(3)))
@MainActor
struct UsingStandingPricesTests {
    private static let reason = "another session on this login receives the prices."

    /// What VoiceOver and the eye find in a kind of view.
    private func words(_ user: AppUser, in kind: NSView.Type) -> String {
        user.sight.views(of: kind).flatMap { user.sight.things(in: $0) }.map(\.description).joined(separator: "\n")
    }

    /// The same with the help tags of the views themselves.
    private func tips(_ user: AppUser, in kind: NSView.Type) -> String {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return user.sight.views(of: kind).flatMap(all).compactMap(\.toolTip).joined(separator: "\n")
    }

    private func builder(_ user: AppUser) -> StrategyBuilderViewModel? {
        user.controller.tradePageViewController.optionChainViewController.viewModel.builder
    }

    private func pricesStop(_ user: AppUser) async {
        await user.broker.setCompetingSessionPaused(true)
        #expect(await user.waits { user.store.market.standstills.isDataTaken })
        await user.settle()
    }

    @Test("Trade: the list, the strip and the head say it, the green Live goes out, and all of it ends with the next prices")
    func trade() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let nvidia = try #require(user.store.market.knownContract("NVDA"))
            #expect(await user.waits { user.store.quote(for: nvidia)?.feedKind == .live })
            let bar = try #require(user.sight.views(of: ReplayLiveTagView.self).first as? ReplayLiveTagView)
            #expect(bar.text == "Live" && !bar.isStanding)
            for place in [ListPaneView.self, MarketStripView.self, TradeQuoteHeaderView.self] as [NSView.Type] {
                #expect(!words(user, in: place).contains(Self.reason), "\(place)")
            }

            await pricesStop(user)
            #expect(user.store.quote(for: nvidia)?.standstill?.reason == .otherSession)
            #expect(await user.waits { words(user, in: ListPaneView.self).contains(Self.reason) }, "\(words(user, in: ListPaneView.self))")
            #expect(await user.waits { words(user, in: MarketStripView.self).contains(Self.reason) }, "\(words(user, in: MarketStripView.self))")
            // The head names the reason itself; its help says since when (`A94`, `A98`).
            #expect(await user.waits { words(user, in: TradeQuoteHeaderView.self).contains("Paused: login in use elsewhere") }, "\(words(user, in: TradeQuoteHeaderView.self))")
            #expect(bar.isStanding && bar.text == "Frozen" && bar.toolTip?.contains(Self.reason) == true)

            await user.broker.setCompetingSessionPaused(false)
            await user.marketMovesOnce()
            #expect(await user.waits { user.store.quote(for: nvidia)?.standstill == nil })
            #expect(await user.waits { !bar.isStanding && bar.text == "Live" })
            #expect(await user.waits { !words(user, in: TradeQuoteHeaderView.self).contains("Paused") })
        }
    }

    @Test("REH-X21: the preview names the time of the price, and not of now")
    func preview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            let nvidia = try #require(user.store.market.knownContract("NVDA"))
            #expect(user.store.peekPanelViewModel().head.isAnswerStanding == false)
            await pricesStop(user)
            #expect(user.store.peekPanelViewModel().head.isAnswerStanding, "The unrealized amount is reckoned from that price.")
            let since = try #require(user.store.quote(for: nvidia)?.standstill?.since)
            let time = KeelFormat.timeOfDay(minute: EasternWallTime(date: since).minuteOfDay)
            #expect(await user.waits { user.describesWindow("Frozen").contains(time) }, "\(time): \(user.describesWindow("Frozen"))")
            #expect(words(user, in: PeekStageCanvasView.self).contains("Frozen since \(time) ET"), "\(words(user, in: PeekStageCanvasView.self))")
        }
    }

    @Test("Positions: the figures of the rows say it, and so do the tiles")
    func positions() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            #expect(!user.controller.portfolioPageViewController.viewModel.isFrozen)
            await pricesStop(user)
            let page = user.controller.portfolioPageViewController.viewModel
            let row = try #require(page.positionsTab.rows.first { $0.kind == .position && $0.underlyingSymbol == "NVDA" })
            let live = row.cells.filter(\.isFrozen)
            #expect(!live.isEmpty && live.count < row.cells.count && live.allSatisfy { $0.tooltip?.contains(Self.reason) == true || $0.isEditable })
            try await user.hover(over: .named(try #require(live.first { !$0.isEditable }).text, in: PortfolioTableView.self))
            #expect(tips(user, in: PortfolioTableView.self).contains(Self.reason))
            #expect(page.isFrozen && page.frozenText?.contains("Frozen since ") == true, "\(page.frozenText ?? "")")
            #expect(!page.gallery.tiles.contains { !$0.isFrozen })
        }
    }

    @Test("REH-X10, REH-V2: a strategy whose legs stand waits with Review; an open review shows the legs together and marks them")
    func strategy() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.click(.named("Bull call spread"))
            #expect(await user.waits { builder(user)?.reviewSubject != nil })
            try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let draft = try #require(user.store.openedReview()?.review.combo?.draft)
            let market = try #require(user.store.comboMarket(of: draft))
            #expect(market.legs.count == 2 && market.mid != nil && market.standing == nil)
            var unknown = draft
            unknown.comboLegs[0] = try ComboOrderLeg(conId: 1, ratio: 1, side: .buy)
            #expect(user.store.comboMarket(of: unknown)?.mid == nil, "One leg alone is not the market of the combination.")
            let mid = KeelFormat.decimal(market.mid, decimals: 2)
            #expect(user.describesWindow("Mid \(mid)").isEmpty == false, "\(user.describesWindow("Mid"))")

            await pricesStop(user)
            #expect(user.store.comboMarket(of: draft)?.standing?.reason == .otherSession)
            #expect(await user.waits { user.describesWindow(Self.reason).contains("OrderWindow") }, "\(user.describesWindow(Self.reason))")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(await user.waits { builder(user)?.net.mark != nil })
            #expect(builder(user)?.reviewSubject == nil)
            #expect(builder(user)?.reviewDisabledReason == "Some legs have old prices. Wait for new ones from IBKR, or type the net price yourself.")
            #expect(words(user, in: StrategyBuilderView.self).contains(Self.reason), "\(words(user, in: StrategyBuilderView.self))")
        }
    }

    @Test("The order window: its head and its order book say it")
    func orderWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            await pricesStop(user)
            #expect(await user.waits {
                user.store.orderTicket()?.header.marks.contains { $0.help.contains(Self.reason) } == true
            })
            #expect(await user.waits { user.describesWindow(Self.reason).contains("OrderWindow") }, "\(user.describesWindow("Frozen"))")
        }
    }

    @Test("REH-C17: the tag of the last price on the lock screen is paler while the price stands")
    func lockScreen() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            let chart = try #require(user.sight.views(of: LockCandleChartView.self).first as? LockCandleChartView)
            #expect(await user.waits { chart.chartModelProvider?(800, 500).lastPrice != nil })
            #expect(await user.waits { chart.chartModelProvider?(800, 500).isStanding == false })
            await pricesStop(user)
            #expect(await user.waits { chart.chartModelProvider?(800, 500).isStanding == true })
            // In a word too, and not only by a paler tag (A117).
            #expect(chart.chartModelProvider?(800, 500).standingWord == "Frozen")
            #expect(await user.waits { user.drawnTexts(in: chart).contains { $0.text == "Frozen" } })
            #expect(await user.waits { chart.toolTip?.contains(Self.reason) == true && user.describesWindow(Self.reason).contains("LockCandleChartView") })
        }
    }
}
