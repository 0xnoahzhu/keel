import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Facts` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-facts-and-hours-dark.png`): what IB says about
/// the contract, with the trade date's sessions on one bar above their hours (`HOURS-SPEC.md` §2).
@MainActor
public final class SymbolFactsAndHoursView: KeelFlippedView, KeelThemeable {
    static let hoursBarId = "hours.bar"

    public var viewModel: TradeFactsViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            rebuild()
        }
    }

    public var localizer: Localizer {
        didSet { rebuild() }
    }

    public var theme: KeelTheme {
        didSet {
            list.theme = theme
            rebuild()
        }
    }

    /// A row that names another symbol (an option's underlying, the ETF to trade instead of an index) opens it.
    public var onOpenSymbol: ((String) -> Void)?

    /// Puts an explanation of the domain into the user's language (`KeelStore.explained`).
    public var explained: (String) -> String = { $0 }

    let list: PageRowList

    init(localizer: Localizer, theme: KeelTheme = .default) {
        self.localizer = localizer
        self.theme = theme
        self.list = PageRowList(accessibilityLabel: localizer.string("detail.tab.facts"), theme: theme)
        super.init(frame: .zero)
        addSubview(list)
        list.onPress = { [weak self] id, _ in
            guard let self, let symbol = self.linkedSymbol(ofRow: id) else { return }
            self.onOpenSymbol?(symbol)
        }
        list.onRowWidth = { [weak self] in
            guard let self else { return }
            self.list.items = self.makeItems()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func linkedSymbol(ofRow id: String) -> String? {
        viewModel?.sections.lazy.flatMap(\.rows).first { $0.id == id }?.linkedSymbol
    }

    private func rebuild() {
        list.listLabel = localizer.string("detail.tab.facts")
        list.items = makeItems()
        needsLayout = true
        needsDisplay = true
    }

    private func makeItems() -> [PageRowList.Item] {
        guard let vm = viewModel else { return [] }
        var items: [PageRowList.Item] = []
        for section in vm.sections {
            items.append(PageSectionHeading.item(id: section.id, title: section.title))
            if section.id == "hours", !vm.tradingHoursCoverageBar.isEmpty {
                items.append(hoursBarItem(vm.tradingHoursCoverageBar))
            }
            items += section.rows.map { row in row.is52WeekRangeBar ? rangeItem(row) : factItem(row) }
        }
        return items
    }

    // MARK: - Rows

    private func factItem(_ fact: TradeFactRowViewModel) -> PageRowList.Item {
        let labelFont = KeelTypography.systemFont(ofSize: 12, weight: fact.isCurrentSessionNow ? .semibold : .regular)
        let valueFont = KeelTypography.systemFont(ofSize: 13, weight: fact.isCurrentSessionNow ? .semibold : .regular)
        let labelWidth = ceil(KeelTypography.measureSingleLine(fact.label, font: labelFont).width) + 1
        let valueX = 10 + labelWidth + 8
        let valueWidth = max(60, list.rowWidth - valueX - 10)
        let lines = fact.isWarning ? Self.lineCount(of: fact.value, font: valueFont, width: valueWidth) : 1
        let nowTag = fact.isCurrentSessionNow ? KeelTagModel(text: localizer.string("tradeDetail.now"), tone: .info) : nil
        return PageRowList.Item(
            id: fact.id,
            height: max(26, 6 + CGFloat(lines) * 17),
            toolTip: fact.tooltip,
            label: "\(fact.label), \(fact.value)",
            isPressable: fact.linkedSymbol != nil
        ) { row in
            row.place.draw(
                fact.label,
                in: row.box(x: 10, width: labelWidth, height: 26),
                font: labelFont,
                color: fact.isCurrentSessionNow ? row.theme.text : row.theme.muted
            )
            var valueEnd = row.frame.width - 10
            if let nowTag {
                let size = KeelTagView.measuredSize(for: nowTag)
                KeelTagView.draw(
                    model: nowTag,
                    in: row.place.mirrored(row.box(x: valueEnd - size.width, y: (row.frame.height - size.height) * 0.5, width: size.width, height: size.height)),
                    theme: row.theme
                )
                valueEnd -= size.width + 8
            }
            if fact.isWarning {
                KeelTypography.drawWrapped(
                    fact.value,
                    in: row.place.mirrored(row.box(x: valueX, y: 4, width: valueEnd - valueX, height: row.frame.height - 6)),
                    style: .body,
                    color: row.theme.warning,
                    alignment: row.place.leading
                )
            } else {
                row.place.draw(
                    fact.value,
                    in: row.box(x: valueX, width: valueEnd - valueX),
                    font: valueFont,
                    color: fact.linkedSymbol == nil ? row.theme.text : row.theme.accent,
                    atEnd: true
                )
            }
            row.hairlineBelow()
        }
    }

    private static func lineCount(of text: String, font: NSFont, width: CGFloat) -> Int {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: 400),
            options: [.usesLineFragmentOrigin],
            attributes: [.font: font]
        )
        let lineHeight = KeelTypography.measureSingleLine("0", font: font).height
        return max(1, Int((rect.height / lineHeight).rounded()))
    }

    private func rangeItem(_ fact: TradeFactRowViewModel) -> PageRowList.Item {
        let low = fact.rangeLowLabel ?? ""
        let high = fact.rangeHighLabel ?? ""
        let mark = CGFloat(min(100, max(0, fact.rangeMarkPercent ?? 0))) / 100
        return PageRowList.Item(id: fact.id, height: 26, toolTip: fact.tooltip, label: "\(fact.label), \(fact.value)") { row in
            let labelFont = KeelTypography.font(.callout)
            let valueFont = KeelTypography.font(.body)
            let labelWidth = KeelTypography.measureSingleLine(fact.label, font: labelFont).width
            let lowWidth = ceil(KeelTypography.measureSingleLine(low, font: valueFont).width) + 1
            let highWidth = ceil(KeelTypography.measureSingleLine(high, font: valueFont).width) + 1
            row.place.draw(fact.label, in: row.box(x: 10, width: labelWidth + 2), font: labelFont, color: row.theme.muted)
            let lowX = 10 + labelWidth + 8
            let highX = row.frame.width - 10 - highWidth
            row.place.draw(low, in: row.box(x: lowX, width: lowWidth), font: valueFont, color: row.theme.text)
            row.place.draw(high, in: row.box(x: highX, width: highWidth), font: valueFont, color: row.theme.text, atEnd: true)

            let barX = lowX + lowWidth + 8
            let barWidth = max(30, highX - 8 - barX)
            let barBox = row.place.mirrored(row.box(x: barX, y: 11, width: barWidth, height: 4))
            KeelDrawing.fillRoundedRect(barBox, radius: 2, color: row.theme.sunk)
            KeelDrawing.strokeRoundedRect(barBox.insetBy(dx: 0.25, dy: 0.25), radius: 2, lineWidth: 0.5, color: row.theme.line)
            KeelDrawing.fillRoundedRect(
                row.place.mirrored(row.box(x: barX + barWidth * mark - 1.5, y: 7, width: 3, height: 12)),
                radius: 1.5,
                color: row.theme.text
            )
            row.hairlineBelow()
        }
    }

    // MARK: - Hours bar

    /// One trade date from `8:00 PM` to `8:00 PM`: each session in proportion, open ones filled, closed time hatched.
    private func hoursBarItem(_ bar: CoverageBar) -> PageRowList.Item {
        let nowText = localizer.string("tradeDetail.now")
        let names = PhraseBook(localizer: localizer)
        let spoken = bar.segments.filter { $0.kind != .closed }
            .map { "\(names.sessionName($0.kind)) \(names.sessionEdge($0.startLabel)) – \(names.sessionEdge($0.endLabel))" }
            .joined(separator: ", ")
        let ticks = TradingPhrases(localizer: localizer, today: bar.tradeDate).coverageBar(bar).ticks
        return PageRowList.Item(id: Self.hoursBarId, height: 50, toolTip: spoken, label: "\(explained(bar.label)): \(spoken)") { row in
            let theme = row.theme
            let area = row.box(x: 10, y: 20, width: row.frame.width - 20, height: 10)
            for segment in bar.segments {
                let isLast = segment.to >= 1
                let box = row.place.mirrored(CGRect(
                    x: area.minX + area.width * CGFloat(segment.from),
                    y: area.minY,
                    width: max(1, area.width * CGFloat(segment.widthFraction) - (isLast ? 0 : 1)),
                    height: area.height
                ))
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                if segment.kind == .weekend { OrderCoverageBarRenderer.clipToCut(of: box) }
                if segment.kind == .closed {
                    Self.hatch(box, color: theme.text.withAlphaComponent(0.2))
                } else if segment.isCovered {
                    KeelDrawing.fillRoundedRect(box, radius: 3, color: theme.accent)
                } else {
                    KeelDrawing.fillRoundedRect(box, radius: 3, color: theme.text.withAlphaComponent(0.08))
                    KeelDrawing.strokeRoundedRect(box.insetBy(dx: 0.5, dy: 0.5), radius: 2.5, lineWidth: 1, color: theme.text.withAlphaComponent(0.26))
                }
            }
            let tickFont = KeelTypography.systemFont(ofSize: 9.5)
            for tick in OrderCoverageBarRenderer.placedTicks(ticks, over: bar.segments.map(\.kind), width: area.width, font: tickFont) {
                let box = CGRect(x: area.minX + tick.x, y: area.maxY + 3, width: tick.width + 1, height: 12)
                row.place.draw(tick.label, in: box, font: tickFont, color: theme.faint)
            }
            if let now = bar.nowPosition {
                let x = area.minX + area.width * CGFloat(now)
                let marker = CGRect(x: x - 1, y: area.minY - 3, width: 2, height: area.height + 6)
                KeelDrawing.fillRoundedRect(row.place.mirrored(marker.insetBy(dx: -1, dy: -1)), radius: 2, color: theme.background.withAlphaComponent(0.85))
                KeelDrawing.fillRoundedRect(row.place.mirrored(marker), radius: 1, color: theme.text)
                let font = KeelTypography.systemFont(ofSize: 9.5, weight: .semibold)
                let width = ceil(KeelTypography.measureSingleLine(nowText, font: font).width) + 1
                let labelX = min(area.maxX - width, max(area.minX, x - width * 0.5))
                row.place.draw(nowText, in: CGRect(x: labelX, y: area.minY - 16, width: width, height: 11), font: font, color: theme.text)
            }
        }
    }

    private static func hatch(_ rect: CGRect, color: NSColor) {
        guard rect.width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).addClip()
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.5
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.line(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 4
        }
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Layout and Drawing

    private var notesHeight: CGFloat { CGFloat(viewModel?.bannerNotes.count ?? 0) * 18 }

    override public func layout() {
        super.layout()
        list.frame = CGRect(x: 0, y: notesHeight, width: bounds.width, height: max(0, bounds.height - notesHeight))
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        let place = PageLeadingLayout(width: bounds.width, theme: theme)
        for (index, note) in (viewModel?.bannerNotes ?? []).enumerated() {
            place.draw(
                note,
                in: CGRect(x: 10, y: CGFloat(index) * 18, width: bounds.width - 20, height: 18),
                font: KeelTypography.font(.callout),
                color: theme.warning
            )
        }
    }
}
