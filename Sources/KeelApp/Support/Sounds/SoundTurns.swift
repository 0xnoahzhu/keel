import KeelCore

/// Which sounds are heard together (`PLAN.md` A63, 3). It knows the time only from its caller, so tests need no sound and no waiting.
struct SoundTurns {
    enum Answer: Equatable {
        /// The sound begins. When it needs the place of a less serious one, that one ends.
        case begins(ending: KeelSoundCue?)
        /// It still sounds, or fills come so close together that they are one sound.
        case isOneWithTheLast
        /// Two more serious sounds are heard already.
        case givesWay
    }

    /// The most serious first. Lock and unlock stand outside: they always sound, and end nothing.
    static let bySeriousness: [KeelSoundCue] = [
        .marginWarning, .reject, .connectionLost, .optionRisk, .priceAlert, .fill, .order, .systemNotice,
    ]
    static let together = 2
    /// Fills within this time of the first one are one sound, although the sound itself may be shorter.
    static let oneFill = Duration.seconds(1)

    private struct Turn {
        let began: ContinuousClock.Instant
        let ends: ContinuousClock.Instant
    }

    private var turns: [KeelSoundCue: Turn] = [:]

    func sounds(_ cue: KeelSoundCue, at now: ContinuousClock.Instant) -> Bool {
        turns[cue].map { now < $0.ends } ?? false
    }

    func isSilent(at now: ContinuousClock.Instant) -> Bool {
        !turns.values.contains { now < $0.ends }
    }

    mutating func ask(_ cue: KeelSoundCue, lasting length: Duration, at now: ContinuousClock.Instant) -> Answer {
        if let last = turns[cue], now < last.ends || (cue == .fill && now < last.began + Self.oneFill) {
            return .isOneWithTheLast
        }
        var ending: KeelSoundCue?
        if let rank = Self.bySeriousness.firstIndex(of: cue) {
            let heard = Self.bySeriousness.indices.filter { sounds(Self.bySeriousness[$0], at: now) }
            if heard.count >= Self.together, let least = heard.last {
                guard rank < least else { return .givesWay }
                ending = Self.bySeriousness[least]
            }
        }
        if let ending, let turn = turns[ending] {
            turns[ending] = Turn(began: turn.began, ends: now)
        }
        turns[cue] = Turn(began: now, ends: now + length)
        return .begins(ending: ending)
    }

    /// The sound did not begin after all: the next one of its kind is a new one.
    mutating func forget(_ cue: KeelSoundCue) {
        turns[cue] = nil
    }
}
