import Darwin
import Foundation
import KeelDomain
import Synchronization

/// The folder beside the running Keel, on the same volume, where the new version waits and where the old one lies until the new one stands
/// (`A193`). Everybody works its place out from where the running program lies; it is told to nobody.
package struct UpdatePlaces: Sendable, Hashable {
    package static let folderName = ".Keel Update"
    /// Said to the Keel that the helper opens, so that no other start looks into the folder.
    package static let afterUpdateOption = "--after-update"

    package let app: URL
    package var folder: URL { app.deletingLastPathComponent().appending(path: Self.folderName, directoryHint: .isDirectory) }
    /// The new version before the exchange, the old one after it.
    package var waiting: URL { folder.appending(path: PackageArchive.appName, directoryHint: .isDirectory) }
    /// Between the two steps on a volume that cannot exchange two names at once.
    var aside: URL { folder.appending(path: "Aside.app", directoryHint: .isDirectory) }
    var orderFile: URL { folder.appending(path: "update.json") }
    var standingFile: URL { folder.appending(path: "stands.json") }
    var failureFile: URL { folder.appending(path: "failure.json") }

    package init(app: URL) { self.app = app }

    /// The app around a program at `<app>/Contents/MacOS/<name>`; `nil` for any other place.
    package init?(program: String) {
        let steps = URL(filePath: program).pathComponents
        guard steps.count > 4, steps[steps.count - 2] == "MacOS", steps[steps.count - 3] == "Contents", steps[steps.count - 4].hasSuffix(".app") else { return nil }
        app = URL(filePath: program).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Without the slash that a folder ends with in a `URL`: with it macOS would follow a link that lies there.
    static func path(_ place: URL) -> String {
        let path = place.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The path of the file that a process runs, from macOS itself.
    package static func program(of process: pid_t) -> String? {
        var room = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(process, &room, UInt32(room.count)) > 0 else { return nil }
        return room.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
    }

    // MARK: The folder

    /// Whether Keel may be renamed where it lies: its folder, and the app itself, whose place changes.
    package func checkRight() throws {
        for place in [app.deletingLastPathComponent(), app] where access(Self.path(place), W_OK) != 0 {
            throw UpdateRefusal.system("the place of Keel")
        }
    }

    /// An empty folder of its own. What an earlier update left is removed, unless a helper still works with it.
    package func makeFolder() throws {
        try removeFolder()
        guard mkdir(Self.path(folder), 0o700) == 0 else { throw UpdateRefusal.system("the folder of the update") }
    }

    package func removeFolder() throws {
        var status = stat()
        guard lstat(Self.path(folder), &status) == 0 else { return }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == getuid() else { throw UpdateRefusal("something else lies at the folder of the update") }
        let lock = try lockFolder()
        defer { lock.release() }
        do { try FileManager.default.removeItem(at: folder) } catch {
            throw UpdateRefusal.system("the old folder of the update", Int32(((error as NSError).underlyingErrors.first as NSError?)?.code ?? 0))
        }
    }

    /// Only one works with the folder at a time.
    package func lockFolder() throws -> FolderLock {
        let handle = open(Self.path(folder), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else { throw UpdateRefusal.system("the folder of the update") }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            close(handle)
            throw UpdateRefusal("another update is under way")
        }
        return FolderLock(handle)
    }

    // MARK: The exchange

    /// The app at `app` and the one that waits change places. In one step where the volume can: at no moment there is no Keel.
    package func exchange(inOneStep: Bool = true) throws {
        let here = Self.path(app), there = Self.path(waiting)
        if inOneStep {
            if renamex_np(there, here, UInt32(RENAME_SWAP)) == 0 { return }
            guard errno == ENOTSUP || errno == EINVAL else { throw UpdateRefusal.system("the exchange") }
        }
        let between = Self.path(aside)
        guard rename(here, between) == 0 else { throw UpdateRefusal.system("the old one aside") }
        guard rename(there, here) == 0 else {
            let code = errno
            _ = rename(between, here)
            throw UpdateRefusal.system("the new one in its place", code)
        }
        guard rename(between, there) == 0 else { throw UpdateRefusal.system("the old one to its place") }
    }
}

/// The hold on the folder of an update. It goes with its holder, however that one ends.
package final class FolderLock: Sendable {
    private let handle: Mutex<Int32?>

    init(_ handle: Int32) { self.handle = Mutex(handle) }
    deinit { release() }

    package func release() {
        handle.withLock {
            if let open = $0 { close(open) }
            $0 = nil
        }
    }
}

/// What the running Keel hands to the helper, and the helper to the Keel it opens. No path is in it.
package struct UpdateOrder: Sendable, Hashable, Codable {
    package let from: AppVersion
    package let to: AppVersion

    package init(from: AppVersion, to: AppVersion) {
        self.from = from
        self.to = to
    }
}

struct UpdateStanding: Codable {
    let process: Int32
    let version: AppVersion
}

struct UpdateFailure: Codable {
    let why: String
    let kind: ReleaseRefusal
}

extension UpdatePlaces {
    /// Called by a Keel that was opened with `--after-update`, once its window is there. The new version says that it stands, and the helper
    /// removes the old one; the old version, opened again, reads why, and removes what is left.
    package func arrive(as version: AppVersion, process: pid_t = getpid()) -> ReleaseArrival? {
        func read<Value: Decodable>(_ file: URL, _: Value.Type) -> Value? {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        guard let order = read(orderFile, UpdateOrder.self) else { return nil }
        if let failure = read(failureFile, UpdateFailure.self) {
            // Were this the new one, because the old one could not be put back, the old one would lie there: it is kept.
            if version == order.from { try? removeFolder() }
            return ReleaseArrival(from: order.from, to: order.to, failure: failure.why, refusal: failure.kind)
        }
        guard version == order.to, let words = try? JSONEncoder().encode(UpdateStanding(process: process, version: version)),
              (try? words.write(to: standingFile, options: .atomic)) != nil else { return nil }
        return ReleaseArrival(from: order.from, to: order.to, failure: nil, refusal: nil)
    }
}
