import Foundation

extension KeelStore {
    /// Before the first connection, after a reset until the person connects again, and for an account no Gateway answers for, nobody has
    /// told Keel of the account. That is not the same as an account without positions. When a connection is lost, the last figures stay
    /// on show.
    public var isAccountUnknownWithoutConnection: Bool {
        !replayEngine.isReplaying && !connectionState.isConnected
            && (isAwaitingConnectionAfterReset || (liveAccount == nil && (!isStarted || accountDesk.unreachable != nil)))
    }

    /// `Connect` on the Portfolio page.
    public func connectFromPortfolio() async {
        // The second press of an impatient person must not start Keel twice.
        guard !isConnectingFromPortfolio else { return }
        isConnectingFromPortfolio = true
        defer { isConnectingFromPortfolio = false }
        if isStarted || isAwaitingConnectionAfterReset {
            await reconnectNow()
        } else {
            try? await start()
        }
    }
}
