import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// 24/7 and the weekend, used through the window (A51).
@Suite("Using Keel: trading hours")
@MainActor
struct UsingHoursTests {
    private static func moment(_ day: Int, _ hour: Int) -> Date { TradeDate(year: 2026, month: 12, day: day).easternDate(hour: hour, minute: 0) }

    /// The market trades every quarter of an hour until `end`, as if Keel had been open all the time.
    private static func marketGoesOn(_ user: AppUser, until end: Date) async {
        while user.clock.now < end {
            user.clock.setNow(min(end, user.clock.now.addingTimeInterval(900)))
            await user.broker.stepTick()
        }
        await user.settle()
    }

    private static func settings(_ language: AppLanguageChoice, _ size: TextSizeChoice = .default) -> KeelSettings {
        var settings = KeelSettings(autoLockTimeout: .never)
        (settings.language, settings.textSize) = (language, size)
        return settings
    }

    @Test("With 24/7 chosen, the types, the times in force and Stop and Target that do not go with it stay, dimmed and with their reason",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func whatDoesNotCombine(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let words = user.store.localizer
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.seesText(words.string("hours.choice.regular")) && user.seesText(words.string("hours.choice.extended")))
            // With a stop and target attached, 24/7 is the one that is dimmed.
            if user.draft?.hasBracket == true {
                try await user.click(.named("24/7", in: OrderFormView.self))
                #expect(user.draft?.tradingHours == .regular)
                #expect(user.seesText(words.string("ticket.fact.alwaysNoBracket")))
                try await user.click(.named(words.string("ticket.bracket.title"), in: OrderFormView.self))
                #expect(await user.waits { user.draft?.hasBracket == false })
            }
            try await user.click(.named("24/7", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.tradingHours == .always })
            try await user.click(.named("IOC", in: OrderFormView.self))
            #expect(user.draft?.tif == .day, "IOC does not go with 24/7, and nothing is switched silently.")
            #expect(user.draft?.tradingHours == .always)
            try await user.click(.named("GTC", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.tif == .gtc && user.seesText(words.string("ticket.fact.alwaysNow")) })
            let hours = try #require(user.store.orderTicket()).hours
            #expect(hours.rows.map(\.title) == [words.string("hours.choice.regular"), words.string("hours.choice.extended"), "24/7"])
        }
    }

    @Test("The large bar of the order window and of the review names the session under the pointer, and says when the choice leaves it out",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func sessionUnderThePointer(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let words = user.store.localizer
            @MainActor func shown(in page: NSView.Type) -> String? {
                user.sight.views(of: FormLargeCoverageBarView.self).first { bar in
                    sequence(first: bar, next: \.superview).contains { $0.isKind(of: page) }
                }?.toolTip
            }
            @MainActor func help(_ share: CGFloat, in page: NSView.Type = OrderFormView.self) async throws -> String {
                try await user.hover(over: .kind(FormLargeCoverageBarView.self, in: page).part(share, 0.6))
                return try #require(shown(in: page))
            }
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            if user.draft?.hasBracket == true { try await user.click(.named(words.string("ticket.bracket.title"), in: OrderFormView.self)) }
            let regular = try await help(0.55), weekend = try await help(0.95)
            #expect(regular == words.format("ticket.hours.segment", words.string("session.regular"), "9:30 AM", "4:00 PM"))
            // Friday's bar goes on with the weekend, which only 24/7 with GTC reaches.
            try await user.click(.named("24/7", in: OrderFormView.self))
            try await user.click(.named("GTC", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.tif == .gtc && user.draft?.tradingHours == .always })
            let reached = try await help(0.95)
            #expect(reached.hasPrefix(words.string("session.weekend")))
            #expect(weekend != reached && !weekend.contains("ticket."), "\(weekend)")
            #expect(language != .english || weekend == reached + " (not in this choice)")
            // The review shows the same bar, and prices that move do not take the words away.
            try await user.click(user.button(words.string("ticket.action.review")))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(try await help(0.95, in: OrderReviewView.self) == reached)
            await user.broker.stepTick()
            await user.settle()
            #expect(shown(in: OrderReviewView.self) == reached)
        }
    }

    @Test("A 24/7 order for a stock that IBKR does not trade around the clock says so once under the bar and cannot be reviewed",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func notTradedAroundTheClock(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let words = user.store.localizer
            try await user.opensOrder(.init(.buy, 10, "PLD", limit: 100, tif: .gtc, hours: .always))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let sentence = words.string("ticket.fact.notAlways")
            #expect(await user.waits { user.store.orderTicket()?.hours.notices.map(\.text) == [sentence] })
            #expect(user.store.orderTicket()?.hours.status.isEmpty == true)
            #expect(user.store.orderTicket()?.footer.reviewDisabledReason != nil)
        }
    }

    @Test("On a Monday the playhead is dragged through the short block of the weekend, and the time beside it says of which day it is",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func replayBarThroughAWeekend(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let words = user.store.localizer
            user.clock.setNow(Self.moment(7, 10))
            await user.broker.stepTick()
            await user.settle()
            try await user.chooses(words.string("menu.view"), words.string("page.trade"))
            let bar = try #require(user.sight.views(of: ReplayTimelineBarView.self).first as? ReplayTimelineBarView)
            #expect(await user.waits { bar.viewModel.axis.weekendEndMinute == -180 })
            let track = bar.trackView.trackRect
            @MainActor func spot(_ minute: Int) -> Spot {
                let x = track.minX + CGFloat(bar.viewModel.axis.xPosition(forRelativeMinute: minute, trackWidth: Double(track.width)))
                return .view(bar.trackView).part(x / bar.trackView.bounds.width, track.midY / bar.trackView.bounds.height)
            }
            #expect(bar.trackView.markPositions.flatMap(\.mark.pins).allSatisfy { abs($0.event.minuteET - 22 * 60) > 60 }, "Nothing happened on Sunday at 10 PM: \(bar.trackView.markPositions.flatMap(\.mark.pins).map(\.event.minuteET))")
            try await user.drag(spot(-2 * 60), to: spot(-2 * 1_440 + 12 * 60))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            let moment = user.store.replayEngine.moment
            #expect(abs(moment.timestamp.timeIntervalSince(Self.moment(5, 12))) < 3_600, "A point of the block is about half an hour.")
            #expect(moment.tradeDate == TradeDate(year: 2026, month: 12, day: 7))
            let saturday = WorkspaceDayNames(language: words.language).weekday(TradeDate(year: 2026, month: 12, day: 5))
            #expect(bar.viewModel.timeLabelET.hasPrefix(saturday), "\(bar.viewModel.timeLabelET)")
        }
    }

    @Test("On a Saturday every page names the weekend, the chart has its candles, and nothing speaks of a closed market",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func everyPageAtAWeekend(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let words = user.store.localizer
            await Self.marketGoesOn(user, until: Self.moment(5, 12))
            try await user.chooses(words.string("menu.view"), words.string("page.trade"))
            await user.settle()
            let toolbar = user.store.toolbarStatus.sessionStatusText
            #expect(toolbar.contains(words.string("session.weekend")), "\(toolbar)")
            let chart = try #require(user.sight.views(of: ChartCanvasView.self).first as? ChartCanvasView).model
            #expect(chart.bars.contains { $0.session == SessionKind.weekend.rawValue })
            // The close beside the price is Friday's, not the one before it, which a quote still carries.
            let contract = try #require(user.store.chartContract(forSymbol: user.store.navigation.activeSymbol))
            let friday = try #require(try await user.broker.bars(
                contract: contract, interval: .minute5, query: .ending(at: user.clock.now, durationTradingDays: 2), extendedHours: false, keepUpToDate: false
            ).last { $0.timestamp < Self.moment(4, 16) }).close
            let header = try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
            #expect(await user.waits { header.displayModel?.extendedCloseComparisonLine?.contains(KeelFormat.price(friday)) == true })
            #expect(header.displayModel?.extendedCloseComparisonLine?.contains(words.string("session.weekend")) == true)
            let before = try #require(user.store.chartQuote(forSymbol: user.store.navigation.activeSymbol)?.previousClose)
            #expect(KeelFormat.price(before) != KeelFormat.price(friday), "The test says nothing when both days closed alike.")
            for page in ["page.portfolio", "page.charts", "page.notifications", "page.trade"] {
                try await user.chooses(words.string("menu.view"), words.string(page))
                await user.settle()
                #expect(user.seesText(words.string("session.weekend")), "\(page)")
            }
        }
    }

    @Test("In the smallest window the head of the hours says that the day closes early, and nothing lies on it",
          arguments: [TextSizeChoice.default, .large])
    func headOnADayThatClosesEarly(size: TextSizeChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 600, settings: Self.settings(.english, size)) { user in
            let noon = TradeDate(year: 2026, month: 12, day: 24).easternDate(minuteOfDay: 762)
            while user.clock.now < noon {
                user.clock.setNow(min(noon, user.clock.now.addingTimeInterval(7_200)))
                await user.broker.stepTick()
            }
            await user.settle()
            await user.press("2", .command)
            try await user.click(.named("Buy"))
            #expect(await user.nowSees(.kind(FormHoursHeaderView.self)))
            let head = try #require(user.sight.views(of: FormHoursHeaderView.self).first as? FormHoursHeaderView)
            let places = head.places(width: head.bounds.width)
            let early = try #require(places.early)
            #expect(head.closesEarlyText == "Closes early" && places.title.maxX + 7 <= early.minX && early.maxX <= head.bounds.width)
            if let date = places.date {
                #expect(date.text == "Thu, Dec 24" && early.maxX + 7 <= date.rect.minX && date.rect.maxX <= head.bounds.width)
            } else {
                #expect(size == .large, "with the usual texts there is room for the date")
            }
        }
    }
}

extension AppUser {
    /// Whether some text in the window has `part` in it.
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
