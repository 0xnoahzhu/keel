import Darwin
import Foundation
import KeelDomain
import Synchronization

/// The running Keel's end of the line to its helper (`A193`). The one place where Keel starts another program (rule 22): the helper that lies
/// inside the same signed Keel, after that Keel has been proved. The helper lives only as long as Keel holds the line, until Keel says that
/// it closes in order.
final class HelperLink: Sendable {
    static let helperName = "KeelPlacer"

    private struct State {
        var input: FileHandle?
    }

    private let state: Mutex<State>
    private let process: Process

    /// Starts the helper and returns once it has said that everything holds.
    static func start(in places: UpdatePlaces, _ order: UpdateOrder, patience: Duration = .seconds(60)) async throws -> HelperLink {
        let process = Process()
        process.executableURL = places.app.appending(path: "Contents/MacOS").appending(path: helperName)
        process.arguments = []
        // Nothing of the surroundings of Keel but what a program of this person needs.
        process.environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "__CF_USER_TEXT_ENCODING"].contains($0.key) }
        process.currentDirectoryURL = URL(filePath: "/")
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateRefusal("the helper does not start (\((error as NSError).code))") }
        let link = HelperLink(process, input.fileHandleForWriting)
        do {
            var line = try JSONEncoder().encode(order)
            line.append(10)
            guard link.write(line) else { throw UpdateRefusal("the helper does not listen") }
            let answer = await answer(from: output.fileHandleForReading, within: patience)
            guard answer == "ready" else { throw UpdateRefusal("the helper: \(answer ?? "no answer")") }
        } catch {
            link.letGo()
            throw error
        }
        return link
    }

    private init(_ process: Process, _ input: FileHandle) {
        self.process = process
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        state = Mutex(State(input: input))
    }

    deinit { letGo() }

    /// Keel ends now, and its files are written: the helper may begin once the process is gone.
    func closingInOrder() {
        _ = write(Data("go\n".utf8))
    }

    /// The helper reads the end of the line, and ends without having changed anything. After `closingInOrder` this changes nothing any more.
    func letGo() {
        state.withLock {
            try? $0.input?.close()
            $0.input = nil
        }
    }

    private func write(_ data: Data) -> Bool {
        state.withLock { state in
            guard let input = state.input else { return false }
            return (try? input.write(contentsOf: data)) != nil
        }
    }

    /// The first line the helper says, `nil` when it ends without one or takes too long.
    private static func answer(from output: FileHandle, within patience: Duration) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let deadline = ContinuousClock.now + patience
                var bytes: [UInt8] = []
                while ContinuousClock.now < deadline, bytes.count < 4_096 {
                    var look = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
                    guard poll(&look, 1, 200) > 0 else { continue }
                    var room = [UInt8](repeating: 0, count: 1_024)
                    let count = read(output.fileDescriptor, &room, room.count)
                    guard count > 0 else { break }
                    bytes += room[..<count]
                    if let end = bytes.firstIndex(of: 10) { return done.resume(returning: String(decoding: bytes[..<end], as: UTF8.self)) }
                }
                done.resume(returning: nil)
            }
        }
    }
}
