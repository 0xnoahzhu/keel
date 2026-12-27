import AppKit
import KeelCore
import KeelUI

/// Renders the `Book` (`Depth` 8-level-a-side ladder + `Time and Sales` 15-print tape) and `News` (6 headlines + source caption)
/// tabs inside the fixed `336 pt` Peek body for Kinds 1 and 3 (`booknews.html`, `panel.css` lines 225–261, `PANEL.md` §W.7).
@MainActor
public final class PeekBookAndNewsView: KeelFlippedView, KeelThemeable {
    public enum Mode: Sendable, Hashable {
        case book
        case news
    }

    public var mode: Mode {
        didSet {
            syncModeVisibility()
            needsDisplay = true
        }
    }

    public var bookTab: PeekBookTabViewModel? {
        didSet { needsDisplay = true }
    }

    public var newsItems: [PeekNewsItemViewModel] {
        didSet {
            newsDocumentView.items = newsItems
            updateNewsDocumentSize()
        }
    }

    public var newsSourceCaption: String? {
        didSet {
            newsDocumentView.sourceCaption = newsSourceCaption
            updateNewsDocumentSize()
        }
    }

    public var localizer: Localizer {
        didSet {
            newsDocumentView.localizer = localizer
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            newsDocumentView.theme = theme
            needsDisplay = true
        }
    }

    public var onBackgroundInteraction: (() -> Void)? {
        didSet {
            newsDocumentView.onBackgroundInteraction = onBackgroundInteraction
        }
    }

    private let newsScrollView = KeelScrollView()
    private let newsDocumentView: PeekNewsDocumentView

