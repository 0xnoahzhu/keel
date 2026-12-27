import AppKit
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A196 UI tests: `ChartDateWords`, `ChartWords.dayWords`, `ChartOverlays`, narrow tile,
/// crosshair calendar date, and `a196-*` before/after pictures in `.build/pictures-of-mine/`.
@Suite("KeelUI A196: Weekend dates in ChartDateWords, ChartWords, ChartOverlays, and tiles")
@MainActor
struct WeekendDatesA196UITests {
    private static let ibkr = SessionSchedule.usEquities
    private static let enDash = "\u{2013}"
    private static let zhMonth = "\u{6708}"
    private static let zhDay = "\u{65E5}"

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TradeDate {
        TradeDate(year: year, month: month, day: day)
    }

    private static func fourHourReportBars() -> [Bar] {
        // Two weeks up to Saturday Dec 26, 2026 noon ET (Christmas Friday Dec 25 -> Weekend Dec 26-27).
        var bars: [Bar] = []
        var cursor = Self.day(2026, 12, 14).easternDate(hour: 9, minute: 30)
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        var idx = 0
        while cursor <= satNoon {
            let sess = Self.ibkr.session(at: cursor)
            if sess != .closed {
                let open = 186.0 + sin(Double(idx) * 0.28) * 3.2
                let close = open + cos(Double(idx) * 0.45) * 1.1
                bars.append(Bar(
                    timestamp: cursor,
                    open: open,
                    high: max(open, close) + 0.7,
                    low: min(open, close) - 0.6,
                    close: close,
                    volume: 14_000 + (idx % 7) * 2_500,
                    interval: .hour4,
                    session: sess.rawValue
                ))
                idx += 1
                cursor = Date(timeIntervalSince1970: (floor((cursor.timeIntervalSince1970 + 1e-6) / 14_400.0) + 1.0) * 14_400.0)
            } else {
                cursor = cursor.addingTimeInterval(3_600)
            }
        }
        return bars
    }

    // MARK: - 1. ChartDateWords bilingual weekend formatting

    @Test("ChartDateWords formats English and Chinese weekend ranges without cutting")
    func chartDateWordsBilingual() {
        let en = ChartDateWords(localeIdentifier: nil)
        let zh = ChartDateWords(localeIdentifier: "zh-Hans")

        #expect(en.shown("Dec 26\(Self.enDash)27") == "Dec 26\(Self.enDash)27")
        #expect(en.shown("Jan 30\(Self.enDash)31") == "Jan 30\(Self.enDash)31")
        #expect(en.shown("Oct 31\(Self.enDash)Nov 1") == "Oct 31\(Self.enDash)Nov 1")

        // Chinese: 12M26-27D, 1M30-31D, 10M31D-11M1D
        #expect(zh.shown("Dec 26\(Self.enDash)27") == "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)")
        #expect(zh.shown("Jan 30\(Self.enDash)31") == "1\(Self.zhMonth)30\(Self.enDash)31\(Self.zhDay)")
        #expect(zh.shown("Oct 31\(Self.enDash)Nov 1") == "10\(Self.zhMonth)31\(Self.zhDay)\(Self.enDash)11\(Self.zhMonth)1\(Self.zhDay)")
    }

    // MARK: - 2. Top separator word + X-axis tick on 4h report chart (English & Chinese)

