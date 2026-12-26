import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// The window of a set of charts. The tiles take the arrow keys, Return and Delete; every other key does what it does in the
/// main window, for the tile that is selected (`PLAN.md` A30).
@MainActor
final class ChartsWindow: KeelWindow {
    /// The presses of all windows are answered one after the other.
    var keyAnswers: KeyAnswers?
    var postPinKeyGuard: PostPinKeyGuard?
    var menuBarForKeys: (@MainActor () -> NSMenu?)?
    var onUserActivity: (() -> Void)?
    var onUnusedKey: ((NSEvent) -> Void)?
    var onWillDeminiaturize: (() -> Void)?

    override func deminiaturize(_ sender: Any?) {
        onWillDeminiaturize?()
        super.deminiaturize(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp {
            postPinKeyGuard?.noteKeyUp(event)
            super.sendEvent(event)
            return
        }
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if keyAnswers?.isAnswering != true {
                if postPinKeyGuard?.shouldSwallow(event) == true { return }
                keyAnswers?.heldReturn.end()
            } else if postPinKeyGuard?.wouldSwallow(event) != true {
                keyAnswers?.heldReturn.end()
            }
            let handle: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                KeelPressLog.shared.saw(event, in: self)
                self.onUserActivity?()
                self.take(event)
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
        keyAnswers?.heldReturn.end(at: event)
        if event.type == .leftMouseDown {
            KeelPointer.deliverClick(event, in: self) { super.sendEvent(event) }
        } else {
            super.sendEvent(event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if postPinKeyGuard?.wouldSwallow(event) != true {
                keyAnswers?.heldReturn.end()
            }
            if let keyAnswers, keyAnswers.isAnswering, !event.modifierFlags.isDisjoint(with: [.command, .control]) {
                keyAnswers.press { [weak self] in
                    guard let self else { return }
                    if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                    if self.passShortcutToViews(event) { return }
                    if (self.menuBarForKeys?() ?? NSApp.mainMenu)?.performKeyEquivalent(with: event) == true { return }
                    KeelPressLog.shared.saw(event, in: self)
                    self.onUserActivity?()
                    self.take(event)
                }
                return true
            }
            if postPinKeyGuard?.shouldSwallow(event) == true { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func passShortcutToViews(_ event: NSEvent) -> Bool { super.performKeyEquivalent(with: event) }

    private func take(_ event: NSEvent) {
        if event.keyCode == 53, KeelPointer.cancelDrag?() == true { return }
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

/// What a person opens while another window is in front, with a key or from the menu bar, may stand in the main window: an order,
/// a question, a popover, another page, the preview. Then the main window comes forward, so that it is seen. It is so for the
/// chart windows, for Settings, Keyboard Shortcuts and About, and for a main window that lies in the Dock.
@MainActor
final class ChartsWindowKeys {
    /// What stands in front of the main window.
    private enum Front: Equatable {
        case chart(setId: String)
        case auxiliary(id: String)
        case dock
    }

    private struct Shown: Equatable {
        var page: WorkspacePageId
        var subView: TradeSubView
        var symbol: String
        var sheet: String?
        var popover: String?
        var question: ConfirmationAlertOverlay?
        var isPreviewOpen: Bool
        var isWhatIfOpen: Bool
        var isReplaying: Bool
        /// Until the first connection stands, and with another account, Keel chooses the symbol, not the person.
        var isAwaitingFirstConnection: Bool
        var account: AccountNumber?
    }

    private let store: KeelStore
    private weak var mainWindow: NSWindow?
    private weak var page: ChartsPageViewController?
    private var front: Front?
    private var last: Shown?
    private var observer: UUID?

    init(store: KeelStore, mainWindow: NSWindow, page: ChartsPageViewController) {
        self.store = store
        self.mainWindow = mainWindow
        self.page = page
        // Also while the main window is covered and draws nothing.
        observer = store.addObserver(isVisible: { true }, restsWithMainWindow: false) { [weak self] in
            self?.follow()
        }
    }

    func stop() {
        observer.map(store.removeObserver)
        observer = nil
    }

    private var frontNow: Front? {
        if let setId = store.frontPopOutSetId { return .chart(setId: setId) }
        if store.hasSeparateAuxiliaryWindows, let window = store.overlays.auxiliaryWindow { return .auxiliary(id: window.id) }
        return mainWindow?.isMiniaturized == true ? .dock : nil
    }

    private func follow() {
        let overlays = store.overlays
        let now = Shown(
            page: store.navigation.page,
            subView: store.navigation.tradeSubView,
            symbol: store.navigation.activeSymbol,
            sheet: overlays.sheet?.id,
            popover: overlays.popover?.id,
            question: overlays.confirmationAlert,
            isPreviewOpen: overlays.isPeekOpen,
            isWhatIfOpen: store.isWhatIfOpen,
            isReplaying: store.replayEngine.isReplaying,
            isAwaitingFirstConnection: store.isAwaitingFirstConnection,
            account: store.shownAccount
        )
        let frontNow = frontNow
        defer {
            last = now
            front = frontNow
        }
        // Going into the Dock says nothing to the store; another window that comes in front does.
        guard let frontNow, frontNow == front || frontNow == .dock, let last, !store.isLocked else { return }
        // The window in which the person is at work stays in front when Keel itself takes up the first symbol (REH-F6).
        let isKeelsChoice = last.isAwaitingFirstConnection || now.account != last.account
        if now.page != last.page || (now.symbol != last.symbol && !isKeelsChoice) || now.subView != last.subView
            || (now.isWhatIfOpen && !last.isWhatIfOpen)
            || (now.sheet != nil && now.sheet != last.sheet)
            || (now.popover != nil && now.popover != last.popover)
            || (now.question != nil && last.question == nil) {
            store.bringMainWindowForward?()
        } else if case .chart(let setId) = frontNow {
            // A chart window replays the day itself, and the arrow keys of its page walk on through the preview.
            guard now.isPreviewOpen, !last.isPreviewOpen, AuxiliaryWindowHost.canPresentWindows(),
                  let window = page?.popOutWindows[setId]?.window else { return }
            // Behind the chart window, which keeps the keyboard: its arrow keys walk on and the preview follows.
            mainWindow?.order(.below, relativeTo: window.windowNumber)
        } else if (now.isPreviewOpen && !last.isPreviewOpen) || now.isReplaying != last.isReplaying {
            store.bringMainWindowForward?()
        }
    }
}
