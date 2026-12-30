import AppKit
import KeelCore
import KeelUI

/// Detached floating `NSPanel` hosting the `520 pt` Space Quick Look (`Peek`) card when dragged off its docked home
/// in an interactive live window (`PANEL.md` R2, `PLAN.md` A05).
///
/// Headless unit tests and `--snapshot` runs (`RULES.md` Rule 15) never order this panel onto the screen; instead,
/// `PeekContainerController` renders floating placement directly inside the off-screen `1440 × 900` workspace view
/// while exposing `PeekFloatingPanel` (`defer: true`, unordered) for programmatic inspection.
@MainActor
public final class PeekFloatingPanel: NSPanel {
    public var onUserActivity: (() -> Void)?
    var heldReturn: HeldReturn?
    var keyAnswers: KeyAnswers?
    var postPinKeyGuard: PostPinKeyGuard?
    var menuBarForKeys: (@MainActor () -> NSMenu?)?
    public var onRouteKeyDown: ((NSEvent) -> Bool)?
    public var onDoubleClickHome: (() -> Void)?

    private weak var observedParent: NSWindow?

    private static let parentNotifications: [Notification.Name] = [
        NSWindow.didBecomeKeyNotification,
        NSWindow.didResignKeyNotification,
        NSWindow.didBecomeMainNotification,
        NSWindow.didResignMainNotification
    ]

    public init(contentRect: CGRect, defer flag: Bool = true) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: flag
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(parentKeyAppearanceChanged(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: NSApp
        )
        center.addObserver(
            self,
            selector: #selector(parentKeyAppearanceChanged(_:)),
            name: NSApplication.didResignActiveNotification,
            object: NSApp
        )
    }

    override public var canBecomeKey: Bool { false }
    override public var canBecomeMain: Bool { false }

    /// macOS draws `NSGlassEffectView` flat in a non-activating panel because `NSWindow.hasKeyAppearance` returns
    /// `false` even while the panel is a child of the key window. Answering with the parent window's key/main state
    /// keeps the floating card's Liquid Glass active while the main window is in front and flat when it goes behind,
    /// without ever taking keyboard focus. If a future macOS drops `hasKeyAppearance`, the panel simply looks flat
    /// again and nothing breaks.
    @objc func hasKeyAppearance() -> Bool {
        guard let parent else { return false }
        return NSApp.isActive && (parent.isKeyWindow || parent.isMainWindow)
    }

    override public var parent: NSWindow? {
        didSet {
            syncParentObservation()
            notifyGlassOfKeyAppearanceChange()
        }
    }

    private func syncParentObservation() {
        guard observedParent !== parent else { return }
        let center = NotificationCenter.default
        if let old = observedParent {
            for name in Self.parentNotifications {
                center.removeObserver(self, name: name, object: old)
            }
        }
        observedParent = parent
        if let newParent = parent {
            for name in Self.parentNotifications {
                center.addObserver(
                    self,
                    selector: #selector(parentKeyAppearanceChanged(_:)),
                    name: name,
                    object: newParent
                )
            }
        }
    }

    @objc private func parentKeyAppearanceChanged(_ notification: Notification) {
        notifyGlassOfKeyAppearanceChange()
    }

    /// Prompts `NSGlassEffectView` subviews to re-read `hasKeyAppearance` after attachment or parent/app state changes.
    /// Guarded with `responds(to:)` so a future macOS without `_windowChangedKeyState` degrades cleanly to flat glass.
    func notifyGlassOfKeyAppearanceChange() {
        let keyStateSel = NSSelectorFromString("_windowChangedKeyState")
        func notifyGlass(in view: NSView) {
            if view is NSGlassEffectView {
                if view.responds(to: keyStateSel) {
                    view.perform(keyStateSel)
                }
                view.needsDisplay = true
            }
            for child in view.subviews {
                notifyGlass(in: child)
            }
        }
        if let contentView {
            notifyGlass(in: contentView)
        }
    }

    /// Computes the screen-space frame corresponding to `panelRect` (flipped top-left workspace coordinates) inside `hostWindow`.
    public static func screenFrame(
        forWorkspacePanelRect panelRect: CGRect,
        inHostWindow hostWindow: NSWindow
    ) -> CGRect {
        guard let contentView = hostWindow.contentView else {
            return panelRect
        }
        let contentBounds = contentView.bounds
        let unflippedY = contentBounds.height - panelRect.maxY
        let windowRect = CGRect(
            x: panelRect.minX,
            y: unflippedY,
            width: panelRect.width,
            height: panelRect.height
        )
        return hostWindow.convertToScreen(windowRect)
    }

    /// Updates the floating panel's size and screen origin relative to `hostWindow` without ever ordering onto screen
    /// when `hostWindow` is hidden or the process is running headless (`RULES.md` Rule 15).
    public func syncPlacement(
        workspacePanelRect: CGRect,
        inHostWindow hostWindow: NSWindow
    ) {
        let targetScreenFrame = Self.screenFrame(
            forWorkspacePanelRect: workspacePanelRect,
            inHostWindow: hostWindow
        )
        guard frame != targetScreenFrame else { return }
        if frame.size == targetScreenFrame.size {
            setFrameOrigin(targetScreenFrame.origin)
        } else {
            setFrame(targetScreenFrame, display: false)
        }
    }

    override public func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp {
            postPinKeyGuard?.noteKeyUp(event)
            super.sendEvent(event)
            return
        }
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if keyAnswers?.isAnswering != true {
                if postPinKeyGuard?.shouldSwallow(event) == true { return }
                heldReturn?.end()
            } else if postPinKeyGuard?.wouldSwallow(event) != true {
                heldReturn?.end()
            }
            let handle: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                KeelPressLog.shared.saw(event, in: self)
                self.onUserActivity?()
                if let onRouteKeyDown = self.onRouteKeyDown, onRouteKeyDown(event) { return }
                self.deliverEvent(event)
            }
            if let keyAnswers { keyAnswers.press(handle) } else { handle() }
            return
        }
        KeelPressLog.shared.saw(event, in: self)
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            onUserActivity?()
        default:
            break
        }
        heldReturn?.end(at: event)
        super.sendEvent(event)
    }

    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if postPinKeyGuard?.wouldSwallow(event) != true {
                heldReturn?.end()
            }
            if let keyAnswers, keyAnswers.isAnswering, !event.modifierFlags.isDisjoint(with: [.command, .control]) {
                keyAnswers.press { [weak self] in
                    guard let self else { return }
                    if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                    if self.passShortcutToViews(event) { return }
                    if (self.menuBarForKeys?() ?? NSApp.mainMenu)?.performKeyEquivalent(with: event) == true { return }
                    KeelPressLog.shared.saw(event, in: self)
                    self.onUserActivity?()
                    if let onRouteKeyDown = self.onRouteKeyDown, onRouteKeyDown(event) { return }
                    self.deliverEvent(event)
                }
                return true
            }
            if postPinKeyGuard?.shouldSwallow(event) == true { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func deliverEvent(_ event: NSEvent) { super.sendEvent(event) }

    private func passShortcutToViews(_ event: NSEvent) -> Bool { super.performKeyEquivalent(with: event) }
}
