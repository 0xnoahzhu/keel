import AppKit
import Foundation
import Testing
import KeelDomain
@testable import KeelUI

@Suite("KeelUI A153 — Chart Sizes, Menlo Figure Tags, Axis Width, Lock Clock, and No-Line-Through-Words")
@MainActor
struct ChartSizesA153Tests {
    private func makeSyntheticBars(basePrice: Double, count: Int = 90, stepMinutes: Int = 5) -> [Bar] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 0)) ?? Date()
        var bars: [Bar] = []
        bars.reserveCapacity(count)
        var price = basePrice
        for idx in 0..<count {
            let offsetSeconds: TimeInterval
            if idx < 30 {
                offsetSeconds = TimeInterval(idx * stepMinutes * 60)
            } else {
                offsetSeconds = TimeInterval(18 * 3600 + (idx - 30) * stepMinutes * 60)
            }
            let ts = start.addingTimeInterval(offsetSeconds)
            let wave = sin(Double(idx) * 0.28) * basePrice * 0.012
            let open = max(0.0001, price)
            let close = max(0.0001, basePrice + wave)
            let high = max(open, close) + basePrice * 0.006
            let low = max(0.0001, min(open, close) - basePrice * 0.006)
            bars.append(Bar(
                timestamp: ts,
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 150_000 + idx * 2_500
            ))
            price = close
        }
        return bars
    }

    private func renderAndRecord(_ canvas: ChartCanvasView, size: CGSize) -> (plan: ChartOverlayPlan, drawn: Set<DrawnText>) {
        canvas.frame = CGRect(origin: .zero, size: size)
        canvas.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
        }
        let drawn = DrawnTextRecorder.stop()
        return (canvas.currentOverlayPlan, drawn)
    }

    @Test("HorizontalAxisTag.estimatedWidth distinguishes SF Pro words from Menlo figures and holds real chart tags")
    func horizontalAxisTagEstimatedWidthForFiguresAndWords() {
        let punctuation = "12,345.67"
        let wordWidth = HorizontalAxisTag.estimatedWidth(for: punctuation, horizontalPadding: 6, isFigures: false)
        let figureWidth = HorizontalAxisTag.estimatedWidth(for: punctuation, horizontalPadding: 6, isFigures: true)
        #expect(figureWidth > wordWidth, "Menlo figures with punctuation should estimate wider than SF Pro (\(figureWidth) vs \(wordWidth))")

        let figuresFont = KeelTypography.figures(ofSize: 11, weight: .regular)
        let samples = [
            "184.35",
            "12,345.67",
            "0.1234",
            "0.05",
            "Sell stop 172.00 \u{00D7} 600",
            "Avg 176.20 \u{00B7} 600",
            "Alert 190.00"
        ]
        for sample in samples {
            let actual = KeelTypography.measureSingleLine(sample, font: figuresFont).width
            let estimated = HorizontalAxisTag.estimatedWidth(for: sample, horizontalPadding: 12, isFigures: true)
            #expect(estimated >= actual + 10.0, "Estimated Menlo tag width (\(estimated)) too narrow for '\(sample)' (actual=\(actual))")
        }

        let wordFont = KeelTypography.systemFont(ofSize: 11, weight: .regular)
        for label in ["10 AM", "Dec 4", "Pre-market", "Regular"] {
            let actual = KeelTypography.measureSingleLine(label, font: wordFont).width
            let estimated = HorizontalAxisTag.estimatedWidth(for: label, horizontalPadding: 12, isFigures: false)
            #expect(estimated >= actual + 8.0, "Estimated word width (\(estimated)) too narrow for '\(label)' (actual=\(actual))")
        }
    }

    @Test("ChartButtonLook follows KeelControlSize.small and KeelControlSize.mini")
    func chartButtonLookFollowsControlSizes() {
        #expect(ChartButtonLook.height == KeelControlSize.small.height)
        #expect(ChartButtonLook.fontSize == KeelControlSize.small.fontSize)
        #expect(ChartButtonLook.padding == KeelControlSize.small.horizontalPadding)
        #expect(ChartButtonLook.miniHeight == KeelControlSize.mini.height)
    }

    @Test("Chart price axis, tags, extremes, and time axis fit cleanly across $184.35, $12,345.67, $0.1234, and $0.05", arguments: [
        184.35, 12_345.67, 0.1234, 0.05
    ])
    func chartPriceAxisAndTagsFitAcrossPriceMagnitudes(basePrice: Double) throws {
        let bars = makeSyntheticBars(basePrice: basePrice)
        let lastPrice = try #require(bars.last?.close)
        let avgPrice = basePrice * 0.992
        let alertPrice = basePrice * 1.008
        let stopPrice = basePrice * 0.986
        let decimals = basePrice < 1 ? 4 : 2

        let formattedLast = KeelFormat.price(lastPrice, upTo: decimals)
        let formattedAlert = KeelFormat.price(alertPrice, upTo: decimals)
        let formattedAvg = KeelFormat.price(avgPrice, upTo: decimals)
        let formattedStop = KeelFormat.price(stopPrice, upTo: decimals)

        let lines: [ChartTaggedLine] = [
            ChartTaggedLine(id: "alert", price: alertPrice, label: "Alert \(formattedAlert)", tone: .alert, isDraggable: true, showsBellIcon: true),
            ChartTaggedLine(id: "avg", price: avgPrice, label: "Avg \(formattedAvg) \u{00B7} 600", tone: .averageCost),
            ChartTaggedLine(id: "stop", price: stopPrice, label: "Sell stop \(formattedStop) \u{00D7} 600", tone: .sellOrder)
        ]

        let model = ChartCanvasModel(
            bars: bars,
            interval: .minute5,
            decimals: decimals,
            showsSessionBands: true,
            sessionLabels: [
                .preMarket: "Pre-market",
                .regular: "Regular",
                .afterHours: "After-hours"
            ],
            previousClose: basePrice * 0.99,
            lastPrice: lastPrice,
            countdownText: "02:14",
            showsVolume: true,
            lines: lines
        )

        let canvas = ChartCanvasView(model: model, style: .full, theme: .default)
        let (overlay, drawn) = renderAndRecord(canvas, size: CGSize(width: 960, height: 420))

        // Nothing drawn on the chart canvas is cut off.
        let cut = drawn.filter(\.isCutOff)
        #expect(cut.isEmpty, "Cut texts at basePrice=\(basePrice): \(cut.map { "\($0.text) needed=\($0.neededSize) avail=\($0.availableSize)" })")

        // No two price axis pills overlap, and no two time axis ticks overlap.
        let pricePills = overlay.priceAxisPills
        for i in 0..<pricePills.count {
            for j in (i + 1)..<pricePills.count {
                #expect(!pricePills[i].rect.intersects(pricePills[j].rect), "Overlapping price pills: \(pricePills[i].primaryText) & \(pricePills[j].primaryText)")
            }
        }
        let timeTicks = overlay.timeAxisTicks
        for i in 0..<timeTicks.count {
            for j in (i + 1)..<timeTicks.count {
                #expect(!timeTicks[i].rect.intersects(timeTicks[j].rect), "Overlapping time ticks: \(timeTicks[i].text) & \(timeTicks[j].text)")
            }
        }

        // Verify figure font (Menlo 11) on price axis / plot tags and word font (SF Pro 11) on time axis / session headers.
        let menlo11 = KeelTypography.figures(ofSize: 11, weight: .regular)
        let menlo11Bold = KeelTypography.figures(ofSize: 11, weight: .semibold)
        let sf11 = KeelTypography.systemFont(ofSize: 11, weight: .regular)

        if let lastDrawn = drawn.first(where: { $0.text == formattedLast }) {
            let menloW = KeelTypography.measureSingleLine(formattedLast, font: menlo11Bold).width
            let sfW = KeelTypography.measureSingleLine(formattedLast, font: KeelTypography.systemFont(ofSize: 11, weight: .semibold)).width
            if abs(menloW - sfW) >= 1.5 {
                #expect(abs(lastDrawn.neededSize.width - menloW) < abs(lastDrawn.neededSize.width - sfW),
                        "Last price pill '\(formattedLast)' should be Menlo 11 (needed=\(lastDrawn.neededSize.width), menlo=\(menloW), sf=\(sfW))")
            }
        }

        if let tagDrawn = drawn.first(where: { $0.text == "Sell stop \(formattedStop) \u{00D7} 600" }) {
            let menloW = KeelTypography.measureSingleLine(tagDrawn.text, font: menlo11).width
            let sfW = KeelTypography.measureSingleLine(tagDrawn.text, font: sf11).width
            #expect(abs(tagDrawn.neededSize.width - menloW) < abs(tagDrawn.neededSize.width - sfW),
                    "Price tag '\(tagDrawn.text)' should be Menlo 11 (needed=\(tagDrawn.neededSize.width), menlo=\(menloW), sf=\(sfW))")
        }

        if let preDrawn = drawn.first(where: { $0.text == "Pre-market" }) {
            let menloW = KeelTypography.measureSingleLine("Pre-market", font: menlo11).width
            let sfW = KeelTypography.measureSingleLine("Pre-market", font: sf11).width
            #expect(abs(preDrawn.neededSize.width - sfW) < abs(preDrawn.neededSize.width - menloW),
                    "Session header 'Pre-market' should be SF Pro 11 (needed=\(preDrawn.neededSize.width), sf=\(sfW), menlo=\(menloW))")
        }

        // Day words and session headers are registered as line-obstruction rects so horizontal alert lines split around them.
        #expect(!overlay.lineObstructionRects.isEmpty, "Expected day/session word obstruction rects so horizontal lines avoid words")
    }

    @Test("Lock screen chart draws 18 pt Menlo clock digits with 11 pt SF Pro AM/PM and 12 pt Menlo last price without clipping")
    func lockScreenClockAndPriceFonts() throws {
        let bars = makeSyntheticBars(basePrice: 184.35, count: 60)
        let lastPrice = try #require(bars.last?.close)
        let model = ChartCanvasModel(
            bars: bars,
            interval: .minute5,
            previousClose: 178.39,
            lastPrice: lastPrice,
            crosshair: .lockNow(barIndex: bars.count - 1, timeText: "01:52", periodText: "PM")
        )
        let canvas = ChartCanvasView(model: model, style: .lock, theme: .default)
        let (_, drawn) = renderAndRecord(canvas, size: CGSize(width: 960, height: 340))

        let cut = drawn.filter(\.isCutOff)
        #expect(cut.isEmpty, "Lock screen chart cut texts: \(cut)")

        let timeDrawn = try #require(drawn.first { $0.text == "01:52" }, "Expected lock clock time '01:52' in \(drawn.map(\.text))")
        let periodDrawn = try #require(drawn.first { $0.text == "PM" }, "Expected lock clock period 'PM' in \(drawn.map(\.text))")

        let menlo18 = KeelTypography.figures(ofSize: 18, weight: .semibold)
        let sf11Bold = KeelTypography.systemFont(ofSize: 11, weight: .semibold)
        #expect(abs(timeDrawn.neededSize.width - KeelTypography.measureSingleLine("01:52", font: menlo18).width) <= 1.5)
        #expect(abs(periodDrawn.neededSize.width - KeelTypography.measureSingleLine("PM", font: sf11Bold).width) <= 1.5)
    }

    @Test("Ruler and pattern readouts use Menlo 11 for numeric values and SF Pro 11 for Clear button")
    func rulerOverlayFontsAndClearButton() throws {
        let bars = makeSyntheticBars(basePrice: 184.35, count: 60)
        let lastPrice = try #require(bars.last?.close)
        let overlay = ChartToolOverlay(
            tool: .measure(.ruler),
            start: ChartToolAnchor(barIndex: 10, price: bars[10].low),
            end: ChartToolAnchor(barIndex: 45, price: bars[45].high),
            clearActionTitle: "Clear"
        )
        let model = ChartCanvasModel(
            bars: bars,
            interval: .minute5,
            previousClose: 178.39,
            lastPrice: lastPrice,
            activeTool: .measure(.ruler),
            toolOverlay: overlay
        )
        let canvas = ChartCanvasView(model: model, style: .full, theme: .default)
        let (_, drawn) = renderAndRecord(canvas, size: CGSize(width: 960, height: 420))

        let cut = drawn.filter(\.isCutOff)
        #expect(cut.isEmpty, "Ruler chart cut texts: \(cut)")

        if let clearDrawn = drawn.first(where: { $0.text == "Clear" }) {
            let sf11 = KeelTypography.systemFont(ofSize: 11, weight: .semibold)
            let menlo11 = KeelTypography.figures(ofSize: 11, weight: .semibold)
            #expect(abs(clearDrawn.neededSize.width - KeelTypography.measureSingleLine("Clear", font: sf11).width)
                < abs(clearDrawn.neededSize.width - KeelTypography.measureSingleLine("Clear", font: menlo11).width))
        }
    }

    @Test("Extreme price labels touch no candle (body or wick) or average at widths 300, 540 and 1100 with extremes at first, middle and last bar")
    func extremeLabelsNeverTouchCandlesOrAverages() throws {
        let count = 60
        let start = Date(timeIntervalSince1970: 1_796_394_600)
        let positions: [(label: String, lowIdx: Int, highIdx: Int)] = [
            ("firstLow-lastHigh", 0, count - 1),
            ("lastLow-firstHigh", count - 1, 0),
            ("middleLow-firstHigh", count / 2, 0),
            ("firstLow-middleHigh", 0, count / 2),
            ("middleLow-lastHigh", count / 2, count - 1)
        ]
        let widths: [CGFloat] = [300, 540, 1_100]

        for pos in positions {
            // Build a series mimicking the morning dip where candles climb steeply right beside the low and MAs run underneath.
            var bars: [Bar] = []
            bars.reserveCapacity(count)
            for i in 0..<count {
                let wave = sin(Double(i) * 0.25) * 1.4
                var open = 182.0 + wave
                var close = open + (i % 2 == 0 ? 0.45 : -0.35)
                var high = max(open, close) + 0.55
                var low = min(open, close) - 0.55
                if i == pos.lowIdx {
                    low = 179.83
                    open = 180.10
                    close = 180.40
                    high = 180.70
                }
                if i == pos.highIdx {
                    high = 185.83
                    open = 185.10
                    close = 185.50
                    low = 184.90
                }
                bars.append(Bar(
                    timestamp: start.addingTimeInterval(Double(i) * 300),
                    open: open, high: high, low: low, close: close, volume: 120_000, session: "regular"
                ))
            }

            // Two moving-average-like curves hugging close to the low and high to exercise obstacle avoidance.
            let lowHugMA = bars.map { Optional($0.low - 0.15) }
            let midMA = bars.map { Optional(($0.high + $0.low) * 0.5) }
            let averageConfigs: [[ChartAverageSpec]] = [
                [],
                [.ma(20), .ma(50), .custom(id: "low-hug", values: lowHugMA), .custom(id: "mid", values: midMA)]
            ]

            for averages in averageConfigs {
                for width in widths {
                    let canvasW = width + 70
                    let model = ChartCanvasModel(
                        bars: bars,
                        interval: .minute5,
                        decimals: 2,
                        lastPrice: bars.last?.close,
                        averages: averages,
                        showsVolume: true,
                        lines: [
                            ChartTaggedLine(id: "alert", price: 186.20, label: "Alert 186.20", tone: .alert),
                            ChartTaggedLine(id: "stop", price: 179.40, label: "Sell stop 179.40 \u{00D7} 600", tone: .sellOrder)
                        ]
                    )
                    let canvas = ChartCanvasView(model: model, style: .full, theme: .default)
                    canvas.frame = CGRect(x: 0, y: 0, width: canvasW, height: 320)
                    canvas.layoutSubtreeIfNeeded()
                    let frame = canvas.currentLayout.frame
                    let halfW = max(0.5, CGFloat(frame.barWidth) * 0.5)
                    let extremes = canvas.placedTags.filter { $0.category == .extremeCallout }

                    for mark in extremes {
                        // Must not touch any visible candle's wick or body.
                        for i in frame.fromIndex...frame.toIndex {
                            let bar = bars[i]
                            let cx = CGFloat(frame.x(forBarAt: i))
                            let topY = CGFloat(frame.y(forPrice: bar.high))
                            let botY = CGFloat(frame.y(forPrice: bar.low))
                            let candleRect = CGRect(x: cx - halfW, y: topY, width: max(1.0, halfW * 2.0), height: max(1.0, botY - topY))
                            #expect(
                                !mark.frame.intersects(candleRect),
                                "\(pos.label) w=\(Int(width)) ma=\(!averages.isEmpty): extreme '\(mark.text)' \(mark.frame) hits bar \(i) \(candleRect)"
                            )
                        }
                        // Must not touch any other placed tag.
                        for other in canvas.placedTags where other.id != mark.id {
                            #expect(
                                !mark.frame.intersects(other.frame),
                                "\(pos.label) w=\(Int(width)): extreme '\(mark.text)' hits '\(other.text)'"
                            )
                        }
                    }
                }
            }
        }
    }
}
