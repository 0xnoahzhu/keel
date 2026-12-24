import AppKit
import KeelUI

/// What the groups of Settings and the sheets beside it have in common (`keel-glass.css`: `.gbox`, `.field`, `--focus`).
@MainActor
enum PanelLook {
    static let boxRadius: CGFloat = 11

    /// The title of a pane of Settings and of the shortcuts: 15, bold. The style `title3` is semibold.
    static var titleFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .bold, tabularDigits: false) }

    /// Draws the ground of a group. Its edge shows only for somebody who asked macOS for borders or more contrast, or while
    /// Settings points at the group.
    static func drawBox(_ rect: CGRect, isHighlighted: Bool = false, theme: KeelTheme) {
        KeelDrawing.fillRoundedRect(rect, radius: boxRadius, color: theme.groupBox)
        if isHighlighted {
            KeelDrawing.strokeRoundedRect(rect, radius: boxRadius, lineWidth: 2, color: theme.tint)
        } else if let edge = theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: boxRadius, lineWidth: 1, color: edge)
        }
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
            options: [.usesLineFragmentOrigin, .usesFontLeading],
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
            .font: KeelTypography.font(.body, tabularDigits: false), .foregroundColor: color, .paragraphStyle: style
        ])
    }

    /// In a line of a fixed height the spare room lies above the letters; half of it belongs below, so such a text is drawn this much higher.
    /// (`baselineOffset` would make every line lower by the same amount.)
    static let lift: CGFloat = 1
}
