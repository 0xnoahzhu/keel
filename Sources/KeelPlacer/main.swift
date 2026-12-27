import AppKit
import Darwin
import KeelUpdate

// The helper that puts a new version of Keel in place (`A193`). It lies inside Keel, at Contents/MacOS/KeelPlacer, and works only for the
// Keel it lies in, when that one has started it. Started by hand or with any argument it ends at once and changes nothing (`UpdateHelper`).

/// Lets macOS open exactly this copy, as a click in the Finder does.
private struct WorkspaceOpener: AppOpening {
    func open(_ app: URL, argument: String) async throws -> pid_t {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = [argument]
        configuration.allowsRunningApplicationSubstitution = false
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration).processIdentifier
    }
}

let outcome = await UpdateHelper(prover: AppProver(code: CodeProof()), opener: WorkspaceOpener()).run()
exit(outcome.rawValue)
