import Foundation
import KeelDomain

/// Makes the one file a person can hand to somebody: the log of the last seven days, what was put aside, the pictures, the reports of
/// macOS and a page about this Keel. Nothing else of Keel's folder is in it, and nothing is sent.
public struct LogExport: Sendable {
    /// Days of the log that go into the file.
    public static let days = 7

    public let writer: LogWriter
    /// Reports of macOS about Keel, for example of a crash.
    public let macReports: [URL]
    /// Versions and settings in plain words, made by the app out of what it knows, never out of the files in `config/`.
    public let page: String

    public init(writer: LogWriter, macReports: [URL], page: String) {
        self.writer = writer
        self.macReports = macReports
        self.page = page
    }

    /// Writes `name.zip` into `folder`, or `name 2.zip` when there is one already.
    public func write(into folder: URL, name: String) throws -> URL {
        writer.writeWhatWaits()
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: "keel-log-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: work) }
        let content = work.appending(path: name, directoryHint: .isDirectory)
        try files.createDirectory(at: content, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        for day in LogFolder.days(in: writer.folder).suffix(Self.days) {
            let file = LogFolder.fileName(ofDay: day)
            try files.copyItem(at: writer.folder.appending(path: file), to: content.appending(path: file))
        }
        let aside = LastMinutes.aside(in: writer.folder)
        if !aside.isEmpty {
            let target = content.appending(path: LastMinutes.folderName, directoryHint: .isDirectory)
            try files.createDirectory(at: target, withIntermediateDirectories: true)
            for part in aside { try files.copyItem(at: part, to: target.appending(path: part.lastPathComponent)) }
        }
        if !macReports.isEmpty {
            let target = content.appending(path: "macOS", directoryHint: .isDirectory)
            try files.createDirectory(at: target, withIntermediateDirectories: true)
            for report in macReports {
                // They name the folder of the person.
                guard let text = try? String(contentsOf: report, encoding: .utf8) else { continue }
                try Data(writer.cleaned(text).utf8).write(to: target.appending(path: MacReports.name(of: report)))
            }
        }
        try Data(writer.cleaned(page).utf8).write(to: content.appending(path: "About.txt"))

        var target = folder.appending(path: "\(name).zip")
        var number = 2
        while files.fileExists(atPath: target.path(percentEncoded: false)) {
            target = folder.appending(path: "\(name) \(number).zip")
            number += 1
        }
        try Self.zip(content, to: target)
        return target
    }

    private static func zip(_ folder: URL, to target: URL) throws {
        var refusal: NSError?
        var result: Result<Void, any Error> = .failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &refusal) { zipped in
            result = Result { try FileManager.default.copyItem(at: zipped, to: target) }
        }
        if let refusal { throw refusal }
        try result.get()
    }
}
