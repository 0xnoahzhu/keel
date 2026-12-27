import AppKit
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A196 non-weekend byte-for-byte parity harness.
///
/// Uses only APIs present on base commit `dbdbcb28` and does nothing unless `KEEL_A196_PARITY` names
/// an output directory. Writes deterministic text dumps (ticks, separators, bands, and placed words)
/// and PNG renders for every non-weekend chart combination, Peek stage (`1D 5D 1M 1Y`), and weekday
/// `LockChart` so outputs from this commit and `dbdbcb28` can be compared byte for byte.
@Suite("KeelUI A196: Non-weekend parity dump")
@MainActor
struct ChartsWithoutWeekendParityA196Tests {
    private static let fixedDay = TradeDate(year: 2026, month: 12, day: 17) // Thursday
    private static let fixedNow = fixedDay.easternDate(hour: 15, minute: 30)
    private static let fixedEveningNow = fixedDay.easternDate(hour: 21, minute: 30)
    private static let noEarlySchedule = SessionSchedule(profile: .usEquities, hasEarlySession: false)

    private static let intervals: [(tag: String, interval: BarInterval)] = [
        ("1min", .minute1),
        ("2min", .minute2),
        ("3min", .minute3),
        ("5min", .minute5),
        ("10min", .minute10),
        ("15min", .minute15),
        ("20min", .minute20),
        ("30min", .minute30),
        ("1h", .hour1),
        ("4h", .hour4),
        ("1day", .day1),
        ("1week", .week1),
        ("1month", .month1)
    ]

    private static let widths: [Int] = [320, 480, 700, 1_100, 1_450]

    private static let styles: [(tag: String, style: ChartStyle, height: CGFloat)] = [
        ("full", .full, 380),
        ("tile", .tile, 220),
        ("order", .order, 320),
        ("stage", .stage, 232),
        ("lock", .lock, 420)
    ]

    private static let languages: [(tag: String, locale: String, lang: SupportedLanguage, sessions: [SessionKind: String])] = [
        (
            "en", "en", .english,
            [.overnight: "Overnight", .pre: "Pre-market", .regular: "Regular", .after: "After-hours"]
        ),
        (
            "zh", "zh-Hans", .simplifiedChinese,
            [
                .overnight: "\u{591C}\u{76D8}",
                .pre: "\u{76D8}\u{524D}",
                .regular: "\u{76D8}\u{4E2D}",
                .after: "\u{76D8}\u{540E}"
            ]
        )
    ]

    private static let modes: [(tag: String, extendedHours: Bool, schedule: SessionSchedule)] = [
        ("extOff", false, .usEquities),
        ("noEarly", true, noEarlySchedule)
    ]

    // MARK: - Deterministic Bar Builders

    private static func makeBar(timestamp: Date, index: Int, interval: BarInterval, session: SessionKind) -> Bar {
        let base = 185.0 + sin(Double(index) * 0.23) * 4.5 + cos(Double(index) * 0.07) * 2.0
        let delta = sin(Double(index) * 0.61) * 0.85
        let open = (base * 100.0).rounded() / 100.0
        let close = ((base + delta) * 100.0).rounded() / 100.0
        let high = (max(open, close) + 0.55 + Double(index % 4) * 0.1).roundedToCents()
        let low = (min(open, close) - 0.50 - Double(index % 3) * 0.1).roundedToCents()
        let volume = 1_500 + (index % 11) * 420
        return Bar(
            timestamp: timestamp,
            open: open,
            high: high,
            low: low,
            close: close,
            volume: volume,
            interval: interval,
            session: session.rawValue
        )
    }

    private static func targetCount(for interval: BarInterval) -> Int {
        switch interval {
        case .minute1: return 280
        case .minute2, .minute3, .minute5: return 240
        case .minute10, .minute15, .minute20, .minute30: return 190
        case .hour1, .hour4: return 150
        case .day1: return 140
        case .week1: return 104
        case .month1: return 48
        default: return 120
        }
    }

