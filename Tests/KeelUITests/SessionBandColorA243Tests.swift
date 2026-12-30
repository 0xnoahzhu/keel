import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelUI

/// Step A243: measures rendered pixel colours inside a non-regular session band and beside it (plain ground),
/// in dark and light, normal and Increase Contrast, across every chart style (`ChartStyle`).
@Suite("KeelUI A243 — faint session band ground colour across all chart styles")
@MainActor
struct SessionBandColorA243Tests {
    private struct RGB: Equatable, CustomStringConvertible {
        let r: Int
        let g: Int
        let b: Int

        var description: String {
            String(format: "#%02X%02X%02X", r, g, b)
        }

        func blended(veil: Double, alpha: Double) -> RGB {
            RGB(
                r: Int((Double(r) * (1 - alpha) + veil * alpha).rounded()),
                g: Int((Double(g) * (1 - alpha) + veil * alpha).rounded()),
                b: Int((Double(b) * (1 - alpha) + veil * alpha).rounded())
            )
        }

        func isClose(to other: RGB, tolerance: Int = 2) -> Bool {
            abs(r - other.r) <= tolerance
                && abs(g - other.g) <= tolerance
                && abs(b - other.b) <= tolerance
        }
    }

    private static let labels: [SessionKind: String] = [
        .weekend: "Weekend", .early: "Early", .overnight: "Overnight", .pre: "Pre-market", .regular: "Regular", .after: "After-hours",
    ]

    /// One day of 1-hour bars spanning Overnight, Pre-market, Regular, and After-hours with prices placed
    /// strictly in the lower half of the scale so the upper half has clean band and plain-ground pixels.
    private static func dayBars() -> [Bar] {
        let schedule = SessionSchedule.usEquities
        let day = TradeDate(year: 2026, month: 12, day: 11)
        guard var candles = SessionCandles(.hour1, schedule: schedule) else { return [] }
        var bars: [Bar] = []
        var start = day.addingCalendarDays(-1).easternDate(minuteOfDay: 1_200)
        let end = day.easternDate(minuteOfDay: 1_200)
        while start < end, let slot = candles.slot(at: start) {
            bars.append(Bar(
                timestamp: start,
                open: 100.0,
                high: 100.5,
                low: 99.5,
                close: 100.2,
                volume: 10_000,
                interval: .hour1,
                session: schedule.session(at: start).rawValue
            ))
            start = slot.end
        }
        return bars
    }

    private static func srgbPixel(in rep: NSBitmapImageRep, point: CGPoint, viewSize: CGSize) -> RGB {
        let scaleX = CGFloat(rep.pixelsWide) / max(1, viewSize.width)
        let scaleY = CGFloat(rep.pixelsHigh) / max(1, viewSize.height)
        let px = min(max(0, Int((point.x * scaleX).rounded())), rep.pixelsWide - 1)
        let py = min(max(0, Int((point.y * scaleY).rounded())), rep.pixelsHigh - 1)
        var rgba = [Int](repeating: 0, count: 4)
        rep.getPixel(&rgba, atX: px, y: py)
        return RGB(r: rgba[0], g: rgba[1], b: rgba[2])
    }

    /// Finds a clean Y row inside `plot` far from candles (near 100), volume, top session labels, and every horizontal grid line.
    private static func cleanSampleY(in layout: ChartResolvedLayout) -> CGFloat {
        let frame = layout.frame
        let gridYs = frame.yTicks.map { floor($0.y) + 0.5 }
        let minY = frame.plot.minY + 24
        let maxY = min(frame.plot.maxY - 24, frame.y(forPrice: 102.0) - 8)
        let start = Int(ceil(minY))
        let end = max(start, Int(floor(maxY)))
        for y in start...end {
            let fy = Double(y)
            if gridYs.allSatisfy({ abs($0 - fy) >= 4.0 }) {
                return CGFloat(y)
            }
        }
        return CGFloat((minY + maxY) * 0.5)
    }

