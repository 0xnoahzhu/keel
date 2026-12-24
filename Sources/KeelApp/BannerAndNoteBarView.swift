import AppKit
import KeelCore
import KeelStorage
import KeelUI

/// Persistent top-of-content connection banner and inline per-area Undo note bar (`PLAN.md` A01, `FEATURE-SPEC.md` §9.6,
/// `GLASS-KIT.md` R6, `RULES.md` Rule 17 no toasts).
///
/// Sits at the top of the content column and pushes `MarketStripView` and the active page down so nothing ever floats
/// over or obscures live figures.
@MainActor
public final class BannerAndNoteBarView: KeelFlippedView, KeelThemeable {
    public static let connectionBannerHeight: CGFloat = 36.0
    public static let inlineNoteRowHeight: CGFloat = 34.0

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            bannerViews.forEach { $0.theme = theme }
            noteBarView?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// The first of the lines, the most important one.
    public var bannerView: KeelBannerView? { bannerViews.first }
    /// One line for each thing that applies (`A94`).
    public private(set) var bannerViews: [KeelBannerView] = []
    public private(set) var noteBarView: KeelNoteBarView?
    private var activeNoteArea: UndoArea?
    private var observerToken: UUID?
    private var lastBannerKey: BannerRenderKey?

    private struct BannerRenderKey: Equatable {
        let banners: [ConnectionBannerState]
        let noteArea: UndoArea?
        let noteText: String?
        let noteKind: InlineNoteKind?
        let noteUndoId: Int?
        let language: SupportedLanguage
    }

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        super.init(frame: .zero)

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked
        }) { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Exact height required at the top of the content column (`0` when neither banner nor inline note is active).
    public var preferredHeight: CGFloat { preferredHeight(forWidth: bounds.width) }

    /// A note that is too long for one line gets as many as it needs: its last sentence can be the one that counts.
    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        var total: CGFloat = 0
        total += Self.connectionBannerHeight * CGFloat(bannerViews.count)
        if noteBarView != nil {
            total += Self.inlineNoteRowHeight - 26 + noteHeight(forWidth: width)
        }
        return total
    }

    private func noteHeight(forWidth width: CGFloat) -> CGFloat {
        guard width > 20, let noteBarView else { return 26 }
        let needed = noteBarView.preferredHeight(forWidth: width - 20)
        return needed > noteBarView.intrinsicContentSize.height ? needed : 26
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: preferredHeight)
    }

    public func reloadFromStore() {
        let banners = store.connectionBanners
        let currentNote = activePageInlineNote()
        let key = BannerRenderKey(
            banners: banners,
            noteArea: currentNote?.area,
            noteText: currentNote?.text,
            noteKind: currentNote?.kind,
            noteUndoId: currentNote?.undoEntryId,
            language: store.localizer.language
        )
        guard key != lastBannerKey else { return }
        lastBannerKey = key

        // 1. Persistent connection / Read-Only banner (`store.connectionBanner`)
        while bannerViews.count > banners.count { bannerViews.removeLast().removeFromSuperview() }
        for (index, banner) in banners.enumerated() {
            if index < bannerViews.count {
                bannerViews[index].state = banner
            } else {
                let view = makeBanner(banner)
                addSubview(view)
                bannerViews.append(view)
            }
        }

        // 2. Active page-level inline Undo note (`UndoStack.notesByArea`; `.lists` is rendered inside `ListPaneView`)
        if let resolvedNote = activePageInlineNote() {
            activeNoteArea = resolvedNote.area
            let tone: KeelNoteTone
            switch resolvedNote.kind {
            case .info: tone = .neutral
            case .warning: tone = .warning
            case .error: tone = .error
            }
            let model = KeelNoteBarModel(
                text: store.engineText.note(resolvedNote.text),
                tone: tone,
                leadingSymbolName: resolvedNote.kind == .warning
                    ? "exclamationmark.triangle"
                    : (resolvedNote.kind == .error ? "xmark.octagon" : nil),
                undoTitle: resolvedNote.canUndo ? store.phraseBook.undo : nil,
                actionTitle: store.orderToChange(from: resolvedNote).map { _ in store.localizer.string("review.sent.changePrice") },
                dismissAccessibilityLabel: store.accessibilityLabels.dismissButtonLabel()
            )
            let entryId = resolvedNote.undoEntryId
            let area = resolvedNote.area
            if let existing = noteBarView {
                existing.model = model
                existing.onUndo = { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        _ = await self.store.performUndo(entryId: entryId)
                    }
                }
                existing.onDismiss = { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.store.dismissInlineNote(in: area)
                    }
                }
            } else {
                let nb = KeelNoteBarView(
                    model: model,
                    theme: theme,
                    onUndo: { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            _ = await self.store.performUndo(entryId: entryId)
                        }
                    },
                    onDismiss: { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.store.dismissInlineNote(in: area)
                        }
                    }
                )
                addSubview(nb)
                noteBarView = nb
            }
            noteBarView?.onAction = { [weak self] in
                guard let store = self?.store, let id = store.orderToChange(from: resolvedNote) else { return }
                _ = store.openModifyOrderReview(orderId: id)
            }
        } else {
            activeNoteArea = nil
            noteBarView?.removeFromSuperview()
            noteBarView = nil
        }

        isHidden = (bannerViews.isEmpty && noteBarView == nil)
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }

    private func makeBanner(_ banner: ConnectionBannerState) -> KeelBannerView {
        let view = KeelBannerView(
            state: banner,
            theme: theme,
            onReconnect: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    _ = await self.store.dispatchCommand(.reconnect)
                }
            },
            onOpenConnectionSettings: { [weak self] in
                guard let store = self?.store else { return }
                store.openSettings(pane: .connection, focusTarget: store.lacksGatewayAddress ? SettingsViewModel.gatewayHostFocusTarget : nil)
            }
        )
        view.onDismiss = { [weak self, weak view] in
            guard let view else { return }
            self?.store.dismiss(view.state)
        }
        view.onUndo = { [weak self] in
            guard let entry = self?.store.anotherMac.done?.undoEntry else { return }
            Task { @MainActor in _ = await self?.store.performUndo(entryId: entry) }
        }
        return view
    }

    private func activePageInlineNote() -> InlineNote? {
        let notes = store.undoSnapshot.notesByArea
        let candidateAreas: [UndoArea]
        switch store.navigation.page {
        case .portfolio:
            candidateAreas = [.orders, .columns]
        case .trade:
            candidateAreas = [.orders, .alerts, .columns]
        case .charts:
            candidateAreas = [.alerts]
        case .history:
            candidateAreas = []
        case .notifications:
            // A08: the page shows its notes in its own list column.
            candidateAreas = []
        }
        // Cancel All stands in the menu bar on every page: that an order works on is said on every page too.
        let warnings: [UndoArea] = notes[.orders].map { $0.kind != .info } == true && !candidateAreas.contains(.orders) ? [.orders] : []
        for area in warnings + candidateAreas {
            if let note = notes[area], store.place(of: note) == .page {
                return note
            }
        }
        if store.overlays.auxiliaryWindow == nil, store.auxiliaryWindow("settings") == nil, let settingsNote = notes[.settings] {
            return settingsNote
        }
        return nil
    }

    override public func layout() {
        super.layout()
        var y: CGFloat = 0
        for bannerView in bannerViews {
            bannerView.frame = CGRect(x: 0, y: y, width: bounds.width, height: Self.connectionBannerHeight)
            y += Self.connectionBannerHeight
        }
        if let noteBarView {
            noteBarView.frame = CGRect(
                x: 10,
                y: y + 4,
                width: max(0, bounds.width - 20),
                height: noteHeight(forWidth: bounds.width)
            )
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard preferredHeight > 0 else { return }
        theme.background.setFill()
        bounds.fill()
    }
}
