import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// Candidate row item for `AddSymbolPopover`, constructible synchronously from `KeelStore` or from `WatchlistAddResultsPopoverViewModel`.
public struct AddSymbolCandidateDisplayItem: Sendable, Hashable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let displayName: String
    public let assetKindLabel: String
    public let isAlreadyInTargetList: Bool
    public let isHighlighted: Bool
    public let tooltip: String?

    public init(
        symbol: String,
        displayName: String,
        assetKindLabel: String,
        isAlreadyInTargetList: Bool,
        isHighlighted: Bool,
        tooltip: String?
    ) {
        self.symbol = symbol
        self.displayName = displayName
        self.assetKindLabel = assetKindLabel
        self.isAlreadyInTargetList = isAlreadyInTargetList
        self.isHighlighted = isHighlighted
        self.tooltip = tooltip
    }
}

/// `300 pt` Liquid Glass symbol-search results popover displayed directly under the inline `"Add to <list>"` field
/// (`PLAN.md` A03, `ANSWERS.md`, `watchlist.html` `.wl-pop`, `watchlist.css`, `sidebar-add-symbol-dark.png`).
///
/// Clicking an available candidate (or pressing `Return`) adds the symbol to the target user watchlist, clears the query,
/// dismisses the results popover, and leaves the inline `"Add to <list>"` field active for the next symbol.
@MainActor
public final class AddSymbolPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 300
    public static let rowHeight: CGFloat = 28

    public let store: KeelStore

    public var rows: [AddSymbolCandidateDisplayItem] {
        didSet {
            highlightedRowIndex = rows.firstIndex(where: \.isHighlighted)
            cardView.rows = rows
            cardView.highlightedRowIndex = highlightedRowIndex
            needsLayout = true
            needsDisplay = true
        }
    }

    public var emptyText: String {
        didSet {
            cardView.emptyText = emptyText
            needsDisplay = true
        }
    }

    public private(set) var highlightedRowIndex: Int?

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            cardView.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectSymbol: ((String) -> Void)?
    public var onDismissOutside: (() -> Void)?

    public var popoverCardFrame: CGRect { cardView.frame }

    private let cardView: AddSymbolPopoverCardView
    private var anchorInWindow: CGRect = .zero

    public init(
        store: KeelStore,
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.theme = theme
        let built = Self.buildCandidatesSynchronously(from: store)
        self.rows = built.rows
        self.emptyText = built.emptyText
        self.highlightedRowIndex = built.rows.firstIndex(where: \.isHighlighted)
        self.cardView = AddSymbolPopoverCardView(
            rows: built.rows,
            emptyText: built.emptyText,
            highlightedRowIndex: built.rows.firstIndex(where: \.isHighlighted),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(cardView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)

        cardView.onPickCandidate = { [weak self] symbol in
            guard let self else { return }
            if let onSelectSymbol = self.onSelectSymbol {
                onSelectSymbol(symbol)
            } else {
                Task { @MainActor in
                    _ = await self.store.commitWatchlistAddSymbol(symbol)
                }
            }
        }
    }

    public func reloadFromStore() {
        let built = Self.buildCandidatesSynchronously(from: store)
        self.rows = built.rows
        self.emptyText = built.emptyText
    }

    public func apply(_ vm: WatchlistAddResultsPopoverViewModel) {
        self.emptyText = vm.emptyText
        self.rows = vm.rows.map { r in
            AddSymbolCandidateDisplayItem(
                symbol: r.symbol,
                displayName: r.displayName,
                assetKindLabel: r.assetKindLabel,
                isAlreadyInTargetList: r.isAlreadyInTargetList,
                isHighlighted: r.isHighlighted,
                tooltip: r.tooltip
            )
        }
    }

    private static func buildCandidatesSynchronously(from store: KeelStore) -> (rows: [AddSymbolCandidateDisplayItem], emptyText: String) {
        let lists = store.watchlists
        let current = lists.first(where: { $0.id == store.selectedWatchlistId })
        let target = (current?.canEditSymbols == true ? current : nil)
            ?? lists.first(where: { $0.canEditSymbols && !$0.isHidden })
        let loc = store.localizer
        let targetName = target?.localizedDisplayName(using: loc) ?? ""
        let q = store.watchlistUIState.addQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return ([], loc.string("watchlist.typeSymbolPrompt"))
        }
        let normQ = SymbolSearchMatch.normalizeQuery(q).lowercased()
        var matches: [(symbol: String, name: String, kind: AssetKind)] = []
        for sym in CanonicalMarket.allSymbols {
            guard let inst = CanonicalMarket.instrument(for: sym),
                  inst.kind == .stock || inst.kind == .etf || inst.kind == .index else { continue }
            if sym.lowercased().hasPrefix(normQ) || inst.name.lowercased().contains(normQ) {
                matches.append((sym, inst.name, inst.kind))
            }
        }
        matches.sort { lhs, rhs in
            let lPre = lhs.symbol.lowercased().hasPrefix(normQ)
            let rPre = rhs.symbol.lowercased().hasPrefix(normQ)
            if lPre != rPre { return lPre }
            return lhs.symbol < rhs.symbol
        }
        let top = Array(matches.prefix(8))
        let firstFree = top.firstIndex { target?.symbols.contains($0.symbol) != true }
        let items: [AddSymbolCandidateDisplayItem] = top.enumerated().map { idx, m in
            let already = (target?.symbols.contains(m.symbol) == true)
            let kindLabel: String
            switch m.kind {
            case .stock: kindLabel = loc.string("watchlist.kind.stock")
            case .etf: kindLabel = "ETF"
            case .index: kindLabel = loc.string("watchlist.kind.index")
            case .option: kindLabel = loc.string("watchlist.kind.option")
            }
            return AddSymbolCandidateDisplayItem(
                symbol: m.symbol,
                displayName: already ? loc.format("watchlist.alreadyInList", targetName) : m.name,
                assetKindLabel: kindLabel,
                isAlreadyInTargetList: already,
                isHighlighted: !already && idx == firstFree,
                tooltip: already ? nil : loc.format("watchlist.addMatchToTip", m.symbol, targetName)
            )
        }
        let empty = loc.format("watchlist.noMatchQuery", q)
        return (items, empty)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var preferredCardSize: CGSize {
        let rowSlots = max(1, rows.count)
        let bodyH: CGFloat = rows.isEmpty ? 36 : (12 + CGFloat(rowSlots) * Self.rowHeight)
        return CGSize(width: Self.preferredWidth, height: bodyH)
    }

    /// Places the `300 pt` results card `6 pt` below `anchor` (in `windowBounds`) keeping it inside the window.
    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        anchorInWindow = anchor
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: preferredCardSize,
            preferredSide: .bottom,
            alignment: .start,
            gap: 6,
            bounds: windowBounds.insetBy(dx: 6, dy: 8)
        )
        cardView.frame = placed.frame
    }

    /// Moves candidate highlight up (`-1`) or down (`+1`) among candidates not already in the target list.
    @discardableResult
    public func moveHighlight(delta: Int) -> Bool {
        guard !rows.isEmpty else { return false }
        let freeIndices = rows.indices.filter { !rows[$0].isAlreadyInTargetList }
        guard !freeIndices.isEmpty else { return false }
        if let cur = highlightedRowIndex, let pos = freeIndices.firstIndex(of: cur) {
            let nextPos = (pos + delta + freeIndices.count * 2) % freeIndices.count
            highlightedRowIndex = freeIndices[nextPos]
        } else {
            highlightedRowIndex = freeIndices.first
        }
        cardView.highlightedRowIndex = highlightedRowIndex
        return true
    }

    public var highlightedCandidateSymbol: String? {
        if let idx = highlightedRowIndex,
           rows.indices.contains(idx),
           !rows[idx].isAlreadyInTargetList {
            return rows[idx].symbol
        }
        return rows.first(where: { !$0.isAlreadyInTargetList })?.symbol
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) && !anchorInWindow.contains(pt) {
            if let onDismissOutside {
                onDismissOutside()
            } else {
                store.closeWatchlistAddSymbolField()
            }
        }
    }
}

