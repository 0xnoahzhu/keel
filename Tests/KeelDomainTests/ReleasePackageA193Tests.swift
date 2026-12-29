import Foundation
import Testing
@testable import KeelDomain

@Suite("A193: the archive that GitHub names")
struct ReleasePackageA193Tests {
    private static let digest = String(repeating: "0a", count: 32)

    private func asset(_ name: String = "Keel-0.0.2.zip", size: Int64 = 18_400_000, digest: String? = "sha256:\(Self.digest)", url: String? = nil) -> String {
        let url = url ?? "https://github.com/0xnoahzhu/keel/releases/download/v0.0.2/\(name)"
        return #"{ "name": "\#(name)", "size": \#(size), "browser_download_url": "\#(url)"\#(digest.map { #", "digest": "\#($0)""# } ?? "") }"#
    }

    private func release(_ assets: String...) throws -> ReleaseInfo {
        let json = """
        { "tag_name": "v0.0.2", "draft": false, "prerelease": false, "body": "",
          "html_url": "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2", "assets": [\(assets.joined(separator: ","))] }
        """
        guard case .release(let info) = GitHubReleaseParser.parse(Data(json.utf8)) else { throw ReleaseTransportError.networkError("no release") }
        return info
    }

    @Test("The one archive with its length and digest; the size on the page is the archive's")
    func named() throws {
        let info = try release(asset("notes.txt", size: 12), asset())
        let package = try #require(info.package)
        #expect(package.name == "Keel-0.0.2.zip" && package.size == 18_400_000 && package.sha256 == Self.digest)
        #expect(info.formattedSize == "18.4 MB")
    }

    @Test("A release with both dmg and zip updates through the zip in either asset order, and shows the zip size")
    func dmgAndZipInBothOrders() throws {
        let dmg = asset("Keel-0.0.2.dmg", size: 24_500_000, digest: "sha256:" + String(repeating: "0b", count: 32))
        let zip = asset("Keel-0.0.2.zip", size: 18_400_000, digest: "sha256:\(Self.digest)")

        for pair in [[dmg, zip], [zip, dmg]] {
            let info = try release(pair[0], pair[1])
            let package = try #require(info.package)
            #expect(package.name == "Keel-0.0.2.zip")
            #expect(package.url.absoluteString == "https://github.com/0xnoahzhu/keel/releases/download/v0.0.2/Keel-0.0.2.zip")
            #expect(package.size == 18_400_000)
            #expect(package.sha256 == Self.digest)
            #expect(info.sizeBytes == 18_400_000)
            #expect(info.formattedSize == "18.4 MB")
        }
    }

    @Test("Of several archives only the one called after the version; two that nobody can tell apart are none")
    func several() throws {
        #expect(try release(asset("symbols.zip", size: 5), asset()).package?.size == 18_400_000)
        #expect(try release(asset("a.zip"), asset("b.zip")).package == nil)
        #expect(try release(asset("Keel-0.0.2.dmg")).package == nil)
        #expect(try release(asset(size: 0)).package == nil)
    }

    @Test("Anything but a SHA-256 is no digest", arguments: [
        nil, "", "sha256:", "md5:\(String(repeating: "0a", count: 16))", "sha512:\(String(repeating: "0a", count: 64))", String(repeating: "0a", count: 32),
        "sha256:\(String(repeating: "0a", count: 31))", "sha256:\(String(repeating: "0a", count: 33))", "sha256:\(String(repeating: "0g", count: 32))"
    ] as [String?])
    func noDigest(_ digest: String?) throws {
        let package = try #require(try release(asset(digest: digest)).package)
        #expect(package.sha256 == nil)
    }

    @Test("Only a download of Keel's own releases", arguments: [
        "http://github.com/0xnoahzhu/keel/releases/download/v0.0.2/Keel-0.0.2.zip",
        "https://github.com.example.org/0xnoahzhu/keel/releases/download/v0.0.2/Keel-0.0.2.zip",
        "https://github.com/somebody/keel/releases/download/v0.0.2/Keel-0.0.2.zip",
        "https://github.com/0xnoahzhu/keel/releases/download/../../../../somebody/keel/releases/download/v0.0.2/Keel-0.0.2.zip",
        "https://github.com/0xnoahzhu/keel/releases/download/%2e%2e/Keel-0.0.2.zip",
        "https://github.com/0xnoahzhu/keel/releases/download/v0.0.2/Keel-0.0.2.zip?to=elsewhere",
        "file:///Keel-0.0.2.zip"
    ])
    func elsewhere(_ url: String) throws {
        #expect(try release(asset(url: url)).package == nil)
    }
}
