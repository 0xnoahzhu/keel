import AppKit
import Darwin
import Foundation
import KeelTestSupport
import Testing
import WebKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain

/// The window that makes a card is opened for a moment and closed again: nothing of it may stay.
@Suite("Make Card gives back what it used", .serialized)
@MainActor
struct CardMemoryTests {
    private final class Weak { weak var object: AnyObject?; init(_ object: AnyObject) { self.object = object } }

    private nonisolated static func megabytes(_ pid: pid_t) -> Double {
        var info = rusage_info_v2()
        let answer = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return answer == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
    }

    /// The processes that draw web pages, of every program: only those that were not there before are of interest.
    private nonisolated static func webProcesses() -> Set<pid_t> {
        var pids = [pid_t](repeating: 0, count: 8_192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return Set(pids.prefix(max(0, count)).filter { pid in
            var name = [CChar](repeating: 0, count: 128)
            return pid > 0 && proc_name(pid, &name, 128) > 0 && String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self).hasPrefix("com.apple.WebKit")
        })
    }

    private static func process(_ key: String, of web: WKWebView) -> pid_t { (web.value(forKey: key) as? NSNumber)?.int32Value ?? 0 }

    /// Opens the window, goes through some styles, closes it, and gives back what must be gone.
    private func round(_ user: AppUser, styles: [Int], pids: inout Set<pid_t>, takesPicture: Bool) async throws -> [Weak] {
        await user.press("k", [.command, .shift])
        #expect(await user.nowSees(.kind(MakeCardSheet.self)))
        var left: [Weak] = []
        do {
            let sheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
            left = [Weak(sheet), Weak(sheet.body.page), Weak(sheet.body.page.web), Weak(sheet.body.page.files)]
            for number in styles {
                let style = try #require(CardStyle.all.first { $0.number == number })
                await user.store.cards.choose(style)
                #expect(await user.waits { sheet.body.page.drawn?.style.number == number }, "style \(number)")
                guard takesPicture else { continue }
                // No window of a test comes onto the screen, so the page would not be drawn whole: the picture for Copy has all of it drawn.
                _ = try await sheet.body.page.capturePicture()
                try await Task.sleep(for: .seconds(2))
            }
            pids.insert(Self.process("_webProcessIdentifier", of: sheet.body.page.web))
            pids.insert(Self.process("_gpuProcessIdentifier", of: sheet.body.page.web))
        }
        await user.press(.escape)
        #expect(await user.nowMisses(.kind(MakeCardSheet.self)))
        return left
    }

    @Test("Closed twice: the window, its page and the web view are gone", .timeLimit(.minutes(3)))
    func nothingStays() async throws {
        try await AppUser.opensKeel { user in
            for styles in [[1, 23], [12]] {
                var pids: Set<pid_t> = []
                let left = try await round(user, styles: styles, pids: &pids, takesPicture: false)
                #expect(await user.waits { left.allSatisfy { $0.object == nil } }, "still there: \(left.compactMap { $0.object.map { type(of: $0) } })")
            }
        }
    }

    /// Only on request, on a quiet computer: `KEEL_CARD_MEMORY=<file>` opens and closes the window ten times, each time with other styles, and writes what Keel and the
    /// processes of the web view use before, and some seconds after each closing. `KEEL_CARD_MEMORY_PLAN=same` takes the same three styles
    /// twenty times, `none` waits as long without opening anything: what grows there too is not the window's.
    @Test("Opened and closed again and again: what is left does not grow", .timeLimit(.minutes(20)))
    func againAndAgain() async throws {
        guard let path = ProcessInfo.processInfo.environment["KEEL_CARD_MEMORY"], !path.isEmpty else { return }
        try await AppUser.opensKeel { user in
            var lines: [String] = []
            let before = Self.webProcesses()
            var pids: Set<pid_t> = []
            @MainActor func note(_ words: String) {
                // Without it memory that is free already counts as used.
                malloc_zone_pressure_relief(nil, 0)
                let own = Self.megabytes(getpid()), news = Self.webProcesses().subtracting(before).union(pids).filter { Self.megabytes($0) > 0 }
                let web = news.sorted().map { "\($0)\(pids.contains($0) ? "" : "?")=\(Int(Self.megabytes($0)))" }.joined(separator: " ")
                lines.append("\(words): own \(Int(own)) MB, web and graphics \(Int(news.reduce(0) { $0 + Self.megabytes($1) })) MB [\(web)]")
                try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
            try await Task.sleep(for: .seconds(8))
            note("before")
            let mixed = [[12, 1, 7], [3, 9, 12], [14, 26, 12], [11, 13, 2], [12, 28, 10], [30, 4, 12], [5, 6, 8], [12, 15, 19], [16, 23, 12], [12, 1, 7]]
            let plan = switch ProcessInfo.processInfo.environment["KEEL_CARD_MEMORY_PLAN"] {
            case "same": [[Int]](repeating: [12, 1, 7], count: 20)
            case "none": [[Int]](repeating: [], count: 20)
            default: mixed
            }
            for (index, styles) in plan.enumerated() {
                if styles.isEmpty { try await Task.sleep(for: .seconds(12)) }
                let left = styles.isEmpty ? [] : try await round(user, styles: styles, pids: &pids, takesPicture: true)
                try await Task.sleep(for: .seconds(index == plan.count - 1 ? 30 : 12))
                note("closed \(index + 1) \(styles), views left \(left.count { $0.object != nil })")
            }
        }
    }
}
