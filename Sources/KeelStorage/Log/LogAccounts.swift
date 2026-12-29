import Darwin
import Foundation

/// Which invented number stands for which account. The table is in `data/`, outside `logs/` and outside every export, so that
/// one account has the same number in the log of every day.
struct LogAccounts {
    private struct Table: Codable {
        struct Row: Codable {
            var number: String
            var inLog: String
        }

        var schemaVersion = 1
        /// Where the counting begins.
        var lowest = 0
        var accounts: [Row] = []
    }

    static let digits = 7
    /// The invented test account numbers that may stand in the log as they are (`A233`).
    static let inventedTestNumbers: Set<String> = ["DU0000000"]
    /// Where the counting begins when the table of before cannot be read: its numbers must not be given a second time.
    private static let afterDamage = 100

    private let file: URL
    private var table: [String: String] = [:]
    private var taken: Set<String> = []
    private var lowest = 0
    /// The longest first, so that `DU1234567` is found before a `U1234567` in it.
    private(set) var numbers: [String] = []

    init(file: URL) {
        self.file = file
        adopt(Self.read(file))
    }

    subscript(number: String) -> String? { table[number] }

    /// The invented number for `number`, a new one when it was not seen before. `number` is in capital letters.
    mutating func invented(for number: String) -> String {
        if let known = table[number] { return known }
        // Already handed out by this table: a text that is cleaned twice reads as after the first time.
        if taken.contains(number) { return number }
        // Only the listed invented test numbers stay as they are; every other IBKR-shaped value is redacted (`A233`).
        if Self.looksInvented(number) {
            store(number, isInvented: true)
            return number
        }
        store(number, isInvented: false)
        return table[number] ?? nextName(for: number)
    }

    private func nextName(for number: String) -> String {
        let letters = number.prefix { $0.isLetter }
        var next = lowest
        while true {
            let candidate = Self.name(letters, next)
            if !taken.contains(candidate), candidate != number { return candidate }
            next += 1
        }
    }

    static func looksInvented(_ number: String) -> Bool {
        inventedTestNumbers.contains(number.uppercased())
    }

    private static func name(_ letters: Substring, _ index: Int) -> String {
        let numeral = String(index)
        return letters + String(repeating: "0", count: max(0, digits - numeral.count)) + numeral
    }

    private mutating func adopt(_ other: Table) {
        lowest = max(lowest, other.lowest)
        for row in other.accounts where table[row.number] == nil {
            table[row.number] = row.inLog
            taken.insert(row.inLog)
        }
        numbers = table.keys.sorted { ($0.count, $0) > ($1.count, $1) }
    }

    /// Two copies of Keel may run and meet a new account at the same moment, so the folder is held while the table is read
    /// again and written. When that is not possible the number is good for this run only.
    private mutating func store(_ number: String, isInvented: Bool) {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hold = Darwin.open(folder.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
        defer { if hold >= 0 { close(hold) } }
        var isHeld = false
        for _ in 0..<20 where hold >= 0 && !isHeld {
            isHeld = flock(hold, LOCK_EX | LOCK_NB) == 0
            if !isHeld { usleep(100) }
        }
        if isHeld { adopt(Self.read(file)) }
        if table[number] == nil {
            adopt(Table(accounts: [Table.Row(number: number, inLog: isInvented ? number : nextName(for: number))]))
        }
        guard isHeld else { return }

        let rows = table.map { Table.Row(number: $0.key, inLog: $0.value) }.sorted { $0.inLog < $1.inLog }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Table(lowest: lowest, accounts: rows)) else { return }
        let path = file.path(percentEncoded: false)
        let fresh = path + ".new"
        let descriptor = Darwin.open(fresh, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        let written = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        close(descriptor)
        if written == data.count { rename(fresh, path) } else { unlink(fresh) }
    }

    /// A table that nobody can read is put aside, and the counting goes on far behind it: the lines of before use its numbers.
    private static func read(_ file: URL) -> Table {
        let path = file.path(percentEncoded: false)
        guard let data = try? Data(contentsOf: file) else {
            return Table(lowest: FileManager.default.fileExists(atPath: path) ? afterDamage : 0)
        }
        if let table = try? JSONDecoder().decode(Table.self, from: data) { return table }
        rename(path, path + ".damaged")
        return Table(lowest: afterDamage)
    }
}
