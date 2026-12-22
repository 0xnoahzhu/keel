import Foundation
import Synchronization
import KeelDomain
import KeelStorage

/// Horizontal reading and layout direction for programmatic AppKit views (`RULES.md` Rule 16, `PLAN.md` §1.3).
public enum LayoutDirection: String, Sendable, Hashable, Codable, CaseIterable {
    case leftToRight
    case rightToLeft
}

/// Explicit 7-language localization set shipped in `Bundle.module` (`RULES.md` Rule 16).
///
/// Arabic (`ar`) resolves to `LayoutDirection.rightToLeft`; price axes, ticker symbols, and tabular numerals
/// remain formatted with US tabular digits (`KeelFormat`, `U+2212`).
public enum SupportedLanguage: String, Sendable, Hashable, Codable, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case hindi = "hi"
    case spanish = "es"
    case french = "fr"
    case arabic = "ar"
    case bengali = "bn"

    public var layoutDirection: LayoutDirection {
        self == .arabic ? .rightToLeft : .leftToRight
    }

    public var isRightToLeft: Bool {
        layoutDirection == .rightToLeft
    }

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
        case .hindi: return .hindi
        case .spanish: return .spanish
        case .french: return .french
        case .arabic: return .arabic
        case .bengali: return .bengali
        }
    }

    /// Resolves `AppLanguageChoice` (including `.system` `"Follow macOS"`) against `preferredSystemLanguages`, falling back to `.english`.
    public init(
        resolving choice: AppLanguageChoice,
        preferredSystemLanguages: [String] = Locale.preferredLanguages
    ) {
        switch choice {
        case .english:
            self = .english
        case .simplifiedChinese:
            self = .simplifiedChinese
        case .hindi:
            self = .hindi
        case .spanish:
            self = .spanish
        case .french:
            self = .french
        case .arabic:
            self = .arabic
        case .bengali:
            self = .bengali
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

    /// Maps BCP-47 / Apple language tags (`"zh-Hans-US"`, `"ar-SA"`, `"es-419"`, `"fr-CA"`, etc.) to one of Keel's 7 supported languages.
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
        case "hi": return .hindi
        case "es": return .spanish
        case "fr": return .french
        case "ar": return .arabic
        case "bn": return .bengali
        default: return nil
        }
    }
}

/// Seven-language `Bundle.module` string localizer requiring no Xcode-only `.xcstrings` step (`RULES.md` Rule 16, `PLAN.md` §1.3).
public struct Localizer: Sendable, Hashable {
    /// SwiftPM resource bundle containing all 7 `.lproj/Localizable.strings` catalogs.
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

    public var layoutDirection: LayoutDirection {
        language.layoutDirection
    }

    public var isRightToLeft: Bool {
        language.isRightToLeft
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

    /// Formats a localized template string using POSIX/US tabular digits so `%d` and `%@` arguments preserve Western ASCII numerals across all 7 languages.
    public func format(_ key: String, _ arguments: any CVarArg...) -> String {
        format(key, arguments: arguments)
    }

    /// Array overload of `format(_:_:)`.
    public func format(_ key: String, arguments: [any CVarArg]) -> String {
        let template = string(key)
        guard !arguments.isEmpty else { return template }
        return String(format: template, locale: Self.posixLocale, arguments: arguments)
    }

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
