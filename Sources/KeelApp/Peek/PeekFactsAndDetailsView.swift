import AppKit
import KeelCore
import KeelDomain
import KeelUI

// MARK: - Shared Fact Grid Layout & Drawing (`panel-facts.html`, `panel-fact.html`, `PANEL.md` §W.6)

@MainActor
internal enum PeekFactGridRenderer {
    struct PlacedFactItem {
        let row: PeekFactRowViewModel
        let frame: CGRect
        /// The value stands in two lines, on the right as ever.
        var isWrapped = false
    }

    /// The parts of a value that is too long for one line beside its label: the figure, then its addition.
    private static func wrappedLines(of row: PeekFactRowViewModel) -> [(text: String, isNote: Bool)] {
        guard case .text(let value, _, _, let note, _) = row.kind else { return [] }
        return [(value, false)] + (note.flatMap { $0.isEmpty ? nil : [($0, true)] } ?? [])
    }

    private static func labelWidth(of row: PeekFactRowViewModel) -> CGFloat {
        guard row.hasLabel else { return 0 }
        return KeelTypography.measureSingleLine(row.label, font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)).width + 2
    }

    /// Whether label, value and note stand whole in one line.
    private static func fitsInOneLine(_ row: PeekFactRowViewModel, width: CGFloat) -> Bool {
        guard case .text(let value, _, _, let note, _) = row.kind, !row.isTall else { return true }
        let label = labelWidth(of: row)
        guard label <= width * 0.58 else { return false }
        let room = width - (row.hasLabel ? label + 10 : 0)
        let words = KeelTypography.measureSingleLine(value, font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)).width + 1
        guard let note, !note.isEmpty else { return words <= room }
        let addition = KeelTypography.measureSingleLine(note, font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)).width + 1
        return addition <= room * 0.62 && words + 7 + addition <= room
    }

    private static func wrappedAttributes(isNote: Bool, color: NSColor) -> [NSAttributedString.Key: Any] {
        var attributes = KeelTypography.attributes(style: .body, color: color, alignment: .right, lineBreakMode: .byWordWrapping)
        attributes[.font] = KeelTypography.systemFont(ofSize: isNote ? 12 : 13, weight: .regular, tabularDigits: true)
        return attributes
    }

    /// The height of each part of a value, and whether every line has room.
    private static func wrappedHeights(of row: PeekFactRowViewModel, width: CGFloat) -> (heights: [CGFloat], lines: Int) {
        let room = max(40, width - (row.hasLabel ? min(width * 0.58, labelWidth(of: row)) + 10 : 0))
        var lines = 0
        let heights = wrappedLines(of: row).map { part in
            let attributes = wrappedAttributes(isNote: part.isNote, color: .black)
            let height = ceil((part.text as NSString).boundingRect(
                with: CGSize(width: room, height: 400), options: [.usesLineFragmentOrigin], attributes: attributes
            ).height)
            let one = ceil(("0" as NSString).size(withAttributes: attributes).height)
            lines += max(1, Int((height / max(1, one)).rounded()))
            // A word that is longer than the line would be broken inside.
            let longest = part.text.split(separator: " ").map { ceil((String($0) as NSString).size(withAttributes: attributes).width) }.max() ?? 0
            if longest > room { lines += 10 }
            return height
        }
        return (heights, lines)
    }

    private static func drawWrappedValue(of row: PeekFactRowViewModel, in rect: CGRect, theme: KeelTheme) {
        guard case .text(_, let tone, let colorRole, _, _) = row.kind else { return }
        let labelRoom = row.hasLabel ? min(rect.width * 0.58, labelWidth(of: row)) + 10 : 0
        var y = rect.minY + 7
        for (part, height) in zip(wrappedLines(of: row), wrappedHeights(of: row, width: rect.width).heights) {
            let place = CGRect(x: rect.minX + labelRoom, y: y, width: rect.width - labelRoom, height: height)
            let color = part.isNote ? theme.muted : PeekThemePalette.foreground(for: tone, colorRole: colorRole, theme: theme)
            DrawnTextRecorder.note(DrawnText(text: part.text, availableSize: place.size, neededSize: place.size, isWrapped: true))
            (part.text as NSString).draw(with: place, options: [.usesLineFragmentOrigin], attributes: wrappedAttributes(isNote: part.isNote, color: color))
            y += height
        }
    }

    static func layoutRows(
        _ rows: [PeekFactRowViewModel],
        originX: CGFloat,
        startY: CGFloat,
        totalWidth: CGFloat,
        wraps: Bool = false
    ) -> (placed: [PlacedFactItem], endY: CGFloat) {
        guard !rows.isEmpty else { return ([], startY) }
        let colGap: CGFloat = 24.0
        let colWidth = max(60.0, floor((totalWidth - colGap) * 0.5))

        var placed: [PlacedFactItem] = []
        var cursorY = startY
        var pendingLeft: PeekFactRowViewModel?

        func isWrapped(_ row: PeekFactRowViewModel, _ width: CGFloat) -> Bool { wraps && !fitsInOneLine(row, width: width) }

        func height(of row: PeekFactRowViewModel, _ width: CGFloat) -> CGFloat {
            isWrapped(row, width) ? wrappedHeights(of: row, width: width).heights.reduce(14, +) : measuredRowHeight(for: row, columnWidth: width)
        }

        func flushPendingSingleRow(_ leftRow: PeekFactRowViewModel) {
            let h = height(of: leftRow, colWidth)
            placed.append(PlacedFactItem(
                row: leftRow,
                frame: CGRect(x: originX, y: cursorY, width: colWidth, height: h),
                isWrapped: isWrapped(leftRow, colWidth)
            ))
            cursorY += h
        }

        for row in rows {
            let spansBoth: Bool
            if row.isWide {
                spansBoth = true
            } else if case .sentence = row.kind {
                spansBoth = true
            } else {
                // Two lines beside its label at most; what is longer has the whole width.
                spansBoth = isWrapped(row, colWidth) && (labelWidth(of: row) > colWidth * 0.58 || wrappedHeights(of: row, width: colWidth).lines > 2)
            }

            if spansBoth {
                if let left = pendingLeft {
                    flushPendingSingleRow(left)
                    pendingLeft = nil
                }
                let h = height(of: row, totalWidth)
                placed.append(PlacedFactItem(
                    row: row,
                    frame: CGRect(x: originX, y: cursorY, width: totalWidth, height: h),
                    isWrapped: isWrapped(row, totalWidth)
                ))
                cursorY += h
            } else if let left = pendingLeft {
                let hLeft = height(of: left, colWidth)
                let hRight = height(of: row, colWidth)
                let pairH = max(hLeft, hRight)
                placed.append(PlacedFactItem(
                    row: left,
                    frame: CGRect(x: originX, y: cursorY, width: colWidth, height: pairH),
                    isWrapped: isWrapped(left, colWidth)
                ))
                placed.append(PlacedFactItem(
                    row: row,
                    frame: CGRect(x: originX + colWidth + colGap, y: cursorY, width: colWidth, height: pairH),
                    isWrapped: isWrapped(row, colWidth)
                ))
                cursorY += pairH
                pendingLeft = nil
            } else {
                pendingLeft = row
            }
        }

        if let left = pendingLeft {
            flushPendingSingleRow(left)
        }

        return (placed, cursorY)
    }

    static func measuredRowHeight(for row: PeekFactRowViewModel, columnWidth: CGFloat) -> CGFloat {
        switch row.kind {
        case .twoLine:
            return 44.0
        case .sentence(let text, _):
            let height = sentenceSize(text, width: max(40.0, columnWidth)).height
            return height > KeelTypography.lineHeight(sentenceLineHeight) ? height + 14.0 : 30.0
        case .text(let value, _, _, let note, _):
            guard row.isTall else { return 30.0 }
            let combined = (note?.isEmpty == false) ? "\(value) \(note ?? "")" : value
            let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            let labelW = row.hasLabel ? (KeelTypography.measureSingleLine(row.label, font: labelFont).width + 12.0) : 0.0
            let availW = max(60.0, columnWidth - labelW)
            let attrs = KeelTypography.attributes(
                style: .body,
                color: .white,
                alignment: .left,
                lineBreakMode: .byWordWrapping
            )
            let box = (combined as NSString).boundingRect(
                with: CGSize(width: availW, height: 300.0),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            return max(30.0, ceil(box.height) + 14.0)
        case .range, .meter, .chip:
            return 30.0
        }
    }

    /// The lines of a sentence are 18 apart, those of a value 16.
    private static let sentenceLineHeight: CGFloat = 18

    private static func sentenceAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        var attributes = KeelTypography.attributes(style: .body, color: color, alignment: .left, lineBreakMode: .byWordWrapping)
        let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        let height = KeelTypography.lineHeight(sentenceLineHeight)
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        attributes[.paragraphStyle] = paragraph
        // A line that is higher than its letters has them at its foot: this lifts them to its middle.
        attributes[.baselineOffset] = 1
        return attributes
    }

    private static func sentenceSize(_ text: String, width: CGFloat) -> CGSize {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: sentenceAttributes(color: .black)
        )
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }

    static func drawFactItem(_ item: PlacedFactItem, theme: KeelTheme) {
        let row = item.row
        let rect = item.frame
        guard rect.width > 0, rect.height > 0 else { return }

        // Bottom hairline separator (`box-shadow: inset 0 -1px 0 var(--sep)`)
        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: rect.minX, y: rect.maxY - 0.5))
        sep.line(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
        theme.separator.setStroke()
        sep.stroke()

        let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        var valueMinX = rect.minX
        if row.hasLabel {
            let lw = min(rect.width * 0.58, KeelTypography.measureSingleLine(row.label, font: labelFont).width + 2.0)
            let isHigh = row.isTall || item.isWrapped
            let ly = isHigh ? (rect.minY + 7.0) : rect.minY
            let lh = isHigh ? 16.0 : rect.height
            KeelTypography.drawSingleLine(
                row.label,
                in: CGRect(x: rect.minX, y: ly, width: lw, height: lh),
                font: labelFont,
                color: theme.muted
            )
            valueMinX = rect.minX + lw + 10.0
        }

        if item.isWrapped { return drawWrappedValue(of: row, in: rect, theme: theme) }

        let valueMaxX = rect.maxX
        let availW = max(0, valueMaxX - valueMinX)

        switch row.kind {
        case .sentence(let text, let tone):
            let color: NSColor = (tone == .muted) ? theme.muted : PeekThemePalette.foreground(for: tone, theme: theme)
            let lines = sentenceSize(text, width: rect.width)
            let drawRect = CGRect(x: rect.minX, y: rect.minY + (rect.height - lines.height) / 2, width: rect.width, height: lines.height)
            DrawnTextRecorder.note(DrawnText(text: text, availableSize: drawRect.size, neededSize: lines, isWrapped: true))
            (KeelTypography.withoutHidden(text) as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin], attributes: sentenceAttributes(color: color))

        case .text(let value, let tone, let colorRole, let note, let mark):
            let valColor = PeekThemePalette.foreground(for: tone, colorRole: colorRole, theme: theme)
            if row.isTall {
                let full = (note?.isEmpty == false) ? "\(value)  \(note ?? "")" : value
                let drawRect = CGRect(x: valueMinX, y: rect.minY + 7.0, width: availW, height: max(16.0, rect.height - 14.0))
                _ = KeelTypography.drawWrapped(full, in: drawRect, style: .body, color: valColor)
                return
            }

            let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let noteFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
            let markFont = KeelTypography.systemFont(ofSize: 10, weight: .semibold, tabularDigits: false)

            var rightCursor = valueMaxX
            if let note, !note.isEmpty {
                let nw = min(availW * 0.62, KeelTypography.measureSingleLine(note, font: noteFont).width + 1.0)
                if nw > 6.0 {
                    KeelTypography.drawSingleLine(
                        note,
                        in: CGRect(x: rightCursor - nw, y: rect.minY, width: nw, height: rect.height),
                        font: noteFont,
                        color: theme.muted,
                        alignment: .right
                    )
                    rightCursor -= (nw + 7.0)
                }
            }

            let remainForVal = max(0, rightCursor - valueMinX)
            let vw = min(remainForVal, KeelTypography.measureSingleLine(value, font: valFont).width + 1.0)
            if vw > 4.0 {
                KeelTypography.drawSingleLine(
                    value,
                    in: CGRect(x: rightCursor - vw, y: rect.minY, width: vw, height: rect.height),
                    font: valFont,
                    color: valColor,
                    alignment: .right
                )
                rightCursor -= (vw + 7.0)
            }

            if let mark, !mark.isEmpty {
                let mw = ceil(KeelTypography.measureSingleLine(mark, font: markFont).width + 10.0)
                if rightCursor - mw >= valueMinX - 2.0 {
                    let markRect = CGRect(x: rightCursor - mw, y: rect.midY - 8.0, width: mw, height: 16.0)
                    KeelDrawing.fillRoundedRect(markRect, radius: 4.0, color: theme.controlSubtleFill)
                    KeelTypography.drawSingleLine(
                        mark,
                        in: markRect,
                        font: markFont,
                        color: theme.text,
                        alignment: .center
                    )
                }
            }

        case .range(let lowText, let highText, let dotPercent, let tickPercent):
            let numFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
            let hiW = KeelTypography.measureSingleLine(highText, font: numFont).width + 1.0
            let loW = KeelTypography.measureSingleLine(lowText, font: numFont).width + 1.0
            let gap: CGFloat = 6.0
            let maxBarW: CGFloat = row.isWide ? 120.0 : 44.0
            let barW = min(maxBarW, max(24.0, availW - loW - hiW - gap * 2.0 + 4.0))

            let hiX = valueMaxX - hiW
            KeelTypography.drawSingleLine(
                highText,
                in: CGRect(x: hiX, y: rect.minY, width: hiW, height: rect.height),
                font: numFont,
                color: theme.text,
                alignment: .right
            )

            let barRect = CGRect(x: hiX - gap - barW, y: rect.midY - 2.0, width: barW, height: 4.0)
            let trackColor = theme.text.withAlphaComponent(PeekThemePalette.isDarkCurrentAppearance() ? 0.14 : 0.12)
            KeelDrawing.fillRoundedRect(barRect, radius: 2.0, color: trackColor)

            if let tickPercent {
                let clampedTick = min(100.0, max(0.0, CGFloat(tickPercent)))
                let tx = barRect.minX + barRect.width * (clampedTick / 100.0)
                let tickRect = CGRect(x: tx - 1.0, y: rect.midY - 6.0, width: 2.0, height: 12.0)
                KeelDrawing.fillRoundedRect(tickRect, radius: 1.0, color: theme.muted)
            }

            let clampedDot = min(100.0, max(0.0, CGFloat(dotPercent)))
            let dx = barRect.minX + barRect.width * (clampedDot / 100.0)
            let haloRect = CGRect(x: dx - 7, y: rect.midY - 7, width: 14.0, height: 14.0)
            let dotRect = CGRect(x: dx - 5, y: rect.midY - 5, width: 10.0, height: 10.0)
            KeelDrawing.fillRoundedRect(haloRect, radius: 7, color: theme.panel)
            KeelDrawing.fillRoundedRect(dotRect, radius: 5, color: theme.accent)

            let loX = barRect.minX - gap - loW
            if loX >= valueMinX - 8.0 {
                KeelTypography.drawSingleLine(
                    lowText,
                    in: CGRect(x: loX, y: rect.minY, width: loW, height: rect.height),
                    font: numFont,
                    color: theme.text,
                    alignment: .right
                )
            }

        case .meter(let valueText, let fillPercent):
            let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let vw = KeelTypography.measureSingleLine(valueText, font: valFont).width + 1.0
            let vx = valueMaxX - vw
            KeelTypography.drawSingleLine(
                valueText,
                in: CGRect(x: vx, y: rect.minY, width: vw, height: rect.height),
                font: valFont,
                color: theme.text,
                alignment: .right
            )

            // Longer words leave a shorter bar, not none.
            let meterW = min(44.0, max(20.0, vx - 7.0 - valueMinX + 2.0))
            let meterRect = CGRect(x: vx - 7.0 - meterW, y: rect.midY - 3.0, width: meterW, height: 6.0)
            if meterRect.minX >= valueMinX - 2.0 {
                let trackColor = theme.text.withAlphaComponent(PeekThemePalette.isDarkCurrentAppearance() ? 0.14 : 0.12)
                KeelDrawing.fillRoundedRect(meterRect, radius: 3.0, color: trackColor)
                let fillFrac = min(1.0, max(0.0, CGFloat(fillPercent) / 100.0))
                if fillFrac > 0.01 {
                    let fillW = max(3.0, meterRect.width * fillFrac)
                    KeelDrawing.fillRoundedRect(
                        CGRect(x: meterRect.minX, y: meterRect.minY, width: fillW, height: meterRect.height),
                        radius: 3.0,
                        color: theme.accent
                    )
                }
            }

        case .chip(let text, let tone, let iconName):
            let hasIcon = !iconName.isEmpty
            let iconSpace: CGFloat = hasIcon ? 16.0 : 0.0
            // `Sell limit 1,184.3562 \u{00D7} 100` is longer than half of the panel.
            let chipFont = PeekFittingText.font(for: text, size: 12, smallest: 10, weight: .medium, width: availW - iconSpace - 16.0)
            let textW = KeelTypography.measureSingleLine(text, font: chipFont).width
            let chipW = min(availW, ceil(textW + iconSpace + 16.0))
            let chipRect = CGRect(x: valueMaxX - chipW, y: rect.midY - 11.0, width: chipW, height: 22.0)

            let colors: (fill: NSColor, foreground: NSColor)
            switch tone {
            case .up: colors = (theme.riseSoft, theme.rise)
            case .down: colors = (theme.fallSoft, theme.fall)
            case .warn: colors = (theme.warningSoft, theme.warning)
            case .accent: colors = (theme.accentSoft, theme.accentInk)
            case .plain, .muted: colors = (theme.controlSubtleFill, theme.text)
            }
            KeelDrawing.fillRoundedRect(chipRect, radius: 11.0, color: colors.fill)

            var textMinX = chipRect.minX + 8.0
            if hasIcon {
                PeekThemePalette.drawIcon(
                    named: iconName,
                    in: CGRect(x: textMinX, y: chipRect.midY - 6.0, width: 12.0, height: 12.0),
                    pointSize: 10.5,
                    color: colors.foreground
                )
                textMinX += 16.0
            }
            let textAvail = max(0, chipRect.maxX - 8.0 - textMinX)
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: textMinX, y: chipRect.minY, width: textAvail, height: chipRect.height),
                font: chipFont,
                color: colors.foreground
            )

        case .twoLine(let value, let subtitle, let tone, let colorRole):
            let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
            let valColor = PeekThemePalette.foreground(for: tone, colorRole: colorRole, theme: theme)
            KeelTypography.drawSingleLine(
                value,
                in: CGRect(x: valueMinX, y: rect.minY + 6.0, width: availW, height: 16.0),
                font: valFont,
                color: valColor,
                alignment: .right
            )
            KeelTypography.drawSingleLine(
                subtitle,
                in: CGRect(x: valueMinX, y: rect.minY + 23.0, width: availW, height: 14.0),
                font: subFont,
                color: theme.muted,
                alignment: .right
            )
        }
    }
}

