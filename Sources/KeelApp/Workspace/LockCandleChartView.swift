import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Core Graphics 15-minute live-last-bar candlestick chart for the `Q-L6-Stock` Lock Screen
/// (`PLAN.md` A09, `r13/LOCK6-IB.md`, `lock.css` / `lock.html` / `lock.js`, `LockChart`).
///
/// Draws:
/// - Plot grid hairlines (`prices` horizontal, `hours` vertical) and plot border axes.
/// - Hollow or filled 15-minute candles respecting `hollowCandles` and `theme.rise` / `theme.fall` (`ud-swap`).
/// - Fine dotted horizontal line + neutral high-contrast right-axis pill tag (`theme.text` fill, `theme.background` text).
/// - Dashed vertical `Now` line + high-contrast X-axis clock pill tag (`01:52 PM` with tabular digits) + time-only X-axis labels.
@MainActor
public final class LockCandleChartView: KeelFlippedView, KeelThemeable {
    public static let priceGutterWidth: CGFloat = 64
    public static let timeAxisHeight: CGFloat = 36

    public var chartModelProvider: ((_ plotWidth: Double, _ plotHeight: Double) -> LockChart)? {
        didSet { needsDisplay = true }
    }

    public var currentDateProvider: (() -> Date)? {
        didSet { needsDisplay = true }
    }

    public var hollowCandles: Bool = true {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    /// Last rendered `LockChart` geometry for deterministic unit-test inspection.
    public private(set) var lastRenderedChart: LockChart?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        // Chart surface is decorative on the lock screen (`lock.html`: `aria-hidden="true"`); clock time is exposed by `LockScreenCoverView`.
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var plotRect: CGRect {
        CGRect(
            x: 0,
            y: 0,
            width: max(120, bounds.width - Self.priceGutterWidth),
            height: max(120, bounds.height - Self.timeAxisHeight)
        )
    }

    override public func draw(_ dirtyRect: NSRect) {
        let plot = plotRect
        guard plot.width > 0, plot.height > 0 else { return }

        let nowDate = currentDateProvider?() ?? TestClock.canonicalNow
        let chart = chartModelProvider?(Double(plot.width), Double(plot.height))
            ?? LockChart(bars: [], lastPrice: nil, now: nowDate, width: Double(plot.width), height: Double(plot.height))
        lastRenderedChart = chart

        // 1. Grid lines & plot frame hairlines
        let gridPath = NSBezierPath()
        gridPath.lineWidth = 1.0

        for mark in chart.hours {
            let x = floor(CGFloat(mark.position)) + 0.5
            if x >= 0, x <= plot.maxX {
                gridPath.move(to: CGPoint(x: x, y: 0))
                gridPath.line(to: CGPoint(x: x, y: plot.maxY))
            }
        }
        for mark in chart.prices {
            let y = floor(CGFloat(mark.position)) + 0.5
            if y >= 0, y <= plot.maxY {
                gridPath.move(to: CGPoint(x: 0, y: y))
                gridPath.line(to: CGPoint(x: plot.maxX, y: y))
            }
        }
        // Bottom & right plot hairlines (`M0 579.5H1348 M1348.5 0V580`)
        let bottomY = floor(plot.maxY - 1) + 0.5
        let rightX = floor(plot.maxX) + 0.5
        gridPath.move(to: CGPoint(x: 0, y: bottomY))
        gridPath.line(to: CGPoint(x: plot.maxX, y: bottomY))
        gridPath.move(to: CGPoint(x: rightX, y: 0))
        gridPath.line(to: CGPoint(x: rightX, y: plot.maxY))

        theme.grid.setStroke()
        gridPath.stroke()

        // 2. Vertical dashed `Now` line
        let nowX = floor(CGFloat(chart.now.position)) + 0.5
        if nowX >= 0, nowX <= plot.maxX + 2 {
            let nowLine = NSBezierPath()
            nowLine.lineWidth = 1.0
            let dash: [CGFloat] = [3.0, 3.0]
            nowLine.setLineDash(dash, count: dash.count, phase: 0)
            nowLine.move(to: CGPoint(x: nowX, y: 0))
            nowLine.line(to: CGPoint(x: nowX, y: plot.maxY + 3))
            theme.muted.withAlphaComponent(0.60).setStroke()
            nowLine.stroke()
        }

        // 3. Horizontal dotted last-price line across plot (drawn behind candles, or fine dotted through plot)
        if let lastMark = chart.lastPrice {
            let lastY = floor(CGFloat(lastMark.position)) + 0.5
            if lastY >= 0, lastY <= plot.maxY {
                let priceLine = NSBezierPath()
                priceLine.lineWidth = 1.0
                let dots: [CGFloat] = [1.5, 2.5]
                priceLine.setLineDash(dots, count: dots.count, phase: 0)
                priceLine.move(to: CGPoint(x: 0, y: lastY))
                priceLine.line(to: CGPoint(x: plot.maxX, y: lastY))
                theme.muted.withAlphaComponent(0.62).setStroke()
                priceLine.stroke()
            }
        }

        // 4. Candlesticks (`LockChart.bodyWidth == 8`, spacing `16`)
        let bodyW = CGFloat(LockChart.bodyWidth)
        let halfW = bodyW * 0.5

        for candle in chart.candles {
            let cx = floor(CGFloat(candle.x)) + 0.5
            let wickTop = CGFloat(candle.wickTop)
            let bodyTop = CGFloat(candle.bodyTop)
            let bodyBottom = max(bodyTop + 1.0, CGFloat(candle.bodyBottom))
            let wickBottom = CGFloat(candle.wickBottom)
            let color = candle.isRising ? theme.rise : theme.fall

            let wickPath = NSBezierPath()
            wickPath.lineWidth = 1.0
            if wickTop < bodyTop {
                wickPath.move(to: CGPoint(x: cx, y: wickTop))
                wickPath.line(to: CGPoint(x: cx, y: bodyTop))
            }
            if wickBottom > bodyBottom {
                wickPath.move(to: CGPoint(x: cx, y: bodyBottom))
                wickPath.line(to: CGPoint(x: cx, y: wickBottom))
            }
            color.setStroke()
            wickPath.stroke()

            let bodyRect = CGRect(
                x: (CGFloat(candle.x) - halfW).rounded(),
                y: bodyTop,
                width: bodyW,
                height: bodyBottom - bodyTop
            )
            if candle.isRising && hollowCandles {
                theme.background.setFill()
                bodyRect.fill()
                let strokeRect = bodyRect.insetBy(dx: 0.5, dy: 0.5)
                if strokeRect.width > 0, strokeRect.height > 0 {
                    let p = NSBezierPath(rect: strokeRect)
                    p.lineWidth = 1.0
                    color.setStroke()
                    p.stroke()
                } else {
                    color.setFill()
                    bodyRect.fill()
                }
            } else {
                color.setFill()
                bodyRect.fill()
            }
        }

        // 5. Right Y-axis price labels & neutral high-contrast last-price pill (`.lk-yt`, `.lk-px`)
        let axisFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        for mark in chart.prices where !mark.text.isEmpty {
            let labelRect = CGRect(
                x: plot.maxX + 7,
                y: CGFloat(mark.position) - 7,
                width: Self.priceGutterWidth - 8,
                height: 14
            )
            KeelTypography.drawSingleLine(mark.text, in: labelRect, font: axisFont, color: theme.muted, alignment: .left)
        }

        if let lastMark = chart.lastPrice, !lastMark.text.isEmpty {
            let tagFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)
            let textW = KeelTypography.measureSingleLine(lastMark.text, font: tagFont).width
            let tagW = max(48, ceil(textW + 12))
            let tagRect = CGRect(
                x: plot.maxX + 2,
                y: (CGFloat(lastMark.position) - 10).rounded(),
                width: min(Self.priceGutterWidth - 2, tagW),
                height: 20
            )
            KeelDrawing.fillRoundedRect(tagRect, radius: 5, color: theme.text)
            KeelTypography.drawSingleLine(
                lastMark.text,
                in: tagRect.insetBy(dx: 4, dy: 0),
                font: tagFont,
                color: theme.background,
                alignment: .center
            )
        }

        // 6. Time-only X-axis labels & `Now` clock pill (`.ch-xt`, `.lk-now`)
        for mark in chart.hours where !mark.text.isEmpty {
            let labelRect = CGRect(
                x: CGFloat(mark.position) - 32,
                y: plot.maxY + 9,
                width: 64,
                height: 14
            )
            KeelTypography.drawSingleLine(mark.text, in: labelRect, font: axisFont, color: theme.muted, alignment: .center)
        }

        drawNowClockPill(atX: CGFloat(chart.now.position), topY: plot.maxY + 3, date: nowDate, plotMaxX: plot.maxX)
    }

