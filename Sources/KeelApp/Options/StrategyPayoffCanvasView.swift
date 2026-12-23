import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Core Graphics interactive multi-leg option payoff chart rendering expiration (solid) and today (dashed) P&L curves,
/// `±1σ` expected-move shading, zero & spot guides, yellow breakeven dots, and live pointer hover readouts
/// (`PLAN.md` A07, `FEATURE-SPEC.md` §6, `options.html` `.op-pay`).
@MainActor
public final class StrategyPayoffCanvasView: KeelFlippedView, KeelThemeable {
    public static let readoutHeight: CGFloat = 16
    public static let plotHeight: CGFloat = 110
    public static let legendHeight: CGFloat = 15
    public static let preferredHeight: CGFloat = 161

    public var section: StrategyPayoffSection? {
        didSet { needsDisplay = true }
    }

    public var expectedMoveLegendText: String {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onHoverPlotX: ((Double?, ChartBox) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    public init(
        section: StrategyPayoffSection? = nil,
        expectedMoveLegendText: String = "",
        theme: KeelTheme = .default
    ) {
        self.section = section
        self.expectedMoveLegendText = expectedMoveLegendText
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 316, height: Self.preferredHeight)
    }

    /// Plot box rectangle inside `StrategyPayoffCanvasView` coordinates.
    public var plotRect: CGRect {
        let w = bounds.width > 24 ? (bounds.width - 20) : 296
        return CGRect(x: 10, y: 26, width: max(60, w), height: Self.plotHeight)
    }

    /// `ChartBox` passed to `StrategyBuilderViewModel.payoff(in:)` so `PayoffChartGeometry` maps 1:1 to `plotRect`.
    public var currentPlotBox: ChartBox {
        let r = plotRect
        return ChartBox(x: 0, y: 0, width: Double(r.width), height: Double(r.height))
    }

    /// Programmatically moves or clears (`nil`) the hover cursor at `plotLocalX` (`0...plotRect.width`).
    public func setHoverX(_ plotLocalX: CGFloat?) {
        let box = currentPlotBox
        if let plotLocalX {
            let clamped = min(max(0, Double(plotLocalX)), box.width)
            onHoverPlotX?(clamped, box)
        } else {
            onHoverPlotX?(nil, box)
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let plot = plotRect
        if plot.contains(pt) {
            let localX = pt.x - plot.minX
            setHoverX(localX)
            if let sec = section {
                let localY = pt.y - plot.minY
                let hitBreakeven = sec.breakevens.first { be in
                    hypot(CGFloat(be.x) - localX, CGFloat(be.y) - localY) <= 8.0
                }
                toolTip = hitBreakeven?.text
            }
        } else if section?.pointer != nil {
            toolTip = nil
            setHoverX(nil)
        }
    }

    override public func mouseExited(with event: NSEvent) {
        toolTip = nil
        if section?.pointer != nil {
            setHoverX(nil)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        // Card container (`.gbox.op-pay`)
        KeelDrawing.fillRoundedRect(rect, radius: 8, color: theme.panel)
        KeelDrawing.strokeRoundedRect(rect, radius: 8, lineWidth: 1.0, color: theme.line)

        guard let sec = section else { return }
        setAccessibilityLabel(sec.readingText)

        // 1. Top readout line (`.op-read`)
        let readRect = CGRect(x: 10, y: 6, width: max(0, rect.width - 20), height: Self.readoutHeight)
        let readFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        KeelTypography.drawSingleLine(
            sec.readingText,
            in: readRect,
            font: readFont,
            color: sec.pointer != nil ? theme.text : theme.muted,
            alignment: .left
        )

        // 2. Plot box (`.op-plot`)
        let plot = plotRect
        KeelDrawing.fillRoundedRect(plot, radius: 6, color: theme.background)

        if let ctx = NSGraphicsContext.current {
            ctx.saveGraphicsState()
            NSBezierPath(roundedRect: plot, xRadius: 6, yRadius: 6).addClip()

            let transform = NSAffineTransform()
            transform.translateX(by: plot.minX, yBy: plot.minY)
            transform.concat()

            // Expected-move vertical band (`.op-band`)
            if sec.moveFromX.isFinite, sec.moveToX.isFinite {
                let bMin = CGFloat(min(sec.moveFromX, sec.moveToX))
                let bMax = CGFloat(max(sec.moveFromX, sec.moveToX))
                if bMax > bMin {
                    theme.warningSoft.setFill()
                    CGRect(x: bMin, y: 0, width: bMax - bMin, height: plot.height).fill()
                }
            }

            // Zero P&L horizontal line (`.op-zero`)
            if sec.geometry.zeroY.isFinite {
                let zy = CGFloat(sec.geometry.zeroY)
                let zeroPath = NSBezierPath()
                zeroPath.lineWidth = 1.0
                zeroPath.move(to: CGPoint(x: 0, y: zy))
                zeroPath.line(to: CGPoint(x: plot.width, y: zy))
                theme.muted.withAlphaComponent(0.70).setStroke()
                zeroPath.stroke()
            }

            // Spot price vertical dotted guide (`.op-spotl`)
            if sec.spotX.isFinite {
                let sx = CGFloat(sec.spotX)
                let spotPath = NSBezierPath()
                spotPath.lineWidth = 1.0
                let spotDash: [CGFloat] = [2.0, 3.0]
                spotPath.setLineDash(spotDash, count: spotDash.count, phase: 0)
                spotPath.move(to: CGPoint(x: sx, y: 0))
                spotPath.line(to: CGPoint(x: sx, y: plot.height))
                theme.accent.setStroke()
                spotPath.stroke()
            }

            // Today P&L dashed curve (`.op-today`)
            if let todayPath = Self.makeBezierPath(fromSVGPath: sec.geometry.today) {
                todayPath.lineWidth = 1.5
                todayPath.lineCapStyle = .round
                todayPath.lineJoinStyle = .round
                let todayDash: [CGFloat] = [5.0, 4.0]
                todayPath.setLineDash(todayDash, count: todayDash.count, phase: 0)
                theme.muted.setStroke()
                todayPath.stroke()
            }

            // At-expiry P&L solid curve (`.op-exp`)
            if let expiryPath = Self.makeBezierPath(fromSVGPath: sec.geometry.expiry) {
                expiryPath.lineWidth = 2.0
                expiryPath.lineCapStyle = .round
                expiryPath.lineJoinStyle = .round
                theme.text.setStroke()
                expiryPath.stroke()
            }

            // Breakeven markers (`.op-dot`)
            for be in sec.breakevens where be.x.isFinite && be.y.isFinite {
                let dotRect = CGRect(x: CGFloat(be.x) - 4.5, y: CGFloat(be.y) - 4.5, width: 9, height: 9)
                let dotPath = NSBezierPath(ovalIn: dotRect)
                theme.warningFill.setFill()
                dotPath.fill()
                dotPath.lineWidth = 1.5
                theme.background.setStroke()
                dotPath.stroke()
            }

            // Hover vertical cursor line (`.op-cursor`)
            if let ptr = sec.pointer, ptr.x.isFinite {
                let cx = CGFloat(ptr.x)
                let curPath = NSBezierPath()
                curPath.lineWidth = 1.0
                curPath.move(to: CGPoint(x: cx, y: 0))
                curPath.line(to: CGPoint(x: cx, y: plot.height))
                theme.text.withAlphaComponent(0.50).setStroke()
                curPath.stroke()
            }

            // Y high/low labels (`.op-ytop`, `.op-ybot`)
            let axisFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
            let axisBackdrop = theme.background.withAlphaComponent(0.80)
            let topW = KeelTypography.measureSingleLine(sec.highText, font: axisFont).width + 6
            let botW = KeelTypography.measureSingleLine(sec.lowText, font: axisFont).width + 6
            let topPill = CGRect(x: max(2, plot.width - 4 - topW), y: 3, width: topW, height: 14)
            let botPill = CGRect(x: max(2, plot.width - 4 - botW), y: plot.height - 17, width: botW, height: 14)
            KeelDrawing.fillRoundedRect(topPill, radius: 3, color: axisBackdrop)
            KeelDrawing.fillRoundedRect(botPill, radius: 3, color: axisBackdrop)
            KeelTypography.drawSingleLine(sec.highText, in: topPill.insetBy(dx: 2, dy: 0), font: axisFont, color: theme.muted, alignment: .right)
            KeelTypography.drawSingleLine(sec.lowText, in: botPill.insetBy(dx: 2, dy: 0), font: axisFont, color: theme.muted, alignment: .right)

            ctx.restoreGraphicsState()
        }

        KeelDrawing.strokeRoundedRect(plot, radius: 6, lineWidth: 0.75, color: theme.line)

        // 3. Legend row (`.op-key`: At expiry, Today, Expected move)
        drawLegend(
            expiryLabel: sec.expiryLegend,
            todayLabel: sec.todayLegend,
            moveLabel: expectedMoveLegendText,
            in: CGRect(x: 10, y: plot.maxY + 4, width: max(0, rect.width - 20), height: Self.legendHeight)
        )
    }

    private func drawLegend(expiryLabel: String, todayLabel: String, moveLabel: String, in rect: CGRect) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let swatchW: CGFloat = 14
        let innerGap: CGFloat = 5
        let groupGap: CGFloat = 10

        let expW = swatchW + innerGap + KeelTypography.measureSingleLine(expiryLabel, font: font).width
        let todW = swatchW + innerGap + KeelTypography.measureSingleLine(todayLabel, font: font).width
        let movW = swatchW + innerGap + KeelTypography.measureSingleLine(moveLabel, font: font).width
        let totalW = expW + groupGap + todW + groupGap + movW

        var cursorX = max(rect.minX, rect.midX - totalW * 0.5)
        let midY = rect.midY

        // Swatch 1: Solid 2 pt line (`At expiry`)
        let p1 = NSBezierPath()
        p1.lineWidth = 2.0
        p1.move(to: CGPoint(x: cursorX, y: midY))
        p1.line(to: CGPoint(x: cursorX + swatchW, y: midY))
        theme.text.setStroke()
        p1.stroke()
        cursorX += swatchW + innerGap
        let w1 = KeelTypography.measureSingleLine(expiryLabel, font: font).width
        KeelTypography.drawSingleLine(
            expiryLabel,
            in: CGRect(x: cursorX, y: rect.minY, width: w1 + 2, height: rect.height),
            font: font,
            color: theme.muted,
            alignment: .left
        )
        cursorX += w1 + groupGap

        // Swatch 2: Dashed 1.5 pt line (`Today`)
        let p2 = NSBezierPath()
        p2.lineWidth = 1.5
        let dash: [CGFloat] = [4.0, 3.0]
        p2.setLineDash(dash, count: dash.count, phase: 0)
        p2.move(to: CGPoint(x: cursorX, y: midY))
        p2.line(to: CGPoint(x: cursorX + swatchW, y: midY))
        theme.muted.setStroke()
        p2.stroke()
        cursorX += swatchW + innerGap
        let w2 = KeelTypography.measureSingleLine(todayLabel, font: font).width
        KeelTypography.drawSingleLine(
            todayLabel,
            in: CGRect(x: cursorX, y: rect.minY, width: w2 + 2, height: rect.height),
            font: font,
            color: theme.muted,
            alignment: .left
        )
        cursorX += w2 + groupGap

        // Swatch 3: Expected move band (`14 × 8`)
        let bandSwatch = CGRect(x: cursorX, y: midY - 4, width: swatchW, height: 8)
        KeelDrawing.fillRoundedRect(bandSwatch, radius: 1.5, color: theme.warningSoft)
        cursorX += swatchW + innerGap
        let w3 = KeelTypography.measureSingleLine(moveLabel, font: font).width
        KeelTypography.drawSingleLine(
            moveLabel,
            in: CGRect(x: cursorX, y: rect.minY, width: w3 + 2, height: rect.height),
            font: font,
            color: theme.muted,
            alignment: .left
        )
    }

    /// Parses `PayoffChartGeometry` `"Mx0 y0Lx1 y1..."` path strings safely without `NaN`.
    static func makeBezierPath(fromSVGPath raw: String) -> NSBezierPath? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("M") else { return nil }
        trimmed.removeFirst()
        let closed = trimmed.hasSuffix("Z")
        if closed {
            trimmed.removeLast()
        }

        let segments = trimmed.split(separator: "L")
        guard segments.count >= 2 else { return nil }

        let path = NSBezierPath()
        var hasMoved = false
        for seg in segments {
            let coords = seg.split(separator: " ")
            guard coords.count == 2,
                  let x = Double(coords[0]), x.isFinite,
                  let y = Double(coords[1]), y.isFinite else {
                continue
            }
            let pt = CGPoint(x: x, y: y)
            if !hasMoved {
                path.move(to: pt)
                hasMoved = true
            } else {
                path.line(to: pt)
            }
        }
        guard hasMoved else { return nil }
        if closed {
            path.close()
        }
        return path
    }
}
