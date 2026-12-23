import Foundation

extension KeelStore {
    /// Before the first connection, after a reset until the person connects again, and for an account no Gateway answers for, nobody has
    /// told Keel of the account. That is not the same as an account without positions. When a connection is lost, the last figures stay
    /// on show.
    public var isAccountUnknownWithoutConnection: Bool {
        !replayEngine.isReplaying && !connectionState.isConnected
            && (isAwaitingFirstConnection || isAwaitingConnectionAfterReset || (liveAccount == nil && (!isStarted || accountDesk.unreachable != nil)))
    }
}
