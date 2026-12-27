// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

@Suite("A10: both catalogs are complete, and the texts the domain writes reach the user in Chinese")
struct StringCoverageAuditTests {
    private static let chinese = Localizer(language: .simplifiedChinese)
    private static let day = TradeDate(year: 2026, month: 12, day: 4)
    private static let phrases = TradingPhrases(localizer: chinese, today: day)

    /// Words that are the same in Chinese: names, order codes, units and keys.
    private static let sameInChinese: Set<String> = [
        "Keel", "Mac", "IB", "IBKR", "TWS", "Gateway", "Mobile", "Interactive", "Brokers", "Touch", "ID", "Esc", "Tab",
        "Space", "Delete", "Return", "Command", "Option", "Shift", "Delta", "Gamma", "Theta", "Vega", "Rho", "Beta", "Flex",
        "Query", "Look", "Ahead", "Post", "Expiration", "Lock", "Exit", "Google", "Yahoo", "Finance", "Dow", "Jones", "Briefing",
        "com", "Adaptive", "SMART", "Read", "Only", "API", "Socket", "Port", "Client", "Portal", "Trusted", "IPs", "Settings", "Configure",
        "Enable", "ActiveX", "and", "Clients", "Precautions", "Bypass", "Order", "for", "Orders", "English", "sha", "Reuters",
        "Nasdaq", "OpenBook", "tick", "what",
        // A61: the name of the mascot, and the year in the pattern of a date
        "Wick", "yyyy",
        // A81: what macOS calls a program in Chinese too
        "App",
        // A81: the words that are typed for the trading hours of an order
        "regular", "extended", "always",
        // A192: release host name kept in Chinese
        "GitHub"
    ]

    /// What the user types into a price field or into the palette; it is understood in English only.
    private static let typedWords: Set<String> = [
        "bid", "ask", "mid", "last", "buy", "sell", "stop", "nvda", "aapl", "lit", "loc", "loo", "mit", "rel", "risk", "stp",
        "trail", "offset", "gtd", "fri", "dec", "lmt", "cap", "midprice", "spy", "ext", "gtc", "github"
    ]

