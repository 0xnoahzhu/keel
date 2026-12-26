import AppKit
import KeelCore
import KeelUI

/// AppKit event adapter for the shared `PostPinKeyGuard` (`A176`) used by every Keel window:
/// `KeyRoutingWindow`, `AuxiliaryWindow` (incl. `SettingsPopoverWindow`), `ChartsWindow`, and `PeekFloatingPanel`.
extension PostPinKeyGuard {
    static func isCommandQAlone(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let relevant = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard relevant == .command else { return false }
        return event.charactersIgnoringModifiers?.lowercased() == "q"
    }

    private static func keyEventInfo(_ event: NSEvent) -> KeyEventInfo {
        KeyEventInfo(
            keyCode: event.keyCode,
            timestamp: event.timestamp,
            isRepeat: event.isARepeat,
            isCommandQAlone: isCommandQAlone(event)
        )
    }

    func noteKeyDown(_ event: NSEvent) {
        guard event.type == .keyDown, !event.modifierFlags.contains(.command) else { return }
        noteKeyDown(keyCode: event.keyCode)
    }

    func noteKeyUp(_ event: NSEvent) {
        guard event.type == .keyUp else { return }
        noteKeyUp(keyCode: event.keyCode, timestamp: event.timestamp)
    }

    func wouldSwallow(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        return wouldSwallow(Self.keyEventInfo(event))
    }

    func shouldSwallow(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        return shouldSwallow(Self.keyEventInfo(event), eventObject: event)
    }
}

extension KeyRouter {
    /// Intercepts `.keyDown` and `.keyUp` before `KeyRoutingWindow.sendEvent` logs or counts activity,
    /// ending any pending `heldReturn` immediately for keys that are not swallowed, while leaving
    /// mouse and scroll handling in `KeyRoutingWindow.sendEvent` untouched.
    func handleWindowKeyEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyUp:
            store.postPinKeyGuard.noteKeyUp(event)
            return false
        case .keyDown:
            store.postPinKeyGuard.noteKeyDown(event)
            if !store.isLocked {
                if !store.keyAnswers.isAnswering {
                    if store.postPinKeyGuard.shouldSwallow(event) { return true }
                    store.heldReturn.end()
                } else if !store.postPinKeyGuard.wouldSwallow(event) {
                    store.heldReturn.end()
                }
            }
            take(event)
            return true
        default:
            return false
        }
    }

    /// Intercepts `.keyDown` in `KeyRoutingWindow.performKeyEquivalent` so swallowed shortcuts never log,
    /// count as activity, trigger views, reach the menu bar, end `heldReturn`, or beep.
    func handleWindowKeyEquivalent(_ event: NSEvent) -> Bool? {
        guard event.type == .keyDown else { return nil }
        store.postPinKeyGuard.noteKeyDown(event)
        if !event.modifierFlags.isDisjoint(with: [.command, .control]) {
            return takeShortcut(event)
        }
        if !store.isLocked {
            if store.postPinKeyGuard.shouldSwallow(event) { return true }
            store.heldReturn.end()
        }
        return nil
    }
}
