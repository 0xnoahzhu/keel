import Foundation
import KeelDomain
import Testing
@testable import KeelStorage

/// `config/gateway.json`: where the person's IB Gateway is, and Keel's own switch (`PLAN.md` H02, A112).
@Suite("H02: the file with the address of IB Gateway")
struct GatewayChoiceFileTests {
    private func onDisk(_ work: (DiskStore) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-h02")
        defer { try? FileManager.default.removeItem(at: root) }
        try await work(DiskStore(rootDirectory: root))
    }

    private static let chosen = GatewayChoice(host: "gateway.example", port: 4321, clientId: 77, isReadOnly: false)

    @Test("Nothing is there: no address, reading only, number 41")
    func missing() async throws {
        try await onDisk { disk in
            let choice = await disk.loadGatewayChoice()
            #expect(choice == GatewayChoice() && choice.isReadOnly && choice.clientId == 41)
            #expect(choice.place == nil)
            #expect(await disk.takeKeptFileNotices().isEmpty)
        }
    }

    @Test("What was written comes back, nobody else may read it, and nothing else lies beside it")
    func roundTrip() async throws {
        try await onDisk { disk in
            try await disk.saveGatewayChoice(Self.chosen)
            #expect(await disk.loadGatewayChoice() == Self.chosen)
            #expect(try !String(decoding: Data(contentsOf: disk.gatewayChoiceFileURL), as: UTF8.self).contains("market"))
            let path = disk.gatewayChoiceFileURL.path(percentEncoded: false)
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
            // A second time too: the file is a new one each time.
            try await disk.saveGatewayChoice(GatewayChoice(host: "other.example", port: 1))
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
            #expect(try FileManager.default.contentsOfDirectory(atPath: disk.configDirectory.path(percentEncoded: false)) == ["gateway.json"])
        }
    }

    @Test("A damaged file is put aside and named, and nothing of it is taken", arguments: [
        "", "{", "[]", #"{"market":"gateway","host":"gateway.example","port":4321,"clientId":41,"isReadOnly":false}"#,
        #"{"schemaVersion":1,"market":"gateway","host":"gateway.example","port":70000,"clientId":41,"isReadOnly":false}"#,
        #"{"schemaVersion":1,"market":"gateway","host":"gateway.example","port":4321,"clientId":0,"isReadOnly":false}"#,
        #"{"schemaVersion":1,"market":"gateway","host":"two words","port":4321,"clientId":41,"isReadOnly":false}"#,
        #"{"schemaVersion":1,"market":"gateway","host":"gateway.example","port":4321,"clientId":41}"#,
        #"{"schemaVersion":2,"host":"gateway.example","port":0,"clientId":41,"isReadOnly":false}"#
    ])
    func damaged(_ text: String) async throws {
        try await onDisk { disk in
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: disk.gatewayChoiceFileURL)
            #expect(await disk.loadGatewayChoice() == GatewayChoice())
            let notices = await disk.takeKeptFileNotices()
            #expect(notices.map(\.fileName) == ["gateway.json"])
            guard case .damaged(let copy)? = notices.first?.finding else { Issue.record("It was not put aside: \(notices)"); return }
            #expect(try Data(contentsOf: disk.rootDirectory.appendingPathComponent(copy)) == Data(text.utf8))
            #expect(await disk.loadGatewayChoice() == GatewayChoice())
            #expect(await disk.takeKeptFileNotices().isEmpty, "It is said once.")
        }
    }

    @Test("A112: the file of an earlier Keel is read whatever it says of the market, and its next form names none", arguments: ["simulated", "gateway", "another", nil])
    func earlierForm(_ market: String?) async throws {
        try await onDisk { disk in
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            @MainActor func write(_ port: String) throws {
                let text = #"{"schemaVersion":1,"# + (market.map { #""market":"\#($0)","# } ?? "")
                    + #""host":"gateway.example",\#(port)"clientId":77,"isReadOnly":false}"#
                try Data(text.utf8).write(to: disk.gatewayChoiceFileURL)
            }
            try await write(#""port":4321,"#)
            #expect(await disk.loadGatewayChoice() == Self.chosen)
            // Typed by halves before Keel was quit.
            try await write("")
            #expect(await disk.loadGatewayChoice() == GatewayChoice(host: "gateway.example", clientId: 77, isReadOnly: false))
            #expect(await disk.takeKeptFileNotices().isEmpty)
            try await disk.saveGatewayChoice(Self.chosen)
            let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: disk.gatewayChoiceFileURL)) as? [String: Any]
            #expect(kept?["schemaVersion"] as? Int == 2 && kept?["market"] == nil)
            #expect(await disk.loadGatewayChoice() == Self.chosen)
        }
    }

    @Test("A file of a newer Keel is left alone, and a change of it is refused instead of lost")
    func newer() async throws {
        try await onDisk { disk in
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            let text = #"{"schemaVersion":3,"market":"both"}"#
            try Data(text.utf8).write(to: disk.gatewayChoiceFileURL)
            #expect(await disk.loadGatewayChoice() == GatewayChoice())
            await #expect(throws: StorageError.self) { try await disk.saveGatewayChoice(Self.chosen) }
            #expect(try Data(contentsOf: disk.gatewayChoiceFileURL) == Data(text.utf8))
        }
    }

    @Test("Reset Keel takes it away")
    func reset() async throws {
        try await onDisk { disk in
            try await disk.saveGatewayChoice(Self.chosen)
            try await disk.resetConfigurationAndCaches()
            #expect(await disk.loadGatewayChoice() == GatewayChoice())
        }
    }

    @Test("What is typed")
    func typed() {
        #expect(GatewayChoice.host(typed: " gateway.example ") == "gateway.example")
        #expect(GatewayChoice.host(typed: "2001:db8::1") == "2001:db8::1")
        for wrong in ["", " ", "two words", "http://gateway.example", "gateway.example:4321", "a/b", String(repeating: "a", count: 254)] {
            #expect(GatewayChoice.host(typed: wrong) == nil, "\(wrong)")
        }
        #expect(GatewayChoice.port(typed: "1") == 1 && GatewayChoice.port(typed: " 65535 ") == 65_535)
        #expect(["0", "65536", "-1", "1.5", "4,321", "", "x", "99999999999999999999"].allSatisfy { GatewayChoice.port(typed: $0) == nil })
        #expect(GatewayChoice.clientId(typed: "1") == 1 && GatewayChoice.clientId(typed: "999") == 999)
        #expect(["0", "1000", ""].allSatisfy { GatewayChoice.clientId(typed: $0) == nil })
    }

    @Test("However it comes into a text, the address is not in it")
    func silentAboutTheAddress() {
        var dumped = ""
        dump(Self.chosen, to: &dumped)
        for text in ["\(Self.chosen)", String(reflecting: Self.chosen), dumped, "\(String(describing: Self.chosen.place))"] {
            #expect(!text.contains("example") && !text.contains("4321"), "\(text)")
        }
    }
}
