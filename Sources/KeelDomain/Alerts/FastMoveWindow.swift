import Foundation

/// Single 1-second coalesced live quote sample inside a `FastMoveWindow` (`ALERT-CONDITIONS.md` §Change).
public struct FastMoveSample: Sendable, Hashable, Codable {
    public let secondEpoch: Int
    public let timestamp: Date
    public let price: Double

    public init(secondEpoch: Int, timestamp: Date, price: Double) {
        self.secondEpoch = secondEpoch
        self.timestamp = timestamp
        self.price = price
    }
}

/// Evaluation state of a rolling 3-minute or 5-minute fast-move sample window (`ALERTS.md` §4.1 & §6.2, `ALERT-CONDITIONS.md` §Change).
public enum FastMoveWindowStatus: Sendable, Hashable, Codable {
    /// Waiting for an initial live streaming quote (e.g. delayed or frozen feed).
    case waitingForLiveData
    /// Window has live samples but has not yet accumulated continuous coverage for the full 3 or 5 minutes (`"Starts in 2 min"`).
    case warmingUp(remainingSeconds: Int, remainingMinutes: Int, statusText: String)
    /// Continuous live coverage is complete; reports reference price `N` minutes ago, current price, and signed `%` change.
    case ready(referencePrice: Double, currentPrice: Double, percentChange: Double)
}

/// Rolling 6-minute buffer of 1-second live price samples used to evaluate 3-minute and 5-minute `Fast Move` alerts (`ALERT-CONDITIONS.md` §Change).
///
/// Resets automatically whenever the connection drops, a market-data line errors, a non-live quote (`delayed`/`frozen`) arrives, or sample timestamps jump across a gap exceeding `maxContinuousGapSeconds`.
public struct FastMoveWindow: Sendable, Hashable, Codable {
    /// Default retention horizon (`360` seconds = 6 minutes, covering both 3-minute and 5-minute windows).
    public static let defaultRetentionSeconds: Int = 360
    /// Maximum allowed silence between consecutive live samples before treating the stream as interrupted.
    public static let defaultMaxContinuousGapSeconds: Int = 30

    public let retentionSeconds: Int
    public let maxContinuousGapSeconds: Int
    public private(set) var samples: [FastMoveSample]

    public init(
        retentionSeconds: Int = FastMoveWindow.defaultRetentionSeconds,
        maxContinuousGapSeconds: Int = FastMoveWindow.defaultMaxContinuousGapSeconds,
        samples: [FastMoveSample] = []
    ) {
        self.retentionSeconds = max(60, retentionSeconds)
        self.maxContinuousGapSeconds = max(2, maxContinuousGapSeconds)
        self.samples = samples
    }

    /// Clears all buffered samples after a disconnect, line shed, or non-live feed transition.
    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    /// Records a quote observation, coalescing ticks within the same whole second and resetting if the feed is non-live or gapped.
    public mutating func record(
        price: Double?,
        timestamp: Date,
        feedKind: MarketDataFeedKind = .live
    ) {
        guard feedKind == .live,
              let price,
              price.isFinite,
              price > 0 else {
            reset()
            return
        }

        let sec = Int(floor(timestamp.timeIntervalSince1970))
        if let last = samples.last {
            // Reset if clock moved backward or jumped across an outage/sleep gap.
            if sec < last.secondEpoch || (sec - last.secondEpoch) > maxContinuousGapSeconds {
                reset()
                samples.append(FastMoveSample(secondEpoch: sec, timestamp: timestamp, price: price))
                return
            }
            if sec == last.secondEpoch {
                samples[samples.count - 1] = FastMoveSample(secondEpoch: sec, timestamp: timestamp, price: price)
                return
            }
        }

        samples.append(FastMoveSample(secondEpoch: sec, timestamp: timestamp, price: price))
        pruneOldSamples(currentSecondEpoch: sec)
    }

    /// Functional non-mutating wrapper around `record(price:timestamp:feedKind:)`.
    public func recording(
        price: Double?,
        timestamp: Date,
        feedKind: MarketDataFeedKind = .live
    ) -> FastMoveWindow {
        var copy = self
        copy.record(price: price, timestamp: timestamp, feedKind: feedKind)
        return copy
    }

    /// Evaluates the rolling change over `windowMinutes` (`3` or `5`) at `now`.
    public func evaluate(windowMinutes: Int, now: Date) -> FastMoveWindowStatus {
        guard let first = samples.first, let latest = samples.last else {
            return .waitingForLiveData
        }
        let nowSec = Int(floor(now.timeIntervalSince1970))
        if nowSec - latest.secondEpoch > maxContinuousGapSeconds {
            return .waitingForLiveData
        }

        let clampedMinutes = max(1, windowMinutes)
        let requiredSeconds = clampedMinutes * 60
        let targetEpoch = nowSec - requiredSeconds
        let coveredSeconds = max(0, nowSec - first.secondEpoch)

        if coveredSeconds < requiredSeconds {
            let remainingSec = requiredSeconds - coveredSeconds
            let remainingMin = max(1, Int(ceil(Double(remainingSec) / 60.0)))
            return .warmingUp(
                remainingSeconds: remainingSec,
                remainingMinutes: remainingMin,
                statusText: "Starts in \(remainingMin) min"
            )
        }

        // Locate the latest sample at or before `targetEpoch` (falling back to the earliest sample within the continuous span).
        var reference = first
        for sample in samples {
            if sample.secondEpoch <= targetEpoch {
                reference = sample
            } else {
                break
            }
        }

        guard reference.price > 0 else {
            return .waitingForLiveData
        }
        let pctChange = ((latest.price - reference.price) / reference.price) * 100.0
        return .ready(
            referencePrice: reference.price,
            currentPrice: latest.price,
            percentChange: pctChange
        )
    }

    private mutating func pruneOldSamples(currentSecondEpoch: Int) {
        let cutoff = currentSecondEpoch - retentionSeconds
        // Keep one anchor sample at or immediately before `cutoff` so continuous streams with multi-second tick spacing never drop below full window coverage.
        if let firstKeepIndex = samples.firstIndex(where: { $0.secondEpoch >= cutoff }), firstKeepIndex > 0 {
            let anchorIndex = (samples[firstKeepIndex].secondEpoch > cutoff) ? (firstKeepIndex - 1) : firstKeepIndex
            if anchorIndex > 0 {
                samples.removeFirst(anchorIndex)
            }
        }
    }
}
