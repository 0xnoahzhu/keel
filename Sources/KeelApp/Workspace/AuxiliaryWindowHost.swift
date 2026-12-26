import AppKit
import KeelCore
import KeelUI

/// What Settings, Keyboard Shortcuts and About need of their card when it is the content of a real window: macOS draws the
/// frame and the three buttons then.
@MainActor
protocol AuxiliaryCard: NSView {
    var isInOwnWindow: Bool { get set }
}

/// A real window around one of the three cards.
@MainActor
class AuxiliaryWindow: KeelWindow {
    var onUserActivity: (() -> Void)?
    /// Closes what lies open inside the window; false when nothing did, and then the window itself closes.
    var closeInnermost: (() -> Bool)?
    var answers: KeyAnswers?
    var postPinKeyGuard: PostPinKeyGuard?
    var menuBarForKeys: (@MainActor () -> NSMenu?)?
    var onWillDeminiaturize: (() -> Void)?

    override func deminiaturize(_ sender: Any?) {
        onWillDeminiaturize?()
        super.deminiaturize(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp {
            postPinKeyGuard?.noteKeyUp(event)
            deliver(event)
            return
        }
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if answers?.isAnswering != true {
                if postPinKeyGuard?.shouldSwallow(event) == true { return }
                answers?.heldReturn.end()
            } else if postPinKeyGuard?.wouldSwallow(event) != true {
                answers?.heldReturn.end()
            }
            let handle: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                KeelPressLog.shared.saw(event, in: self)
                self.onUserActivity?()
                self.deliver(event)
            }
            // In the order in which they were pressed (`KeyAnswers`), like the keys of the main window.
            if let answers { answers.press(handle) } else { handle() }
            return
        }
        KeelPressLog.shared.saw(event, in: self)
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            onUserActivity?()
        default:
            break
        }
        answers?.heldReturn.end(at: event)
        switch event.type {
        case .leftMouseDown:
            KeelPointer.deliverClick(event, in: self) { deliver(event) }
        default:
            deliver(event)
        }
    }

    private func deliver(_ event: NSEvent) { super.sendEvent(event) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            postPinKeyGuard?.noteKeyDown(event)
            if postPinKeyGuard?.wouldSwallow(event) != true {
                // A shortcut ends it immediately when pressed, like every other non-swallowed key.
                answers?.heldReturn.end()
            }
            if let answers, answers.isAnswering, !event.modifierFlags.isDisjoint(with: [.command, .control]) {
                answers.press { [weak self] in
                    guard let self else { return }
                    if self.postPinKeyGuard?.shouldSwallow(event) == true { return }
                    if self.passShortcutToViews(event) { return }
                    if (self.menuBarForKeys?() ?? NSApp.mainMenu)?.performKeyEquivalent(with: event) == true { return }
                    KeelPressLog.shared.saw(event, in: self)
                    self.onUserActivity?()
                    self.deliver(event)
                }
                return true
            }
            if postPinKeyGuard?.shouldSwallow(event) == true { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func passShortcutToViews(_ event: NSEvent) -> Bool { super.performKeyEquivalent(with: event) }

    override func performClose(_ sender: Any?) {
        if closeInnermost?() == true { return }
        super.performClose(sender)
    }

    /// A key that nothing in the window wanted. Esc closes; the keys of the main window do nothing here.
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: cancelOperation(nil)
        case 48: super.keyDown(with: event)
        default: break
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if KeelPointer.cancelDrag?() == true { return }
        if closeInnermost?() == true { return }
        close()
    }
}

/// Settings, Keyboard Shortcuts and About as windows of their own in the opened app (`PLAN.md` A21 point 5): they are moved
/// and closed like any window, stay open behind the main window and stand in the Window menu. The store knows which are
/// open and which one is in front; pictures and tests draw the same cards inside the main window instead.
@MainActor
final class AuxiliaryWindowHost: NSObject, NSWindowDelegate {
    struct Content {
        let id: String
        let card: any AuxiliaryCard
        let title: @MainActor () -> String
        var closeInnermost: @MainActor () -> Bool = { false }
        var onClosed: @MainActor () -> Void = {}
        var onUserActivity: @MainActor () -> Void = {}
    }

