import Foundation
import KeelDomain
import KeelWire

/// When IB Gateway last said something, and the question whether it is still there (`A99`).
///
/// A Gateway can hang: its socket stays open and nothing comes any more. Silence alone never counts as that, because a real Gateway is
/// silent for long stretches at night and at weekends. It is asked for its time, and only one that says nothing at all after it was
/// asked is lost.
struct IBLiveness {
    /// Between two questions beside the heartbeat.
    static let pauseSeconds: TimeInterval = 10

    /// The outage begins here.
    private(set) var lastMessage: Date?
    /// Messages of this connection, whatever they were: a slow Gateway that sends prices is alive, however late its answers are.
    private(set) var messages = 0
    /// How many had come when the heartbeat was sent.
    var messagesAtHeartbeat: Int?
    var lastAsked: Date?
    var watch: Task<Void, Never>?
    var question: Task<Void, Never>?

    mutating func hears(at now: Date) {
        lastMessage = now
        messages += 1
    }

    /// The connection is gone, or a new one begins.
    mutating func end() {
        watch?.cancel()
        question?.cancel()
        self = IBLiveness()
    }

    /// Whether prices flow by themselves: from 4:00 AM to 8:00 PM of a trading day. The night and the weekend are quiet hours.
    static func expectsPrices(at now: Date) -> Bool {
        [.pre, .regular, .after].contains(SessionSchedule.usEquities.session(at: now))
    }
}

extension IBClient {
    /// Looks after the silence as long as this connection has a line. With `silenceSeconds` infinite nobody does.
    func watchForSilence() {
        guard configuration.silenceSeconds.isFinite, liveness.watch == nil else { return }
        let (clock, generation) = (self.clock, connectionGeneration)
        liveness.watch = Task { [weak self] in
            while let pause = await self?.lookForSilence(generation: generation) {
                guard (try? await clock.sleep(seconds: pause)) != nil else { return }
            }
        }
    }

    /// Asks when it has been silent for too long. Returns the seconds until the next look, or `nil` when the connection is gone.
    private func lookForSilence(generation: UInt64) -> TimeInterval? {
        guard isStanding(generation) else { return nil }
        guard hasOpenLines else {
            liveness.watch = nil
            return nil
        }
        let limit = configuration.silenceSeconds
        let silence = liveness.lastMessage.map { clock.now.timeIntervalSince($0) } ?? 0
        guard silence >= limit else { return max(0.05, limit - max(0, silence)) }
        if IBLiveness.expectsPrices(at: clock.now) { askWhetherItIsThere("silence") }
        return limit
    }

    /// Sends the heartbeat out of its turn. When nothing at all comes within five seconds after it has left, the Gateway hangs.
    /// While IBKR's servers are away nobody answers questions, and the heartbeat of thirty seconds is enough.
    func askWhetherItIsThere(_ why: String) {
        let now = clock.now
        guard configuration.silenceSeconds.isFinite, state.isConnectedToGateway, state.isUpstreamHealthy, liveness.question == nil else { return }
        if let last = liveness.lastAsked, now.timeIntervalSince(last) < IBLiveness.pauseSeconds { return }
        liveness.lastAsked = now
        let (generation, messages, clock) = (connectionGeneration, liveness.messages, self.clock)
        let wait = configuration.silenceAnswerSeconds
        log.write(.gateway, "asked-whether-there", ["connection": logbook.connection, "why": why, "lastMessage": liveness.lastMessage])
        liveness.question = Task { [weak self] in
            // It may wait behind other messages: the five seconds count from when it has left.
            guard (try? await self?.send(.reqCurrentTime)) != nil, (try? await clock.sleep(seconds: wait)) != nil else {
                await self?.forgetQuestion(generation: generation)
                return
            }
            await self?.answerIsDue(generation: generation, messages: messages)
        }
    }

    private func forgetQuestion(generation: UInt64) {
        if generation == connectionGeneration { liveness.question = nil }
    }

    private func answerIsDue(generation: UInt64, messages: Int) async {
        guard isStanding(generation) else { return }
        liveness.question = nil
        guard liveness.messages == messages else { return }
        await gatewayHangs(missed: 1)
    }
}

extension IBClientError: AnswerlessError {
    public var isAnswerless: Bool {
        switch self {
        case .notConnected, .answerTimedOut, .handshakeTimedOut, .heartbeatTimedOut, .sessionClosed, .transportError: true
        case .classifiedGatewayError(let error): IBBroker.refusal(error).isAnswerless
        default: false
        }
    }
}
