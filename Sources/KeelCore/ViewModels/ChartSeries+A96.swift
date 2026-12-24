import Foundation
import KeelDomain

extension KeelStore {
    /// Why the volume profile that is switched on is not there (`A96`). Without a connection the banner says it for everything.
    func missingVolumeByPriceNote(for contract: Contract) -> String? {
        guard settings.showVolumeProfile, connectionState.isConnected, !isChartVolumeByPriceComputed,
              let error = market.volumeByPrice(contract, regularHoursOnly: true).error else { return nil }
        return localizer.format("chart.note.noVolumeProfile", refusalText(for: error))
    }
}
