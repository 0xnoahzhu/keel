import AppKit
import KeelCore
import KeelUI

/// What lies in the main window at this moment, for `KeyRouter`: the shell knows it.
@MainActor
protocol KeyRouterOwner: AnyObject {
    /// What has opened over the lock screen and has fields and buttons of its own.
    var lockDialogForKeys: NSView? { get }
    /// The menu that Keel has drawn over everything else.
    var openMenuForKeys: KeelMenuView? { get }
    /// The question that waits for an answer.
    var questionForKeys: KeelConfirmationAlertView? { get }
    /// The popover, sheet or window that lies on top of the page.
    var topSurfaceForKeys: NSView? { get }
    /// The list, table or grid of the page: it walks when nobody has the keyboard.
    var pageViewForKeys: NSView? { get }
    /// Whether a view belongs to the page or to its preview, and not to the sidebar, the toolbar or the market strip.
    func isOnPageForKeys(_ view: NSView) -> Bool
    /// The menu bar of the app.
    var menuBarForKeys: NSMenu? { get }

    func noteWorkspaceUserActivity()
    func answerLockKey(_ key: KeyInputEvent)
    /// Asks the preview, the alerts and the store.
    func answerPageKey(_ key: KeyInputEvent) async
}

/// A view whose order is changed with Option and the left and right arrow while it has the keyboard, although the menu bar has the
/// same keys for the trading days. Only Tab brings the keyboard there.
@MainActor
protocol OptionArrowUser: NSView {}

/// A form of numbers. A letter that stands in no number is a key of the form, also while one of its fields is edited.
@MainActor
protocol NumberFormKeys: NSView {
    /// True when the form has used the key.
    func takeFromField(_ key: KeyInputEvent) -> Bool
}

/// One press of a key does one thing (`PLAN.md` A25): who takes it is decided before anything acts, and nobody else hears of it.
///
/// 1. The lock screen. 2. An open menu. 3. An open question. 4. The text that is edited: everything but Esc, Tab and what has
/// Command or Control. 5. The menu bar, for keys with Command, Control or Option. 6. The popover, sheet or window on top.
/// 7. The view that has the keyboard. 8. The page: the store with `B`, `S`, `A`, Space, the arrows and Return.
///
/// A view that uses a key handles it in `keyDown`; every other key it passes to `super`. So a key that nobody used climbs to
/// the window, and only there the page is asked.
@MainActor
final class KeyRouter {
    let store: KeelStore
    unowned let window: KeyRoutingWindow
    weak var owner: (any KeyRouterOwner)?

    /// The press that is being decided.
    private var press: NSEvent?
    /// A menu, a question and the lock screen let nothing through to the page.
    private var endsHere = false
    /// The view of the page has been asked already.
    private var hasAskedPage = false

    init(store: KeelStore, window: KeyRoutingWindow) {
        self.store = store
        self.window = window
    }

    // MARK: - A press arrives

    func take(_ event: NSEvent, bypassPostPinGuard: Bool = false) {
        let isForReview = isReturnForReview(event)
        store.keyAnswers.press { [weak self] in
            guard let self, !isForReview || store.overlays.sheet != nil else { return }
            decide(event, bypassPostPinGuard: bypassPostPinGuard)
        }
    }

    /// When Return was last pressed while a review was open.
    private var returnInReview: TimeInterval?

    /// Return in an open review is the review's, and so is a second one right after it, or the same one held down. The answer of IBKR
    /// can close the review in between, and then it would open whatever is selected in the page behind (A87).
    private func isReturnForReview(_ event: NSEvent) -> Bool {
        guard [36, 76].contains(event.keyCode) else { return false }
        let isSecond = returnInReview.map { event.timestamp - $0 < Self.secondReturn } ?? false
        guard store.isOrderReviewOpen || isSecond else { return false }
        returnInReview = event.timestamp
        return true
    }

    private static let secondReturn: TimeInterval = 1

    /// A Return that waits for IB ends with a click. A key ends it in its turn (`KeyAnswers.press`).
    func endHeldReturn(at event: NSEvent) { store.heldReturn.end(at: event) }

