import AppKit
import CoreText
import KeelCore
import Synchronization

/// Standard macOS 27 text styles with tabular figures and zero custom letter-spacing (`GLASS-KIT.md` §4.7, `MACOS27-MEASURED.md` §8, `A150`).
public enum KeelTextStyle: String, Sendable, Hashable, Codable, CaseIterable {
    /// `t-title2` 18 / 22 semibold — the title of every page, window, and sheet
    case title2
    /// `t-title3` 15 / 20
    case title3
    /// `t-head` 13 / 16 bold
    case headline
    /// `t-body` 13 / 16
    case body
    /// `t-callout` 12 / 15
    case callout
    /// `t-sub` 11 / 14
    case subheadline
    /// `t-foot` 11 / 14
    case footnote
    /// `mono` figures 12 / 16
    case monospaced

    public var pointSize: CGFloat {
        switch self {
        case .title2: return 18
        case .title3: return 15
        case .headline: return 13
        case .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote: return 11
        case .monospaced: return 12
        }
    }

    public var lineHeight: CGFloat {
        switch self {
        case .title2: return 22
        case .title3: return 20
        case .headline: return 16
        case .body: return 16
        case .callout: return 15
        case .subheadline: return 14
        case .footnote: return 14
        case .monospaced: return 16
        }
    }

    public func defaultWeight(emphasized: Bool) -> NSFont.Weight {
        switch self {
        case .title2:
            return .semibold
        case .headline:
            return .bold
        case .title3, .body, .callout, .subheadline, .footnote, .monospaced:
            return emphasized ? .semibold : .regular
        }
    }
}

/// System word font, Menlo figure font, and text attribution utilities (`LIQUID-GLASS-RULES.md` §7, `FORMAT.md`, `A150`).
public enum KeelTypography {
    /// Minimum font size across the interface: requests below this size receive 11 pt (`A150`).
    public static let minimumPointSize: CGFloat = 11

    /// Plain line height; kept as identity while callers transition from the removed text-size scale.
    public static func lineHeight(_ height: CGFloat) -> CGFloat { height }

    /// Plain column width; kept as identity while callers transition from the removed text-size scale.
    public static func columnWidth(_ width: CGFloat) -> CGFloat { width }

    /// Returns the macOS system font for `style`, or the Menlo figure font for `.monospaced`.
    public static func font(
        _ style: KeelTextStyle,
        emphasized: Bool = false,
        tabularDigits: Bool = true
    ) -> NSFont {
        let weight = style.defaultWeight(emphasized: emphasized)
        if style == .monospaced {
            return figures(ofSize: style.pointSize, weight: weight)
        }
        return systemFont(ofSize: style.pointSize, weight: weight, tabularDigits: tabularDigits)
    }

    /// Returns a system font of arbitrary `size` (floored at 11 pt) and `weight` with tabular figures enabled by default.
    public static func systemFont(
        ofSize size: CGFloat,
        weight: NSFont.Weight = .regular,
        tabularDigits: Bool = true
    ) -> NSFont {
        keptFont(tabularDigits ? .monospacedDigits : .plain, size: size, weight: weight)
    }

    /// Returns the figure font (Menlo) of `size` (floored at 11 pt) and `weight`: Menlo-Regular below `.semibold`,
    /// Menlo-Bold from `.semibold` on, falling back to the system's monospaced font if Menlo is unavailable.
    public static func figures(
        ofSize size: CGFloat,
        weight: NSFont.Weight = .regular
    ) -> NSFont {
        keptFont(.figures, size: size, weight: weight)
    }

    /// Returns the figure font (Menlo) matching a `KeelTextStyle`.
    public static func figures(
        _ style: KeelTextStyle,
        emphasized: Bool = false
    ) -> NSFont {
        figures(ofSize: style.pointSize, weight: style.defaultWeight(emphasized: emphasized))
    }

    // MARK: - Fonts are kept

    private enum FontKind: Hashable {
        case plain, monospacedDigits, monospaced, figures

        var request: Selector? {
            switch self {
            case .plain: return #selector(NSFont.systemFont(ofSize:weight:))
            case .monospacedDigits: return #selector(NSFont.monospacedDigitSystemFont(ofSize:weight:))
            case .monospaced: return #selector(NSFont.monospacedSystemFont(ofSize:weight:))
            case .figures: return nil
            }
        }
    }

