import AVFAudio
import Foundation

/// A sound, decoded once: 48 kHz, left and right in turn.
final class SoundSamples: Sendable {
    static let rate = 48_000

    let values: [Float]

    init(values: [Float]) {
        self.values = values
    }

    var frames: Int { values.count / 2 }
    var length: Duration { .seconds(Double(frames) / Double(Self.rate)) }

    struct WrongForm: Error, CustomStringConvertible {
        let description: String
    }

    /// Reads and decodes a file. Everything that can be wrong with it is an error here, never later when it shall sound.
    convenience init(contentsOf file: URL) throws {
        let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: true)
        let format = audio.processingFormat
        guard format.sampleRate == Double(Self.rate), format.channelCount == 2, audio.length > 0 else {
            throw WrongForm(description: "\(format.sampleRate) Hz, \(format.channelCount) channels, \(audio.length) frames")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096) else {
            throw WrongForm(description: "no buffer")
        }
        var values: [Float] = []
        values.reserveCapacity(Int(audio.length) * 2)
        while audio.framePosition < audio.length {
            try audio.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            values.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength) * 2))
        }
        self.init(values: values)
    }
}
