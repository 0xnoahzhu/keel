import Darwin
import Foundation
import KeelDomain
import KeelUpdate
import KeelUpdateRehearsalKit

// The program inside the invented apps of the tests (`InventedApp`), as Keel and as its helper; which one it is says its name.
//   KeelApp hand-over <version> goes|crashes|stays|meddles    the running Keel at the moment of an update
//   KeelApp --after-update                                    the Keel that the helper opened: does what its Info.plist says
//   KeelPlacer                                                the helper, the same code as the real one, but for the proof and the way to open
// Every start leaves a line in `<folder of the app>/starts.txt`, and every program ends by itself, at the latest after a minute.

guard let own = UpdatePlaces.program(of: getpid()), let places = UpdatePlaces(program: own) else {
    print("this program only runs inside an invented app")
    exit(2)
}
let home = places.app.deletingLastPathComponent()
let information = (try? AppProver.information(of: places.app)) ?? [:]
let version = try AppProver.version(of: places.app)
let prover = AppProver(code: InventedProof())
alarm(60)

func note(_ line: String) {
    let file = open(home.appending(path: "starts.txt").path(percentEncoded: false), O_WRONLY | O_CREAT | O_APPEND, 0o600)
    let bytes = Array((line + "\n").utf8)
    _ = write(file, bytes, bytes.count)
    close(file)
}

/// Starts the program of the app itself: macOS learns nothing of an invented app.
struct DirectOpener: AppOpening {
    func open(_ app: URL, argument: String) async throws -> pid_t {
        let process = Process()
        process.executableURL = try AppProver.program(of: app)
        process.arguments = [argument]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        return process.processIdentifier
    }
}

if URL(filePath: own).lastPathComponent == "KeelPlacer" {
    var patience = UpdateHelper.Patience()
    patience.standing = .seconds(information["InventedPatience"] as? Int ?? 20)
    patience.end = .seconds(10)
    let helper = UpdateHelper(prover: prover, opener: DirectOpener(), patience: patience, exchangesInOneStep: information["InventedOneStep"] as? Bool ?? true)
    let outcome = await helper.run()
    note("helper \(outcome)")
    exit(outcome.rawValue)
}

let arguments = CommandLine.arguments
if arguments.contains(UpdatePlaces.afterUpdateOption) {
    note("opened \(version) \(getpid())")
    switch information["InventedManner"] as? String {
    case "ends": exit(0)
    case "silent":
        // Not even a friendly word ends it.
        signal(SIGTERM, SIG_IGN)
    default:
        let arrival = places.arrive(as: version)
        note("arrived \(version) \(arrival.map { $0.failure ?? "stands" } ?? "nothing")")
    }
    // Until the test is over.
    while !FileManager.default.fileExists(atPath: home.appending(path: "end").path(percentEncoded: false)) { try await Task.sleep(for: .milliseconds(50)) }
    exit(0)
}

struct NoTransport: ReleaseTransportProtocol {
    let hasAddress = false
    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse { throw ReleaseTransportError.noAddress }
}

guard arguments.count == 4, arguments[1] == "hand-over", let next = AppVersion(parsing: arguments[2]), let page = URL(string: "https://github.com") else { exit(2) }
let installer = UpdateInstaller(app: places.app, version: version, downloads: home.appending(path: "update"), transport: NoTransport(), prover: prover, log: .silent)
do {
    try await installer.handOver(ReleaseInfo(version: next, tag: arguments[2], sizeBytes: nil, pageURL: page, notes: .empty))
} catch {
    note("not handed over: \(error)")
    exit(3)
}
note("handed over")
switch arguments[3] {
case "crashes": kill(getpid(), SIGKILL)
case "stays":
    installer.stayOpen()
    try await Task.sleep(for: .seconds(2))
case "meddles":
    // Somebody changes the new version while Keel closes.
    try Data("other words".utf8).write(to: places.waiting.appending(path: "Contents/Resources/words.txt"))
    installer.closingInOrder()
default: installer.closingInOrder()
}
exit(0)
