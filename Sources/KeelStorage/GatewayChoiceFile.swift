import Foundation
import KeelDomain

/// Which market the person chose, and where their IB Gateway is (`PLAN.md` H02). It never goes into a log, an export or an error.
public struct GatewayChoice: Sendable, Hashable {
    public enum Market: String, Sendable, Hashable, Codable, CaseIterable {
        case simulated
        case gateway
    }

    /// 0 belongs to TWS and 7 to another program of the person; 42 is that of a copy for a trial.
    public static let firstClientId = 41
    public static let portRange = 1...65_535
    public static let clientIdRange = 1...999

    public var market: Market
    /// Empty as long as nobody has typed one.
    public var host: String
    public var port: Int?
    public var clientId: Int
    /// The switch "View only in Keel".
    public var isReadOnly: Bool

    public init(
        market: Market = .simulated, host: String = "", port: Int? = nil, clientId: Int = Self.firstClientId, isReadOnly: Bool = true
    ) {
        self.market = market
        self.host = host
        self.port = port
        self.clientId = clientId
        self.isReadOnly = isReadOnly
    }

    /// The whole address, or `nil` while a part of it is missing.
    public var place: GatewayPlace? {
        guard !host.isEmpty, let port else { return nil }
        return GatewayPlace(host: host, port: port, clientId: clientId)
    }

    /// The Gateway to open Keel with: `nil` means the simulated market.
    public var gatewayAtStart: GatewayPlace? { market == .gateway ? place : nil }

    /// A name or a number as it is typed, without the spaces around it. `nil` for what is no address: a link, two words, a port behind it.
    public static func host(typed text: String) -> String? {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...253).contains(host.utf8.count), host.unicodeScalars.allSatisfy({ allowedInHost.contains($0) }),
              host.count(where: { $0 == ":" }) != 1 else { return nil }
        return host
    }

    private static let allowedInHost: CharacterSet = .alphanumerics.union(CharacterSet(charactersIn: ".-_:%"))

    public static func port(typed text: String) -> Int? { number(typed: text, in: portRange) }
    public static func clientId(typed text: String) -> Int? { number(typed: text, in: clientIdRange) }

    private static func number(typed text: String, in range: ClosedRange<Int>) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let number = Int(digits) else { return nil }
        return range.contains(number) ? number : nil
    }
}

extension GatewayChoice: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Without the address, however it comes into a text.
    public var description: String { "\(market.rawValue), \(place == nil ? "no address" : "an address"), \(isReadOnly ? "reading only" : "may send")" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

extension GatewayChoice: Codable {
    /// The number of the form of `config/gateway.json`.
    static let form = 1

    private enum CodingKeys: String, CodingKey {
        case form = "schemaVersion", market, host, port, clientId, isReadOnly
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.form, forKey: .form)
        try container.encode(market, forKey: .market)
        try container.encode(host, forKey: .host)
        try container.encodeIfPresent(port, forKey: .port)
        try container.encode(clientId, forKey: .clientId)
        try container.encode(isReadOnly, forKey: .isReadOnly)
    }

    /// Everything has to be there and possible: a file that is only nearly right is a damaged one.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func refuse(_ key: CodingKeys) -> DecodingError {
            .dataCorruptedError(forKey: key, in: container, debugDescription: "It is not possible.")
        }
        guard try container.decode(Int.self, forKey: .form) >= Self.form else { throw refuse(.form) }
        market = try container.decode(Market.self, forKey: .market)
        host = try container.decode(String.self, forKey: .host)
        guard host.isEmpty || Self.host(typed: host) == host else { throw refuse(.host) }
        port = try container.decodeIfPresent(Int.self, forKey: .port)
        guard port.map(Self.portRange.contains) ?? true else { throw refuse(.port) }
        clientId = try container.decode(Int.self, forKey: .clientId)
        guard Self.clientIdRange.contains(clientId) else { throw refuse(.clientId) }
        isReadOnly = try container.decode(Bool.self, forKey: .isReadOnly)
    }
}

extension DiskStore {
    /// `config/gateway.json`; Reset Keel deletes it together with the folder.
    public nonisolated var gatewayChoiceFileURL: URL { configDirectory.appendingPathComponent("gateway.json", isDirectory: false) }

    /// Before the store is built. A missing file means the simulated market; so does a damaged one, which is put aside and named, and of
    /// which nothing is taken.
    public func loadGatewayChoice() -> GatewayChoice {
        let kept = try? readKept(
            GatewayChoice.self, at: gatewayChoiceFileURL, defaults: GatewayChoice(), newestVersion: GatewayChoice.form, takesParts: false
        )
        return kept.flatMap { $0 } ?? GatewayChoice()
    }

    /// In one piece, and for nobody else on this Mac to read. A file that Keel leaves alone is not written: that is an error here, because
    /// what is not kept does not count.
    public func saveGatewayChoice(_ choice: GatewayChoice) throws(StorageError) {
        let url = gatewayChoiceFileURL
        guard !isLeftAlone(url) else {
            throw .ioFailure(path: url.path(percentEncoded: false), detail: "Keel leaves this file alone.")
        }
        try writeJSON(choice, to: url, onlyForOwner: true)
    }
}
