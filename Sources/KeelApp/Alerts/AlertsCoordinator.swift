import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// What the New Alert window, the bell's popover and the Notifications page share: one view model of the notifications, one
/// way to open menus, the keys, and where a notification leads.
///
/// The main window makes it when the app starts. From then on the view model listens to the market, so that alerts sound while
/// neither the popover nor the page has ever been open.
@MainActor
public final class AlertsCoordinator {
    public let store: KeelStore
    public let notifications: NotificationsViewModel
    let menus: AlertsMenuPresenter

    /// The window of `⌥⌘A`. Its keys come before those of the popover and the page.
    weak var alertWindow: AlertWindowSheetController?

    private var listeners: [@MainActor () -> Void] = []

    public init(store: KeelStore) {
        self.store = store
        notifications = NotificationsViewModel(store: store)
        menus = AlertsMenuPresenter(store: store)
        notifications.onChange = { [weak self] in
            self?.listeners.forEach { $0() }
        }
        notifications.start()
    }

    /// Stops watching the market for the alerts, when the app quits.
    public func stop() {
        notifications.stop()
        alertWindow?.stop()
    }

    /// Calls `listener` when a filter, a tab or a category changes. Changes of the store come from the store.
    func listen(_ listener: @escaping @MainActor () -> Void) {
        listeners.append(listener)
    }

    // MARK: Destinations

    /// The view model leads to the page; its tab is chosen here.
    func follow(_ destination: NotificationDestination) {
        switch destination {
        case .filled:
            store.selectPortfolioTab(.filled)
        case .orders:
            store.selectPortfolioTab(.orders)
        case .positions:
            store.selectPortfolioTab(.positions)
        case .none, .stopTicket, .optionChain, .chart, .notificationsPage, .dataBudget:
            break
        }
    }

    func openFromPopover(_ id: String) async {
        follow(await notifications.openFromPopover(id))
    }

    /// Opens the destination of a clicked macOS Notification Center banner in Keel (`PLAN.md` A16 §2).
    /// While Keel is locked, leaves the underlying page and selection untouched behind the opaque lock cover (`LOCK-SPEC.md` §3).
    public func openSystemNotification(_ id: String) async {
        guard !store.isLocked else { return }
        guard store.notificationEntries.contains(where: { $0.id == id }) else {
            await store.navigate(to: .notifications)
            return
        }
        let destination = await notifications.openFromPopover(id)
        if destination == .none {
            await store.navigate(to: .notifications)
            store.setSelection(.notification(id: id))
        } else {
            follow(destination)
        }
    }

    /// What the person did with a notice of macOS: a click leads to what it tells of, a button does what the same button in the
    /// bell does. While Keel is locked nothing is changed, and Keel comes forward with its lock screen (`LOCK-SPEC.md` 6). A notice
    /// of an account that is not on show changes nothing either: Keel comes forward and says whose it is.
    public func take(_ answer: NoticeAnswer, comeForward: () -> Void) async {
        if store.turnsAwayNotice(of: answer.account) { return comeForward() }
        switch answer {
        case .open(let id, _):
            comeForward()
            await openSystemNotification(id)
        case .press(let action, let id, _):
            guard !store.isLocked else { return comeForward() }
            guard notifications.hasAlert(ofNotice: id) else { return }
            if action == .moveLevel { comeForward() }
            await notifications.press(action, inNotice: id)
        }
    }

    func perform(_ command: NotificationCommand, on id: String) async {
        follow(await notifications.perform(command, on: id))
    }

    // MARK: Undo

    /// The note that a change in `area` left, ready for the note bar of `place`, or `nil`.
    func noteModel(for area: UndoArea, in place: InlineNotePlace) -> (note: InlineNoteText, model: KeelNoteBarModel)? {
        guard let note = notifications.note(for: area, in: place) else { return nil }
        let tone: KeelNoteTone
        switch store.undoSnapshot.note(for: area)?.kind {
        case .warning: tone = .warning
        case .error: tone = .error
        case .info, nil: tone = .neutral
        }
        return (note, KeelNoteBarModel(
            text: note.text,
            tone: tone,
            undoTitle: note.undoTitle,
            dismissAccessibilityLabel: store.accessibilityLabels.dismissButtonLabel()
        ))
    }

