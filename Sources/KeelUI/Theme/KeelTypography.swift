import AppKit
import CoreText
import Synchronization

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

    public var lineHeight: CGFloat { KeelTypography.lineHeight(defaultLineHeight) }

    private var defaultLineHeight: CGFloat {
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
            return .bold
        case .largeTitle, .title1, .title2:
            return emphasized ? .bold : .regular
        case .title3:
            return emphasized ? .semibold : .regular
        case .body, .callout, .subheadline, .footnote, .monospaced:
            return emphasized ? .semibold : .regular
        }
    }
}

/// Where the size of the texts is kept. The app has one; a test that changes the size works with one of its own.
public final class KeelTextSizeScope: Sendable {
    private let step: Mutex<CGFloat>

    public init(step: CGFloat = 0) {
        self.step = Mutex(step)
    }

    public var textStep: CGFloat {
        get { step.withLock { $0 } }
        set { step.withLock { $0 = newValue } }
    }
}

/// Tabular-figure system font and text attribution utilities (`LIQUID-GLASS-RULES.md` §7, `FORMAT.md`).
public enum KeelTypography {
    @TaskLocal public static var textSizeScope = KeelTextSizeScope()

    /// Points that Settings > General > Text size adds to every text: -1, 0 or 1. The sizes that views ask for are those
    /// of the design; the step is added here, so no view can forget it. `KeelTheme.textStep` tells the views to measure again.
    public static var textStep: CGFloat {
        get { textSizeScope.textStep }
        set { textSizeScope.textStep = newValue }
    }

    /// The height of a line that the design gives as `height`, with the user's text size.
    public static func lineHeight(_ height: CGFloat) -> CGFloat { height + textStep }

    /// The width of a table column that has `width` at the usual text size. A smaller text keeps the place it has.
    public static func columnWidth(_ width: CGFloat) -> CGFloat { width * columnScale }
    public static var columnScale: CGFloat { textStep > 0 ? 1 + textStep / 12 : 1 }

    /// Returns the macOS system font with fixed-width tabular digits (`monospacedDigitSystemFont`) and natural system tracking.
    public static func font(
        _ style: KeelTextStyle,
        emphasized: Bool = false,
        tabularDigits: Bool = true
    ) -> NSFont {
        let weight = style.defaultWeight(emphasized: emphasized)
        if style == .monospaced {
            return keptFont(.monospaced, size: style.pointSize, weight: weight)
        }
        return systemFont(ofSize: style.pointSize, weight: weight, tabularDigits: tabularDigits)
    }

    /// Returns a system font of arbitrary `size` and `weight` with tabular figures enabled by default.
    public static func systemFont(
        ofSize size: CGFloat,
        weight: NSFont.Weight = .regular,
        tabularDigits: Bool = true
    ) -> NSFont {
        keptFont(tabularDigits ? .monospacedDigits : .plain, size: size, weight: weight)
    }

    // MARK: - Fonts are kept

    private enum FontKind: Hashable {
        case plain, monospacedDigits, monospaced

        var request: Selector {
            switch self {
            case .plain: return #selector(NSFont.systemFont(ofSize:weight:))
            case .monospacedDigits: return #selector(NSFont.monospacedDigitSystemFont(ofSize:weight:))
            case .monospaced: return #selector(NSFont.monospacedSystemFont(ofSize:weight:))
            }
        }
    }

    private struct FontKey: Hashable {
        let kind: FontKind
        let size: CGFloat
        let weight: CGFloat
    }

    private static let keptFonts = Mutex<[FontKey: NSFont]>([:])

    /// Gives a system font and keeps it for the life of the process.
    ///
    /// AppKit itself keeps its fonts only weakly. When the last user of one lets go of it on another thread just as the
    /// next one asks for it, the answer is nothing, although AppKit declares that it always gives a font; text drawn with
    /// it ends the program. On macOS 27.3 this happened in about one of ten runs that drew the examples of the command
    /// palette. A font that is kept cannot go away, and drawing no longer makes a new one for every word.
    private static func keptFont(_ kind: FontKind, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let size = size + textStep
        let key = FontKey(kind: kind, size: size, weight: weight.rawValue)
        return keptFonts.withLock { fonts in
            if let font = fonts[key] { return font }
            for _ in 0..<1_000 {
                if let font = requestFont(kind, size: size, weight: weight) {
                    fonts[key] = font
                    return font
                }
            }
            return NSFont.preferredFont(forTextStyle: .body)
        }
    }

