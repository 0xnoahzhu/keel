import KeelDomain

extension KeelIcon {
    /// The icon for a name that comes out of KeelCore, such as that of a notice or a preview: the prototype's own name, or the older
    /// name by which the notices know it. A name that nobody knows has no icon, and the log says so once.
    @MainActor
    public static func named(_ name: String) -> KeelIcon? {
        if let icon = KeelIcon(rawValue: name) ?? olderNames[name] { return icon }
        if unknownNames.insert(name).inserted { KeelPressLog.shared.log.write(.fault, "unknown-icon", ["icon": name]) }
        return nil
    }

    @MainActor private static var unknownNames: Set<String> = []

    /// The notices were written when their icons were symbols of Apple. An account and the prices that another session took show the
    /// plain sign of a message, as in the prototype.
    private static let olderNames: [String: KeelIcon] = [
        "arrow.down": .arrowDown,
        "arrow.up.arrow.down": .sort,
        "checkmark": .check,
        "exclamationmark.triangle": .warning,
        "info.circle": .info,
        "pause.circle": .info,
        "person.crop.circle": .info,
        "wifi.slash": .wifiOff,
        "xmark.octagon": .error,
    ]
}