    private let store: KeelStore
    private let contents: [Content]
    private weak var mainWindow: NSWindow?
    private(set) var windows: [String: AuxiliaryWindow] = [:]
    /// Remembers the last user-positioned origin so reopening an auxiliary window restores its place without retaining a closed `NSWindow`.
    private var lastOrigins: [String: CGPoint] = [:]
    /// Pending 1-second delayed teardown tasks after closing so fade-out finishes and quick reopen reuses the same window (`A138`).
    private var closingTasks: [String: Task<Void, Never>] = [:]
    /// The windows that are open and not hidden by the lock.
    private(set) var shownIds: Set<String> = []
    private var lastFrontId: String?
    private var keyObserver: (any NSObjectProtocol)?
    var windowOrder = WindowOrderSystem.live()
    weak var lockCoordinator: LockWindowCoordinator?
    var menuBar: (@MainActor () -> NSMenu?)?

    init(store: KeelStore, mainWindow: NSWindow?, contents: [Content]) {
        self.store = store
        self.mainWindow = mainWindow
        self.contents = contents
        super.init()
        store.hasSeparateAuxiliaryWindows = true
        for content in contents {
            content.card.isInOwnWindow = true
        }
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { self?.becameKey(window) }
        }
    }

    func stop() {
        keyObserver.map(NotificationCenter.default.removeObserver)
        keyObserver = nil
        for task in closingTasks.values { task.cancel() }
        closingTasks.removeAll()
        for window in windows.values {
            window.delegate = nil
            window.orderOut(nil)
            window.contentView = nil
        }
        windows.removeAll()
        shownIds.removeAll()
    }

    /// The cards, also those that are closed at the moment.
    var cards: [NSView] { contents.map { $0.card as NSView } }

    /// The open windows in a steady order, for the Window menu.
    var openWindows: [NSWindow] {
        contents.compactMap { store.auxiliaryWindow($0.id) == nil ? nil : windows[$0.id] }
    }

    /// Open auxiliary windows paired with their store identifiers, in content order.
    var openWindowEntries: [(id: String, window: AuxiliaryWindow)] {
        contents.compactMap { content in
            guard store.auxiliaryWindow(content.id) != nil, let window = windows[content.id] else { return nil }
            return (content.id, window)
        }
    }

    func markHiddenByLock(_ id: String) {
        shownIds.remove(id)
    }

    func markRestoredAfterUnlock(_ id: String) {
        shownIds.insert(id)
        lastFrontId = store.overlays.auxiliaryWindow?.id
    }

    /// When the main window holds the keyboard after unlock, align the store's front-window flags with it
    /// without moving any restored window or making an auxiliary window key.
    func syncKeyboardWithMainWindowAfterUnlock() {
        guard !store.isLocked else { return }
        if store.overlays.auxiliaryWindow != nil {
            store.auxiliaryWindowLeftFront()
        }
        if store.frontPopOutSetId != nil {
            store.setFrontPopOut(setId: nil)
        }
        lastFrontId = store.overlays.auxiliaryWindow?.id
    }

    /// Opens, closes and names the windows as the store has them.
    func sync(appearance: NSAppearance?) {
        if store.isLocked {
            lockCoordinator?.handleLockIfNeeded()
        }
        let front = store.isLocked ? nil : store.overlays.auxiliaryWindow?.id
        for content in contents {
            let isOpen = store.auxiliaryWindow(content.id) != nil
            if !isOpen {
                if let existing = windows[content.id] {
                    lastOrigins[content.id] = existing.frame.origin
                    shownIds.remove(content.id)
                    windowOrder.orderOut(existing)
                    scheduleRelease(of: content.id)
                }
                continue
            }
            closingTasks.removeValue(forKey: content.id)?.cancel()
            let window = windows[content.id] ?? makeWindow(for: content)
            window.title = content.title()
            window.appearance = appearance
            if store.isLocked || lockCoordinator?.isLockedCycleActive != true {
                LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: store.isLocked, windowOrder: windowOrder)
            }
            if store.isLocked {
                // The lock hides them, Settings shows the account; minimized windows stay minimized with hidden content.
                if !windowOrder.isMiniaturized(window), shownIds.remove(content.id) != nil {
                    windowOrder.orderOut(window)
                }
            } else if lockCoordinator?.isLockedCycleActive == true {
                // Restored together with chart windows in one pass by `LockWindowCoordinator`.
            } else if front == content.id, lastFrontId != front || !shownIds.contains(content.id) {
                shownIds.insert(content.id)
                if windowOrder.isMiniaturized(window) { windowOrder.deminiaturize(window) }
                present(window, asKey: true)
            } else if !windowOrder.isMiniaturized(window), shownIds.insert(content.id).inserted {
                present(window, asKey: false)
            }
        }
        if lockCoordinator?.isLockedCycleActive != true {
            lastFrontId = front
        }
    }

    private func scheduleRelease(of id: String) {
        guard closingTasks[id] == nil else { return }
        let clock = store.clock
        closingTasks[id] = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(for: .seconds(1))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.closingTasks.removeValue(forKey: id)
            guard self.store.auxiliaryWindow(id) == nil,
                  let existing = self.windows.removeValue(forKey: id) else { return }
            self.lastOrigins[id] = existing.frame.origin
            existing.delegate = nil
            existing.contentView = nil
        }
    }

    private func makeWindow(for content: Content) -> AuxiliaryWindow {
        let size = content.card.frame.size
        let window = AuxiliaryWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        WindowHeadChrome.attachEmptyUnifiedToolbar(to: window, kind: content.id)
        window.backgroundColor = KeelTheme.default.background  // before the first drawing
        // These windows are only ever closed: the two buttons that would never work are not drawn (the owner, 2026-12-24).
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        window.title = content.title()
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true // Keel lists its windows itself (`MenuController`).
        window.contentView = content.card
        window.setContentSize(size)
        window.delegate = self
        window.closeInnermost = content.closeInnermost
        window.answers = store.keyAnswers
        window.postPinKeyGuard = store.postPinKeyGuard
        window.menuBarForKeys = { [weak self] in self?.menuBar?() }
        window.onUserActivity = content.onUserActivity
        window.onWillDeminiaturize = { [weak self, weak window] in
            guard let self, let window else { return }
            if let coordinator = self.lockCoordinator {
                coordinator.handleWillDeminiaturize(window: window, isLocked: self.store.isLocked)
            } else {
                LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: self.store.isLocked, windowOrder: self.windowOrder)
            }
        }
        LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: store.isLocked, windowOrder: windowOrder)
        if let saved = lastOrigins[content.id] {
            window.setFrameOrigin(saved)
        } else if let main = mainWindow?.frame {
            window.setFrameOrigin(CGPoint(x: (main.midX - size.width / 2).rounded(), y: (main.midY - size.height / 2).rounded()))
        } else {
            window.center()
        }
        windows[content.id] = window
        return window
    }

    /// Tests and pictures never put a window on the screen (Rule 15).
    static func canPresentWindows() -> Bool {
        NSApplication.shared.activationPolicy() == .regular && !OffscreenRenderer.isRenderingOffscreen
    }

    private func present(_ window: NSWindow, asKey: Bool) {
        LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: store.isLocked, windowOrder: windowOrder)
        guard windowOrder.canOrderWindows() else { return }
        if asKey {
            windowOrder.makeKeyAndOrderFront(window)
        } else {
            windowOrder.orderFront(window)
        }
    }

    // MARK: What the Person Does With the Windows

    /// Another window of Keel has the keyboard now.
    func becameKey(_ window: NSWindow?) {
        guard let window, !store.isLocked else { return }
        if let id = windows.first(where: { $0.value === window })?.key {
            lastFrontId = id
            store.setFrontPopOut(setId: nil)
            store.auxiliaryWindowCameToFront(id)
        } else if let popOut = window.windowController as? ChartPopoutWindowController {
            store.auxiliaryWindowLeftFront()
            store.setFrontPopOut(setId: popOut.setId)
        } else if window === mainWindow {
            store.auxiliaryWindowLeftFront()
            store.setFrontPopOut(setId: nil)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? AuxiliaryWindow else { return }
        if store.isLocked {
            LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: true, windowOrder: windowOrder)
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? AuxiliaryWindow,
              let id = windows.first(where: { $0.value === window })?.key else { return }
        if let lockCoordinator {
            _ = lockCoordinator.handleDeminiaturizedIfLocked(id: .auxiliary(id), window: window, isLocked: store.isLocked)
        } else {
            LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: store.isLocked, windowOrder: windowOrder)
            if store.isLocked {
                shownIds.remove(id)
                windowOrder.orderOut(window)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let id = windows.first(where: { $0.value === notification.object as? NSWindow })?.key else { return }
        shownIds.remove(id)
        store.heldReturn.end()
        contents.first { $0.id == id }?.onClosed()
        store.closeAuxiliaryWindow(id)
    }
}
