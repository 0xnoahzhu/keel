import AppKit
import KeelUI

/// The panel keeps its width in every window: a text that is a little too long for its place stands there whole and smaller,
/// not cut off (`PLAN.md` A30, point 8).
@MainActor
enum PeekFittingText {
    /// The largest size from `size` down to `smallest` (floored at 11 pt), in half points, in which the whole text fits into `width`.
    static func font(
        for text: String, size: CGFloat, smallest: CGFloat, weight: NSFont.Weight = .regular, figures: Bool = false, width: CGFloat
    ) -> NSFont {
        let floor = max(KeelTypography.minimumPointSize, smallest)
        var candidate = max(floor, size)
        while candidate > floor {
            let font = figures
                ? KeelTypography.figures(ofSize: candidate, weight: weight)
                : KeelTypography.systemFont(ofSize: candidate, weight: weight, tabularDigits: true)
            if KeelTypography.measureSingleLine(text, font: font).width <= width { return font }
            candidate -= 0.5
        }
        return figures
            ? KeelTypography.figures(ofSize: floor, weight: weight)
            : KeelTypography.systemFont(ofSize: floor, weight: weight, tabularDigits: true)
    }

    /// `Sell stop limit × 100` at a line of the chart. Where even the smallest size has no room for all of it, the size of the order
    /// goes, which the head of the panel or its row of orders names, and side and type are read whole. The longest English types leave
    /// their side out too, for the same reason: `Trailing stop limit`, `Trailing if touched`.
    static func lineLabel(_ text: String, smallest: CGFloat, width: CGFloat) -> String {
        let font = KeelTypography.systemFont(ofSize: max(KeelTypography.minimumPointSize, smallest), tabularDigits: true)
        func fits(_ text: String) -> Bool { KeelTypography.measureSingleLine(text, font: font).width <= width }
        guard !fits(text), let size = text.range(of: " \u{00D7} ") else { return text }
        let order = String(text[..<size.lowerBound])
        guard !fits(order), let side = ["Buy ", "Sell "].first(where: order.hasPrefix) else { return order }
        let type = order.dropFirst(side.count).replacing("trailing market if", with: "trailing if")
        return type.prefix(1).uppercased() + type.dropFirst()
    }
}
