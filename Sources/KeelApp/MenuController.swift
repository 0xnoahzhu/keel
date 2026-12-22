import AppKit
import KeelCore
import KeelUI

/// Programmatic macOS 27 main menu bar controller (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, `Simulate`;
/// `PLAN.md` A01, `LIQUID-GLASS-RULES.md` §8, `GLASS-KIT.md` R1 & §6).
///
/// Rebuilds `NSMenu` deterministically from `KeelStore.menus()` via `KeelMenuBuilder` and attaches to `NSApp.mainMenu`
/// strictly in interactive mode (`activationPolicy == .regular`), never showing a system menu bar during headless tests
/// or `--snapshot` runs (`RULES.md` Rule 15, `ANSWERS.md`).
@MainActor
public final class MenuController {
    public let store: KeelStore
    public private(set) var mainMenu: NSMenu

    private let attachToApplicationMenuBar: Bool
    private var observerToken: UUID?

    public init(store: KeelStore, attachToApplicationMenuBar: Bool = false) {
        self.store = store
        self.attachToApplicationMenuBar = attachToApplicationMenuBar
        self.mainMenu = NSMenu()
        rebuildMainMenu()

        observerToken = store.addObserver { [weak self] in
            self?.rebuildMainMenu()
        }
    }

    public func rebuildMainMenu() {
        let sections = store.menus()
        let built = KeelMenuBuilder.buildMainMenu(sections: sections) { [weak self] commandId in
            guard let self else { return }
            if self.routeNativeEditCommandIfFocusedTextInput(commandId) {
                return
            }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(commandId)
            }
        }
        mainMenu = built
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
