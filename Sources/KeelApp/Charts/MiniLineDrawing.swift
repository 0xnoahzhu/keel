import AppKit
import KeelDomain
import KeelUI

/// The small line chart of a gallery tile and of a chart tile without candles (`KC.mini`): the closes in the day's color
/// over a dashed line at the previous close. Time always runs from left to right, in every language.
@MainActor
struct MiniLineDrawing {
    let frame: ChartFrame
    let isRising: Bool
    /// Neither known to rise nor to fall.
    var isNeutral = false
    var lineWidth: CGFloat = 1.3
    /// A faint area under the line, for the larger tiles of the Charts page.
    var showsArea = false
    var baseDash: [CGFloat] = [2, 2]
    var baseColor: NSColor?
    /// The bar another chart points at (`Sync`, `Crosshair`).
    var crosshairBar: Int?
    var alpha: CGFloat = 1

    /// The frame is stretched to `rect`, so that the line follows a tile that is growing.
    func draw(in rect: CGRect, theme: KeelTheme) {
        guard frame.box.width > 0, frame.box.height > 0 else { return }
        let scaleX = rect.width / CGFloat(frame.box.width)
        let scaleY = rect.height / CGFloat(frame.box.height)
        let points = frame.paths.closePoints.map {
            CGPoint(x: rect.minX + CGFloat($0.x) * scaleX, y: rect.minY + CGFloat($0.y) * scaleY)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: rect).addClip()

        if showsArea, let first = points.first, let last = points.last {
            let area = NSBezierPath()
            area.move(to: CGPoint(x: first.x, y: rect.maxY))
            points.forEach { area.line(to: $0) }
            area.line(to: CGPoint(x: last.x, y: rect.maxY))
            area.close()
            theme.accent.withAlphaComponent(0.07 * alpha).setFill()
            area.fill()
        }

        let baseY = rect.minY + CGFloat(frame.baseY) * scaleY
        if rect.minY...rect.maxY ~= baseY {
            strokeDashed(
                from: CGPoint(x: rect.minX, y: baseY),
                to: CGPoint(x: rect.maxX, y: baseY),
                dash: baseDash,
                color: baseColor ?? theme.faint
            )
        }

        if points.count > 1 {
            let line = NSBezierPath()
            line.lineWidth = lineWidth
            line.lineJoinStyle = .round
            line.move(to: points[0])
            points.dropFirst().forEach { line.line(to: $0) }
            (isNeutral ? theme.muted : isRising ? theme.riseFill : theme.fallFill).withAlphaComponent(alpha).setStroke()
            line.stroke()
        } else if let only = points.first {
            // The first candle of a new trade date is a point, not nothing (A122).
            let radius: CGFloat = 2.5
            let center = CGPoint(x: min(max(only.x, rect.minX + radius), rect.maxX - radius), y: min(max(only.y, rect.minY + radius), rect.maxY - radius))
            (isNeutral ? theme.muted : isRising ? theme.riseFill : theme.fallFill).withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)).fill()
        }

        if let crosshairBar, frame.fromIndex...max(frame.fromIndex, frame.toIndex) ~= crosshairBar {
            let x = rect.minX + CGFloat(frame.x(forBarAt: crosshairBar)) * scaleX
            strokeDashed(
                from: CGPoint(x: x, y: rect.minY),
                to: CGPoint(x: x, y: rect.maxY),
                dash: [3, 3],
                color: theme.text.withAlphaComponent(0.55)
            )
        }
    }

    private func strokeDashed(from start: CGPoint, to end: CGPoint, dash: [CGFloat], color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1
        path.setLineDash(dash, count: dash.count, phase: 0)
        path.move(to: start)
        path.line(to: end)
        color.withAlphaComponent(color.alphaComponent * alpha).setStroke()
        path.stroke()
    }
}
