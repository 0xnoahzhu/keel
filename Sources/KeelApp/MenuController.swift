import AppKit
import KeelCore
import KeelUI

@MainActor
private final class MenuBarOpenTracker: NSObject, NSMenuDelegate {
    private(set) var openMenuCount: Int = 0
    var onAllMenusClosed: (@MainActor () -> Void)?

    func attachRecursively(to menu: NSMenu) {
        menu.delegate = self
        for item in menu.items {
            if let sub = item.submenu {
                attachRecursively(to: sub)
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        openMenuCount += 1
    }

    func menuDidClose(_ menu: NSMenu) {
        openMenuCount = max(0, openMenuCount - 1)
        if openMenuCount == 0 {
            onAllMenusClosed?()
        }
    }
}

/// Answers `Undo` and `Redo`: the text that is being edited first, then Keel's own list of changes. NSWindow would answer
/// both itself and offer only what was typed (`A21`).
@MainActor
final class UndoCommandTarget: NSObject, NSMenuItemValidation {
    private weak var store: KeelStore?
    /// What has the keyboard; the tests hand in their own.
    var firstResponder: @MainActor () -> NSResponder? = { NSApplication.shared.keyWindow?.firstResponder }

    init(store: KeelStore) {
        self.store = store
    }

    private var editedText: NSTextView? {
        guard let text = firstResponder() as? NSTextView, text.isEditable else { return nil }
        return text
    }

    @objc func undo(_ sender: Any?) {
        if let text = editedText {
            text.undoManager?.undo()
            store?.log.write(.do, "undo-typing", ["result": "done"])
        } else {
            Task { @MainActor [weak store] in _ = await store?.dispatchCommand(.undo) }
        }
    }

    @objc func redo(_ sender: Any?) {
        if let text = editedText {
            text.undoManager?.redo()
            store?.log.write(.do, "redo-typing", ["result": "done"])
        } else {
            Task { @MainActor [weak store] in _ = await store?.dispatchCommand(.redo) }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let store else { return false }
        let id: CommandId = menuItem.action == CommandId.redo.standardAction ? .redo : .undo
        guard let own = CommandRouter.find(id, in: store.menus()) else { return false }
        if let text = editedText {
            menuItem.title = store.localizer.string(id == .undo ? "menu.item.undo" : "menu.item.redo")
            return (id == .undo ? text.undoManager?.canUndo : text.undoManager?.canRedo) ?? false
        }
        menuItem.title = own.title
        return own.isEnabled
    }
}

/// Programmatic macOS 27 main menu bar controller (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, `Simulate`;
/// `PLAN.md` A01 & A15, `LIQUID-GLASS-RULES.md` §8, `GLASS-KIT.md` R1 & §6).
///
/// Rebuilds `NSMenu` deterministically from `KeelStore.menus()` via `KeelMenuBuilder` only when menu content actually
/// changes and never while a menu is open, attaching to `NSApp.mainMenu` strictly in interactive mode
/// (`activationPolicy == .regular`, `RULES.md` Rule 15).
@MainActor
public final class MenuController {
    public let store: KeelStore
    public private(set) var mainMenu: NSMenu

    /// Count of times `mainMenu` was constructed and installed (`A15` Rule 3 verification).
    public private(set) var menuReplacementCount: Int = 0

    private let attachToApplicationMenuBar: Bool
    private let openTracker = MenuBarOpenTracker()
    let undoTarget: UndoCommandTarget
    /// The windows beside the main one, for the end of the Window menu.
    public var otherWindows: (@MainActor () -> [NSWindow])?
    private var observerToken: UUID?
    private var hasBuiltInitialMenu: Bool = false
    private var lastMenuState: CommandMenuState?
    private var lastLanguage: SupportedLanguage?
    private var lastSections: [MenuSection]?
    private var lastWindowTitles: [String] = []
    private var needsSyncAfterMenuClose: Bool = false

    public var isAnyMenuOpen: Bool {
        openTracker.openMenuCount > 0 || store.overlays.openMenuId != nil
    }

    public init(store: KeelStore, attachToApplicationMenuBar: Bool = false) {
        self.store = store
        self.attachToApplicationMenuBar = attachToApplicationMenuBar
        self.mainMenu = NSMenu()
        self.undoTarget = UndoCommandTarget(store: store)
        openTracker.onAllMenusClosed = { [weak self] in
            // The command that was chosen is sent after its menu has closed: the bar is replaced behind it, not before it.
            Task { @MainActor in
                guard let self, self.needsSyncAfterMenuClose else { return }
                self.syncMainMenuIfNeeded()
            }
        }
        syncMainMenuIfNeeded(force: true)

        observerToken = store.addObserver { [weak self] in
            self?.syncMainMenuIfNeeded()
        }
    }

    /// What cannot be taken back is written in red (Cancel All Orders). Every entry is one item, in the same order.
    static func markDestructive(_ entries: [MenuEntry], in menu: NSMenu) {
        for (entry, item) in zip(entries, menu.items) {
            guard case .item(let command) = entry else { continue }
            if command.isDestructive, command.isEnabled {
                item.attributedTitle = NSAttributedString(string: command.title, attributes: [
                    .foregroundColor: KeelTheme.default.danger, .font: NSFont.menuFont(ofSize: 0)
                ])
            }
            if let more = command.submenu, let submenu = item.submenu { markDestructive(more, in: submenu) }
        }
    }

    public func rebuildMainMenu() {
        syncMainMenuIfNeeded(force: false)
    }

    private func syncMainMenuIfNeeded(force: Bool = false) {
        if hasBuiltInitialMenu && isAnyMenuOpen {
            needsSyncAfterMenuClose = true
            return
        }

        let currentState = store.commandMenuState()
        let currentLanguage = store.localizer.language
        let windows = store.isLocked ? [] : (otherWindows?() ?? [])
        let windowTitles = windows.map(\.title)
        if !force,
           hasBuiltInitialMenu,
           windowTitles == lastWindowTitles,
           currentState == lastMenuState,
           currentLanguage == lastLanguage {
            needsSyncAfterMenuClose = false
            return
        }

        let sections = CommandRouter.menus(for: currentState, localizer: store.localizer)
        store.viewModelBuildCount &+= 1
        lastMenuState = currentState
        lastLanguage = currentLanguage
        needsSyncAfterMenuClose = false

        if !force,
           hasBuiltInitialMenu,
           windowTitles == lastWindowTitles,
           sections == lastSections {
            return
        }

        lastSections = sections
        lastWindowTitles = windowTitles
        let built = KeelMenuBuilder.buildMainMenu(sections: sections, undoTarget: undoTarget, onAccount: { [weak self] number in
            self?.store.chooseAccount(number)
        }) { [weak self] commandId in
            guard let self else { return }
            self.store.keyAnswers.answer {
                _ = await self.store.dispatchCommand(commandId)
            }
        }
        if let index = sections.firstIndex(where: { $0.id == .window }), let menu = built.items[index].submenu {
            // Keel's own main window has its item already. A chosen window comes to the front.
            for window in windows {
                let item = NSMenuItem(title: window.title, action: #selector(NSWindow.makeKeyAndOrderFront(_:)), keyEquivalent: "")
                item.target = window
                menu.addItem(item)
            }
        }
        for (item, section) in zip(built.items, sections) {
            if let menu = item.submenu { Self.markDestructive(section.entries, in: menu) }
        }
        openTracker.attachRecursively(to: built)
        mainMenu = built
        hasBuiltInitialMenu = true
        menuReplacementCount += 1
        if attachToApplicationMenuBar && NSApplication.shared.activationPolicy() == .regular {
            NSApplication.shared.mainMenu = built
        }
    }
}
