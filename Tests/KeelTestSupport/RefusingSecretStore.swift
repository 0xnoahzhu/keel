import Foundation
import KeelStorage
import Synchronization

/// The stand-in secret store as files that the disk does not give or does not take, until it is told otherwise.
public final class RefusingSecretStore: SecretStore {
    public struct Refusal: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let reading = Refusal(rawValue: 1)
        public static let writing = Refusal(rawValue: 2)
        public static let removing = Refusal(rawValue: 4)
        public static let everything: Refusal = [.reading, .writing, .removing]
    }

    private let secrets: InMemorySecretStore
    private let refused: Mutex<Refusal>

    public init(_ refused: Refusal = [], over secrets: InMemorySecretStore = InMemorySecretStore()) {
        self.secrets = secrets
        self.refused = Mutex(refused)
    }

    public func refuse(_ refusal: Refusal) { refused.withLock { $0 = refusal } }

    private func check(_ action: Refusal) throws(StorageError) {
        guard !refused.withLock({ $0.contains(action) }) else {
            throw .ioFailure(path: "lock/test", detail: "Permission denied")
        }
    }

    public func readData(forKey key: String) throws(StorageError) -> Data? {
        try check(.reading)
        return try secrets.readData(forKey: key)
    }

    public func writeData(_ data: Data, forKey key: String) throws(StorageError) {
        try check(.writing)
        try secrets.writeData(data, forKey: key)
    }

    public func removeValue(forKey key: String) throws(StorageError) {
        try check(.removing)
        try secrets.removeValue(forKey: key)
    }

    public func removeAllValues() throws(StorageError) {
        try check(.removing)
        try secrets.removeAllValues()
    }
}
