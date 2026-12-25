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

    public init(language: SupportedLanguage = .english) {
        self.language = language
    }

    public init(
        choice: AppLanguageChoice,
        preferredSystemLanguages: [String] = Locale.preferredLanguages
    ) {
        self.init(
            language: SupportedLanguage(
                resolving: choice,
                preferredSystemLanguages: preferredSystemLanguages
            )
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

    /// Replaces ASCII spaces immediately preceding `AM`, `PM`, or `ET` with non-breaking spaces (`U+00A0`) so clock timestamps never wrap mid-token (`FORMAT.md`).
    public static func nonBreakingClock(_ text: String) -> String {
        text
            .replacingOccurrences(of: " AM", with: "\u{00A0}AM")
            .replacingOccurrences(of: " PM", with: "\u{00A0}PM")
            .replacingOccurrences(of: " ET", with: "\u{00A0}ET")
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

    private static func loadCatalogFromBundle(for language: SupportedLanguage) -> [String: String] {
        guard let lprojURL = lprojDirectoryURL(for: language) else {
            return [:]
        }
        let stringsURL = lprojURL.appendingPathComponent("Localizable.strings", isDirectory: false)
        if let data = try? Data(contentsOf: stringsURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: String] {
            return dict
        }
        if let subBundle = Bundle(url: lprojURL),
           let url = subBundle.url(forResource: "Localizable", withExtension: "strings"),
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: String] {
            return dict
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
