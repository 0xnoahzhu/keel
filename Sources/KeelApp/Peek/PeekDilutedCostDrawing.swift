import AppKit
import KeelCore
import KeelUI

/// The rounds of the diluted cost in Details: the days, the trades and what came of them, 26 points high each (`panel.css`, `qp-tc-*`).
@MainActor
enum PeekDilutedCostDrawing {
    private static let daysWidth: CGFloat = 104
    private static let gap: CGFloat = 10

    static func noteHeight(_ text: String, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes(color: .textColor)
        ).height)
    }

    static func draw(note: String, in rect: CGRect, theme: KeelTheme) {
        (note as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(color: theme.muted))
    }

    private static func attributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = KeelTypography.lineHeight(16)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        return [
            .font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true), .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    }

    static func draw(_ lines: [(line: DilutedCostViewModel.Line, rect: CGRect)], theme: KeelTheme) {
        guard !lines.isEmpty else { return }
        func font(_ line: DilutedCostViewModel.Line) -> NSFont {
            KeelTypography.systemFont(ofSize: 12, weight: line.isSum ? .semibold : .regular, tabularDigits: true)
        }
        // Days of another year name it: then all lines give their days more room, so that the trades stay in one column.
        let days = max(daysWidth, lines.map { ceil(KeelTypography.measureSingleLine($0.line.days, font: font($0.line)).width) + 1 }.max() ?? 0)
        func room(_ line: DilutedCostViewModel.Line, _ rect: CGRect) -> CGFloat {
            max(0, rect.width - days - ceil(KeelTypography.measureSingleLine(line.value, font: font(line)).width) - 1 - 2 * gap)
        }
        // Where one line is too long for its place all of them are a little smaller: they stay one column.
        let tradesFont = lines.map { PeekFittingText.font(for: $0.line.text, size: 12, smallest: 9.5, width: room($0.line, $0.rect)) }
            .min { $0.pointSize < $1.pointSize }
        for (line, rect) in lines {
            let own = font(line)
            let valueWidth = ceil(KeelTypography.measureSingleLine(line.value, font: own).width) + 1
            KeelTypography.drawSingleLine(
                line.days, in: CGRect(x: rect.minX, y: rect.minY, width: days, height: rect.height), font: own,
                color: line.isSum ? theme.text : theme.muted
            )
            KeelTypography.drawSingleLine(
                line.text, in: CGRect(x: rect.minX + days + gap, y: rect.minY, width: room(line, rect), height: rect.height),
                font: tradesFont ?? own, color: theme.text
            )
            KeelTypography.drawSingleLine(
                line.value, in: CGRect(x: rect.maxX - valueWidth, y: rect.minY, width: valueWidth, height: rect.height), font: own,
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
