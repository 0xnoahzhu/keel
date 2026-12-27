import CryptoKit
import Foundation
import KeelDomain
import Synchronization
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

/// A folder of one test, gone with it. A space is in its name, as it is in many a real path.
final class TestFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "keel update \(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func folder(_ name: String) throws -> URL {
        let folder = url.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// An archive in a file.
    func archive(_ entries: [ZipWriter.Entry]) throws -> URL { try file(ZipWriter.archive(entries)) }

    func file(_ data: Data) throws -> URL {
        let file = url.appending(path: "\(UUID().uuidString.prefix(8)).zip")
        try data.write(to: file)
        return file
    }
}

final class LogLines: LogSink, Sendable {
    private let all = Mutex<[LogEntry]>([])
    var entries: [LogEntry] { all.withLock { $0 } }
    func take(_ entry: LogEntry) { all.withLock { $0.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int { 1 }

    /// The reasons the log got for this event.
    func reasons(_ event: String) -> [String] { entries.filter { $0.event == event }.compactMap { $0.fields["why"]?.text } }
}

/// The word of the refusal, or `nil` when nothing was refused.
func refusal(_ work: () throws -> Void) -> String? {
    do {
        try work()
        return nil
    } catch { return (error as? UpdateRefusal)?.why ?? "\(error)" }
}

func version(_ text: String) throws -> AppVersion { try #require(AppVersion(parsing: text)) }

/// The program of the tests that is Keel and helper in an invented app, and the real helper.
enum Built {
    static func program(_ name: String) throws -> URL {
        var image = Dl_info()
        dladdr(#dsohandle, &image)
        var folder = URL(filePath: String(cString: image.dli_fname))
        while folder.pathComponents.count > 2 {
            folder.deleteLastPathComponent()
            let program = folder.appending(path: name)
            if FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false)) { return program }
        }
        throw UpdateRefusal("\(name) is not built")
    }
}

func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
