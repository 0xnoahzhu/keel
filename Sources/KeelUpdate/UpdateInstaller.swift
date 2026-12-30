import Foundation
import KeelDomain
import Synchronization

/// Downloads a new version, proves it, and hands it to the helper (`A193`). It exists only in a Keel that was opened in the ordinary way.
///
/// Whatever is not as it has to be ends with a refusal, and the running Keel stays untouched.
public final class UpdateInstaller: ReleaseInstalling, Sendable {
    /// So much is free afterwards.
    static let spare: Int64 = 100_000_000
    /// The unpacked app, as a multiple of its archive, before the archive can be asked.
    static let growth: Int64 = 5

    private let places: UpdatePlaces
    private let version: AppVersion
    private let downloads: URL
    private let transport: any ReleaseTransportProtocol
    private let prover: AppProver
    private let freeSpace: @Sendable (URL) -> Int64?
    private let log: KeelLog
    private let link = Mutex<HelperLink?>(nil)
    /// Something of an update lies on the disk that no helper has taken over.
    private let hasLeavings = Mutex(false)

    /// - Parameters:
    ///   - app: The Keel that runs.
    ///   - downloads: A folder of its own beside Keel's caches; it is there only during an update.
    public convenience init(app: URL, version: AppVersion, downloads: URL, transport: any ReleaseTransportProtocol, log: KeelLog) {
        self.init(app: app, version: version, downloads: downloads, transport: transport, prover: AppProver(code: CodeProof()), log: log)
    }

    package init(
        app: URL, version: AppVersion, downloads: URL, transport: any ReleaseTransportProtocol, prover: AppProver,
        freeSpace: @escaping @Sendable (URL) -> Int64? = UpdateInstaller.freeSpace, log: KeelLog
    ) {
        places = UpdatePlaces(app: app)
        self.version = version
        self.downloads = downloads
        self.transport = transport
        self.prover = prover
        self.freeSpace = freeSpace
        self.log = log
    }

    @concurrent public func canInstall() async -> Bool {
        do {
            _ = try prover.team(of: places.app)
            return true
        } catch {
            log.write(.app, "update-by-hand-only", ["why": Self.why(error)])
            return false
        }
    }

    @concurrent public func prepare(_ release: ReleaseInfo, progress: @escaping @Sendable (Int) -> Void) async throws {
        do {
            hasLeavings.withLock { $0 = true }
            defer { try? FileManager.default.removeItem(at: downloads) }
            try await getAndProve(release, progress)
        } catch {
            // What was refused does not stay beside Keel.
            try? places.removeFolder()
            throw told(error, "update-refused", release)
        }
    }

