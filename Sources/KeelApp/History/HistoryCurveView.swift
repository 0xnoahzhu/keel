import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// What had been earned in all: a step for each trade that closed something, with a dot in the colour of its result. The pointer says the
/// day and the sum; dragging marks days, a click takes the mark away. With the keyboard Left and Right go from day to day with trades,
/// Shift marks, Esc takes the mark away.
@MainActor
final class HistoryCurveView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    /// `isMoving`: the pointer is still down.
    var onMark: ((ClosedRange<TradeDate>?, _ isMoving: Bool) -> Void)?

    private(set) var model: HistoryViewModel?
    /// Where the pointer or the keyboard stands, from 0 to 1.
    private(set) var pointer: Double?
    /// The day the keyboard stands on, and the other end of what Shift marks.
    private var keyDay: TradeDate?
    private var anchorDay: TradeDate?
    /// What was marked last with the keyboard: another mark begins anew.
    private var markedByKeys: ClosedRange<TradeDate>?

    private struct Drag {
        let start: Double
        let before: ClosedRange<TradeDate>?
        var isMoved = false
        var marked: ClosedRange<TradeDate>?
    }

    /// While the button of the mouse is down.
    private var drag: Drag?
    /// The keyboard came with a click: no ring then, until a key is pressed.
    private var isClicked = false
    private var figure: Figure?

    /// The curve in points, for one model and one size.
    private struct Figure {
        let size: CGSize
        let line: CGPath
        let area: CGPath
        let dots: [(point: CGPoint, isLoss: Bool)]
        let grid: [(y: CGFloat, text: String)]
        let ticks: [(x: Double, text: String)]
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        addTrackingArea(KeelTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: HistoryViewModel, isNew: Bool) {
        setAccessibilityLabel(next.localizer.string("history.curve.label"))
        setAccessibilityHelp(next.localizer.string("history.curve.help"))
        toolTip = nil
        guard isNew || model == nil else { return }
        let hasOtherDays = model?.days != next.days
        model = next
        figure = nil
        if hasOtherDays { (pointer, keyDay, anchorDay, markedByKeys) = (nil, nil, nil, nil) }
        needsDisplay = true
    }

    // MARK: The Pointer

    private func part(of event: NSEvent) -> Double {
        min(1, max(0, Double(convert(event.locationInWindow, from: nil).x / max(1, bounds.width))))
    }

    private func point(at x: Double?) {
        guard pointer != x else { return }
        pointer = x
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        keyDay = nil
        point(at: part(of: event))
    }

    override func mouseExited(with event: NSEvent) { if keyDay == nil { point(at: nil) } }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        isClicked = true
        takeKeyboard()
        guard let model else { return }
        drag = Drag(start: part(of: event), before: model.marked)
        (keyDay, anchorDay, markedByKeys) = (nil, nil, nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, let model else { return }
        let end = part(of: event)
        // Less than four points are a click.
        drag.isMoved = drag.isMoved || abs(end - drag.start) * Double(bounds.width) >= 4
        self.drag = drag
        guard drag.isMoved else { return }
        point(at: end)
        drag.marked = model.day(at: min(drag.start, end))...model.day(at: max(drag.start, end))
        guard drag.marked != self.drag?.marked else { return }
        self.drag = drag
        onMark?(drag.marked, true)
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        self.drag = nil
        // A click takes the mark away.
        onMark?(drag.isMoved ? drag.marked : nil, false)
    }

    // MARK: The Keyboard

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        if keyDay != nil { (keyDay, pointer) = (nil, nil) }
        isClicked = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let hasOther = !event.modifierFlags.isDisjoint(with: [.command, .control, .option]), isShift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123 where !hasOther: go(-1, isMarking: isShift)
        case 124 where !hasOther: go(1, isMarking: isShift)
        case 53 where drag != nil:
            // As it was before the button went down.
            onMark?(drag?.before, false)
            drag = nil
        case 53 where model?.marked != nil:
            (anchorDay, markedByKeys) = (nil, nil)
            onMark?(nil, false)
        default: nextResponder?.keyDown(with: event)
        }
    }

    /// To the next day with trades. The first press begins at the pointer, at the mark, or at the last such day.
    private func go(_ step: Int, isMarking: Bool) {
        guard let model, !model.tradeDays.isEmpty else { return }
        isClicked = false
        let days = model.tradeDays, from = keyDay ?? pointer.map { model.day(at: $0) }
        let next: TradeDate = if let from {
            (step > 0 ? days.first { $0 > from } : days.last { $0 < from }) ?? (days.contains(from) ? from : step > 0 ? days[days.count - 1] : days[0])
        } else {
            step > 0 ? days[0] : days[days.count - 1]
        }
        if isMarking {
            // A mark over the whole period is none on the page, and still goes on from where it began.
            if anchorDay == nil || markedByKeys != model.state.marked { anchorDay = from ?? next }
            if let anchorDay {
                let marked = min(anchorDay, next)...max(anchorDay, next)
                markedByKeys = marked
                onMark?(marked, false)
            }
        } else {
            anchorDay = nil
        }
        keyDay = next
        let place = model.place(of: next)
        point(at: (place.lowerBound + place.upperBound) / 2)
        setAccessibilityValue(accessibilityValue())
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func accessibilityValue() -> Any? { model?.reading(at: pointer ?? 1).text }

    override func accessibilityPerformIncrement() -> Bool {
        go(1, isMarking: false)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        go(-1, isMarking: false)
        return true
    }

    // MARK: Drawing

    /// The strip with the names of the months.
    private var footHeight: CGFloat { KeelTypography.lineHeight(24) }

    private func makeFigure(_ model: HistoryViewModel) -> Figure {
        let size = bounds.size, height = max(20, size.height - footHeight), small = KeelTypography.lineHeight(20)
        let highest = max(model.steps.map(\.total).max() ?? 0, 100), lowest = min(model.steps.map(\.total).min() ?? 0, 0), range = highest - lowest
        func y(_ value: Double) -> CGFloat { height - 12 - CGFloat((value - lowest) / range) * (height - 12 - small) }

        // Round sums, four lines at most.
        let rough = range / 4, power = pow(10, floor(log10(rough)))
        let step = ([1, 2, 5, 10].first { $0 * power >= rough } ?? 10) * power
        var grid: [(CGFloat, String)] = [], value = (lowest / step).rounded(.up) * step
        while value <= highest {
            grid.append((y(value), KeelFormat.integer(Int(value.rounded()))))
            value += step
        }

        let line = CGMutablePath()
        line.move(to: CGPoint(x: 0, y: y(0)))
        var dots: [(CGPoint, Bool)] = [], taken = Set<[Int]>(), last = y(0), column = -1.0
        for step in model.steps {
            let point = CGPoint(x: step.x * Double(size.width), y: y(step.total))
            // Trades that fall on the same half point share their way to the side.
            if (point.x * 2).rounded() != column {
                line.addLine(to: CGPoint(x: point.x, y: last))
                column = (point.x * 2).rounded()
            }
            line.addLine(to: CGPoint(x: line.currentPoint.x, y: point.y))
            last = point.y
            if taken.insert([Int(point.x), Int(point.y), step.isLoss ? 1 : 0]).inserted { dots.append((point, step.isLoss)) }
        }
        line.addLine(to: CGPoint(x: size.width, y: last))
        let area = CGMutablePath()
        area.addPath(line)
        area.addLine(to: CGPoint(x: size.width, y: y(0)))
        area.addLine(to: CGPoint(x: 0, y: y(0)))
        area.closeSubpath()
        return Figure(
            size: size, line: line, area: area, dots: dots, grid: grid,
            ticks: model.ticks(width: Double(size.width), spacing: Double(KeelTypography.columnWidth(52)))
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.25, dy: 0.25)
        KeelDrawing.fillRoundedRect(bounds, radius: 9, color: theme.panel)
        guard let model, bounds.width > 20, bounds.height > 40, let context = NSGraphicsContext.current?.cgContext else { return }
        let figure = figure.flatMap { $0.size == bounds.size ? $0 : nil } ?? makeFigure(model)
        self.figure = figure
        let foot = bounds.height - footHeight
        let axisFigureFont = KeelTypography.figures(ofSize: 11)
        let axisWordFont = KeelTypography.font(.subheadline, tabularDigits: false)

        context.saveGState()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).addClip()
        if let marked = model.marked {
            let start = model.place(of: marked.lowerBound).lowerBound, end = model.place(of: marked.upperBound).upperBound
            theme.accent.withAlphaComponent(0.18).setFill()
            CGRect(x: start * bounds.width, y: 0, width: max(2, (end - start) * bounds.width), height: foot).fill()
        }
        theme.line.setFill()
        for line in figure.grid { CGRect(x: 0, y: line.y.rounded(), width: bounds.width, height: 1).fill() }
        context.addPath(figure.area)
        context.setFillColor(theme.accent.withAlphaComponent(0.12).cgColor)
        context.fillPath()
        context.addPath(figure.line)
        context.setStrokeColor(theme.accent.cgColor)
        context.setLineWidth(2)
        context.strokePath()
        for dot in figure.dots {
            let circle = CGRect(x: dot.point.x - 3, y: dot.point.y - 3, width: 6, height: 6)
            context.setFillColor((dot.isLoss ? theme.fallFill : theme.riseFill).cgColor)
            context.setStrokeColor(theme.panel.cgColor)
            context.setLineWidth(1.5)
            context.addEllipse(in: circle)
            context.drawPath(using: .fillStroke)
        }
        // Y-axis values are figures (Menlo); X-axis months/years are words (system UI font, per `TEXT-SIZES.md` §1 & `notes/keel.txt`).
        for line in figure.grid {
            KeelTypography.drawSingleLine(
                line.text, in: CGRect(x: 8, y: line.y - 16, width: 120, height: 14), font: axisFigureFont, color: theme.muted, alignment: .left
            )
        }
        for tick in figure.ticks {
            KeelTypography.drawSingleLine(
                tick.text, in: CGRect(x: tick.x + 6, y: foot + 2, width: 100, height: footHeight - 6), font: axisWordFont, color: theme.muted, alignment: .left
            )
        }
        drawPointer(model, foot: foot)
        context.restoreGState()
        KeelDrawing.strokeRoundedRect(frame, radius: 9, lineWidth: 0.5, color: theme.line)
        if window?.firstResponder === self, !isClicked { KeelDrawing.drawInnerFocusRing(bounds, radius: 9, color: theme.focusRing) }
    }

    private func drawPointer(_ model: HistoryViewModel, foot: CGFloat) {
        guard let pointer else { return }
        let x = CGFloat(pointer) * bounds.width, reading = model.reading(at: pointer)
        theme.muted.withAlphaComponent(0.7).setFill()
        CGRect(x: x.rounded() - 0.5, y: 0, width: 1, height: foot).fill()
        let font = KeelTypography.font(.callout, tabularDigits: true), size = KeelTypography.measureSingleLine(reading.text, font: font)
        let width = ceil(size.width) + 15, height = KeelTypography.lineHeight(20)
        let left = pointer > 0.6 ? x - 8 - width : x + 8
        let tag = CGRect(x: min(max(4, left), bounds.width - width - 4), y: 6, width: width, height: height)
        KeelDrawing.fillRoundedRect(tag, radius: 5, color: theme.sunk)
        KeelDrawing.strokeRoundedRect(tag, radius: 5, lineWidth: 1, color: theme.line)
        KeelTypography.drawSingleLine(reading.text, in: tag, font: font, color: theme.text, alignment: .center)
    }
}