    private struct FontKey: Hashable {
        let kind: FontKind
        let size: CGFloat
        let weight: CGFloat
    }

    private static let keptFonts = Mutex<[FontKey: NSFont]>([:])

    /// Gives a font and keeps it for the life of the process.
    ///
    /// AppKit itself keeps its fonts only weakly. When the last user of one lets go of it on another thread just as the
    /// next one asks for it, the answer is nothing, although AppKit declares that it always gives a font; text drawn with
    /// it ends the program. On macOS 27.3 this happened in about one of ten runs that drew the examples of the command
    /// palette. A font that is kept cannot go away, and drawing no longer makes a new one for every word.
    private static func keptFont(_ kind: FontKind, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let size = max(minimumPointSize, size)
        let keyWeight: CGFloat
        if kind == .figures {
            keyWeight = isFiguresBold(weight) ? NSFont.Weight.bold.rawValue : NSFont.Weight.regular.rawValue
        } else {
            keyWeight = weight.rawValue
        }
        let key = FontKey(kind: kind, size: size, weight: keyWeight)
        return keptFonts.withLock { fonts in
            if let font = fonts[key] { return font }
            if kind == .figures {
                let font = resolveFiguresFont(size: size, weight: weight) { name, pt in
                    NSFont(name: name, size: pt)
                }
                fonts[key] = font
                return font
            }
            for _ in 0..<1_000 {
                if let font = requestFont(kind, size: size, weight: weight) {
                    fonts[key] = font
                    return font
                }
            }
            return NSFont.preferredFont(forTextStyle: .body)
        }
    }

    private static func isFiguresBold(_ weight: NSFont.Weight) -> Bool {
        weight.rawValue >= NSFont.Weight.semibold.rawValue
    }

    /// Resolves Menlo-Regular/Menlo-Bold or falls back to the system's monospaced font when Menlo is absent.
    static func resolveFiguresFont(
        size: CGFloat,
        weight: NSFont.Weight,
        menloLookup: (String, CGFloat) -> NSFont?
    ) -> NSFont {
        let clamped = max(minimumPointSize, size)
        let bold = isFiguresBold(weight)
        if let menlo = menloLookup(bold ? "Menlo-Bold" : "Menlo-Regular", clamped) {
            return menlo
        }
        let fallbackWeight: NSFont.Weight = bold ? .bold : .regular
        for _ in 0..<1_000 {
            if let font = requestFont(.monospaced, size: clamped, weight: fallbackWeight) {
                return font
            }
        }
        return NSFont.preferredFont(forTextStyle: .body)
    }

    /// Asks AppKit for the font by a function whose type admits that there may be no answer.
    private static func requestFont(_ kind: FontKind, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        guard let selector = kind.request else { return nil }
        typealias Request = @convention(c) (AnyClass, Selector, CGFloat, CGFloat) -> NSFont?
        guard let method = class_getClassMethod(NSFont.self, selector) else { return nil }
        let request = unsafeBitCast(method_getImplementation(method), to: Request.self)
        return request(NSFont.self, selector, size, weight.rawValue)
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

    /// Measures single-line advance size for `text` in `font` (with optional `letterSpacing` kern).
    public static func measureSingleLine(_ text: String, font: NSFont, letterSpacing: CGFloat = 0) -> CGSize {
        guard !text.isEmpty else {
            return CGSize(width: 0, height: ceil(font.ascender - font.descender + font.leading))
        }
        let size = letterSpacing == 0
            ? lineSize(text, font: font)
            : (text as NSString).size(withAttributes: [.font: font, .kern: letterSpacing])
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

    /// The same font in another size (floored at 11 pt). `NSFont.withSize` drops the figures of equal width, and a price would jump with every tick.
    public static func resized(_ font: NSFont, to size: CGFloat) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: max(minimumPointSize, size)) ?? font
    }

    /// Whether `drawSingleLine` shows all of `text` in a place of this width.
    public static func fits(_ text: String, font: NSFont, width: CGFloat) -> Bool {
        measureSingleLine(text, font: font).width <= width
    }

    private struct KeptShift: @unchecked Sendable {
        let font: NSFont
        let shift: CGFloat
    }

    private static let keptBaselineShifts = Mutex<[ObjectIdentifier: KeptShift]>([:])

