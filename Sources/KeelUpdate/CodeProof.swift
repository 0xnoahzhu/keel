import Foundation
import Security

/// Proves signatures. The one file of Keel that may `import Security` (rule 21, decided on 2026-12-26 for the software update that the owner
/// asked for): it asks macOS whether an app is whole and who signed it. It puts nothing into the Keychain and takes nothing out of it.
package struct CodeProof: CodeProving {
    /// Every rule of a strict check: each processor's part, everything nested, no link that leads out, nothing unsealed beside a file.
    /// macOS does not go online for it, so it learns nothing here of a certificate that was revoked since.
    /// It works on the thread that asks: spread over others it waited for ever when the tasks of the program had taken them all.
    private static let strict = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures
        | kSecCSRestrictSymlinks | kSecCSRestrictSidebandData | kSecCSSingleThreaded).union(.noNetworkAccess)

    package init() {}

    /// "Signed with a Developer ID of this team, under this identifier": the marks that Apple puts into such a certificate, and the team in it.
    package static func requirement(identifier: String, team: String) throws -> String {
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { throw UpdateRefusal("a team that cannot be") }
        guard identifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { throw UpdateRefusal("an identifier that cannot be") }
        return "anchor apple generic and identifier \"\(identifier)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
    }

    package func team(of app: URL, identifier: String) throws -> String {
        // The name of the team alone proves nothing; that the certificate says the same is asked right after it.
        guard let team = try Self.information(about: app)[kSecCodeInfoTeamIdentifier as String] as? String else { throw UpdateRefusal("no team") }
        try prove(app, identifier: identifier, team: team)
        return team
    }

    package func prove(_ app: URL, identifier: String, team: String) throws {
        try Self.checkWhole(app, requirement: Self.requirement(identifier: identifier, team: team))
    }

    package func proveRunning(_ process: pid_t, identifier: String, team: String) throws {
        try Self.checkRunning(process, requirement: Self.requirement(identifier: identifier, team: team))
    }

    // MARK: What macOS is asked

    /// Reads every file of the app again and compares it with the seal, then asks whether the signature meets `requirement`.
    package static func checkWhole(_ app: URL, requirement text: String) throws {
        let requirement = try requirement(from: text)
        let answer = SecStaticCodeCheckValidityWithErrors(try code(at: app), strict, requirement, nil)
        guard answer == errSecSuccess else { throw refusal(answer) }
    }

    package static func checkRunning(_ process: pid_t, requirement text: String) throws {
        let requirement = try requirement(from: text)
        var code: SecCode?
        let found = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: process] as CFDictionary, [], &code)
        guard found == errSecSuccess, let code else { throw UpdateRefusal("a program without a signature (\(found))") }
        let answer = SecCodeCheckValidity(code, [], requirement)
        guard answer == errSecSuccess else { throw refusal(answer) }
    }

    private static func code(at app: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        let answer = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        guard answer == errSecSuccess, let code else { throw refusal(answer) }
        return code
    }

    private static func information(about app: URL) throws -> [String: Any] {
        var information: CFDictionary?
        let answer = SecCodeCopySigningInformation(try code(at: app), SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        guard answer == errSecSuccess, let information = information as? [String: Any] else { throw refusal(answer) }
        return information
    }

    private static func requirement(from text: String) throws -> SecRequirement {
        var requirement: SecRequirement?
        let answer = SecRequirementCreateWithString(text as CFString, [], &requirement)
        guard answer == errSecSuccess, let requirement else { throw UpdateRefusal("a requirement that cannot be read (\(answer))") }
        return requirement
    }

    private static func refusal(_ answer: OSStatus) -> UpdateRefusal {
        switch answer {
        case errSecCSReqFailed: UpdateRefusal("signed by somebody else or under another name")
        case errSecCSUnsigned: UpdateRefusal("not signed")
        default: UpdateRefusal("the signature does not hold (\(answer))")
        }
    }
}
