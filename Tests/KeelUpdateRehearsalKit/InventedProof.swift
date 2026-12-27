import Darwin
import Foundation
import KeelDomain
import KeelUpdate

/// The proof of the tests, which may use no certificate: macOS checks the ad hoc signature of an invented app as strictly as that of Keel, and
/// the team, which only a certificate could give, stands in a file under that seal. No program of Keel knows this type.
package struct InventedProof: CodeProving {
    package static let teamFile = "Contents/Resources/team.txt"

    package init() {}

    package func team(of app: URL, identifier: String) throws -> String {
        try CodeProof.checkWhole(app, requirement: Self.requirement(identifier))
        guard let team = try? String(contentsOf: app.appending(path: Self.teamFile), encoding: .utf8) else { throw UpdateRefusal("no team") }
        return team
    }

    package func prove(_ app: URL, identifier: String, team: String) throws {
        guard try self.team(of: app, identifier: identifier) == team else { throw UpdateRefusal("signed by somebody else or under another name") }
    }

    package func proveRunning(_ process: pid_t, identifier: String, team: String) throws {
        try CodeProof.checkRunning(process, requirement: Self.requirement(identifier))
    }

    private static func requirement(_ identifier: String) -> String { "identifier \"\(identifier)\"" }
}
