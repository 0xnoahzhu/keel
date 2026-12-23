// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("KeelCore T15 — 7-Language Bundle.module Localization, RTL, PhraseBook, and AccessibilityLabels")
struct LocalizationTests {

    /// The type of every value in the order of the arguments. `%2$@` names its argument itself: a language may say the
    /// second value first. A lone percent sign is allowed only in a text without values, which is shown as it stands.
    private func extractFormatSpecifiers(_ template: String) -> [String] {
        var specs: [Int: String] = [:]
        var next = 1
        for match in template.matches(of: #/%(?:%|(?:(\d+)\$)?([@a-z]|.(?=.*%@)))/#) {
            guard let type = match.2 else { continue }
            let position = match.1.flatMap { Int($0) } ?? next
            specs[position] = "%\(type)"
            next += 1
        }
        return specs.keys.sorted().compactMap { specs[$0] }
    }

    @Test("English and Simplified Chinese, and no other language, load via swift build Bundle.module with complete non-empty key parity")
    func bothLanguagesHaveTheSameKeys() {
        let available = Localizer.availableBundleLanguages()
        #expect(available == Set(SupportedLanguage.allCases))
        #expect(available == [.english, .simplifiedChinese])

        let englishLocalizer = Localizer.english
        let englishKeys = Localizer.allKeys(for: .english)
        #expect(englishKeys.count >= 140)

        for language in SupportedLanguage.allCases {
            let localizer = Localizer(language: language)
            let langKeys = Localizer.allKeys(for: language)

            // Every base English key must exist directly and non-emptily in each language's .lproj catalog, with no stray extra keys.
            let missingKeys = englishKeys.subtracting(langKeys)
            let extraKeys = langKeys.subtracting(englishKeys)
            #expect(missingKeys.isEmpty, "Missing keys in \(language.rawValue): \(missingKeys.sorted())")
            #expect(extraKeys.isEmpty, "Unexpected extra keys in \(language.rawValue): \(extraKeys.sorted())")

            for key in englishKeys {
                #expect(localizer.hasKey(key), "Expected direct key '\(key)' in \(language.rawValue)")
                let value = localizer.string(key)
                #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                // Format specifiers (%@, %d) must match English in exact type and order, and any digits must be Western ASCII (0-9).
                let enSpecs = extractFormatSpecifiers(englishLocalizer.string(key))
                let locSpecs = extractFormatSpecifiers(value)
                #expect(locSpecs == enSpecs, "Format specifier mismatch for '\(key)' in \(language.rawValue): \(locSpecs) vs \(enSpecs)")

                for scalar in value.unicodeScalars where CharacterSet.decimalDigits.contains(scalar) {
                    #expect((0x30...0x39).contains(scalar.value), "Non-ASCII digit '\(scalar)' in '\(key)' (\(language.rawValue))")
                }
            }
        }

        // Verify distinct translations across non-English locales.
        #expect(Localizer(language: .english).string("page.portfolio") == "Portfolio")
        #expect(Localizer(language: .simplifiedChinese).string("page.portfolio") == "\u{6301}\u{4ED3}\u{4E0E}\u{8BA2}\u{5355}")
    }

