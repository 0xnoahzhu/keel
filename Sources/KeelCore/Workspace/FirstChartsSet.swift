import Foundation
import KeelStorage

extension KeelStore {
    /// The set the page Charts shows. As long as the user has not chosen one, an empty one gives way to Held: the first visit opens
    /// something to look at (`PLAN.md` `A102`, point 11).
    func chartsSet(among sets: [WatchlistSet]) -> WatchlistSet? {
        guard let set = sets.first(where: { $0.id == chartsGridState.activeSetId }) else { return nil }
        guard !chartsGridState.isSetChosen, set.symbols.isEmpty,
              let held = sets.first(where: { $0.id == WatchlistSet.automaticHeldId }), !held.symbols.isEmpty else { return set }
        return held
    }
}
