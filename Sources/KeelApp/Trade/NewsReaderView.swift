import AppKit
import KeelCore
import KeelUI

/// `News` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-news-dark.png`, `trade-news-reader-dark.png`):
/// the headlines with a filter by provider, IB's bulletins below them, and the article itself in the same place.
@MainActor
public final class NewsReaderView: KeelGroundView, KeelThemeable {
    static let providerMenuId = "detail.newsProvider"
    static let headlineMenuId = "detail.news"

    public var viewModel: TradeNewsViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            applyViewModel(scrollsToTop: oldValue?.openArticle?.id != viewModel?.openArticle?.id)
        }
    }

    public var localizer: Localizer {
        didSet { applyViewModel(scrollsToTop: false) }
    }

    public var theme: KeelTheme {
        didSet {
            providerButton.theme = theme
            list.theme = theme
            backButton.theme = theme
            unreadLink.theme = theme
            replayLink.theme = theme
            articleView.theme = theme
            applyViewModel(scrollsToTop: false)
            needsDisplay = true
        }
    }

    public let providerButton: KeelPullDownButton
    public let backButton: KeelButton
    let list: PageRowList
    let unreadLink: PageLinkView
    let replayLink: PageLinkView
    let articleView: NewsArticleTextView

    public var onOpenHeadline: ((String) -> Void)?
    public var onSelectHeadline: ((String) -> Void)?
    public var onHeadlineMenu: ((_ id: String, _ anchor: CGRect) -> Void)?
    public var onProviderMenu: ((_ anchor: CGRect) -> Void)?
    public var onCloseArticle: (() -> Void)?
    public var onMarkUnread: (() -> Void)?
    public var onReplayArticle: ((String) -> Void)?

    private static let headHeight: CGFloat = 32
    private static let bulletinPrefix = "bulletin:"

    init(localizer: Localizer, theme: KeelTheme = .default) {
        self.localizer = localizer
        self.theme = theme
        self.providerButton = KeelPullDownButton(title: "", style: .plain, size: .small, theme: theme)
        self.list = PageRowList(accessibilityLabel: localizer.string("detail.tab.news"), theme: theme)
        self.backButton = KeelButton(title: "", leadingIcon: .chevronLeft, size: .small, theme: theme)
        self.unreadLink = PageLinkView(title: "", theme: theme)
        self.replayLink = PageLinkView(title: "", theme: theme)
        self.articleView = NewsArticleTextView(theme: theme)
        super.init(frame: .zero)
        for view in [providerButton, list, backButton, unreadLink, replayLink, articleView] as [NSView] {
            addSubview(view)
        }

        providerButton.onPress = { [weak self] _ in
            guard let self else { return }
            self.onProviderMenu?(self.providerButton.frame)
        }
        list.onPress = { [weak self] id, _ in self?.onOpenHeadline?(id) }
        list.onOpen = { [weak self] id in self?.onOpenHeadline?(id) }
        list.onMenu = { [weak self] id, rect in
            guard let self else { return }
            self.onHeadlineMenu?(id, self.convert(rect, from: self.list))
        }
        list.onWalk = { [weak self] step in self?.walk(step) }
        list.onRowWidth = { [weak self] in
            guard let self else { return }
            self.list.items = self.makeItems()
        }
        backButton.onAction = { [weak self] in self?.onCloseArticle?() }
        unreadLink.onAction = { [weak self] in self?.onMarkUnread?() }
        replayLink.onAction = { [weak self] in
            if let id = self?.viewModel?.openArticle?.id { self?.onReplayArticle?(id) }
        }
        applyViewModel(scrollsToTop: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { viewModel?.openArticle != nil }

    // MARK: - Keyboard

    /// Up and Down go to the next headline; while an article is open they open the next article.
    public func walk(_ step: Int) {
        guard let vm = viewModel, !vm.headlines.isEmpty else { return }
        let current = vm.headlines.firstIndex(where: \.isSelected)
        let next = min(vm.headlines.count - 1, max(0, (current ?? (step > 0 ? -1 : vm.headlines.count)) + step))
        guard next != current else { return }
        if vm.openArticle != nil {
            onOpenHeadline?(vm.headlines[next].id)
        } else {
            onSelectHeadline?(vm.headlines[next].id)
            list.scrollToSelection()
        }
    }

    override public func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126: walk(-1)
        case 125: walk(1)
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Content

    private func applyViewModel(scrollsToTop: Bool) {
        let isReading = viewModel?.openArticle != nil
        for view in [providerButton, list] as [NSView] { view.isHidden = isReading }
        for view in [backButton, unreadLink, replayLink, articleView] as [NSView] { view.isHidden = !isReading }

        let selected = viewModel?.providerFilters.first(where: \.isSelected)
        providerButton.title = selected?.providerCode == nil
            ? localizer.string("tradeDetail.allProviders")
            : (selected?.title ?? "")
        providerButton.toolTip = localizer.string("tradeDetail.providerTip")
        providerButton.setAccessibilityLabel([localizer.string("tradeDetail.providerTip"), providerButton.title].spokenList())
        backButton.title = localizer.string("tradeDetail.back")
        backButton.customToolTip = localizer.string("tradeDetail.backTip")
        unreadLink.title = localizer.string("tradeDetail.markUnread")
        replayLink.title = localizer.string("replayBar.replayThisMoment")
        list.listLabel = localizer.string("detail.tab.news")
        list.items = makeItems()

        if let article = viewModel?.openArticle {
            articleView.show(article, scrollsToTop: scrollsToTop)
        }
        needsLayout = true
        needsDisplay = true
    }

    private func makeItems() -> [PageRowList.Item] {
        guard let vm = viewModel else { return [] }
        var items = vm.headlines.map { headlineItem($0) }
        if let empty = vm.emptyMessage {
            items.append(PageRowList.Item(id: "empty", height: 40, label: empty) { row in
                row.place.draw(empty, in: row.box(x: 10, width: row.frame.width - 20), font: KeelTypography.font(.body), color: row.theme.muted)
            })
        }
        if !vm.bulletins.isEmpty {
            let title = localizer.string("tradeDetail.bulletins")
            items.append(PageSectionHeading.item(id: "bulletins", title: title))
            items += vm.bulletins.map { bulletinItem($0) }
        }
        return items
    }

    private func headlineItem(_ headline: TradeNewsHeadlineRowViewModel) -> PageRowList.Item {
        // Two lines at most for the headline (17 pt each), then the provider and the time.
        let width = max(80, list.rowWidth - 34)
        let font = KeelTypography.systemFont(ofSize: 13, weight: headline.isRead ? .regular : .semibold)
        let isTwoLines = KeelTypography.measureSingleLine(headline.cleanHeadline, font: font).width > width
        let readState = localizer.string(headline.isRead ? "tradeDetail.read" : "tradeDetail.unread")
        return PageRowList.Item(
            id: headline.id,
            height: isTwoLines ? 61 : 44,
            highlight: .row,
            isSelected: headline.isSelected,
            label: [headline.cleanHeadline, headline.metadataLine, readState].spokenList(),
            isPressable: true
        ) { row in
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = 17
            paragraph.maximumLineHeight = 17
            paragraph.alignment = row.place.leading
            let textBox = row.box(x: 17, y: 5, width: row.frame.width - 34, height: isTwoLines ? 34 : 17)
            (headline.cleanHeadline as NSString).draw(
                with: textBox,
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: font, .foregroundColor: row.ink, .paragraphStyle: paragraph]
            )
            row.place.draw(
                headline.metadataLine,
                in: row.box(x: 17, y: isTwoLines ? 40 : 23, width: row.frame.width - 34, height: 16),
                font: KeelTypography.font(.callout),
                color: row.secondaryInk
            )
        }
    }

    private func bulletinItem(_ bulletin: TradeBulletinViewModel) -> PageRowList.Item {
        // Its text is its headline: two lines at most, then when it came and its explanation, wrapping when narrow.
        let width = max(80, list.rowWidth - 34)
        let font = KeelTypography.font(.body)
        let isTwoLines = KeelTypography.measureSingleLine(bulletin.title, font: font).width > width
        let titleH: CGFloat = isTwoLines ? 34 : 17
        let second = [bulletin.timestampLabel, bulletin.body].filter { !$0.isEmpty }
        let secondText = second.joined(separator: " \u{00B7} ")
        let secondH: CGFloat
        if secondText.isEmpty {
            secondH = 0
        } else {
            let attrs = KeelTypography.attributes(style: .callout, color: theme.muted, lineBreakMode: .byWordWrapping)
            let measured = (secondText as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: .usesLineFragmentOrigin,
                attributes: attrs
            ).height
            secondH = max(16, ceil(measured))
        }
        let rowHeight = max(isTwoLines ? 61 : 44, 5 + titleH + (secondH > 0 ? 2 + secondH : 0) + 6)
        return PageRowList.Item(
            id: Self.bulletinPrefix + bulletin.id,
            height: rowHeight,
            toolTip: [bulletin.title, bulletin.body].filter { !$0.isEmpty }.joined(separator: "\n"),
            label: ([bulletin.title] + second).spokenList()
        ) { row in
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = 17
            paragraph.maximumLineHeight = 17
            paragraph.alignment = row.place.leading
            let rowW = max(80, row.frame.width - 34)
            (bulletin.title as NSString).draw(
                with: row.box(x: 17, y: 5, width: rowW, height: titleH),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: font, .foregroundColor: row.theme.text, .paragraphStyle: paragraph]
            )
            if !secondText.isEmpty {
                let y = 5 + titleH + 2
                KeelTypography.drawWrapped(
                    secondText,
                    in: row.box(x: 17, y: y, width: rowW, height: max(16, row.frame.height - y - 4)),
                    style: .callout,
                    color: row.theme.muted,
                    alignment: row.place.leading
                )
            }
        }
    }

    // MARK: - Layout and Drawing

    override public func layout() {
        super.layout()
        let place = PageLeadingLayout(width: bounds.width)
        let head = Self.headHeight
        let titleWidth = ceil(titleSize.width)

        let provider = providerButton.intrinsicContentSize
        providerButton.frame = place.rect(x: 10 + titleWidth + 8, y: (head - provider.height) * 0.5, width: provider.width, height: provider.height)

        let back = backButton.intrinsicContentSize
        backButton.frame = place.rect(x: 10, y: (head - back.height) * 0.5, width: back.width, height: back.height)
        let replay = replayLink.intrinsicContentSize
        let unread = unreadLink.intrinsicContentSize
        replayLink.frame = place.rect(x: bounds.width - 10 - replay.width, y: (head - replay.height) * 0.5, width: replay.width, height: replay.height)
        unreadLink.frame = place.rect(x: bounds.width - 10 - replay.width - 6 - unread.width, y: (head - unread.height) * 0.5, width: unread.width, height: unread.height)

        let body = CGRect(x: 0, y: head, width: bounds.width, height: max(0, bounds.height - head))
        if list.frame.width != body.width {
            list.items = makeItems()
        }
        list.frame = body
        articleView.frame = body
    }

    private var titleFont: NSFont { KeelTypography.font(.headline, emphasized: true) }

    private var titleSize: CGSize {
        KeelTypography.measureSingleLine(localizer.string("detail.tab.news"), font: titleFont)
    }

    override public var ground: NSColor { theme.background }

    override public var paintedParts: [CGRect] {
        guard let vm = viewModel, vm.openArticle == nil else { return [] }
        return [CGRect(x: 0, y: 0, width: bounds.width, height: Self.headHeight)]
    }

    override public func paint(_ dirtyRect: CGRect) {
        guard let vm = viewModel, vm.openArticle == nil else { return }
        let place = PageLeadingLayout(width: bounds.width)
        place.draw(
            localizer.string("detail.tab.news"),
            in: CGRect(x: 10, y: 0, width: ceil(titleSize.width) + 2, height: Self.headHeight),
            font: titleFont,
            color: theme.text
        )
        let captionX = 10 + ceil(titleSize.width) + 8 + providerButton.intrinsicContentSize.width + 12
        let captionW = max(0, bounds.width - 10 - captionX)
        let captionFont = KeelTypography.font(.callout)
        if captionW > 0, !vm.caption.isEmpty {
            if KeelTypography.fits(vm.caption, font: captionFont, width: captionW) {
                place.draw(
                    vm.caption,
                    in: CGRect(x: captionX, y: 0, width: captionW, height: Self.headHeight),
                    font: captionFont,
                    color: theme.muted,
                    atEnd: true
                )
            } else {
                let attrs = KeelTypography.attributes(style: .callout, color: theme.muted, alignment: .right, lineBreakMode: .byWordWrapping)
                let needed = ceil((vm.caption as NSString).boundingRect(
                    with: CGSize(width: captionW, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin,
                    attributes: attrs
                ).height)
                if needed <= Self.headHeight {
                    KeelTypography.drawWrapped(
                        vm.caption,
                        in: CGRect(x: captionX, y: max(0, (Self.headHeight - needed) * 0.5), width: captionW, height: needed),
                        style: .callout,
                        color: theme.muted,
                        alignment: .right
                    )
                }
            }
        }
    }
}

