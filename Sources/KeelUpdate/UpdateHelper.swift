import Darwin
import Foundation
import KeelDomain

/// Opens an app and ends exactly the process that came of it. The helper asks macOS (`Sources/KeelPlacer`); tests start their invented apps.
package protocol AppOpening: Sendable {
    func open(_ app: URL, argument: String) async throws -> pid_t
}

/// The work of the helper (`A193`): wait for the end of the Keel that started it, exchange the two versions, open the new one, and take
/// everything back when the new one does not say within a minute that it stands.
///
/// It takes no argument and is told no path. Where it works follows from where it lies itself: inside the running Keel. Started by hand, by
/// another program or with any argument it changes nothing.
package struct UpdateHelper: Sendable {
    package struct Patience: Sendable {
        package var order = Duration.seconds(10)
        /// Keel said that it is closing: so long it may take.
        package var end = Duration.seconds(60)
        package var standing = Duration.seconds(60)
        package init() {}
    }

    /// The exit codes; only tests read them.
    package enum Outcome: Int32, Sendable {
        case done = 0
        /// Started in another way than by Keel: nothing was touched.
        case notCalledByKeel = 64
        /// Keel stayed open, or ended without having said that it closes in order: nothing was touched.
        case calledOff = 65
        /// What waits, or Keel itself, did not hold: nothing was touched.
        case refused = 66
        /// The old one is at its place and open again.
        case putBack = 67
    }

    let prover: AppProver
    let opener: any AppOpening
    let patience: Patience
    let exchangesInOneStep: Bool

    package init(prover: AppProver, opener: any AppOpening, patience: Patience = Patience(), exchangesInOneStep: Bool = true) {
        self.prover = prover
        self.opener = opener
        self.patience = patience
        self.exchangesInOneStep = exchangesInOneStep
    }

    package func run(arguments: [String] = CommandLine.arguments) async -> Outcome {
        guard arguments.count == 1, let own = UpdatePlaces.program(of: getpid()), let places = UpdatePlaces(program: own) else { return .notCalledByKeel }
        let keel = getppid()
        guard keel > 1, let program = try? AppProver.program(of: places.app), let parent = UpdatePlaces.program(of: keel),
              parent == UpdatePlaces.resolved(program) else { return .notCalledByKeel }
        // From here on macOS tells the end of this one process, whatever number another one gets later.
        guard let watch = ProcessWatch(keel), getppid() == keel else { return .notCalledByKeel }
        let words = Words()
        guard let line = words.next(within: patience.order, or: watch), let order = try? JSONDecoder().decode(UpdateOrder.self, from: Data(line.utf8)) else {
            return .notCalledByKeel
        }

        let team: String
        let lock: FolderLock
        do {
            (team, lock) = try prepareExchange(in: places, order: order) { team in
                try prover.code.proveRunning(keel, identifier: AppProver.identifier, team: team)
            }
        } catch {
            Words.say("refused \(Self.why(error))")
            return .refused
        }
        Words.say("ready")
        guard words.next(within: nil, or: watch) == "go" else { return .calledOff }
        guard watch.ends(within: patience.end) else { return .calledOff }
        // Out of the group of Keel, which macOS may clear away behind it.
        _ = setsid()

        return await completeExchange(in: places, order: order, team: team, lock: lock)
    }

    /// Proves the installed app and waiting update, locks the update folder, and records the order before Keel closes.
    package func prepareExchange(
        in places: UpdatePlaces, order: UpdateOrder, checkParent: (String) throws -> Void = { _ in }
    ) throws -> (team: String, lock: FolderLock) {
        guard try AppProver.version(of: places.app) == order.from else { throw UpdateRefusal("Keel is another version") }
        let team = try prover.team(of: places.app)
        try checkParent(team)
        let lock = try places.lockFolder()
        try prover.prove(places.waiting, is: order.to, after: order.from, team: team)
        try JSONEncoder().encode(order).write(to: places.orderFile, options: .atomic)
        return (team, lock)
    }

    /// Proves right before the exchange, swaps the two versions, proves at the final place, opens and waits for standing, or puts the old one back.
    package func completeExchange(in places: UpdatePlaces, order: UpdateOrder, team: String, lock: FolderLock) async -> Outcome {
        do {
            // Nobody may have changed it while Keel was closing: it is proved again right before the exchange, and once more where it lies then.
            try prover.prove(places.waiting, is: order.to, after: order.from, team: team)
            try places.exchange(inOneStep: exchangesInOneStep)
        } catch {
            return await reopen(places, lock, because: error)
        }
        do {
            try prover.prove(places.app, is: order.to, after: order.from, team: team)
            try await openAndWait(places, order)
        } catch {
            // Should the way back fail, the new one stays: some Keel has to be there.
            do { try places.exchange(inOneStep: exchangesInOneStep) } catch let second {
                return await reopen(places, lock, because: UpdateRefusal("\(Self.why(error)); and the old one could not be put back: \(Self.why(second))"))
            }
            return await reopen(places, lock, because: error)
        }
        try? FileManager.default.removeItem(at: places.folder)
        lock.release()
        return .done
    }

    private static func why(_ error: any Error) -> String {
        (error as? UpdateRefusal)?.why ?? "error \((error as NSError).domain) \((error as NSError).code)"
    }

    /// The new one is open and has said that it stands; otherwise it is ended and this throws.
    private func openAndWait(_ places: UpdatePlaces, _ order: UpdateOrder) async throws {
        let process = try await opener.open(places.app, argument: UpdatePlaces.afterUpdateOption)
        guard let watch = ProcessWatch(process) else { throw UpdateRefusal("the new one ended at once") }
        let deadline = ContinuousClock.now + patience.standing
        while ContinuousClock.now < deadline {
            if let data = try? Data(contentsOf: places.standingFile), let standing = try? JSONDecoder().decode(UpdateStanding.self, from: data),
               standing.process == process, standing.version == order.to { return }
            guard !watch.ends(within: .milliseconds(200)) else { throw UpdateRefusal("the new one ended before it stood") }
        }
        // The process that this helper opened, watched since then: its number belongs to nobody else.
        kill(process, SIGTERM)
        if !watch.ends(within: .seconds(5)) {
            kill(process, SIGKILL)
            _ = watch.ends(within: .seconds(5))
        }
        throw UpdateRefusal("the new one did not stand in time")
    }

    private func reopen(_ places: UpdatePlaces, _ lock: FolderLock, because error: any Error) async -> Outcome {
        let refusal = error as? UpdateRefusal ?? UpdateRefusal(Self.why(error))
        try? JSONEncoder().encode(UpdateFailure(why: refusal.why, kind: refusal.kind)).write(to: places.failureFile, options: .atomic)
        // The Keel that opens now reads why, and removes the folder.
        lock.release()
        _ = try? await opener.open(places.app, argument: UpdatePlaces.afterUpdateOption)
        return .putBack
    }
}

