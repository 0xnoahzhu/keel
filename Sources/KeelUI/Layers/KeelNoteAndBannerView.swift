import Foundation

/// What kind of thing a quiet line says.
public enum KeelNoteTone: String, Sendable, Hashable, Codable, CaseIterable {
    case neutral
    case warning
    case error
}