    @Test(
        "Session band pixels match the faint veil over the chart ground in dark & light, normal & Increase Contrast, across every chart style",
        arguments: [ChartStyle.full, .tile, .order, .alert, .stage]
    )
    func bandColorAcrossAllChartStyles(style: ChartStyle) throws {
        let bars = Self.dayBars()
        try #require(!bars.isEmpty)
        let size: CGSize = style == .stage ? CGSize(width: 520, height: 232) : CGSize(width: 900, height: 340)

        for increaseContrast in [false, true] {
            let theme = KeelTheme(increaseContrast: increaseContrast)
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                let isDark = appearance == .darkAqua
                var model = ChartCanvasModel(
                    bars: bars,
                    interval: .hour1,
                    showsSessionBands: true,
                    sessionLabels: Self.labels,
                    schedule: .usEquities,
                    showsVisibleExtremes: false,
                    showsVolume: false,
                    includePrices: [98.0, 110.0]
                )
                model.extendedHours = true

                let view = ChartCanvasView(model: model, style: style, theme: theme)
                view.frame = CGRect(origin: .zero, size: size)
                view.layoutSubtreeIfNeeded()
                let layout = view.currentLayout
                let preBand = try #require(layout.frame.bands.first { $0.session == .pre && $0.width >= 30 })
                let afterBand = try #require(layout.frame.bands.first { $0.session == .after && $0.width >= 30 })

                // Regular session sits directly between the end of Pre-market and the start of After-hours.
                let bandX = CGFloat(preBand.x + preBand.width * 0.5)
                let plainX = CGFloat((preBand.x + preBand.width + afterBand.x) * 0.5)
                let sampleY = Self.cleanSampleY(in: layout)

                let pngData = try OffscreenRenderer.renderPNGData(view: view, size: size, appearance: appearance, scale: 2)
                let rep = try #require(NSBitmapImageRep(data: pngData))
                let plainPx = Self.srgbPixel(in: rep, point: CGPoint(x: plainX, y: sampleY), viewSize: size)
                let bandPx = Self.srgbPixel(in: rep, point: CGPoint(x: bandX, y: sampleY), viewSize: size)

                let usesPanelGround = (style == .order || style == .alert)
                let expectedPlain: RGB
                switch (isDark, usesPanelGround) {
                case (true, false): expectedPlain = RGB(r: 0x16, g: 0x16, b: 0x1C)
                case (true, true): expectedPlain = RGB(r: 0x1E, g: 0x1E, b: 0x25)
                case (false, false): expectedPlain = RGB(r: 0xF4, g: 0xF6, b: 0xF4)
                case (false, true): expectedPlain = RGB(r: 0xFF, g: 0xFF, b: 0xFF)
                }
                let veil = isDark ? 255.0 : 0.0
                let alpha = increaseContrast ? (isDark ? 0.06 : 0.05) : (isDark ? 0.018 : 0.011)
                let expectedBand = expectedPlain.blended(veil: veil, alpha: alpha)

                #expect(
                    plainPx.isClose(to: expectedPlain),
                    "[\(style) dark=\(isDark) hc=\(increaseContrast)] plain ground \(plainPx) != expected \(expectedPlain)"
                )
                #expect(
                    bandPx.isClose(to: expectedBand),
                    "[\(style) dark=\(isDark) hc=\(increaseContrast)] band \(bandPx) != expected \(expectedBand)"
                )
                #expect(bandPx != plainPx, "[\(style) dark=\(isDark) hc=\(increaseContrast)] band must still differ from plain ground")

                // Grid line crossing the band stays visibly distinct from the band itself.
                if let tickY = layout.frame.yTicks.map(\.y).first(where: { $0 >= layout.frame.plot.minY + 20 && $0 <= Double(sampleY) + 30 }) {
                    let gridY = CGFloat(floor(tickY) + 0.5)
                    let gridInBand = Self.srgbPixel(in: rep, point: CGPoint(x: bandX, y: gridY), viewSize: size)
                    #expect(gridInBand != bandPx, "[\(style) dark=\(isDark) hc=\(increaseContrast)] grid line must stay visible across session band")
                }
            }
        }
    }

    @Test("theme.sunk stays unchanged")
    func sunkUnchanged() throws {
        let theme = KeelTheme.default
        for (name, expected) in [(NSAppearance.Name.darkAqua, RGB(r: 0x27, g: 0x27, b: 0x2F)), (.aqua, RGB(r: 0xE9, g: 0xEC, b: 0xE9))] {
            let appearance = try #require(NSAppearance(named: name))
            var rgb = RGB(r: 0, g: 0, b: 0)
            appearance.performAsCurrentDrawingAppearance {
                if let c = theme.sunk.usingColorSpace(.sRGB) {
                    rgb = RGB(
                        r: Int((c.redComponent * 255).rounded()),
                        g: Int((c.greenComponent * 255).rounded()),
                        b: Int((c.blueComponent * 255).rounded())
                    )
                }
            }
            #expect(rgb == expected)
        }
    }
}
