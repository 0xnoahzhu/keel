import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// A tile for each trade date: its sums, a strip of the 24 hours with a triangle for each trade, and its trades.
///
/// The places of all tiles are known without their words; the words of a tile are made when it comes into sight.
@MainActor
final class HistoryGalleryView: KeelFlippedView {
    var theme: KeelTheme = .default { didSet { needsDisplay = true } }
    var isPreviewOpen: () -> Bool = { false }
    var onSelect: ((RecordedTrade.ID) -> Void)?
    var onOpen: ((RecordedTrade.ID) -> Void)?
    var onMenu: ((RecordedTrade.ID, CGPoint) -> Void)?
    var onWalk: ((GridNavigationDirection, Int) -> Void)?

    private(set) var model: HistoryViewModel?
    private(set) var frames: [CGRect] = []
    private(set) var columnsCount = 1
    private(set) var selectedId: RecordedTrade.ID?
    private var currentYear = 0
    private var words: [Int: HistoryViewModel.Tile] = [:]

    private static let lineHeight: CGFloat = 16
    private static let linesTop: CGFloat = 70
    private static let footHeight: CGFloat = 26

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        addTrackingArea(KeelTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    func show(_ next: HistoryViewModel, isNew: Bool, selected: RecordedTrade.ID?, currentYear: Int) {
        if isNew || model == nil || currentYear != self.currentYear {
            model = next
            words = [:]
            self.currentYear = currentYear
        }
        selectedId = selected
        needsDisplay = true
    }

    func tile(_ place: Int) -> HistoryViewModel.Tile? {
        if let known = words[place] { return known }
        guard let model, model.days.indices.contains(place) else { return nil }
        if words.count > 200 { words = [:] }
        let made = model.tile(place, currentYear: currentYear)
        words[place] = made
        return made
    }

    /// Places the tiles, and answers how high they are together.
    func layOut(width: CGFloat) -> CGFloat {
        guard let model, !model.days.isEmpty else {
            frames = []
            return 80
        }
        let tile = PortfolioGalleryView.tileWidth, gap = PortfolioGalleryView.tileGap
        columnsCount = max(1, Int((max(tile, width - 4) + gap) / (tile + gap)))
        frames = []
        frames.reserveCapacity(model.days.count)
        var y: CGFloat = 2
        for start in stride(from: 0, to: model.days.count, by: columnsCount) {
            let row = start..<min(start + columnsCount, model.days.count)
            let lines = row.map { HistoryViewModel.lineCount(of: model.days[$0]) }.max() ?? 1
            let height = max(108, Self.linesTop + CGFloat(lines) * Self.lineHeight + Self.footHeight)
            for column in 0..<row.count {
                frames.append(CGRect(x: 2 + CGFloat(column) * (tile + gap), y: y, width: tile, height: height))
            }
            y += height + gap
        }
        return y
    }

    var selectedFrame: CGRect? {
        guard let selectedId, let place = model?.dayPlace(of: selectedId), frames.indices.contains(place) else { return nil }
        return frames[place]
    }

    private func lineRect(_ line: Int, in tile: CGRect) -> CGRect {
        CGRect(x: tile.minX + 8, y: tile.minY + Self.linesTop + CGFloat(line) * Self.lineHeight, width: tile.width - 16, height: Self.lineHeight)
    }

    private func place(at point: CGPoint) -> Int? {
        // Sorted from top to bottom, so only the tiles in sight are asked.
        frames.indices.first { frames[$0].contains(point) }
    }

    /// The trade whose line is under the pointer, or the newest one of the tile.
    func trade(at point: CGPoint) -> RecordedTrade.ID? {
        guard let model, let place = place(at: point) else { return nil }
        let trades = model.days[place].trades
        let line = Int(floor((point.y - frames[place].minY - Self.linesTop) / Self.lineHeight))
        let isOnLine = line >= 0 && line < min(trades.count, HistoryViewModel.Tile.linesShown)
        return trades.isEmpty ? nil : model.trades[trades[isOnLine ? line : 0]].id
    }

    // MARK: Keys and Pointer

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onWalk?(.left, columnsCount)
        case 124: onWalk?(.right, columnsCount)
        case 125: onWalk?(.down, columnsCount)
        case 126: onWalk?(.up, columnsCount)
        case 36 where !isPreviewOpen(), 76 where !isPreviewOpen():
            if let selectedId, model?.dayPlace(of: selectedId) != nil { onOpen?(selectedId) } else { nextResponder?.keyDown(with: event) }
        default: nextResponder?.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        guard let id = trade(at: convert(event.locationInWindow, from: nil)) else { return }
        onSelect?(id)
        if event.clickCount == 2 { onOpen?(id) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let id = trade(at: point) else { return }
        onSelect?(id)
        onMenu?(id, point)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let place = place(at: point) else { return toolTip = nil }
        let isOnStrip = (44...66).contains(point.y - frames[place].minY)
        toolTip = isOnStrip ? tile(place)?.stripHelp : nil
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        guard let model else { return nil }
        let inSight = visibleRect
        return frames.indices.filter { frames[$0].intersects(inSight) }.compactMap { place in
            guard let tile = tile(place) else { return nil }
            let lines = tile.lines.map { "\($0.time) \($0.text) \($0.value)" }
            let label = ([tile.title, tile.heading.countText, tile.heading.realizedText ?? tile.noProfitText] + lines).joined(separator: ", ")
            let element = PageAccessibilityElement.make(label: label, rect: frames[place], in: self)
            if let selectedId { element.setAccessibilitySelected(model.dayPlace(of: selectedId) == place) }
            return element
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        for place in frames.indices where frames[place].intersects(dirtyRect) {
            tile(place).map { draw($0, in: frames[place]) }
        }
    }

    private func draw(_ tile: HistoryViewModel.Tile, in card: CGRect) {
        let isSelected = tile.lines.contains { $0.id == selectedId }
        KeelDrawing.fillRoundedRect(card, radius: 10, color: theme.panel)
        KeelDrawing.strokeRoundedRect(card, radius: 10, lineWidth: isSelected ? 2 : 0.75, color: isSelected ? theme.tint : theme.line)

        let bold = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
        let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let regular = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let small = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let x = card.minX + 13, width = card.width - 26
        func pair(_ left: String, _ leftFont: NSFont, _ leftColor: NSColor, _ right: String, _ rightFont: NSFont, _ rightColor: NSColor, y: CGFloat, height: CGFloat, x: CGFloat, width: CGFloat) {
            let taken = ceil(KeelTypography.measureSingleLine(right, font: rightFont).width) + 1
            KeelTypography.drawSingleLine(
                right, in: CGRect(x: x + width - taken, y: y, width: taken, height: height), font: rightFont, color: rightColor, alignment: .right
            )
            KeelTypography.drawSingleLine(
                left, in: CGRect(x: x, y: y, width: max(0, width - taken - 6), height: height), font: leftFont, color: leftColor, alignment: .left
            )
        }
        pair(tile.title, bold, theme.text, tile.heading.countText, body, theme.muted, y: card.minY + 10, height: 18, x: x, width: width)
        // Only the figure has the color of its sign, the word before it stays quiet.
        let profit = tile.heading.realizedText ?? tile.noProfitText
        let word = tile.heading.realizedText.flatMap { $0.lastIndex(of: " ") }.map { String(profit[...$0]) } ?? profit
        let figureX = x + KeelTypography.measureSingleLine(word, font: regular).width
        KeelTypography.drawSingleLine(
            String(profit.dropFirst(word.count)), in: CGRect(x: figureX, y: card.minY + 28, width: max(0, card.maxX - figureX), height: 16),
            font: regular, color: tile.heading.realizedTone == .negative ? theme.fall : theme.rise, alignment: .left
        )
        pair(
            word, regular, theme.muted,
            model?.localizer.string("portfolio.timesInET") ?? "", regular, theme.muted, y: card.minY + 28, height: 16, x: x, width: width
        )
        drawStrip(tile, in: CGRect(x: x, y: card.minY + 50, width: width, height: 14))

        let timeWidth = tile.lines.prefix(HistoryViewModel.Tile.linesShown)
            .map { ceil(KeelTypography.measureSingleLine($0.time, font: small).width) }.max() ?? 0
        for (place, line) in tile.lines.prefix(HistoryViewModel.Tile.linesShown).enumerated() {
            let rect = lineRect(place, in: card)
            let isOnTint = line.id == selectedId && !theme.isWindowInactive
            if line.id == selectedId {
                KeelDrawing.fillRoundedRect(rect, radius: 4, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            }
            KeelTypography.drawSingleLine(
                line.time, in: CGRect(x: x, y: rect.minY, width: timeWidth + 1, height: rect.height), font: small,
                color: isOnTint ? theme.onTint : theme.muted, alignment: .right
            )
            let color = switch line.tone {
            case .positive: theme.rise
            case .negative: theme.fall
            default: theme.muted
            }
            pair(
                line.text, regular, isOnTint ? theme.onTint : color, line.value, regular, isOnTint ? theme.onTint : theme.text,
                y: rect.minY, height: rect.height, x: x + timeWidth + 6, width: width - timeWidth - 6
            )
        }
        if let more = tile.moreText {
            KeelTypography.drawSingleLine(
                more, in: lineRect(HistoryViewModel.Tile.linesShown, in: card).insetBy(dx: 5, dy: 0), font: small, color: theme.muted, alignment: .left
            )
        }
        KeelTypography.drawSingleLine(
            tile.heading.commissionText, in: CGRect(x: x, y: card.maxY - 22, width: width, height: 14), font: small, color: theme.muted, alignment: .right
        )
    }

    private func drawStrip(_ tile: HistoryViewModel.Tile, in rect: CGRect) {
        KeelDrawing.fillRoundedRect(CGRect(x: rect.minX, y: rect.midY - 1, width: rect.width, height: 2), radius: 1, color: theme.line)
        if let regular = tile.regularHours {
            let from = rect.minX + rect.width * regular.lowerBound, to = rect.minX + rect.width * regular.upperBound
            KeelDrawing.fillRoundedRect(CGRect(x: from, y: rect.midY - 2, width: to - from, height: 4), radius: 2, color: theme.muted)
        }
        for line in tile.lines.reversed() {
            let x = rect.minX + 4 + (rect.width - 8) * line.place
            let tip: CGFloat = line.side == .buy ? -4 : 4
            let triangle = NSBezierPath()
            triangle.move(to: CGPoint(x: x, y: rect.midY + tip))
            triangle.line(to: CGPoint(x: x - 4, y: rect.midY - tip))
            triangle.line(to: CGPoint(x: x + 4, y: rect.midY - tip))
            triangle.close()
            (line.isEnd ? theme.muted : line.side == .buy ? theme.rise : theme.fall).setFill()
            triangle.fill()
        }
    }
}
