import KeelCore
import Synchronization

/// Lays the sounds over each other. The thread of the audio device calls `render`; everything else only says what begins and ends.
///
/// Nothing in `render` waits, reads a file or asks for memory: the lock is held for the few instructions of `begin` and `end`,
/// and the samples live as long as the app.
final class SoundMixer: Sendable {
    private struct Voice {
        let cue: KeelSoundCue
        let samples: SoundSamples
        var next = 0
        /// Frames left until an ended sound is gone; `nil` while it plays.
        var fading: Int?
    }

    /// An ended sound fades for 10 ms: cut off, it would click.
    static let fade = SoundSamples.rate / 100

    private let voices: Mutex<[Voice]>

    init() {
        var room: [Voice] = []
        room.reserveCapacity(4 * KeelSoundCue.allCases.count)
        voices = Mutex(room)
    }

    func begin(_ cue: KeelSoundCue, _ samples: SoundSamples) {
        voices.withLock { $0.append(Voice(cue: cue, samples: samples)) }
    }

    func end(_ cue: KeelSoundCue) {
        voices.withLock { voices in
            for index in voices.indices where voices[index].cue == cue && voices[index].fading == nil {
                voices[index].fading = Self.fade
            }
        }
    }

    /// The device has asked for everything there was.
    var isEmpty: Bool { voices.withLock { $0.isEmpty } }

    /// Takes away what is left, and says whether there was anything: then no device has asked for it.
    @discardableResult
    func clear() -> Bool {
        voices.withLock { voices in
            defer { voices.removeAll(keepingCapacity: true) }
            return !voices.isEmpty
        }
    }

    /// Fills `output`, left and right in turn.
    func render(into output: UnsafeMutableBufferPointer<Float>) {
        output.update(repeating: 0)
        voices.withLock { voices in
            guard !voices.isEmpty else { return }
            for index in voices.indices {
                Self.add(&voices[index], to: output)
            }
            voices.removeAll { $0.next >= $0.samples.frames || $0.fading == 0 }
        }
        for index in output.indices {
            output[index] = min(max(output[index], -1), 1)
        }
    }

    private static func add(_ voice: inout Voice, to output: UnsafeMutableBufferPointer<Float>) {
        let start = voice.next
        var frames = min(output.count / 2, voice.samples.frames - start)
        if let left = voice.fading { frames = min(frames, left) }
        voice.samples.values.withUnsafeBufferPointer { values in
            for frame in 0 ..< frames {
                let gain = voice.fading.map { Float($0 - frame) / Float(fade) } ?? 1
                output[2 * frame] += gain * values[2 * (start + frame)]
                output[2 * frame + 1] += gain * values[2 * (start + frame) + 1]
            }
        }
        voice.next += frames
        if let left = voice.fading { voice.fading = left - frames }
    }
}