// MARK: - PeekOverviewLowerView (`104 pt` Overview Area Below the `232 pt` Stage)

/// Renders the lower `104 pt` (`336 - 232`) of the `Overview` tab without vertical scrolling (`PANEL.md` R9):
/// - Optional Kind 2 `Time left` calendar-day strip (`optionpos-time.html`);
/// - 2-column Overview fact grid (`panel-facts.html`);
/// - Or Kind 11 `Several` multi-position comparison table (`several-table.html`, scrolling internally only when `> 3` rows).
@MainActor
public final class PeekOverviewLowerView: KeelFlippedView, KeelThemeable {
    public var optionTimeLeftStrip: PeekOptionTimeLeftStripViewModel? {
        didSet {
            recomputeLayout()
            needsDisplay = true
        }
    }

    public var facts: [PeekFactRowViewModel] {
        didSet {
            recomputeLayout()
            needsDisplay = true
        }
    }

    public var severalTable: PeekSeveralComparisonTableViewModel? {
        didSet {
            syncSeveralScrollView()
            recomputeLayout()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            severalRowsDocView.localizer = localizer
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            severalRowsDocView.theme = theme
            needsDisplay = true
        }
    }

    public var onBackgroundInteraction: (() -> Void)?

    /// Exact vertical height occupied by the rendered Overview facts / strip / comparison table (verified `<= 104 pt` for R9 zero-scroll fit).
    public private(set) var measuredContentHeight: CGFloat = 0