    private static func generateBars(
        interval: BarInterval,
        extendedHours: Bool,
        schedule: SessionSchedule,
        endingAt endMoment: Date = fixedNow
    ) -> [Bar] {
        let count = targetCount(for: interval)
        if !interval.isIntraday {
            return generateLongerBars(interval: interval, count: count, schedule: schedule)
        }
        let stepSeconds = Double(interval.durationSeconds ?? 300)
        var timestamps: [(Date, SessionKind)] = []
        timestamps.reserveCapacity(count)

        let endEpoch = floor(endMoment.timeIntervalSince1970 / stepSeconds) * stepSeconds
        var cursor = Date(timeIntervalSince1970: endEpoch)
        var guardSteps = 0
        let maxSteps = 200_000
        while timestamps.count < count && guardSteps < maxSteps {
            guardSteps += 1
            let session = schedule.session(at: cursor)
            let keep: Bool
            if extendedHours {
                keep = session != .closed && session != .weekend
            } else {
                keep = session == .regular
            }
            if keep {
                timestamps.append((cursor, session))
            }
            cursor = cursor.addingTimeInterval(-stepSeconds)
        }
        timestamps.reverse()
        return timestamps.enumerated().map { idx, item in
            makeBar(timestamp: item.0, index: idx, interval: interval, session: item.1)
        }
    }

    private static func generateLongerBars(interval: BarInterval, count: Int, schedule: SessionSchedule) -> [Bar] {
        var dates: [TradeDate] = []
        dates.reserveCapacity(count)
        switch interval {
        case .day1:
            var day = fixedDay
            while dates.count < count {
                if schedule.isTradingDay(day) {
                    dates.append(day)
                }
                day = day.addingCalendarDays(-1)
            }
        case .week1:
            var day = fixedDay
            while dates.count < count {
                var probe = day
                while !schedule.isTradingDay(probe) {
                    probe = probe.addingCalendarDays(-1)
                }
                dates.append(probe)
                day = day.addingCalendarDays(-7)
            }
        case .month1:
            var year = fixedDay.year
            var month = fixedDay.month
            while dates.count < count {
                var probe = TradeDate(year: year, month: month, day: 1)
                while !schedule.isTradingDay(probe) {
                    probe = probe.addingCalendarDays(1)
                }
                dates.append(probe)
                month -= 1
                if month < 1 {
                    month = 12
                    year -= 1
                }
            }
        default:
            break
        }
        dates.reverse()
        return dates.enumerated().map { idx, day in
            makeBar(timestamp: day.easternDate(hour: 9, minute: 30), index: idx, interval: interval, session: .regular)
        }
    }

    // MARK: - Deterministic Formatting

    private static func f2(_ v: Double) -> String {
        let clean = abs(v) < 0.005 ? 0.0 : v
        return String(format: "%.2f", clean)
    }

    private static func rectText(_ r: CGRect) -> String {
        "\(f2(Double(r.origin.x))),\(f2(Double(r.origin.y))),\(f2(Double(r.size.width))),\(f2(Double(r.size.height)))"
    }

