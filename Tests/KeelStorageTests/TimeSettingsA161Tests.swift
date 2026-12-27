import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("A161: Time zone and time format settings storage, backward compatibility, and Two Macs values")
struct TimeSettingsA161Tests {
    @Test("Older settings.json without timeZone/timeFormat decodes to New York and 12-hour, keeping schemaVersion == 1")
    func olderSettingsFileFallback() throws {
        let olderJSON = #"{"schemaVersion":1,"language":"en","theme":"dark"}"#
        let decoded = try JSONDecoder().decode(KeelSettings.self, from: Data(olderJSON.utf8))
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.timeZone == .newYork)
        #expect(decoded.timeFormat == .hour12)
        #expect(decoded.language == .english)
        #expect(decoded.theme == .dark)
    }

    @Test("Unknown timeZone and timeFormat values fall back silently to New York and 12-hour")
    func unknownValuesFallback() throws {
        let futureJSON = #"{"schemaVersion":1,"timeZone":"mars_olympus","timeFormat":"metric_10h"}"#
        let decoded = try JSONDecoder().decode(KeelSettings.self, from: Data(futureJSON.utf8))
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.timeZone == .newYork)
        #expect(decoded.timeFormat == .hour12)
    }

    @Test("SettingsStore saves timeZone and timeFormat cleanly and supports Undo/Redo")
    func settingsStorePersistenceAndUndo() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a161-settings")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        let undo = UndoStack()
        let store = SettingsStore(diskStore: disk, undoStack: undo)

        let initial = try await store.load()
        #expect(initial.timeZone == .newYork && initial.timeFormat == .hour12)

        let afterZone = try await store.setTimeZone(.hongKong)
        #expect(afterZone.timeZone == .hongKong && afterZone.timeFormat == .hour12)

        let afterFormat = try await store.setTimeFormat(.hour24)
        #expect(afterFormat.timeZone == .hongKong && afterFormat.timeFormat == .hour24)

        // Fresh reader reloads persisted values and keeps schemaVersion == 1
        let fresh = SettingsStore(diskStore: disk, undoStack: UndoStack())
        let reloaded = try await fresh.load()
        #expect(reloaded.schemaVersion == 1)
        #expect(reloaded.timeZone == .hongKong)
        #expect(reloaded.timeFormat == .hour24)

        // Undo/Redo restores previous values
        _ = try await undo.undo()
        #expect(try await store.load().timeFormat == .hour12)
        _ = try await undo.undo()
        #expect(try await store.load().timeZone == .newYork)
        _ = try await undo.redo()
        #expect(try await store.load().timeZone == .hongKong)
    }

    @Test("PersonValues reads and applies timeZone and timeFormat cleanly and ignores unknown strings")
    func personValuesRoundTrip() {
        var settings = KeelSettings()
        settings.timeZone = .sydney
        settings.timeFormat = .hour24

        let map = settings.personSettings
        #expect(map[.timeZone] == .text("Australia/Sydney"))
        #expect(map[.timeFormat] == .text("24h"))

        var target = KeelSettings()
        target.take(map, risks: [])
        #expect(target.timeZone == .sydney)
        #expect(target.timeFormat == .hour24)

        // Unknown values leave existing settings untouched
        target.take([.timeZone: .text("unknown_zone"), .timeFormat: .text("unknown_fmt")], risks: [])
        #expect(target.timeZone == .sydney)
        #expect(target.timeFormat == .hour24)
    }
}
