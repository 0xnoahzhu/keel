import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The rounds of the diluted cost in Details: the days, the trades and what came of them (`panel.css`, `qp-tc-*`).
@MainActor
enum PeekDilutedCostDrawing {
    private static let daysWidth: CGFloat = 104
    private static let gap: CGFloat = 10
    private static let morePaddingY: CGFloat = 6

    static func noteHeight(_ text: String, width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: wrappedAttributes(font: noteFont, color: .textColor)
        ).height)
    }

    static func draw(note: String, in rect: CGRect, theme: KeelTheme) {
        guard !note.isEmpty else { return }
        let attrs = wrappedAttributes(font: noteFont, color: theme.muted)
        let needed = (note as NSString).boundingRect(
            with: CGSize(width: rect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: attrs
        ).size
        DrawnTextRecorder.note(DrawnText(text: note, availableSize: rect.size, neededSize: needed, isWrapped: true, frame: rect))
        (note as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: attrs)
    }

    private static var noteFont: NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
    }

    private static func wordFont(_ line: DilutedCostViewModel.Line) -> NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: line.isSum ? .semibold : .regular, tabularDigits: false)
    }

    private static func figureFont(_ line: DilutedCostViewModel.Line) -> NSFont {
        KeelTypography.figures(ofSize: 12, weight: line.isSum ? .semibold : .regular)
    }

    private static func wrappedAttributes(font: NSFont, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = KeelTypography.lineHeight(16)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        let baseline = max(0, ((paragraph.minimumLineHeight - font.ascender + font.descender) / 2).rounded(.down))
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph, .baselineOffset: baseline]
    }

    private static func wrappedHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        guard !text.isEmpty, width > 0 else { return KeelTypography.lineHeight(16) }
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: wrappedAttributes(font: font, color: .textColor)
        )
        return max(KeelTypography.lineHeight(16), ceil(bounds.height))
    }

    /// Days of another year name it: then all lines give their days more room, so that the trades stay in one column.
    /// `.qp-tc-l.more .qp-tc-d` wraps within the column instead of widening it.
    private static func resolvedDaysWidth(for lines: [DilutedCostViewModel.Line]) -> CGFloat {
        max(
            daysWidth,
            lines.filter { !$0.isMore }.map { ceil(KeelTypography.measureSingleLine($0.days, font: wordFont($0)).width) + 1 }.max() ?? 0
        )
    }

    private static func middleWidth(for line: DilutedCostViewModel.Line, totalWidth: CGFloat, days: CGFloat) -> CGFloat {
        max(0, totalWidth - days - ceil(KeelTypography.measureSingleLine(line.value, font: figureFont(line)).width) - 1 - 2 * gap)
    }

    static func layout(
        _ lines: [DilutedCostViewModel.Line], originX: CGFloat, startY: CGFloat, width: CGFloat
    ) -> (placed: [(line: DilutedCostViewModel.Line, rect: CGRect)], endY: CGFloat) {
        guard !lines.isEmpty else { return ([], startY) }
        let days = resolvedDaysWidth(for: lines)
        let regularHeight = KeelTypography.lineHeight(26)
        let moreMinHeight = KeelTypography.lineHeight(28)
        var cursorY = startY
        var placed: [(line: DilutedCostViewModel.Line, rect: CGRect)] = []
        for line in lines {
            let height: CGFloat
            if line.isMore {
                let daysH = wrappedHeight(line.days, width: days, font: wordFont(line))
                let textH = wrappedHeight(line.text, width: middleWidth(for: line, totalWidth: width, days: days), font: noteFont)
                height = max(moreMinHeight, max(daysH, textH) + morePaddingY * 2)
            } else {
                height = regularHeight
            }
            placed.append((line, CGRect(x: originX, y: cursorY, width: width, height: height)))
            cursorY += height
        }
        return (placed, cursorY)
    }

    static func draw(_ lines: [(line: DilutedCostViewModel.Line, rect: CGRect)], theme: KeelTheme) {
        guard !lines.isEmpty else { return }
        let days = resolvedDaysWidth(for: lines.map(\.line))
        func room(_ line: DilutedCostViewModel.Line, _ rect: CGRect) -> CGFloat {
            middleWidth(for: line, totalWidth: rect.width, days: days)
        }
        // Where one non-wrapping line is too long for its place all of them are a little smaller, never below 11 pt: they stay one column.
        let tradesFont = lines.filter { !$0.line.isMore }
            .map { PeekFittingText.font(for: $0.line.text, size: 12, smallest: KeelTypography.minimumPointSize, width: room($0.line, $0.rect)) }
            .min { $0.pointSize < $1.pointSize }
        for (line, rect) in lines {
            let ownWord = wordFont(line)
            let ownFigure = figureFont(line)
            let valueWidth = ceil(KeelTypography.measureSingleLine(line.value, font: ownFigure).width) + 1
            let middleRoom = room(line, rect)
            if line.isMore {
                // `.qp-tc-l.more`: top separator hairline, wrapped label and wrapped detail, vertically centered.
                theme.separator.setFill()
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1).fill()

                let isDash = line.value == KeelFormat.emDash
                let daysAttrs = wrappedAttributes(font: ownWord, color: theme.text)
                let daysNeeded = (line.days as NSString).boundingRect(
                    with: CGSize(width: days, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: daysAttrs
                ).size
                let daysH = max(KeelTypography.lineHeight(16), ceil(daysNeeded.height))
                let daysRect = CGRect(x: rect.minX, y: rect.minY + floor((rect.height - daysH) / 2), width: days, height: daysH)
                DrawnTextRecorder.note(DrawnText(text: line.days, availableSize: daysRect.size, neededSize: daysNeeded, isWrapped: true, frame: daysRect))
                (line.days as NSString).draw(with: daysRect, options: [.usesLineFragmentOrigin], attributes: daysAttrs)

                let textAttrs = wrappedAttributes(font: noteFont, color: isDash ? theme.muted : theme.text)
                let textNeeded = (line.text as NSString).boundingRect(
                    with: CGSize(width: middleRoom, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: textAttrs
                ).size
                let textH = max(KeelTypography.lineHeight(16), ceil(textNeeded.height))
                let textRect = CGRect(x: rect.minX + days + gap, y: rect.minY + floor((rect.height - textH) / 2), width: middleRoom, height: textH)
                DrawnTextRecorder.note(DrawnText(text: line.text, availableSize: textRect.size, neededSize: textNeeded, isWrapped: true, frame: textRect))
                (line.text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin], attributes: textAttrs)

                KeelTypography.drawSingleLine(
                    line.value, in: CGRect(x: rect.maxX - valueWidth, y: rect.minY, width: valueWidth, height: rect.height), font: ownFigure,
                    color: isDash ? theme.muted : theme.text, alignment: .right
                )
            } else {
                KeelTypography.drawSingleLine(
                    line.days, in: CGRect(x: rect.minX, y: rect.minY, width: days, height: rect.height), font: ownWord,
                    color: line.isSum ? theme.text : theme.muted
                )
                KeelTypography.drawSingleLine(
                    line.text, in: CGRect(x: rect.minX + days + gap, y: rect.minY, width: middleRoom, height: rect.height),
                    font: tradesFont ?? ownWord, color: theme.text
                )
                KeelTypography.drawSingleLine(
                    line.value, in: CGRect(x: rect.maxX - valueWidth, y: rect.minY, width: valueWidth, height: rect.height), font: ownFigure,
                    color: line.sign == 0 ? theme.text : PeekThemePalette.foreground(for: line.sign > 0 ? .up : .down, theme: theme),
                    alignment: .right
                )
                if !line.isSum {
                    theme.separator.setFill()
                    CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
                }
            }
        }
    }
}
