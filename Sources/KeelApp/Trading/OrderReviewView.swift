import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Right-side `600 × 512 pt` In-Window Order Review view (`FEATURE-SPEC.md` §8, `TICKET.md`, `review.html` `rv-win`,
/// `ticket-review-armed-dark.png`, `ticket-review-10378-dark.png`, `ticket-option-review-dark.png`, `PLAN.md` A06).
///
/// Renders all 5 review kinds (`place`, `modify`, `close`, `combo`, `exercise`) from `OrderReviewViewModel`:
/// - Bold plain-language order sentence, type detail well, modify `Before` / `After` well, attached bracket / close notes,
///   multi-leg combo summary well, and option exercise well.
/// - 5-segment trade-date coverage bar + session status sentence.
/// - `IB preview` margin table (`Before | Change | After`), commission line, `10378` refusal card (24/7) with
///   the `Use Extended hours` fix button, and suggested size button.
/// - `W1`–`W10` warning cards with interactive `mustTick` checkboxes gating `Confirm`.
@MainActor
public final class OrderReviewView: KeelFlippedView, KeelThemeable {
    public var theme: KeelTheme {
        didSet {
            documentView.applyKeelTheme(theme)
            needsDisplay = true
        }
    }

    public var onToggleWarning: ((String) -> Void)?
    public var onSelectHoursFix: ((TradingHoursChoice) -> Void)?
    public var onUseSuggestedSize: (() -> Void)?
    public var onAskPreviewAgain: (() -> Void)?
    /// `Enter a Price…` in the review of a closing order without one (A114).
    public var onEnterPrice: (() -> Void)?
    var onTypeContracts: ((String) -> Void)?
    var onStepContracts: ((_ direction: Int, _ isLarge: Bool) -> Void)?
    /// Called by AppKit's `draw(_:)` once the review view has actually painted (`A188`).
    var onDidDraw: (() -> Void)?

    /// Between two blocks of the review, and between two parts of the preview.
    private static let blockGap: CGFloat = 12
    private static let previewGap: CGFloat = 6

    private let scrollView = KeelScrollView()
    private let documentView = KeelFlippedView()
    private weak var refusalCard: ReviewRefusalCardView?
    private weak var shownRefusalCard: ReviewRefusalCardView?
    private lazy var rows = KeptViews(in: documentView)
    private var fill: ((OrderReviewView) -> Void)?
    private var filledWidth: CGFloat = 0
    private var warningCardsById: [String: ReviewWarningCardView] = [:]
    private var hoursFixButtonsByChoice: [TradingHoursChoice: KeelButton] = [:]

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Inspection & Programmatic Test Helpers

    public var renderedWarningIds: [String] {
        Array(warningCardsById.keys)
    }

    public var renderedFixChoices: [TradingHoursChoice] {
        Array(hoursFixButtonsByChoice.keys)
    }

    @discardableResult
    public func triggerWarningToggle(_ warningId: String) -> Bool {
        guard let card = warningCardsById[warningId], card.row.mustTick else { return false }
        onToggleWarning?(warningId)
        return true
    }

    @discardableResult
    public func triggerHoursFix(_ choice: TradingHoursChoice) -> Bool {
        guard let btn = hoursFixButtonsByChoice[choice] else { return false }
        return btn.trigger()
    }

    override public func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        onDidDraw?()
    }

    /// Synchronously draws the review content in the current turn so `drawnReview` stays current in busy markets (`A188`).
    func displayNowIfNeeded() {
        layoutSubtreeIfNeeded()
        for subview in documentView.subviews where subview.needsDisplay {
            subview.displayIfNeeded()
        }
        display()
    }

    /// Drops all drawn review cards so nothing from an ended review can ever reappear (`A188`).
    public func clear() {
        fill = nil
        warningCardsById.removeAll()
        hoursFixButtonsByChoice.removeAll()
        refusalCard = nil
        shownRefusalCard = nil
        rows.refill {}
        documentView.frame = .zero
        needsDisplay = true
    }

    // MARK: - Configuration From `OrderReviewViewModel`

    public func configure(review: OrderReviewViewModel, localizer: Localizer) {
        fill = { view in
            let focusedWarningId = (view.window?.firstResponder as? ReviewWarningCardView)?.row.id
            view.rows.refill { view.fillDocument(review: review, localizer: localizer) }
            if let focusedWarningId, view.warningCardsById[focusedWarningId] == nil {
                // If the replaced no-price/loss card held keyboard focus, hand it cleanly to its replacement or the next checkbox (`A180`).
                let replacementId: String? = switch focusedWarningId {
                case OrderReviewViewModel.exerciseNoStockPriceId: "exerciseLoss"
                case "exerciseLoss": OrderReviewViewModel.exerciseNoStockPriceId
                default: nil
                }
                if let replacementId, let target = view.warningCardsById[replacementId], target.row.mustTick {
                    view.window?.makeFirstResponder(target)
                } else if let next = review.warnings.compactMap({ view.warningCardsById[$0.id] }).first(where: { $0.row.mustTick }) {
                    view.window?.makeFirstResponder(next)
                } else if let host = view.superview {
                    view.window?.makeFirstResponder(host)
                }
            }
        }
        refill()
    }

    /// Every tick of the arming and every quote comes here. A view stays as long as it shows the same, so that a click on a
    /// button in it is not lost between press and release.
    private func refill() {
        filledWidth = scrollView.contentSize.width
        fill?(self)
    }

    private func fillDocument(review: OrderReviewViewModel, localizer: Localizer) {
        warningCardsById.removeAll()
        hoursFixButtonsByChoice.removeAll()
        refusalCard = nil
        let speech = review.speech

        let totalW = filledWidth > 40 ? filledWidth : 600
        let padX: CGFloat = 20
        let contentW = max(220, totalW - padX * 2)
        var y: CGFloat = 14

        // 1. Plain-language order sentence (`15 pt` bold)
        let sentenceView = rows.view("sentence \(review.sentence)") {
            ReviewWrappedTextView(
                text: review.sentence,
                style: .title3,
                emphasized: true,
                color: theme.text,
                theme: theme
            )
        }
        let sentH = sentenceView.measuredHeight(forWidth: contentW)
        sentenceView.frame = CGRect(x: padX, y: y, width: contentW, height: sentH)
        // Its lines are 21 high.
        y += sentH + (sentH / 20).rounded() + Self.blockGap

        // 2. Order type detail rows well (`ORDER-WINDOW-TYPES.md` §4.2)
        if !review.details.isEmpty {
            let detailsWell = rows.view("details \(review.details)") { ReviewTypeDetailsWellView(rows: review.details, theme: theme) }
            detailsWell.speaks(speech.details)
            let wellH = detailsWell.measuredHeight(forWidth: contentW)
            detailsWell.frame = CGRect(x: padX, y: y, width: contentW, height: wellH)
            y += wellH + Self.blockGap
        }

        // 3. Modify `Before` / `After` changes well
        if review.kind == .modify && !review.changes.isEmpty {
            let changesWell = rows.view("changes \(review.changes)") {
                ReviewChangesWellView(
                    beforeTitle: localizer.string("review.preview.before"),
                    afterTitle: localizer.string("review.preview.after"),
                    rows: review.changes,
                    theme: theme
                )
            }
            changesWell.speaks(speech.changes, below: 22)
            let wellH = changesWell.preferredHeight
            changesWell.frame = CGRect(x: padX, y: y, width: contentW, height: wellH)
            y += wellH + Self.blockGap
        }

        // 4. Attached bracket / cancelled orders / realized P&L notes
        for (nIdx, note) in review.notes.enumerated() where !note.isEmpty {
            let isPrimaryNote = (nIdx == 0 && (review.kind == .place || review.kind == .close))
            let noteView = rows.view("note \(note)") {
                ReviewWrappedTextView(
                    text: note,
                    style: .callout,
                    emphasized: false,
                    color: isPrimaryNote ? theme.text : theme.muted,
                    theme: theme
                )
            }
            let nh = noteView.measuredHeight(forWidth: contentW)
            noteView.frame = CGRect(x: padX, y: y, width: contentW, height: nh)
            y += nh + Self.blockGap
        }

        // 5. Multi-leg combination well (`legs` + `comboFigures`)
        if review.kind == .combo && !review.legs.isEmpty {
            let comboWell = rows.view("combo \(review.legs) \(review.comboFigures)") {
                ReviewComboLegsWellView(
                    legs: review.legs,
                    figures: review.comboFigures,
                    theme: theme
                )
            }
            comboWell.speaks(speech.legs + [speech.figures.spokenList()])
            let ch = comboWell.preferredHeight
            comboWell.frame = CGRect(x: padX, y: y, width: contentW, height: ch)
            y += ch + Self.blockGap
        }

        // How many contracts are exercised (A87).
        if let text = review.contractsText {
            let row = rows.view("contracts") { ExerciseContractsView(theme: theme) }
            row.field.onTextChanged = { [weak self] in self?.onTypeContracts?($0) }
            row.field.onStep = { [weak self] in self?.onStepContracts?($0, $1) }
            row.show(review, text: text)
            row.frame = CGRect(x: padX, y: y, width: contentW, height: ExerciseContractsView.height)
            y += ExerciseContractsView.height + Self.blockGap
        }

        // 6. Option Exercise / Lapse well
        if review.kind == .exercise && !review.exerciseRows.isEmpty {
            let exWell = rows.view("exercise \(review.exerciseRows)") { ReviewExerciseWellView(rows: review.exerciseRows, theme: theme) }
            exWell.speaks(speech.exercise)
            let eh = exWell.measuredHeight(forWidth: contentW)
            exWell.frame = CGRect(x: padX, y: y, width: contentW, height: eh)
            y += eh + Self.blockGap
        }

        // 7. Trading hours coverage bar + status sentence
        if let hours = review.hours {
            if let bar = hours.bar {
                y += 9
                let barH = OrderCoverageBarRenderer.largeBarTotalHeight(forWidth: contentW)
                let barView = rows.view { FormLargeCoverageBarView(bar: bar, theme: theme) }
                barView.set(\.bar, bar)
                barView.frame = CGRect(x: padX, y: y, width: contentW, height: barH)
                y += barH + 8
            } else {
                y += 7
            }

            if !hours.status.isEmpty {
                let stView = rows.view("status \(hours.status)") {
                    ReviewWrappedTextView(
                        text: hours.status,
                        style: .callout,
                        emphasized: false,
                        color: theme.text,
                        theme: theme
                    )
                }
                let sh = stView.measuredHeight(forWidth: contentW)
                stView.frame = CGRect(x: padX, y: y, width: contentW, height: sh)
                y += sh
            }

            y += 2 + Self.blockGap
        }

        // 8. `IB preview` Margin Table, Commission, & `10378` Refusal Card
        let pv = review.preview
        let tagView = rows.view("tag \(pv.caption)") { KeelTagView(text: pv.caption, tone: .info, theme: theme) }
        let tagSize = tagView.intrinsicContentSize
        let tagX = padX
        tagView.frame = CGRect(x: tagX, y: y + 1, width: tagSize.width, height: tagSize.height)
        y += 17

        if let asking = pv.askingText, !asking.isEmpty {
            let askView = rows.view("asking \(asking)") {
                ReviewWrappedTextView(
                    text: asking,
                    style: .callout,
                    emphasized: false,
                    color: theme.muted,
                    theme: theme
                )
            }
            y += Self.previewGap
            askView.frame = CGRect(x: padX, y: y + 6, width: contentW, height: 16)
            y += 28
        }

        if !pv.marginRows.isEmpty {
            let marginTbl = rows.view("margin \(pv.marginHeads) \(pv.marginRows)") {
                ReviewMarginTableView(
                    headers: pv.marginHeads,
                    rows: pv.marginRows,
                    theme: theme
                )
            }
            y += Self.previewGap
            marginTbl.speaks(speech.margins, below: 18)
            let mh = marginTbl.preferredHeight
            marginTbl.frame = CGRect(x: padX, y: y, width: contentW, height: mh)
            y += mh
        }

        // The commission is the next row of the table.
        if pv.marginRows.isEmpty, !pv.lines.isEmpty { y += Self.previewGap }
        for (line, spoken) in zip(pv.lines, speech.previewLines) {
            let kvRow = rows.view("line \(line)") { ReviewKeyValueRowView(label: line.label, value: line.value, theme: theme) }
            kvRow.speaks([spoken])
            kvRow.frame = CGRect(x: padX, y: y, width: contentW, height: 24)
            y += 24
        }

        if let extText = pv.outsideHoursText, !extText.isEmpty {
            let extView = rows.view("outside \(extText)") {
                ReviewWrappedTextView(
                    text: extText,
                    style: .callout,
                    emphasized: false,
                    color: theme.muted,
                    theme: theme
                )
            }
            let eh = extView.measuredHeight(forWidth: contentW)
            extView.frame = CGRect(x: padX, y: y, width: contentW, height: eh)
            y += eh
        }

        if let refusal = pv.refusalText, !refusal.isEmpty {
            let refCard = rows.view("refusal \(refusal) \(pv.fixes) \(pv.cannotSendText ?? "")") {
                ReviewRefusalCardView(
                    refusalText: refusal,
                    fixes: pv.fixes,
                    cannotSendText: pv.cannotSendText,
                    theme: theme,
                    onSelectFix: { [weak self] choice in
                        self?.onSelectHoursFix?(choice)
                    }
                )
            }
            let rh = refCard.measuredHeight(forWidth: contentW)
            y += Self.previewGap
            refCard.frame = CGRect(x: padX, y: y, width: contentW, height: rh)
            for (choice, btn) in refCard.fixButtonsByChoice {
                hoursFixButtonsByChoice[choice] = btn
            }
            refusalCard = refCard
            y += rh
        }

        if let title = pv.askAgainTitle {
            let card = rows.view("ask again") {
                ReviewSuggestedSizeView(text: pv.askAgainText ?? "", buttonTitle: title, theme: theme, onUseSize: { [weak self] in self?.onAskPreviewAgain?() })
            }
            y += Self.previewGap
            let height = KeelControlSize.small.height + 12
            card.frame = CGRect(x: padX, y: y, width: contentW, height: height)
            y += height
        }

        if let title = pv.enterPriceTitle {
            let card = rows.view("enter price") {
                ReviewSuggestedSizeView(text: pv.enterPriceText ?? "", buttonTitle: title, theme: theme, onUseSize: { [weak self] in self?.onEnterPrice?() })
            }
            y += Self.previewGap
            let height = KeelControlSize.small.height + 12
            card.frame = CGRect(x: padX, y: y, width: contentW, height: height)
            y += height
        }

        // 9. Suggested size card
        if let sugText = pv.suggestionText, !sugText.isEmpty {
            let sugCard = rows.view("size \(sugText)") {
                ReviewSuggestedSizeView(
                    text: sugText,
                    buttonTitle: pv.useSuggestionTitle,
                    theme: theme,
                    onUseSize: { [weak self] in
                        self?.onUseSuggestedSize?()
                    }
                )
            }
            sugCard.isButtonEnabled = pv.isSuggestionEnabled
            y += Self.previewGap
            let height = KeelControlSize.small.height + 12
            sugCard.frame = CGRect(x: padX, y: y, width: contentW, height: height)
            y += height
        }
        y += Self.blockGap

        // 10. `W1`–`W10` Warning Cards (interactive `mustTick` checkboxes + informational warnings)
        if !review.warnings.isEmpty {
            for warn in review.warnings {
                let card = rows.view("warning \(warn.id)") {
                    ReviewWarningCardView(
                        row: warn,
                        theme: theme,
                        onToggle: { [weak self] wid in
                            self?.onToggleWarning?(wid)
                        }
                    )
                }
                card.set(\.row, warn)
                let wh = card.measuredHeight(forWidth: contentW)
                let nextFrame = CGRect(x: padX, y: y, width: contentW, height: wh)
                if card.frame != nextFrame { card.frame = nextFrame }
                warningCardsById[warn.id] = card
                y += wh + 4
            }
        }

        let minH = max(100, bounds.height)
        let nextDocFrame = CGRect(x: 0, y: 0, width: totalW, height: max(minH, y + (review.warnings.isEmpty ? 0 : 8)))
        if documentView.frame != nextDocFrame { documentView.frame = nextDocFrame }
        needsLayout = true
        needsDisplay = true
    }

    override public func layout() {
        super.layout()
        scrollView.frame = bounds
        // The scroll bar takes a part of the width where macOS always shows it, and a narrower text is longer.
        for _ in 0..<2 {
            scrollView.tile()
            if scrollView.contentSize.width != filledWidth { refill() }
        }
        // What IBKR refused must be read, also in a sheet that is too low for the whole review.
        if refusalCard !== shownRefusalCard {
            shownRefusalCard = refusalCard
            if let refusalCard { documentView.scrollToVisible(refusalCard.frame) }
        }
    }
}