    @Test("AppLanguageChoice.system resolution, tabular Western ASCII numeral preservation, and non-breaking clock formatting")
    func systemLanguageResolutionAndTabularFormatting() {
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["zh-Hans-US"]) == .simplifiedChinese)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["zh_CN"]) == .simplifiedChinese)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["ja-JP", "ko-KR"]) == .english)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["fr-FR", "zh-Hans-CN", "en-US"]) == .simplifiedChinese)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["ar-SA", "en-GB"]) == .english)

        // Risk 2 & FORMAT.md: formatted numbers keep the tabular digits 0 to 9 in both languages.
        for lang in SupportedLanguage.allCases {
            let loc = Localizer(language: lang)
            let reconnectAttempt = loc.format("phrase.tryingToReconnect", 3)
            #expect(reconnectAttempt.contains("3"))
            let speedTip = loc.format("replay.speedNxTooltip", 60)
            #expect(speedTip.contains("60"))
        }

        let nbClock = Localizer.nonBreakingClock("4:00 PM ET")
        #expect(nbClock == "4:00\u{00A0}PM\u{00A0}ET")
    }

    @Test("PhraseBook honest provenance, connection banners, T23 today-only cancellations, and AccessibilityLabels in both languages")
    func phraseBookAndAccessibilityLabelsAcrossAllLanguages() {
        let enPhrases = PhraseBook.english
        #expect(enPhrases.ibPreview == "IB preview")
        #expect(enPhrases.estimate == "Keel estimate")
        #expect(enPhrases.todayFromIBKR == "Today (from IBKR)")
        #expect(enPhrases.cancelledTodayOnly == "Cancelled orders come from IBKR and cover today only.")
        #expect(enPhrases.watchesWhileOpen == "Keel watches this while it is open.")
        #expect(enPhrases.outsideKeel == "Placed in another app. Keel can only cancel it with Cancel all.")
        #expect(enPhrases.toolbarSessionStatus(at: TestClock.canonicalNow) == "Regular hours, closes 4:00 PM ET")

        // Outage recovery banner phrasing matches chrome.js line 207 word-for-word.
        let lostAt = TestClock.canonicalNow
        let restoredAt = lostAt.addingTimeInterval(125)
        let summary = BrokerOutageRecoverySummary(
            lostAt: lostAt,
            restoredAt: restoredAt,
            downDurationSeconds: 125,
            retryAttempts: 2,
            backfilledBarsCount: 3,
            missedFillsCount: 1
        )
        let connectedState: BrokerConnectionState = .connected(
            accountId: CanonicalMarket.accountId,
            mode: .paper,
            serverVersion: 228,
            readOnly: false,
            farms: []
        )
        // H02: a connection that is gone at an unknown time names none.
        let lostBanner = enPhrases.connectionBanner(connectionState: .disconnected, lastRecovery: nil)
        if case .lost(let since, _, let title, _, _, _, _)? = lostBanner {
            #expect(since.isEmpty && title == "Not connected.")
        } else {
            Issue.record("no banner without a connection")
        }

        let restoredBanner = enPhrases.connectionBanner(
            connectionState: connectedState,
            lastRecovery: summary
        )
        #expect(restoredBanner?.title == "Reconnected at 1:54:05 PM.")
        #expect(restoredBanner?.body == "The connection was down for 2:05. Caught up: 3 one-minute bars and 1 fill.")

        // Verify raw-value formatters and accessibility labels produce non-empty localized output in both languages.
        for lang in SupportedLanguage.allCases {
            let loc = Localizer(language: lang)
            let pb = PhraseBook(localizer: loc)
            let a11y = AccessibilityLabels(localizer: loc)

            for page in WorkspacePageId.allCases {
                #expect(!pb.pageTitle(page).isEmpty)
                #expect(!a11y.sidebarDestinationLabel(page: page, badgeCount: 4).isEmpty)
            }
            for session in SessionKind.allCases {
                #expect(!pb.sessionName(session).isEmpty)
            }
            // N24: the chart calls the Early session what the head of the page calls it.
            #expect(loc.string("trade.session.early") == pb.sessionName(.early))
            for choice in TradingHoursChoice.allCases {
                #expect(!pb.tradingHoursLabel(choice).isEmpty)
            }

            let urgentBadge = NotificationBadgeSummary(unreadCount: 3, needsActionCount: 1, isUrgent: true)
            let bellLabel = a11y.notificationsBellLabel(badge: urgentBadge)
            #expect(bellLabel.contains("3"))
            let chipLabel = a11y.marketStripChipLabel(symbol: "SPX", zeroBasedIndex: 0, totalCount: 4)
            #expect(chipLabel.contains("SPX"))
        }
    }

    @Test("N20, N21: what is kept in English about a strategy, a notification and its sentence, is read in Chinese")
    func strategiesInNotifications() {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: TestClock.canonicalNow)
        let straddle = "\u{4E70}\u{5165} NVDA \u{8DE8}\u{5F0F}"
        #expect(phrases.line("Buy NVDA Straddle \u{00D7} 1 placed") == "\(straddle) \u{00D7} 1 \u{5DF2}\u{4E0B}\u{5355}")
        #expect(phrases.line("Buy NVDA Straddle \u{00D7} 1 cancelled") == "\(straddle) \u{00D7} 1 \u{5DF2}\u{64A4}\u{5355}")
        let sentence = phrases.line("Buy NVDA Straddle, 2 legs, net debit 19.20, good till cancelled, regular hours (until 4:00 PM ET).")
        #expect(sentence.hasPrefix(straddle) && sentence.contains("2 \u{817F}") && sentence.contains("\u{64A4}\u{9500}\u{524D}\u{6709}\u{6548}"), "\(sentence)")
        #expect(sentence.firstMatch(of: #/[a-z]{3,}/#) == nil, "\(sentence)")
        let single = phrases.line("Buy 10 NVDA, limit 170.00, good till cancelled, regular hours (until 4:00 PM ET).")
        #expect(single.firstMatch(of: #/[a-z]{3,}/#) == nil, "\(single)")
        for name in ["Covered call", "Protective put", "Bull call spread", "Iron condor", "combination"] {
            for news in ["placed", "changed", "cancelled", "expired", "not changed"] {
                let title = phrases.line("Sell AAPL \(name) \u{00D7} 2 \(news)")
                #expect(title.firstMatch(of: #/[A-Za-z]{3,}/#)?.output == "AAPL" && title.matches(of: #/[A-Za-z]{3,}/#).count == 1, "\(title)")
            }
        }
    }
}
