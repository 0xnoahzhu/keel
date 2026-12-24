import Foundation
import KeelDomain

// IB Gateway can be connected, answer every heartbeat and send no price for anything (`PRF-outage-10`). Nothing breaks then, and nobody
// would say so: the prices on the screen simply stay. In regular hours a minute without a single price is told at the end of the strip.

/// Since when no price has come, for any symbol.
struct QuietPricesDesk {
    /// The last price, or the moment from which one was to be expected.
    var countsFrom: Date?
    /// Set while it is told.
    var toldSince: Date?
    var watch: Task<Void, Never>?

    static let secondsBeforeWord: TimeInterval = 60
    static let secondsBetweenLooks: Double = 20
    /// One or two quiet symbols alone prove nothing.
    static let fewestLines = 3
}

extension KeelStore {
    func watchForQuietPrices() {
        quietPrices.watch?.cancel()
        quietPrices = QuietPricesDesk()
        quietPrices.watch = Task { [weak self, clock] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: .seconds(QuietPricesDesk.secondsBetweenLooks)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.lookForQuietPrices()
            }
        }
    }

    func lookForQuietPrices() {
        let now = clock.now
        let isExpected = connectionState.isConnected && !dataBudget.isPausedByCompetingSession
            && dataBudget.marketDataLinesUsed >= QuietPricesDesk.fewestLines && marketSchedule.session(at: now) == .regular
        guard isExpected else {
            quietPrices.countsFrom = nil
            endQuietPrices()
            return
        }
        guard let from = quietPrices.countsFrom else {
            quietPrices.countsFrom = now
            return
        }
        guard quietPrices.toldSince == nil, now.timeIntervalSince(from) >= QuietPricesDesk.secondsBeforeWord else { return }
        quietPrices.toldSince = from
        log.write(.data, "no-prices", ["since": from, "lines": dataBudget.marketDataLinesUsed])
        notifyT16StateChanged()
    }

    func priceCame() {
        quietPrices.countsFrom = clock.now
        endQuietPrices()
    }

    private func endQuietPrices() {
        guard let since = quietPrices.toldSince else { return }
        quietPrices.toldSince = nil
        log.write(.data, "prices-again", ["after": Duration.seconds(clock.now.timeIntervalSince(since))])
        notifyT16StateChanged()
    }
}
