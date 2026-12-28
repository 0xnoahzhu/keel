import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelUI

/// A214: names and seams go where the shading is cut, and the pictures of it.
@Suite("KeelUI A214: the shading is cut where the session changes")
@MainActor
struct SessionBandCutsA214UITests {
    private static let labels: [SessionKind: String] = [
        .weekend: "Weekend", .early: "Early", .overnight: "Overnight", .pre: "Pre-market", .regular: "Regular", .after: "After-hours",
    ]

    /// Candles as IBKR sends them: the first of a day from 8:00 PM, the next ones on the hours of the length in universal time.
    static func bars(_ interval: BarInterval, days: Int, last: TradeDate = TradeDate(year: 2026, month: 12, day: 11)) -> [Bar] {
        let schedule = SessionSchedule.usEquities, step = Double(interval.durationSeconds ?? 3_600)
        var bars: [Bar] = [], day = last.addingCalendarDays(1 - days)
        while day <= last {
            if schedule.isTradingDay(day), day.weekday != .monday {
                var start = day.addingCalendarDays(-1).easternDate(minuteOfDay: 1_200)
                let end = day.easternDate(minuteOfDay: 1_200)
                while start < end {
                    let place = Double(bars.count), open = 186 + sin(place * 0.28) * 3.2, close = open + cos(place * 0.9) * 1.1
                    bars.append(Bar(
                        timestamp: start, open: open, high: max(open, close) + 0.7, low: min(open, close) - 0.6, close: close,
                        volume: 14_000 + (bars.count % 7) * 2_500, interval: interval, session: schedule.session(at: start).rawValue
                    ))
                    start = Date(timeIntervalSince1970: (floor(start.timeIntervalSince1970 / step) + 1) * step)
                }
            }
            day = day.addingCalendarDays(1)
        }
        return bars
    }

    private func model(_ bars: [Bar], part: ChartPart? = nil) -> ChartCanvasModel {
        var model = ChartCanvasModel(
            bars: bars, interval: bars[0].interval, showsSessionBands: true, sessionLabels: Self.labels, schedule: .usEquities
        )
        model.part = part
        model.extendedHours = true
        return model
    }

    @Test("The name of a session stands at its first minute, inside the candle", arguments: [ChartStyle.full, .tile, .order])
    func names(style: ChartStyle) throws {
        let bars = Self.bars(.hour4, days: 1), size = CGSize(width: 900, height: 320)
        let layout = ChartResolvedLayout.build(model: model(bars), style: style, size: size), frame = layout.frame
        let words = ChartOverlays.hourWords(model: model(bars), layout: layout)
        func start(_ place: Double) -> Double { frame.x(forBarAt: 0) + (place - 0.5) * frame.step }
        for (name, place) in [("Overnight", 1 / 3.0), ("Pre-market", 2.25), ("After-hours", 5.25)] {
            let word = try #require(words.first { $0.word.text == name }?.word, "\(name)")
            #expect(abs(Double(word.rect.minX) - 4 - start(place)) < 0.11, "\(name): \(word.rect.minX), \(start(place))")
        }
    }

    @Test("The preview draws its seams and names, regular hours among them, at the same places")
    func stage() throws {
        let bars = Self.bars(.hour4, days: 1), size = CGSize(width: 900, height: 232)
        let layout = ChartResolvedLayout.build(model: model(bars), style: .stage, size: size), frame = layout.frame
        let plan = ChartOverlays.plan(model: model(bars), layout: layout)
        let seams = plan.stageSessionSeamXs.map { (Double($0) - frame.x(forBarAt: 0)) / frame.step + 0.5 }
        #expect(seams.count == 4, "\(seams)")
        for (found, wanted) in zip(seams, [1 / 3.0, 2.25, 3.625, 5.25]) { #expect(abs(found - wanted) < 0.01, "\(seams)") }
        #expect(plan.sessionHeaders.contains { $0.text == "Regular" && abs((Double($0.rect.minX) - 6 - frame.x(forBarAt: 0)) / frame.step + 0.5 - 3.625) < 0.01 })
        // Every seam but the one between two shaded sessions is an edge of the shading.
        for band in frame.bands where band.session == .pre { #expect(abs(band.x + band.width - Double(plan.stageSessionSeamXs[2])) < 0.11) }
    }

    @Test("Pictures of 4 hours and 1 hour, very narrow and very wide candles, dark and light")
    func pictures() throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (interval, name, days, wide) in [(BarInterval.hour4, "4h", 60, 9.0), (.hour1, "1h", 18, 22.0)] {
            let all = Self.bars(interval, days: days), end = Double(all.count)
            for (zoom, count) in [("narrow", min(end, 260)), ("usual", 60.0), ("wide", wide)] {
                for (style, tag, size) in [(ChartStyle.full, "full", CGSize(width: 1_100, height: 420)), (.tile, "tile", CGSize(width: 520, height: 260)), (.stage, "stage", CGSize(width: 520, height: 232))] {
                    for (look, theme) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
                        let view = ChartCanvasView(model: model(all, part: ChartPart(left: end - count, count: count + 1)), style: style, theme: .default)
                        view.frame = CGRect(origin: .zero, size: size)
                        view.layoutSubtreeIfNeeded()
                        let png = try OffscreenRenderer.renderPNGData(view: view, appearance: look)
                        try png.write(to: folder.appendingPathComponent("a214-\(name)-\(zoom)-\(tag)-\(theme).png"))
                    }
                }
            }
        }
    }
}