    public init(
        mode: Mode = .book,
        bookTab: PeekBookTabViewModel? = nil,
        newsItems: [PeekNewsItemViewModel] = [],
        newsSourceCaption: String? = nil,
        localizer: Localizer,
        theme: KeelTheme = .default
    ) {
        self.mode = mode
        self.bookTab = bookTab
        self.newsItems = newsItems
        self.newsSourceCaption = newsSourceCaption
        self.localizer = localizer
        self.theme = theme
        self.newsDocumentView = PeekNewsDocumentView(
            items: newsItems,
            sourceCaption: newsSourceCaption,
            localizer: localizer,
            theme: theme
        )
        super.init(frame: .zero)

        newsScrollView.drawsBackground = false
        newsScrollView.borderType = .noBorder
        newsScrollView.hasVerticalScroller = true
        newsScrollView.autohidesScrollers = true
        newsScrollView.hasHorizontalScroller = false
        newsScrollView.documentView = newsDocumentView
        addSubview(newsScrollView)

        syncModeVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func syncModeVisibility() {
        newsScrollView.isHidden = (mode != .news)
    }

    private func updateNewsDocumentSize() {
        newsScrollView.fitDocument { width in
            newsDocumentView.recomputeLayout(forWidth: max(200.0, width))
            return newsDocumentView.measuredHeight
        }
    }

    override public func layout() {
        super.layout()
        newsScrollView.frame = bounds
        updateNewsDocumentSize()
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    override public func accessibilityChildren() -> [Any]? {
        guard mode == .book, let book = bookTab else { return super.accessibilityChildren() }
        let inset = CGFloat(PeekPanelMetrics.contentInsetX)
        let ladder = CGRect(x: inset, y: 0, width: 230, height: 22)
        let tape = CGRect(x: ladder.maxX + 16, y: 0, width: max(100, bounds.width - 2 * inset - 246), height: 22)
        func lines(_ texts: [(String, String)], below top: CGFloat, height: CGFloat, in column: CGRect) -> [PeekSpokenPart] {
            texts.enumerated().map { index, text in
                .text(text.0, text.1, rect: CGRect(x: column.minX, y: top + CGFloat(index) * height, width: column.width, height: height))
            }
        }
        func levels(_ rows: ArraySlice<PeekBookLevelRowViewModel>, _ side: String) -> [(String, String)] {
            rows.map { ("\(localizer.string(side)) \($0.priceText)", PeekSpokenPart.joined($0.sizeText, $0.venue)) }
        }
        var parts: [PeekSpokenPart] = [.text(localizer.string("peek.book.depthTitle"), PeekSpokenPart.joined(book.sourceCaption, book.note), rect: ladder)]
        if !book.isLiveOnlyReplayPlaceholder {
            let asks = book.asks.prefix(8)
            // Below a note the ladder begins lower; the names and their order are the same.
            parts += lines(levels(asks, "peek.fact.w.ask"), below: 40, height: 17, in: ladder)
            let spreadTop = 40 + CGFloat(asks.count) * 17
            parts.append(.text(book.spreadSummary, rect: CGRect(x: ladder.minX, y: spreadTop, width: ladder.width, height: 22)))
            parts += lines(levels(book.bids.prefix(8), "peek.fact.w.bid"), below: spreadTop + 22, height: 17, in: ladder)
        }
        parts.append(.text(
            localizer.string("peek.book.timeAndSalesTitle"),
            PeekSpokenPart.joined(localizer.string("peek.book.newestFirst"), book.prints.isEmpty ? book.printsNote : nil),
            rect: tape
        ))
        let prints = book.isLiveOnlyReplayPlaceholder ? [] : book.prints.prefix(15).map {
            $0.gapText.map { ($0, localizer.string("tradeDetail.tapeGap.help")) }
                ?? ("\($0.timeText) \($0.priceText)", PeekSpokenPart.joined($0.sizeText, $0.venue, $0.sideAtText))
        }
        parts += lines(prints, below: 40, height: 19, in: tape)
        return parts.compactMap { $0.element(in: self) }
    }

    // MARK: - Book Tab Drawing (`peek-symbol-book-dark.png`)

    override public func draw(_ dirtyRect: NSRect) {
        guard mode == .book, let book = bookTab else { return }

        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let totalW = max(240.0, bounds.width - insetX * 2.0)
        let ladderW: CGFloat = 230.0
        let gap: CGFloat = 16.0
        let tapeX = insetX + ladderW + gap
        let tapeW = max(100.0, totalW - ladderW - gap)

        drawDepthLadder(book, minX: insetX, width: ladderW)
        drawTimeAndSales(book, minX: tapeX, width: tapeW)
    }

    private func drawDepthLadder(_ book: PeekBookTabViewModel, minX: CGFloat, width: CGFloat) {
        let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let subFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let colFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let venueFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let numFont = KeelTypography.figures(ofSize: 12, weight: .regular)

        // 1. Heading (`height = 22 pt`): `Depth` + `Best 8 of 10 a side` / `Live only`
        let srcW = KeelTypography.measureSingleLine(book.sourceCaption, font: subFont).width + 2.0
        KeelTypography.drawSingleLine(
            localizer.string("peek.book.depthTitle"),
            in: CGRect(x: minX, y: 0, width: max(40.0, width - srcW - 6.0), height: 15.0),
            font: titleFont,
            color: theme.text
        )
        KeelTypography.drawSingleLine(
            book.sourceCaption,
            in: CGRect(x: minX + width - srcW, y: 0, width: srcW, height: 15.0),
            font: subFont,
            color: theme.muted,
            alignment: .right
        )

        var cursorY: CGFloat = 22.0
        if let note = book.note, !note.isEmpty {
            let usedH = KeelTypography.drawWrapped(
                note,
                in: CGRect(x: minX, y: cursorY + 8.0, width: width, height: 120.0),
                style: .callout,
                color: theme.muted
            )
            cursorY += usedH + 16.0
        }

        guard !book.isLiveOnlyReplayPlaceholder else { return }

        // 2. Column heads (`Venue 52 | Price flex | Size 74`, widened for Menlo figures in 230 pt)
        let venueW: CGFloat = 52.0
        let sizeW: CGFloat = 74.0
        let priceW = max(36.0, width - venueW - sizeW)

        KeelTypography.drawSingleLine(
            localizer.string("peek.book.colVenue"),
            in: CGRect(x: minX + 6.0, y: cursorY, width: venueW - 6.0, height: 18.0),
            font: colFont,
            color: theme.muted
        )
        KeelTypography.drawSingleLine(
            localizer.string("peek.book.colPrice"),
            in: CGRect(x: minX + venueW, y: cursorY, width: priceW, height: 18.0),
            font: colFont,
            color: theme.muted,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            localizer.string("peek.book.colSize"),
            in: CGRect(x: minX + venueW + priceW, y: cursorY, width: sizeW - 6.0, height: 18.0),
            font: colFont,
            color: theme.muted,
            alignment: .right
        )
        let headSep = NSBezierPath()
        headSep.lineWidth = 1.0
        headSep.move(to: CGPoint(x: minX, y: cursorY + 17.5))
        headSep.line(to: CGPoint(x: minX + width, y: cursorY + 17.5))
        theme.separator.setStroke()
        headSep.stroke()
        cursorY += 18.0

        // 3. 8 Asks (`17 pt` each, right-anchored soft fall bar)
        let askBarFill = theme.fallFill.withAlphaComponent(0.16)
        for ask in book.asks.prefix(8) {
            drawBookLevelRow(
                ask,
                y: cursorY,
                minX: minX,
                width: width,
                venueW: venueW,
                priceW: priceW,
                sizeW: sizeW,
                barColor: askBarFill,
                venueFont: venueFont,
                numFont: numFont
            )
            cursorY += 17.0
        }

        // 4. Spread divider (`height = 22 pt`, `─── Spread 0.01 · mid 217.785 ───`)
        if !book.spreadSummary.isEmpty {
            let spreadFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
            let sw = min(width - 20.0, KeelTypography.measureSingleLine(book.spreadSummary, font: spreadFont).width + 4.0)
            let sx = minX + (width - sw) * 0.5
            let midY = cursorY + 11.0

            let rules = NSBezierPath()
            rules.lineWidth = 1.0
            if sx - 8.0 > minX {
                rules.move(to: CGPoint(x: minX, y: midY))
                rules.line(to: CGPoint(x: sx - 8.0, y: midY))
            }
            if sx + sw + 8.0 < minX + width {
                rules.move(to: CGPoint(x: sx + sw + 8.0, y: midY))
                rules.line(to: CGPoint(x: minX + width, y: midY))
            }
            theme.separator.setStroke()
            rules.stroke()

            KeelTypography.drawSingleLine(
                book.spreadSummary,
                in: CGRect(x: sx, y: cursorY, width: sw, height: 22.0),
                font: spreadFont,
                color: theme.muted,
                alignment: .center
            )
        }
        cursorY += 22.0

        // 5. 8 Bids (`17 pt` each, right-anchored soft rise bar)
        let bidBarFill = theme.riseFill.withAlphaComponent(0.16)
        for bid in book.bids.prefix(8) {
            drawBookLevelRow(
                bid,
                y: cursorY,
                minX: minX,
                width: width,
                venueW: venueW,
                priceW: priceW,
                sizeW: sizeW,
                barColor: bidBarFill,
                venueFont: venueFont,
                numFont: numFont
            )
            cursorY += 17.0
        }
    }

    private func drawBookLevelRow(
        _ row: PeekBookLevelRowViewModel,
        y: CGFloat,
        minX: CGFloat,
        width: CGFloat,
        venueW: CGFloat,
        priceW: CGFloat,
        sizeW: CGFloat,
        barColor: NSColor,
        venueFont: NSFont,
        numFont: NSFont
    ) {
        let pct = min(100, max(0, row.barWidthPercent))
        if pct > 0 {
            let barW = width * (CGFloat(pct) / 100.0)
            let barRect = CGRect(x: minX + width - barW, y: y + 1.0, width: barW, height: 15.0)
            KeelDrawing.fillRoundedRect(barRect, radius: 4.0, color: barColor)
        }
        KeelTypography.drawSingleLine(
            row.venue,
            in: CGRect(x: minX + 6.0, y: y, width: venueW - 6.0, height: 17.0),
            font: venueFont,
            color: theme.muted
        )
        KeelTypography.drawSingleLine(
            row.priceText,
            in: CGRect(x: minX + venueW, y: y, width: priceW, height: 17.0),
            font: numFont,
            color: theme.text,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            row.sizeText,
            in: CGRect(x: minX + venueW + priceW, y: y, width: sizeW - 6.0, height: 17.0),
            font: numFont,
            color: theme.text,
            alignment: .right
        )
    }

    private func drawTimeAndSales(_ book: PeekBookTabViewModel, minX: CGFloat, width: CGFloat) {
        let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let subFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let colFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let mutedWordFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let timeFont = KeelTypography.figures(ofSize: 11, weight: .regular)
        let numFont = KeelTypography.figures(ofSize: 12, weight: .regular)

        let newest = localizer.string("peek.book.newestFirst")
        let nw = KeelTypography.measureSingleLine(newest, font: subFont).width + 2.0
        KeelTypography.drawSingleLine(
            localizer.string("peek.book.timeAndSalesTitle"),
            in: CGRect(x: minX, y: 0, width: max(60.0, width - nw - 6.0), height: 15.0),
            font: titleFont,
            color: theme.text
        )
        KeelTypography.drawSingleLine(
            newest,
            in: CGRect(x: minX + width - nw, y: 0, width: nw, height: 15.0),
            font: subFont,
            color: theme.muted,
            alignment: .right
        )

        guard !book.isLiveOnlyReplayPlaceholder else { return }

        // Columns sized so Menlo numerals and full `NASDAQ` venue names never truncate in `282 pt` (`TIME.md` §6: wider for non-NY weekday + seconds).
        let wTime: CGFloat = localizer.clock.isNewYork ? 72.0 : 100.0
        let wPrice: CGFloat = localizer.clock.isNewYork ? 68.0 : 60.0
        let wSize: CGFloat = localizer.clock.isNewYork ? 52.0 : 44.0
        let wAt: CGFloat = 28.0
        let venuePad: CGFloat = 6.0
        let wVenue = max(46.0, width - wTime - wPrice - wSize - wAt)

        let xTime = minX
        let xPrice = xTime + wTime
        let xSize = xPrice + wPrice
        let xVenue = xSize + wSize
        let xAt = xVenue + wVenue

        var cursorY: CGFloat = 22.0
        KeelTypography.drawSingleLine(localizer.string("peek.book.colTime"), in: CGRect(x: xTime, y: cursorY, width: wTime, height: 18.0), font: colFont, color: theme.muted)
        KeelTypography.drawSingleLine(localizer.string("peek.book.colPrice"), in: CGRect(x: xPrice, y: cursorY, width: wPrice, height: 18.0), font: colFont, color: theme.muted, alignment: .right)
        KeelTypography.drawSingleLine(localizer.string("peek.book.colSize"), in: CGRect(x: xSize, y: cursorY, width: wSize, height: 18.0), font: colFont, color: theme.muted, alignment: .right)
        KeelTypography.drawSingleLine(localizer.string("peek.book.colVenue"), in: CGRect(x: xVenue + venuePad, y: cursorY, width: max(10.0, wVenue - venuePad), height: 18.0), font: colFont, color: theme.muted)
        KeelTypography.drawSingleLine(localizer.string("peek.book.colAt"), in: CGRect(x: xAt, y: cursorY, width: wAt, height: 18.0), font: colFont, color: theme.muted, alignment: .right)

        let headSep = NSBezierPath()
        headSep.lineWidth = 1.0
        headSep.move(to: CGPoint(x: minX, y: cursorY + 17.5))
        headSep.line(to: CGPoint(x: minX + width, y: cursorY + 17.5))
        theme.separator.setStroke()
        headSep.stroke()
        cursorY += 18.0

        if let note = book.printsNote, book.prints.isEmpty {
            _ = KeelTypography.drawWrapped(
                note,
                in: CGRect(x: minX, y: cursorY + 8.0, width: width, height: 120.0),
                style: .callout,
                color: theme.muted
            )
        }

        for printRow in book.prints.prefix(15) {
            if let gap = printRow.gapText {
                // A break between two prints, on a ground of its own across all columns (`A116`).
                let row = CGRect(x: minX, y: cursorY, width: width, height: 19.0)
                KeelDrawing.fillRoundedRect(row.insetBy(dx: 0, dy: 1), radius: 5, color: theme.selectedRowOverlay)
                KeelTypography.drawSingleLine(gap, in: row.insetBy(dx: 4, dy: 0), font: mutedWordFont, color: theme.muted, alignment: .center)
                cursorY += 19.0
                continue
            }
            KeelTypography.drawSingleLine(printRow.timeText, in: CGRect(x: xTime, y: cursorY, width: wTime, height: 19.0), font: timeFont, color: theme.muted)
            KeelTypography.drawSingleLine(printRow.priceText, in: CGRect(x: xPrice, y: cursorY, width: wPrice, height: 19.0), font: numFont, color: theme.text, alignment: .right)
            KeelTypography.drawSingleLine(printRow.sizeText, in: CGRect(x: xSize, y: cursorY, width: wSize, height: 19.0), font: numFont, color: theme.text, alignment: .right)
            KeelTypography.drawSingleLine(printRow.venue, in: CGRect(x: xVenue + venuePad, y: cursorY, width: max(10.0, wVenue - venuePad), height: 19.0), font: mutedWordFont, color: theme.muted)
            KeelTypography.drawSingleLine(printRow.sideAtText, in: CGRect(x: xAt, y: cursorY, width: wAt, height: 19.0), font: mutedWordFont, color: theme.muted, alignment: .right)
            cursorY += 19.0
        }
    }
}

// MARK: - News Tab Document View (`booknews.html` `.qp-news`)

@MainActor
private final class PeekNewsDocumentView: KeelFlippedView, KeelThemeable {
    struct PlacedNewsItem {
        let item: PeekNewsItemViewModel
        let frame: CGRect
        let headlineHeight: CGFloat
    }

    var items: [PeekNewsItemViewModel] {
        didSet {
            recomputeLayout(forWidth: bounds.width)
            needsDisplay = true
        }
    }

    var sourceCaption: String? {
        didSet {
            recomputeLayout(forWidth: bounds.width)
            needsDisplay = true
        }
    }

    var localizer: Localizer {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onBackgroundInteraction: (() -> Void)?
    private(set) var measuredHeight: CGFloat = 0
    private var placedItems: [PlacedNewsItem] = []

    init(
        items: [PeekNewsItemViewModel],
        sourceCaption: String?,
        localizer: Localizer,
        theme: KeelTheme
    ) {
        self.items = items
        self.sourceCaption = sourceCaption
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        recomputeLayout(forWidth: CGFloat(PeekPanelMetrics.panelWidth))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        var parts = placedItems.map {
            PeekSpokenPart.text($0.item.headline, PeekSpokenPart.joined($0.item.tagText, $0.item.metaText), rect: $0.frame)
        }
        let inset = CGFloat(PeekPanelMetrics.contentInsetX)
        let foot = placedItems.isEmpty ? sourceCaption ?? localizer.string("peek.book.emptyNews") : sourceCaption ?? ""
        parts.append(.text(foot, rect: CGRect(
            x: inset, y: (placedItems.last?.frame.maxY ?? 6) + 6, width: max(0, bounds.width - 2 * inset), height: 14
        )))
        return parts.compactMap { $0.element(in: self) }
    }

    func recomputeLayout(forWidth rawWidth: CGFloat) {
        let totalW = rawWidth > 0 ? rawWidth : CGFloat(PeekPanelMetrics.panelWidth)
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, totalW - insetX * 2.0)

        var cursorY: CGFloat = 0
        var out: [PlacedNewsItem] = []
        let headlineAttrs = KeelTypography.attributes(
            style: .body,
            color: .white,
            alignment: .left,
            lineBreakMode: .byWordWrapping
        )

        for item in items {
            let box = (item.headline as NSString).boundingRect(
                with: CGSize(width: contentW, height: 68.0),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: headlineAttrs
            )
            let hh = max(17.0, min(36.0, ceil(box.height)))
            let rowH = 7.0 + hh + 3.0 + 16.0 + 8.0
            out.append(PlacedNewsItem(
                item: item,
                frame: CGRect(x: insetX, y: cursorY, width: contentW, height: rowH),
                headlineHeight: hh
            ))
            cursorY += rowH
        }

        if let src = sourceCaption, !src.isEmpty {
            cursorY += 24.0
        } else if items.isEmpty {
            cursorY = 60.0
        }

        placedItems = out
        measuredHeight = cursorY
    }

    override func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, bounds.width - insetX * 2.0)

        if placedItems.isEmpty {
            // Whether there are none, they are on their way or IB refused them.
            _ = KeelTypography.drawWrapped(
                sourceCaption ?? localizer.string("peek.book.emptyNews"),
                in: CGRect(x: insetX, y: 12.0, width: contentW, height: 80.0),
                style: .callout,
                color: theme.muted
            )
            return
        }

        let tagFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let metaFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)