/// The five figures above the curve.
@MainActor
final class HistoryTilesView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    private(set) var tiles: [HistoryViewModel.Tile] = []

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addTrackingArea(KeelTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: [HistoryViewModel.Tile]) {
        guard next != tiles else { return }
        tiles = next
        needsDisplay = true
    }

    /// How the figures stand: with room, and beside the docked preview.
    private struct Style {
        let size: CGFloat, padding: CGFloat, gap: CGFloat
        static let usual = Style(size: 18, padding: 12, gap: 8)
        static let wrapped = Style(size: 15, padding: 9, gap: 6)
        static let narrow: [Style] = [
            Style(size: 16, padding: 10, gap: 6),
            Style(size: 15, padding: 9, gap: 6),
            Style(size: 14, padding: 9, gap: 6),
            Style(size: 13, padding: 9, gap: 6)
        ]
    }

    private func naturalWidths(for style: Style) -> [CGFloat] {
        tiles.map {
            max(Self.measure($0.value, valueFont(style.size)), Self.measure($0.title, titleFont)) + style.padding * 2
        }
    }

    /// Content-sized tiles on one row when they fit (stepping figure size down first); wraps into balanced rows only when narrower.
    private func plan(in width: CGFloat) -> (style: Style, rows: [[(index: Int, minWidth: CGFloat)]]) {
        guard !tiles.isEmpty else { return (.usual, []) }
        for style in [Style.usual] + Style.narrow {
            let widths = naturalWidths(for: style)
            let needed = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * style.gap
            if needed <= width + 0.5 {
                return (style, [widths.enumerated().map { ($0.offset, $0.element) }])
            }
        }
        let style = Style.wrapped
        let widths = naturalWidths(for: style)
        var rows: [[(index: Int, minWidth: CGFloat)]] = []
        var current: [(index: Int, minWidth: CGFloat)] = []
        var used: CGFloat = 0
        for (index, tileWidth) in widths.enumerated() {
            let nextUsed = current.isEmpty ? tileWidth : used + style.gap + tileWidth
            if !current.isEmpty, nextUsed > width + 0.5 {
                rows.append(current)
                current = [(index, tileWidth)]
                used = tileWidth
            } else {
                current.append((index, tileWidth))
                used = nextUsed
            }
        }
        if !current.isEmpty { rows.append(current) }
        return (style, rows)
    }

    private static func measure(_ text: String, _ font: NSFont) -> CGFloat { ceil(KeelTypography.measureSingleLine(text, font: font).width) }
    private var titleFont: NSFont { KeelTypography.font(.callout, tabularDigits: false) }
    private func valueFont(_ size: CGFloat) -> NSFont { KeelTypography.figures(ofSize: size, weight: .semibold) }
    private var tileHeight: CGFloat { KeelTypography.lineHeight(16) + KeelTypography.lineHeight(24) + 14 }

    func height(forWidth width: CGFloat) -> CGFloat {
        let layout = plan(in: width)
        let rowCount = CGFloat(max(1, layout.rows.count))
        return rowCount * tileHeight + max(0, rowCount - 1) * layout.style.gap
    }

    private func frames() -> [CGRect] {
        let layout = plan(in: bounds.width)
        let gap = layout.style.gap
        var result = Array(repeating: CGRect.zero, count: tiles.count)
        for (rowIndex, row) in layout.rows.enumerated() {
            let y = CGFloat(rowIndex) * (tileHeight + gap)
            let gaps = CGFloat(max(0, row.count - 1)) * gap
            let minSum = row.reduce(CGFloat(0)) { $0 + $1.minWidth }
            let extra = max(0, bounds.width - gaps - minSum) / CGFloat(max(1, row.count))
            let scale: CGFloat = minSum + gaps > bounds.width && minSum > 0
                ? max(0, bounds.width - gaps) / minSum : 1
            var x: CGFloat = 0
            for (pos, item) in row.enumerated() {
                let w: CGFloat = if pos == row.count - 1 {
                    max(0, bounds.width - x)
                } else {
                    ((item.minWidth * scale) + extra).rounded()
                }
                result[item.index] = CGRect(x: x, y: y, width: w, height: tileHeight)
                x += w + gap
            }
        }
        return result
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        toolTip = zip(tiles, frames()).first { $0.1.contains(point) }?.0.help
    }

    override func accessibilityChildren() -> [Any]? {
        zip(tiles, frames()).map { tile, frame in
            let element = PageAccessibilityElement.make(label: [tile.title, tile.value].spokenList(), rect: frame, in: self)
            element.setAccessibilityHelp(tile.help)
            return element
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = plan(in: bounds.width).style
        for (tile, frame) in zip(tiles, frames()) {
            KeelDrawing.fillRoundedRect(frame, radius: 9, color: theme.panel)
            KeelDrawing.strokeRoundedRect(frame, radius: 9, lineWidth: 0.5, color: theme.line)
            let inner = frame.insetBy(dx: style.padding, dy: 7), titleHeight = KeelTypography.lineHeight(16)
            KeelTypography.drawSingleLine(
                tile.title, in: CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: titleHeight), font: titleFont, color: theme.muted, alignment: .left
            )
            let ink: NSColor = switch tile.tone {
            case .positive: theme.rise
            case .negative: theme.fall
            default: theme.text
            }
            KeelTypography.drawSingleLine(
                tile.value, in: CGRect(x: inner.minX, y: inner.minY + titleHeight, width: inner.width, height: inner.height - titleHeight),
                font: valueFont(style.size), color: ink, alignment: .left
            )
        }
    }
}
