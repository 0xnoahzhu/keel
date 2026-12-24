import Foundation
import KeelDomain

// A strategy is worth what its legs are worth now: one with a leg that stands still says so (`PLAN.md` `A98`).

extension StrategyBuilderViewModel {
    private func quote(of leg: StrategyLeg) -> OptionChainQuote? {
        guard let id = leg.expiryId, let right = leg.right, let strike = leg.strike else { return nil }
        return environment.chains[id]?.chain.quote(strike: strike, right: right)
    }

    /// Since when and why the price of this leg stands still; `nil` for a live one, and for one without a price.
    func standing(of leg: StrategyLeg) -> QuoteStanding? {
        guard !environment.isReplaying, leg.price != nil else { return nil }
        return leg.kind == .stock ? environment.quote?.standstill : quote(of: leg)?.standstill
    }

    func isDelayed(_ leg: StrategyLeg) -> Bool {
        leg.kind == .stock ? environment.quote?.feedKind.isDelayed == true : quote(of: leg)?.isDelayed == true
    }

    /// The oldest of the prices that stand still among the legs that are traded.
    public var standing: QuoteStanding? {
        legs.filter { !$0.isHeld }.compactMap(standing(of:)).min { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
    }

    private var hasDelayedLeg: Bool { legs.contains { !$0.isHeld && isDelayed($0) } }

    /// `Frozen since 10:48 AM ET`, or `Delayed`.
    var marketMark: String? {
        standing.map { environment.localizer.standingMark($0, now: environment.now) }
            ?? (hasDelayedLeg ? environment.localizer.string("phrase.delayed") : nil)
    }

    var marketMarkHelp: String? {
        standing.map { environment.localizer.standingHelp($0, now: environment.now) }
            ?? (hasDelayedLeg ? environment.localizer.string("options.help.delayed") : nil)
    }
}
