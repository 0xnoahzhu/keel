import AppKit

/// For the hidden hand: Keel hangs once for four seconds, five seconds after it has opened, so that the record of a hang can be read
/// (`docs/dev/LOG.md`, section 7). Only a debug build knows the word.
@MainActor
enum HangOnPurpose {
    nonisolated static func isAsked(by argument: String) -> Bool {
#if DEBUG
        argument == "--hang"
#else
        false
#endif
    }

    static func inAWhile() {
        Task {
            try? await Task.sleep(for: .seconds(5))
            hangForFourSeconds()
        }
    }

    @inline(never) private static func hangForFourSeconds() { Thread.sleep(forTimeInterval: 4) }
}