// MARK: - Internal Review Section Subviews

/// A part of the review that is drawn: VoiceOver finds its lines one below the other, in the words of `OrderReviewSpeech`.
@MainActor
class ReviewSpokenView: KeelFlippedView {
    private var spokenLines: [String] = []
    private var spokenTop: CGFloat = 0

    /// `top` is the height of the head above the lines; its words are said with each line.
    func speaks(_ lines: [String], below top: CGFloat = 0) {
        spokenLines = lines.filter { !$0.isEmpty }
        spokenTop = top
    }

    override func accessibilityChildren() -> [Any]? {
        let height = max(1, (bounds.height - spokenTop) / CGFloat(max(1, spokenLines.count)))
        let lines = spokenLines.enumerated().map { index, line in
            PageAccessibilityElement.make(
                label: line,
                rect: CGRect(x: 0, y: spokenTop + CGFloat(index) * height, width: bounds.width, height: height),
                in: self
            )
        }
        return lines + (super.accessibilityChildren() ?? [])
    }
}

@MainActor
private final class ReviewWrappedTextView: ReviewSpokenView, KeelThemeable {
    let text: String
    let style: KeelTextStyle
    let emphasized: Bool
    let color: NSColor
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, style: KeelTextStyle, emphasized: Bool, color: NSColor, theme: KeelTheme) {
        self.text = text
        self.style = style
        self.emphasized = emphasized
        self.color = color
        self.theme = theme
        super.init(frame: .zero)
        speaks([text])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(
            style: style,
            color: color,
            emphasized: emphasized,
            lineBreakMode: .byWordWrapping
        )
        let box = (Localizer.nonBreakingClock(text) as NSString).boundingRect(
            with: CGSize(width: max(40, width), height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(style.lineHeight, ceil(box.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawWrapped(
            Localizer.nonBreakingClock(text),
            in: bounds,
            style: style,
            color: color,
            emphasized: emphasized,
            alignment: .left
        )
    }
}

@MainActor
private final class ReviewTypeDetailsWellView: ReviewSpokenView, KeelThemeable {
    let rows: [OrderReviewRow]
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(rows: [OrderReviewRow], theme: KeelTheme) {
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let valW = max(80, width - 24 - 106)
        let attrs = KeelTypography.attributes(style: .body, color: theme.text, lineBreakMode: .byWordWrapping)
        var total: CGFloat = 16
        for (idx, row) in rows.enumerated() {
            if idx > 0 { total += 4 }
            let box = (Localizer.nonBreakingClock(row.value) as NSString).boundingRect(
                with: CGSize(width: valW, height: 200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            total += max(16, ceil(box.height))
        }
        return total
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let labelW: CGFloat = 96
        let valW = max(60, bounds.width - 24 - labelW - 10)
        var y: CGFloat = 8

        for row in rows {
            let labelX: CGFloat = 12
            let valX: CGFloat = 12 + labelW + 10
            KeelTypography.drawSingleLine(
                row.label,
                in: CGRect(x: labelX, y: y, width: labelW, height: 16),
                font: KeelTypography.font(.body),
                color: theme.muted,
                alignment: .left
            )
            let usedH = KeelTypography.drawWrapped(
                Localizer.nonBreakingClock(row.value),
                in: CGRect(x: valX, y: y, width: valW, height: 120),
                style: .body,
                color: theme.text,
                alignment: .left
            )
            y += max(16, usedH) + 4
        }
    }
}

@MainActor
private final class ReviewChangesWellView: ReviewSpokenView, KeelThemeable {
    let beforeTitle: String
    let afterTitle: String
    let rows: [OrderChangeRow]
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(beforeTitle: String, afterTitle: String, rows: [OrderChangeRow], theme: KeelTheme) {
        self.beforeTitle = beforeTitle
        self.afterTitle = afterTitle
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        8 + 20 + CGFloat(rows.count) * 24
    }

    private static func isFigureValue(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return false }
        return first.isNumber || first == "$" || first == "+" || first == "-" || first == "\u{2212}"
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let inner = bounds.insetBy(dx: 10, dy: 4)
        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let beforeFig = KeelTypography.figures(ofSize: 13, weight: .regular)
        let afterFig = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let beforeWord = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let afterWord = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)

        let neededBefore = max(
            KeelTypography.measureSingleLine(beforeTitle, font: headFont).width,
            rows.map { KeelTypography.measureSingleLine($0.before, font: Self.isFigureValue($0.before) ? beforeFig : beforeWord).width }.max() ?? 0
        ).rounded(.up)
        let neededAfter = max(
            KeelTypography.measureSingleLine(afterTitle, font: headFont).width,
            rows.map { KeelTypography.measureSingleLine($0.after, font: Self.isFigureValue($0.after) ? afterFig : afterWord).width }.max() ?? 0
        ).rounded(.up)
        let colBefore = max(100, neededBefore + 4)
        let colAfter = max(100, neededAfter + 4)
        let labelW = max(40, inner.width - colBefore - colAfter - 16)

        KeelTypography.drawSingleLine(
            beforeTitle,
            in: CGRect(x: inner.minX + labelW + 8, y: inner.minY, width: colBefore, height: 20),
            font: headFont,
            color: theme.muted,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            afterTitle,
            in: CGRect(x: inner.maxX - colAfter, y: inner.minY, width: colAfter, height: 20),
            font: headFont,
            color: theme.muted,
            alignment: .right
        )

        var y = inner.minY + 20
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)

        for row in rows {
            KeelTypography.drawSingleLine(
                row.label,
                in: CGRect(x: inner.minX, y: y, width: labelW, height: 24),
                font: labelFont,
                color: theme.text,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                row.before,
                in: CGRect(x: inner.minX + labelW + 8, y: y, width: colBefore, height: 24),
                font: Self.isFigureValue(row.before) ? beforeFig : beforeWord,
                color: theme.muted,
                alignment: .right
            )
            KeelTypography.drawSingleLine(
                row.after,
                in: CGRect(x: inner.maxX - colAfter, y: y, width: colAfter, height: 24),
                font: Self.isFigureValue(row.after) ? afterFig : afterWord,
                color: theme.text,
                alignment: .right
            )
            y += 24
        }
    }
}

@MainActor
final class ReviewComboLegsWellView: ReviewSpokenView, KeelThemeable {
    let legs: [OrderReviewLeg]
    let figures: [OrderReviewRow]
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(legs: [OrderReviewLeg], figures: [OrderReviewRow], theme: KeelTheme) {
        self.legs = legs
        self.figures = figures
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        8 + CGFloat(legs.count) * 26 + (figures.isEmpty ? 0 : 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let inner = bounds.insetBy(dx: 10, dy: 4)
        var y = inner.minY
        let numFont = KeelTypography.figures(ofSize: 13, weight: .regular)
        let bodyFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let qtyW = max(42, (legs.map { KeelTypography.measureSingleLine($0.quantityText, font: numFont).width }.max() ?? 0).rounded(.up) + 2)
        let priceW = max(76, (legs.map { KeelTypography.measureSingleLine($0.priceText, font: numFont).width }.max() ?? 0).rounded(.up) + 2)
        let sideW: CGFloat = 44

        for leg in legs {
            let sideColor = leg.isHeld ? theme.muted : (leg.side == .buy) ? theme.rise : theme.fall
            KeelTypography.drawSingleLine(
                leg.sideText,
                in: CGRect(x: inner.minX, y: y, width: sideW, height: 26),
                font: bodyFont,
                color: sideColor,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                leg.quantityText,
                in: CGRect(x: inner.minX + sideW + 4, y: y, width: qtyW, height: 26),
                font: numFont,
                color: theme.text,
                alignment: .right
            )
            let instX = inner.minX + sideW + 4 + qtyW + 8
            KeelTypography.drawSingleLine(
                leg.instrumentText,
                in: CGRect(x: instX, y: y, width: max(40, inner.maxX - priceW - 8 - instX), height: 26),
                font: bodyFont,
                color: theme.text,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                leg.priceText,
                in: CGRect(x: inner.maxX - priceW, y: y, width: priceW, height: 26),
                font: numFont,
                color: theme.text,
                alignment: .right
            )
            y += 26
        }

        if !figures.isEmpty {
            theme.separator.setFill()
            CGRect(x: inner.minX, y: y + 2, width: inner.width, height: 0.5).fill()
            y += 2

            var trailX = inner.maxX
            let valFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
            let lblFont = KeelTypography.font(.callout, emphasized: false, tabularDigits: false)
            for fig in figures.dropFirst().reversed() {
                let vw = ceil(KeelTypography.measureSingleLine(fig.value, font: valFont).width) + 2
                let lw = ceil(KeelTypography.measureSingleLine(fig.label, font: lblFont).width) + 2
                let valColor = (fig.id == "loss") ? theme.fall : ((fig.id == "gain") ? theme.rise : theme.text)

                trailX -= vw
                KeelTypography.drawSingleLine(
                    fig.value,
                    in: CGRect(x: trailX, y: y, width: vw, height: 26),
                    font: valFont,
                    color: valColor,
                    alignment: .right
                )
                trailX -= (lw + 6)
                KeelTypography.drawSingleLine(
                    fig.label,
                    in: CGRect(x: trailX, y: y, width: lw, height: 26),
                    font: lblFont,
                    color: theme.muted,
                    alignment: .right
                )
                trailX -= 12
            }

            if let net = figures.first {
                let netLblFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
                let netValFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
                let nlW = ceil(KeelTypography.measureSingleLine(net.label, font: netLblFont).width) + 1
                let maxLeadW = max(40, trailX - inner.minX)
                KeelTypography.drawSingleLine(
                    net.label,
                    in: CGRect(x: inner.minX, y: y, width: min(nlW, maxLeadW), height: 26),
                    font: netLblFont,
                    color: theme.text,
                    alignment: .left
                )
                let valX = inner.minX + nlW + 5
                KeelTypography.drawSingleLine(
                    net.value,
                    in: CGRect(x: valX, y: y, width: max(0, trailX - valX), height: 26),
                    font: netValFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}

@MainActor
private final class ReviewExerciseWellView: ReviewSpokenView, KeelThemeable {
    let rows: [OrderReviewRow]
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(rows: [OrderReviewRow], theme: KeelTheme) {
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The first line says that it is an instruction, small and grey; the next what it does.
    private func texts(_ row: OrderReviewRow) -> [(text: String, style: KeelTextStyle, color: NSColor)] {
        row.value.split(separator: "\n").enumerated().map { index, line in
            (String(line), index == 0 ? .callout : .body, index == 0 ? theme.muted : theme.text)
        }
    }

    private func height(of text: String, style: KeelTextStyle, width: CGFloat) -> CGFloat {
        let attributes = KeelTypography.attributes(style: style, color: theme.text, lineBreakMode: .byWordWrapping)
        return ceil((Localizer.nonBreakingClock(text) as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes
        ).height)
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let innerW = max(60, width - 20)
        return 16 + rows.reduce(0) { sum, row in
            sum + 16 + texts(row).reduce(0) { $0 + 3 + height(of: $1.text, style: $1.style, width: innerW) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let inner = bounds.insetBy(dx: 10, dy: 8)
        var y = inner.minY
        for row in rows {
            KeelTypography.drawSingleLine(
                row.label,
                in: CGRect(x: inner.minX, y: y, width: inner.width, height: 16),
                font: KeelTypography.font(.body, emphasized: true),
                color: theme.text,
                alignment: .left
            )
            y += 16
            for line in texts(row) {
                let h = height(of: line.text, style: line.style, width: inner.width)
                KeelTypography.drawWrapped(
                    Localizer.nonBreakingClock(line.text), in: CGRect(x: inner.minX, y: y + 3, width: inner.width, height: h),
                    style: line.style, color: line.color, alignment: .left
                )
                y += 3 + h
            }
        }
    }
}

@MainActor
private final class ReviewMarginTableView: ReviewSpokenView, KeelThemeable {
    let headers: [String]
    let rows: [OrderReviewMarginRow]
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(headers: [String], rows: [OrderReviewMarginRow], theme: KeelTheme) {
        self.headers = headers
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        (headers.isEmpty ? 0 : 20) + CGFloat(rows.count) * 24
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        // As wide as the Menlo figures need: those of a large order have nine digits.
        func column(_ least: CGFloat, _ index: Int, _ font: NSFont, _ value: (OrderReviewMarginRow) -> String) -> CGFloat {
            let title = headers.indices.contains(index)
                ? KeelTypography.measureSingleLine(headers[index], font: KeelTypography.font(.body, emphasized: false, tabularDigits: false)).width : 0
            return max(least, title, rows.map { KeelTypography.measureSingleLine(value($0), font: font).width }.max() ?? 0).rounded(.up) + 2
        }
        let regFont = KeelTypography.figures(ofSize: 13, weight: .regular)
        let boldFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let colBefore = column(106, 0, regFont, \.before)
        let colChange = column(98, 1, regFont, \.change)
        let colAfter = column(106, 2, boldFont, \.after)
        let gap: CGFloat = 8
        let afterX = w - colAfter
        let changeX = afterX - gap - colChange
        let beforeX = changeX - gap - colBefore
        let labelW = max(60, beforeX - gap)

        var y: CGFloat = 0
        if headers.count == 3 {
            let hFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
            KeelTypography.drawSingleLine(headers[0], in: CGRect(x: beforeX, y: y, width: colBefore, height: 20), font: hFont, color: theme.muted, alignment: .right)
            KeelTypography.drawSingleLine(headers[1], in: CGRect(x: changeX, y: y, width: colChange, height: 20), font: hFont, color: theme.muted, alignment: .right)
            KeelTypography.drawSingleLine(headers[2], in: CGRect(x: afterX, y: y, width: colAfter, height: 20), font: hFont, color: theme.muted, alignment: .right)
            y += 20
        }

        let lblFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)

        for row in rows {
            KeelTypography.drawSingleLine(row.label, in: CGRect(x: 0, y: y, width: labelW, height: 24), font: lblFont, color: theme.text, alignment: .left)
            KeelTypography.drawSingleLine(row.before, in: CGRect(x: beforeX, y: y, width: colBefore, height: 24), font: regFont, color: theme.muted, alignment: .right)
            KeelTypography.drawSingleLine(row.change, in: CGRect(x: changeX, y: y, width: colChange, height: 24), font: regFont, color: theme.text, alignment: .right)
            KeelTypography.drawSingleLine(row.after, in: CGRect(x: afterX, y: y, width: colAfter, height: 24), font: boldFont, color: theme.text, alignment: .right)
            y += 24
        }
    }
}

@MainActor
private final class ReviewKeyValueRowView: ReviewSpokenView, KeelThemeable {
    let label: String
    let value: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(label: String, value: String, theme: KeelTheme) {
        self.label = label
        self.value = value
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let valFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let valW = ceil(KeelTypography.measureSingleLine(value, font: valFont).width) + 2
        let lblW = max(0, bounds.width - valW - 8)
        KeelTypography.drawSingleLine(
            label,
            in: CGRect(x: bounds.minX, y: bounds.minY, width: lblW, height: bounds.height),
            font: KeelTypography.font(.body, emphasized: false, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            value,
            in: CGRect(x: bounds.maxX - valW, y: bounds.minY, width: valW, height: bounds.height),
            font: valFont,
            color: theme.text,
            alignment: .right
        )
    }
}

@MainActor
private final class ReviewRefusalCardView: KeelFlippedView, KeelThemeable {
    let refusalText: String
    let fixes: [OrderReviewFix]
    let cannotSendText: String?
    var theme: KeelTheme {
        didSet {
            for btn in fixButtons { btn.theme = theme }
            needsDisplay = true
        }
    }

    private(set) var fixButtons: [KeelButton] = []
    private(set) var fixButtonsByChoice: [TradingHoursChoice: KeelButton] = [:]

    init(
        refusalText: String,
        fixes: [OrderReviewFix],
        cannotSendText: String?,
        theme: KeelTheme,
        onSelectFix: @escaping (TradingHoursChoice) -> Void
    ) {
        self.refusalText = refusalText
        self.fixes = fixes
        self.cannotSendText = cannotSendText
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(fixes.isEmpty ? .staticText : .group)
        setAccessibilityLabel([refusalText, cannotSendText].compactMap(\.self).joined(separator: " "))

        for fix in fixes {
            let choice = fix.id
            let btn = KeelButton(
                title: fix.title,
                role: .standard,
                size: .medium,
                theme: theme,
                onAction: { onSelectFix(choice) }
            )
            addSubview(btn)
            fixButtons.append(btn)
            fixButtonsByChoice[choice] = btn
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let innerW = max(60, width - 20)
        let attrs = KeelTypography.attributes(style: .body, color: theme.danger, lineBreakMode: .byWordWrapping)
        let box = (refusalText as NSString).boundingRect(
            with: CGSize(width: innerW, height: 240),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        var h = 8 + max(17, ceil(box.height)) + 8
        if !fixButtons.isEmpty {
            h += KeelControlSize.medium.height + 8
        }
        return h + cannotSendHeight(forWidth: width)
    }

    /// The sentence under the buttons, on as many lines as it needs.
    private func cannotSendHeight(forWidth width: CGFloat) -> CGFloat {
        guard let cannotSendText, !cannotSendText.isEmpty else { return 0 }
        let box = (cannotSendText as NSString).boundingRect(
            with: CGSize(width: max(60, width - 20), height: 240),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .callout, color: theme.muted, lineBreakMode: .byWordWrapping)
        )
        return max(16, ceil(box.height)) + 2
    }

    override func layout() {
        super.layout()
        guard !fixButtons.isEmpty else { return }
        let btnY = bounds.height - 8 - KeelControlSize.medium.height - cannotSendHeight(forWidth: bounds.width)
        var cursorX: CGFloat = 10
        for btn in fixButtons {
            let bw = btn.intrinsicContentSize.width
            btn.frame = CGRect(x: cursorX, y: btnY, width: bw, height: KeelControlSize.medium.height)
            cursorX += bw + 6
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.dangerSoft)
        let innerW = max(40, bounds.width - 20)

        KeelTypography.drawWrapped(
            refusalText,
            in: CGRect(x: 10, y: 8, width: innerW, height: max(20, bounds.height - 16)),
            style: .body,
            color: theme.danger,
            alignment: .left
        )

        if let cannotSendText, !cannotSendText.isEmpty {
            let height = cannotSendHeight(forWidth: bounds.width)
            KeelTypography.drawWrapped(
                cannotSendText,
                in: CGRect(x: 10, y: bounds.height - 6 - height, width: innerW, height: height),
                style: .callout,
                color: theme.muted,
                alignment: .left
            )
        }
    }
}

@MainActor
private final class ReviewSuggestedSizeView: ReviewSpokenView, KeelThemeable {
    let text: String
    var theme: KeelTheme {
        didSet {
            useButton?.theme = theme
            needsDisplay = true
        }
    }

    private var useButton: KeelButton?
    var isButtonEnabled = true {
        didSet { if useButton?.isEnabled != isButtonEnabled { useButton?.isEnabled = isButtonEnabled } }
    }

    init(
        text: String,
        buttonTitle: String?,
        theme: KeelTheme,
        onUseSize: @escaping () -> Void
    ) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
        speaks([text])

        if let buttonTitle, !buttonTitle.isEmpty {
            let btn = KeelButton(
                title: buttonTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: onUseSize
            )
            addSubview(btn)
            useButton = btn
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        guard let useButton else { return }
        let bs = useButton.intrinsicContentSize
        let x = max(10, bounds.width - 10 - bs.width)
        useButton.frame = CGRect(x: x, y: (bounds.height - bs.height) * 0.5, width: bs.width, height: bs.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let btnW = useButton?.frame.width ?? 0
        let textX: CGFloat = 10
        let textW = max(0, bounds.width - 20 - (btnW > 0 ? btnW + 8 : 0))
        KeelTypography.drawSingleLine(
            text,
            in: CGRect(x: textX, y: 0, width: textW, height: bounds.height),
            font: KeelTypography.font(.body),
            color: theme.text,
            alignment: .left
        )
    }
}

@MainActor
private final class ReviewWarningCardView: KeelFlippedView, KeelThemeable {
    var row: OrderReviewWarningRow { didSet { showRow() } }
    var theme: KeelTheme { didSet { needsDisplay = true } }
    let onToggle: (String) -> Void

    init(
        row: OrderReviewWarningRow,
        theme: KeelTheme,
        onToggle: @escaping (String) -> Void
    ) {
        self.row = row
        self.theme = theme
        self.onToggle = onToggle
        super.init(frame: .zero)
        setAccessibilityElement(true)
        showRow()
    }

    private func showRow() {
        needsDisplay = true
        setAccessibilityRole(row.mustTick ? .checkBox : .staticText)
        setAccessibilityLabel(row.text)
        if row.mustTick {
            setAccessibilityValue(row.isTicked ? 1 : 0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { row.mustTick && !isBeingClicked }

    /// The sentence stands 8 after the tick box, or after the smaller sign.
    private var textInset: CGFloat { row.mustTick ? 34 : 31 }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let textW = max(60, width - 10 - textInset)
        let attrs = KeelTypography.attributes(style: .body, color: theme.text, lineBreakMode: .byWordWrapping)
        let box = (Localizer.nonBreakingClock(row.text) as NSString).boundingRect(
            with: CGSize(width: textW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(30, ceil(box.height) + 12)
    }

    override func mouseDown(with event: NSEvent) {
        guard row.mustTick else { return }
        onToggle(row.id)
    }

    override func keyDown(with event: NSEvent) {
        if row.mustTick && event.keyCode == 49 {
            onToggle(row.id)
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard row.mustTick else { return false }
        onToggle(row.id)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isHot = (row.mustTick && !row.isTicked)
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: isHot ? theme.warningSoft : theme.sunk)
        if isHot {
            KeelDrawing.strokeRoundedRect(bounds, radius: 6, lineWidth: 1.0, color: theme.warningFill)
        }

        let leadX: CGFloat = 10

        if row.mustTick {
            let boxRect = CGRect(x: leadX, y: 6, width: 16, height: 16)
            KeelDrawing.drawGlassTickBox(
                in: boxRect,
                state: row.isTicked ? .on : .off,
                isEnabled: true,
                theme: theme
            )
            if window?.firstResponder === self {
                KeelDrawing.drawFocusRing(boxRect, radius: 5, color: theme.focusRing)
            }
        } else {
            let iconRect = CGRect(x: 10, y: 7.5, width: 13, height: 13)
            KeelDrawing.drawSymbol(
                named: "exclamationmark.triangle",
                in: iconRect,
                pointSize: 12,
                color: theme.text
            )
        }

        let textX = textInset
        let textW = max(40, bounds.width - 10 - textInset)
        KeelTypography.drawWrapped(
            Localizer.nonBreakingClock(row.text),
            in: CGRect(x: textX, y: 6, width: textW, height: max(16, bounds.height - 12)),
            style: .body,
            color: theme.text,
            alignment: .left
        )
    }
}
