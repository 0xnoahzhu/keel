/// Changes that have begun and are not yet on the list for Undo (`A206`, `A207`).
///
/// A change is written to the disk first and can be undone afterwards; the person sees it before that. ⌘Z pressed in between found
/// nothing to undo, or took back an older change. An Undo that is not done counts as well: a second ⌘Z took back the same change again.
///
/// Between `begin` and `end` a change reads the list for Undo again (`KeelStore.refreshUndoSnapshot`).
@MainActor
final class ChangesOnTheWay {
    /// The newest change on the list for Undo.
    var newest: Int?
    private var count = 0
    private var newestBefore: Int?
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    var isEmpty: Bool { count == 0 }

    func begin() {
        if count == 0 { newestBefore = newest }
        count += 1
    }

    func end() {
        count -= 1
        guard count == 0 else { return }
        let ready = waiting
        waiting = []
        for each in ready { each.resume(returning: newest != newestBefore) }
    }

    /// For a change that is followed by something slow: only what is written on the disk may keep an Undo waiting, never an answer of IBKR.
    func during<Result>(_ change: @MainActor () async -> Result) async -> Result {
        begin()
        defer { end() }
        return await change()
    }

    /// Waits until nothing is on its way, and begins at once. False: something was, and it changed nothing on the list for Undo.
    func beginAfterAll() async -> Bool {
        var wasKept = true
        while count > 0 { wasKept = await withCheckedContinuation { waiting.append($0) } }
        begin()
        return wasKept
    }
}
