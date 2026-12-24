import AppKit
import KeelUI

/// Small measures that the views of the page share.
@MainActor
enum PortfolioLook {
    /// To the next half point, where a line of half a point is sharp.
    static func half(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }

    /// The height of `text` when it is broken into lines of `width`.
    static func wrappedHeight(_ text: String, style: KeelTextStyle, width: CGFloat) -> CGFloat {
        guard !text.isEmpty, width > 0 else { return 0 }
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: style, color: .black, lineBreakMode: .byWordWrapping)
        )
        return ceil(bounds.height)
    }

    // MARK: - The sentence of a tile: 12, in lines of 16

    private static func sentenceAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        var attributes = KeelTypography.attributes(style: .callout, color: color, lineBreakMode: .byWordWrapping)
        let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        paragraph.minimumLineHeight = KeelTypography.lineHeight(16)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        attributes[.paragraphStyle] = paragraph
        // A line that is higher than its letters has them at its foot: this lifts them to its middle.
        attributes[.baselineOffset] = 0.5
        return attributes
    }

    static func sentenceHeight(_ text: String, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: sentenceAttributes(color: .black)
        ).height)
    }

    static func drawSentence(_ text: String, in rect: CGRect, color: NSColor) {
        (KeelTypography.withoutHidden(text) as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: sentenceAttributes(color: color))
        DrawnTextRecorder.note(DrawnText(
            text: text, availableSize: rect.size, neededSize: CGSize(width: rect.width, height: sentenceHeight(text, width: rect.width)), isWrapped: true
        ))
    }
}