    @Test("4h report chart shows Weekend with Dec 26-27 below it and on axis (en & zh-Hans), never Dec 28", arguments: [
        ("en", "Weekend", "Dec 26\u{2013}27", "Dec 28"),
        ("zh-Hans", "\u{5468}\u{672B}", "12\u{6708}26\u{2013}27\u{65E5}", "12\u{6708}28\u{65E5}")
    ])
    func fourHourReportChartTopAndAxisLabels(locale: String, weekendWord: String, expectedDate: String, forbiddenMonday: String) {
        let bars = Self.fourHourReportBars()
        var model = ChartCanvasModel(
            bars: bars,
            interval: .hour4,
            showsSessionBands: true,
            sessionLabels: [.weekend: weekendWord, .overnight: "Overnight", .pre: "Pre-market", .after: "After-hours"],
            schedule: Self.ibkr,
            showsVolume: true
        )
        model.extendedHours = true
        model.today = Self.day(2026, 12, 28)
        model = model.withDates(inLocale: locale)

        let layout = ChartResolvedLayout.build(model: model, style: .full, size: CGSize(width: 1_100, height: 420))
        let topWords = ChartOverlays.dayWords(model: model, layout: layout).map(\.text)
        let plan = ChartOverlays.plan(model: model, layout: layout)
        let axisWords = plan.timeAxisTicks.map(\.text)

        #expect(topWords.contains(expectedDate), "[\(locale)] Top words must contain '\(expectedDate)', got \(topWords)")
        #expect(axisWords.contains(expectedDate), "[\(locale)] Axis ticks must contain '\(expectedDate)', got \(axisWords)")
        #expect(!topWords.contains(forbiddenMonday), "[\(locale)] Top words must not show Monday '\(forbiddenMonday)', got \(topWords)")
        #expect(!axisWords.contains(forbiddenMonday), "[\(locale)] Axis ticks must not show Monday '\(forbiddenMonday)', got \(axisWords)")
    }

    // MARK: - 3. Narrow tile uses short form and never overlaps or clips

