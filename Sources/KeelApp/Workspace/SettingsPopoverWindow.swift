import AppKit
import KeelUI

/// The popover of a card in a window of its own. It opens below its button even where the card ends, as a popover of macOS
/// does (`PLAN.md` A69). It lies on the card's window, goes with it and gives the keyboard back when it closes.
@MainActor
final class SettingsPopoverWindow: AuxiliaryWindow {
    private let popover: KeelPopoverView

    init(popover: KeelPopoverView, of host: NSWindow, onClose: @escaping () -> Void) {
        self.popover = popover
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        appearance = host.appearance
        answers = (host as? AuxiliaryWindow)?.answers
        onUserActivity = (host as? AuxiliaryWindow)?.onUserActivity
        closeInnermost = {
            onClose()
            return true
        }
        let content = KeelFlippedView()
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
        popover.frame.origin = .zero
        setFrame(frame, display: true)
        invalidateShadow()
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