    private var placedFacts: [PeekFactGridRenderer.PlacedFactItem] = []
    private var timeLeftRowRect: CGRect = .zero
    private let severalScrollView = KeelScrollView()
    private let severalRowsDocView: PeekSeveralRowsDocumentView
    private var trackingAreaRef: NSTrackingArea?
    private var activeTooltip: String?

    public init(
        optionTimeLeftStrip: PeekOptionTimeLeftStripViewModel? = nil,
        facts: [PeekFactRowViewModel] = [],
        severalTable: PeekSeveralComparisonTableViewModel? = nil,
        localizer: Localizer,
        theme: KeelTheme = .default
    ) {
        self.optionTimeLeftStrip = optionTimeLeftStrip
        self.facts = facts
        self.severalTable = severalTable
        self.localizer = localizer
        self.theme = theme
        self.severalRowsDocView = PeekSeveralRowsDocumentView(rows: severalTable?.rows ?? [], localizer: localizer, theme: theme)
        super.init(frame: .zero)

        severalScrollView.drawsBackground = false
        severalScrollView.borderType = .noBorder
        severalScrollView.hasVerticalScroller = false
        severalScrollView.hasHorizontalScroller = false
        severalScrollView.documentView = severalRowsDocView
        addSubview(severalScrollView)

        syncSeveralScrollView()
        recomputeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func accessibilityChildren() -> [Any]? {
        recomputeLayout()
        if severalTable != nil { return super.accessibilityChildren() }
        var parts = placedFacts.map(\.spoken)
        if let strip = optionTimeLeftStrip {
            parts.insert(.text(strip.label, PeekSpokenPart.joined(strip.valueText, strip.noteText), rect: timeLeftRowRect, help: strip.tooltip), at: 0)
        }
        return parts.compactMap { $0.element(in: self) }
    }

    private func syncSeveralScrollView() {
        if let table = severalTable {
            severalScrollView.isHidden = false
            severalRowsDocView.rows = table.rows
        } else {
            severalScrollView.isHidden = true
            severalRowsDocView.rows = []
        }
    }

    private func recomputeLayout() {
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, (bounds.width > 0 ? bounds.width : CGFloat(PeekPanelMetrics.panelWidth)) - insetX * 2.0)

        if let table = severalTable {
            placedFacts = []
            timeLeftRowRect = .zero
            let topMargin: CGFloat = 4.0
            let headerH: CGFloat = 22.0
            let visibleRowsH = min(78.0, CGFloat(table.rows.count) * 26.0)
            let totalRowsH = CGFloat(table.rows.count) * 26.0
            severalScrollView.frame = CGRect(
                x: insetX,
                y: topMargin + headerH,
                width: contentW,
                height: visibleRowsH
            )
            severalScrollView.fitDocument { _ in totalRowsH }
            measuredContentHeight = topMargin + headerH + visibleRowsH
            return
        }

        var cursorY: CGFloat = 8.0
        if optionTimeLeftStrip != nil {
            timeLeftRowRect = CGRect(x: insetX, y: cursorY, width: contentW, height: 30.0)
            cursorY += 30.0
        } else {
            timeLeftRowRect = .zero
        }

        let laidOut = PeekFactGridRenderer.layoutRows(
            facts,
            originX: insetX,
            startY: cursorY,
            totalWidth: contentW
        )
        placedFacts = laidOut.placed
        measuredContentHeight = laidOut.endY
    }