@MainActor
private final class AddSymbolPopoverCardView: KeelFlippedView, KeelThemeable {
    var rows: [AddSymbolCandidateDisplayItem] {
        didSet { needsDisplay = true }
    }

    var emptyText: String {
        didSet { needsDisplay = true }
    }

    var highlightedRowIndex: Int? {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onPickCandidate: ((String) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    init(
        rows: [AddSymbolCandidateDisplayItem],
        emptyText: String,
        highlightedRowIndex: Int?,
        theme: KeelTheme
    ) {
        self.rows = rows
        self.emptyText = emptyText
        self.highlightedRowIndex = highlightedRowIndex
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func rowRect(at index: Int) -> CGRect {
        CGRect(
            x: 6,
            y: 6 + CGFloat(index) * AddSymbolPopover.rowHeight,
            width: max(0, bounds.width - 12),
            height: AddSymbolPopover.rowHeight
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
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
        for (idx, row) in rows.enumerated() where rowRect(at: idx).contains(pt) {
            if !row.isAlreadyInTargetList {
                highlightedRowIndex = idx
            }
            toolTip = row.tooltip
            return
        }
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for (idx, row) in rows.enumerated() where rowRect(at: idx).contains(pt) {
            guard !row.isAlreadyInTargetList else { return }
            onPickCandidate?(row.symbol)
            return
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let r = KeelMetrics.popoverCornerRadius
        let fill = theme.glassFill(
            for: .popover,
            isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
        )
        KeelDrawing.fillRoundedRect(rect, radius: r, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 1.0, color: theme.glassBorderRing)

        guard !rows.isEmpty else {
            let emptyRect = rect.insetBy(dx: 14, dy: 0)
            KeelTypography.drawSingleLine(
                emptyText,
                in: emptyRect,
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            return
        }

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let nameFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)

        for (idx, row) in rows.enumerated() {
            let rBox = rowRect(at: idx)
            let isHi = (!row.isAlreadyInTargetList && highlightedRowIndex == idx)
            if isHi {
                KeelDrawing.fillRoundedRect(rBox, radius: 7, color: theme.selectedRowOverlay)
            }

            let alpha: CGFloat = row.isAlreadyInTargetList ? 0.45 : 1.0
            let primaryColor = theme.glassInk.withAlphaComponent(theme.glassInk.alphaComponent * alpha)
            let nameColor = (row.isAlreadyInTargetList ? theme.glassSecondaryInk : theme.glassInk)
                .withAlphaComponent((row.isAlreadyInTargetList ? theme.glassSecondaryInk.alphaComponent : theme.glassInk.alphaComponent) * alpha)

            let tagModel = KeelTagModel(text: row.assetKindLabel, tone: .neutral, isCompact: false)
            let tagSize = KeelTagView.measuredSize(for: tagModel)
            let tagRect = CGRect(
                x: rBox.maxX - 8 - tagSize.width,
                y: rBox.midY - tagSize.height * 0.5,
                width: tagSize.width,
                height: tagSize.height
            )
            KeelTagView.draw(model: tagModel, in: tagRect, theme: theme)

            let symRect = CGRect(x: rBox.minX + 8, y: rBox.minY, width: 48, height: rBox.height)
            KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: primaryColor, alignment: .left)

            let nameX = symRect.maxX + 8
            let nameW = max(0, tagRect.minX - 8 - nameX)
            let nameRect = CGRect(x: nameX, y: rBox.minY, width: nameW, height: rBox.height)
            KeelTypography.drawSingleLine(row.displayName, in: nameRect, font: nameFont, color: nameColor, alignment: .left)
        }
    }
}
