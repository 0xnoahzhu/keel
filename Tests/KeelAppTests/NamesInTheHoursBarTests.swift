import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The names in the large bar of trading hours, and a day that closes early in both languages (`PLAN.md` `A125`, 5).
@Suite("KeelApp A125: the names in the bar of trading hours")
@MainActor
struct NamesInTheHoursBarTests {
    private static let languages = [Localizer.english, Localizer(language: .simplifiedChinese)]

    private static let schedule: SessionSchedule = {
        let parsed = try? HoursParser.parse(
            tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000",
            liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600", timeZoneId: "US/Eastern"
        )
        let usual = SessionSchedule.usEquities.applying(weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080))
        return parsed.map { usual.applying(parsedHours: $0) } ?? usual
    }()

    private func bar(_ day: Int, minute: Int?, _ localizer: Localizer) -> TicketCoverageBar {
        let date = TradeDate(year: 2026, month: 12, day: day)
        let now = minute.map { date.easternDate(minuteOfDay: $0) } ?? TradeDate(year: 2026, month: 11, day: 2).easternDate(hour: 12, minute: 0)
        return TradingPhrases(localizer: localizer, today: date).coverageBar(Self.schedule.coverage(for: .extended, tradeDate: date, now: now))
    }

    @Test("In the order window every piece with room says its name")
    func names() {
        let whole = OrderCoverageBarRenderer.placedNames(bar(8, minute: nil, .english), width: 272)
        #expect(whole.map(\.label) == ["Overnight", "Pre", "Regular", "After"])
        let wideWhole = OrderCoverageBarRenderer.placedNames(bar(8, minute: nil, .english), width: 480)
        #expect(wideWhole.map(\.label) == ["Overnight", "Pre-market", "Regular", "After-hours"])
        // In the order window (272 pt) a Friday says "Weekend" before its cut.
        #expect(OrderCoverageBarRenderer.placedNames(bar(4, minute: 832, .english), width: 272).map(\.label) == ["Overnight", "Pre", "Regular", "After", "Weekend"])
        let half = OrderCoverageBarRenderer.placedNames(bar(24, minute: nil, .english), width: 360)
        #expect(half.prefix(4).map(\.label) == ["Overnight", "Pre-market", "Regular", "After"])
        #expect(half.contains { $0.kind == .closed && $0.label == "Closed" })
        let atNoon = OrderCoverageBarRenderer.placedNames(bar(24, minute: 762, .english), width: 360)
        #expect(atNoon.map(\.label) == ["Overnight", "Pre-market", "Regular", "After", "Closed"], "at 12:42 PM too")
        let halfZh = OrderCoverageBarRenderer.placedNames(bar(24, minute: 762, Self.languages[1]), width: 272)
        #expect(halfZh.count == 5, "all five Chinese names fit cleanly at 272 pt")
        let monday = OrderCoverageBarRenderer.placedNames(bar(7, minute: nil, .english), width: 272)
        #expect(monday.first?.label == "Weekend")
    }

    @Test("A152: on a day that closes early the regular session takes the room its name needs, and every time stays at its place")
    func roomForRegular() throws {
        for localizer in Self.languages {
            for minute in stride(from: 5, to: 1_195, by: 35) {
                let whole = bar(24, minute: minute, localizer), drawn = OrderCoverageBarRenderer.laidOut(whole, width: 272)
                let names = OrderCoverageBarRenderer.placedNames(drawn, width: 272)
                let regular = try #require(names.first { $0.kind == .regular }, "at \(minute)")
                #expect(!regular.label.isEmpty && names.contains { $0.kind == .pre } && names.contains { $0.kind == .afterHours })
                let piece = drawn.segments[regular.segmentIndex]
                #expect(regular.x >= CGFloat(piece.from) * 272 + 1 && regular.x + regular.width <= CGFloat(piece.to) * 272 - 2)
                #expect(zip(drawn.segments, drawn.segments.dropFirst()).allSatisfy { abs($0.to - $1.from) < 1e-9 }, "no hole between two pieces")
                #expect(zip(whole.ticks, drawn.ticks).allSatisfy { abs($0.position - $1.position) * 272 <= 2.5 && $0.label == $1.label })
                // Now stays in the session that runs.
                let running = try #require(whole.nowPosition.flatMap { now in whole.segments.firstIndex { $0.from <= now && now < $0.to } })
                let now = try #require(drawn.nowPosition)
                #expect(drawn.segments[running].from - 1e-9 <= now && now <= drawn.segments[running].to + 1e-9)
            }
        }
        // "Regular" is missing without it, and nothing moves where there is room.
        #expect(!OrderCoverageBarRenderer.placedNames(bar(24, minute: 720, .english), width: 272).contains { $0.kind == .regular })
        for (day, width) in [(4, 272), (7, 272), (8, 272), (24, 360), (24, 860)] as [(Int, CGFloat)] {
            let usual = bar(day, minute: 720, .english)
            #expect(OrderCoverageBarRenderer.laidOut(usual, width: width) == usual, "\(day) at \(width)")
        }
    }

    @Test("No name leaves its piece, none lies on another or touches the pin of now, at any minute, width and in both languages")
    func neverUnderNow() {
        for localizer in Self.languages {
            for (day, width) in [(4, 272), (7, 272), (8, 272), (24, 272), (8, 560), (24, 560), (8, 860), (24, 180)] as [(Int, CGFloat)] {
                let m = OrderCoverageBarRenderer.barMetrics(forWidth: width)
                // Pin occupies y = barTop - 3 ..< barTop + 4 (4 pt into the bar); 11 pt names sit centered at barTop + barHeight / 2.
                let pinBottomInsideBar: CGFloat = 4.0
                for minute in stride(from: 5, to: 1_195, by: 10) {
                    let bar = bar(day, minute: minute, localizer)
                    let names = OrderCoverageBarRenderer.placedNames(bar, width: width)
                    for name in names {
                        let seg = bar.segments[name.segmentIndex]
                        #expect(seg.kind == name.kind)
                        let gap: CGFloat = name.segmentIndex == bar.segments.count - 1 ? 0 : m.segmentGap
                        #expect(CGFloat(seg.from) * width <= name.x + 0.01 && CGFloat(seg.to) * width - gap >= name.x + name.width - 0.01, "\(name.label) leaves its piece")
                        // Vertically centered 11 pt ink has top at least ~6 pt below bar top, strictly clear of the 4 pt pin.
                        let nameInkTopInsideBar = m.barHeight * 0.5 - ceil(name.font.capHeight) * 0.5
                        #expect(nameInkTopInsideBar > pinBottomInsideBar + 1.0, "\(name.label) must stay strictly below the pin of now")
                    }
                    for (left, right) in zip(names, names.dropFirst()) {
                        #expect(left.x + left.width <= right.x + 0.01, "\(left.label) overlaps \(right.label)")
                    }
                }
            }
        }
    }

    @Test("Beside the head of the hours nothing lies on anything else: a narrow column shortens the date, and Closes early stays")
    func headOfTheHours() throws {
        for localizer in Self.languages {
            let phrases = TradingPhrases(localizer: localizer, today: TradeDate(year: 2026, month: 12, day: 24))
            let short = phrases.day(TradeDate(year: 2026, month: 12, day: 24))
            let whole = localizer.format("ticket.hours.tradeDate", short)
            for early in ["", localizer.string("ticket.hours.closesEarly")] {
                let head = FormHoursHeaderView(
                    titleText: localizer.string("ticket.hours.title"), tradeDateTexts: [whole, short], closesEarlyText: early, theme: .default
                )
                #expect(head.places(width: 330).date?.text == whole, "the narrowest order window has room for all of it")
                for width in stride(from: 130, through: 560, by: 5) as StrideThrough<CGFloat> {
                    let places = head.places(width: width)
                    let row = [places.title, places.early, places.date?.rect].compactMap(\.self)
                    #expect(row.allSatisfy { $0.minX >= 0 && $0.maxX <= width && $0.width > 20 })
                    #expect(zip(row, row.dropFirst()).allSatisfy { $0.maxX + 7 <= $1.minX }, "\(row) in \(width)")
                    #expect((places.early == nil) == early.isEmpty)
                }
            }
        }
    }

    @Test("Under the bar of a day that closes early stand 8 PM, 4 AM, 9:30, 1 PM, 5 PM and 8 PM")
    func ticks() {
        for localizer in Self.languages {
            let bar = bar(24, minute: 762, localizer)
            let placed = OrderCoverageBarRenderer.placedTicks(bar.ticks, over: bar.segments.map(\.kind), width: 272, font: KeelTypography.systemFont(ofSize: 9.5, tabularDigits: true))
            #expect(placed.prefix(6).map(\.label) == ["8 PM", "4 AM", "9:30", "1 PM", "5 PM", "8 PM"])
        }
    }

    @Test("In the small bar of a day that closes early the closed evening is hatched, and the hours before it are not")
    func hatching() throws {
        let bar = bar(24, minute: nil, .english)
        let closed = try #require(bar.segments.last { $0.kind == .closed })
        let after = try #require(bar.segments.first { $0.kind == .afterHours })
        // Four pixels a point, so that the lines and what is between them can be told apart.
        let scale = 4.0, size = CGSize(width: 96, height: 6)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        OrderCoverageBarRenderer.drawMini(bar, in: CGRect(origin: .zero, size: size), isDimmed: false, theme: KeelTheme())
        NSGraphicsContext.restoreGraphicsState()
        func empty(in segment: TicketCoverageBar.Segment) -> (some: Int, of: Int) {
            let from = Int((segment.from * size.width + 1.5) * scale), to = Int((segment.to * size.width - 2.5) * scale)
            return ((from..<to).count { (bitmap.colorAt(x: $0, y: Int(size.height * scale / 2))?.alphaComponent ?? 0) < 0.02 }, to - from)
        }
        let gaps = empty(in: closed)
        #expect(gaps.some > gaps.of / 3 && gaps.some < gaps.of * 9 / 10, "\(gaps)")
        #expect(empty(in: after).some == 0)
    }

    @Test("The sentence of a day that closes early is Chinese in Chinese")
    func chinese() {
        let noon = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 12, minute: 42)
        let phrases = TradingPhrases(localizer: Self.languages[1], now: noon)
        for choice in [TradingHoursChoice.regular, .extended] {
            for text in [Self.schedule.statusSentence(choice: choice, now: noon), Self.schedule.hint(for: choice, on: TradeDate(year: 2026, month: 12, day: 24))] {
                let shown = phrases.text(text)
                #expect(!shown.contains("early") && !shown.contains("Ends") && !shown.contains("hours"), "\(shown)")
                #expect(shown.contains(choice == .regular ? "1:00 PM" : "5:00 PM"), "\(shown)")
            }
        }
    }

    /// The day of December and the hour: the evening before, the short day from night to evening, the holiday, the Sunday after it, a usual day.
    nonisolated private static let hoursAround: [[Int]] = [
        [23, 20], [23, 21], [24, 3], [24, 8], [24, 12], [24, 14], [24, 18], [25, 12], [27, 21], [28, 12],
    ]

    @Test("No status of the days around it keeps an English word in Chinese", arguments: hoursAround)
    func everyStatusIsChinese(at: [Int]) {
        let now = TradeDate(year: 2026, month: 12, day: at[0]).easternDate(hour: at[1], minute: 20)
        let phrases = TradingPhrases(localizer: Self.languages[1], now: now)
        for choice in [TradingHoursChoice.regular, .extended, .always] {
            for tif in [TimeInForce.day, .gtc] {
                let said = Self.schedule.statusSentence(choice: choice, tif: tif, now: now)
                let shown = phrases.text(said)
                let words = shown.matches(of: #/[A-Za-z]{3,}/#).map { String($0.output) }.filter { !["GTC", "IBKR", "DAY"].contains($0) }
                #expect(words.isEmpty, "\(said) -> \(shown)")
            }
            let hint = Self.schedule.hint(for: choice, on: Self.schedule.workingDay(for: choice, from: now))
            #expect(phrases.text(hint) != hint, "\(hint)")
        }
    }
}
