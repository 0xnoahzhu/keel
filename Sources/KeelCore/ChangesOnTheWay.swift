/// Changes that have begun and are not yet on the list for Undo (`A206`).
///
/// A change is written to the disk first and can be undone afterwards; the person sees it before that. ⌘Z pressed in between found
/// nothing to undo, or took back an older change.
@MainActor
final class ChangesOnTheWay {
    private var count = 0
    private var hasKeptOne = false
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    var isEmpty: Bool { count == 0 }

    func begin() {
        if count == 0 { hasKeptOne = false }
        count += 1
    }

    /// The change is written, and goes onto the list for Undo now.
    func keep() { hasKeptOne = true }

    func end() {
        count -= 1
        guard count == 0 else { return }
        let ready = waiting
        waiting = []
        for each in ready { each.resume(returning: hasKeptOne) }
    }

    /// Waits until nothing is on its way. False: something was, and none of it was kept.
    func wereKept() async -> Bool {
        guard count > 0 else { return true }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
