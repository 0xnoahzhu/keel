// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

@Suite("KeelCore T15 — 7-Language Bundle.module Localization, RTL, PhraseBook, and AccessibilityLabels")
struct LocalizationTests {

    private func extractFormatSpecifiers(_ template: String) -> [String] {
        var specs: [String] = []
        var iterator = template.makeIterator()
        while let ch = iterator.next() {
            guard ch == "%" else { continue }
            guard let next = iterator.next() else { break }
            if next == "%" {
                continue
            }
            specs.append("%\(next)")
        }
        return specs
    }

    @Test("All 7 required .lproj catalogs load via swift build Bundle.module with complete non-empty key parity and Arabic RTL")
    func sevenLanguagesBundleModuleParityAndArabicRTL() {
        let available = Localizer.availableBundleLanguages()
        #expect(available == Set(SupportedLanguage.allCases))
        #expect(available.count == 7)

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

            // Rule 16: Arabic lays out right-to-left; all other 6 languages lay out left-to-right.
            if language == .arabic {
                #expect(language.layoutDirection == .rightToLeft)
                #expect(language.isRightToLeft)
                #expect(localizer.layoutDirection == .rightToLeft)
                #expect(localizer.isRightToLeft)
            } else {
                #expect(language.layoutDirection == .leftToRight)
                #expect(!language.isRightToLeft)
                #expect(localizer.layoutDirection == .leftToRight)
                #expect(!localizer.isRightToLeft)
            }
        }

        // Verify distinct translations across non-English locales.
        #expect(Localizer(language: .english).string("page.portfolio") == "Portfolio")
        #expect(Localizer(language: .simplifiedChinese).string("page.portfolio") == "\u{6301}\u{4ED3}\u{4E0E}\u{8BA2}\u{5355}")
        #expect(Localizer(language: .hindi).string("page.portfolio") == "\u{092A}\u{094B}\u{0930}\u{094D}\u{091F}\u{092B}\u{093C}\u{094B}\u{0932}\u{093F}\u{092F}\u{094B}")
        #expect(Localizer(language: .spanish).string("page.portfolio") == "Cartera")
        #expect(Localizer(language: .french).string("page.portfolio") == "Portefeuille")
        #expect(Localizer(language: .arabic).string("page.portfolio") == "\u{0627}\u{0644}\u{0645}\u{062D}\u{0641}\u{0638}\u{0629}")
        #expect(Localizer(language: .bengali).string("page.portfolio") == "\u{09AA}\u{09CB}\u{09B0}\u{09CD}\u{099F}\u{09AB}\u{09CB}\u{09B2}\u{09BF}\u{0993}")
    }

    @Test("AppLanguageChoice.system resolution, tabular Western ASCII numeral preservation, and non-breaking clock formatting")
    func systemLanguageResolutionAndTabularFormatting() {
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["ar-SA", "en-US"]) == .arabic)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["zh-Hans-US"]) == .simplifiedChinese)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["zh_CN"]) == .simplifiedChinese)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["hi-IN"]) == .hindi)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["es-419"]) == .spanish)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["de-DE", "fr-CA"]) == .french)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["bn-BD"]) == .bengali)
        #expect(SupportedLanguage(resolving: .system, preferredSystemLanguages: ["ja-JP", "ko-KR"]) == .english)

        // Risk 2 & FORMAT.md: formatted numbers in Arabic, Hindi, and Bengali keep Western ASCII tabular digits (0-9) and U+2212 minus.
        for lang in [SupportedLanguage.arabic, .hindi, .bengali] {
            let loc = Localizer(language: lang)
            let reconnectAttempt = loc.format("phrase.tryingToReconnect", 3)
            #expect(reconnectAttempt.contains("3"))
            let speedTip = loc.format("replay.speedNxTooltip", 60)
            #expect(speedTip.contains("60"))
        }

        let nbClock = Localizer.nonBreakingClock("4:00 PM ET")
        #expect(nbClock == "4:00\u{00A0}PM\u{00A0}ET")
    }

    @Test("PhraseBook honest provenance, connection banners, T23 today-only cancellations, and AccessibilityLabels in all 7 languages")
    func phraseBookAndAccessibilityLabelsAcrossAllLanguages() {
        let enPhrases = PhraseBook.english
        #expect(enPhrases.ibPreview == "IB preview")
        #expect(enPhrases.estimate == "Keel estimate")
        #expect(enPhrases.todayFromIBKR == "Today (from IBKR)")
        #expect(enPhrases.recorded == "Recorded by Keel")
        #expect(enPhrases.statement == "IB statement")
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
        let restoredBanner = enPhrases.connectionBanner(
            connectionState: connectedState,
            lastRecovery: summary
        )
        #expect(restoredBanner?.title == "Reconnected at 1:54:05 PM.")
        #expect(restoredBanner?.body == "The connection was down for 2:05. Caught up: 3 one-minute bars and 1 fill.")

        // Verify raw-value formatters and accessibility labels produce non-empty localized output in all 7 languages.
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
}
