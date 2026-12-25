import AVFAudio
import Foundation
import KeelTestSupport
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// The files of the ten sounds, measured. Nothing here is ever heard: the files are read, no speaker is made.
@Suite("A63: the files of the sounds")
struct SoundFileTests {
    /// What the sounds keep to: one to three plain strokes each, and since the set of glass and water a soft end. Another set could take their place (`design/sounds/README.md`).
    private struct Limits {
        /// Milliseconds until it is 40 dB below its peak for good.
        let audible: ClosedRange<Double>
        /// Highest momentary loudness (400 ms), in LUFS. A short sound with silence behind it measures low.
        let loudness: ClosedRange<Double>
    }

    private static let limits: [KeelSoundCue: Limits] = [
        .lock: Limits(audible: 40 ... 320, loudness: -30 ... -24),
        .unlock: Limits(audible: 40 ... 320, loudness: -30 ... -24),
        .order: Limits(audible: 20 ... 320, loudness: -36 ... -30),
        .systemNotice: Limits(audible: 20 ... 520, loudness: -32 ... -26),
        .fill: Limits(audible: 20 ... 750, loudness: -28 ... -22),
        .reject: Limits(audible: 100 ... 700, loudness: -27 ... -20),
        .optionRisk: Limits(audible: 100 ... 700, loudness: -26 ... -19),
        .connectionLost: Limits(audible: 100 ... 700, loudness: -26 ... -19),
        .priceAlert: Limits(audible: 100 ... 700, loudness: -28 ... -21),
        .marginWarning: Limits(audible: 100 ... 700, loudness: -22 ... -15),
    ]
    /// The measure of this test is a simple one.
    private static let loudnessTolerance = 1.5
    private static let highestTruePeak = -4.5
    private static let latestBeginning = 5.0
    private static let silentEnd = 5.0
    /// -90 dB: nothing of it is left in 16 bits.
    private static let silence: Float = 0.000_03

    @Test("every cue has a file: Apple Lossless, 48 kHz, stereo, and its length, loudness and peak are in the limits", arguments: KeelSoundCue.allCases)
    func file(cue: KeelSoundCue) throws {
        let file = try #require(cue.file)
        // The file has to live as long as the description that is read out of it.
        let audio = try AVAudioFile(forReading: file)
        let format = withExtendedLifetime(audio) { $0.fileFormat.streamDescription.pointee }
        #expect(format.mFormatID == kAudioFormatAppleLossless)
        #expect(format.mSampleRate == 48_000)
        #expect(format.mChannelsPerFrame == 2)

        let limits = try #require(Self.limits[cue])
        let sound = try SoundSamples(contentsOf: file)
        let measure = SoundMeasure(sound)
        #expect(measure.begins <= Self.latestBeginning)
        #expect(limits.audible.contains(measure.audible), "\(cue) is heard for \(measure.audible) ms")
        #expect(measure.highest(inTheLast: Self.silentEnd) < Self.silence)
        #expect(measure.truePeak <= Self.highestTruePeak, "\(cue) peaks at \(measure.truePeak) dBTP")
        let loudness = measure.loudness
        #expect(
            loudness > limits.loudness.lowerBound - Self.loudnessTolerance && loudness < limits.loudness.upperBound + Self.loudnessTolerance,
            "\(cue): \(loudness) LUFS"
        )
    }

    @Test("no two sounds are the same, and no other file stands beside them")
    func different() throws {
        let files = try KeelSoundCue.allCases.map { try #require($0.file) }
        #expect(try Set(files.map { try SoundSamples(contentsOf: $0).values }).count == 10)
        let beside = try FileManager.default.contentsOfDirectory(atPath: files[0].deletingLastPathComponent().path)
        #expect(Set(beside) == Set(KeelSoundCue.allCases.map { "\($0.rawValue).caf" }))
    }

    @Test("the measure itself: a tone of 997 Hz at -20 dB on both sides is -20 LUFS and -20 dBTP")
    func measureIsRight() {
        let tone = (0 ..< 48_000).flatMap { frame -> [Float] in
            let value = 0.1 * Float(sin(2 * Double.pi * 997 * Double(frame) / 48_000))
            return [value, value]
        }
        let measure = SoundMeasure(SoundSamples(values: tone))
        #expect(abs(measure.loudness + 20) < 0.2, "\(measure.loudness)")
        #expect(abs(measure.truePeak + 20) < 0.2, "\(measure.truePeak)")
        #expect(measure.audible > 999)
    }

    @Test("nothing in the sources plays a sound that macOS brings along")
    func noSoundOfMacOS() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var read = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            read += 1
            for name in ["NSSound", "AudioServicesPlay", "NSBeep", "UNNotificationSound"] {
                #expect(!text.contains(name), "\(name) in \(file.lastPathComponent)")
            }
        }
        #expect(read > 100)
    }
}

/// Which sounds are heard together, and what Keel does without a device. The speaker of these tests is silent.
@Suite("A63: the sounds together")
struct SoundTurnsTests {
    private let start = ContinuousClock.now

