// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

@Suite("A158 Core — Alert translation in Chinese (7) and weekday of past/future years (10)")
struct WhatTheSizesLeftA158CoreTests {
    private static let zh = Localizer(language: .simplifiedChinese)
    private static let en = Localizer.english
    private static let dec4_2026 = TradeDate(year: 2026, month: 12, day: 4)
    private static let dec4_2026_now = dec4_2026.easternDate(minuteOfDay: 832)

    /// Latin words allowed inside Chinese alert text: symbols, indicator names, AM/PM, app/broker names, and IBKR quotes.
    private static let allowedLatinWords: Set<String> = [
        "NVDA", "TSLA", "AAPL", "AMD", "SPY", "QQQ", "META", "MSFT", "AMZN", "IB", "IBKR", "TWS", "Keel",
        "MA", "EMA", "RSI", "MACD", "BOLL", "KDJ", "IV", "Delta", "K", "D", "P", "C", "AM", "PM", "M", "B",
        // Sample IBKR headline words (simulated broker headline passed verbatim)
        "Headline", "NVDA-NEWS", "NEWS"
    ]

    private static func disallowedLatinWords(in text: String) -> [String] {
        text.matches(of: #/[A-Za-z]+/#)
            .map { String($0.output) }
            .filter { !allowedLatinWords.contains($0) }
    }

    // MARK: - Item 7: "11:32:08 AM at 183.04" and ALL alert kinds in Chinese

    @Test("Item 7: Price alert fact and timeline in Chinese translate '11:32:08 AM at 183.04' with time first, then price")
    @MainActor
    func storedPriceAlertFactAndTimelineInChinese() async throws {
        let engine = EngineText(localizer: Self.zh, now: Self.dec4_2026_now)
        let f1 = engine.fact(NotificationFact(label: "Triggered", value: "11:32:08 AM at 183.04"))
        #expect(!f1.value.contains("at"), "English 'at' left in fact: \(f1.value)")
        #expect(Self.disallowedLatinWords(in: f1.value).isEmpty, "Latin left in fact: \(f1.value)")
        let timeIdx = try #require(f1.value.range(of: "11:32:08 AM")?.lowerBound)
        let priceIdx = try #require(f1.value.range(of: "183.04")?.lowerBound)
        #expect(timeIdx < priceIdx, "Chinese should put time before price: \(f1.value)")

        let f2 = engine.fact(NotificationFact(label: "Triggered", value: "10:40 AM at 349.96"))
        #expect(!f2.value.contains("at"), "English 'at' left in fact: \(f2.value)")
        #expect(Self.disallowedLatinWords(in: f2.value).isEmpty, "Latin left in fact: \(f2.value)")

        // Check through NotificationsViewModel and PeekNoticeWords on canonical n3 in Chinese.
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            initialSettings: KeelSettings(language: .simplifiedChinese)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.setLanguage(.simplifiedChinese)
        let n3 = try #require(CanonicalMarket.notifications.first { $0.id == "n3" })
        try await store.notificationStore.append(n3, of: .everyone, asOf: store.clock.now)
        await store.refreshNotificationsAndUndoState()

        let vm = NotificationsViewModel(store: store)
        vm.chooseCategory(.all)
        await vm.select("n3")
        let r = try #require(vm.reader(width: 480))

        for fact in r.facts {
            let bad = Self.disallowedLatinWords(in: fact.label) + Self.disallowedLatinWords(in: fact.value)
            #expect(bad.isEmpty, "Reader fact '\(fact.label): \(fact.value)' has Latin words \(bad)")
        }
        for step in r.timeline {
            let bad = Self.disallowedLatinWords(in: step.timeText) + Self.disallowedLatinWords(in: step.text)
            #expect(bad.isEmpty, "Reader timeline '\(step.timeText) | \(step.text)' has Latin words \(bad)")
        }
        let triggeredStep = try #require(r.timeline.last)
        #expect(!triggeredStep.timeText.contains("at"), "Timeline kept 'at': \(triggeredStep.timeText)")

        // Also check Peek preview of n3 in Chinese.
        let peekWords = PeekNoticeWords(n3, engine: engine)
        for fact in peekWords.facts {
            let bad = Self.disallowedLatinWords(in: fact.label) + Self.disallowedLatinWords(in: fact.value)
            #expect(bad.isEmpty, "Peek fact '\(fact.label): \(fact.value)' has Latin words \(bad)")
        }
        #expect(Self.disallowedLatinWords(in: peekWords.title).isEmpty, "Peek title: \(peekWords.title)")
        #expect(Self.disallowedLatinWords(in: peekWords.body).isEmpty, "Peek body: \(peekWords.body)")
    }

    @Test("Item 7: Every alert kind's AlertSentences.fact and whatHappened translate cleanly into Chinese with no stray Latin words")
    func everyAlertKindTranslatesCleanlyInChinese() throws {
        let engine = EngineText(localizer: Self.zh, now: Self.dec4_2026_now)
        let nvda = try Contract.stock("NVDA", conId: 1, name: "NVIDIA Corp")
        let option = try Contract.option(
            underlying: "TSLA",
            expiry: "20261218",
            strike: 340,
            right: .put,
            conId: 2
        )
        let acct = AccountNumber("DU0000000")
        let nvdaPos = try Position(
            id: "pos-nvda",
            accountId: acct,
            contract: nvda,
            quantity: 600,
            averagePrice: 176.20,
            marketPrice: 184.35,
            previousClose: 178.39,
            dayPnL: 3_295,
            unrealizedPnL: 4_890
        )
        let optPos = try Position(
            id: "pos-tsla-opt",
            accountId: acct,
            contract: option,
            quantity: -2,
            averagePrice: 9.80,
            marketPrice: 9.01,
            previousClose: 9.11,
            dayPnL: -20,
            unrealizedPnL: 158
        )

        let quote = Quote(
            symbol: nvda.symbol,
            last: 184.35,
            bid: 184.35,
            ask: 184.36,
            bidSize: 600,
            askSize: 400,
            open: 180.40,
            high: 185.83,
            low: 180.33,
            previousClose: 178.39,
            volume: 52_000_000
        )

        let catalog = AlertKindCatalog.shared
        func subject(for kind: AlertKindId) -> AlertSubject {
            switch catalog.spec(for: kind).group {
            case .myPosition: return .stockPosition(nvdaPos)
            case .option: return .option(contract: option, position: optPos)
            case .account: return .account
            default: return .symbol(nvda)
            }
        }

        func sampleFormattedValues(for kind: AlertKindId) -> [String] {
            switch kind {
            case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow, .entersRange,
                 .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose, .pullbackFromHigh, .bounceFromLow,
                 .movingAverage, .exponentialMovingAverage, .bollinger, .backToMyCost, .nearMyStop,
                 .stockNearStrike, .stockCrossesBreakeven, .optionPriceAbove, .optionPriceBelow:
                return ["185.02"]
            case .upMoreThanPct, .downMoreThanPct, .fastRise, .fastFall:
                return ["+3.40%"]
            case .volumeAbove, .usualFiveMinVolume:
                return ["55.2M"]
            case .turnoverAbove:
                return ["$10.2B"]
            case .bidSizeAbove, .askSizeAbove:
                return ["5,000"]
            case .rsi, .kdj:
                return ["72.4"]
            case .macd:
                return ["1.25"]
            case .positionPnLAbove, .positionPnLBelow, .losesMoreThanToday, .accountDayPnLAbove, .accountDayPnLBelow:
                return ["+$5,000"]
            case .deltaBeyond:
                return ["-0.42"]
            case .impliedVolAbove, .impliedVolBelow, .marginCushionBelow:
                return ["48.5%"]
            case .daysBeforeExpiry:
                return ["3 days", "1 day", "0 days"]
            case .haltedOrResumed:
                return ["Halted", "Resumed"]
            case .newHeadline:
                return ["Headline NVDA-NEWS", ""]
            case .reminderAtTime:
                return ["3:45 PM"]
            }
        }

        let momentVariants = [
            "1:53 PM ET",
            "1:53 PM ET (Delayed 15 min)",
            "1:53 PM ET while the connection was down (11:00\u{2013}11:02 AM)"
        ]
        let tailVariants = [
            "Now off.",
            "Can sound again from Mon 4:00 AM ET.",
            "Sounds again after it goes back."
        ]

        for kind in AlertKindId.allCases {
            let subj = subject(for: kind)
            let ctx = AlertSubjectContext(
                subject: subj,
                quote: quote,
                workingStopPrice: 172.0,
                account: CanonicalMarket.accountFigures(),
                optionDaysToExpiry: 14,
                currentTradeDate: Self.dec4_2026,
                schedule: .usEquities
            )
            let params = catalog.defaultParameters(for: kind, context: ctx)
            let rule = try AlertRule(
                id: "rule-\(kind.rawValue)",
                subject: subj,
                condition: AlertCondition(kind: kind, parameters: params),
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                createdAt: Self.dec4_2026_now
            )

            // 1. Alert sentence itself in Chinese.
            let shownSummary = engine.alertSentence(rule)
            let summaryBad = Self.disallowedLatinWords(in: shownSummary)
            #expect(summaryBad.isEmpty, "Kind \(kind.rawValue) summary '\(rule.summaryText)' -> '\(shownSummary)' has Latin \(summaryBad)")

            for formatted in sampleFormattedValues(for: kind) {
                let sound = AlertSoundRecord(
                    timestamp: Self.dec4_2026_now,
                    tradeDate: Self.dec4_2026,
                    minuteOfDayET: 833,
                    value: 185.02,
                    formattedValue: formatted
                )

                // 2. AlertSentences.fact(of:kind:) (with ET and without ET as in stored legacy notices)
                let rawFact = AlertSentences.fact(of: sound, kind: kind)
                let translatedFact = engine.fact(NotificationFact(label: "Triggered", value: rawFact))
                let factBad = Self.disallowedLatinWords(in: translatedFact.value)
                #expect(factBad.isEmpty, "Kind \(kind.rawValue) fact '\(rawFact)' -> '\(translatedFact.value)' has Latin \(factBad)")

                let plainFact = rawFact.replacingOccurrences(of: " ET", with: "")
                let translatedPlainFact = engine.fact(NotificationFact(label: "Triggered", value: plainFact))
                let plainBad = Self.disallowedLatinWords(in: translatedPlainFact.value)
                #expect(plainBad.isEmpty, "Kind \(kind.rawValue) plain fact '\(plainFact)' -> '\(translatedPlainFact.value)' has Latin \(plainBad)")

                // 3. AlertSentences.whatHappened + every repeat tail & moment variant
                for moment in momentVariants {
                    let head = AlertSentences.whatHappened(sound, rule: rule, moment: moment)
                    for tail in tailVariants {
                        let item = NotificationItem(
                            id: "test-\(kind.rawValue)",
                            timestamp: Self.dec4_2026_now,
                            kind: .priceAlert,
                            symbol: subj.underlyingSymbol,
                            title: rule.summaryText,
                            body: head + tail,
                            lead: "",
                            actionGuidance: "",
                            destination: "chart",
                            actionLabel: "",
                            facts: [
                                NotificationFact(label: "Alert", value: rule.summaryText),
                                NotificationFact(label: "Triggered", value: rawFact)
                            ],
                            needsAction: false,
                            isUnread: true
                        )
                        let shownBody = engine.body(of: item)
                        let bodyBad = Self.disallowedLatinWords(in: shownBody)
                        #expect(bodyBad.isEmpty, "Kind \(kind.rawValue) body '\(head + tail)' -> '\(shownBody)' has Latin \(bodyBad)")
                    }
                }
            }
        }
    }

    // MARK: - Item 10: Weekday of past/future years, Feb 29, GTD preservation, toolbar subtitle

    // Chinese weekday escapes written by hand (never computed by the code under test):
    // Mon = \u{5468}\u{4E00}, Tue = \u{5468}\u{4E8C}, Wed = \u{5468}\u{4E09}, Thu = \u{5468}\u{56DB}, Fri = \u{5468}\u{4E94}
    private static let zhTue = "\u{5468}\u{4E8C}"
    private static let zhWed = "\u{5468}\u{4E09}"
    private static let zhThu = "\u{5468}\u{56DB}"
    private static let zhFri = "\u{5468}\u{4E94}"

    @Test("Item 10: parsedDay and dayText resolve weekday-without-year to nearest matching year across year boundaries and Feb 29")
    func parsedDayAndDayTextAcrossYearsAndFeb29() {
        // 1. Today Dec 4, 2026 -> Dec 30 2025 (Tue), Dec 31 2025 (Wed), Jan 2 2026 (Fri).
        let zhDec2026 = TradingPhrases(localizer: Self.zh, today: TradeDate(year: 2026, month: 12, day: 4))
        let enDec2026 = TradingPhrases(localizer: Self.en, today: TradeDate(year: 2026, month: 12, day: 4))

        #expect(zhDec2026.parsedDay("Tue, Dec 30") == TradeDate(year: 2025, month: 12, day: 30))
        #expect(zhDec2026.dayText("Tue, Dec 30").contains(Self.zhTue), "Expected Tue (\(Self.zhTue)), got \(zhDec2026.dayText("Tue, Dec 30"))")
        #expect(!zhDec2026.dayText("Tue, Dec 30").contains(Self.zhWed))
        #expect(enDec2026.dayText("Tue, Dec 30") == "Tue, Dec 30")

        #expect(zhDec2026.parsedDay("Wed, Dec 31") == TradeDate(year: 2025, month: 12, day: 31))
        #expect(zhDec2026.dayText("Wed, Dec 31").contains(Self.zhWed), "Expected Wed (\(Self.zhWed)), got \(zhDec2026.dayText("Wed, Dec 31"))")
        #expect(!zhDec2026.dayText("Wed, Dec 31").contains(Self.zhThu))

        #expect(zhDec2026.parsedDay("Fri, Jan 2") == TradeDate(year: 2026, month: 1, day: 2))
        #expect(zhDec2026.dayText("Fri, Jan 2").contains(Self.zhFri), "Expected Fri (\(Self.zhFri)), got \(zhDec2026.dayText("Fri, Jan 2"))")

        // 2. Today Jan 4, 2027 -> Dec 30 2026 (Wed), Dec 31 2026 (Thu).
        let zhJan2027 = TradingPhrases(localizer: Self.zh, today: TradeDate(year: 2027, month: 1, day: 4))
        #expect(zhJan2027.parsedDay("Wed, Dec 30") == TradeDate(year: 2026, month: 12, day: 30))
        #expect(zhJan2027.dayText("Wed, Dec 30").contains(Self.zhWed), "Expected Wed, got \(zhJan2027.dayText("Wed, Dec 30"))")
        #expect(zhJan2027.parsedDay("Thu, Dec 31") == TradeDate(year: 2026, month: 12, day: 31))
        #expect(zhJan2027.dayText("Thu, Dec 31").contains(Self.zhThu), "Expected Thu, got \(zhJan2027.dayText("Thu, Dec 31"))")

        // 3. Feb 29 (2024-02-29 is Thursday, 2028-02-29 is Tuesday).
        #expect(zhDec2026.parsedDay("Thu, Feb 29") == TradeDate(year: 2024, month: 2, day: 29))
        #expect(zhDec2026.dayText("Thu, Feb 29").contains(Self.zhThu), "Expected Thu, got \(zhDec2026.dayText("Thu, Feb 29"))")
        #expect(zhDec2026.parsedDay("Tue, Feb 29") == TradeDate(year: 2028, month: 2, day: 29))
        #expect(zhDec2026.dayText("Tue, Feb 29").contains(Self.zhTue), "Expected Tue, got \(zhDec2026.dayText("Tue, Feb 29"))")

        // Invalid date / impossible weekday: stays as it stands, never returns a wrong day.
        #expect(zhDec2026.parsedDay("Mon, Feb 30") == nil)
        #expect(zhDec2026.dayText("Mon, Feb 30") == "Mon, Feb 30")
        #expect(zhDec2026.parsedDay("Foo, Dec 30") == nil)
        #expect(zhDec2026.dayText("Foo, Dec 30") == "Foo, Dec 30")
        #expect(zhDec2026.parsedDay("Wed, Dec 30, 2025") == nil)
        #expect(zhDec2026.dayText("Wed, Dec 30, 2025") == "Wed, Dec 30, 2025")
    }

    @Test("Item 10: Today Dec 28, 2026 with GTD order in Jan 2027 keeps Jan 2027 unchanged")
    func goodTillDateInNextYearUnchanged() throws {
        let dec28_2026 = TradeDate(year: 2026, month: 12, day: 28)
        let now = dec28_2026.easternDate(minuteOfDay: 630)
        let phrasesEN = TradingPhrases(localizer: Self.en, today: dec28_2026)
        let phrasesZH = TradingPhrases(localizer: Self.zh, today: dec28_2026)

        #expect(phrasesEN.parsedDay("Jan 15") == TradeDate(year: 2027, month: 1, day: 15))
        #expect(phrasesZH.parsedDay("Jan 15") == TradeDate(year: 2027, month: 1, day: 15))
        #expect(phrasesEN.parsedDay("20270115") == TradeDate(year: 2027, month: 1, day: 15))
        #expect(phrasesEN.parsedDay("Jan 15 2027") == TradeDate(year: 2027, month: 1, day: 15))

        // Verify OrderTicketViewModel goodTillDate resolution on Dec 28, 2026.
        let nvda = try Contract.stock("NVDA", conId: 1, name: "NVIDIA Corp")
        let quote = Quote(symbol: nvda.symbol, last: 184.35, bid: 184.35, ask: 184.36)
        var draft = OrderDraft.fresh(contract: nvda, side: .buy, menuType: .limit, quote: quote)
        draft.tif = .gtd
        draft.goodTillDate = "Jan 15"
        let env = OrderTicketEnvironment(
            contract: nvda,
            quote: quote,
            account: CanonicalMarket.accountFigures(),
            schedule: .usEquities,
            now: now,
            localizer: Self.zh
        )
        let ticket = OrderTicketViewModel(draft: draft, environment: env)
        #expect(ticket.goodTillDate == TradeDate(year: 2027, month: 1, day: 15))
        #expect(ticket.draft.goodTillDate == "20270115")
    }

    @Test("Item 10: KeelStore toolbarStatus passes TradeDate directly for replay of Dec 30 2025, Dec 31 2025, Jan 2 2026 in EN and ZH")
    @MainActor
    func toolbarStatusReplayDaysInBothLanguages() async throws {
        let cases: [(TradeDate, String, String)] = [
            (TradeDate(year: 2025, month: 12, day: 30), "Tue", Self.zhTue),
            (TradeDate(year: 2025, month: 12, day: 31), "Wed", Self.zhWed),
            (TradeDate(year: 2026, month: 1, day: 2), "Fri", Self.zhFri)
        ]
        for (targetDay, expectedEN, expectedZH) in cases {
            for (lang, expectedWeekday) in [(AppLanguageChoice.english, expectedEN), (.simplifiedChinese, expectedZH)] {
                let (store, root) = try await KeelStore.makeInMemoryTestStore(
                    initialSettings: KeelSettings(language: lang)
                )
                defer { try? FileManager.default.removeItem(at: root) }
                try await store.setLanguage(lang)
                let offset = targetDay.calendarDays(from: store.replayEngine.liveTradeDate)
                let entered = store.enterReplay(dayOffset: offset, relativeMinuteET: 850)
                #expect(entered)
                let sub = store.toolbarStatus.subtitleText
                #expect(
                    sub.contains(expectedWeekday),
                    "\(lang) \(targetDay.yyyymmdd): subtitle '\(sub)' expected '\(expectedWeekday)'"
                )
                if lang == .simplifiedChinese && targetDay == TradeDate(year: 2025, month: 12, day: 30) {
                    #expect(!sub.contains(Self.zhWed), "Dec 30 2025 must never say Wednesday in Chinese: \(sub)")
                }
            }
        }
    }
}
