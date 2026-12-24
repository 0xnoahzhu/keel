import AppKit
import KeelCore
import KeelDomain

/// Keeps the picture in the Dock in the look Keel has: that of Settings › General › Theme, with Auto that of macOS (`PLAN.md` A86).
@MainActor
final class DockIconFollower {
    private let store: KeelStore
    private let lookOfMacOS: () -> DockIconLook
    private var shown: DockIconLook?
    private var storeObserver: UUID?
    private var macOSObserver: NSKeyValueObservation?

    /// `macOS` is whoever has the look of macOS: the application, in a test any view.
    init<Host: NSObject & NSAppearanceCustomization>(store: KeelStore, macOS: Host) {
        self.store = store
        lookOfMacOS = { DockIconLook(macOS.effectiveAppearance) }
        storeObserver = store.addObserver { [weak self] in self?.follow() }
        macOSObserver = macOS.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        follow()
    }

    func stop() {
        storeObserver.map(store.removeObserver)
        storeObserver = nil
        macOSObserver?.invalidate()
        macOSObserver = nil
    }

    private func follow() {
        let look: DockIconLook = switch store.settings.theme {
        case .auto: lookOfMacOS()
        case .light: .light
        case .dark: .dark
        }
        guard look != shown else { return }
        shown = look
        store.effects.dockIcon.show(look)
    }
}

extension DockIconLook {
    init(_ appearance: NSAppearance) {
        let match = appearance.bestMatch(from: [.aqua, .darkAqua])
        self = match == .darkAqua ? .dark : .light
    }
}
