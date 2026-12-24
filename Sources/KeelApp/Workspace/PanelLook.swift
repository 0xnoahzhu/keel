import AppKit
import KeelUI

/// What the groups of Settings and the sheets beside it have in common (`keel-glass.css`: `.gbox`, `.field`, `--focus`).
@MainActor
enum PanelLook {
    static let boxRadius: CGFloat = 11

    /// The title of a pane of Settings and of the shortcuts: 15, bold. The style `title3` is semibold.
    static var titleFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .bold, tabularDigits: false) }

    /// Draws the ground of a group. Its edge shows only for somebody who asked macOS for borders or more contrast.
    static func drawBox(_ rect: CGRect, theme: KeelTheme) {
        KeelDrawing.fillRoundedRect(rect, radius: boxRadius, color: theme.groupBox)
        if let edge = theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: boxRadius, lineWidth: 1, color: edge)
        }
    }

    /// The close button in a picture of a window that has no other one; in a window of its own macOS draws it.
    static func drawCloseButton(at origin: CGPoint) {
        KeelDrawing.fillRoundedRect(CGRect(origin: origin, size: CGSize(width: 14, height: 14)), radius: 7, color: KeelTheme.srgb(0xF2, 0x5C, 0x54))
    }

    /// The line between two rows of a group: ten points short of both sides.
    static func drawSeparator(atY y: CGFloat, width: CGFloat, theme: KeelTheme) {
        theme.separator.setFill()
        NSBezierPath(rect: CGRect(x: 10, y: y, width: max(0, width - 20), height: 1)).fill()
    }

    /// Ground of a field that a view of this part draws itself, with the ring of the keyboard outside of it.
    static func drawField(_ rect: CGRect, radius: CGFloat = KeelMetrics.controlRadiusMedium, isFocused: Bool, theme: KeelTheme) {
        KeelDrawing.drawField(rect, radius: radius, theme: theme)
        if isFocused { KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing) }
    }

    /// Height that `text` takes in lines of a design height `line`, in a column of `width`.
    static func height(of text: String, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin,
            attributes: attributes
        ).height)
    }
}

extension PanelLook {
    /// A text of 13 points in lines of 18, as the sheets write their sentences.
    static func sentence(_ text: String, color: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        (style.minimumLineHeight, style.maximumLineHeight) = (KeelTypography.lineHeight(18), KeelTypography.lineHeight(18))
        return NSAttributedString(string: text, attributes: [
            .font: KeelTypography.font(.body, tabularDigits: false), .foregroundColor: color, .paragraphStyle: style,
            .baselineOffset: 1 // The room of a higher line lies above the letters; half of it belongs below.
        ])
    }
}
