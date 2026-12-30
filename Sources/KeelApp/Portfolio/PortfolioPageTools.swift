import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The buttons of the page at the end of its row of tabs: as a list or as a gallery, and the eye that opens the preview
/// (`Q-Peek.src.html` `.pk-tools`, A60). They stood in the toolbar before. The eye goes while the preview is open, which has a
/// button of its own to close it.
@MainActor
final class PortfolioPageTools: KeelFlippedView, KeelThemeable {
    static let rowHeight: CGFloat = 38

    var theme: KeelTheme {
        didSet {
            modes.theme = theme
            eye.theme = theme
        }
    }

    let modes: KeelSegmentedControl
    let eye: KeelIconButton
    private let store: KeelStore

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        modes = KeelSegmentedControl(segments: [], size: .largeCapsule, theme: theme)
        eye = KeelIconButton(icon: .eye, accessibilityTitle: "", sizeStyle: .bar30, isBordered: true, theme: theme)
        super.init(frame: .zero)
        addSubview(modes)
        addSubview(eye)
        modes.onSelect = { [weak store] id in
            Task { @MainActor in
                _ = await store?.dispatchCommand(id == WorkspaceDisplayMode.gallery.rawValue ? .asGallery : .asList)
            }
        }
        eye.onAction = { [weak store] in
            Task { @MainActor in _ = await store?.dispatchCommand(.quickLook) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func syncFromStore(isAccountKnown: Bool) {
        let status = store.toolbarStatus, spoken = store.accessibilityLabels
        let nextHidden = !isAccountKnown || status.displayMode == nil
        var layoutChanged = false
        if isHidden != nextHidden {
            isHidden = nextHidden
            layoutChanged = true
        }
        let segments = [(WorkspaceDisplayMode.list, KeelIcon.list), (.gallery, .grid)].map { mode, icon in
            KeelSegmentItem(
                id: mode.rawValue, icon: icon,
                accessibilityLabel: spoken.displayModeLabel(mode), toolTip: spoken.displayModeLabel(mode)
            )
        }
        if modes.segments != segments {
            modes.segments = segments
            modes.setAccessibilityLabel([spoken.displayModeLabel(.list), spoken.displayModeLabel(.gallery)].spokenList())
            layoutChanged = true
        }
        if let mode = status.displayMode, modes.selectedId != mode.rawValue { modes.selectedId = mode.rawValue }
        if eye.isHidden != status.isQuickLookOpen {
            eye.isHidden = status.isQuickLookOpen
            layoutChanged = true
        }
        eye.isEnabled = status.isQuickLookPossible
        let help = spoken.quickLookHelp(isOpen: status.isQuickLookOpen)
        if eye.toolTip != help { eye.toolTip = help }
        eye.accessibilityTitle = spoken.quickLookLabel()
        if layoutChanged { needsLayout = true }
    }

    /// What the row of tabs leaves free for the tools at its end, the gap before them included.
    var room: CGFloat { isHidden ? 0 : width + 10 }

    /// Exact width of the visible tools controls (without the leading gap).
    var toolsWidth: CGFloat { isHidden ? 0 : width }

    /// Eye button hides while the preview is open, keeping its room reserved so nothing in the bar moves (`ROW-BUTTONS.md` §8).
    private var width: CGFloat { modes.intrinsicContentSize.width + 8 + eye.intrinsicContentSize.width }

    func place(endingAt end: CGFloat, y: CGFloat) {
        let next = CGRect(x: end - width, y: y, width: width, height: Self.rowHeight)
        if frame != next { frame = next }
    }

    override func layout() {
        super.layout()
        let size = modes.intrinsicContentSize, eyeSize = eye.intrinsicContentSize
        let modesFrame = CGRect(x: 0, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        let eyeFrame = CGRect(x: size.width + 8, y: (bounds.height - eyeSize.height) / 2, width: eyeSize.width, height: eyeSize.height)
        if modes.frame != modesFrame { modes.frame = modesFrame }
        if eye.frame != eyeFrame { eye.frame = eyeFrame }
    }
}