    private func drawNowClockPill(atX centerX: CGFloat, topY: CGFloat, date: Date, plotMaxX: CGFloat) {
        let clock = LockClockDisplay.format(date: date)
        let mainTime = "\(clock.twoDigitHour):\(clock.twoDigitMinute)"
        let mainFont = KeelTypography.systemFont(ofSize: 16.5, weight: .semibold, tabularDigits: true)
        let periodFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

        let mainSize = KeelTypography.measureSingleLine(mainTime, font: mainFont)
        let periodText = clock.period
        let periodSize = periodText.isEmpty ? .zero : KeelTypography.measureSingleLine(periodText, font: periodFont)
        let innerGap: CGFloat = periodText.isEmpty ? 0 : 4
        let pillW = ceil(mainSize.width + innerGap + periodSize.width + 20)
        let pillH: CGFloat = 30

        let clampedX = min(max(4, (centerX - pillW * 0.5).rounded()), max(4, plotMaxX - pillW + 12))
        let pillRect = CGRect(x: clampedX, y: topY, width: pillW, height: pillH)
        KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: theme.text)

        let contentStartX = pillRect.minX + 10
        let mainRect = CGRect(x: contentStartX, y: pillRect.minY, width: mainSize.width + 2, height: pillH)
        KeelTypography.drawSingleLine(mainTime, in: mainRect, font: mainFont, color: theme.background, alignment: .left)

        if !periodText.isEmpty {
            let periodRect = CGRect(
                x: contentStartX + mainSize.width + innerGap,
                y: pillRect.minY + 2,
                width: periodSize.width + 2,
                height: pillH - 2
            )
            KeelTypography.drawSingleLine(
                periodText,
                in: periodRect,
                font: periodFont,
                color: theme.background.withAlphaComponent(0.68),
                alignment: .left
            )
        }
    }
}
