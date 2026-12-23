import Foundation

/// What IBKR said about an order that it works on, in IBKR's words (399, 404, 2109, 2161 and others).
public struct OrderBrokerNotice: Sendable, Hashable, Codable {
    public let code: Int
    /// As it came, on one line: IBKR breaks some of these messages into three.
    public let message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether the order says the same already, in the line that tells what it waits for.
    public func repeatsWhat(_ order: Order, waitsForAt now: Date) -> Bool {
        let waiting = order.waitingReason(now: now)
        if code == 404 { return waiting?.waitsForLocate == true }
        guard message.localizedCaseInsensitiveContains("will not be placed at the exchange until") else { return false }
        for cause in waiting?.causes ?? [] {
            switch cause {
            case .nextOpen, .auction, .goodAfterTime: return true
            // The message comes before the order has its status: what it is going to wait for shows in its hours.
            case .sending: return !order.effectiveTradingHoursChoice.covers(order.contract.sessionSchedule().session(at: now))
            default: continue
            }
        }
        return false
    }
}