    /// `Close Window` with something open over the page.
    func pressEscape() {
        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        )
        if let escape { take(escape, bypassPostPinGuard: true) }
    }

    /// A press with Command or Control, before the views and the menu bar get it. True when it ends here.
    func takeShortcut(_ event: NSEvent) -> Bool {
        if !store.isLocked, !store.postPinKeyGuard.wouldSwallow(event) {
            store.heldReturn.end()
        }
        if store.keyAnswers.isAnswering {
            store.keyAnswers.press { [weak self] in
                guard let self, !self.takeShortcut(event) else { return }
                if self.owner?.menuBarForKeys?.performKeyEquivalent(with: event) == true { return }
                self.decide(event)
            }
            return true
        }
        if !store.isLocked, store.postPinKeyGuard.shouldSwallow(event) { return true }
        KeelPressLog.shared.saw(event, in: window)
        window.onUserActivity?()
        if !store.isLocked, owner?.openMenuForKeys != nil, let key = MainWindowController.convertKeyEvent(event, in: window) {
            // An open menu keeps the shortcuts from the page; Lock, Quit and what else always works still does.
            let command = CommandRouter.match(key, in: store.menus())
            guard let command, command.isAllowedDuringModalSheetOrAlert else { return true }
        }
        return window.passShortcutToViews(event)
    }

    private func decide(_ event: NSEvent, bypassPostPinGuard: Bool = false) {
        if !bypassPostPinGuard, !store.isLocked, store.postPinKeyGuard.shouldSwallow(event) { return }
        KeelPressLog.shared.saw(event, in: window)
        window.onUserActivity?()
        guard let owner, let key = MainWindowController.convertKeyEvent(event, in: window) else {
            window.deliver(event)
            return
        }
        if key.key == .escape, KeelPointer.cancelDrag?() == true { return }
        press = event
        endsHere = true
        hasAskedPage = false
        defer {
            press = nil
            endsHere = false
        }

        if store.isLocked {
            if let dialog = owner.lockDialogForKeys, key.key != .escape || key.isEditingText {
                giveToLockDialog(event, key, dialog)
            } else {
                owner.answerLockKey(key)
            }
            return
        }
        if let menu = owner.openMenuForKeys {
            menu.keyDown(with: event)
            return
        }
        if let question = owner.questionForKeys {
            give(event, key, to: question)
            return
        }
        endsHere = false

        let hasShortcut = !key.modifiers.isDisjoint(with: [.command, .control])
        let surface = owner.topSurfaceForKeys
        let holder = window.firstResponder as? NSView
        let isOutsideSurface = surface.map { holder?.isDescendant(of: $0) != true } ?? false

        if key.isEditingText, !hasShortcut, !isOutsideSurface || store.overlays.sheet == nil {
            if !isOutsideSurface, let form = surface as? any NumberFormKeys, form.takeFromField(key) { return }
            // The field takes it, also with the list of what it has found open below it; what it has no use for, such as Esc, comes back through `fieldPassed`.
            window.deliver(event)
            return
        }
        if key.modifiers.contains(.option), !hasShortcut, !(holder is any OptionArrowUser),
           let command = CommandRouter.match(key, in: store.menus()) {
            store.keyAnswers.answer { [store] in _ = await store.dispatchCommand(command) }
            return
        }
        if let surface, isOutsideSurface {
            if key.key == .tab {
                KeelKeyboard.of(window).move(forward: !key.modifiers.contains(.shift))
            } else {
                surface.keyDown(with: event)
            }
            return
        }
        // While Peek shows a bell list or an open news article, Up and Down stay inside Peek without moving the page behind (`A170`, `A239`).
        if surface == nil,
           store.overlays.isPeekOpen,
           !store.overlays.isPeekMoreMenuOpen,
           (store.isBellPreviewActive || store.isPeekNewsArticleOpen),
           !key.isEditingText,
           !key.isTimelineFocused,
           key.modifiers.isEmpty,
           (key.key == .arrowUp || key.key == .arrowDown) {
            store.keyAnswers.answer { [weak owner] in await owner?.answerPageKey(key) }
            return
        }
        if let holder, holder.isHiddenOrHasHiddenAncestor, key.key != .tab {
            nobodyUsed(event)
            return
        }
        window.deliver(event)
    }

    /// The field and the buttons of `Reset Keel?` have their keys. Nothing else hears them: behind the dialog a digit is a digit of the PIN.
    private func giveToLockDialog(_ event: NSEvent, _ key: KeyInputEvent, _ dialog: NSView) {
        if key.key == .tab {
            KeelKeyboard.of(window).move(forward: !key.modifiers.contains(.shift))
        } else if (window.firstResponder as? NSView)?.isDescendant(of: dialog) == true {
            window.deliver(event)
        }
    }

    /// Return presses the default button and Esc the safe one; the others are reached with Tab and pressed with Space.
    private func give(_ event: NSEvent, _ key: KeyInputEvent, to question: KeelConfirmationAlertView) {
        let isInside = (window.firstResponder as? NSView)?.isDescendant(of: question) == true
        if key.key == .tab {
            KeelKeyboard.of(window).move(forward: !key.modifiers.contains(.shift))
        } else if question.handleKeyEvent(
            keyCode: event.keyCode, modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers, isRepeat: event.isARepeat
        ) {
            return
        } else if isInside, window.firstResponder !== question {
            window.deliver(event)
        }
    }

    // MARK: - A press comes back

    /// The edited field has no use for the press: the popover or sheet around it is asked, then the page.
    func fieldPassed() {
        guard let press else { return }
        if let surface = owner?.topSurfaceForKeys, (window.firstResponder as? NSView)?.isDescendant(of: surface) == true {
            surface.keyDown(with: press)
        } else {
            nobodyUsed(press)
        }
    }

    /// The press has climbed to the window.
    func nobodyUsed(_ event: NSEvent) {
        guard !endsHere, let owner, let key = MainWindowController.convertKeyEvent(event, in: window) else { return }
        if !hasAskedPage, walksPage(key), let view = owner.pageViewForKeys, window.firstResponder !== view {
            hasAskedPage = true
            view.keyDown(with: event)
            return
        }
        store.keyAnswers.answer { [weak owner] in await owner?.answerPageKey(key) }
    }

    /// The arrow keys and Return belong to the list, the table or the grid of the page even when it has no keyboard. What the
    /// preview shows without them (an index of the market strip, a contract of the option chain) is walked by the store.
    private func walksPage(_ key: KeyInputEvent) -> Bool {
        let isWalk = [.arrowUp, .arrowDown, .arrowLeft, .arrowRight, .return].contains(key.key)
            || (store.navigation.page == .portfolio && [.delete, .forwardDelete].contains(key.key) && isKeyboardOnPage)
        guard isWalk, !key.isTimelineFocused, store.overlays.popover == nil, owner?.topSurfaceForKeys == nil else { return false }
        if store.overlays.isPeekOpen, store.isBellPreviewActive || (!store.overlays.isPeekMoreMenuOpen && store.isPeekNewsArticleOpen) { return false }
        if case .index = store.selection, store.overlays.isPeekOpen { return false }
        return store.optionPreview == nil
    }

    /// Delete asks about the chosen order of the page, also from a button of its preview; pressed in the sidebar it means no order.
    private var isKeyboardOnPage: Bool {
        guard let holder = window.firstResponder as? NSView, holder !== window.contentView else { return true }
        return owner?.isOnPageForKeys(holder) == true
    }
}