    override public func layout() {
        super.layout()
        recomputeLayout()
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var tip: String?
        if let strip = optionTimeLeftStrip, timeLeftRowRect.contains(pt) {
            tip = strip.tooltip
        } else if let hit = placedFacts.first(where: { $0.frame.contains(pt) }) {
            tip = hit.row.tooltip
        }
        if tip != activeTooltip {
            activeTooltip = tip
            toolTip = tip
        }
    }

    override public func mouseExited(with event: NSEvent) {
        activeTooltip = nil
        toolTip = nil
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    override public func draw(_ dirtyRect: NSRect) {
        recomputeLayout()
        if let table = severalTable {
            drawSeveralHeader(table)
            return
        }
        if let strip = optionTimeLeftStrip {
            drawOptionTimeLeftStrip(strip, in: timeLeftRowRect)
        }
        for item in placedFacts {
            PeekFactGridRenderer.drawFactItem(item, theme: theme)
        }
    }

    private func drawOptionTimeLeftStrip(_ strip: PeekOptionTimeLeftStripViewModel, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }

        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: rect.minX, y: rect.maxY - 0.5))
        sep.line(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
        theme.separator.setStroke()
        sep.stroke()

        let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let noteFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)

        let lw = KeelTypography.measureSingleLine(strip.label, font: labelFont).width + 2.0
        KeelTypography.drawSingleLine(
            strip.label,
            in: CGRect(x: rect.minX, y: rect.minY, width: lw, height: rect.height),
            font: labelFont,
            color: theme.muted
        )

        var rightCursor = rect.maxX
        if !strip.noteText.isEmpty {
            let nw = KeelTypography.measureSingleLine(strip.noteText, font: noteFont).width + 1.0
            KeelTypography.drawSingleLine(
                strip.noteText,
                in: CGRect(x: rightCursor - nw, y: rect.minY, width: nw, height: rect.height),
                font: noteFont,
                color: theme.muted,
                alignment: .right
            )
            rightCursor -= (nw + 7.0)
        }

        let vw = KeelTypography.measureSingleLine(strip.valueText, font: valFont).width + 1.0
        KeelTypography.drawSingleLine(
            strip.valueText,
            in: CGRect(x: rightCursor - vw, y: rect.minY, width: vw, height: rect.height),
            font: valFont,
            color: theme.text,
            alignment: .right
        )
        rightCursor -= (vw + 7.0)

        // Vertical `1 × 14 pt` divider (`qx-tsep`)
        let vSepRect = CGRect(x: rightCursor - 1.0, y: rect.midY - 7.0, width: 1.0, height: 14.0)
        theme.separator.setFill()
        vSepRect.fill()
        rightCursor -= 8.0

        // Calendar cells (`qx-days`: `12 × 8` trading day, `4 × 4` weekend/holiday dot, `3 pt` gap)
        let isDark = PeekThemePalette.isDarkCurrentAppearance()
        let trackColor = theme.text.withAlphaComponent(isDark ? 0.14 : 0.12)
        let seamColor = theme.text.withAlphaComponent(0.17)

        for day in strip.days.reversed() {
            if day.isTradingDay {
                let cellRect = CGRect(x: rightCursor - 12.0, y: rect.midY - 4.0, width: 12.0, height: 8.0)
                if cellRect.minX < rect.minX + lw + 8.0 { break }
                if day.isToday {
                    KeelDrawing.fillRoundedRect(cellRect, radius: 2.0, color: theme.accent)
                } else if day.isExpiryDay {
                    KeelDrawing.strokeRoundedRect(cellRect, radius: 2.0, lineWidth: 1.5, color: theme.text)
                } else {
                    KeelDrawing.strokeRoundedRect(cellRect, radius: 2.0, lineWidth: 1.0, color: seamColor)
                }
                rightCursor -= 15.0
            } else {
                let dotRect = CGRect(x: rightCursor - 4.0, y: rect.midY - 2.0, width: 4.0, height: 4.0)
                if dotRect.minX < rect.minX + lw + 8.0 { break }
                KeelDrawing.fillRoundedRect(dotRect, radius: 2.0, color: trackColor)
                rightCursor -= 7.0
            }
        }
    }

    private func drawSeveralHeader(_ table: PeekSeveralComparisonTableViewModel) {
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, bounds.width - insetX * 2.0)
        let headerRect = CGRect(x: insetX, y: 4.0, width: contentW, height: 22.0)

        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: headerRect.minX, y: headerRect.maxY - 0.5))
        sep.line(to: CGPoint(x: headerRect.maxX, y: headerRect.maxY - 0.5))
        theme.separator.setStroke()
        sep.stroke()

        let cols = PeekSeveralColumns.compute(in: headerRect.width, minX: headerRect.minX)
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)

        KeelTypography.drawSingleLine(table.symbolHeaderTitle, in: cols.symbol.withY(4.0, h: 22.0), font: font, color: theme.muted)
        KeelTypography.drawSingleLine(localizer.string("peek.several.colDay"), in: cols.day.withY(4.0, h: 22.0), font: font, color: theme.muted, alignment: .right)
        KeelTypography.drawSingleLine(localizer.string("peek.several.colDayPnL"), in: cols.dayPnL.withY(4.0, h: 22.0), font: font, color: theme.muted, alignment: .right)
        KeelTypography.drawSingleLine(localizer.string("peek.several.colUnrealized"), in: cols.unrealized.withY(4.0, h: 22.0), font: font, color: theme.muted, alignment: .right)
        KeelTypography.drawSingleLine(localizer.string("peek.several.colNetLiq"), in: cols.netLiq.withY(4.0, h: 22.0), font: font, color: theme.muted, alignment: .right)
    }
}