/// Heading of a group of rows (`.dt-sh`): 11 pt, muted, `KeelMetrics.compactRowHeight` high.
@MainActor
enum PageSectionHeading {
    static func item(id: String, title: String) -> PageRowList.Item {
        PageRowList.Item(id: "head:\(id)", height: KeelMetrics.compactRowHeight, label: title) { row in
            row.place.draw(
                title,
                in: row.box(x: 10, y: 8, width: row.frame.width - 20, height: 14),
                font: KeelTypography.systemFont(ofSize: 11, weight: .semibold),
                color: row.theme.muted
            )
        }
    }
}

/// The open article: headline, provider, time and symbols, then the paragraphs, all of it selectable.
@MainActor
final class NewsArticleTextView: KeelFlippedView, KeelThemeable {
    enum PresentationStyle: Sendable, Hashable {
        case trade
        case peek
    }

    var theme: KeelTheme {
        didSet {
            if let article { show(article, scrollsToTop: false) }
        }
    }

    var onBackgroundInteraction: (() -> Void)? {
        didSet { textView.onBackgroundInteraction = onBackgroundInteraction }
    }

    private let style: PresentationStyle
    private let scrollView = KeelScrollView()
    private let textView = ArticleBodyTextView(frame: .zero)
    private var article: TradeNewsArticleReaderViewModel?
    private var lastFittedWidth: CGFloat = -1
    private var fittedTextHeight: CGFloat = 0
    private var needsTextRefit = true
    private var pendingScrollOriginY: CGFloat?

