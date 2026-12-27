import Foundation
import Synchronization
import KeelDomain
import KeelStorage

/// The two languages Keel speaks, shipped in `Bundle.module` (`RULES.md` Rule 16). Both are read from left to right.
public enum SupportedLanguage: String, Sendable, Hashable, Codable, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var localeIdentifier: String {
        rawValue
    }

    public var nativeDisplayName: String {
        appLanguageChoice.nativeDisplayName
    }

    public var appLanguageChoice: AppLanguageChoice {
        switch self {
        case .english: return .english
        case .simplifiedChinese: return .simplifiedChinese
        }
    }

    /// Resolves `AppLanguageChoice` (including `.system`, shown as `"System"`) against `preferredSystemLanguages`, falling back to `.english`.
    public init(
        resolving choice: AppLanguageChoice,
        preferredSystemLanguages: [String] = Locale.preferredLanguages
    ) {
        switch choice {
        case .english:
            self = .english
        case .simplifiedChinese:
            self = .simplifiedChinese
        case .system:
            var matched: SupportedLanguage?
            for candidate in preferredSystemLanguages {
                if let found = Self.matchLanguageIdentifier(candidate) {
                    matched = found
                    break
                }
            }
            self = matched ?? .english
        }
    }

    /// Maps BCP-47 / Apple language tags (`"zh-Hans-US"`, `"en-GB"`, etc.) to one of Keel's two languages.
    public static func matchLanguageIdentifier(_ rawIdentifier: String) -> SupportedLanguage? {
        let normalized = rawIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        guard !normalized.isEmpty else { return nil }

        if normalized == "zh-hans" || normalized.hasPrefix("zh-hans-") || normalized.hasPrefix("zh-cn") || normalized.hasPrefix("zh-sg") || normalized == "zh" {
            return .simplifiedChinese
        }
        let primarySubtag = normalized.split(separator: "-", maxSplits: 1).first.map(String.init) ?? normalized
        switch primarySubtag {
        case "en": return .english
        case "zh": return .simplifiedChinese
        default: return nil
        }
    }
}

/// `Bundle.module` string localizer for English and Simplified Chinese, requiring no Xcode-only `.xcstrings` step (`RULES.md` Rule 16, `PLAN.md` §1.3).
public struct Localizer: Sendable, Hashable {
    /// SwiftPM resource bundle containing the `.lproj/Localizable.strings` catalogs.
    public static var resourceBundle: Bundle {
        Bundle.module
    }

    /// Base English localizer.
    public static let english = Localizer(language: .english)

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let catalogCache = Mutex<[SupportedLanguage: [String: String]]>([:])

    public let language: SupportedLanguage
    /// Active display clock (time zone + 12/24-hour format) carried with the localizer (`TIME.md`, step A161).
    public let clock: ShownClock

    public init(language: SupportedLanguage = .english, clock: ShownClock = .default) {
        self.language = language
        self.clock = clock
    }

    public init(
        choice: AppLanguageChoice,
        preferredSystemLanguages: [String] = Locale.preferredLanguages,
        clock: ShownClock = .default
    ) {
        self.init(
            language: SupportedLanguage(
                resolving: choice,
                preferredSystemLanguages: preferredSystemLanguages
            ),
            clock: clock
        )
    }

    /// Looks up `key` in `Localizable.strings` for `language`, falling back to `.english` and then `fallback ?? key`.
    public func string(_ key: String, default fallback: String? = nil) -> String {
        let table = Self.catalog(for: language)
        if let localized = table[key], !localized.isEmpty {
            return localized
        }
        if language != .english {
            let englishTable = Self.catalog(for: .english)
            if let englishValue = englishTable[key], !englishValue.isEmpty {
                return englishValue
            }
        }
        return fallback ?? key
    }

    /// Formats a localized template string using POSIX/US tabular digits so `%d` and `%@` arguments keep the digits 0 to 9 in both languages.
    public func format(_ key: String, _ arguments: any CVarArg...) -> String {
        format(key, arguments: arguments)
    }

