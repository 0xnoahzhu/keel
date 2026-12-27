import AppKit
import KeelStorage
import KeelUI

/// The signs of the panes in the side bar of Settings, drawn as the design has them (`k-dollar`, `k-bell`, `k-lock`, `k-link`, `k-sliders`):
/// lines of 1.5 with round ends in a box of 20. The gear is Apple's.
@MainActor
enum SettingsPaneIcons {
    static func draw(_ pane: SettingsPane, in box: CGRect, color: NSColor) {
        guard let path = path(of: pane) else {
            KeelDrawing.drawSymbol(named: "gearshape", in: box, pointSize: 15, weight: .medium, color: color)
            return
        }
        path.transform(using: AffineTransform(translationByX: box.midX - 10, byY: box.midY - 10))
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func path(of pane: SettingsPane) -> NSBezierPath? {
        let path = NSBezierPath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ from: CGPoint, _ to: CGPoint) {
            path.move(to: from)
            path.line(to: to)
        }
        switch pane {
        case .general: return nil
        case .trading:
            path.move(to: at(13, 7.4))
            path.curve(to: at(10, 5), controlPoint1: at(12.75, 5.95), controlPoint2: at(11.6, 5))
            path.curve(to: at(6.75, 7.5), controlPoint1: at(8.2, 5), controlPoint2: at(6.75, 6))
            path.curve(to: at(10, 10), controlPoint1: at(6.75, 9), controlPoint2: at(7.95, 9.6))
            path.curve(to: at(13.25, 12.5), controlPoint1: at(12.05, 10.4), controlPoint2: at(13.25, 11))
            path.curve(to: at(10, 15), controlPoint1: at(13.25, 14), controlPoint2: at(11.8, 15))
            path.curve(to: at(7, 12.6), controlPoint1: at(8.4, 15), controlPoint2: at(7.25, 14.05))
            line(at(10, 3.25), at(10, 5))
            line(at(10, 15), at(10, 16.75))
        case .notifications:
            path.move(to: at(3.5, 14.25))
            path.curve(to: at(5.5, 11), controlPoint1: at(4.75, 13.35), controlPoint2: at(5.5, 12.5))
            path.line(to: at(5.5, 7.75))
            path.appendArc(withCenter: at(10, 7.75), radius: 4.5, startAngle: 180, endAngle: 360)
            path.line(to: at(14.5, 11))
            path.curve(to: at(16.5, 14.25), controlPoint1: at(14.5, 12.5), controlPoint2: at(15.25, 13.35))
            path.close()
            path.move(to: at(11.75, 16.25))
            path.appendArc(withCenter: at(10, 14.836), radius: 2.25, startAngle: 38.94, endAngle: 141.06)
        case .privacyAndSecurity:
            path.appendRoundedRect(CGRect(x: 4.5, y: 9.25, width: 11, height: 7.5), xRadius: 2, yRadius: 2)
            path.move(to: at(6.75, 9.25))
            path.line(to: at(6.75, 6.5))
            path.appendArc(withCenter: at(10, 6.5), radius: 3.25, startAngle: 180, endAngle: 360)
            path.line(to: at(13.25, 9.25))
        case .connection:
            // One half of the chain; the other one is the same, turned around the middle.
            let half = NSBezierPath()
            half.move(to: at(8.78, 10.57))
            appendArc(to: half, end: at(13.75, 10.92), radius: 3.3)
            half.line(to: at(15.8, 8.87))
            appendArc(to: half, end: at(11.13, 4.2), radius: 3.3)
            half.line(to: at(9.93, 5.4))
            path.append(half)
            half.transform(using: AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 20, tY: 20))
            path.append(half)
        case .dataBudget:
            for (y, knob) in [(5, 7), (10, 13), (15, 8.75)] as [(CGFloat, CGFloat)] {
                line(at(3.25, y), at(knob - 1.75, y))
                line(at(knob + 1.75, y), at(16.75, y))
                path.appendOval(in: CGRect(x: knob - 1.75, y: y - 1.75, width: 3.5, height: 3.5))
            }
        case .about:
            path.appendOval(in: CGRect(x: 3.25, y: 3.25, width: 13.5, height: 13.5))
            line(at(10, 9.25), at(10, 13.75))
            line(at(10, 6.5), at(10, 6.55))
        }
        return path
    }

    /// The short way round from where the path stands, with falling angles.
    private static func appendArc(to path: NSBezierPath, end: CGPoint, radius: CGFloat) {
        let start = path.currentPoint, half = CGPoint(x: (start.x - end.x) / 2, y: (start.y - end.y) / 2)
        let square = half.x * half.x + half.y * half.y
        let reach = -sqrt(max(0, radius * radius - square) / square)
        let center = CGPoint(x: (start.x + end.x) / 2 + reach * half.y, y: (start.y + end.y) / 2 - reach * half.x)
        func angle(_ point: CGPoint) -> CGFloat { atan2(point.y - center.y, point.x - center.x) * 180 / .pi }
        path.appendArc(withCenter: center, radius: hypot(half.x, half.y) > radius ? hypot(half.x, half.y) : radius, startAngle: angle(start), endAngle: angle(end), clockwise: true)
    }
}