        for placed in placedItems {
            let rect = placed.frame
            theme.separator.setFill()
            CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill(using: .sourceOver)

            _ = KeelTypography.drawWrapped(
                placed.item.headline,
                in: CGRect(x: rect.minX, y: rect.minY + 7.0, width: rect.width, height: placed.headlineHeight + 2.0),
                style: .body,
                color: theme.text
            )

            let metaY = rect.minY + 7.0 + placed.headlineHeight + 3.0
            let tagW = ceil(KeelTypography.measureSingleLine(placed.item.tagText, font: tagFont).width + 12.0)
            let tagRect = CGRect(x: rect.minX, y: metaY, width: tagW, height: 16.0)
            let tagFill = placed.item.mentionsSymbol ? theme.accentSoft : theme.controlSubtleFill
            let tagFg = placed.item.mentionsSymbol ? theme.accentInk : theme.muted
            KeelDrawing.fillRoundedRect(tagRect, radius: 8.0, color: tagFill)
            KeelTypography.drawSingleLine(
                placed.item.tagText,
                in: tagRect,
                font: tagFont,
                color: tagFg,
                alignment: .center
            )

            let metaX = tagRect.maxX + 6.0
            if rect.maxX > metaX + 8.0 {
                KeelTypography.drawSingleLine(
                    placed.item.metaText,
                    in: CGRect(x: metaX, y: metaY, width: rect.maxX - metaX, height: 16.0),
                    font: metaFont,
                    color: theme.muted
                )
            }
        }

        if let src = sourceCaption, !src.isEmpty, let last = placedItems.last {
            KeelTypography.drawSingleLine(
                src,
                in: CGRect(x: insetX, y: last.frame.maxY + 6.0, width: contentW, height: 14.0),
                font: metaFont,
                color: theme.muted
            )
        }
    }
}