extension UpdatePlaces {
    /// As macOS names the place of a running program: without links on the way.
    static func resolved(_ file: URL) -> String? {
        guard let path = realpath(file.path(percentEncoded: false), nil) else { return nil }
        defer { free(path) }
        return String(cString: path)
    }
}

/// Tells the end of one process, that of the moment it was made; the number may be given to another one afterwards.
final class ProcessWatch: Sendable {
    private let queue: Int32

    init?(_ process: pid_t) {
        queue = kqueue()
        guard queue >= 0 else { return nil }
        var event = kevent(ident: UInt(process), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ENABLE), fflags: UInt32(NOTE_EXIT), data: 0, udata: nil)
        guard kevent(queue, &event, 1, nil, 0, nil) == 0 else {
            close(queue)
            return nil
        }
    }

    deinit { close(queue) }

    /// Waits so long for the end. Once it has ended the answer stays `true`.
    func ends(within time: Duration) -> Bool {
        let deadline = ContinuousClock.now + time
        while true {
            let left = max(.zero, deadline - .now).components
            // Only looks: poll says that there is something to read and leaves it there.
            var look = pollfd(fd: queue, events: Int16(POLLIN), revents: 0)
            let answer = poll(&look, 1, Int32(min(1_000_000, left.seconds * 1_000 + (left.attoseconds + 999_999_999_999_999) / 1_000_000_000_000_000)))
            if answer > 0 { return true }
            if answer == 0 || errno != EINTR { return false }
        }
    }
}

/// The lines between Keel and its helper: standard input and output, which only the two of them have.
private final class Words {
    private var kept: [UInt8] = []

    static func say(_ line: String) {
        _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
        let bytes = Array((line + "\n").utf8)
        _ = write(STDOUT_FILENO, bytes, bytes.count)
    }

    /// The next line; `nil` at the end of the input, after `time`, or when Keel has ended without a line.
    func next(within time: Duration?, or keel: ProcessWatch) -> String? {
        let deadline = time.map { ContinuousClock.now + $0 }
        while true {
            if let end = kept.firstIndex(of: 10) {
                defer { kept.removeFirst(end + 1) }
                return String(decoding: kept[..<end], as: UTF8.self)
            }
            guard kept.count < 4_096 else { return nil }
            if let deadline, ContinuousClock.now >= deadline { return nil }
            var look = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let answer = poll(&look, 1, 200)
            if answer < 0, errno != EINTR { return nil }
            if answer > 0 {
                var room = [UInt8](repeating: 0, count: 1_024)
                let count = read(STDIN_FILENO, &room, room.count)
                guard count > 0 else { return nil }
                kept += room[..<count]
            } else if keel.ends(within: .zero) {
                // Nothing to read, and nobody left who could write.
                return nil
            }
        }
    }
}