    private static func dumpChartText(model: ChartCanvasModel, layout: ChartResolvedLayout) -> String {
        let frame = layout.frame
        let hours = ChartOverlays.hourWords(model: model, layout: layout)
        let days = ChartOverlays.dayWords(model: model, layout: layout)
        let plan = ChartOverlays.plan(model: model, layout: layout)

        var lines: [String] = []
        lines.append("frame from=\(frame.fromIndex) to=\(frame.toIndex) plot=\(f2(frame.plot.x)),\(f2(frame.plot.y)),\(f2(frame.plot.width)),\(f2(frame.plot.height))")
        lines.append("xTicks \(frame.xTicks.count)")
        for t in frame.xTicks {
            lines.append("  tick x=\(f2(t.x)) major=\(t.isMajor ? 1 : 0) bar=\(t.barIndex) label=\(t.label)")
        }
        lines.append("separators \(frame.separators.count)")
        for s in frame.separators {
            lines.append("  sep x=\(f2(s.x)) td=\(s.tradeDate.yyyymmdd) label=\(s.label)")
        }
        lines.append("bands \(frame.bands.count)")
        for b in frame.bands {
            lines.append("  band x=\(f2(b.x)) w=\(f2(b.width)) session=\(b.session.rawValue)")
        }
        lines.append("hourWords \(hours.count)")
        for item in hours {
            lines.append("  hword band=\(item.band) rect=\(rectText(item.word.rect)) text=\(item.word.text)")
        }
        lines.append("dayWords \(days.count)")
        for w in days {
            lines.append("  dword rect=\(rectText(w.rect)) text=\(w.text)")
        }
        lines.append("timeAxisTicks \(plan.timeAxisTicks.count)")
        for t in plan.timeAxisTicks {
            lines.append("  atick id=\(t.id) major=\(t.isMajor ? 1 : 0) rect=\(rectText(t.rect)) text=\(t.text)")
        }
        lines.append("sessionHeaders \(plan.sessionHeaders.count)")
        for h in plan.sessionHeaders {
            lines.append("  shdr id=\(h.id) rect=\(rectText(h.rect)) text=\(h.text)")
        }
        lines.append("placedTags \(plan.placedTags.count)")
        for tag in plan.placedTags {
            lines.append("  tag id=\(tag.id) cat=\(tag.category.rawValue) rect=\(rectText(tag.frame)) text=\(tag.text)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func dumpPeekStageText(_ stage: PeekStageViewModel) -> String {
        var lines: [String] = []
        lines.append("plot=\(f2(stage.plotBox.x)),\(f2(stage.plotBox.y)),\(f2(stage.plotBox.width)),\(f2(stage.plotBox.height))")
        lines.append("xLabels \(stage.xLabels.count)")
        for l in stage.xLabels {
            lines.append("  xlabel x=\(f2(l.x)) label=\(l.label)")
        }
        lines.append("separatorPaths \(stage.separatorPaths.count)")
        for p in stage.separatorPaths {
            lines.append("  seppath \(p)")
        }
        lines.append("bands \(stage.bands.count)")
        for b in stage.bands {
            lines.append("  band x=\(f2(b.x)) w=\(f2(b.width)) session=\(b.session.rawValue)")
        }
        lines.append("sessionHeaders \(stage.sessionHeaders.count)")
        for h in stage.sessionHeaders {
            lines.append("  shdr x=\(f2(h.x)) full=\(h.isFullNameVisible ? 1 : 0) label=\(h.label)")
        }
        if let frame = stage.frame {
            lines.append("frame.xTicks \(frame.xTicks.count)")
            for t in frame.xTicks {
                lines.append("  tick x=\(f2(t.x)) major=\(t.isMajor ? 1 : 0) bar=\(t.barIndex) label=\(t.label)")
            }
            lines.append("frame.separators \(frame.separators.count)")
            for s in frame.separators {
                lines.append("  sep x=\(f2(s.x)) td=\(s.tradeDate.yyyymmdd) label=\(s.label)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func dumpLockChartText(_ chart: LockChart) -> String {
        var lines: [String] = []
        lines.append("now pos=\(f2(chart.now.position)) text=\(chart.now.text)")
        if let last = chart.lastPrice {
            lines.append("lastPrice pos=\(f2(last.position)) text=\(last.text)")
        }
        lines.append("hours \(chart.hours.count)")
        for h in chart.hours {
            lines.append("  hour pos=\(f2(h.position)) text=\(h.text)")
        }
        lines.append("prices \(chart.prices.count)")
        for p in chart.prices {
            lines.append("  price pos=\(f2(p.position)) text=\(p.text)")
        }
        lines.append("candles \(chart.candles.count)")
        for c in chart.candles {
            lines.append("  candle x=\(f2(c.x)) bt=\(f2(c.bodyTop)) bb=\(f2(c.bodyBottom)) wt=\(f2(c.wickTop)) wb=\(f2(c.wickBottom)) up=\(c.isRising ? 1 : 0)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Minimal Deterministic Renderers for PeekStageViewModel and LockChart

    private final class PeekStageParityView: NSView {
        let stage: PeekStageViewModel
        init(stage: PeekStageViewModel, frame: CGRect) {
            self.stage = stage
            super.init(frame: frame)
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.setFill()
            bounds.fill()
            let plot = CGRect(x: stage.plotBox.x, y: stage.plotBox.y, width: stage.plotBox.width, height: stage.plotBox.height)
            NSColor(white: 0.14, alpha: 1.0).setFill()
            for band in stage.bands {
                CGRect(x: band.x, y: plot.minY, width: band.width, height: plot.height).fill()
            }
            let font = KeelTypography.systemFont(ofSize: 11, weight: .regular)
            for label in stage.xLabels {
                let w = ceil(KeelTypography.measureSingleLine(label.label, font: font).width) + 4
                let rect = CGRect(x: CGFloat(label.x) - w * 0.5, y: plot.maxY + 6, width: w, height: 14)
                KeelTypography.drawSingleLine(label.label, in: rect, font: font, color: .white, alignment: .center)
            }
        }
    }

    private final class LockChartParityView: NSView {
        let chart: LockChart
        let plotHeight: CGFloat
        init(chart: LockChart, width: CGFloat, height: CGFloat) {
            self.chart = chart
            self.plotHeight = height - 36
            super.init(frame: CGRect(x: 0, y: 0, width: width, height: height))
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.setFill()
            bounds.fill()
            NSColor(white: 0.25, alpha: 1.0).setStroke()
            for h in chart.hours {
                let x = floor(CGFloat(h.position)) + 0.5
                let path = NSBezierPath()
                path.move(to: CGPoint(x: x, y: 0))
                path.line(to: CGPoint(x: x, y: plotHeight))
                path.stroke()
            }
            for c in chart.candles {
                let color: NSColor = c.isRising ? .systemGreen : .systemRed
                color.setFill()
                CGRect(x: CGFloat(c.x) - 4, y: CGFloat(c.bodyTop), width: 8, height: max(1, CGFloat(c.bodyBottom - c.bodyTop))).fill()
            }
            let font = KeelTypography.systemFont(ofSize: 11, weight: .regular)
            for h in chart.hours where !h.text.isEmpty {
                let w = max(64, ceil(KeelTypography.measureSingleLine(h.text, font: font).width) + 4)
                let rect = CGRect(x: CGFloat(h.position) - w * 0.5, y: plotHeight + 11, width: w, height: 14)
                KeelTypography.drawSingleLine(h.text, in: rect, font: font, color: .white, alignment: .center)
            }
        }
    }

    // MARK: - Main Entry Point

    @Test("Dump deterministic non-weekend chart, Peek stage, and LockChart parity outputs when KEEL_A196_PARITY is set")
    func dumpNonWeekendParityWhenRequested() throws {
        guard let rawDir = ProcessInfo.processInfo.environment["KEEL_A196_PARITY"], !rawDir.isEmpty else {
            return
        }
        let outDir = URL(fileURLWithPath: rawDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Precompute deterministic bar series once per (mode, interval).
        var seriesCache: [String: [Bar]] = [:]
        for mode in Self.modes {
            for iv in Self.intervals {
                let key = "\(mode.tag)_\(iv.tag)"
                seriesCache[key] = Self.generateBars(
                    interval: iv.interval,
                    extendedHours: mode.extendedHours,
                    schedule: mode.schedule
                )
            }
        }

        // 1. All chart combinations: intervals x widths x scroll x languages x styles x modes.
        for mode in Self.modes {
            for iv in Self.intervals {
                let bars = seriesCache["\(mode.tag)_\(iv.tag)"] ?? []
                let lastClose = bars.last?.close
                let prevClose = bars.first?.open
                let backCount = min(Double(bars.count) * 0.5, 80.0)
                let backRight = max(backCount, Double(bars.count) - Double(bars.count) * 0.40)
                let backLeft = max(0.0, backRight - backCount)
                let backPart = ChartPart(left: backLeft, count: backCount)
                let backRangeLo = min(max(0, Int(floor(backLeft))), max(0, bars.count - 1))
                let backRangeHi = min(max(backRangeLo, Int(ceil(backRight)) - 1), max(0, bars.count - 1))

                for scrollTag in ["now", "back40"] {
                    for lang in Self.languages {
                        for styleItem in Self.styles {
                            var model = ChartCanvasModel(
                                bars: bars,
                                interval: iv.interval,
                                seriesMode: styleItem.style == .stage ? .line : .candles,
                                showsSessionBands: mode.extendedHours && iv.interval.isIntraday,
                                sessionLabels: lang.sessions,
                                schedule: mode.schedule,
                                previousClose: prevClose,
                                lastPrice: lastClose,
                                lastPriceIsUp: true,
                                showsVolume: styleItem.style == .full || styleItem.style == .order
                            )
                            model.extendedHours = mode.extendedHours
                            model.today = Self.fixedDay
                            if scrollTag == "back40" {
                                model.part = backPart
                                model.visibleRange = backRangeLo...backRangeHi
                            }
                            model = model.withDates(inLocale: lang.locale)

                            for width in Self.widths {
                                let size = CGSize(width: CGFloat(width), height: styleItem.height)
                                let layout = ChartResolvedLayout.build(model: model, style: styleItem.style, size: size)
                                let baseName = "chart_\(mode.tag)_\(iv.tag)_w\(width)_\(scrollTag)_\(lang.tag)_\(styleItem.tag)"

                                let text = Self.dumpChartText(model: model, layout: layout)
                                try Data(text.utf8).write(to: outDir.appendingPathComponent("\(baseName).txt"))

                                let view = ChartCanvasView(model: model, style: styleItem.style, theme: .default)
                                view.frame = CGRect(origin: .zero, size: size)
                                view.layoutSubtreeIfNeeded()
                                let png = try OffscreenRenderer.renderPNGData(view: view, appearance: .darkAqua, scale: 1.0)
                                try png.write(to: outDir.appendingPathComponent("\(baseName).png"))
                            }
                        }
                    }
                }
            }
        }

        // 2. Peek stage for 1D, 5D, 1M, 1Y on a weekday.
        let peekRanges: [(tag: String, range: PeekChartRange)] = [
            ("1d", .oneDay),
            ("5d", .fiveDays),
            ("1mo", .oneMonth),
            ("1y", .oneYear)
        ]
        for mode in Self.modes {
            for item in peekRanges {
                let range = item.range
                let bars = Self.generateBars(
                    interval: range.barInterval,
                    extendedHours: mode.extendedHours,
                    schedule: mode.schedule
                )
                let rawStage = PeekStageBuilder.buildPriceStage(
                    bars: bars,
                    range: range,
                    mode: range.chartMode,
                    interval: range.barInterval,
                    levels: [],
                    currentTradeDate: Self.fixedDay,
                    schedule: mode.schedule
                )
                for lang in Self.languages {
                    let wording = PeekWording(localizer: Localizer(language: lang.lang), now: Self.fixedNow)
                    let localized = wording.stage(rawStage)
                    let baseName = "peek_\(mode.tag)_\(item.tag)_\(lang.tag)"

                    let text = Self.dumpPeekStageText(localized)
                    try Data(text.utf8).write(to: outDir.appendingPathComponent("\(baseName).txt"))

                    let view = PeekStageParityView(stage: localized, frame: CGRect(x: 0, y: 0, width: 488, height: 232))
                    let png = try OffscreenRenderer.renderPNGData(view: view, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(baseName).png"))
                }
            }
        }

        // 3. Lock screen chart (`LockChart`) on a weekday (afternoon + weekday evening across 8 PM trade-date turn).
        for mode in Self.modes {
            let lockWindows: [(tag: String, now: Date, bars: [Bar])] = [
                ("day", Self.fixedNow, seriesCache["\(mode.tag)_15min"] ?? []),
                ("eve", Self.fixedEveningNow, Self.generateBars(
                    interval: .minute15,
                    extendedHours: mode.extendedHours,
                    schedule: mode.schedule,
                    endingAt: Self.fixedEveningNow
                ))
            ]
            for window in lockWindows {
                let lastPrice = window.bars.last?.close
                for lang in Self.languages {
                    let phrases = TradingPhrases(localizer: Localizer(language: lang.lang), now: window.now)
                    for width in Self.widths {
                        let chart = LockChart(
                            bars: window.bars,
                            lastPrice: lastPrice,
                            closesLastCandle: true,
                            now: window.now,
                            width: Double(width),
                            height: 384,
                            dayName: phrases.shortDay
                        )
                        let baseName = "lock_\(mode.tag)_\(window.tag)_w\(width)_\(lang.tag)"

                        let text = Self.dumpLockChartText(chart)
                        try Data(text.utf8).write(to: outDir.appendingPathComponent("\(baseName).txt"))

                        let view = LockChartParityView(chart: chart, width: CGFloat(width), height: 420)
                        let png = try OffscreenRenderer.renderPNGData(view: view, appearance: .darkAqua, scale: 1.0)
                        try png.write(to: outDir.appendingPathComponent("\(baseName).png"))
                    }
                }
            }
        }
    }
}

private extension Double {
    func roundedToCents() -> Double {
        (self * 100.0).rounded() / 100.0
    }
}
