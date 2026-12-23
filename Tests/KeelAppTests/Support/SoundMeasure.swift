import Accelerate
import Foundation
@testable import KeelApp

/// Measures a sound the way the limits of the sounds are written (A63): how long it is heard, how loud it is (ITU-R BS.1770, the
/// loudest 400 ms), and how high it peaks between the samples.
struct SoundMeasure {
    private let left: [Float]
    private let right: [Float]
    private static let rate = Double(SoundSamples.rate)

    init(_ sound: SoundSamples) {
        left = stride(from: 0, to: sound.values.count, by: 2).map { sound.values[$0] }
        right = stride(from: 1, to: sound.values.count, by: 2).map { sound.values[$0] }
    }

    /// Everything from 40 dB below the peak on counts as heard.
    private func isHeard(_ frame: Int, _ threshold: Float) -> Bool { max(abs(left[frame]), abs(right[frame])) >= threshold }
    private var threshold: Float { max(vDSP.maximumMagnitude(left), vDSP.maximumMagnitude(right)) / 100 }

    /// Milliseconds until something is heard.
    var begins: Double {
        let threshold = threshold
        return Double(left.indices.first { isHeard($0, threshold) } ?? left.count) / Self.rate * 1_000
    }

    /// Milliseconds from the start until nothing is heard any more.
    var audible: Double {
        let threshold = threshold
        return Double((left.indices.last { isHeard($0, threshold) } ?? -1) + 1) / Self.rate * 1_000
    }

    func highest(inTheLast milliseconds: Double) -> Float {
        let frames = Int(milliseconds / 1_000 * Self.rate)
        return max(vDSP.maximumMagnitude(left.suffix(frames).map(\.self)), vDSP.maximumMagnitude(right.suffix(frames).map(\.self)))
    }

    /// In dBTP: three values are put between each two samples.
    var truePeak: Double {
        let reach = 24
        var highest = max(vDSP.maximumMagnitude(left), vDSP.maximumMagnitude(right))
        for step in 1 ..< 4 {
            let filter = (-reach ..< reach).map { tap -> Float in
                let x = Double(tap) + Double(step) / 4
                return Float(sin(.pi * x) / (.pi * x) * (0.5 + 0.5 * cos(.pi * x / Double(reach))))
            }
            for side in [left, right] {
                let silence = [Float](repeating: 0, count: 2 * reach)
                highest = max(highest, vDSP.maximumMagnitude(vDSP.convolve(silence + side + silence, withKernel: filter)))
            }
        }
        return 20 * log10(Double(highest))
    }

    /// The loudest 400 ms, in LUFS. A shorter sound is measured with silence behind it.
    var loudness: Double {
        let window = Int(0.4 * Self.rate)
        let step = Int(0.01 * Self.rate)
        let sides = [left, right].map { side in
            // The two filters of BS.1770 at 48 kHz: the head, and the ear's deafness for the deep.
            let head = Self.filtered(side.map(Double.init), b: (1.53512485958697, -2.69169618940638, 1.19839281085285), a: (-1.69065929318241, 0.73248077421585))
            return Self.filtered(head, b: (1, -2, 1), a: (-1.99004745483398, 0.99007225036621)).map { $0 * $0 }
        }
        let power = zip(sides[0], sides[1]).map { $0 + $1 } + [Double](repeating: 0, count: max(0, window - left.count))
        let loudest = stride(from: 0, through: power.count - window, by: step).map { vDSP.sum(Array(power[$0 ..< $0 + window])) }.max() ?? 0
        return -0.691 + 10 * log10(loudest / Double(window))
    }

    private static func filtered(_ input: [Double], b: (Double, Double, Double), a: (Double, Double)) -> [Double] {
        var (x1, x2, y1, y2) = (0.0, 0.0, 0.0, 0.0)
        return input.map { x in
            let y = b.0 * x + b.1 * x1 + b.2 * x2 - a.0 * y1 - a.1 * y2
            (x2, x1, y2, y1) = (x1, x, y1, y)
            return y
        }
    }
}