    func undo(_ note: InlineNoteText) {
        Task { @MainActor [store] in
            _ = await store.performUndo(entryId: note.undoEntryId)
        }
    }

    func dismiss(_ note: InlineNoteText) {
        Task { @MainActor [store] in
            await store.dismissInlineNote(in: note.area)
        }
    }

    // MARK: Menus

    func openMenu(for notificationId: String, at point: CGPoint, in view: NSView) {
        let lines = notifications.menu(for: notificationId).map { entry -> AlertsMenuLine in
            switch entry {
            case .separator:
                return .separator
            case .item(let button, let isDestructive):
                return .item(title: button.title, isDestructive: isDestructive, disabledReason: button.offReason) { [weak self] in
                    Task { @MainActor in
                        await self?.perform(button.command, on: notificationId)
                    }
                }
            }
        }
        menus.open(lines, at: point, in: view)
    }

    // MARK: Keys

    /// `KeyDispatchOutcome` has no case for the keys of a page; its callers only ask whether the key was used.
    private static let handled = KeyDispatchOutcome.handledByPeek

    /// Keys of the window, the popover and the page, or `nil` for a key that is none of theirs.
    /// `panel` stands for the preview panel: it is asked after the window, the field and the buttons, and before the lists.
    func handleKey(
        _ event: KeyInputEvent,
        panel: (KeyInputEvent) async -> Bool = { _ in false }
    ) async -> KeyDispatchOutcome? {
        let overlays = store.overlays
        // An open menu, a question and a menu of the menu bar have their own keys.
        guard overlays.contextMenu == nil, overlays.openMenuId == nil, overlays.confirmationAlert == nil else { return nil }
        if event.key == .return || event.key == .space, hasFocusedControl { return Self.handled }
        if let alertWindow, await alertWindow.handleKey(event) {
            return Self.handled
        }
        guard overlays.sheet == nil, overlays.auxiliaryWindow == nil else { return nil }
        if showsLevelField, event.isEditingText || event.key == .escape {
            return await handleLevelKey(event) ? Self.handled : nil
        }
        guard !event.isEditingText else { return nil }
        if await panel(event) { return Self.handled }
        if event.key == .return, event.modifiers.isEmpty {
            return await openSelected() ? Self.handled : nil
        }
        return await notifications.handleKey(event) ? Self.handled : nil
    }

    /// A button or a switch that was reached with Tab: Return and Space press it, and nothing else.
    private var hasFocusedControl: Bool {
        menus.keyboard.owner.map(Self.isControlOfAlerts) ?? false
    }

    static func isControlOfAlerts(_ view: NSView) -> Bool {
        AlertsKeyboard.isPressedByKeys(view) && sequence(first: view, next: \.superview).contains { $0 is AlertsSurfaceView }
    }

    /// Whether the field of `Move Level…` is on the screen: in the popover, or in the reading column of the page.
    private var showsLevelField: Bool {
        guard notifications.levelEditor != nil else { return false }
        return notifications.isPopoverOpen || (store.overlays.popover == nil && store.navigation.page == .notifications)
    }

    /// The popover was closed or the page was left: a level that was not saved goes with it.
    func forgetLevel() {
        guard notifications.levelEditor != nil else { return }
        notifications.cancelMovingLevel()
    }

    /// The field of `Move Level…`: Return moves the alert, Escape leaves only the field.
    private func handleLevelKey(_ event: KeyInputEvent) async -> Bool {
        switch event.key {
        case .return:
            await notifications.commitLevel()
        case .escape:
            notifications.cancelMovingLevel()
        default:
            return false
        }
        return true
    }

    /// Return follows the selected row of the popover, or presses the blue button of the page.
    private func openSelected() async -> Bool {
        if notifications.isPopoverOpen {
            guard notifications.tab == .notifications, let id = notifications.selectedId else { return false }
            await openFromPopover(id)
            return true
        }
        guard store.overlays.popover == nil, store.navigation.page == .notifications, let id = notifications.shownId else {
            return false
        }
        await perform(.primary, on: id)
        return true
    }
}
