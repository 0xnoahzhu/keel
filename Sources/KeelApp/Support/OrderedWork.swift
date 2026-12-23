import Foundation

/// Answers the events of one press one after the other, in the order in which they came.
///
/// The store answers a press, a drag and a release with `async` functions. A task for each of them may run in any order, and
/// each waits for the store in between: the release of a short press then found no press to end.
@MainActor
final class OrderedWork {
    private var last: Task<Void, Never>?

    func add(_ work: @escaping @MainActor () async -> Void) {
        let former = last
        last = Task { @MainActor in
            await former?.value
            await work()
        }
    }
}
