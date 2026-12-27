import Foundation
import KeelDomain
import KeelUpdate

/// A little app in the folder of a test. It is called Keel.app and is none: it opens no window and knows nothing of the data of Keel.
package struct InventedApp {
    /// What the program does when the helper has opened it.
    package enum Manner: String, Sendable {
        case stands, silent, ends
    }

    package var version = "0.0.1"
    package var identifier = AppProver.identifier
    /// Another name in the signature than in the Info.plist.
    package var signedIdentifier: String?
    package var team: String? = "INVENTED01"
    package var needs: String? = "27.0"
    package var manner = Manner.stands
    /// How long the helper waits for the new one, in seconds.
    package var patience = 20
    package var exchangesInOneStep = true
    /// `nil`: a tiny program of macOS that ends at once, for apps that are only looked at.
    package var program: URL?
    /// Another program in the place of the helper.
    package var helper: URL?

    package init(version: String = "0.0.1") { self.version = version }

    /// Writes it to `<folder>/Keel.app` and signs it ad hoc: no certificate, no Keychain.
    @discardableResult
    package func write(into folder: URL, isSigned: Bool = true) throws -> URL {
        let app = folder.appending(path: "Keel.app", directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try files.createDirectory(at: app.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        let tiny = URL(filePath: "/usr/bin/true")
        try files.copyItem(at: program ?? tiny, to: app.appending(path: "Contents/MacOS/KeelApp"))
        try files.copyItem(at: helper ?? program ?? tiny, to: app.appending(path: "Contents/MacOS/KeelPlacer"))
        var information: [String: Any] = [
            "CFBundleExecutable": "KeelApp", "CFBundleIdentifier": identifier, "CFBundleName": "Keel", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version, "CFBundleVersion": "1", "LSUIElement": true,
            "InventedManner": manner.rawValue, "InventedPatience": patience, "InventedOneStep": exchangesInOneStep
        ]
        information["LSMinimumSystemVersion"] = needs
        try PropertyListSerialization.data(fromPropertyList: information, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        if let team { try Data(team.utf8).write(to: app.appending(path: InventedProof.teamFile)) }
        try Data("words".utf8).write(to: app.appending(path: "Contents/Resources/words.txt"))
        guard isSigned else {
            try Self.run("/usr/bin/codesign", ["--remove-signature", app.appending(path: "Contents/MacOS/KeelApp").path(percentEncoded: false)])
            return app
        }
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", app.appending(path: "Contents/MacOS/KeelPlacer").path(percentEncoded: false)])
        try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", signedIdentifier ?? identifier, app.path(percentEncoded: false)])
        return app
    }

    /// Runs a program of macOS to its end.
    package static func run(_ program: String, _ arguments: [String], in folder: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateRefusal("\(program) ended with \(process.terminationStatus)") }
    }
}
