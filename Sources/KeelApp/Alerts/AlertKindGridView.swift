import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Alert me when`: every kind of alert at once, in labelled groups. Two kinds that belong together, such as rises and falls,
/// are joined into one button pair (`ALERTS2.md`).
@MainActor
final class AlertKindGridView: AlertsSurfaceView {
    static let labelWidth: CGFloat = 78
    static let labelGap: CGFloat = 8
    private static let buttonHeight: CGFloat = 22
    private static let rowGap: CGFloat = 5
    private static let cellGap = CGSize(width: 6, height: 5)
    private static let topPadding: CGFloat = 6
    private static let bottomPadding: CGFloat = 10

    var onChoose: ((AlertKindId) -> Void)?

    private(set) var rows: [AlertKindRow] = []
    private var labels: [AlertGroupId: AlertsTextView] = [:]
    private var buttons: [AlertKindId: AlertKindButtonView] = [:]

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    func show(_ next: [AlertKindRow]) {
        guard next != rows else { return }
        rows = next
        let shownKinds = Set(next.flatMap { $0.cells.flatMap { $0.map(\.id) } })
        for (id, button) in buttons where !shownKinds.contains(id) {
            button.removeFromSuperview()
            buttons[id] = nil
        }
        let shownGroups = Set(next.map(\.id))
        for (id, label) in labels where !shownGroups.contains(id) {
            label.removeFromSuperview()
            labels[id] = nil
        }
        for row in next {
            label(for: row.id).text = row.title
            for cell in row.cells {
                for (index, item) in cell.enumerated() {
                    let button = button(for: item.id)
                    button.item = item
                    button.joinsPrevious = index > 0
                    button.joinsNext = index < cell.count - 1
                }
            }
        }
        needsLayout = true
    }

    /// The view of one kind, for tests.
    func buttonView(_ id: AlertKindId) -> AlertKindButtonView? { buttons[id] }

    private func label(for id: AlertGroupId) -> AlertsTextView {
        if let known = labels[id] { return known }
        let label = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, wraps: true, theme: theme)
        labels[id] = label
        addSubview(label)
        return label
    }

    private func button(for id: AlertKindId) -> AlertKindButtonView {
        if let known = buttons[id] { return known }
        let button = AlertKindButtonView(theme: theme)
        button.onPress = { [weak self] in self?.onChoose?(id) }
        buttons[id] = button
        addSubview(button)
        return button
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = self.leading(frame)
        }
    }

    /// Walks the groups: their buttons run on and wrap into the next line where the width ends.
    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let left = Self.labelWidth + Self.labelGap
        var top = Self.topPadding
        for (rowIndex, row) in rows.enumerated() {
            if rowIndex > 0 { top += Self.rowGap }
            var labelBottom = top
            if let label = labels[row.id] {
                let labelHeight = label.height(forWidth: Self.labelWidth)
                place(label, CGRect(x: 0, y: top + 4, width: Self.labelWidth, height: labelHeight))
                labelBottom += 4 + labelHeight
            }
            var x = left
            for cell in row.cells {
                let members = cell.compactMap { buttons[$0.id] }
                let widths = members.map(\.fittingWidth)
                let cellWidth = widths.reduce(0, +) + CGFloat(max(0, members.count - 1))
                if x > left, x + cellWidth > width {
                    x = left
                    top += Self.buttonHeight + Self.cellGap.height
                }
                // A pair that is wider than the whole line: its two buttons stand under one another.
                guard members.count == 1 || left + cellWidth <= width else {
                    for (index, member) in members.enumerated() {
                        if index > 0 { top += Self.buttonHeight + 1 }
                        member.stacks = true
                        place(member, CGRect(x: left, y: top, width: min(widths[index], width - left), height: Self.buttonHeight))
                    }
                    x = width
                    continue
                }
                for (member, memberWidth) in zip(members, widths) {
                    member.stacks = false
                    place(member, CGRect(x: x, y: top, width: memberWidth, height: Self.buttonHeight))
                    x += memberWidth + 1
                }
                x += Self.cellGap.width - 1
            }
            top = max(top + Self.buttonHeight, labelBottom)
        }
        return top + Self.bottomPadding
    }
}

/// One kind of the grid.
@MainActor
final class AlertKindButtonView: AlertsSurfaceView {
    var item: AlertKindButton? {
        didSet {
            guard item != oldValue, let item else { return }
            toolTip = item.tooltip
            setAccessibilityLabel(item.title)
            setAccessibilityValue(item.isSelected ? 1 : 0)
            setAccessibilityEnabled(item.isEnabled)
            setAccessibilityHelp(item.tooltip)
            needsDisplay = true
        }
    }

    var joinsPrevious = false { didSet { needsDisplay = true } }
    var joinsNext = false { didSet { needsDisplay = true } }
    /// It stands above or below its twin and not beside it: then no corner is square.
    var stacks = false { didSet { if stacks != oldValue { needsDisplay = true } } }
    var onPress: (() -> Void)?

    private var isHovered = false { didSet { needsDisplay = true } }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    private var font: NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: item?.isSelected == true ? .semibold : .regular)
    }

    var fittingWidth: CGFloat {
        KeelTypography.measureSingleLine(item?.title ?? "", font: font).width + 16
    }

    @discardableResult
    func press() -> Bool {
        guard item?.isEnabled == true else { return false }
        onPress?()
        return true
    }

    override func accessibilityPerformPress() -> Bool { press() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { press() }

    override func draw(_ dirtyRect: NSRect) {
        guard let item, let context = NSGraphicsContext.current?.cgContext else { return }
        let joinsLeft = !stacks && (isRightToLeft ? joinsNext : joinsPrevious)
        let joinsRight = !stacks && (isRightToLeft ? joinsPrevious : joinsNext)
        let shape = Self.shape(bounds, radius: 6, squareLeft: joinsLeft, squareRight: joinsRight)

        context.saveGState()
        if !item.isEnabled {
            context.setAlpha(0.45)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        (item.isSelected ? theme.tint : theme.controlFill).setFill()
        shape.fill()
        if isHovered, item.isEnabled {
            theme.hoverOverlay.setFill()
            shape.fill()
        }
        if theme.showBorders || theme.increaseContrast {
            theme.line.setStroke()
            Self.shape(bounds.insetBy(dx: 0.5, dy: 0.5), radius: 5.5, squareLeft: joinsLeft, squareRight: joinsRight).stroke()
        }
        KeelTypography.drawSingleLine(
            item.title,
            in: bounds.insetBy(dx: 4, dy: 0),
            font: font,
            color: item.isSelected ? theme.onTint : theme.text,
            alignment: .center
        )
        if !item.isEnabled {
            context.endTransparencyLayer()
        }
        context.restoreGState()
    }

    /// A rounded box whose left or right corners are square where a twin is joined.
    private static func shape(_ rect: CGRect, radius: CGFloat, squareLeft: Bool, squareRight: Bool) -> NSBezierPath {
        let left = squareLeft ? 0 : radius
        let right = squareRight ? 0 : radius
        let topLeft = CGPoint(x: rect.minX, y: rect.minY)
        let topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        let path = NSBezierPath()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for (corner, next, radius) in [
            (topRight, bottomRight, right),
            (bottomRight, bottomLeft, right),
            (bottomLeft, topLeft, left),
            (topLeft, topRight, left)
        ] {
            if radius > 0 {
                path.appendArc(from: corner, to: next, radius: radius)
            } else {
                path.line(to: corner)
            }
        }
        path.close()
        return path
    }
}
