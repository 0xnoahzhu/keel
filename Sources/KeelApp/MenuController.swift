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
    private var observerToken: UUID?
    private var hasBuiltInitialMenu: Bool = false
    private var lastMenuState: CommandMenuState?
    private var lastLanguage: SupportedLanguage?
    private var lastSections: [MenuSection]?
    private var needsSyncAfterMenuClose: Bool = false

    public var isAnyMenuOpen: Bool {
        openTracker.openMenuCount > 0 || store.overlays.openMenuId != nil
    }

    public init(store: KeelStore, attachToApplicationMenuBar: Bool = false) {
        self.store = store
        self.attachToApplicationMenuBar = attachToApplicationMenuBar
        self.mainMenu = NSMenu()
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
        if !force,
           hasBuiltInitialMenu,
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
           sections == lastSections {
            return
        }

        lastSections = sections
        let built = KeelMenuBuilder.buildMainMenu(sections: sections) { [weak self] commandId in
            guard let self else { return }
            if self.routeNativeEditCommandIfFocusedTextInput(commandId) {
                return
            }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(commandId)
            }
        }
        openTracker.attachRecursively(to: built)
        mainMenu = built
        hasBuiltInitialMenu = true
        menuReplacementCount += 1
        if attachToApplicationMenuBar && NSApplication.shared.activationPolicy() == .regular {
            NSApplication.shared.mainMenu = built
        }
    }

    private func routeNativeEditCommandIfFocusedTextInput(_ commandId: CommandId) -> Bool {
        guard !store.isLocked,
              NSApplication.shared.activationPolicy() == .regular,
              let textView = NSApplication.shared.keyWindow?.firstResponder as? NSTextView else {
            return false
        }
        switch commandId {
        case .cut:
            guard textView.isEditable, textView.selectedRange().length > 0 else { return true }
            textView.cut(nil)
            return true
        case .copy:
            guard textView.selectedRange().length > 0 else { return false }
            textView.copy(nil)
            return true
        case .paste:
            guard textView.isEditable else { return true }
            textView.paste(nil)
            return true
        case .selectAll:
            textView.selectAll(nil)
            return true
        default:
            return false
        }
    }
}
