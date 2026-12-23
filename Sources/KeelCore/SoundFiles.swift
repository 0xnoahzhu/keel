import Foundation
import KeelStorage

// A63: where the sounds of Keel stand, and which of them belongs to a switch in Settings.

extension KeelSoundCue {
    /// The file of this cue in the bundle, by its name. Another family of sounds is chosen by exchanging the files
    /// (`docs/dev/sounds.sh`), without a change of code.
    public var file: URL? {
        Localizer.resourceBundle.url(forResource: rawValue, withExtension: "caf", subdirectory: "Sounds")
    }

    /// What a kind of notification sounds like.
    init(of kind: NotificationPreferenceKind) {
        self = switch kind {
        case .fill: .fill
        case .order: .order
        case .reject: .reject
        case .priceAlert: .priceAlert
        case .optionRisk: .optionRisk
        case .connection: .connectionLost
        case .systemNotice: .systemNotice
        case .marginWarning: .marginWarning
        }
    }
}

extension SettingChange {
    /// The sound that this change switches on. The person hears it once, there and then.
    func soundSwitchedOn(from settings: KeelSettings) -> KeelSoundCue? {
        switch self {
        case .channels(let kind, let flags): flags.sound && !settings.channels(for: kind).sound ? KeelSoundCue(of: kind) : nil
        case .lockSound(let isOn): isOn && !settings.lockSoundEnabled ? .lock : nil
        default: nil
        }
    }
}