private struct PeekSeveralColumns {
    let symbol: CGRect
    let day: CGRect
    let dayPnL: CGRect
    let unrealized: CGRect
    let netLiq: CGRect

    static func compute(in totalWidth: CGFloat, minX: CGFloat) -> PeekSeveralColumns {
        // `--cols: 1fr 66px 84px 94px 58px` with `8 pt` column gaps (`4 * 8 = 32 pt`)
        let gap: CGFloat = 8.0
        let wNet: CGFloat = 58.0
        let wUnr: CGFloat = 94.0
        let wDayPnL: CGFloat = 84.0
        let wDay: CGFloat = 66.0
        let wSym = max(48.0, totalWidth - (wDay + wDayPnL + wUnr + wNet + gap * 4.0))

        let xSym = minX
        let xDay = xSym + wSym + gap
        let xDayPnL = xDay + wDay + gap
        let xUnr = xDayPnL + wDayPnL + gap
        let xNet = xUnr + wUnr + gap

        return PeekSeveralColumns(
            symbol: CGRect(x: xSym, y: 0, width: wSym, height: 26),
            day: CGRect(x: xDay, y: 0, width: wDay, height: 26),
            dayPnL: CGRect(x: xDayPnL, y: 0, width: wDayPnL, height: 26),
            unrealized: CGRect(x: xUnr, y: 0, width: wUnr, height: 26),
            netLiq: CGRect(x: xNet, y: 0, width: wNet, height: 26)
        )
    }
}

