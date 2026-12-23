import Darwin
import Foundation
import Synchronization
import KeelDomain

/// The one place that decides what must not stand in the log. Every key and every value goes through it on its way into the
/// file, whoever hands it over. `docs/dev/LOG.md` lists the rules in words.
final class LogCleaner: Sendable {
    /// What a field may say, by its key.
    enum Rule: Sendable, Hashable {
        /// Its texts are cleaned and written.
        case written
        /// Never written, not even as a number: the PIN and what belongs to it.
        case secret
        /// Written as `(hidden)`: notes, headlines, typed text. A number that only counts or names it may stand there.
        case hidden
        /// The address or the name of the Gateway.
        case gateway
        /// An account number, however it looks.
        case account
        /// An account number, or the name of a person.
        case person
    }

    static let hiddenText = "(hidden)"
    static let gatewayText = "gateway"

    private struct State {
        var accounts: LogAccounts
        var gateways: [[UInt8]] = []
        var rules: [LogKind: [String: Rule]] = [:]
    }

    private let homes: [[UInt8]]
    private let state: Mutex<State>

    init(accountsFile: URL, homeDirectory: String) {
        let home = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        let inAddress = home.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? home
        homes = home.isEmpty ? [] : (home == inAddress ? [home] : [home, inAddress]).map { Array($0.utf8) }
        state = Mutex(State(accounts: LogAccounts(file: accountsFile)))
    }

    // MARK: - What is learned

    func learn(_ secret: LogPrivate) {
        switch secret {
        case .account(let number):
            state.withLock { state in _ = Self.replaceAccounts(in: number, isAccount: true, &state.accounts) }
        case .gateway(let name):
            let bytes = Array(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8)
            guard bytes.count > 1 else { return }
            state.withLock { state in
                guard !state.gateways.contains(bytes) else { return }
                state.gateways.append(bytes)
                state.gateways.sort { $0.count > $1.count }
            }
        }
    }

    // MARK: - Fields

    func rule(for key: String, in kind: LogKind) -> Rule {
        state.withLock { state in
            if let known = state.rules[kind]?[key] { return known }
            let rule = Self.makeRule(for: key, in: kind)
            // Keys come from the code and are few. If somebody makes them out of data, nothing grows without end.
            if state.rules[kind, default: [:]].count > 1_000 { state.rules[kind] = [:] }
            state.rules[kind, default: [:]][key] = rule
            return rule
        }
    }

    private static let secretWords: Set<String> = [
        "pin", "pincode", "passcode", "password", "passwords", "secret", "secrets", "salt", "verifier", "token",
        "credential", "credentials"
    ]
    private static let hiddenWords: Set<String> = [
        "note", "notes", "headline", "headlines", "article", "articles", "bulletin", "bulletins", "typed", "characters",
        "pattern", "query", "search", "comment", "memo"
    ]
    private static let gatewayWords: Set<String> = [
        "host", "hosts", "hostname", "address", "addresses", "ip", "ips"
    ]
    private static let personWords: Set<String> = ["customer", "submitter"]
    private static let accountWords: Set<String> = ["account", "accounts", "acct", "accts"]
    /// Last words of a key whose number only counts or names what is hidden.
    private static let measureWords: Set<String> = ["id", "count", "number", "length", "age", "size"]

    private static func makeRule(for key: String, in kind: LogKind) -> Rule {
        let words = words(of: key)
        let joined = words.joined()
        if !secretWords.isDisjoint(with: words) || joined == "derivedkey" || joined == "checkvalue" { return .secret }
        if !gatewayWords.isDisjoint(with: words) || joined == "gatewayname" || (kind == .gateway && joined == "name") {
            return .gateway
        }
        if !personWords.isDisjoint(with: words) || joined == "model" || joined == "modelcode" { return .person }
        // What was typed into an order is allowed; what was typed anywhere else is not.
        if words == ["typed"], kind == .order { return .written }
        if kind == .press, joined == "text" { return .hidden }
        if !hiddenWords.isDisjoint(with: words) { return .hidden }
        if !accountWords.isDisjoint(with: words) {
            let isAboutTheName = ["alias", "name", "holder", "title"].contains(words.last ?? "")
            return isAboutTheName ? .person : .account
        }
        return .written
    }