    /// Vertical adjustment so a figure font (Menlo) drawn in `drawSingleLine` shares the baseline
    /// of system-font letters of the same point size inside the same box.
    public static func baselineShift(for font: NSFont) -> CGFloat {
        let key = ObjectIdentifier(font)
        if let kept = keptBaselineShifts.withLock({ $0[key]?.shift }) { return kept }
        let reference = systemFont(ofSize: font.pointSize, weight: .regular, tabularDigits: false)
        let refHeight = lineSize("0", font: reference).height
        let fontHeight = lineSize("0", font: font).height
        let shift = (fontHeight - refHeight) * 0.5 + (reference.ascender.rounded() - font.ascender.rounded())
        let kept = KeptShift(font: font, shift: shift)
        keptBaselineShifts.withLock { shifts in
            if shifts.count >= 1_000 { shifts.removeAll(keepingCapacity: true) }
            shifts[key] = kept
        }
        return shift
    }

    /// Y coordinate of the glyph baseline when `drawSingleLine` draws `font` inside `rect`.
    public static func baselineY(in rect: CGRect, font: NSFont) -> CGFloat {
        let height = lineSize("0", font: font).height
        let drawY = rect.minY + (rect.height - height) * 0.5 + baselineShift(for: font)
        return drawY + font.ascender.rounded()
    }

    /// Top `minY` for a box of `boxHeight` so `drawSingleLine` places `font`'s baseline at `targetBaselineY`.
    public static func boxMinY(forBaseline targetBaselineY: CGFloat, boxHeight: CGFloat, font: NSFont) -> CGFloat {
        targetBaselineY - baselineY(in: CGRect(x: 0, y: 0, width: 100, height: boxHeight), font: font)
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

    /// Draws `text` vertically centered inside `rect` with horizontal `alignment` and tail truncation.
    /// Aligns figure-font baselines with system-font letters of the same point size inside the same box.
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
            measured = (text as NSString).size(withAttributes: attrs)
        }
        let excess = measured.width - rect.width
        if excess > 0, excess < CGFloat(text.count) * tightest {
            // A few points too long: the letters move together by a fraction of a point, as in the controls of macOS.
            attrs[.kern] = -(excess + 0.5) / CGFloat(text.count)
            measured = (text as NSString).size(withAttributes: attrs)
        }
        let drawY = rect.minY + (rect.height - measured.height) * 0.5 + baselineShift(for: font)
        let drawRect = CGRect(
            x: rect.minX,
            y: drawY,
            width: rect.width,
            height: ceil(measured.height)
        )
        DrawnTextRecorder.note(
            DrawnText(text: text, availableSize: rect.size, neededSize: measured, isWrapped: false, frame: drawRect)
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
        let raw = withoutHidden(text)
        var display = Localizer.nonBreakingClock(raw)
        var attrs = attributes(
            style: style,
            color: color,
            emphasized: emphasized,
            alignment: alignment,
            lineBreakMode: .byWordWrapping
        )
        if let lineHeight, let lines = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            (lines.minimumLineHeight, lines.maximumLineHeight) = (lineHeight, lineHeight)
            attrs[.paragraphStyle] = lines
            // The room of a higher line lies above the letters; half of it belongs below.
            let letters = font(style, emphasized: emphasized)
            attrs[.baselineOffset] = max(0, ((lines.minimumLineHeight - letters.ascender + letters.descender) / 2).rounded(.down))
        }
        // A view that measured the plain words has no room for the line that whole clock times can add: there the words break as they were measured (`A198`).
        func height(_ words: String) -> CGFloat {
            (words as NSString).boundingRect(
                with: CGSize(width: rect.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: attrs
            ).height
        }
        if display != raw, height(display) > rect.height + 0.5, height(raw) < height(display) { display = raw }
        // Without the leading of the font: together with an offset it would draw the lines closer than their height.
        let bounds = (display as NSString).boundingRect(
            with: CGSize(width: rect.width, height: rect.height),
            options: .usesLineFragmentOrigin,
            attributes: attrs
        )
        DrawnTextRecorder.note(
            DrawnText(
                text: raw,
                availableSize: rect.size,
                neededSize: (display as NSString).boundingRect(
                    with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin,
                    attributes: attrs
                ).size,
                isWrapped: true,
                frame: rect
            )
        )
        (display as NSString).draw(
            with: rect,
            options: .usesLineFragmentOrigin,
            attributes: attrs
        )
        return ceil(bounds.height)
    }
}