    private func getAndProve(_ release: ReleaseInfo, _ progress: @escaping @Sendable (Int) -> Void) async throws {
        guard let package = release.package else { throw UpdateRefusal("no archive") }
        guard let announced = package.sha256 else { throw UpdateRefusal("no digest") }
        guard (0...ReleasePackage.largest).contains(package.size) else { throw UpdateRefusal("an archive of \(package.size) bytes") }
        guard release.version > version else { throw UpdateRefusal("version \(release.version) is not newer than \(version)") }
        let team = try prover.team(of: places.app)
        try places.checkRight()
        try places.makeFolder()

        // What an earlier download left goes first; then the room is looked at, before a byte is asked for.
        try? FileManager.default.removeItem(at: downloads)
        do { try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch {
            throw Self.refusal(ofFiles: error, "the folder of the download")
        }
        try checkSpace(at: downloads, for: package.size + (isOneVolume() ? Self.growth * package.size : 0), "the download")
        try checkSpace(at: places.folder, for: Self.growth * package.size, "the new version")

        log.write(.do, "update-download", ["version": release.version.displayString, "bytes": Int(package.size)])
        let file = downloads.appending(path: "Keel.zip")
        let digest = try await transport.download(package, to: file, progress: progress)
        let length = (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value ?? -1
        guard length == package.size else { throw UpdateRefusal("\(length) bytes, announced were \(package.size)") }
        guard digest == announced else { throw UpdateRefusal("another digest") }
        try Task.checkCancellation()

        let archive = try PackageArchive(contentsOf: file)
        try checkSpace(at: places.folder, for: archive.unpackedSize, "the new version")
        try archive.unpack(into: places.folder)
        try Task.checkCancellation()
        try prover.prove(places.waiting, is: release.version, after: version, team: team)
        log.write(.do, "update-proved", ["version": release.version.displayString, "bytes": Int(length), "unpacked": Int(archive.unpackedSize)])
    }

    @concurrent public func handOver(_ release: ReleaseInfo) async throws {
        do {
            // The helper comes out of this Keel: it is proved once more before anything of it is started.
            _ = try prover.team(of: places.app)
            let new = try await HelperLink.start(in: places, UpdateOrder(from: version, to: release.version))
            link.withLock { $0 = new }
            log.write(.do, "update-handed-over", ["version": release.version.displayString])
        } catch {
            try? places.removeFolder()
            throw told(error, "update-not-handed-over", release)
        }
    }

    public func closingInOrder() {
        let isHandedOver = link.withLock { link in
            link?.closingInOrder()
            return link != nil
        }
        // Quit in the middle of a download, while ready without confirmation, or after the person had called the closing off: nothing stays behind.
        guard !isHandedOver else { return }
        removeLeavings()
    }

    public func stayOpen() {
        link.withLock {
            $0?.letGo()
            $0 = nil
        }
    }

    public func discard() {
        let isHandedOver = link.withLock { $0 != nil }
        guard !isHandedOver else { return }
        removeLeavings()
    }

    private func removeLeavings() {
        guard hasLeavings.withLock({ $0 }) else { return }
        try? FileManager.default.removeItem(at: downloads)
        if (try? places.removeFolder()) != nil {
            hasLeavings.withLock { $0 = false }
        }
    }

    // MARK: Reasons

    private static func why(_ error: any Error) -> String {
        (error as? UpdateRefusal)?.why ?? "error \((error as NSError).domain) \((error as NSError).code)"
    }

    /// What the page About is told; the log gets the exact reason.
    private func told(_ error: any Error, _ event: String, _ release: ReleaseInfo) -> any Error {
        if error is CancellationError {
            log.write(.do, "update-called-off", ["version": release.version.displayString])
            return error
        }
        let told: ReleaseInstallError = switch error {
        case let refusal as UpdateRefusal: .refused(refusal.kind, why: refusal.why)
        case ReleaseTransportError.wrongLength(let announced, let got): .refused(.notVerified, why: "\(got) bytes, announced were \(announced)")
        case ReleaseTransportError.cannotWrite(let code):
            { let refusal = UpdateRefusal.system("the download", code); return .refused(refusal.kind, why: refusal.why) }()
        case ReleaseTransportError.disallowedURL, ReleaseTransportError.redirectRefused: .refused(.notVerified, why: "a download from another place")
        case ReleaseTransportError.badStatus(let status): .connection("status \(status)")
        case let transport as ReleaseTransportError: .connection("\(transport)")
        default: .refused(.notVerified, why: Self.why(error))
        }
        switch told {
        case .connection(let why): log.write(.error, "update-download-broke", ["version": release.version.displayString, "why": why])
        case .refused(let kind, let why): log.write(.fault, event, ["version": release.version.displayString, "said": kind.rawValue, "why": why])
        }
        return told
    }

    private static func refusal(ofFiles error: any Error, _ what: String) -> UpdateRefusal {
        let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil }
        return .system(what, code ?? 0)
    }

    // MARK: Room

    /// `volumeAvailableCapacityForImportantUsage` is 0 on some volumes that are not the one of the system: the larger answer counts.
    package static func freeSpace(at place: URL) -> Int64? {
        var place = place
        place.removeAllCachedResourceValues()
        guard let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        let answers = [values.volumeAvailableCapacity.map(Int64.init), values.volumeAvailableCapacityForImportantUsage].compactMap(\.self)
        return answers.max()
    }

    private func checkSpace(at place: URL, for bytes: Int64, _ what: String) throws {
        // A volume that does not say how much is free finds out while it writes.
        guard let free = freeSpace(place) else { return }
        guard free >= bytes + Self.spare else { throw UpdateRefusal("\(what): \(free) bytes free, \(bytes + Self.spare) needed", .noSpace) }
    }

    private func isOneVolume() -> Bool {
        let volumes = [downloads, places.folder].map { try? $0.resourceValues(forKeys: [.volumeURLKey]).volume }
        return volumes[0] == volumes[1]
    }
}
