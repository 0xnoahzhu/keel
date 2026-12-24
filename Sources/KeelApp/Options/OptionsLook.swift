import AppKit
import KeelCore
import KeelUI

/// Colors and small controls of the option chain and of the strategy builder, which draw their buttons, tags and cards
/// themselves: one place says how those look (`keel-glass.css`: `.btn.sm`, `.tag`, `.gbox`, `.th`).
@MainActor
enum OptionsLook {
    static let buttonRadius: CGFloat = 5
    static let buttonHeight: CGFloat = 20
    static let buttonPadding: CGFloat = 9
    static let tagHeight: CGFloat = 16
    static let tagPadding: CGFloat = 5
    static let cardRadius: CGFloat = 11
    /// What a chain that stands still is drawn with (`.op-fz`).
    static let frozenAlpha: CGFloat = 0.55

    static var buttonFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true) }
    static var tagFont: NSFont { KeelTypography.systemFont(ofSize: 10, weight: .semibold, tabularDigits: true) }

    private static func color(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
                .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } == true ? dark : light
        }
    }

    /// The contracts in the money (`.op-itm`).
    static let inTheMoney = color(
        dark: KeelTheme.srgb(0xE6, 0xE6, 0xEA, alpha: 0.06), light: KeelTheme.srgb(0x1D, 0x1D, 0x1F, alpha: 0.06)
    )

    /// Controls have no edge, except where macOS is asked to show one.
    static func drawEdge(of rect: CGRect, radius: CGFloat, theme: KeelTheme) {
        guard let edge = theme.controlEdge else { return }
        KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1, color: edge)
    }

    static func buttonWidth(_ title: String) -> CGFloat {
        ceil(KeelTypography.measureSingleLine(title, font: buttonFont).width + 2 * buttonPadding)
    }

    /// The small button (`.btn.sm`), with its title or with what the caller draws on it.
    static func drawButton(_ title: String?, in rect: CGRect, isHovered: Bool, ink: NSColor? = nil, theme: KeelTheme) {
        KeelDrawing.fillRoundedRect(rect, radius: buttonRadius, color: theme.controlFill)
        if isHovered { KeelDrawing.fillRoundedRect(rect, radius: buttonRadius, color: theme.hoverOverlay) }
        drawEdge(of: rect, radius: buttonRadius, theme: theme)
        if let title {
            KeelTypography.drawSingleLine(title, in: rect, font: buttonFont, color: ink ?? theme.text, alignment: .center)
        }
    }

    static func tagWidth(_ text: String) -> CGFloat {
        ceil(KeelTypography.measureSingleLine(text, font: tagFont).width + 2 * tagPadding)
    }

    static func drawTag(_ text: String, in rect: CGRect, fill: NSColor, ink: NSColor) {
        KeelDrawing.fillRoundedRect(rect, radius: 4, color: fill)
        KeelTypography.drawSingleLine(text, in: rect, font: tagFont, color: ink, alignment: .center)
    }

    /// A group of the builder (`.gbox`).
    static func drawCard(_ rect: CGRect, theme: KeelTheme) {
        KeelDrawing.fillRoundedRect(rect, radius: cardRadius, color: theme.groupBox)
        drawEdge(of: rect, radius: cardRadius, theme: theme)
    }

    // MARK: Text of several lines

    enum Paragraph {
        /// The name of a figure, 11 in lines of 13.
        case name
        /// The sentence of an empty pane, 13 in lines of 18 (`.op-bempty`).
        case sentence
        /// A note, 12 in lines of 15.
        case note
        /// The value of a figure, 13 in lines of 16.
        case value
    }

    private static func attributes(_ kind: Paragraph, color: NSColor) -> [NSAttributedString.Key: Any] {
        let size: CGFloat, line: CGFloat
        switch kind {
        case .note: return KeelTypography.attributes(style: .callout, color: color, lineBreakMode: .byWordWrapping)
        case .value: return KeelTypography.attributes(style: .body, color: color, emphasized: true, lineBreakMode: .byWordWrapping)
        case .name: (size, line) = (11, 13)
        case .sentence: (size, line) = (13, 18)
        }
        let font = KeelTypography.systemFont(ofSize: size, weight: .regular, tabularDigits: true)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        // Drawn without `usesFontLeading`, which would let the raised letters eat up the room between the lines.
        let spare = line - (font.ascender - font.descender + font.leading)
        return [.font: font, .foregroundColor: color, .paragraphStyle: style, .baselineOffset: max(0, (spare * 0.5).rounded(.down))]
    }

    static func height(of text: String, _ kind: Paragraph, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: max(40, width), height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin, attributes: attributes(kind, color: .black)
        ).height)
    }

    static func draw(_ text: String, _ kind: Paragraph, in rect: CGRect, color: NSColor) {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }
        switch kind {
        case .note: KeelTypography.drawWrapped(text, in: rect, style: .callout, color: color)
        case .value: KeelTypography.drawWrapped(text, in: rect, style: .body, color: color, emphasized: true)
        case .name, .sentence:
            let attributes = attributes(kind, color: color)
            (KeelTypography.withoutHidden(text) as NSString).draw(with: rect, options: .usesLineFragmentOrigin, attributes: attributes)
            DrawnTextRecorder.note(DrawnText(
                text: text, availableSize: rect.size,
                neededSize: CGSize(width: rect.width, height: PanelLook.height(of: text, attributes: attributes, width: rect.width)),
                isWrapped: true
            ))
        }
    }
}

extension OptionsLook {
    /// The strike stays whole: in a narrow column the tags give up their margins, then their place. `Adj` is the last to go: it
    /// tells the row from the standard one of the same strike (`A93`).
    static func tagsThatFit(_ all: [OptionStrikeTag], room: CGFloat) -> (tags: [(tag: OptionStrikeTag, width: CGFloat)], gap: CGFloat) {
        func total(_ tags: [(tag: OptionStrikeTag, width: CGFloat)], _ gap: CGFloat) -> CGFloat { tags.reduce(0) { $0 + $1.width + gap } }
        let whole = all.map { (tag: $0, width: tagWidth($0.text)) }
        if total(whole, 4) <= room { return (whole, 4) }
        var tight = all.map { (tag: $0, width: KeelTypography.measureSingleLine($0.text, font: tagFont).width + 2) }
        while !tight.isEmpty, total(tight, 2) > room {
            tight.remove(at: tight.lastIndex { $0.tag.id != .adjusted } ?? tight.count - 1)
        }
        return (tight, 2)
    }
}
