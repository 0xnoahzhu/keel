import AppKit
import KeelCore
import KeelStorage
import KeelUI

/// The window of a set of charts. The tiles take the arrow keys, Return and Delete; every other key does what it does in the
/// main window, for the tile that is selected (`PLAN.md` A30).
@MainActor
final class ChartsWindow: KeelWindow {
    /// The presses of all windows are answered one after the other.
    var keyAnswers: KeyAnswers?
    var onUserActivity: (() -> Void)?
    var onUnusedKey: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            onUserActivity?()
        default:
            break
        }
        if event.type == .keyDown, let keyAnswers {
            keyAnswers.press { [weak self] in self?.take(event) }
        } else {
            super.sendEvent(event)
        }
    }

    private func take(_ event: NSEvent) {
        // Option with an arrow is a shortcut of the menu bar (the trading days), not a step among the tiles.
        if event.modifierFlags.contains(.option), event.modifierFlags.isDisjoint(with: [.command, .control]) {
            onUnusedKey?(event)
        } else {
            super.sendEvent(event)
        }
    }

    /// Nobody in the window used the key.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48 || !event.modifierFlags.isDisjoint(with: [.command, .control]) {
            super.keyDown(with: event)
        } else {
            onUnusedKey?(event)
        }
    }
}

/// What a person opens from a chart window, with a key or from the menu bar, may stand in the main window: an order, a
/// question, a popover, another page, the preview. Then the main window comes forward, so that it is seen.
@MainActor
final class ChartsWindowKeys {
    private struct Shown: Equatable {
        var page: WorkspacePageId
        var symbol: String
        var sheet: String?
        var popover: String?
        var question: ConfirmationAlertOverlay?
        var isPreviewOpen: Bool
    }

    private let store: KeelStore
    private weak var mainWindow: NSWindow?
    private weak var page: ChartsPageViewController?
    private var frontSetId: String?
    private var last: Shown?
    private var observer: UUID?

    init(store: KeelStore, mainWindow: NSWindow, page: ChartsPageViewController) {
        self.store = store
        self.mainWindow = mainWindow
        self.page = page
        // Also while the main window is covered and draws nothing.
        observer = store.addObserver(isVisible: { [weak store] in store?.frontPopOutSetId != nil }, restsWithMainWindow: false) { [weak self] in
            self?.follow()
        }
    }

    func stop() {
        observer.map(store.removeObserver)
        observer = nil
    }

    private func follow() {
        let overlays = store.overlays
        let now = Shown(
            page: store.navigation.page,
            symbol: store.navigation.activeSymbol,
            sheet: overlays.sheet?.id,
            popover: overlays.popover?.id,
            question: overlays.confirmationAlert,
            isPreviewOpen: overlays.isPeekOpen
        )
        defer {
            last = now
            frontSetId = store.frontPopOutSetId
        }
        guard let setId = store.frontPopOutSetId, setId == frontSetId, let last, !store.isLocked else { return }
        if now.page != last.page || now.symbol != last.symbol
            || (now.sheet != nil && now.sheet != last.sheet)
            || (now.popover != nil && now.popover != last.popover)
            || (now.question != nil && last.question == nil) {
            store.bringMainWindowForward?()
        } else if now.isPreviewOpen, !last.isPreviewOpen, AuxiliaryWindowHost.canPresentWindows(),
                  let window = page?.popOutWindows[setId]?.window {
            // Behind the chart window, which keeps the keyboard: its arrow keys walk on and the preview follows.
            mainWindow?.order(.below, relativeTo: window.windowNumber)
        }
    }
}