    /// Array overload of `format(_:_:)`.
    public func format(_ key: String, arguments: [any CVarArg]) -> String {
        let template = string(key)
        guard !arguments.isEmpty else { return template }
        let text = String(format: template, locale: Self.posixLocale, arguments: arguments)
        // Chinese sets no space between two words: side and order type stand together, a figure or a symbol keeps its space.
        guard language == .simplifiedChinese, Self.sideKeys.contains(key), let gap = text.firstIndex(of: " "),
              let next = text[gap...].dropFirst().unicodeScalars.first, next.properties.isIdeographic else { return text }
        return text.replacingCharacters(in: gap...gap, with: "")
    }

    /// The texts of a side in front of an order type or anything else, `Buy %@`.
    private static let sideKeys: Set<String> = [
        "ticket.title.buy", "ticket.title.sell", "ticket.fact.clause.buy", "ticket.fact.clause.sell",
        "peek.fact.p.buyKind", "peek.fact.p.sellKind"
    ]

    /// True when `key` exists with a non-empty value in `language`'s own `.lproj` catalog (without English fallback).
    public func hasKey(_ key: String) -> Bool {
        guard let value = Self.catalog(for: language)[key] else { return false }
        return !value.isEmpty
    }

    /// Returns all non-empty localization keys directly defined in `language.rawValue.lproj/Localizable.strings`.
    public static func allKeys(for language: SupportedLanguage) -> Set<String> {
        let dict = catalog(for: language)
        var result = Set<String>()
        result.reserveCapacity(dict.count)
        for (key, value) in dict where !value.isEmpty {
            result.insert(key)
        }
        return result
    }

    /// Whether a text is one of Keel's own as it stands in its language files: a name of a control, never what somebody typed.
    public static func isOwnText(_ text: String) -> Bool {
        let own = ownTexts.withLock { cached -> Set<String> in
            if let cached { return cached }
            let made = Set(SupportedLanguage.allCases.flatMap { catalog(for: $0).values })
            cached = made
            return made
        }
        return own.contains(text)
    }

    private static let ownTexts = Mutex<Set<String>?>(nil)

    /// Returns every `SupportedLanguage` whose `.lproj/Localizable.strings` catalog is present and non-empty in `Bundle.module`.
    public static func availableBundleLanguages() -> Set<SupportedLanguage> {
        var found = Set<SupportedLanguage>()
        for lang in SupportedLanguage.allCases where lprojDirectoryURL(for: lang) != nil && !catalog(for: lang).isEmpty {
            found.insert(lang)
        }
        return found
    }

    /// Replaces ASCII spaces inside clock/weekday/zone expressions and after span connectors (`to`, `\u{81F3}`, `\u{2013}`)
    /// with non-breaking spaces (`U+00A0`) and joins CJK weekday/zone characters with word joiner (`U+2060`),
    /// so clock timestamps never wrap mid-token and wrapped spans break before the connector (`FORMAT.md`, `A198`).
    ///
    /// Single-pass UTF-8 scanner with no regular expressions: returns `text` unchanged with zero allocations when
    /// it contains no `d:dd` clock time (`A198` round 5).
    public static func nonBreakingClock(_ text: String) -> String {
        if let result = text.utf8.withContiguousStorageIfAvailable({ nonBreakingClockUTF8($0, original: text) }) {
            return result
        }
        let copy = Array(text.utf8)
        return copy.withUnsafeBufferPointer { nonBreakingClockUTF8($0, original: text) }
    }