    /// Asks AppKit for the font by a function whose type admits that there may be no answer.
    private static func requestFont(_ kind: FontKind, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        typealias Request = @convention(c) (AnyClass, Selector, CGFloat, CGFloat) -> NSFont?
        guard let method = class_getClassMethod(NSFont.self, kind.request) else { return nil }
        let request = unsafeBitCast(method_getImplementation(method), to: Request.self)
        return request(NSFont.self, kind.request, size, weight.rawValue)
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

    /// For a placeholder in a field: without it AppKit cuts a long one off in the middle of a letter instead of with an ellipsis.
    static func placeholderParagraph(_ alignment: NSTextAlignment) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        return paragraph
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

    // MARK: - Sizes are kept

    private struct SizeKey: Hashable {
        let text: String
        let font: ObjectIdentifier
    }

    /// The font is held, so that no other one gets its identity. Nobody changes it, or reads it here.
    private struct KeptSize: @unchecked Sendable {
        let font: NSFont
        let size: CGSize
    }

    private static let keptSizes = Mutex<[SizeKey: KeptSize]>([:])

    /// The size of a line. The same prices and names are measured with every tick and every move of the pointer.
    private static func lineSize(_ text: String, font: NSFont) -> CGSize {
        let key = SizeKey(text: text, font: ObjectIdentifier(font))
        if let kept = keptSizes.withLock({ $0[key]?.size }) { return kept }
        let size = (text as NSString).size(withAttributes: [.font: font])
        let kept = KeptSize(font: font, size: size)
        keptSizes.withLock { sizes in
            if sizes.count >= 4_000 { sizes.removeAll(keepingCapacity: true) }
            sizes[key] = kept
        }
        return size
    }

    /// Measures single-line advance size for `text` in `font`.
    public static func measureSingleLine(_ text: String, font: NSFont) -> CGSize {
        guard !text.isEmpty else {
            return CGSize(width: 0, height: ceil(font.ascender - font.descender + font.leading))
        }
        let size = lineSize(text, font: font)
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    /// `text` in one line when it fits `width`, otherwise in two, broken where the language breaks a line.
    public static func inTwoLines(_ text: String, font: NSFont, width: CGFloat) -> [String] {
        guard width > 0, measureSingleLine(text, font: font).width > width else { return [text] }
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let whole = text as NSString
        let first = CTTypesetterSuggestLineBreak(setter, 0, Double(width))
        guard first > 0, first < whole.length else { return [text] }
        return [whole.substring(to: first), whole.substring(from: first)].map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The same font in another size. `NSFont.withSize` drops the figures of equal width, and a price would jump with every tick.
    public static func resized(_ font: NSFont, to size: CGFloat) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: size) ?? font
    }

    /// Whether `drawSingleLine` shows all of `text` in a place of this width.
    public static func fits(_ text: String, font: NSFont, width: CGFloat) -> Bool {
        let step = max(0, textStep)
        return measureSingleLine(text, font: font).width <= width
            || step > 0 && measureSingleLine(text, font: resized(font, to: font.pointSize - step)).width <= width
    }

    private static let tightest: CGFloat = 0.45

    /// Dots stand in their place while a picture is taken that somebody else may see: the numbers of the accounts, however they are
    /// written. The longest first.
    @MainActor public static var hiddenTexts: [String] = []

    /// `text` with dots in place of `hiddenTexts`. For what a view draws without the functions below.
    public static func withoutHidden(_ text: String) -> String {
        guard Thread.isMainThread else { return text }
        return MainActor.assumeIsolated { hiddenTexts }.reduce(text) { text, hidden in
            text.contains(hidden) ? text.replacing(hidden, with: String(repeating: "\u{2022}", count: hidden.count)) : text
        }
    }

    /// The same for a text with its looks: every hidden part has as many dots as it had letters.
    public static func withoutHidden(_ text: NSAttributedString) -> NSAttributedString {
        let (before, after) = (text.string, withoutHidden(text.string))
        guard before != after else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        for (place, letter) in zip(before.indices, after) where before[place] != letter {
            result.mutableString.replaceCharacters(in: NSRange(place...place, in: before), with: String(letter))
        }
        return result
    }

    /// Draws `text` vertically centered inside `rect` with horizontal `alignment` and tail truncation. A place has a fixed width:
    /// a large text that does not fit is drawn at the usual size, so what is whole there is never cut off at the large one.
    public static func drawSingleLine(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail,
        letterSpacing: CGFloat = 0
    ) {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }
        let text = withoutHidden(text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        var measured = lineSize(text, font: font)
        if letterSpacing != 0 {
            attrs[.kern] = letterSpacing
            measured.width += letterSpacing * CGFloat(text.count)
        }
        let step = textStep
        if step > 0, measured.width > rect.width {
            attrs[.font] = resized(font, to: font.pointSize - step)
            measured = (text as NSString).size(withAttributes: attrs)
        }
        let excess = measured.width - rect.width
        if excess > 0, excess < CGFloat(text.count) * tightest {
            // A few points too long: the letters move together by a fraction of a point, as in the controls of macOS.
            attrs[.kern] = -(excess + 0.5) / CGFloat(text.count)
            measured = (text as NSString).size(withAttributes: attrs)
        }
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
        alignment: NSTextAlignment = .left,
        lineHeight: CGFloat? = nil
    ) -> CGFloat {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return 0 }
        let text = withoutHidden(text)
        var attrs = attributes(
            style: style,
            color: color,
            emphasized: emphasized,
            alignment: alignment,
            lineBreakMode: .byWordWrapping
        )
        if let lineHeight, let lines = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            (lines.minimumLineHeight, lines.maximumLineHeight) = (self.lineHeight(lineHeight), self.lineHeight(lineHeight))
            attrs[.paragraphStyle] = lines
            // The room of a higher line lies above the letters; half of it belongs below.
            let letters = font(style, emphasized: emphasized)
            attrs[.baselineOffset] = max(0, ((lines.minimumLineHeight - letters.ascender + letters.descender) / 2).rounded(.down))
        }
        // Without the leading of the font: together with an offset it would draw the lines closer than their height.
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: rect.width, height: rect.height),
            options: .usesLineFragmentOrigin,
            attributes: attrs
        )
        DrawnTextRecorder.note(
            DrawnText(
                text: text,
                availableSize: rect.size,
                neededSize: (text as NSString).boundingRect(
                    with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin,
                    attributes: attrs
                ).size,
                isWrapped: true
            )
        )
        (text as NSString).draw(
            with: rect,
            options: .usesLineFragmentOrigin,
            attributes: attrs
        )
        return ceil(bounds.height)
    }
}
