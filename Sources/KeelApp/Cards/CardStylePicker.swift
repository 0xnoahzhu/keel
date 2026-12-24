import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The 30 styles as small pictures in two groups, one of them chosen.
@MainActor
final class CardStylePicker: KeelFlippedView {
    var theme: KeelTheme {
        didSet {
            for cell in cells { cell.theme = theme }
            needsDisplay = true
        }
    }

    var onPick: ((CardStyle) -> Void)?
    private(set) var cells: [CardStyleCell] = []
    private var localizer: Localizer

    private static let headings: [(key: String, isQuiet: Bool)] = [("cards.quiet", true), ("cards.withWick", false)]

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        cells = CardStyle.all.map { style in
            let cell = CardStyleCell(style: style, theme: theme)
            cell.onPick = { [weak self] in self?.onPick?(style) }
            addSubview(cell)
            return cell
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        placeCells()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ model: CardWindowModel, localizer: Localizer) {
        self.localizer = localizer
        setAccessibilityLabel(localizer.string("cards.style"))
        for cell in cells {
            cell.show(
                name: localizer.string("cards.style.\(cell.style.number)"), isChosen: cell.style == model.style,
                reason: model.reason(against: cell.style), isChinese: localizer.language == .simplifiedChinese
            )
        }
        needsDisplay = true
    }

    func frame(of style: CardStyle) -> CGRect { cells.first { $0.style == style }?.frame ?? .zero }

    private(set) var neededHeight: CGFloat = 0
    private var headingTops: [CGFloat] = []

    private func placeCells() {
        var y: CGFloat = 5, cell = 0
        headingTops = []
        for heading in Self.headings {
            if heading.key != Self.headings[0].key { y += 6 }
            headingTops.append(y)
            y += 14 + 12
            for row in MakeCardView.rows where row[0].isQuiet == heading.isQuiet {
                for column in row.indices {
                    // 98 and not 100: beside a scroll bar that is always there the ring of the last column would be cut (A111).
                    cells[cell].frame = CGRect(x: 1 + CGFloat(column) * 98, y: y - 4, width: 92, height: CardStyleCell.height)
                    cell += 1
                }
                y += CardStyleCell.height - 8 + 12
            }
        }
        neededHeight = y
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .semibold)
        for (heading, top) in zip(Self.headings, headingTops) {
            KeelTypography.drawSingleLine(
                localizer.string(heading.key), in: CGRect(x: 5, y: top, width: 280, height: 14), font: font, color: theme.muted, alignment: .left
            )
        }
    }
}

/// One style: its picture, 84 by 119, and its name.
@MainActor
final class CardStyleCell: KeelFlippedView {
    /// With four points around it for the ring.
    static let height: CGFloat = 4 + 119 + 7 + 14 + 4

    let style: CardStyle
    var theme: KeelTheme { didSet { needsDisplay = true } }
    var onPick: (() -> Void)?
    private(set) var isChosen = false
    private(set) var reason: String?
    private var name = ""
    private var picture: NSImage?
    private var isChinese: Bool?
    private var isUnderPointer = false { didSet { if isUnderPointer != oldValue { needsDisplay = true } } }

    init(style: CardStyle, theme: KeelTheme) {
        self.style = style
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(name: String, isChosen: Bool, reason: String?, isChinese: Bool) {
        if self.isChinese != isChinese { picture = CardFiles.thumbnail(of: style, isChinese: isChinese) }
        (self.name, self.isChosen, self.reason, self.isChinese) = (name, isChosen, reason, isChinese)
        toolTip = reason
        setAccessibilityLabel(name)
        setAccessibilityHelp(reason)
        setAccessibilityValue(isChosen ? 1 : 0)
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) { isUnderPointer = true }
    override func mouseExited(with event: NSEvent) { isUnderPointer = false }
    override func mouseDown(with event: NSEvent) { onPick?() }

    override func accessibilityPerformPress() -> Bool {
        onPick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let place = CGRect(x: 4, y: 4, width: 84, height: 119), shape = NSBezierPath(roundedRect: place, xRadius: 6, yRadius: 6)
        if isChosen || isUnderPointer {
            let ring = NSBezierPath(roundedRect: place.insetBy(dx: -3, dy: -3), xRadius: 9, yRadius: 9)
            ring.lineWidth = isChosen ? 2.5 : 2
            (isChosen ? theme.accent : theme.line).setStroke()
            ring.stroke()
        }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        theme.sunk.setFill()
        place.fill()
        picture?.draw(in: place, from: .zero, operation: .sourceOver, fraction: reason == nil ? 1 : 0.35, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
        shape.lineWidth = 0.5
        theme.line.setStroke()
        shape.stroke()
        KeelTypography.drawSingleLine(
            name, in: CGRect(x: -6, y: 130, width: bounds.width + 12, height: 14),
            font: KeelTypography.systemFont(ofSize: 11, weight: isChosen ? .semibold : .regular),
            color: reason != nil ? theme.faint : isChosen ? theme.text : theme.muted, alignment: .center
        )
    }
}