    @inline(__always)
    private static func isASCIIDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }

    @inline(__always)
    private static func isASCIIAlpha(_ c: UInt8) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

    @inline(__always)
    private static func isEnglishWeekday(_ b: UnsafeBufferPointer<UInt8>, at p: Int) -> Bool {
        let c0 = b[p], c1 = b[p + 1], c2 = b[p + 2]
        switch c0 {
        case 0x53: return (c1 == 0x75 && c2 == 0x6E) || (c1 == 0x61 && c2 == 0x74) // Sun, Sat
        case 0x4D: return c1 == 0x6F && c2 == 0x6E // Mon
        case 0x54: return (c1 == 0x75 && c2 == 0x65) || (c1 == 0x68 && c2 == 0x75) // Tue, Thu
        case 0x57: return c1 == 0x65 && c2 == 0x64 // Wed
        case 0x46: return c1 == 0x72 && c2 == 0x69 // Fri
        default: return false
        }
    }

    @inline(__always)
    private static func isZhDay(_ b: UnsafeBufferPointer<UInt8>, at p: Int) -> Bool {
        let b0 = b[p], b1 = b[p + 1], b2 = b[p + 2]
        switch b0 {
        case 0xE6: return b1 == 0x97 && b2 == 0xA5 // \u{65E5}
        case 0xE4:
            if b1 == 0xB8 { return b2 == 0x80 || b2 == 0x89 } // \u{4E00}, \u{4E09}
            if b1 == 0xBA { return b2 == 0x8C || b2 == 0x94 } // \u{4E8C}, \u{4E94}
            return false
        case 0xE5:
            return (b1 == 0x9B && b2 == 0x9B) || (b1 == 0x85 && b2 == 0xAD) // \u{56DB}, \u{516D}
        default:
            return false
        }
    }

    @inline(__always)
    private static func isZhWeekChar(_ b: UnsafeBufferPointer<UInt8>, at p: Int) -> Bool {
        b[p] == 0xE5 && b[p + 1] == 0x91 && b[p + 2] == 0xA8 // \u{5468}
    }

    @inline(__always)
    private static func isWordJoiner(_ b: UnsafeBufferPointer<UInt8>, at p: Int) -> Bool {
        b[p] == 0xE2 && b[p + 1] == 0x81 && b[p + 2] == 0xA0 // \u{2060}
    }

    /// Pre-split UTF-8 bytes of every supported Chinese zone name (`A161`/`A198` join), keyed by last byte for O(1) dispatch.
    private static let zhZoneSpecs: [[[UInt8]]] = [
        "\u{7F8E}\u{4E1C}", // ET
        "\u{7F8E}\u{4E2D}", // CT
        "\u{7F8E}\u{897F}", // PT
        "\u{4F26}\u{6566}", // London
        "\u{6CD5}\u{5170}\u{514B}\u{798F}", // Frankfurt
        "\u{9999}\u{6E2F}", // Hong Kong
        "\u{4E0A}\u{6D77}", // Shanghai
        "\u{4E1C}\u{4EAC}", // Tokyo
        "\u{65B0}\u{52A0}\u{5761}", // Singapore
        "\u{6089}\u{5C3C}", // Sydney
        "\u{7EBD}\u{7EA6}", // New York
        "\u{829D}\u{52A0}\u{54E5}", // Chicago
        "\u{6D1B}\u{6749}\u{77F6}", // Los Angeles
    ].map { name in
        name.map { Array(String($0).utf8) }
    }

    private static let zhZoneSpecsByLastByte: [UInt8: [[[UInt8]]]] = {
        var table: [UInt8: [[[UInt8]]]] = [:]
        for spec in zhZoneSpecs {
            if let lastByte = spec.last?.last {
                table[lastByte, default: []].append(spec)
            }
        }
        return table
    }()

    /// Trailing English zone tokens (short names and city names), dispatched by first ASCII byte (`A161`/`A198` join).
    private static let enZonesByFirstByte: [UInt8: [[UInt8]]] = {
        let names = [
            "ET", "EST", "EDT",
            "CT", "CST", "CDT", "CET", "CEST", "Chicago",
            "PT", "PST", "PDT",
            "MT", "MST", "MDT",
            "AKT", "AKST", "AKDT", "AEST", "AEDT", "ACST", "ACDT", "AWST",
            "HST", "HKT", "Hong Kong",
            "JST",
            "UTC",
            "GMT",
            "BST",
            "SGT", "Shanghai", "Singapore", "Sydney",
            "IST",
            "London", "Los Angeles",
            "Frankfurt",
            "Tokyo",
            "New York",
        ]
        var table: [UInt8: [[UInt8]]] = [:]
        // Longer tokens first per bucket so "EST" matches before "ET", "CEST" before "CET", etc.
        for name in names.sorted(by: { $0.utf8.count > $1.utf8.count }) {
            let bytes = Array(name.utf8)
            table[bytes[0], default: []].append(bytes)
        }
        return table
    }()

    /// Leading ASCII zone abbreviations that may stand before a time in Chinese (`"UTC 13:52"`, `"GMT 09:00"`).
    private static let leadingASCIIZonesByLastByte: [UInt8: [[UInt8]]] = {
        let names = ["UTC", "GMT"]
        var table: [UInt8: [[UInt8]]] = [:]
        for name in names {
            let bytes = Array(name.utf8)
            table[bytes[bytes.count - 1], default: []].append(bytes)
        }
        return table
    }()

    /// Matches a leading Chinese zone (allowing optional `\u{2060}` between its characters) or leading ASCII zone immediately before `end`.
    /// Returns the start offset and byte positions where missing `\u{2060}` word joiners should be inserted (in ascending order).
    @inline(__always)
    private static func matchLeadingZone(
        before end: Int,
        minStart: Int,
        in b: UnsafeBufferPointer<UInt8>
    ) -> (start: Int, missingWJPositions: [Int])? {
        guard end > minStart else { return nil }
        let lastByte = b[end - 1]
        // 1. Chinese zone (all end in multi-byte UTF-8 >= 0x80).
        if lastByte >= 0x80, let candidates = zhZoneSpecsByLastByte[lastByte] {
            for chars in candidates {
                var pos = end
                var ok = true
                var missing: [Int] = []
                for idx in stride(from: chars.count - 1, through: 0, by: -1) {
                    let ch = chars[idx]
                    let len = ch.count
                    if pos - len < minStart { ok = false; break }
                    var match = true
                    for k in 0..<len where b[pos - len + k] != ch[k] { match = false; break }
                    if !match { ok = false; break }
                    let charStart = pos - len
                    pos = charStart
                    if idx > 0 {
                        if pos - 3 >= minStart && isWordJoiner(b, at: pos - 3) {
                            pos -= 3
                        } else {
                            missing.append(charStart)
                        }
                    }
                }
                if ok {
                    return (pos, missing.reversed())
                }
            }
        }
        // 2. Leading ASCII zone (e.g. "UTC", "GMT", "HKT") with word boundary before it.
        if lastByte < 0x80, let candidates = leadingASCIIZonesByLastByte[lastByte] {
            for token in candidates {
                let len = token.count
                let start = end - len
                guard start >= minStart else { continue }
                if start > 0 && isASCIIAlpha(b[start - 1]) { continue }
                var match = true
                for k in 0..<len where b[start + k] != token[k] { match = false; break }
                if match {
                    return (start, [])
                }
            }
        }
        return nil
    }

    /// Matches a trailing English zone name (or `UTC+...`/`UTC−...` offset) starting at `start` (`< n`).
    /// Returns the exclusive end offset and any internal ASCII space index (e.g. `"New York"`, `"Hong Kong"`, `"Los Angeles"`).
    @inline(__always)
    private static func matchTrailingEnglishZone(
        at start: Int,
        in b: UnsafeBufferPointer<UInt8>
    ) -> (end: Int, internalSpace: Int?)? {
        let n = b.count
        guard start < n else { return nil }
        let first = b[start]
        // Check `UTC+...` / `UTC-...` / `UTC\u{2212}...` first so `"UTC+5:30"` consumes the offset too.
        if first == 0x55, start + 4 <= n, b[start + 1] == 0x54, b[start + 2] == 0x43 { // "UTC"
            var p = start + 3
            if p < n && (b[p] == 0x2B || b[p] == 0x2D) { // '+' or '-'
                p += 1
            } else if p + 2 < n && b[p] == 0xE2 && b[p + 1] == 0x88 && b[p + 2] == 0x92 { // '\u{2212}'
                p += 3
            }
            if p > start + 3, p < n, isASCIIDigit(b[p]) {
                while p < n && isASCIIDigit(b[p]) { p += 1 }
                if p + 2 < n && b[p] == 0x3A && isASCIIDigit(b[p + 1]) && isASCIIDigit(b[p + 2]) {
                    p += 3
                }
                if p == n || !isASCIIAlpha(b[p]) {
                    return (p, nil)
                }
            }
        }
        guard let candidates = enZonesByFirstByte[first] else { return nil }
        for token in candidates {
            let len = token.count
            guard start + len <= n else { continue }
            var match = true
            var innerSpace: Int? = nil
            var p = start
            var ok = true
            for k in 0..<len {
                if token[k] == 0x20 {
                    if p < n && b[p] == 0x20 {
                        innerSpace = p
                        p += 1
                    } else if p + 1 < n && b[p] == 0xC2 && b[p + 1] == 0xA0 {
                        p += 2
                    } else {
                        ok = false
                        break
                    }
                } else if p < n && b[p] == token[k] {
                    p += 1
                } else {
                    ok = false
                    break
                }
            }
            match = ok
            if match && (p == n || !isASCIIAlpha(b[p])) {
                return (p, innerSpace)
            }
        }
        return nil
    }

    /// Matches `\u{5468}\u{2060}?<day>` immediately before `end` (`>= minStart`).
    @inline(__always)
    private static func matchZhWeekday(before end: Int, minStart: Int, in b: UnsafeBufferPointer<UInt8>) -> (start: Int, dayPos: Int, hasWJ: Bool)? {
        guard end - 6 >= minStart, isZhDay(b, at: end - 3) else { return nil }
        let dayPos = end - 3
        if end - 9 >= minStart, isWordJoiner(b, at: end - 6), isZhWeekChar(b, at: end - 9) {
            return (end - 9, dayPos, true)
        }
        if isZhWeekChar(b, at: end - 6) {
            return (end - 6, dayPos, false)
        }
        return nil
    }

    /// Matches `(^| )(to|\u{81F3}|\u{2013}) ` immediately before `end` and returns the ASCII space index (`end - 1`).
    @inline(__always)
    private static func matchConnectorSpace(before end: Int, minStart: Int, in b: UnsafeBufferPointer<UInt8>) -> Int? {
        guard end >= 1, end - 1 >= minStart, b[end - 1] == 0x20 else { return nil }
        if end >= 3, b[end - 3] == 0x74, b[end - 2] == 0x6F, (end == 3 || b[end - 4] == 0x20) {
            return end - 1 // "to "
        }
        if end >= 4, b[end - 4] == 0xE8, b[end - 3] == 0x87, b[end - 2] == 0xB3, (end == 4 || b[end - 5] == 0x20) {
            return end - 1 // "\u{81F3} "
        }
        if end >= 4, b[end - 4] == 0xE2, b[end - 3] == 0x80, b[end - 2] == 0x93, (end == 4 || b[end - 5] == 0x20) {
            return end - 1 // "\u{2013} "
        }
        return nil
    }

    private static func nonBreakingClockUTF8(_ b: UnsafeBufferPointer<UInt8>, original: String) -> String {
        let n = b.count
        guard n >= 4 else { return original }

        var out: [UInt8]? = nil
        var copyFrom = 0

        @inline(__always)
        func ensureOut() {
            if out == nil {
                var buf: [UInt8] = []
                buf.reserveCapacity(n + 24)
                out = buf
            }
        }

        @inline(__always)
        func flush(to end: Int) {
            if end > copyFrom {
                out!.append(contentsOf: UnsafeBufferPointer(rebasing: b[copyFrom..<end]))
                copyFrom = end
            }
        }

        @inline(__always)
        func emitNBSP(replacingSpaceAt pos: Int) {
            ensureOut()
            flush(to: pos)
            out!.append(0xC2)
            out!.append(0xA0)
            copyFrom = pos + 1
        }

        @inline(__always)
        func emitWordJoiner(at pos: Int) {
            ensureOut()
            flush(to: pos)
            out!.append(0xE2)
            out!.append(0x81)
            out!.append(0xA0)
        }

        @inline(__always)
        func emitMissingWJs(_ positions: [Int]) {
            for pos in positions {
                emitWordJoiner(at: pos)
            }
        }

        @inline(__always)
        func separatorBefore(_ end: Int, minStart: Int) -> (start: Int, isASCII: Bool)? {
            if end - 1 >= minStart && b[end - 1] == 0x20 {
                return (end - 1, true)
            }
            if end - 2 >= minStart && b[end - 2] == 0xC2 && b[end - 1] == 0xA0 {
                return (end - 2, false)
            }
            return nil
        }

        var i = 1
        var prevTokenEnd = 0
        let limit = n - 2
        while i < limit {
            if b[i] != 0x3A { // ':'
                i += 1
                continue
            }
            guard isASCIIDigit(b[i - 1]), isASCIIDigit(b[i + 1]), isASCIIDigit(b[i + 2]) else {
                i += 1
                continue
            }
            let hourStart = (i >= 2 && isASCIIDigit(b[i - 2])) ? (i - 2) : (i - 1)
            if hourStart > 0 && isASCIIDigit(b[hourStart - 1]) {
                i += 1
                continue
            }
            if i + 3 < n && isASCIIDigit(b[i + 3]) {
                i += 3
                continue
            }
            var timeEnd = i + 3
            if timeEnd + 3 <= n,
               b[timeEnd] == 0x3A,
               isASCIIDigit(b[timeEnd + 1]),
               isASCIIDigit(b[timeEnd + 2]),
               (timeEnd + 3 == n || !isASCIIDigit(b[timeEnd + 3])) {
                timeEnd += 3
            }

            // 1. Inspect tokens immediately preceding `hourStart` (space/NBSP, weekday, Chinese/ASCII zone, span connector).
            let lookbackFloor = max(copyFrom, prevTokenEnd)
            if let sep = separatorBefore(hourStart, minStart: lookbackFloor) {
                let sepStart = sep.start
                let sepIsASCII = sep.isASCII
                if sepStart - 3 >= lookbackFloor, isEnglishWeekday(b, at: sepStart - 3) {
                    let wdStart = sepStart - 3
                    if let connSpace = matchConnectorSpace(before: wdStart, minStart: lookbackFloor, in: b) {
                        emitNBSP(replacingSpaceAt: connSpace)
                    }
                    if sepIsASCII {
                        emitNBSP(replacingSpaceAt: sepStart)
                    }
                } else if let zhWd = matchZhWeekday(before: sepStart, minStart: lookbackFloor, in: b) {
                    // Preceding `<zone> <zhWd> <time>` OR preceding span connector `(to|\u{81F3}|\u{2013}) `.
                    if let zSep = separatorBefore(zhWd.start, minStart: lookbackFloor),
                       let zone = matchLeadingZone(before: zSep.start, minStart: lookbackFloor, in: b) {
                        if let connSpace = matchConnectorSpace(before: zone.start, minStart: lookbackFloor, in: b) {
                            emitNBSP(replacingSpaceAt: connSpace)
                        }
                        emitMissingWJs(zone.missingWJPositions)
                        if zSep.isASCII {
                            emitNBSP(replacingSpaceAt: zSep.start)
                        }
                    } else if let connSpace = matchConnectorSpace(before: zhWd.start, minStart: lookbackFloor, in: b) {
                        emitNBSP(replacingSpaceAt: connSpace)
                    }
                    if !zhWd.hasWJ {
                        emitWordJoiner(at: zhWd.dayPos)
                    }
                    if sepIsASCII {
                        emitNBSP(replacingSpaceAt: sepStart)
                    }
                } else if let zone = matchLeadingZone(before: sepStart, minStart: lookbackFloor, in: b) {
                    // Preceding `<zhWd> <zone> <time>` (e.g. "\u{5468}\u{4E94} \u{4E0A}\u{6D77} 23:00") OR `<connector> <zone> <time>`.
                    if let wSep = separatorBefore(zone.start, minStart: lookbackFloor),
                       let zhWd = matchZhWeekday(before: wSep.start, minStart: lookbackFloor, in: b) {
                        if let connSpace = matchConnectorSpace(before: zhWd.start, minStart: lookbackFloor, in: b) {
                            emitNBSP(replacingSpaceAt: connSpace)
                        }
                        if !zhWd.hasWJ {
                            emitWordJoiner(at: zhWd.dayPos)
                        }
                        if wSep.isASCII {
                            emitNBSP(replacingSpaceAt: wSep.start)
                        }
                    } else if let connSpace = matchConnectorSpace(before: zone.start, minStart: lookbackFloor, in: b) {
                        emitNBSP(replacingSpaceAt: connSpace)
                    }
                    emitMissingWJs(zone.missingWJPositions)
                    if sepIsASCII {
                        emitNBSP(replacingSpaceAt: sepStart)
                    }
                } else if sepIsASCII, let connSpace = matchConnectorSpace(before: hourStart, minStart: lookbackFloor, in: b) {
                    emitNBSP(replacingSpaceAt: connSpace)
                }
            }

            // 2. Inspect tokens immediately following `timeEnd` (optional `AM`/`PM`, then optional zone name/abbreviation).
            var after = timeEnd
            if after + 3 <= n,
               b[after] == 0x20,
               (b[after + 1] == 0x41 || b[after + 1] == 0x50), // 'A' or 'P'
               b[after + 2] == 0x4D { // 'M'
                emitNBSP(replacingSpaceAt: after)
                after += 3
            } else if after + 4 <= n,
                      b[after] == 0xC2,
                      b[after + 1] == 0xA0,
                      (b[after + 2] == 0x41 || b[after + 2] == 0x50),
                      b[after + 3] == 0x4D {
                after += 4
            }

            if after < n {
                if b[after] == 0x20, let matched = matchTrailingEnglishZone(at: after + 1, in: b) {
                    emitNBSP(replacingSpaceAt: after)
                    if let inner = matched.internalSpace {
                        emitNBSP(replacingSpaceAt: inner)
                    }
                    after = matched.end
                } else if after + 1 < n, b[after] == 0xC2, b[after + 1] == 0xA0,
                          let matched = matchTrailingEnglishZone(at: after + 2, in: b) {
                    if let inner = matched.internalSpace {
                        emitNBSP(replacingSpaceAt: inner)
                    }
                    after = matched.end
                }
            }

            prevTokenEnd = after
            i = after
        }

        guard var result = out else { return original }
        if copyFrom < n {
            result.append(contentsOf: UnsafeBufferPointer(rebasing: b[copyFrom..<n]))
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// Non-breaking clock spacing that also keeps a custom System zone short name attached to its time (`TIME.md`).
    public func nonBreakingClock(_ text: String) -> String {
        var result = Self.nonBreakingClock(text)
        if clock.choice == .system && !clock.isNewYork && text.contains(":") {
            let zone = clock.shortName(isChinese: language == .simplifiedChinese)
            if language == .simplifiedChinese {
                result = result.replacingOccurrences(of: "\(zone) ", with: "\(zone)\u{00A0}")
            } else {
                result = result.replacingOccurrences(of: " \(zone)", with: "\u{00A0}\(zone)")
            }
        }
        return result
    }

    // MARK: - Internal Bundle Loading

    private static func lprojDirectoryURL(for language: SupportedLanguage) -> URL? {
        let candidates = [language.rawValue, language.rawValue.lowercased()]
        for code in candidates {
            if let direct = Bundle.module.url(forResource: code, withExtension: "lproj") {
                return direct
            }
            if let nested = Bundle.module.url(forResource: code, withExtension: "lproj", subdirectory: "Resources") {
                return nested
            }
        }
        return nil
    }

    private static func catalog(for language: SupportedLanguage) -> [String: String] {
        if let cached = catalogCache.withLock({ $0[language] }) {
            return cached
        }
        let loaded = loadCatalogFromBundle(for: language)
        return catalogCache.withLock { cache in
            if let existing = cache[language] {
                return existing
            }
            cache[language] = loaded
            return loaded
        }
    }

    private static func contiguousUTF8(_ dict: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        out.reserveCapacity(dict.count)
        for (key, value) in dict {
            var native = value
            native.makeContiguousUTF8()
            out[key] = native
        }
        return out
    }

    private static func loadCatalogFromBundle(for language: SupportedLanguage) -> [String: String] {
        guard let lprojURL = lprojDirectoryURL(for: language) else {
            return [:]
        }
        let stringsURL = lprojURL.appendingPathComponent("Localizable.strings", isDirectory: false)
        if let data = try? Data(contentsOf: stringsURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: String] {
            return contiguousUTF8(dict)
        }
        if let subBundle = Bundle(url: lprojURL),
           let url = subBundle.url(forResource: "Localizable", withExtension: "strings"),
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: String] {
            return contiguousUTF8(dict)
        }
        return [:]
    }
}

// MARK: - Lists Inside a Sentence

extension Localizer {
    /// Names one after the other, as the language writes them inside a sentence.
    /// `Top Gainers (IB scanner)`. Chinese has wide brackets, and no space before them.
    public func bracketed(_ text: String, _ inBrackets: String) -> String { format("phrase.bracketed", text, inBrackets) }

    public func list(_ names: [String]) -> String { names.joined(separator: string("phrase.list.comma")) }

    /// The same for orders and clauses that may hold a comma of their own.
    public func sentenceList(_ clauses: [String]) -> String { clauses.joined(separator: string("phrase.list.semicolon")) }
}
