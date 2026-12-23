import Dispatch
import Foundation
import KeelCore
import KeelDomain

/// The ten sounds of Keel (`PLAN.md` A63). Only the opened app has one: tests and `--snapshot` are silent (Rule 15).
public struct LiveSoundOutput: SoundOutput {
    private let desk: SoundDesk

    public init(log: KeelLog = .silent) {
        self.init(files: { $0.file }, log: log) { OutputUnitSpeaker($0) }
    }

    init(files: @escaping @Sendable (KeelSoundCue) -> URL?, log: KeelLog = .silent, speaker: @escaping @Sendable (SoundMixer) -> any SoundSpeaker) {
        let desk = SoundDesk(files: files, log: log, speaker: speaker)
        self.desk = desk
        Task.detached(priority: .utility) { await desk.prepare() }
    }

    public nonisolated(nonsending) func play(_ cue: KeelSoundCue) async {
        await desk.play(cue, asked: .now)
    }
}

/// Reads the sounds, decides which are heard together, and runs the speaker while there is something to hear.
///
/// It has a queue of its own, since waking the audio device can take a tenth of a second.
actor SoundDesk {
    /// How long the device is kept after the last sound, for what is still on its way to the ear (wireless headphones).
    static let rest = Duration.milliseconds(400)
    /// How many times more it waits for a device that is late. After that the device is gone.
    static let patience = 4

    private nonisolated let queue = DispatchSerialQueue(label: "app.nevorix.keel.sounds", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let files: @Sendable (KeelSoundCue) -> URL?
    private let log: KeelLog
    private let makeSpeaker: @Sendable (SoundMixer) -> any SoundSpeaker
    private let mixer = SoundMixer()
    private lazy var speaker = makeSpeaker(mixer)
    private var samples: [KeelSoundCue: SoundSamples]?
    private var turns = SoundTurns()
    /// The speaker was begun and has not been let go.
    private var isOn = false
    private var said: Set<String> = []

    init(files: @escaping @Sendable (KeelSoundCue) -> URL?, log: KeelLog, speaker: @escaping @Sendable (SoundMixer) -> any SoundSpeaker) {
        self.files = files
        self.log = log
        makeSpeaker = speaker
    }

    /// Reads and decodes all sounds, once. After this nothing is read from the disk.
    func prepare() {
        guard samples == nil else { return }
        var read: [KeelSoundCue: SoundSamples] = [:]
        for cue in KeelSoundCue.allCases {
            do {
                guard let file = files(cue) else { throw SoundSamples.WrongForm(description: "no file") }
                read[cue] = try SoundSamples(contentsOf: file)
            } catch {
                log.failed("read a sound", error, ["cue": cue.rawValue])
            }
        }
        samples = read
        // Without a device now there may be one later: `begin` tries again and is the one that complains.
        _ = speaker.prepare()
    }

    /// Returns when the sound has ended, and at once when it is not heard.
    func play(_ cue: KeelSoundCue, asked: ContinuousClock.Instant) async {
        prepare()
        guard let sound = samples?[cue] else { return }
        switch turns.ask(cue, lasting: sound.length, at: .now) {
        case .isOneWithTheLast: return note(cue, "one-with-the-last", asked)
        case .givesWay: return note(cue, "gives-way", asked)
        case .begins(let ending):
            if let ending { mixer.end(ending) }
        }
        mixer.begin(cue, sound)
        let status = speaker.begin(cue.rawValue)
        guard status == noErr else {
            mixer.clear()
            turns.forget(cue)
            return complain("begin a sound", status)
        }
        isOn = true
        note(cue, "begins", asked)

        try? await Task.sleep(until: .now + sound.length + Self.rest, clock: .continuous)
        // A device that wakes slowly may not have asked for all of it yet: the end of the sound is not cut off.
        for _ in 0 ..< Self.patience where !mixer.isEmpty { try? await Task.sleep(for: Self.rest) }
        // When several sounds end together, one of them lets go.
        guard isOn, turns.isSilent(at: .now - Self.rest) else { return }
        isOn = false
        let ended = speaker.end()
        if ended != noErr { complain("play a sound to its end", ended) }
    }

    /// Which sound was asked for, what became of it, and how long it took until the device was called.
    private func note(_ cue: KeelSoundCue, _ result: String, _ asked: ContinuousClock.Instant) {
        log.write(
            .do, "sound", ["cue": cue.rawValue, "result": result, "took": ContinuousClock.now - asked],
            atMostPerMinute: 10, per: cue.rawValue
        )
    }

    /// Without a device Keel goes on without sound, and says so once in a run.
    private func complain(_ what: String, _ status: OSStatus) {
        guard said.insert(what).inserted else { return }
        log.missed(what, ["status": Int(status)])
    }
}
