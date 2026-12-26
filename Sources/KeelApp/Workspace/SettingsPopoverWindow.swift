import AppKit
import KeelUI

/// The popover of a card in a window of its own. It opens below its button even where the card ends, as a popover of macOS
/// does (`PLAN.md` A69). It lies on the card's window, goes with it and gives the keyboard back when it closes.
@MainActor
final class SettingsPopoverWindow: AuxiliaryWindow {
    /// Padding around `popover` inside the transparent window so the glass drop shadow on the sides and bottom is never clipped,
    /// while the arrow side keeps its exact anchor alignment (`popoverArrowHeight = 9 pt > arrowDotReach = 8 pt`).
    static let shadowPad: CGFloat = 28
    static let arrowSidePad: CGFloat = 0

    private let popover: KeelPopoverView

    init(popover: KeelPopoverView, of host: NSWindow, onClose: @escaping () -> Void) {
        self.popover = popover
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        appearance = host.appearance
        answers = (host as? AuxiliaryWindow)?.answers
        postPinKeyGuard = (host as? AuxiliaryWindow)?.postPinKeyGuard
        menuBarForKeys = (host as? AuxiliaryWindow)?.menuBarForKeys
        onUserActivity = (host as? AuxiliaryWindow)?.onUserActivity
        closeInnermost = {
            onClose()
            return true
        }
        let content = SettingsPopoverContentView(popover: popover, onClickOutside: onClose)
        content.addSubview(popover)
        contentView = content
        host.addChildWindow(self, ordered: .above)
        if AuxiliaryWindowHost.canPresentWindows() { makeKeyAndOrderFront(nil) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// - Parameter anchor: the button, in `card`.
    func place(at anchor: CGRect, bodySize: CGSize, in card: NSView) {
        guard let host = card.window else { return }
        // The room is the screen, as the card sees it.
        let screen = (host.screen ?? NSScreen.main)?.visibleFrame ?? host.frame.insetBy(dx: -400, dy: -400)
        let room = card.convert(host.convertFromScreen(screen), from: nil).insetBy(dx: 8, dy: 8)
        _ = popover.place(at: anchor, bodySize: bodySize, preferredSide: .bottom, alignment: .start, bounds: room)
        let frame = host.convertToScreen(card.convert(popover.frame, to: nil))
        let topPad = popover.arrowDirection == .top ? Self.arrowSidePad : Self.shadowPad
        let bottomPad = popover.arrowDirection == .bottom ? Self.arrowSidePad : Self.shadowPad
        popover.frame.origin = CGPoint(x: Self.shadowPad, y: topPad)
        let windowFrame = CGRect(
            x: frame.minX - Self.shadowPad,
            y: frame.minY - bottomPad,
            width: frame.width + Self.shadowPad * 2,
            height: frame.height + topPad + bottomPad
        )
        setFrame(windowFrame, display: true)
    }

    /// Another window of Keel has the keyboard: the popover is done.
    override func resignKey() {
        super.resignKey()
        Task { @MainActor [weak self] in
            guard let self, self.parent != nil, let front = NSApplication.shared.keyWindow, front !== self else { return }
            _ = self.closeInnermost?()
        }
    }

    func dismiss() {
        let host = parent, hadKeyboard = isKeyWindow
        host?.removeChildWindow(self)
        orderOut(nil)
        contentView = nil
        if hadKeyboard { host?.makeKey() }
    }
}

@MainActor
private final class SettingsPopoverContentView: KeelFlippedView {
    private weak var popover: KeelPopoverView?
    private let onClickOutside: () -> Void

    init(popover: KeelPopoverView, onClickOutside: @escaping () -> Void) {
        self.popover = popover
        self.onClickOutside = onClickOutside
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let popover, !popover.frame.contains(pt) {
            onClickOutside()
            return
        }
        super.mouseDown(with: event)
    }
}
