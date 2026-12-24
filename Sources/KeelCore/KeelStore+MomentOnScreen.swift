import Foundation
import KeelDomain

extension KeelStore {
    /// The moment the figures on the screen belong to: now, or the replayed one.
    var momentOnScreen: Date { replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now }
}
