import Foundation

/// One message for the last minutes. What it says is cleaned before it is handed over: a frame by whoever can read it, fields by the
/// keeper, by the same rules as the log.
public struct LastMinutesMessage: Sendable {
    public enum Direction: UInt8, Sendable, Hashable, CaseIterable {
        /// From IB Gateway.
        case `in` = 1
        /// To IB Gateway.
        case out = 2
        /// An event of a broker that has no messages: the simulated one.
        case event = 3
    }

    public enum Content: Sendable {
        /// The bytes of a message as IB sends them, without their length in front.
        case frame(Data, serverVersion: Int)
        /// Made on the keeper's own thread.
        case fields(String, @Sendable () -> LogFields)
    }

    public let time: Date
    public let direction: Direction
    /// The number of the connection in this run.
    public let connection: Int
    public let content: Content

    public init(time: Date = SystemClock().now, direction: Direction, connection: Int, content: Content) {
        self.time = time
        self.direction = direction
        self.connection = connection
        self.content = content
    }
}

/// Where the last minutes are kept complete: `LastMinutes` in `KeelStorage`. Both calls return at once and never fail.
public protocol LastMinutesKeeper: AnyObject, Sendable {
    func keep(_ message: LastMinutesMessage)
    /// Copies what is kept at the moment, so that later messages cannot drive it out.
    func putAside(why reason: String, _ fields: LogFields)
}
