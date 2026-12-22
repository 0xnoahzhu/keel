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
            Task { @MainActor in
                _ = await self.store.dispatchCommand(commandId)
            }
        }
        mainMenu = built
        if attachToApplicationMenuBar && NSApplication.shared.activationPolicy() == .regular {
            NSApplication.shared.mainMenu = built
        }
    }
}