extension CGRect {
    fileprivate func withY(_ y: CGFloat, h: CGFloat) -> CGRect {
        CGRect(x: minX, y: y, width: width, height: h)
    }
}

@MainActor
private final class PeekSeveralRowsDocumentView: KeelFlippedView, KeelThemeable {
    var rows: [PeekSeveralTableRowViewModel] {
        didSet { needsDisplay = true }
    }

    var localizer: Localizer {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(rows: [PeekSeveralTableRowViewModel], localizer: Localizer, theme: KeelTheme) {
        self.rows = rows
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        rows.enumerated().compactMap { index, row in
            let numbers = [
                ("peek.several.colDay", row.dayChangePercentText), ("peek.several.colDayPnL", row.dayPnLText),
                ("peek.several.colUnrealized", row.unrealizedText), ("peek.several.colNetLiq", row.netLiqShareText)
            ].map { "\(localizer.string($0)) \($1)" }
            return PeekSpokenPart.text(
                row.symbolText, numbers.joined(separator: ", "), rect: CGRect(x: 0, y: CGFloat(index) * 26, width: bounds.width, height: 26)
            ).element(in: self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let cols = PeekSeveralColumns.compute(in: bounds.width, minX: 0)
        let symFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)
        let numFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

        for (idx, row) in rows.enumerated() {
            let rowY = CGFloat(idx) * 26.0
            if idx < rows.count - 1 {
                let sep = NSBezierPath()
                sep.lineWidth = 1.0
                sep.move(to: CGPoint(x: 0, y: rowY + 25.5))
                sep.line(to: CGPoint(x: bounds.width, y: rowY + 25.5))
                theme.separator.setStroke()
                sep.stroke()
            }

            var symX = cols.symbol.minX
            if let swatch = row.swatchStyle {
                PeekThemePalette.drawLineStyleSwatch(
                    swatch,
                    in: CGRect(x: symX, y: rowY + 10.0, width: 18.0, height: 6.0),
                    theme: theme
                )
                symX += 26.0
            }
            let symAvail = max(0, cols.symbol.maxX - symX)
            KeelTypography.drawSingleLine(
                row.symbolText,
                in: CGRect(x: symX, y: rowY, width: symAvail, height: 26.0),
                font: symFont,
                color: theme.text
            )

            let dayColor = PeekThemePalette.foreground(for: row.dayChangeTone, colorRole: row.dayChangeColorRole, theme: theme)
            let pnlColor = PeekThemePalette.foreground(for: row.dayPnLTone, colorRole: row.dayPnLColorRole, theme: theme)
            let unrColor = PeekThemePalette.foreground(for: row.unrealizedTone, colorRole: row.unrealizedColorRole, theme: theme)

            KeelTypography.drawSingleLine(row.dayChangePercentText, in: cols.day.withY(rowY, h: 26.0), font: numFont, color: dayColor, alignment: .right)
            KeelTypography.drawSingleLine(row.dayPnLText, in: cols.dayPnL.withY(rowY, h: 26.0), font: numFont, color: pnlColor, alignment: .right)
            KeelTypography.drawSingleLine(row.unrealizedText, in: cols.unrealized.withY(rowY, h: 26.0), font: numFont, color: unrColor, alignment: .right)
            KeelTypography.drawSingleLine(row.netLiqShareText, in: cols.netLiq.withY(rowY, h: 26.0), font: numFont, color: theme.text, alignment: .right)
        }
    }
}

// MARK: - PeekDetailsScrollView (`panel-details.html` + `QP.coverage`, `PANEL.md` §W.6 & §W.8)

/// Scrollable `336 pt` `Details` tab view rendering grouped fact sections and the 5-session `QP.coverage` trading-hours bar (`PANEL.md` §W.6, §W.8, R9).
@MainActor
public final class PeekDetailsScrollView: KeelFlippedView, KeelThemeable {
    public var groups: [PeekDetailGroupViewModel] {
        didSet {
            documentView.groups = groups
            updateDocumentSize()
        }
    }

    public var theme: KeelTheme {
        didSet {
            documentView.theme = theme
            needsDisplay = true
        }
    }

    public var onBackgroundInteraction: (() -> Void)? {
        didSet {
            documentView.onBackgroundInteraction = onBackgroundInteraction
        }
    }

    public let scrollView = KeelScrollView()
    private let documentView: PeekDetailsDocumentView

    public init(groups: [PeekDetailGroupViewModel] = [], theme: KeelTheme = .default) {
        self.groups = groups
        self.theme = theme
        self.documentView = PeekDetailsDocumentView(groups: groups, theme: theme)
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = documentView
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var measuredDocumentHeight: CGFloat {
        documentView.measuredHeight
    }

    /// The section with the rounds of the diluted cost.
    static let dilutedCostSection = "g-diluted"

    /// What the rows are about. Another one is read from its beginning.
    var subject: PeekResolvedTarget? {
        didSet {
            guard subject != oldValue else { return }
            section = nil
            scroll(toY: 0)
        }
    }

    /// Asked for with a click in the head, until the section can be seen.
    private var section: String?

    func scroll(toSection id: String) {
        section = id
        scrollToSection()
    }

    private func scrollToSection() {
        guard let section, let y = documentView.top(ofSection: section) else { return }
        scroll(toY: y)
        // Never opened, it has no size of its own yet.
        if bounds.height > 0 { self.section = nil }
    }

    private func scroll(toY y: CGFloat) {
        let clip = scrollView.contentView
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(y, max(0, documentView.frame.height - clip.bounds.height))))
        scrollView.reflectScrolledClipView(clip)
    }

    private func updateDocumentSize() {
        defer { scrollToSection() }
        scrollView.fitDocument { width in
            // The bar of the scroller lies in the margin: the figures end where those of the head do.
            documentView.recomputeLayout(forWidth: min(bounds.width, max(200.0, width) + CGFloat(PeekPanelMetrics.contentInsetX) - 1))
            return documentView.measuredHeight
        }
    }

    override public func layout() {
        super.layout()
        scrollView.frame = bounds
        updateDocumentSize()
    }
}

@MainActor
private final class PeekDetailsDocumentView: KeelFlippedView, KeelThemeable {
    struct PlacedGroup {
        let group: PeekDetailGroupViewModel
        let headingRect: CGRect
        let coverageRect: CGRect?
        let rows: [PeekFactGridRenderer.PlacedFactItem]
        /// The rounds of the diluted cost and the sentences under them.
        var costLines: [(line: DilutedCostViewModel.Line, rect: CGRect)] = []
        var costNote: (text: String, rect: CGRect)?
    }