    @Test("Narrow tile uses short form when full weekend range cannot fit, never clips, never shows Monday")
    func narrowTileUsesShortFormWithoutClipping() {
        let dstSchedule = SessionSchedule.usEquities.applying(
            weekendTrading: WeekendTrading(firstFriday: Self.day(2026, 10, 30), sundayEarlyStartMinute: 1_080)
        )
        var bars: [Bar] = []
        // Short Friday afternoon + 6-bar Oct 31-Nov 1 weekend (too narrow for full "Oct 31-Nov 1" at width 280,
        // wide enough for short form "Oct 31" beside "Nov 2") + Monday Nov 2 morning.
        for h in [14, 15, 16, 17, 18, 19] {
            bars.append(Bar(timestamp: Self.day(2026, 10, 30).easternDate(hour: h, minute: 0), open: 185, high: 186, low: 184, close: 185.5, volume: 500, interval: .hour1, session: dstSchedule.session(at: Self.day(2026, 10, 30).easternDate(hour: h, minute: 0)).rawValue))
        }
        for dt in [
            Self.day(2026, 10, 30).easternDate(hour: 20, minute: 0),
            Self.day(2026, 10, 31).easternDate(hour: 8, minute: 0),
            Self.day(2026, 10, 31).easternDate(hour: 16, minute: 0),
            Self.day(2026, 11, 1).easternDate(hour: 8, minute: 0),
            Self.day(2026, 11, 1).easternDate(hour: 14, minute: 0),
            Self.day(2026, 11, 1).easternDate(hour: 18, minute: 0)
        ] {
            bars.append(Bar(timestamp: dt, open: 185, high: 186, low: 184, close: 185.2, volume: 200, interval: .hour1, session: SessionKind.weekend.rawValue))
        }
        for h in [21, 22, 23] {
            bars.append(Bar(timestamp: Self.day(2026, 11, 1).easternDate(hour: h, minute: 0), open: 185, high: 186, low: 184, close: 185.4, volume: 400, interval: .hour1, session: SessionKind.overnight.rawValue))
        }
        for h in [0, 4, 9, 10, 11, 12] {
            bars.append(Bar(timestamp: Self.day(2026, 11, 2).easternDate(hour: h, minute: 0), open: 186, high: 187, low: 185, close: 186.5, volume: 800, interval: .hour1, session: dstSchedule.session(at: Self.day(2026, 11, 2).easternDate(hour: h, minute: 0)).rawValue))
        }

        var model = ChartCanvasModel(
            bars: bars,
            interval: .hour1,
            showsSessionBands: true,
            sessionLabels: [.weekend: "Weekend"],
            schedule: dstSchedule,
            showsVolume: false
        )
        model.extendedHours = true
        model.today = Self.day(2026, 11, 2)

        let size = CGSize(width: 280, height: 180)
        let layout = ChartResolvedLayout.build(model: model, style: .tile, size: size)
        let topWords = ChartOverlays.dayWords(model: model, layout: layout)
        let plan = ChartOverlays.plan(model: model, layout: layout)

        // Newest block Nov 2 must keep its label on the tile.
        #expect(plan.timeAxisTicks.map(\.text).contains("Nov 2") || topWords.map(\.text).contains("Nov 2"),
                "Newest block Nov 2 must remain visible on narrow tile; top=\(topWords.map(\.text)) axis=\(plan.timeAxisTicks.map(\.text))")
        // Verify zero overlap among topWords and among timeAxisTicks, and nothing exceeds plot/axis bounds.
        for i in 0..<topWords.count {
            #expect(topWords[i].rect.minX >= CGFloat(layout.frame.plot.minX) - 0.5)
            #expect(topWords[i].rect.maxX <= CGFloat(layout.frame.plot.maxX) + 0.5)
            for j in (i + 1)..<topWords.count {
                #expect(!topWords[i].rect.intersects(topWords[j].rect), "Top words overlap: \(topWords[i]) vs \(topWords[j])")
            }
        }
        for i in 0..<plan.timeAxisTicks.count {
            #expect(plan.timeAxisTicks[i].rect.minX >= layout.timeAxisRect.minX)
            #expect(plan.timeAxisTicks[i].rect.maxX <= layout.timeAxisRect.maxX)
            for j in (i + 1)..<plan.timeAxisTicks.count {
                #expect(!plan.timeAxisTicks[i].rect.intersects(plan.timeAxisTicks[j].rect), "Axis ticks overlap: \(plan.timeAxisTicks[i]) vs \(plan.timeAxisTicks[j])")
            }
        }
        // If weekend label fits, it must be Oct 31-Nov 1 or short form Oct 31 (never Nov 2 twice).
        let weekendTicks = plan.timeAxisTicks.filter { $0.text.hasPrefix("Oct 31") }
        let weekendTops = topWords.filter { $0.text.hasPrefix("Oct 31") }
        #expect(!weekendTicks.isEmpty || !weekendTops.isEmpty,
                "Expected Oct 31 or Oct 31-Nov 1 on narrow tile; top=\(topWords.map(\.text)) axis=\(plan.timeAxisTicks.map(\.text))")
    }

    // MARK: - 4. Crosshair on a Saturday candle says Sat, Dec 26 (never Monday)

    @Test("Crosshair time pill on a Saturday candle shows Sat, Dec 26, never Monday Dec 28")
    func crosshairOnSaturdayShowsCalendarDate() throws {
        let bars = Self.fourHourReportBars()
        let satIdx = try #require(bars.lastIndex { EasternWallTime(date: $0.timestamp).calendarDate == Self.day(2026, 12, 26) })
        var model = ChartCanvasModel(
            bars: bars,
            interval: .hour4,
            showsSessionBands: true,
            sessionLabels: [.weekend: "Weekend"],
            schedule: Self.ibkr,
            crosshair: .barAndPrice(barIndex: satIdx, price: bars[satIdx].close)
        )
        model.extendedHours = true
        model.today = Self.day(2026, 12, 28)

        let layout = ChartResolvedLayout.build(model: model, style: .full, size: CGSize(width: 1_100, height: 420))
        let plan = ChartOverlays.plan(model: model, layout: layout)
        let pill = try #require(plan.timeAxisPills.first?.primaryText)
        #expect(pill.contains("Sat, Dec 26"), "Crosshair on Saturday candle must say Sat, Dec 26; got '\(pill)'")
        #expect(!pill.contains("Dec 28"), "Crosshair must never say Monday Dec 28; got '\(pill)'")
    }

    // MARK: - 5. Render before/after pictures into .build/pictures-of-mine/

    @Test("Render a196-4h before/after pictures (dark/light, en/zh-Hans), 5m chart, and tile")
    func renderA196Pictures() throws {
        let env = ProcessInfo.processInfo.environment
        let isBefore = env["KEEL_A196_BEFORE"] == "1"
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let bars4h = Self.fourHourReportBars()
        let tag = isBefore ? "before" : "after"

        for (langCode, locale, weekendWord, overnightWord, preWord, afterWord) in [
            ("en", "en", "Weekend", "Overnight", "Pre-market", "After-hours"),
            ("zh", "zh-Hans", "\u{5468}\u{672B}", "\u{591C}\u{76D8}", "\u{76D8}\u{524D}", "\u{76D8}\u{540E}")
        ] {
            var model = ChartCanvasModel(
                bars: bars4h,
                interval: .hour4,
                showsSessionBands: true,
                sessionLabels: [.weekend: weekendWord, .overnight: overnightWord, .pre: preWord, .after: afterWord],
                schedule: Self.ibkr,
                lastPrice: bars4h.last?.close,
                lastPriceIsUp: true,
                showsVolume: true
            )
            model.extendedHours = true
            model.today = Self.day(2026, 12, 28)
            model = model.withDates(inLocale: locale)

            for (appearance, themeName) in [
                (NSAppearance.Name.darkAqua, "dark"),
                (NSAppearance.Name.aqua, "light")
            ] {
                let view = ChartCanvasView(model: model, style: .full, theme: .default)
                view.frame = CGRect(x: 0, y: 0, width: 1_100, height: 420)
                view.layoutSubtreeIfNeeded()
                let png = try OffscreenRenderer.renderPNGData(view: view, appearance: appearance)
                try png.write(to: outDir.appendingPathComponent("a196-4h-\(tag)-\(langCode)-\(themeName).png"))
            }
        }

        if !isBefore {
            // 5-minute chart across Christmas weekend into Monday Dec 28
            var bars5m: [Bar] = []
            for (start, end) in [
                (Self.day(2026, 12, 24).easternDate(hour: 15, minute: 0), Self.day(2026, 12, 24).easternDate(hour: 17, minute: 0)),
                (Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), Self.day(2026, 12, 25).easternDate(hour: 22, minute: 0)),
                (Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0)),
                (Self.day(2026, 12, 27).easternDate(hour: 19, minute: 0), Self.day(2026, 12, 28).easternDate(hour: 1, minute: 0))
            ] {
                var c = start
                while c < end {
                    let s = Self.ibkr.session(at: c)
                    if s != .closed {
                        let px = 185.0 + sin(Double(bars5m.count) * 0.2) * 1.4
                        bars5m.append(Bar(timestamp: c, open: px, high: px + 0.4, low: px - 0.3, close: px + 0.15, volume: 1_200, interval: .minute5, session: s.rawValue))
                    }
                    c = c.addingTimeInterval(300)
                }
            }
            var model5m = ChartCanvasModel(
                bars: bars5m,
                interval: .minute5,
                showsSessionBands: true,
                sessionLabels: [.weekend: "Weekend", .overnight: "Overnight", .pre: "Pre-market", .after: "After-hours"],
                schedule: Self.ibkr,
                lastPrice: bars5m.last?.close,
                lastPriceIsUp: true,
                showsVolume: true
            )
            model5m.extendedHours = true
            model5m.today = Self.day(2026, 12, 28)

            for (appearance, themeName) in [(NSAppearance.Name.darkAqua, "dark"), (NSAppearance.Name.aqua, "light")] {
                let view = ChartCanvasView(model: model5m, style: .full, theme: .default)
                view.frame = CGRect(x: 0, y: 0, width: 1_100, height: 420)
                view.layoutSubtreeIfNeeded()
                let png = try OffscreenRenderer.renderPNGData(view: view, appearance: appearance)
                try png.write(to: outDir.appendingPathComponent("a196-5m-\(themeName).png"))

                // Narrow tile showing weekend + Monday
                let tile = ChartCanvasView(model: model5m, style: .tile, theme: .default)
                tile.frame = CGRect(x: 0, y: 0, width: 340, height: 220)
                tile.layoutSubtreeIfNeeded()
                let tilePng = try OffscreenRenderer.renderPNGData(view: tile, appearance: appearance)
                try tilePng.write(to: outDir.appendingPathComponent("a196-tile-\(themeName).png"))
            }
        }
    }
}
