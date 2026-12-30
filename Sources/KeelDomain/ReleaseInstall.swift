import Foundation

/// The one archive of a release that Keel can put in place by itself (`A193`): what GitHub says about it, not yet believed.
public struct ReleasePackage: Sendable, Hashable, Codable {
    public let name: String
    public let url: URL
    public let size: Int64
    /// 64 lowercase hexadecimal digits out of the `digest` of the asset; `nil` when GitHub names none, and then nothing is installed.
    public let sha256: String?

    /// Nothing that calls itself larger is asked for; Keel is far below it.
    public static let largest: Int64 = 2_000_000_000

    public init(name: String, url: URL, size: Int64, sha256: String?) {
        self.name = name
        self.url = url
        self.size = size
        self.sha256 = sha256
    }

    /// Reads `sha256:<64 hexadecimal digits>`. Another kind of digest counts as none.
    public static func sha256(fromDigest digest: String?) -> String? {
        guard let digest = digest?.lowercased(), digest.hasPrefix("sha256:") else { return nil }
        let hex = digest.dropFirst("sha256:".count)
        guard hex.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return String(hex)
    }

    /// Only a download of Keel's own releases.
    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com", url.query == nil else { return false }
        let path = url.path(percentEncoded: true)
        return path.hasPrefix("/0xnoahzhu/keel/releases/download/") && !path.contains("..") && !path.contains("%")
    }
}

/// Why Update did nothing, as far as the page About says it. The exact reason stands in the log.
public enum ReleaseRefusal: String, Sendable, Hashable, Codable {
    /// Anything that was not as it has to be.
    case notVerified
    /// The disk is full.
    case noSpace
    /// Keel lies where it may not be replaced.
    case notAllowed
}

public enum ReleaseInstallError: Error, Sendable, Hashable {
    /// The download did not come to its end.
    case connection(String)
    /// `why` is a word for the log and names no path.
    case refused(ReleaseRefusal, why: String)
}

/// What became of the last update, told by the helper to the Keel that it opened.
public struct ReleaseArrival: Sendable, Hashable {
    public let from: AppVersion
    public let to: AppVersion
    /// `nil`: the new version stands. Otherwise the old one was opened again, and this is why, for the log.
    public let failure: String?
    public let refusal: ReleaseRefusal?

    public init(from: AppVersion, to: AppVersion, failure: String?, refusal: ReleaseRefusal?) {
        self.from = from
        self.to = to
        self.failure = failure
        self.refusal = refusal
    }
}

/// Downloads, proves and puts a new version in place (`A193`). Only Keel opened in the ordinary way has one.
public protocol ReleaseInstalling: Sendable {
    /// Whether the running Keel is signed so that a new version can be compared with it. A copy signed ad hoc is not.
    func canInstall() async -> Bool
    /// Downloads and proves, and lays the new version ready beside the running one. Changes nothing of the running one.
    func prepare(_ release: ReleaseInfo, progress: @escaping @Sendable (_ percent: Int) -> Void) async throws
    /// Starts the helper, which waits for the end of Keel. Returns when the helper has proved everything again for itself.
    func handOver(_ release: ReleaseInfo) async throws
    /// Keel is closing now, in order: only this lets the helper begin when Keel has ended.
    func closingInOrder()
    /// Keel stays open: the helper goes away and changes nothing.
    func stayOpen()
    /// Removes a downloaded copy that has not been handed over, when a newer version arrives or Keel quits normally (`A236`).
    func discard()
}