/// The main window. Every press of a key goes to its `KeyRouter` first.
@MainActor
final class KeyRoutingWindow: KeelWindow {
    var router: KeyRouter?
    var onUserActivity: (() -> Void)?
    /// Closes what lies open over the page; false when nothing does, and then the window itself closes.
    var closeInnermost: (() -> Bool)?
    /// Forwards remaining drag/release events when a docked Peek title-bar drag detaches into `PeekFloatingPanel` mid-drag (`A235`).
    var onDetachedDragEvent: ((NSEvent) -> Bool)?
    /// Cancels an active detached title-bar press/drag if the main window loses key focus (`A235`).
    var onDetachedDragCancel: (() -> Void)?
    /// True while a left-mouse drag/click began on an `NSScroller` (never read from stale `NSApp.currentEvent`).
    private var isTrackingScroller = false

    override func performClose(_ sender: Any?) {
        if closeInnermost?() == true { return }
        super.performClose(sender)
    }

    override func resignKey() {
        isTrackingScroller = false
        onDetachedDragCancel?()
        super.resignKey()
    }

    override func sendEvent(_ event: NSEvent) {
        if let router, router.handleWindowKeyEvent(event) { return }
        KeelPressLog.shared.saw(event, in: self)
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            onUserActivity?()
        default:
            break
        }
        router?.endHeldReturn(at: event)
        switch event.type {
        case .keyDown:
            isTrackingScroller = false
            if let router { router.take(event) } else { deliver(event) }
        case .leftMouseDown:
            let hitView = contentView?.superview.flatMap { frame in
                frame.hitTest(frame.convert(event.locationInWindow, from: nil))
            }
            KeelPointer.deliverClick(event, in: self) {
                if hitView is NSScroller {
                    isTrackingScroller = true
                    KeelPointer.withUserScroll { PortfolioTableView.withUserScroll { deliver(event) } }
                } else {
                    isTrackingScroller = false
                    deliver(event)
                }
            }
        case .leftMouseDragged:
            if onDetachedDragEvent?(event) == true { return }
            if isTrackingScroller {
                KeelPointer.withUserScroll { PortfolioTableView.withUserScroll { deliver(event) } }
            } else {
                deliver(event)
            }
        case .leftMouseUp:
            if onDetachedDragEvent?(event) == true { return }
            if isTrackingScroller {
                isTrackingScroller = false
                KeelPointer.withUserScroll { PortfolioTableView.withUserScroll { deliver(event) } }
            } else {
                deliver(event)
            }
        case .mouseMoved, .rightMouseDown, .otherMouseDown:
            isTrackingScroller = false
            deliver(event)
        case .scrollWheel:
            KeelPointer.withUserScroll { PortfolioTableView.withUserScroll { deliver(event) } }
        default:
            deliver(event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let router, let handled = router.handleWindowKeyEquivalent(event) { return handled }
        KeelPressLog.shared.saw(event, in: self)
        guard event.type == .keyDown, let router, !event.modifierFlags.isDisjoint(with: [.command, .control]) else {
            return super.performKeyEquivalent(with: event)
        }
        onUserActivity?()
        return router.takeShortcut(event)
    }

    /// Gives the event to its view, as AppKit does; a key to the view with the keyboard.
    func deliver(_ event: NSEvent) { super.sendEvent(event) }

    func passShortcutToViews(_ event: NSEvent) -> Bool { super.performKeyEquivalent(with: event) }

    /// Nobody used the press. NSWindow would look for it in the menu bar now, and a key without Command, such as `A`, would act
    /// twice; Tab stays its own.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48 {
            super.keyDown(with: event)
        } else {
            router?.nobodyUsed(event)
        }
    }

    /// Esc in a field that has no use for it.
    override func cancelOperation(_ sender: Any?) { router?.fieldPassed() }

    /// Return in such a field.
    override func insertNewline(_ sender: Any?) { router?.fieldPassed() }
}

extension HeldReturn {
    func end(at event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { end() }
    }
}

extension NSView {
    /// Hides a part of the page. AppKit would hand the keyboard of what is hidden to whatever control comes next, and Space or
    /// Return would press that; nobody has it instead, and the keys belong to the page.
    func hide(_ isGone: Bool) {
        if isGone, !isHidden, let holder = window?.firstResponder as? NSView, holder.isDescendant(of: self) {
            window?.makeFirstResponder(nil)
        }
        isHidden = isGone
    }

    /// For a view that learns only after a moment whether it uses a key: `use` answers, and what it does not use climbs on.
    func answer(_ event: NSEvent, in answers: KeyAnswers, _ use: @escaping @MainActor () async -> Bool) {
        answers.answer { [weak self] in
            if await !use() { self?.nextResponder?.keyDown(with: event) }
        }
    }

    /// A field that is edited passes on the press that it has no use for: Return and the arrows of a form, for example.
    func passKeyOn() { (window as? KeyRoutingWindow)?.router?.fieldPassed() }
}