    /// `orderNote`, `order_note` and `order-note` are the same two words.
    static func words(of key: String) -> [String] {
        var words: [String] = []
        var word = ""
        var wasLower = false
        for character in key {
            let isSeparator = !character.isLetter && !character.isNumber
            if isSeparator || (character.isUppercase && wasLower) {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            if !isSeparator { word += character.lowercased() }
            wasLower = character.isLowercase || character.isNumber
        }
        if !word.isEmpty { words.append(word) }
        return words
    }

    /// What stands in the file for a value whose key has a rule of its own; `nil` when its texts are only cleaned.
    func replacement(for value: LogValue, key: String, rule: Rule) -> LogValue? {
        if case .flag = value { return nil }
        switch rule {
        case .written:
            return nil
        case .secret:
            return .text(Self.hiddenText)
        case .hidden, .gateway:
            if case .integer = value, let last = Self.words(of: key).last, Self.measureWords.contains(last) { return nil }
            return .text(rule == .hidden ? Self.hiddenText : Self.gatewayText)
        case .account, .person:
            return account(value, isPerson: rule == .person)
        }
    }

    private func account(_ value: LogValue, isPerson: Bool) -> LogValue {
        switch value {
        case .text(let text):
            // A date among the figures of an account: learned as its number, the year would vanish from every line.
            if text.prefixMatch(of: /\d{4}-\d\d-\d\d/) != nil { return value }
            let (cleaned, found) = state.withLock { state in
                let whole = Self.withoutMasked(text, state.accounts)
                let result = Self.replaceAccounts(in: whole, isAccount: true, &state.accounts)
                return (result.text, result.found || whole != text)
            }
            return .text(found || !isPerson ? cleaned : Self.hiddenText)
        case .integer(let number):
            let text = LogValue.text(String(number))
            let replaced = account(text, isPerson: false)
            return replaced == text ? value : replaced
        case .list(let list):
            return .list(list.map { account($0, isPerson: isPerson) })
        case .fields(let fields):
            return .fields(LogFields(fields.map { .init(key: $0.key, value: account($0.value, isPerson: isPerson)) }))
        case .number, .flag, .time:
            return value
        case .bytes:
            return .text(Self.hiddenText)
        }
    }

    // MARK: - Texts

    /// A free text without the numbers of accounts, addresses and the home folder.
    func cleaned(_ text: String) -> String {
        var text = text
        let needsWork = text.withUTF8 { bytes in
            bytes.contains { ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2F || $0 == 0x3A || $0 == 0x2E }
        }
        return state.withLock { state in
            guard needsWork || !state.gateways.isEmpty else { return text }
            var bytes = Array(text.utf8)
            var isChanged = false
            for home in homes {
                isChanged = Self.replace(home, by: "~", in: &bytes, ignoringCase: false, isPartOfWord: Self.isInFileName) || isChanged
            }
            for name in state.gateways {
                isChanged = Self.replace(
                    name, by: Self.gatewayText, in: &bytes, ignoringCase: true, isPartOfWord: Self.isInHostName
                ) || isChanged
            }
            isChanged = Self.replaceAddresses(in: &bytes) || isChanged
            let whole = isChanged ? String(decoding: bytes, as: UTF8.self) : text
            return Self.replaceAccounts(in: Self.withoutMasked(whole, state.accounts), isAccount: false, &state.accounts).text
        }
    }

    /// `U•••7306`, as `AccountNumber` writes itself into a sentence, still has four digits of the real number: the invented one takes its
    /// place, or the dots alone when more than one account or none is meant. IBKR's own way, with asterisks, counts too.
    private static func withoutMasked(_ text: String, _ accounts: LogAccounts) -> String {
        guard text.contains("\u{2022}\u{2022}") || text.contains("**") else { return text }
        return text.replacing(/\b([A-Za-z]{1,3})[\u{2022}*]{2,}([0-9]{1,5})\b/) { match in
            let letters = match.1.uppercased(), digits = match.2
            let meant = accounts.numbers.filter { $0.prefix { $0.isLetter } == letters && $0.hasSuffix(digits) }
            return meant.count == 1 ? accounts[meant[0]] ?? "\(letters)\u{2022}\u{2022}\u{2022}" : "\(letters)\u{2022}\u{2022}\u{2022}"
        }
    }

    /// Bytes as hexadecimal digits, or as the text that can be read in them when there is something to hide in it.
    func cleaned(_ bytes: [UInt8]) -> String {
        let readable = String(decoding: bytes.map { $0 >= 0x20 && $0 < 0x7F ? $0 : 0x7C }, as: UTF8.self)
        let cleaned = cleaned(readable)
        return cleaned == readable ? "0x" + bytes.map { String(format: "%02x", $0) }.joined() : cleaned
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
    private static func isInFileName(_ byte: UInt8) -> Bool { isLetterOrDigit(byte) || byte == 0x2D || byte == 0x5F }
    private static func isInHostName(_ byte: UInt8) -> Bool { isLetterOrDigit(byte) || byte == 0x2D }
    private static func lowercased(_ byte: UInt8) -> UInt8 { byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte }

    /// Replaces `needle` where it is not the middle of a longer word.
    private static func replace(
        _ needle: [UInt8], by replacement: String, in bytes: inout [UInt8], ignoringCase: Bool,
        isPartOfWord: (UInt8) -> Bool
    ) -> Bool {
        guard let first = needle.first, let last = needle.last, bytes.count >= needle.count else { return false }
        var result: [UInt8] = []
        var copied = 0
        var index = 0
        while index + needle.count <= bytes.count {
            var length = 0
            while length < needle.count {
                let byte = bytes[index + length]
                guard (ignoringCase ? lowercased(byte) : byte) == needle[length] else { break }
                length += 1
            }
            let end = index + needle.count
            if length == needle.count,
               index == 0 || !isPartOfWord(first) || !isPartOfWord(bytes[index - 1]),
               end == bytes.count || !isPartOfWord(last) || !isPartOfWord(bytes[end]) {
                result += bytes[copied..<index]
                result += replacement.utf8
                copied = end
                index = end
            } else {
                index += 1
            }
        }
        guard copied > 0 else { return false }
        bytes = result + bytes[copied...]
        return true
    }

    /// Addresses of the internet, and names that end in `.local`: Keel talks to nobody but the Gateway.
    private static func replaceAddresses(in bytes: inout [UInt8]) -> Bool {
        func isPart(_ byte: UInt8) -> Bool { isInHostName(byte) || byte == 0x2E || byte == 0x3A }
        var result: [UInt8] = []
        var copied = 0
        var index = 0
        while index < bytes.count {
            guard isPart(bytes[index]) else { index += 1; continue }
            var end = index
            while end < bytes.count, isPart(bytes[end]) { end += 1 }
            var start = index
            var stop = end
            while start < stop, bytes[start] == 0x2E { start += 1 }
            while start < stop, bytes[stop - 1] == 0x2E { stop -= 1 }
            index = end
            guard stop - start >= 3 else { continue }
            let run = Array(bytes[start..<stop])
            if let length = addressLength(run) {
                result += bytes[copied..<start]
                result += gatewayText.utf8
                copied = start + length
            } else if let split = run.firstIndex(of: 0x3A), split > 0,
                      let length = addressLength(Array(run[(split + 1)...])) {
                // `host:127.0.0.1`
                result += bytes[copied..<(start + split + 1)]
                result += gatewayText.utf8
                copied = start + split + 1 + length
            }
        }
        guard copied > 0 else { return false }
        bytes = result + bytes[copied...]
        return true
    }

    /// How many bytes at the beginning of `run` are an address: all of it, or all in front of the port.
    private static func addressLength(_ run: [UInt8]) -> Int? {
        let whole = String(decoding: run, as: UTF8.self)
        if isAddress(whole) { return run.count }
        guard let colon = run.lastIndex(of: 0x3A), isAddress(String(decoding: run[..<colon], as: UTF8.self)) else { return nil }
        return colon
    }

    private static func isAddress(_ text: String) -> Bool {
        if text.lowercased().hasSuffix(".local"), !text.contains(":") { return true }
        var buffer = in6_addr()
        if text.contains(":") { return text.count > 2 && inet_pton(AF_INET6, text, &buffer) == 1 }
        return text.contains(".") && inet_pton(AF_INET, text, &buffer) == 1
    }

    /// Letters of account numbers at Interactive Brokers: a client, an adviser, a broker, and the same on paper.
    private static let accountLetters: Set<String> = ["U", "F", "I", "DU", "DF", "DI"]

    /// Replaces account numbers, as whole words with their letters.
    ///
    /// - Parameter isAccount: Whether the text is known to be an account number, so that one of an unknown form counts too.
    private static func replaceAccounts(
        in text: String, isAccount: Bool, _ accounts: inout LogAccounts
    ) -> (text: String, found: Bool) {
        let bytes = Array(text.utf8)
        guard bytes.contains(where: isDigit) else { return (text, false) }
        var result: [UInt8] = []
        var copied = 0
        var found = false
        var index = 0
        while index < bytes.count {
            guard isLetterOrDigit(bytes[index]) else { index += 1; continue }
            var end = index
            var digits = 0
            while end < bytes.count, isLetterOrDigit(bytes[end]) {
                if isDigit(bytes[end]) { digits += 1 }
                end += 1
            }
            defer { index = end }
            guard digits >= 4, end - index <= 24 else { continue }
            let word = String(decoding: bytes[index..<end], as: UTF8.self).uppercased()
            let letters = word.prefix { $0.isLetter }
            let isNumberAtTheEnd = letters.count + digits == word.count
            var replaced: String?
            if accounts[word] != nil || isAccount
                || (isNumberAtTheEnd && (5...10).contains(digits) && accountLetters.contains(String(letters))) {
                replaced = accounts.invented(for: word)
            } else if let inside = accounts.numbers.first(where: { word.contains($0) }), let invented = accounts[inside] {
                replaced = word.replacingOccurrences(of: inside, with: invented)
            }
            guard let replaced else { continue }
            found = true
            result += bytes[copied..<index]
            result += replaced.utf8
            copied = end
        }
        guard found else { return (text, false) }
        return (String(decoding: result + bytes[copied...], as: UTF8.self), true)
    }
}
