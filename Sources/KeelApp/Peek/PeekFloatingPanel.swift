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
    public var onRouteKeyDown: ((NSEvent) -> Bool)?
    public var onDoubleClickHome: (() -> Void)?

    public init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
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
    }

    override public var canBecomeKey: Bool { false }
    override public var canBecomeMain: Bool { false }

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
        setFrame(targetScreenFrame, display: hostWindow.isVisible)
    }

    override public func sendEvent(_ event: NSEvent) {
        KeelPressLog.shared.saw(event, in: self)
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            onUserActivity?()
        default:
            break
        }
        heldReturn?.end(at: event)
        if event.type == .keyDown, let onRouteKeyDown, onRouteKeyDown(event) {
            return
        }
        super.sendEvent(event)
    }
}