    private func length(_ cue: KeelSoundCue) throws -> Duration {
        try SoundSamples(contentsOf: #require(cue.file)).length
    }

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }

    @Test("ten fills within a second are one sound; a rejection among them is heard over it, and a margin warning after it ends the fill")
    func burst() {
        var turns = SoundTurns()
        var heard: [String] = []
        func ask(_ cue: KeelSoundCue, _ time: Int) {
            // A length of its own: the rule has to hold for longer sounds than the ones in the app today.
            if case .begins(let ending) = turns.ask(cue, lasting: .milliseconds(600), at: at(time)) {
                heard.append("\(cue) at \(time)" + (ending.map { ", ends \($0)" } ?? ""))
            }
        }
        for fill in 0 ..< 10 {
            ask(.fill, fill * 99)
            if fill == 3 { ask(.reject, 310) }
            if fill == 4 { ask(.marginWarning, 420) }
        }
        #expect(heard == ["fill at 0", "reject at 310", "marginWarning at 420, ends fill"])
        ask(.fill, 3_000)
        #expect(heard.last == "fill at 3000")
    }

    @Test("a cue that still sounds is not begun again; afterwards it is")
    func again() {
        for cue in KeelSoundCue.allCases {
            var turns = SoundTurns()
            #expect(turns.ask(cue, lasting: .milliseconds(1_200), at: at(0)) == .begins(ending: nil))
            #expect(turns.ask(cue, lasting: .milliseconds(1_200), at: at(1_199)) == .isOneWithTheLast)
            #expect(turns.ask(cue, lasting: .milliseconds(1_200), at: at(1_200)) == .begins(ending: nil))
        }
    }

    @Test("of three the two more serious ones are heard, whichever comes last")
    func threeAreTwo() {
        let order: [KeelSoundCue] = [.marginWarning, .reject, .connectionLost, .optionRisk, .priceAlert, .fill, .order, .systemNotice]
        for (rank, last) in order.enumerated() {
            for first in order where first != last {
                for second in order where second != last && second != first {
                    var turns = SoundTurns()
                    #expect(turns.ask(first, lasting: .seconds(1), at: at(0)) == .begins(ending: nil))
                    #expect(turns.ask(second, lasting: .seconds(1), at: at(10)) == .begins(ending: nil))
                    let least = order.lastIndex { $0 == first || $0 == second }!
                    let answer = turns.ask(last, lasting: .seconds(1), at: at(20))
                    #expect(answer == (rank < least ? .begins(ending: order[least]) : .givesWay))
                    #expect(order.filter { turns.sounds($0, at: at(30)) }.count == 2)
                }
            }
        }
    }

    @Test("lock and unlock sound beside two others, end nothing and take no place")
    func lockAlwaysSounds() {
        var turns = SoundTurns()
        for (index, cue) in [KeelSoundCue.marginWarning, .reject, .lock, .unlock].enumerated() {
            #expect(turns.ask(cue, lasting: .seconds(1), at: at(index)) == .begins(ending: nil), "\(cue)")
        }
        var others = SoundTurns()
        for (index, cue) in [KeelSoundCue.lock, .unlock, .fill, .order].enumerated() {
            #expect(others.ask(cue, lasting: .seconds(1), at: at(index)) == .begins(ending: nil), "\(cue)")
        }
    }

    // MARK: The mixer

    private func rendered(_ mixer: SoundMixer, _ frames: Int) -> [Float] {
        var output = [Float](repeating: 9, count: frames * 2)
        output.withUnsafeMutableBufferPointer { mixer.render(into: $0) }
        return output
    }

    private func flat(_ value: Float, frames: Int) -> SoundSamples { SoundSamples(values: Array(repeating: value, count: frames * 2)) }

