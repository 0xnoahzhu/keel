import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Facts` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-facts-and-hours-dark.png`): what IB says about
/// the contract, with the trade date's sessions on one bar above their hours (`HOURS-SPEC.md` §2).
@MainActor
public final class SymbolFactsAndHoursView: KeelGroundView, KeelThemeable {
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

    private static let figureFactIds: Set<String> = [
        "opt:dte", "opt:mark", "opt:greeks", "opt:step",
        "price:52w", "vol:avg", "vlt:iv", "vlt:hv", "evt:yield", "short:fee", "short:avail"
    ]

    private func factItem(_ fact: TradeFactRowViewModel) -> PageRowList.Item {
        let labelFont = KeelTypography.systemFont(ofSize: 12, weight: fact.isCurrentSessionNow ? .semibold : .regular)
        let weight: NSFont.Weight = fact.isCurrentSessionNow ? .semibold : .regular
        let valueFont = Self.figureFactIds.contains(fact.id)
            ? KeelTypography.figures(ofSize: 13, weight: weight)
            : KeelTypography.systemFont(ofSize: 13, weight: weight)
        let labelWidth = ceil(KeelTypography.measureSingleLine(fact.label, font: labelFont).width) + 1
        let nowTag = fact.isCurrentSessionNow ? KeelTagModel(text: localizer.string("tradeDetail.now"), tone: .info) : nil
        let nowReserved: CGFloat = nowTag.map { KeelTagView.measuredSize(for: $0).width + 8 } ?? 0
        let valueX = 10 + labelWidth + 8
        let valueWidth = max(60, list.rowWidth - valueX - 10 - nowReserved)
        let displayValue = Localizer.nonBreakingClock(fact.value)
        let wrapsValue = !fact.isWarning && list.rowWidth > 0 && !KeelTypography.fits(displayValue, font: valueFont, width: valueWidth)
        let wrappedValueHeight: CGFloat = wrapsValue
            ? ceil((displayValue as NSString).boundingRect(
                with: CGSize(width: valueWidth, height: 400),
                options: [.usesLineFragmentOrigin],
                attributes: KeelTypography.attributes(
                    style: .body,
                    color: theme.text,
                    emphasized: fact.isCurrentSessionNow,
                    alignment: .right,
                    lineBreakMode: .byWordWrapping
                )
            ).height)
            : 0
        let lines = fact.isWarning ? Self.lineCount(of: displayValue, font: valueFont, width: valueWidth) : 1
        let rowHeight = wrapsValue
            ? max(KeelMetrics.compactRowHeight, wrappedValueHeight + 10)
            : max(KeelMetrics.compactRowHeight, 6 + CGFloat(lines) * 17)
        return PageRowList.Item(
            id: fact.id,
            height: rowHeight,
            toolTip: fact.tooltip,
            label: [fact.label, fact.value].spokenList(),
            isPressable: fact.linkedSymbol != nil
        ) { row in
            row.place.draw(
                fact.label,
                in: row.box(x: 10, width: labelWidth, height: KeelMetrics.compactRowHeight),
                font: labelFont,
                color: fact.isCurrentSessionNow ? row.theme.text : row.theme.muted
            )
            var valueEnd = row.frame.width - 10
            if let nowTag {
                let size = KeelTagView.measuredSize(for: nowTag)
                KeelTagView.draw(
                    model: nowTag,
                    in: row.box(x: valueEnd - size.width, y: (row.frame.height - size.height) * 0.5, width: size.width, height: size.height),
                    theme: row.theme
                )
                valueEnd -= size.width + 8
            }
            if fact.isWarning {
                KeelTypography.drawWrapped(
                    fact.value,
                    in: row.box(x: valueX, y: 4, width: valueEnd - valueX, height: row.frame.height - 6),
                    style: .body,
                    color: row.theme.warning,
                    alignment: row.place.leading
                )
            } else if wrapsValue {
                KeelTypography.drawWrapped(
                    fact.value,
                    in: row.box(
                        x: valueX,
                        y: max(3, (row.frame.height - wrappedValueHeight) * 0.5),
                        width: max(0, valueEnd - valueX),
                        height: wrappedValueHeight + 2
                    ),
                    style: .body,
                    color: fact.linkedSymbol == nil ? row.theme.text : row.theme.accent,
                    emphasized: fact.isCurrentSessionNow,
                    alignment: .right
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
        return PageRowList.Item(id: fact.id, height: KeelMetrics.compactRowHeight, toolTip: fact.tooltip, label: [fact.label, fact.value].spokenList()) { row in
            let labelFont = KeelTypography.font(.callout)
            let valueFont = KeelTypography.figures(.body)
            let labelWidth = KeelTypography.measureSingleLine(fact.label, font: labelFont).width
            let lowWidth = KeelTypography.measureSingleLine(low, font: valueFont).width
            let highWidth = KeelTypography.measureSingleLine(high, font: valueFont).width
            row.place.draw(fact.label, in: row.box(x: 10, width: labelWidth), font: labelFont, color: row.theme.muted)
            let lowX = 10 + labelWidth + 8
            let highX = row.frame.width - 10 - highWidth
            row.place.draw(low, in: row.box(x: lowX, width: lowWidth), font: valueFont, color: row.theme.text)
            row.place.draw(high, in: row.box(x: highX, width: highWidth), font: valueFont, color: row.theme.text, atEnd: true)

            let barX = lowX + lowWidth + 8
            let barWidth = max(30, highX - 8 - barX)
            let barBox = row.box(x: barX, y: 11, width: barWidth, height: 4)
            KeelDrawing.fillRoundedRect(barBox, radius: 2, color: row.theme.sunk)
            KeelDrawing.strokeRoundedRect(barBox.insetBy(dx: 0.25, dy: 0.25), radius: 2, lineWidth: 0.5, color: row.theme.line)
            KeelDrawing.fillRoundedRect(
                row.box(x: barX + barWidth * mark - 1.5, y: 7, width: 3, height: 12),
                radius: 1.5,
                color: row.theme.text
            )
            row.hairlineBelow()
        }
    }

    // MARK: - Hours bar

    /// One trade date from `8:00 PM` to `8:00 PM`: each session in proportion with its name, open ones filled.
    private func hoursBarItem(_ bar: CoverageBar) -> PageRowList.Item {
        let shown = TradingPhrases(localizer: localizer, today: bar.tradeDate).coverageBar(bar)
        let spoken: String
        if localizer.clock.isDefault {
            let names = PhraseBook(localizer: localizer)
            spoken = localizer.list(bar.segments.filter { $0.kind != .closed }
                .map { "\(names.sessionName($0.kind)) \(names.sessionEdge($0.startLabel)) – \(names.sessionEdge($0.endLabel))" })
        } else {
            spoken = localizer.list(shown.segments.filter { $0.kind != .closed }.map(\.help))
        }
        let barWidth = max(120, list.rowWidth - 20)
        let height = OrderCoverageBarRenderer.largeBarTotalHeight(forWidth: barWidth)
        return PageRowList.Item(id: Self.hoursBarId, height: height + 8, toolTip: spoken, label: "\(explained(bar.label)): \(spoken)") { row in
            // The same bar as in the order window.
            let drawW = max(120, row.frame.width - 20)
            let drawH = OrderCoverageBarRenderer.largeBarTotalHeight(forWidth: drawW)
            OrderCoverageBarRenderer.drawLarge(shown, in: row.box(x: 10, y: 4, width: drawW, height: drawH), theme: row.theme)
        }
    }

    // MARK: - Layout and Drawing

    private var notesHeight: CGFloat { CGFloat(viewModel?.bannerNotes.count ?? 0) * 18 }

    override public func layout() {
        super.layout()
        list.frame = CGRect(x: 0, y: notesHeight, width: bounds.width, height: max(0, bounds.height - notesHeight))
    }

    override public var ground: NSColor { theme.background }

    override public var paintedParts: [CGRect] {
        notesHeight > 0 ? [CGRect(x: 0, y: 0, width: bounds.width, height: notesHeight)] : []
    }

    override public func paint(_ dirtyRect: CGRect) {
        let place = PageLeadingLayout(width: bounds.width)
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
