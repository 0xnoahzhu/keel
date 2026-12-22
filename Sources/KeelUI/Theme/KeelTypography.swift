import AppKit
import CoreText

/// Standard macOS 27 text styles with tabular figures and zero custom letter-spacing (`GLASS-KIT.md` §4.7, `MACOS27-MEASURED.md` §8).
public enum KeelTextStyle: String, Sendable, Hashable, Codable, CaseIterable {
    /// `t-large` 26 / 32
    case largeTitle
    /// `t-title1` 22 / 26
    case title1
    /// `t-title2` 17 / 22
    case title2
    /// `t-title3` 15 / 20
    case title3
    /// `t-head` 13 / 16 semibold/bold
    case headline
    /// `t-body` 13 / 16
    case body
    /// `t-callout` 12 / 15
    case callout
    /// `t-sub` 11 / 14
    case subheadline
    /// `t-foot` 10 / 13
    case footnote
    /// `mono` 12 / 16
    case monospaced

    public var pointSize: CGFloat {
        switch self {
        case .largeTitle: return 26
        case .title1: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline: return 13
        case .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote: return 10
        case .monospaced: return 12
        }
    }

    public var lineHeight: CGFloat {
        switch self {
        case .largeTitle: return 32
        case .title1: return 26
        case .title2: return 22
        case .title3: return 20
        case .headline: return 16
        case .body: return 16
        case .callout: return 15
        case .subheadline: return 14
        case .footnote: return 13
        case .monospaced: return 16
        }
    }

    public func defaultWeight(emphasized: Bool) -> NSFont.Weight {
        switch self {
        case .headline:
            return emphasized ? .bold : .semibold
        case .largeTitle, .title1, .title2, .title3:
            return emphasized ? .bold : .medium
        case .body, .callout, .subheadline, .footnote, .monospaced:
            return emphasized ? .semibold : .regular
        }
    }
}

/// Tabular-figure system font and text attribution utilities (`LIQUID-GLASS-RULES.md` §7, `FORMAT.md`).
public enum KeelTypography {
    /// Returns the macOS system font with fixed-width tabular digits (`monospacedDigitSystemFont`) and natural system tracking.
    public static func font(
        _ style: KeelTextStyle,
        emphasized: Bool = false,
        tabularDigits: Bool = true
    ) -> NSFont {
        let weight = style.defaultWeight(emphasized: emphasized)
        if style == .monospaced {
            return NSFont.monospacedSystemFont(ofSize: style.pointSize, weight: weight)
        }
        return systemFont(ofSize: style.pointSize, weight: weight, tabularDigits: tabularDigits)
    }

    /// Returns a system font of arbitrary `size` and `weight` with tabular figures enabled by default.
    public static func systemFont(
        ofSize size: CGFloat,
        weight: NSFont.Weight = .regular,
        tabularDigits: Bool = true
    ) -> NSFont {
        if tabularDigits {
            return NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// Builds an `NSParagraphStyle` enforcing exact style line height, alignment, and truncation.
    public static func paragraphStyle(
        for style: KeelTextStyle,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) -> NSParagraphStyle {
        let mutable = NSMutableParagraphStyle()
        mutable.minimumLineHeight = style.lineHeight
        mutable.maximumLineHeight = style.lineHeight
        mutable.alignment = alignment
        mutable.lineBreakMode = lineBreakMode
        return mutable
    }

    /// Builds attributes dictionary for drawing or assigning `NSAttributedString`s with no custom letter-spacing.
    public static func attributes(
        style: KeelTextStyle,
        color: NSColor,
        emphasized: Bool = false,
        tabularDigits: Bool = true,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: font(style, emphasized: emphasized, tabularDigits: tabularDigits),
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle(
                for: style,
                alignment: alignment,
                lineBreakMode: lineBreakMode
            )
        ]
    }

    /// Measures single-line advance size for `text` in `font`.
    public static func measureSingleLine(_ text: String, font: NSFont) -> CGSize {
        guard !text.isEmpty else {
            return CGSize(width: 0, height: ceil(font.ascender - font.descender + font.leading))
        }
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    /// Draws `text` vertically centered inside `rect` with horizontal `alignment` and tail truncation.
    public static func drawSingleLine(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        let measured = (text as NSString).size(withAttributes: attrs)
        DrawnTextRecorder.note(
            DrawnText(text: text, availableSize: rect.size, neededSize: measured, isWrapped: false)
        )
        let drawY = rect.minY + (rect.height - measured.height) * 0.5
        let drawRect = CGRect(
            x: rect.minX,
            y: drawY,
            width: rect.width,
            height: ceil(measured.height)
        )
        (text as NSString).draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: attrs
        )
    }

    /// Draws wrapping multi-line `text` inside `rect` returning the bounding height used.
    @discardableResult
    public static func drawWrapped(
        _ text: String,
        in rect: CGRect,
        style: KeelTextStyle,
        color: NSColor,
        emphasized: Bool = false,
        alignment: NSTextAlignment = .left
    ) -> CGFloat {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return 0 }
        let attrs = attributes(
            style: style,
            color: color,
            emphasized: emphasized,
            alignment: alignment,
            lineBreakMode: .byWordWrapping
        )
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: rect.width, height: rect.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        DrawnTextRecorder.note(
            DrawnText(
                text: text,
                availableSize: rect.size,
                neededSize: (text as NSString).boundingRect(
                    with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs
                ).size,
                isWrapped: true
            )
        )
        (text as NSString).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return ceil(bounds.height)
    }
}
