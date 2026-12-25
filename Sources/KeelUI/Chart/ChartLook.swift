import AppKit

/// The small button of the chart (`.btn.sm`, `.btn.mini.plain`), drawn on the canvas where there is no view for it.
public enum ChartButtonLook {
    public static let height: CGFloat = KeelControlSize.small.height
    public static let radius: CGFloat = KeelControlSize.small.cornerRadius
    public static let padding: CGFloat = KeelControlSize.small.horizontalPadding
    public static let fontSize: CGFloat = KeelControlSize.small.fontSize
    public static let miniHeight: CGFloat = KeelControlSize.mini.height
    public static let miniRadius: CGFloat = KeelControlSize.mini.cornerRadius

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
