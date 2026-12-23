import AppKit
import KeelUI

/// The panel keeps its width in every window: a text that is a little too long for its place stands there whole and smaller,
/// not cut off (`PLAN.md` A30, point 8).
@MainActor
enum PeekFittingText {
    /// The largest size from `size` down to `smallest`, in half points, in which the whole text fits into `width`.
    static func font(
        for text: String, size: CGFloat, smallest: CGFloat, weight: NSFont.Weight = .regular, width: CGFloat
    ) -> NSFont {
        var candidate = size
        while candidate > smallest {
            let font = KeelTypography.systemFont(ofSize: candidate, weight: weight, tabularDigits: true)
            if KeelTypography.measureSingleLine(text, font: font).width <= width { return font }
            candidate -= 0.5
        }
        return KeelTypography.systemFont(ofSize: smallest, weight: weight, tabularDigits: true)
    }

    /// `Sell stop limit × 100` at a line of the chart. Where even the smallest size has no room for all of it, the size of the order
    /// goes, which the head of the panel or its row of orders names, and side and type are read whole.
    static func lineLabel(_ text: String, smallest: CGFloat, width: CGFloat) -> String {
        let font = KeelTypography.systemFont(ofSize: smallest, tabularDigits: true)
        guard KeelTypography.measureSingleLine(text, font: font).width > width, let size = text.range(of: " \u{00D7} ") else { return text }
        return String(text[..<size.lowerBound])
    }
}
