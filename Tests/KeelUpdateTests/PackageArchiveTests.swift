import Foundation
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

@Suite("A193: the archive of a release")
struct PackageArchiveTests {
    private typealias Entry = ZipWriter.Entry

    private static let whole = [
        Entry("Keel.app/", mode: 0o040755), Entry("Keel.app/Contents/", mode: 0o040755),
        Entry("Keel.app/Contents/Info.plist", Data("list".utf8)),
        Entry("Keel.app/Contents/MacOS/Keel", Data(repeating: 7, count: 700_000), mode: 0o104755, isDeflated: true)
    ]

    /// What reading and unpacking says, and that a refused archive has written nothing outside its folder.
    private func verdict(_ data: Data) throws -> String? {
        let test = try TestFolder()
        let target = try test.folder("target")
        let file = try test.file(data)
        let why = refusal { try PackageArchive(contentsOf: file).unpack(into: target) }
        let beside = try FileManager.default.contentsOfDirectory(atPath: test.url.path(percentEncoded: false)).filter { $0 != "target" && $0 != file.lastPathComponent }
        #expect(beside.isEmpty)
        return why
    }

    @Test("A whole one is written as it was: files, folders, links inside, the right to run, and no more rights than that")
    func whole() throws {
        let test = try TestFolder()
        let target = try test.folder("target")
        let entries = Self.whole + [.link("Keel.app/Contents/Current", to: "MacOS/../MacOS/Keel"), Entry("__MACOSX/Keel.app/._Contents", Data("beside".utf8)),
                                      Entry("Keel.app/Contents/._Info.plist", Data("beside".utf8))]
        let archive = try PackageArchive(contentsOf: test.archive(entries))
        try archive.unpack(into: target)
        let files = FileManager.default
        func path(_ name: String) -> String { target.appending(path: name).path(percentEncoded: false) }
        #expect(try files.contentsOfDirectory(atPath: path("")) == ["Keel.app"])
        #expect(files.contents(atPath: path("Keel.app/Contents/Info.plist")) == Data("list".utf8))
        #expect(files.contents(atPath: path("Keel.app/Contents/Current")) == Data(repeating: 7, count: 700_000))
        #expect(try files.attributesOfItem(atPath: path("Keel.app/Contents/MacOS/Keel"))[.posixPermissions] as? Int == 0o755)
        #expect(try files.attributesOfItem(atPath: path("Keel.app/Contents/Info.plist"))[.posixPermissions] as? Int == 0o644)
        #expect(try files.contentsOfDirectory(atPath: path("Keel.app/Contents")).sorted() == ["Current", "Info.plist", "MacOS"])
        #expect(archive.unpackedSize == 700_004 + 19)
    }

    @Test("An archive of ditto, which the release is made with, keeps the signature whole", arguments: [["-c", "-k", "--keepParent"], ["-c", "-k", "--sequesterRsrc", "--keepParent"]])
    func ditto(_ options: [String]) throws {
        let test = try TestFolder()
        let app = try InventedApp(version: "0.0.2").write(into: test.folder("made here"))
        let file = test.url.appending(path: "Keel.zip")
        try InventedApp.run("/usr/bin/ditto", options + [app.path(percentEncoded: false), file.path(percentEncoded: false)])
        let target = try test.folder("target")
        try PackageArchive(contentsOf: file).unpack(into: target)
        #expect(refusal { _ = try InventedProof().team(of: target.appending(path: "Keel.app"), identifier: AppProver.identifier) } == nil)
    }

    @Test("Refused: a path that leads up or begins at the root, a second app, something beside it, a name twice", arguments: [
        ("Keel.app/../../out.txt", "a path that leads up"), ("../out.txt", "a path that leads up"), ("/tmp/out.txt", "an absolute path"),
        ("Keel.app//out.txt", "a name that cannot be"), ("Keel.app/./out.txt", "a name that cannot be"), ("Keel.app/a\u{7}b", "a name that cannot be"),
        ("Other.app/Contents/Info.plist", "something beside Keel.app"), ("install.sh", "something beside Keel.app"),
        ("Keel.app/Contents/Helpers/Keel.app/Contents/Info.plist", "a second app"),
        ("Keel.app/contents/INFO.plist", "a name that stands twice"), ("Keel.app/Contents/Info.plist/more", "a file or a link that is used as a folder")
    ])
    func names(_ name: String, _ why: String) throws {
        #expect(try verdict(ZipWriter.archive(Self.whole + [Entry(name, Data("x".utf8))])) == why)
    }

    @Test("Refused: a link that leads out of the app, at once, step by step, or over another link", arguments: [
        "/etc", "../../..", "../../../Keel.app/Contents", "MacOS/../../../x", "nowhere"
    ])
    func links(_ target: String) throws {
        #expect(try verdict(ZipWriter.archive(Self.whole + [.link("Keel.app/Contents/Link", to: target)])) == "a link that leads out")
    }

    @Test("Refused: a link over a link that ends outside, and a file written through a link")
    func linksOverLinks() throws {
        // Each word for itself stays inside; together they leave.
        let two: [Entry] = [.link("Keel.app/Contents/a", to: "MacOS/deep/.."), Entry("Keel.app/up/", mode: 0o040755), .link("Keel.app/Contents/MacOS/deep", to: "../../up"),
                            .link("Keel.app/b", to: "Contents/a/Contents/a/../..")]
        #expect(try verdict(ZipWriter.archive(Self.whole + two)) == "a link that leads out")
        let through: [Entry] = [.link("Keel.app/way", to: "Contents"), Entry("Keel.app/way/out.txt", Data("x".utf8))]
        #expect(try verdict(ZipWriter.archive(Self.whole + through)) == "a file or a link that is used as a folder")
    }

    @Test("Refused: no app, nothing at all, no archive, one that is cut off, something behind its end")
    func broken() throws {
        #expect(try verdict(ZipWriter.archive([Entry("readme.txt", Data("x".utf8))])) == "no Keel.app in it")
        #expect(try verdict(ZipWriter.archive([])) == "an empty archive")
        #expect(try verdict(Data()) == "not an archive")
        #expect(try verdict(Data(repeating: 0x50, count: 5_000)) == "not an archive")
        let good = ZipWriter.archive(Self.whole)
        #expect(try verdict(good.prefix(good.count / 2)) == "not an archive")
        #expect(try verdict(good + Data("more".utf8)) == "not an archive")
        #expect(try verdict(Data("more".utf8) + good) == "an archive of another kind")
    }

    @Test("Refused: entries that say something else about themselves than they are")
    func lies() throws {
        func with(_ change: (inout Entry) -> Void) throws -> String? {
            var entry = Entry("Keel.app/Contents/big", Data(repeating: 1, count: 300_000), isDeflated: true)
            change(&entry)
            return try verdict(ZipWriter.archive(Self.whole + [entry]))
        }
        #expect(try with { _ in } == nil)
        #expect(try with { $0.size = 1_000 } == "an entry that is longer than announced")
        #expect(try with { $0.size = 400_000 } == "an entry whose checksum is wrong")
        #expect(try with { $0.checksum = 1 } == "an entry whose checksum is wrong")
        #expect(try with { $0.nameInEntry = "Keel.app/Contents/BIG" } == "a broken entry")
        #expect(try with { $0.flags = 1 } == "an encrypted entry")
        #expect(try with { $0.mode = 0o060644 } == "an entry that is no file, folder or link")
        #expect(try with { $0.size = 2_100_000_000 } == "too large when unpacked")
    }
}