    private static func hasChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// Words of at least three letters with a small letter in them, which are therefore no symbol, unit or code.
    private static func englishWords(in text: String) -> [String] {
        text.replacing(#/\{\w+\}/#, with: "").matches(of: #/[A-Za-z]{3,}/#).map { String($0.output) }
            .filter { $0.contains(where: \.isLowercase) && !sameInChinese.contains($0) && !typedWords.contains($0) }
    }

    /// The gaps of a text with their type, whatever their order: Chinese may name its values in another order.
    private static func gaps(in text: String) -> [String] {
        text.replacingOccurrences(of: "%%", with: "").matches(of: #/%(?:\d\$)?([@d])/#).map { String($0.1) }.sorted()
    }

    @Test("Both catalogs hold the same keys, each once, with a text and with the same gaps")
    func catalogsMatch() throws {
        #expect(Localizer.allKeys(for: .english) == Localizer.allKeys(for: .simplifiedChinese))
        for key in Localizer.allKeys(for: .english) {
            let english = Localizer.english.string(key)
            let chinese = Self.chinese.string(key)
            #expect(!english.isEmpty && !chinese.isEmpty, "\(key) is empty")
            #expect(Self.gaps(in: english) == Self.gaps(in: chinese), "\(key): \(english) / \(chinese)")
            #expect(!Self.hasChinese(english), "\(key) is not English: \(english)")
        }
    }

    @Test("The system is called the system, in both languages (the owner, 2026-12-24)")
    func systemHasNoName() {
        let named = Localizer.allKeys(for: .english).filter {
            Localizer.english.string($0).contains("macOS") || Self.chinese.string($0).contains("macOS")
        }
        #expect(named.isEmpty, "\(named.sorted())")
    }

    /// These texts are found by their English words, and no code names their keys: a search for the key says that nobody uses them (`A163`).
    @Test("Holidays and the labels of an order are read in Chinese though no code names their keys", arguments: [
        "New Year\u{2019}s Day", "Martin Luther King Jr. Day", "Presidents\u{2019} Day", "Good Friday", "Memorial Day", "Juneteenth",
        "Independence Day", "Labor Day", "Thanksgiving", "Christmas", "Market Holiday"
    ])
    func holidaysAreRead(_ holiday: String) {
        #expect(Self.hasChinese(Self.phrases.term(holiday)), "\(holiday): \(Self.phrases.term(holiday))")
    }

    @Test("The labels of an order are read in Chinese though no code names their keys", arguments: [
        "Time in force", "Trading hours", "Amount", "Order", "Unknown symbol XYZ."
    ])
    func orderLabelsAreRead(_ label: String) {
        #expect(Self.hasChinese(Self.phrases.text(label)), "\(label): \(Self.phrases.text(label))")
    }

    @Test("No Chinese text is a copy of the English one or keeps English words in it")
    func chineseIsTranslated() {
        var left: [String] = []
        for key in Localizer.allKeys(for: .simplifiedChinese).sorted() {
            let words = Self.englishWords(in: Self.chinese.string(key))
            if !words.isEmpty { left.append("\(key): \(words.joined(separator: " "))") }
        }
        #expect(left.isEmpty, "\(left.count) texts: \(left.prefix(60).joined(separator: " | "))")
    }

    @Test("Chinese says you in one way, and one word for one thing")
    func chineseIsConsistent() {
        // The polite you, and two words that were in use beside the chosen ones for "trailing" and "break-even".
        let replaced = ["\u{60A8}", "\u{8FFD}\u{8E2A}", "\u{4FDD}\u{672C}\u{70B9}"]
        for key in Localizer.allKeys(for: .simplifiedChinese) {
            let text = Self.chinese.string(key)
            #expect(!replaced.contains { text.contains($0) }, "\(key): \(text)")
        }
    }

    @Test("Every sentence template finds its own English text again")
    func everyTemplateIsReachable() {
        var lost: [String] = []
        for key in Localizer.allKeys(for: .english).sorted() where key.split(separator: ".").dropFirst().first == "fact" {
            let english = Localizer.english.string(key)
            guard english.contains("%@"), key.split(separator: ".").count > 2 else { continue }
            // Written in the user's language where it is made, and never read back (`A108`).
            guard !TradingPhrases.filledInPlace.contains(key) else { continue }
            let filled = english.replacingOccurrences(of: "%@", with: "12").replacingOccurrences(of: "%%", with: "%")
            if !Self.hasChinese(Self.phrases.text(filled)), Self.hasChinese(Self.chinese.string(key)) { lost.append("\(key): \(filled)") }
        }
        #expect(lost.isEmpty, "\(lost.joined(separator: " | "))")
    }

    @Test("Sentences of the domain are Chinese from the first to the last word", arguments: [
        "Buy 200 AMD, limit 134.00, good till cancelled, extended hours (until 8:00 PM ET)",
        "Buy 200\u{00A0}AMD, limit 134.00, good till cancelled, extended hours (until\u{00A0}8:00\u{00A0}PM\u{00A0}ET)",
        "1.6% above \u{00B7} set Jun 3",
        "Regular \u{00B7} 1:52 PM"
    ])
    func domainSentences(_ english: String) {
        let shown = Self.phrases.line(english)
        #expect(Self.hasChinese(shown))
        #expect(Self.englishWords(in: shown).isEmpty, "\(shown)")
    }

    @Test("A date keeps the year out when the English label does", arguments: ["Jun 3", "Mon, Jun 1", "Dec 18", "Fri, Dec 4"])
    func datesWithoutYear(_ label: String) {
        #expect(!Self.phrases.dayText(label).contains("202"))
        #expect(Self.hasChinese(Self.phrases.dayText(label)))
    }

    @Test("The weekday of a past day stays")
    func weekdayOfAPastDay() {
        #expect(Self.phrases.parsedDay("Mon, Jun 1") == TradeDate(year: 2026, month: 6, day: 1))
        #expect(Self.phrases.parsedDay("Jan 15") == TradeDate(year: 2027, month: 1, day: 15))
    }

    @Test("What IB, a news service or the user wrote stays as it is", arguments: [
        "The stop price is above the last price",
        "Briefing.com",
        "Dow Jones",
        "Semiconductors lead the Nasdaq higher at midday",
        "Advanced Micro Devices"
    ])
    func foreignWordsStay(_ text: String) {
        #expect(Self.phrases.line(text) == text)
    }

    @Test("English is shown exactly as written")
    func englishIsUntouched() {
        let english = TradingPhrases(localizer: .english, today: Self.day)
        for key in Localizer.allKeys(for: .english) {
            let text = Localizer.english.string(key)
            #expect(english.line(text) == text)
        }
    }
}
