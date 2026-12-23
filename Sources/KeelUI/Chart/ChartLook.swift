import AppKit

/// The small button of the chart (`.btn.sm`, `.btn.mini.plain`), drawn on the canvas where there is no view for it.
public enum ChartButtonLook {
    public static let height: CGFloat = 20
    public static let radius: CGFloat = 5
    public static let padding: CGFloat = 9
    public static let fontSize: CGFloat = 11
    public static let miniHeight: CGFloat = 16
    public static let miniRadius: CGFloat = 4

    /// Ground, hover or press and border of a small button. `fill` nil is the plain one, which shows itself under the pointer only.
    public static func drawGround(
        _ rect: CGRect, radius: CGFloat = radius, fill: NSColor?, isHovered: Bool = false, isPressed: Bool = false, theme: KeelTheme
    ) {
        if let fill { KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill) }
        if isPressed {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.pressOverlay)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
        }
        if let border = theme.controlEdge { KeelDrawing.strokeRoundedRect(rect, radius: radius, color: border) }
    }
}
