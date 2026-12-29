import CoreFoundation
import Darwin
import Foundation
import KeelDomain
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

@Suite("A193: the proof of a new version")
struct AppProverTests {
    /// The verdict on an invented 0.0.2 for a running 0.0.1 of the team INVENTED01.
    private func verdict(
        announced: String = "0.0.2", running: String = "0.0.1", prover: AppProver = AppProver(code: InventedProof()),
        _ change: (inout InventedApp) -> Void = { _ in }, after: (URL) throws -> Void = { _ in }
    ) throws -> String? {
        let test = try TestFolder()
        var invented = InventedApp(version: "0.0.2")
        change(&invented)
        let app = try invented.write(into: test.url)
        try after(app)
        let (announced, running) = (try version(announced), try version(running))
        return refusal { try prover.prove(app, is: announced, after: running, team: "INVENTED01") }
    }

    @Test("The announced, higher version of the same team is taken")
    func taken() throws { #expect(try verdict() == nil) }

    @Test("Another version than announced, an equal and a lower one are refused")
    func versions() throws {
        #expect(try verdict(announced: "0.0.3") == "version 0.0.2, announced was 0.0.3")
        #expect(try verdict(running: "0.0.2") == "version 0.0.2 is not newer than 0.0.2")
        #expect(try verdict(running: "0.1.0") == "version 0.0.2 is not newer than 0.1.0")
        #expect(try verdict { $0.version = "0.0.2-beta" } == "no version")
        #expect(try verdict { $0.version = "v0.0.2" } == "no version")
    }

    @Test("Another team, another identifier in the list or in the signature, and no signature are refused")
    func signers() throws {
        let another = "signed by somebody else or under another name"
        #expect(try verdict { $0.team = "INVENTED02" } == another)
        #expect(try verdict { $0.team = nil } == "no team")
        #expect(try verdict { $0.identifier = "com.example.other" } == "another identifier")
        #expect(try verdict { $0.signedIdentifier = "com.example.other" } == another)
    }

    @Test("An app that was changed after it was signed is refused, wherever the change is", arguments: [
        "Contents/Resources/words.txt", "Contents/Resources/new.txt", "Contents/MacOS/KeelPlacer", "Contents/Info.plist"
    ])
    func changed(_ place: String) throws {
        let why = try verdict(after: { app in
            let file = app.appending(path: place)
            var data = (try? Data(contentsOf: file)) ?? Data()
            // The list stays a list.
            if place.hasSuffix("plist") { data = Data(String(decoding: data, as: UTF8.self).replacing("<dict>", with: "<dict><key>A</key><string>b</string>").utf8) } else { data.append(1) }
            try data.write(to: file)
        })
        #expect(why?.hasPrefix("the signature does not hold") == true, "\(why ?? "taken")")
    }

    @Test("A resource that is missing, and a link out of the app that came later, are refused")
    func missing() throws {
        #expect(try verdict(after: { try FileManager.default.removeItem(at: $0.appending(path: "Contents/Resources/words.txt")) }) != nil)
        #expect(try verdict(after: {
            try FileManager.default.createSymbolicLink(atPath: $0.appending(path: "Contents/Resources/out").path(percentEncoded: false), withDestinationPath: "/etc")
        }) != nil)
    }

    @Test("What needs a newer system or another processor is refused")
    func machine() throws {
        #expect(try verdict { $0.needs = "99.0" } == "it needs a newer system")
        #expect(try verdict { $0.needs = nil } == "no word about the system it needs")
        #expect(try verdict { $0.needs = "new" } == "no word about the system it needs")
        let old = AppProver(code: InventedProof(), system: OperatingSystemVersion(majorVersion: 27, minorVersion: 1, patchVersion: 3))
        #expect(try verdict(prover: old) { $0.needs = "27.1.4" } == "it needs a newer system")
        #expect(try verdict(prover: old) { $0.needs = "27.1.3" } == nil)
        let another = AppProver(code: InventedProof(), processor: kCFBundleExecutableArchitecturePPC)
        #expect(try verdict(prover: another) == "it does not run on this processor")
    }

    // MARK: What macOS says itself, asked by the code of Keel

    @Test("The real proof finds no team in a copy that is signed ad hoc, so that it never installs")
    func adHoc() throws {
        let test = try TestFolder()
        let app = try InventedApp(version: "0.0.2").write(into: test.url)
        #expect(refusal { _ = try CodeProof().team(of: app, identifier: AppProver.identifier) } == "no team")
        #expect(refusal { try CodeProof().prove(app, identifier: AppProver.identifier, team: "ABCDE12345") } == "signed by somebody else or under another name")
        #expect(refusal { try CodeProof.checkWhole(app, requirement: "identifier \"\(AppProver.identifier)\"") } == nil)
    }

    @Test("The real proof refuses an app without a signature, and a program of Apple under the requirement of Keel")
    func others() throws {
        let test = try TestFolder()
        let app = try InventedApp(version: "0.0.2").write(into: test.url, isSigned: false)
        #expect(refusal { try CodeProof().prove(app, identifier: AppProver.identifier, team: "ABCDE12345") } != nil)
        #expect(refusal { try CodeProof().prove(URL(filePath: "/usr/bin/true"), identifier: "com.apple.true", team: "ABCDE12345") } == "signed by somebody else or under another name")
    }

    @Test("The requirement names Developer ID, the identifier and the team, and takes no team or identifier that could add words to it")
    func requirement() throws {
        let text = try CodeProof.requirement(identifier: AppProver.identifier, team: "ABCDE12345")
        #expect(text.contains("identifier \"app.nevorix.keel\"") && text.contains("certificate leaf[subject.OU] = \"ABCDE12345\""))
        #expect(text.contains("anchor apple generic") && text.contains("1.2.840.113635.100.6.2.6") && text.contains("1.2.840.113635.100.6.1.13"))
        #expect(refusal { _ = try CodeProof.requirement(identifier: AppProver.identifier, team: "A\" or true") } == "a team that cannot be")
        #expect(refusal { _ = try CodeProof.requirement(identifier: "x\" or anchor apple", team: "ABCDE12345") } == "an identifier that cannot be")
    }

    @Test("A229: real strict signature check accepts com.apple.quarantine and com.apple.provenance on a signed app")
    func quarantineAndProvenanceAccepted() throws {
        let test = try TestFolder()
        let app = try InventedApp(version: "0.0.1").write(into: test.url)
        let quarantine = "0081;69500000;Safari;11111111-2222-3333-4444-555555555555"
        let provenance: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        let targets = [
            app,
            app.appending(path: "Contents/Info.plist"),
            app.appending(path: "Contents/MacOS/KeelApp")
        ]
        for target in targets {
            let path = target.path(percentEncoded: false)
            #expect(quarantine.withCString { setxattr(path, "com.apple.quarantine", $0, strlen($0), 0, 0) } == 0)
            #expect(setxattr(path, "com.apple.provenance", provenance, provenance.count, 0, 0) == 0)
        }
        #expect(refusal { try CodeProof.checkWhole(app, requirement: "identifier \"\(AppProver.identifier)\"") } == nil)
    }
}