    init(theme: KeelTheme, style: PresentationStyle = .trade) {
        self.theme = theme
        self.style = style
        super.init(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.displaysLinkToolTips = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.textContainerInset = style == .peek
            ? NSSize(width: 11, height: 0)
            : NSSize(width: 9, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.canBecomeKey == false || super.acceptsFirstMouse(for: event)
    }

    var plainText: String { textView.string }

    var bodyTextView: NSTextView { textView }

    var scrollOffsetY: CGFloat { scrollView.contentView.bounds.origin.y }

    func scrollToOffsetY(_ y: CGFloat) {
        let maxY = max(0, textView.frame.height - scrollView.contentSize.height)
        let clamped = max(0, min(y, maxY))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: clamped))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func show(_ article: TradeNewsArticleReaderViewModel, scrollsToTop: Bool) {
        let savedY = scrollsToTop ? 0 : scrollView.contentView.bounds.origin.y
        self.article = article
        let text = NSMutableAttributedString()
        func append(_ string: String, font: NSFont, color: NSColor, lineHeight: CGFloat, before: CGFloat, after: CGFloat = 0) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            paragraph.paragraphSpacingBefore = before
            paragraph.paragraphSpacing = after
            paragraph.alignment = .left
            text.append(NSAttributedString(
                string: (text.length == 0 ? "" : "\n") + string,
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            ))
        }
        let headlineFont = style == .peek
            ? KeelTypography.systemFont(ofSize: 17, weight: .semibold, tabularDigits: false)
            : KeelTypography.font(.title3, emphasized: true)
        let headlineLineHeight: CGFloat = style == .peek ? 22 : 20
        let metaFont = style == .peek
            ? KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
            : KeelTypography.font(.callout)
        let metaLineHeight: CGFloat = style == .peek ? 14 : 15
        let bodyColor = article.isNoticeParagraph ? theme.muted : theme.text
        let bottomPad: CGFloat = style == .peek ? 14 : 0

        append(article.cleanHeadline, font: headlineFont, color: theme.text, lineHeight: headlineLineHeight, before: 0)
        let meta = article.relatedSymbolsLine.isEmpty
            ? article.metadataLine
            : "\(article.metadataLine) \u{00B7} \(article.relatedSymbolsLine)"
        append(meta, font: metaFont, color: theme.muted, lineHeight: metaLineHeight, before: 4, after: article.paragraphs.isEmpty ? bottomPad : 0)
        for (index, paragraph) in article.paragraphs.enumerated() {
            let isLast = index == article.paragraphs.count - 1
            // The text stands low in a line of 19: under the small line above it 9 look like the 10 between two paragraphs.
            append(
                paragraph,
                font: KeelTypography.font(.body),
                color: bodyColor,
                lineHeight: 19,
                before: index == 0 ? (style == .peek ? 10 : 9) : 10,
                after: isLast ? bottomPad : 0
            )
        }
        textView.textStorage?.setAttributedString(text)
        textView.selectedTextAttributes = [.backgroundColor: theme.selectionSoft]
        textView.setAccessibilityLabel(article.cleanHeadline)
        needsTextRefit = true
        pendingScrollOriginY = savedY
        if scrollsToTop {
            textView.scrollToBeginningOfDocument(nil)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let preservedY = pendingScrollOriginY ?? scrollView.contentView.bounds.origin.y
        pendingScrollOriginY = nil
        scrollView.frame = bounds
        let widthChanged = abs(scrollView.contentSize.width - lastFittedWidth) > 0.5
        if needsTextRefit || widthChanged {
            scrollView.fitDocument { width in
                self.textView.minSize = .zero
                self.textView.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
                self.textView.setFrameSize(NSSize(width: width, height: 0))
                self.textView.sizeToFit()
                self.fittedTextHeight = self.textView.frame.height
                let visibleH = self.scrollView.contentSize.height
                self.textView.minSize = NSSize(width: 0, height: visibleH)
                return max(visibleH, self.fittedTextHeight)
            }
            lastFittedWidth = scrollView.contentSize.width
            needsTextRefit = false
        } else {
            let free = scrollView.contentSize
            textView.minSize = NSSize(width: 0, height: free.height)
            textView.setFrameSize(NSSize(width: free.width, height: max(free.height, fittedTextHeight)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            scrollView.tile()
        }
        let maxY = max(0, textView.frame.height - scrollView.contentSize.height)
        let targetY = max(0, min(preservedY, maxY))
        if abs(scrollView.contentView.bounds.origin.y - targetY) > 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}

/// The text can be read and marked: it uses the keys that move in it, and passes on every other one.
private final class ArticleBodyTextView: NSTextView {
    var onBackgroundInteraction: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.canBecomeKey == false || super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {}

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 115, 116, 119, 121, 123, 124, 125, 126: super.keyDown(with: event)
        default: nextResponder?.keyDown(with: event)
        }
    }
}
