import AppKit
import KeelUI
import ObjectiveC

/// Places standard macOS 27 window buttons at `(19, 19)` in the middle of a `52 pt` head via an empty unified `NSToolbar`,
/// and holds the single off-screen traffic-light geometry constant shared by snapshots and tests (`A149`).
///
/// Without a toolbar, macOS 27 uses a `32 pt` transparent title bar and places the close button at `(9, 9)`. Attaching an
/// empty unified toolbar tells macOS itself to use a `52 pt` head and place the buttons at `(19, 19)` without moving any
/// standard button or calling private API. Each window gets its own identifier so hiding one window's toolbar in full screen
/// never affects another window.
@MainActor
enum WindowHeadChrome {
    /// Measured macOS 27 standard close-button origin from the top-left of a unified-toolbar window. The round close of a panel stands
    /// at the same distance and has the same size, so both come from one place.
    static let closeButtonOrigin = CGPoint(x: KeelPanelCloseButton.edgeInset, y: KeelPanelCloseButton.edgeInset)
    /// Standard window button width and height on macOS 27.
    static let buttonDiameter: CGFloat = KeelPanelCloseButton.discSize
    /// Horizontal distance from one standard window button's left edge to the next on macOS 27.
    static let buttonStep: CGFloat = 23
    /// Bounding width of the three standard window buttons (`close`, `miniaturize`, `zoom`).
    static let threeButtonsWidth: CGFloat = buttonStep * 2 + buttonDiameter
    /// Bounding rectangle of the three standard window buttons in top-left window coordinates.
    static let threeButtonsFrame = CGRect(
        origin: closeButtonOrigin,
        size: CGSize(width: threeButtonsWidth, height: buttonDiameter)
    )

    private static let closeColor = KeelTheme.srgb(0xF2, 0x5C, 0x54)
    private static let miniaturizeColor = KeelTheme.srgb(0xFC, 0xBE, 0x1D)
    private static let zoomColor = KeelTheme.srgb(0x28, 0xC1, 0x3C)

    /// Attaches an empty unified `NSToolbar` to `window` so macOS puts its standard buttons in a `52 pt` head without adding
    /// any toolbar background, separator, shadow, context menu, or menu-bar items of its own.
    static func attachEmptyUnifiedToolbar(to window: NSWindow, kind: String) {
        NSWindow.allowsAutomaticWindowTabbing = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none

        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("keel.head.\(kind).\(UUID().uuidString)"))
        toolbar.delegate = EmptyToolbarDelegate.shared
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconOnly
        toolbar.allowsDisplayModeCustomization = false
        window.toolbar = toolbar

        FullScreenToolbarVisibility.attach(to: window)
    }

    /// Draws the single red close dot for off-screen snapshots of close-only auxiliary windows.
    static func drawCloseButton(at origin: CGPoint = closeButtonOrigin) {
        let rect = CGRect(origin: origin, size: CGSize(width: buttonDiameter, height: buttonDiameter))
        KeelDrawing.fillRoundedRect(rect, radius: buttonDiameter * 0.5, color: closeColor)
    }

    /// Draws the three standard window dots for off-screen snapshots.
    static func drawTrafficLights(at origin: CGPoint = closeButtonOrigin, isInactive: Bool = false, theme: KeelTheme) {
        let colors: [NSColor]
        if isInactive {
            let inactiveFill = theme.muted.withAlphaComponent(0.35)
            colors = [inactiveFill, inactiveFill, inactiveFill]
        } else {
            colors = [closeColor, miniaturizeColor, zoomColor]
        }
        for (index, color) in colors.enumerated() {
            let circle = CGRect(
                x: origin.x + CGFloat(index) * buttonStep,
                y: origin.y,
                width: buttonDiameter,
                height: buttonDiameter
            )
            KeelDrawing.fillRoundedRect(circle, radius: buttonDiameter * 0.5, color: color)
        }
    }
}

@MainActor
private final class EmptyToolbarDelegate: NSObject, NSToolbarDelegate {
    static let shared = EmptyToolbarDelegate()

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? { nil }
}

/// Hides the empty toolbar as the window begins entering full screen so macOS does not keep a toolbar standing over Keel's
/// own head, and restores it as the window begins leaving full screen.
@MainActor
private final class FullScreenToolbarVisibility {
    private nonisolated(unsafe) static var associationKey: UInt8 = 0
    private var observers: [any NSObjectProtocol] = []

    static func attach(to window: NSWindow) {
        let holder = FullScreenToolbarVisibility(window: window)
        objc_setAssociatedObject(window, &associationKey, holder, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private init(window: NSWindow) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.willEnterFullScreenNotification, object: window, queue: nil
        ) { [weak window] _ in
            MainActor.assumeIsolated { window?.toolbar?.isVisible = false }
        })
        observers.append(center.addObserver(
            forName: NSWindow.willExitFullScreenNotification, object: window, queue: nil
        ) { [weak window] _ in
            MainActor.assumeIsolated { window?.toolbar?.isVisible = true }
        })
    }

    isolated deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
    }
}