    var groups: [PeekDetailGroupViewModel] {
        didSet {
            recomputeLayout(forWidth: bounds.width)
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onBackgroundInteraction: (() -> Void)?
    private(set) var measuredHeight: CGFloat = 0
    private var placedGroups: [PlacedGroup] = []
    private var tooltipRegions: [(rect: CGRect, text: String)] = []
    private var activeTooltip: String?
    private var trackingAreaRef: NSTrackingArea?

    init(groups: [PeekDetailGroupViewModel], theme: KeelTheme) {
        self.groups = groups
        self.theme = theme
        super.init(frame: .zero)
        recomputeLayout(forWidth: CGFloat(PeekPanelMetrics.panelWidth))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        placedGroups.flatMap { placed -> [PeekSpokenPart] in
            var parts = [PeekSpokenPart.text(placed.group.title, placed.group.trailingNote, rect: placed.headingRect)]
            if let bar = placed.group.coverageBar, let rect = placed.coverageRect {
                parts += bar.segments.map { segment in
                    .text(segment.tooltip, rect: CGRect(
                        x: rect.minX + rect.width * CGFloat(segment.leftPercent / 100), y: rect.minY,
                        width: max(6, rect.width * CGFloat(segment.widthPercent / 100)), height: 18
                    ))
                }
            }
            parts += placed.costLines.map { .text($0.line.spoken, rect: $0.rect) }
            if let note = placed.costNote { parts.append(.text(note.text, rect: note.rect)) }
            return parts + placed.rows.map(\.spoken)
        }.compactMap { $0.element(in: self) }
    }

    func top(ofSection id: String) -> CGFloat? { placedGroups.first { $0.group.id == id }?.headingRect.minY }

    func recomputeLayout(forWidth rawWidth: CGFloat) {
        let totalW = rawWidth > 0 ? rawWidth : CGFloat(PeekPanelMetrics.panelWidth)
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, totalW - insetX * 2.0)

        var cursorY: CGFloat = 0
        var outGroups: [PlacedGroup] = []
        var tips: [(CGRect, String)] = []

        for group in groups {
            let headingRect = CGRect(x: insetX, y: cursorY, width: contentW, height: 28.0)
            cursorY += 28.0

            let covRect: CGRect?
            if let cov = group.coverageBar {
                cursorY += 6.0
                let cr = CGRect(x: insetX, y: cursorY, width: contentW, height: 52.0)
                covRect = cr
                for seg in cov.segments where !seg.tooltip.isEmpty {
                    let sx = cr.minX + cr.width * CGFloat(seg.leftPercent / 100.0)
                    let sw = cr.width * CGFloat(seg.widthPercent / 100.0)
                    tips.append((CGRect(x: sx, y: cr.minY, width: max(6.0, sw), height: 18.0), seg.tooltip))
                }
                cursorY += 52.0
            } else {
                covRect = nil
            }

            let laidOut = PeekFactGridRenderer.layoutRows(
                group.rows,
                originX: insetX,
                startY: cursorY,
                totalWidth: contentW,
                wraps: true
            )
            for item in laidOut.placed {
                if let t = item.row.tooltip, !t.isEmpty {
                    tips.append((item.frame, t))
                }
            }
            cursorY = laidOut.endY
            var placed = PlacedGroup(
                group: group,
                headingRect: headingRect,
                coverageRect: covRect,
                rows: laidOut.placed
            )
            if let cost = group.dilutedCost {
                let lineHeight = KeelTypography.lineHeight(26)
                for line in cost.lines {
                    placed.costLines.append((line, CGRect(x: insetX, y: cursorY, width: contentW, height: lineHeight)))
                    cursorY += lineHeight
                }
                let height = PeekDilutedCostDrawing.noteHeight(cost.note, width: contentW)
                placed.costNote = (cost.note, CGRect(x: insetX, y: cursorY + 4, width: contentW, height: height))
                cursorY += height + 6 // `.qp-tc-say`
            }
            outGroups.append(placed)
        }

        cursorY += 14.0 // `.qp-end`
        placedGroups = outGroups
        tooltipRegions = tips
        measuredHeight = cursorY
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let tip = tooltipRegions.first(where: { $0.rect.contains(pt) })?.text
        if tip != activeTooltip {
            activeTooltip = tip
            toolTip = tip
        }
    }

    override func mouseExited(with event: NSEvent) {
        activeTooltip = nil
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let noteFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

        for item in placedGroups {
            let hRect = item.headingRect
            var maxTitleX = hRect.maxX
            if let note = item.group.trailingNote, !note.isEmpty {
                let nw = KeelTypography.measureSingleLine(note, font: noteFont).width + 2.0
                KeelTypography.drawSingleLine(
                    note,
                    in: CGRect(x: hRect.maxX - nw, y: hRect.minY + 8.0, width: nw, height: 16.0),
                    font: noteFont,
                    color: theme.muted,
                    alignment: .right
                )
                maxTitleX = hRect.maxX - nw - 8.0
            }
            KeelTypography.drawSingleLine(
                item.group.title,
                in: CGRect(x: hRect.minX, y: hRect.minY + 8.0, width: max(20.0, maxTitleX - hRect.minX), height: 16.0),
                font: titleFont,
                color: theme.muted
            )

            if let cov = item.group.coverageBar, let covRect = item.coverageRect {
                drawCoverageBar(cov, in: covRect)
            }

            for rowItem in item.rows {
                PeekFactGridRenderer.drawFactItem(rowItem, theme: theme)
            }
            PeekDilutedCostDrawing.draw(item.costLines, theme: theme)
            if let note = item.costNote { PeekDilutedCostDrawing.draw(note: note.text, in: note.rect, theme: theme) }
        }
    }

    private func drawCoverageBar(_ cov: PeekCoverageBarViewModel, in rect: CGRect) {
        let barTop = rect.minY + 4.0
        let barH: CGFloat = 10.0
        let seamColor = theme.text.withAlphaComponent(0.17)

        for seg in cov.segments {
            let sx = rect.minX + rect.width * CGFloat(seg.leftPercent / 100.0)
            let sw = max(2.0, rect.width * CGFloat(seg.widthPercent / 100.0))
            let segRect = CGRect(x: sx, y: barTop, width: sw, height: barH)
            if seg.isCovered {
                KeelDrawing.fillRoundedRect(segRect, radius: 3.0, color: theme.accent)
            } else {
                KeelDrawing.strokeRoundedRect(segRect, radius: 3.0, lineWidth: 1.0, color: seamColor)
            }
        }

        if let nowPct = cov.nowPercent {
            let clamped = min(100.0, max(0.0, CGFloat(nowPct)))
            let nx = rect.minX + rect.width * (clamped / 100.0)
            let needleRect = CGRect(x: nx - 1.0, y: barTop - 3.0, width: 2.0, height: 16.0)
            KeelDrawing.fillRoundedRect(needleRect, radius: 1.0, color: theme.text)
        }

        let tickFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let tickY = rect.minY + 17.5
        for tick in cov.ticks where !tick.label.isEmpty {
            let tw = KeelTypography.measureSingleLine(tick.label, font: tickFont).width + 2.0
            let tx = rect.minX + rect.width * CGFloat(tick.leftPercent / 100.0)
            let drawRect: CGRect
            let align: NSTextAlignment
            if tick.isFirst {
                drawRect = CGRect(x: tx, y: tickY, width: tw, height: 14.0)
                align = .left
            } else if tick.isLast {
                drawRect = CGRect(x: tx - tw, y: tickY, width: tw, height: 14.0)
                align = .right
            } else {
                drawRect = CGRect(x: tx - tw * 0.5, y: tickY, width: tw, height: 14.0)
                align = .center
            }
            KeelTypography.drawSingleLine(tick.label, in: drawRect, font: tickFont, color: theme.muted, alignment: align)
        }
    }
}