    @Test("the mixer plays a sound bit for bit, lays two over each other, and is silent afterwards")
    func mixing() throws {
        let mixer = SoundMixer()
        #expect(rendered(mixer, 8).allSatisfy { $0 == 0 })
        let lock = try SoundSamples(contentsOf: #require(KeelSoundCue.lock.file))
        mixer.begin(.lock, lock)
        var output: [Float] = []
        while output.count < lock.values.count { output += rendered(mixer, 256) }
        #expect(Array(output.prefix(lock.values.count)) == lock.values)
        #expect(output.dropFirst(lock.values.count).allSatisfy { $0 == 0 })
        #expect(!mixer.clear())

        mixer.begin(.fill, flat(0.25, frames: 12))
        mixer.begin(.reject, flat(0.5, frames: 8))
        #expect(rendered(mixer, 16) == Array(repeating: 0.75, count: 16) + Array(repeating: 0.25, count: 8) + Array(repeating: 0, count: 8))
        mixer.begin(.fill, flat(0.75, frames: 4))
        mixer.begin(.reject, flat(0.75, frames: 4))
        #expect(rendered(mixer, 4).allSatisfy { $0 == 1 })
    }

    @Test("a sound that is ended fades within 10 ms, without a step that would click")
    func fading() {
        let mixer = SoundMixer()
        mixer.begin(.fill, flat(0.5, frames: 48_000))
        _ = rendered(mixer, 100)
        mixer.end(.fill)
        let output = rendered(mixer, 300) + rendered(mixer, 300)
        #expect(output[0] == 0.5)
        #expect(zip(output, output.dropFirst()).allSatisfy { $0 >= $1 && $0 - $1 < 0.002 })
        #expect(output[2 * SoundMixer.fade ..< 1_200].allSatisfy { $0 == 0 })
        #expect(!mixer.clear())
    }

    // MARK: The desk

    /// Says what it is told, plays nothing, and lets the mixer run out as a device would, `late` when it wakes slowly.
    private final class SilentSpeaker: SoundSpeaker, Sendable {
        struct Record {
            var begun: [String] = []
            var ended = 0
            var status = noErr
            var takesSamples = true
            var late = Duration.zero
            var leftOver = false
        }

        let record: Mutex<Record>
        let mixer: SoundMixer

        init(_ mixer: SoundMixer, status: OSStatus = noErr, takesSamples: Bool = true, late: Duration = .zero) {
            self.mixer = mixer
            record = Mutex(Record(status: status, takesSamples: takesSamples, late: late))
        }

        func prepare() -> OSStatus { noErr }
        func begin(_ cue: String) -> OSStatus {
            let now = record.withLock {
                $0.begun.append(cue)
                return $0
            }
            guard now.status == noErr, now.takesSamples else { return now.status }
            if now.late == .zero {
                takeAll()
            } else {
                Task.detached { [self] in
                    try? await Task.sleep(for: now.late)
                    takeAll()
                }
            }
            return noErr
        }
        func end() -> OSStatus {
            let leftOver = mixer.clear()
            record.withLock {
                $0.ended += 1
                $0.leftOver = leftOver
            }
            return leftOver ? -1 : noErr
        }
        private func takeAll() {
            var output = [Float](repeating: 0, count: 2 * 96_000)
            output.withUnsafeMutableBufferPointer { mixer.render(into: $0) }
        }
    }

    private final class Speakers: Sendable {
        let made = Mutex<[SilentSpeaker]>([])
        var record: SilentSpeaker.Record? { made.withLock { $0.first?.record.withLock { $0 } } }
        func make(_ speaker: SilentSpeaker) -> SilentSpeaker {
            made.withLock { $0.append(speaker) }
            return speaker
        }
    }

    @Test("ten fills are one sound and the device is let go once, after the last sound")
    func deskPlays() async {
        let speakers = Speakers()
        let output = LiveSoundOutput(files: { $0.file }) { speakers.make(SilentSpeaker($0)) }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 10 { group.addTask { await output.play(.fill) } }
            group.addTask { await output.play(.lock) }
        }
        #expect(speakers.record?.begun.sorted() == ["fill", "lock"])
        #expect(speakers.record?.ended == 1)
        await output.play(.systemNotice)
        #expect(speakers.record?.ended == 2)
    }

    @Test("a device that wakes slowly still gets the whole sound")
    func slowDevice() async throws {
        let speakers = Speakers()
        let late = try length(.systemNotice) + SoundDesk.rest + .milliseconds(200)
        let output = LiveSoundOutput(files: { $0.file }) { speakers.make(SilentSpeaker($0, late: late)) }
        await output.play(.systemNotice)
        #expect(speakers.record?.ended == 1)
        #expect(speakers.record?.leftOver == false)
    }

    @Test("without a device, with one that goes away and with a file that cannot be read Keel goes on, and the log says each once")
    func deskWithoutSound() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a63")
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appending(path: "broken.caf")
        try Data("no sound".utf8).write(to: broken)

        func said(_ status: OSStatus, takesSamples: Bool, files: @escaping @Sendable (KeelSoundCue) -> URL?, _ work: (LiveSoundOutput) async -> Void) async -> [String] {
            let folder = root.appending(path: UUID().uuidString)
            let writer = LogWriter(rootDirectory: folder)
            await work(LiveSoundOutput(files: files, log: writer.log) { SilentSpeaker($0, status: status, takesSamples: takesSamples) })
            writer.end(why: "quit")
            return LogReader(rootDirectory: folder).lines(kind: .fault).compactMap {
                guard case .text(let what)? = $0["what"] else { return nil }
                return what
            }
        }
        let whole: @Sendable (KeelSoundCue) -> URL? = { $0.file }

        #expect(await said(-66_637, takesSamples: true, files: whole) { output in
            for _ in 0 ..< 3 { await output.play(.order) }
        } == ["begin a sound"])
        #expect(await said(noErr, takesSamples: false, files: whole) { output in
            for _ in 0 ..< 2 { await output.play(.systemNotice) }
        } == ["play a sound to its end"])
        #expect(await said(noErr, takesSamples: true, files: { $0 == .fill ? broken : $0 == .lock ? nil : $0.file }) { output in
            for _ in 0 ..< 2 { await output.play(.fill); await output.play(.lock) }
            await output.play(.order)
        } == ["read a sound", "read a sound"])
    }
}
