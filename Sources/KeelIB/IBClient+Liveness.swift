import Foundation
import KeelDomain
import KeelWire

/// When IB Gateway last said something, and the question whether it is still there (`A99`).
///
/// A Gateway can hang: its socket stays open and nothing comes any more. Silence alone never counts as that, because a real Gateway is
/// silent for long stretches at night and at weekends. It is asked for its time, and only one that says nothing at all after it was
/// asked is lost. When this Mac has just held Keel up, it is asked more than once (`A246`).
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

    /// Sends the heartbeat out of its turn. When nothing at all comes within five seconds after it has left, the Gateway hangs, or is
    /// asked again (`isAskedAgain`).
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
            var asked = 1
            while true {
                await self?.frameConnection?.beginArrivals()
                // It may wait behind other messages: the five seconds count from when it has left.
                guard (try? await self?.send(.reqCurrentTime)) != nil else { break }
                let left = clock.uptime
                guard (try? await clock.sleep(seconds: wait)) != nil else { break }
                let late = clock.uptime - left - wait
                guard await self?.isAskedAgain(generation: generation, messages: messages, asked: asked, late: late) == true else { return }
                asked += 1
            }
            await self?.forgetQuestion(generation: generation)
        }
    }

    private func forgetQuestion(generation: UInt64) {
        if generation == connectionGeneration { liveness.question = nil }
    }

    /// The time for an answer is over. A Gateway that said anything is there. One that said nothing is lost, unless the silence may be
    /// this Mac's own doing (`A246`): then it is asked again, a few times and no more.
    ///
    /// On December 29 and 30, 2026, Keel gave up eleven connections that worked again a second later. Before every one of them the Mac
    /// had held Keel up within the minute.
    private func isAskedAgain(generation: UInt64, messages: Int, asked: Int, late: TimeInterval) async -> Bool {
        guard isStanding(generation) else { return false }
        // A second too late: Keel itself did not get its turn.
        if late >= 1 { configuration.standstill?.ends(at: clock.uptime) }
        let arrivals = liveness.messages == messages ? await frameConnection?.arrivals() : nil
        guard isStanding(generation) else { return false }

        let isThere = liveness.messages != messages
        let heldUp = configuration.standstill?.age(at: clock.uptime)
        let mayBeOurs = heldUp.map { $0 <= configuration.standstillCountsSeconds } == true || (arrivals?.bytes ?? 0) > 0
        let again = !isThere && mayBeOurs && asked <= configuration.silenceMoreQuestions
        if !isThere || asked > 1 {
            log.write(.gateway, "silence-judged", [
                "connection": logbook.connection, "result": isThere ? "there" : again ? "asked-again" : "lost", "asked": asked,
                "sinceStandstill": heldUp, "late": late, "bytesArrived": arrivals?.bytes, "packetsArrived": arrivals?.packets,
                "bytesResent": arrivals?.bytesResent
            ])
        }
        if again {
            liveness.lastAsked = clock.now
            return true
        }
        liveness.question = nil
        if !isThere { await gatewayHangs(missed: asked) }
        return false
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
