import KeelStorage
import KeelUI

extension SettingsPane {
    /// The sign of the pane in the left column of Settings.
    var icon: KeelIcon {
        switch self {
        case .general: .gear
        case .trading: .dollar
        case .notifications: .bell
        case .connection: .link
        case .dataBudget: .sliders
        case .privacyAndSecurity: .lock
        case .about: .info
        }
    }
}
