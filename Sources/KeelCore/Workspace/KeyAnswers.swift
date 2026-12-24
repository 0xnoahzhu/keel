import Foundation

/// Answers the presses of keys one after the other, in the order in which they came (`PLAN.md` A25).
///
/// Most keys are answered at once. Some need the store, the disk or the broker for a moment: whoever takes such a key gives
/// its work to `answer`, and the next press is decided only when that work is done, so that it meets what the first one has
/// changed. Nothing here waits for a person: such work (Touch ID, a file panel) starts a task of its own.
@MainActor
public final class KeyAnswers {
    private var open = 0
    private var waiting: [@MainActor () -> Void] = []
    private var isNextOnItsWay = false
    /// A Return that waits for IBKR, not for its turn. The next press ends it (`PLAN.md` A54).
    public let heldReturn = HeldReturn()
    /// Symbols that are added to a list as soon as IBKR has named them (`A102`).
    let waitingAdds = WaitingAdds()

    public init() {}

    /// Whether an earlier press is still being answered.
    public var isAnswering: Bool { open > 0 || isNextOnItsWay || !waiting.isEmpty }

    /// One press of a key: `press` decides who takes it, at once or when the earlier presses have been answered.
    public func press(_ press: @escaping @MainActor () -> Void) {
        let act = { @MainActor [heldReturn] in
            heldReturn.end()
            press()
        }
        if isAnswering {
            waiting.append(act)
        } else {
            act()
        }
    }

    /// Work that answers a key and takes a moment. The presses that come meanwhile wait for its end.
    @discardableResult
    public func answer(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        open += 1
        return Task { @MainActor in
            await work()
            open -= 1
            next()
        }
    }

    private func next() {
        guard open == 0, !isNextOnItsWay, !waiting.isEmpty else { return }
        isNextOnItsWay = true
        // From the run loop, as AppKit delivers an event itself: a press that opens a menu of macOS runs a loop of its own,
        // and the tasks of the app have to go on in it.
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                self.isNextOnItsWay = false
                guard !self.waiting.isEmpty else { return }
                self.waiting.removeFirst()()
                self.next()
            }
        }
    }
}
