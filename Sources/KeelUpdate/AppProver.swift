import CoreFoundation
import Foundation
import KeelDomain

/// Asks who signed an app and whether it is whole. `CodeProof` asks macOS; tests, which may use no certificate, have one of their own.
package protocol CodeProving: Sendable {
    /// The team of an app that is whole and signed with a Developer ID under `identifier`. A copy signed ad hoc has none, and this throws.
    func team(of app: URL, identifier: String) throws -> String
    func prove(_ app: URL, identifier: String, team: String) throws
    func proveRunning(_ process: pid_t, identifier: String, team: String) throws
}

/// Everything that has to be true of an app before it takes the place of the running Keel (`A193`). It is asked three times: when the package
/// is unpacked, by the helper right before the exchange, and once more at the place where the app then lies.
package struct AppProver: Sendable {
    package static let identifier = "app.nevorix.keel"

    package let code: any CodeProving
    /// The macOS and the processor of this Mac; tests set others.
    let system: OperatingSystemVersion
    let processor: Int

    package init(code: any CodeProving, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion, processor: Int = AppProver.processorOfThisMac) {
        self.code = code
        self.system = system
        self.processor = processor
    }

    package static var processorOfThisMac: Int {
        #if arch(arm64)
        kCFBundleExecutableArchitectureARM64
        #else
        kCFBundleExecutableArchitectureX86_64
        #endif
    }

    /// The team that the running Keel, `app`, is signed by.
    package func team(of app: URL) throws -> String { try code.team(of: app, identifier: Self.identifier) }

    /// `app` is the announced version, higher than `running`, from the same team, whole, and it runs on this Mac.
    package func prove(_ app: URL, is announced: AppVersion, after running: AppVersion, team: String) throws {
        let version = try Self.version(of: app)
        guard version == announced else { throw UpdateRefusal("version \(version), announced was \(announced)") }
        guard version > running else { throw UpdateRefusal("version \(version) is not newer than \(running)") }
        try proveRunsHere(app)
        try code.prove(app, identifier: Self.identifier, team: team)
    }

    /// Reads the file itself: `Bundle` would answer out of its memory about an app that lay at the same place before.
    package static func information(of app: URL) throws -> [String: Any] {
        let file = app.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: file),
              let information = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw UpdateRefusal("no Info.plist") }
        return information
    }

    package static func version(of app: URL) throws -> AppVersion {
        let information = try information(of: app)
        guard information["CFBundleIdentifier"] as? String == identifier else { throw UpdateRefusal("another identifier") }
        guard let text = information["CFBundleShortVersionString"] as? String, let version = AppVersion(parsing: text), version.displayString == text else {
            throw UpdateRefusal("no version")
        }
        return version
    }

    /// The program of an app: a plain name inside `Contents/MacOS`.
    package static func program(of app: URL) throws -> URL {
        guard let name = try information(of: app)["CFBundleExecutable"] as? String, !name.isEmpty, !name.contains("/"), name != "..", name != "." else {
            throw UpdateRefusal("no program")
        }
        return app.appending(path: "Contents/MacOS").appending(path: name)
    }

    private func proveRunsHere(_ app: URL) throws {
        guard let text = try Self.information(of: app)["LSMinimumSystemVersion"] as? String else { throw UpdateRefusal("no word about the system it needs") }
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(numbers.count), numbers.allSatisfy({ $0 != nil }) else { throw UpdateRefusal("no word about the system it needs") }
        let needed = numbers.compactMap(\.self) + [0, 0]
        guard (system.majorVersion, system.minorVersion, system.patchVersion) >= (needed[0], needed[1], needed[2]) else {
            throw UpdateRefusal("it needs a newer system")
        }
        let processors = CFBundleCopyExecutableArchitecturesForURL(app as CFURL) as? [Int] ?? []
        guard processors.contains(processor) else { throw UpdateRefusal("it does not run on this processor") }
    }
}
