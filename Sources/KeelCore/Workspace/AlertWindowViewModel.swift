import Foundation
import KeelDomain
import KeelStorage

// MARK: - What the Window Is Opened For

/// What the New Alert window is about when it opens. The text form travels as the argument of the `alertwin` sheet.
public enum AlertWindowRequest: Sendable, Hashable {
    case symbol(String)
    case position(id: String)
    case option(contractId: String)
    case account
    case edit(ruleId: String)

    /// Reads a sheet argument: a bare symbol (`"NVDA"`), or one of the forms that `argument` writes.
    public init(argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else {
            self = .symbol(argument)
            return
        }
        switch parts[0] {
        case "position": self = .position(id: parts[1])
        case "option": self = .option(contractId: parts[1])
        case "account": self = .account
        case "edit": self = .edit(ruleId: parts[1])
        default: self = .symbol(argument)
        }
    }

    public var argument: String {
        switch self {
        case .symbol(let symbol): return symbol
        case .position(let id): return "position:\(id)"
        case .option(let contractId): return "option:\(contractId)"
        case .account: return "account:"
        case .edit(let ruleId): return "edit:\(ruleId)"
        }
    }
}

// MARK: - Presentation Values

/// One entry of the subject pop-up: the stock, the position in it, an option position, or the account.
public enum AlertSubjectMenuEntry: Sendable, Hashable {
    case choice(request: AlertWindowRequest, title: String, isSelected: Bool)
    case header(String)
    case separator
}

/// One button of `Alert me when`.
public struct AlertKindButton: Sendable, Hashable, Identifiable {
    public let id: AlertKindId
    public let title: String
    public let isSelected: Bool
    /// Why the button is dimmed, or `nil` when it can be chosen.
    public let offReason: String?
    public let tooltip: String?

    public var isEnabled: Bool { offReason == nil }
}

/// One line of `Alert me when`: a group and its cells. Two buttons in one cell are drawn as a joined pair.
public struct AlertKindRow: Sendable, Hashable, Identifiable {
    public let id: AlertGroupId
    public let title: String
    public let cells: [[AlertKindButton]]
}

/// A number inside the sentence, typed or stepped in place.
public struct AlertNumberToken: Sendable, Hashable, Identifiable {
    public let id: AlertFieldKey
    public let text: String
    public let suffix: String
    public let isValid: Bool
    public let tooltip: String
}

/// A choice inside the sentence, such as `crosses above`.
public struct AlertPickerToken: Sendable, Hashable, Identifiable {
    public let id: AlertFieldKey
    public let selectedId: String
    public let selectedTitle: String
    public let options: [AlertPickerOption]
}

/// The pieces of the sentence, in the order of the user's language.
public enum AlertSentencePart: Sendable, Hashable {
    case text(String)
    case number(AlertNumberToken)
    case picker(AlertPickerToken)
}

/// One of the three Repeat buttons.
public struct AlertRepeatButton: Sendable, Hashable, Identifiable {
    public let id: AlertRepeatRule
    public let title: String
    /// `"2 times"`, or `nil` for a kind that cannot be counted.
    public let countText: String?
    public let isSelected: Bool
    /// What the rule does, in one sentence.
    public let hint: String
    /// The key that chooses it: `1`, `2` or `3`.
    public let keyDigit: Int
}

/// One entry of the Hours pop-up.
public struct AlertHoursOption: Sendable, Hashable {
    public let choice: AlertHoursChoice
    public let title: String
    public let subtitle: String
    public let isSelected: Bool
}

/// A label at a height of the chart, such as the alert's level or the last price.
public struct AlertPreviewTag: Sendable, Hashable {
    public let y: Double
    public let text: String
    public let accessibilityLabel: String
}

/// A dot on the preview chart: filled where the alert would have sounded, a ring where Repeat keeps it quiet.
public struct AlertPreviewDot: Sendable, Hashable {
    public let x: Double
    public let y: Double
    public let isFilled: Bool
    public let tooltip: String
}

/// The small pane under the chart for RSI, MACD and KDJ.
public struct AlertPreviewPane: Sendable, Hashable {
    public let title: String
    /// Unbroken stretches of each line, in the pane's own coordinates.
    public let lines: [[[ChartPoint]]]
    public let references: [AlertPreviewTag]
}

/// The left half of the window.
public struct AlertPreview: Sendable, Hashable {
    public let caption: String
    /// `"Last 5 trading days: 2 times"`, `"No count"`, or nothing while the history loads.
    public let countText: String
    public let dateRangeText: String
    public let soundedText: String
    public let soundsLegend: String
    public let quietLegend: String
    public let barsCaption: String
    /// Shown in place of the chart: the account has none, or its history is on the way.
    public let placeholder: String?
    /// The candles. The days under them are the frame's own time ticks.
    public let frame: ChartFrame?
    /// The labels of the price axis that neither the level's tag nor the last price covers.
    public let priceTicks: [PriceTick]
    public let level: AlertPreviewTag?
    public let lastPrice: AlertPreviewTag?
    public let zone: ChartPriceZone?
    /// Unbroken stretches of the moving average or of the Bollinger band.
    public let overlay: [[ChartPoint]]
    public let dots: [AlertPreviewDot]
    public let pane: AlertPreviewPane?
}

/// What a key did in the New Alert window.
public enum AlertWindowKeyOutcome: Sendable, Hashable {
    case ignored
    case handled
    /// The caller moves the keyboard focus to this field of the sentence, or to the note when it is `nil`.
    case focus(AlertFieldKey?)
    /// Return: the caller awaits `save()`.
    case save
}

// MARK: - Alert Words

/// Titles, hints and choices of the alert kinds in the user's language.
public struct AlertTexts: Sendable, Hashable {
    public let localizer: Localizer
    private let engine: EngineText

    public init(engine: EngineText) {
        self.localizer = engine.localizer
        self.engine = engine
    }

    public func groupTitle(_ group: AlertGroupId) -> String {
        localizer.string("alertwin.group.\(group.rawValue)")
    }

    /// Kinds that are abbreviations in every language.
    static let untranslatedKinds: Set<AlertKindId> = [
        .movingAverage, .exponentialMovingAverage, .rsi, .macd, .bollinger, .kdj
    ]

    /// `"Rises Above 190.00"`.
    public func kindTitle(
        _ kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext,
        catalog: AlertKindCatalog
    ) -> String {
        let english = catalog.buttonTitle(for: kind, parameters: parameters, context: context)
        guard !Self.untranslatedKinds.contains(kind) else { return english }
        let key = "alertwin.kind.\(kind.rawValue)"
        return engine.translated(english, from: [key, "\(key).plain"]) ?? english
    }

    public func kindTooltip(_ kind: AlertKindId) -> String? {
        let key = "alertwin.tip.\(kind.rawValue)"
        return localizer.hasKey(key) ? localizer.string(key) : nil
    }

    /// Why a kind is dimmed: no working stop, or no news subscription.
    public func offReason(_ kind: AlertKindId, context: AlertSubjectContext, catalog: AlertKindCatalog) -> String? {
        guard catalog.disabledReason(for: kind, context: context) != nil else { return nil }
        switch kind {
        case .nearMyStop:
            return localizer.slotted("alertwin.off.stop", ["sym": context.subject.underlyingSymbol ?? ""])
        case .stockCrossesBreakeven:
            return localizer.string("alertwin.off.breakeven")
        default:
            return localizer.string("alertwin.off.news")
        }
    }

    /// Why a kind has no count of the last five days.
    public func noCountReason(_ kind: AlertKindId) -> String {
        switch kind {
        case .bidRisesAbove, .askFallsBelow: return localizer.string("alertwin.nocount.trades")
        case .bidSizeAbove, .askSizeAbove: return localizer.string("alertwin.nocount.sizes")
        case .deltaBeyond: return localizer.string("alertwin.nocount.delta")
        case .impliedVolAbove, .impliedVolBelow, .optionPriceAbove, .optionPriceBelow:
            return localizer.string("alertwin.nocount.option")
        case .daysBeforeExpiry: return localizer.string("alertwin.nocount.expiry")
        case .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow:
            return localizer.string("alertwin.nocount.account")
        case .haltedOrResumed: return localizer.string("alertwin.nocount.halt")
        case .newHeadline: return localizer.string("alertwin.nocount.news")
        case .reminderAtTime: return localizer.string("alertwin.nocount.time")
        default: return localizer.string("alertwin.nocount.noBars")
        }
    }

    public func repeatTitle(_ rule: AlertRepeatRule) -> String {
        localizer.string("alerts.repeat.\(rule.rawValue)")
    }

    public func repeatHint(_ rule: AlertRepeatRule, quietMinutes: Int) -> String {
        switch rule {
        case .onlyOnce:
            return localizer.string("alerts.repeat.off.hint")
        case .onceADay:
            return localizer.formattedOnceADayRepeatHint(on: engine.today)
        case .everyTime where quietMinutes <= 0:
            return localizer.string("alerts.repeat.every.hint")
        case .everyTime:
            return localizer.counted(
                quietMinutes,
                one: "alerts.repeat.every.hintQuietOne",
                many: "alerts.repeat.every.hintQuiet"
            )
        }
    }

    public func hoursTitle(_ hours: AlertHoursChoice) -> String {
        guard case .custom(let sessions) = hours else {
            return localizer.string("alerts.hours.\(hours.id)")
        }
        let phrases = PhraseBook(localizer: localizer)
        return localizer.list(SessionKind.orderedTradingSessions.filter { sessions.contains($0) }.map { phrases.sessionName($0) })
    }

    public func hoursSubtitle(_ hours: AlertHoursChoice) -> String {
        localizer.formattedAlertHoursSubtitle(hours, on: engine.today)
    }

    /// The muted line under the sentence, such as `"now 184.35, 3.1% away"`.
    public func nowText(_ english: String) -> String {
        if !localizer.clock.isDefault, english.hasPrefix("the close follows the day\u{2019}s hours (") {
            return localizer.format(
                "time.alertwin.close",
                localizer.formattedTimeWithZone(easternCalendarDate: engine.today, minuteET: 13 * 60)
            )
        }
        return engine.translated(english, from: Self.nowKeys) ?? english
    }

    static let nowKeys: [String] = [
        "away", "inside", "usual", "atPrice", "belowHigh", "aboveLow", "now", "bid", "ask",
        "todayAtPrice", "sameMinutes", "average", "ema", "rsi", "band", "expires", "inDays", "expiresOne", "inOneDay", "mid", "isAbove", "isBelow", "already",
        "halted", "trading", "noProviders", "providers", "close"
    ].map { "alertwin.now.\($0)" }

    /// The pieces of the window's sentence with its fields in the order of the user's language.
    ///
    /// The catalog writes the English pieces. Its fixed words (the symbol, a price that is not typed) are read back
    /// with the English text of the kind, and the same text of the chosen language says where each field goes.
    func sentence(for kind: AlertKindId, tokens: [AlertSentenceToken]) -> [SlotTemplate.Piece] {
        let english: [SlotTemplate.Piece] = tokens.map { token in
            switch token {
            case .text(let text): return .literal(text)
            case .numberField(let key, _, _, _, _), .pickerField(let key, _, _, _): return .slot(key.rawValue)
            }
        }
        guard localizer.language != .english else { return english }

        let fieldMark = "\u{E000}"
        let line = english.map { piece in
            if case .literal(let text) = piece { return text }
            return fieldMark
        }.joined()
        for key in Self.sentenceKeys(for: kind) {
            guard let slots = EngineText.englishTemplate(key).slots(in: line) else { continue }
            return SlotTemplate(localizer.string(key)).pieces.map { piece in
                guard case .slot(let name) = piece, let value = slots[name], value != fieldMark else { return piece }
                return .literal(engine.withDays(ofContractsIn: value))
            }
        }
        return english
    }

    /// The window's own wording of a kind where it differs from the short sentence of a list row.
    static func sentenceKeys(for kind: AlertKindId) -> [String] {
        switch kind {
        case .backToMyCost:
            return ["alertwin.say.cost.falls", "alertwin.say.cost.rises"]
        case .reminderAtTime:
            return ["alertwin.say.time.about", "alertwin.say.time"]
        default:
            let own = "alertwin.say.\(kind.rawValue)"
            return [Localizer.english.hasKey(own) ? own : "alerts.text.\(kind.rawValue)"]
        }
    }

    public func word(_ english: String) -> String {
        if english == "at 3:30 PM ET" {
            return localizer.formattedReminderAt1530(on: engine.today)
        }
        guard localizer.language != .english, let key = EngineText.wordKey(forEnglish: english) else { return english }
        return localizer.string(key)
    }
}

// MARK: - New Alert Window

/// State and presentation of the New Alert and Edit Alert window, 1180 × 636 (`ALERTS2.md`, `alertwin.js`).
///
/// The window asks one question, `Alert me when`, answers it with one sentence whose numbers are edited in place, and
/// shows on the left when that alert would have sounded on the last five trading days.
@MainActor
public final class AlertWindowViewModel {
    public static let width: Double = 1_180
    public static let height: Double = 636
    static let chartBox = ChartBox(width: 484, height: 348)
    static let paneBox = ChartBox(width: 484, height: 74)
    static let axisWidth: Double = 60
    static let tagHeight: Double = 16

    public let store: KeelStore
    /// The alert being edited, or `nil` for a new one.
    public let editedRuleId: String?

    public private(set) var subject: AlertSubject
    public private(set) var kind: AlertKindId
    public private(set) var repeatRule: AlertRepeatRule
    public private(set) var hours: AlertHoursChoice
    public private(set) var note: String
    public private(set) var isLoadingHistory = true

    /// The field of the sentence that has the keyboard focus. The view keeps it current.
    public var focusedField: AlertFieldKey?

    public var onChange: (@MainActor () -> Void)?

    /// Choice id for the 5th `At a Time` picker option (`at…` -> custom typed time, stored as `.choice("tHHMM")`, `A162`).
    public static let customReminderOptionId = "custom"

    /// Whether `.reminderAtTime` is showing the typed custom time field (`at` + field + stepper + zone).
    /// Stays `true` even when 3:30 PM New York time (`t1530`) is typed or stepped through (`brief.md` §5).
    public private(set) var isCustomReminderMode = false

    private let catalog: AlertKindCatalog
    /// Typed or stepped values, remembered for each kind while the window is open.
    private var values: [AlertKindId: AlertParameterValues] = [:]
    /// Text as typed in a field of the current kind, kept while it cannot be read as a number.
    private var typedText: [AlertFieldKey: String] = [:]
    /// Prices at opening: the suggested numbers stay put while the market moves.
    private var openingContext: AlertSubjectContext
    private var history = AlertHistory()
    private var historyRefusal: BrokerError?
    /// The candles are on their way, or IBKR gives the login none for now (`A218`): nothing is said yet about what they would show.
    private var isWaitingForHistory: Bool { isLoadingHistory || historyRefusal.map(MarketHub.isTakenElsewhere) ?? false }
    /// The connection was down when the bars were asked for: they come once it is back.
    private var isHistoryOffline = false
    private var historyWaiters: [CheckedContinuation<Void, Never>] = []
    private var observerId: UUID?
    private var isClosed = false
    private var newsProviderNames: [String] = []
    private let openedAt: Date
    private var datasets: [AlertHoursChoice: AlertPreviewDataset] = [:]
    /// Suggested numbers of each kind at the opening prices.
    private var suggestions: [AlertKindId: AlertParameterValues] = [:]
    private var cachedResult: (key: PreviewKey, result: AlertPreviewResult)?

    private struct AlertHistory {
        var symbol: String?
        var daily: [Bar] = []
        var fiveMinute: [Bar] = []
        var oneMinute: [Bar] = []
    }

    private struct PreviewKey: Equatable {
        let condition: AlertCondition
        let repeatRule: AlertRepeatRule
        let hours: AlertHoursChoice
        let subject: AlertSubject
        let historySymbol: String?
    }

    // MARK: Opening

    /// Opens the window for `request`, or returns `nil` when the subject cannot carry an alert (an index) or is gone.
    public init?(request: AlertWindowRequest, store: KeelStore, catalog: AlertKindCatalog = .shared) {
        self.store = store
        self.catalog = catalog
        openedAt = store.clock.now
        let configuration = store.settings.alertConfiguration

        if case .edit(let ruleId) = request {
            guard let rule = store.alertEngineState.rules.first(where: { $0.id == ruleId }) else { return nil }
            editedRuleId = ruleId
            subject = store.currentAlertSubject(for: rule.subject)
            kind = rule.condition.kind
            repeatRule = rule.repeatRule
            hours = rule.hours
            note = rule.note
            values[rule.condition.kind] = rule.condition.parameters
            if rule.condition.kind == .reminderAtTime {
                let spec = AlertReminderSpec.parse(rule.condition.parameters.choice(for: .value))
                if case .atMinuteET(let minute) = spec, minute != 930 {
                    isCustomReminderMode = true
                }
            }
        } else {
            guard let resolved = Self.subject(for: request, store: store) else { return nil }
            editedRuleId = nil
            subject = resolved
            kind = catalog.defaultKind(for: resolved)
            repeatRule = configuration.defaultRepeatRule
            hours = configuration.defaultHours
            note = ""
        }
        openingContext = AlertSubjectContext(
            subject: subject, currentTradeDate: SessionSchedule.usEquities.tradeDate(at: store.clock.now)
        )
        openingContext = makeContext()
    }

    private static func subject(for request: AlertWindowRequest, store: KeelStore) -> AlertSubject? {
        let allowIndex = store.settings.alertConfiguration.allowIndexAlerts
        switch request {
        case .symbol(let symbol):
            guard let contract = store.equityOrIndexContract(forSymbol: symbol) else { return nil }
            return try? AlertSubject.forContract(contract, allowIndex: allowIndex)
        case .position(let id):
            return store.livePositions.first { $0.id == id || ($0.contract.kind != .option && $0.contract.symbol == id) }
                .map(AlertSubject.forPosition)
        case .option(let contractId):
            if let held = store.livePositions.first(where: { $0.contract.id == contractId }) {
                return .forPosition(held)
            }
            guard let contract = store.contractsById[contractId], contract.kind == .option else { return nil }
            return .option(contract: contract, position: nil)
        case .account:
            return .account
        case .edit:
            return nil
        }
    }

    /// The series of the preview: five trading days shown and five before them for the indicators.
    private struct HistoryKeys {
        let daily: MarketBarSeriesKey
        let fiveMinute: MarketBarSeriesKey
        let oneMinute: MarketBarSeriesKey

        static let dailyCount = 120
        static let tradeDates = 10
        /// Five-minute bars of ten trade dates, nights included.
        static let fiveMinuteCount = tradeDates * 288
        static let oneMinuteCount = 1_440

        init(contract: Contract) {
            daily = MarketBarSeriesKey(contract: contract, interval: .day1)
            fiveMinute = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true)
            oneMinute = MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true)
        }

        var all: [MarketBarSeriesKey] { [daily, fiveMinute, oneMinute] }

        var needs: Set<MarketNeed> {
            [
                .bars(daily, count: Self.dailyCount),
                .bars(fiveMinute, count: Self.fiveMinuteCount),
                .bars(oneMinute, count: Self.oneMinuteCount),
                .newsProviders
            ]
        }
    }

    private var historyKeys: HistoryKeys? {
        subject.underlyingSymbol.flatMap(store.equityOrIndexContract(forSymbol:)).map(HistoryKeys.init)
    }

    /// Asks the hub for the bars of the preview and returns when they are there, or when IB refused them.
    public func loadHistory() async {
        guard !isClosed else { return }
        if observerId == nil {
            observerId = store.addObserver { [weak self] in
                self?.adoptFirstPrice()
                self?.adoptHistory()
            }
        }
        guard let keys = historyKeys else {
            store.market.setNeeds([.newsProviders], for: .alertWindow)
            finishLoading(AlertHistory())
            return
        }
        store.market.setNeeds(keys.needs, for: .alertWindow)
        if history.symbol != subject.underlyingSymbol {
            isLoadingHistory = true
            isHistoryOffline = false
            historyRefusal = nil
            onChange?()
            adoptHistory()
            if isLoadingHistory {
                await withCheckedContinuation { historyWaiters.append($0) }
            }
        } else {
            finishLoading(history)
        }
    }

    /// The window is gone: its series are given back.
    public func close() {
        isClosed = true
        observerId.map(store.removeObserver)
        observerId = nil
        store.market.release(.alertWindow)
        endWaiting()
    }

    private func endWaiting() {
        let waiting = historyWaiters
        historyWaiters = []
        waiting.forEach { $0.resume() }
    }

    /// Takes the bars over once, as soon as all three series are answered: the suggested numbers stay put afterwards.
    private func adoptHistory() {
        let names = store.market.newsProviders().value?.map(\.name) ?? newsProviderNames
        if names != newsProviderNames {
            newsProviderNames = names
            if !isLoadingHistory { resetOpeningPrices() }
        }
        guard isLoadingHistory || isHistoryOffline, let keys = historyKeys, let symbol = subject.underlyingSymbol else { return }
        let answers = keys.all.map { store.market.bars($0) }
        // Neither is the last word: without a connection, or while IBKR gives the login no history (`A218`).
        let isOffline = answers.contains { $0.error.map { $0 == .notConnected || MarketHub.isTakenElsewhere($0) } ?? false }
        if isHistoryOffline {
            guard !isOffline else { return }
            isHistoryOffline = false
            isLoadingHistory = true
            onChange?()
        }
        // A chart may have left a few bars of the same series: they do not count as the answer.
        guard answers.allSatisfy({ $0.value != nil || $0.error != nil }), !keys.all.contains(where: store.market.isFetchingBars) else {
            return
        }
        historyRefusal = answers[1].error
        isHistoryOffline = isOffline
        let schedule = store.chartSchedule(forSymbol: symbol)
        let fiveMinute = answers[1].value ?? []
        var dates: [TradeDate] = []
        var first = fiveMinute.endIndex
        for index in fiveMinute.indices.reversed() {
            let date = schedule.tradeDate(at: fiveMinute[index].timestamp)
            if dates.last != date {
                guard dates.count < HistoryKeys.tradeDates else { break }
                dates.append(date)
            }
            first = index
        }
        let minutes = answers[2].value ?? []
        let today = minutes.last.map { schedule.tradeDate(at: $0.timestamp) }
        finishLoading(AlertHistory(
            symbol: symbol,
            daily: answers[0].value ?? [],
            fiveMinute: Array(fiveMinute[first...]),
            oneMinute: minutes.filter { schedule.tradeDate(at: $0.timestamp) == today }
        ))
    }

    /// A window that opened before the first quote suggests its numbers as soon as the quote is there, once.
    private func adoptFirstPrice() {
        let isStockMissing = openingContext.quote?.last == nil && liveQuote?.last != nil
        let isAccountMissing = openingContext.account == nil && store.liveAccount != nil
        guard isStockMissing || isAccountMissing else { return }
        resetOpeningPrices()
        onChange?()
    }

    private func finishLoading(_ loaded: AlertHistory) {
        history = loaded
        isLoadingHistory = false
        resetOpeningPrices()
        endWaiting()
        onChange?()
    }

    private func resetOpeningPrices() {
        datasets.removeAll()
        suggestions.removeAll()
        cachedResult = nil
        openingContext = makeContext()
    }

    private func makeContext() -> AlertSubjectContext {
        let symbol = subject.underlyingSymbol
        let position = subject.position ?? store.livePositions.first {
            $0.contract.kind != .option && $0.contract.symbol == symbol
        }
        var optionQuote: Quote?
        var stockPosition = position
        if case .option(let contract, let held) = subject {
            optionQuote = store.liveQuote(for: contract)
            stockPosition = held
        }
        return AlertSubjectContext(
            subject: subject,
            quote: liveQuote,
            optionQuote: optionQuote,
            position: stockPosition,
            workingStopPrice: symbol.flatMap { store.workingStopPrice(forSymbol: $0, position: position) },
            account: store.accountOfThisMoment,
            dailyBars: history.daily,
            fiveMinuteBars: history.fiveMinute,
            oneMinuteBars: history.oneMinute,
            optionDaysToExpiry: subject.contract?.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }.map {
                OptionExpiryTime.daysLeft(until: $0, at: store.clock.now)
            },
            newsProviders: newsProviderNames,
            currentTradeDate: (symbol.map(store.chartSchedule(forSymbol:)) ?? store.marketSchedule).tradeDate(at: store.clock.now),
            schedule: symbol.map(store.chartSchedule(forSymbol:)) ?? store.marketSchedule
        )
    }

    // MARK: Words

    private var localizer: Localizer { store.localizer }
    private var texts: AlertTexts { AlertTexts(engine: store.engineText) }

    public var title: String { localizer.string(editedRuleId == nil ? "alertwin.title.new" : "alertwin.title.edit") }
    public var saveTitle: String { localizer.string(editedRuleId == nil ? "alertwin.add" : "alertwin.save") }
    /// What Return does, or why the button is dimmed.
    public var saveTooltip: String { invalidText ?? localizer.slotted("alertwin.add.tip", ["alert": sentenceText]) }
    public var cancelTitle: String { localizer.string("alertwin.cancel") }
    public var cancelTooltip: String { localizer.string("alertwin.cancel.tip") }
    public var questionTitle: String { localizer.string("alertwin.question") }
    public var keyHint: String { localizer.string("alertwin.keys") }
    public var repeatCaption: String { localizer.string("alertwin.repeat") }
    public var hoursCaption: String { localizer.string("alertwin.hours") }
    public var noteCaption: String { localizer.string("alertwin.note") }
    public var notePlaceholder: String { localizer.string("alertwin.note.placeholder") }
    public var footer: String { localizer.string("alertwin.footer") }
    public var subjectTooltip: String { localizer.string("alertwin.subject.tip") }

    /// The subject pop-up's own title.
    public var subjectTitle: String {
        switch subject {
        case .symbol(let contract): return contract.symbol
        case .stockPosition(let position): return localizer.slotted("alertwin.subject.position", ["sym": position.contract.symbol])
        case .option(let contract, _): return store.engineText.contractLabel(contract)
        case .account: return localizer.string("alertwin.subject.account")
        }
    }

    /// The company, or the account's own figures.
    public var subjectDetail: String {
        guard subject.category == .account else {
            return subject.underlyingSymbol.flatMap { store.equityOrIndexContract(forSymbol: $0)?.name } ?? ""
        }
        guard let account = store.accountOfThisMoment else { return "" }
        return localizer.slotted("alertwin.subject.accountDetail", [
            "v": AlertKindCatalog.formatUSD(account.netLiquidation, signed: false),
            "p": account.missing.contains(.dayPnL) ? KeelFormat.emDash : AlertKindCatalog.formatUSD(account.dayPnL, signed: true)
        ])
    }

    /// Last price of the stock or of the contract, live, with its change today.
    public var lastPriceText: String? {
        // An option that has not traded today has a midpoint, and it is what these alerts look at.
        (shownQuote?.last ?? (isOption ? shownQuote?.midpoint : shownQuote?.previousClose)).map { subject.priceText($0) }
            ?? (!isOption && priceNow.isMissing ? KeelFormat.emDash : nil)
    }

    /// `As of …` behind an old price (`A211`).
    public var priceAgeText: String? { store.asOfOldPrice(shownQuote) }

    private var priceNow: PriceOfNow {
        guard let contract = subject.underlyingSymbol.flatMap({ store.equityOrIndexContract(forSymbol: $0) }) else { return .awaited }
        return store.priceOfNow(of: contract, quote: liveQuote, shownSince: openedAt)
    }

    public var changeText: String? {
        guard let quote = shownQuote else { return nil }
        if !isOption, let close = store.localizer.closeInPlaceOfChange(quote) { return close }
        guard let change = shownChange, let close = quote.previousClose, close > 0 else { return nil }
        let percent = change / close * 100
        return "\(KeelFormat.priceChange(change, of: quote.last ?? quote.midpoint, isOption: isOption)) (\(KeelFormat.percent(percent)))"
    }

    /// An option without a trade today stands at its midpoint, and changes with it.
    private var shownChange: Double? {
        guard let quote = shownQuote else { return nil }
        return quote.change ?? (isOption ? quote.midpoint.flatMap { price in quote.previousClose.map { price - $0 } } : nil)
    }

    /// `nil`: there is nothing to compare the price with, or it has not moved.
    public var isRising: Bool? {
        switch SemanticValueTone.forSignedNumber(liveQuote?.change, decimals: 4) {
        case .positive: true
        case .negative: false
        default: nil
        }
    }

    public var changeTone: SemanticValueTone { .forSignedNumber(shownChange) }

    private var isOption: Bool { subject.category == .option }

    /// Of the option where the subject is one: the price of the stock would stand under its name (`A103`).
    private var shownQuote: Quote? {
        guard isOption else { return liveQuote }
        return subject.contract.flatMap { store.liveQuote(for: $0) }
    }

    private var liveQuote: Quote? { quoteAsSent?.withoutUnusablePrice }

    private var quoteAsSent: Quote? {
        subject.underlyingSymbol.flatMap { store.equityOrIndexContract(forSymbol: $0) }.flatMap { store.liveQuote(for: $0) }
    }

    // MARK: Subject

    /// The stock, the position in it, the option positions, and the account.
    public var subjectMenu: [AlertSubjectMenuEntry] {
        var entries: [AlertSubjectMenuEntry] = []
        func choice(_ request: AlertWindowRequest, _ title: String, _ isSelected: Bool) {
            entries.append(.choice(request: request, title: title, isSelected: isSelected))
        }
        let symbol = subject.underlyingSymbol ?? store.effectiveTradeSymbol
        choice(.symbol(symbol), symbol, subject.category == .symbol)
        if let held = store.livePositions.first(where: { $0.contract.kind != .option && $0.contract.symbol == symbol }) {
            choice(
                .position(id: held.id),
                localizer.slotted("alertwin.subject.position", ["sym": symbol]),
                subject.category == .stockPosition
            )
        }
        let options = store.livePositions.filter { $0.contract.kind == .option }
        if !options.isEmpty {
            entries.append(.separator)
            entries.append(.header(localizer.string("alertwin.subject.options")))
            for position in options {
                choice(
                    .option(contractId: position.contract.id),
                    store.engineText.contractLabel(position.contract),
                    subject.category == .option && subject.contract?.id == position.contract.id
                )
            }
        }
        entries.append(.separator)
        choice(.account, localizer.string("alertwin.subject.account"), subject.category == .account)
        return entries
    }

    /// Another subject starts with its own first kind and its own suggested numbers. Repeat, Hours and Note stay.
    public func chooseSubject(_ request: AlertWindowRequest) async {
        let act = LoggedAct(store.log, "choose-alert-subject", ["of": request.argument]); defer { act.end() }
        guard let next = Self.subject(for: request, store: store), next != subject else { act.no("it is not another one"); return }
        subject = next
        kind = catalog.defaultKind(for: next)
        values.removeAll()
        typedText.removeAll()
        isCustomReminderMode = false
        focusedField = nil
        if history.symbol != next.underlyingSymbol {
            history = AlertHistory()
        }
        resetOpeningPrices()
        onChange?()
        await loadHistory()
    }

    // MARK: Kinds

    /// `Alert me when`: the groups of this subject with their buttons.
    public var kindRows: [AlertKindRow] {
        let live = makeContext()
        return catalog.grid(for: subject).map { group in
            AlertKindRow(
                id: group.group,
                title: texts.groupTitle(group.group),
                cells: group.cells.map { cell in cell.items.map { button(for: $0.id, live: live) } }
            )
        }
    }

    /// Why a kind is dimmed. While Keel does not know the orders it does not say that there is no stop (`A107`).
    private func offReason(_ id: AlertKindId, _ context: AlertSubjectContext) -> String? {
        guard let reason = texts.offReason(id, context: context, catalog: catalog) else { return nil }
        return id == .nearMyStop ? store.ordersNotKnownText ?? reason : reason
    }

    private func button(for id: AlertKindId, live: AlertSubjectContext) -> AlertKindButton {
        let reason = offReason(id, live)
        return AlertKindButton(
            id: id,
            title: texts.kindTitle(id, parameters: readableParameters(for: id), context: openingContext, catalog: catalog),
            isSelected: id == kind,
            offReason: reason,
            tooltip: reason ?? texts.kindTooltip(id)
        )
    }

    /// Chooses a kind. A dimmed one stays as it is.
    @discardableResult
    public func chooseKind(_ id: AlertKindId) -> Bool {
        let act = LoggedAct(store.log, "choose-alert-kind", ["condition": id.rawValue]); defer { act.end() }
        guard catalog.specs(for: subject).contains(where: { $0.id == id }),
              catalog.disabledReason(for: id, context: makeContext()) == nil else {
            return act.no("it is dimmed")
        }
        if id != kind {
            kind = id
            typedText.removeAll()
            focusedField = nil
            if id == .reminderAtTime {
                let spec = AlertReminderSpec.parse(values[.reminderAtTime]?.choice(for: .value))
                if case .atMinuteET(let minute) = spec, minute != 930 {
                    isCustomReminderMode = true
                }
            }
            onChange?()
        }
        return true
    }

    private func moveKind(by step: Int) {
        let kinds = catalog.grid(for: subject).flatMap { $0.cells.flatMap(\.items) }.map(\.id)
        walk(kinds, from: kinds.firstIndex(of: kind) ?? 0, step: step)
    }

    private func moveGroup(by step: Int) {
        let groups = catalog.grid(for: subject).map { $0.cells.flatMap(\.items).map(\.id) }
        guard let row = groups.firstIndex(where: { $0.contains(kind) }),
              let column = groups[row].firstIndex(of: kind),
              groups.indices.contains(row + step) else {
            return
        }
        let target = groups[row + step]
        let start = min(column, target.count - 1)
        guard !chooseKind(target[start]) else { return }
        // The kind at this place is dimmed: take the nearest one of the group.
        _ = target.indices.sorted { abs($0 - start) < abs($1 - start) }.first { chooseKind(target[$0]) }
    }

    /// Steps along the buttons and passes over a dimmed one.
    private func walk(_ kinds: [AlertKindId], from start: Int, step: Int) {
        var index = start + step
        while kinds.indices.contains(index) {
            if chooseKind(kinds[index]) { return }
            index += step
        }
    }

    // MARK: Sentence

    private func parameters(for id: AlertKindId) -> AlertParameterValues {
        let suggested: AlertParameterValues
        if let known = suggestions[id] {
            suggested = known
        } else {
            suggested = catalog.defaultParameters(for: id, context: openingContext)
            suggestions[id] = suggested
        }
        return suggested.merging(values[id] ?? [:])
    }

    /// Without the numbers whose fields hold something else by now: a button does not go on saying the last good one.
    private func readableParameters(for id: AlertKindId) -> AlertParameterValues {
        var readable = parameters(for: id)
        guard id == kind else { return readable }
        let fields = catalog.spec(for: id).fields
        for (key, text) in typedText where fields[key]?.parseNumber(text) == nil {
            readable[key] = nil
        }
        return readable
    }

    private var tokens: [AlertSentenceToken] {
        catalog.sentenceTokens(for: kind, parameters: parameters(for: kind), context: makeContext())
    }

    /// The sentence with its fields, in the order of the user's language.
    public var sentence: [AlertSentencePart] {
        let tokens = tokens
        var fields: [String: [AlertSentencePart]] = [:]
        for token in tokens {
            switch token {
            case .text:
                continue
            case .numberField(let key, let value, let formatted, let suffix, let spec):
                fields[key.rawValue] = [.number(numberToken(key, value: value, formatted: formatted, suffix: suffix, spec: spec))]
            case .pickerField(let key, let selectedId, let selectedLabel, let options):
                if kind == .reminderAtTime && key == .value {
                    var pickerOptions = options.map { AlertPickerOption(id: $0.id, label: texts.word($0.label)) }
                    pickerOptions.append(AlertPickerOption(id: Self.customReminderOptionId, label: localizer.string("alerts.word.atEllipsis")))
                    if isCustomReminderMode {
                        let picker = AlertPickerToken(
                            id: key,
                            selectedId: Self.customReminderOptionId,
                            selectedTitle: localizer.string("alerts.word.at"),
                            options: pickerOptions
                        )
                        fields[key.rawValue] = [.picker(picker), .number(customReminderTimeToken())]
                    } else {
                        let spec = AlertReminderSpec.parse(parameters(for: .reminderAtTime).choice(for: .value))
                        let title = spec.isUnknown ? localizer.string("alerts.word.unreadable") : texts.word(selectedLabel)
                        fields[key.rawValue] = [.picker(AlertPickerToken(
                            id: key,
                            selectedId: selectedId,
                            selectedTitle: title,
                            options: pickerOptions
                        ))]
                    }
                } else {
                    fields[key.rawValue] = [.picker(AlertPickerToken(
                        id: key,
                        selectedId: selectedId,
                        selectedTitle: texts.word(selectedLabel),
                        options: options.map { AlertPickerOption(id: $0.id, label: texts.word($0.label)) }
                    ))]
                }
            }
        }
        return texts.sentence(for: kind, tokens: tokens).flatMap { piece -> [AlertSentencePart] in
            switch piece {
            case .literal(let text): return [.text(text)]
            case .slot(let name): return fields[name] ?? []
            }
        }
    }

    /// Eastern minute-of-day currently held for a custom `At a Time` reminder (starts at 3:30 PM NY).
    private var customReminderMinuteET: Int {
        AlertReminderSpec.parse(parameters(for: .reminderAtTime).choice(for: .value)).customMinuteET ?? 930
    }

    private func customReminderTimeToken() -> AlertNumberToken {
        let loc = localizer
        let shownClock = loc.clock
        let schedule = makeContext().schedule
        let minuteET = customReminderMinuteET
        let nextDue = AlertReminderSpec.atMinuteET(minuteET).nextDue(after: store.clock.now, schedule: schedule)
        let dueDate = nextDue?.due ?? SessionSchedule.usEquities.tradeDate(at: store.clock.now).easternDate(minuteOfDay: minuteET)
        let localWall = shownClock.wallTime(of: dueDate)
        let formattedTime = shownClock.time(minute: localWall.minuteOfDay)
        let suffix: String
        if shownClock.isNewYork {
            suffix = " \(loc.clockZoneName)"
        } else {
            let nyDate = EasternWallTime(date: dueDate).calendarDate
            if localWall.date != nyDate {
                suffix = " \(loc.shortWeekday(localWall.date.weekday)) \(loc.clockZoneName)"
            } else {
                suffix = " \(loc.clockZoneName)"
            }
        }
        let typed = typedText[.value]
        let isValid: Bool
        if let typed {
            isValid = TypedTime.parseMinute(typed, clock: shownClock) != nil
        } else {
            isValid = true
        }
        let invalidMessage = loc.string(shownClock.is24Hour ? "time.ticket.more.goodAfterBad24" : "ticket.more.goodAfterBad")
        return AlertNumberToken(
            id: .value,
            text: typed ?? formattedTime,
            suffix: suffix,
            isValid: isValid,
            tooltip: isValid ? loc.string("alertwin.step.tip") : invalidMessage
        )
    }

    private func numberToken(
        _ key: AlertFieldKey,
        value: Double,
        formatted: String,
        suffix: String,
        spec: AlertFieldSpec
    ) -> AlertNumberToken {
        let typed = typedText[key]
        // Without a price of the broker there is nothing to suggest: the field waits for a number.
        let hasNumber = parameters(for: kind).number(for: key) != nil
        let isValid = typed.map { spec.parseNumber($0) != nil } ?? hasNumber
        return AlertNumberToken(
            id: key,
            text: typed ?? (hasNumber ? formatted : ""),
            suffix: suffix == " days" ? localizer.string(value == 1 ? "alertwin.suffix.day" : "alertwin.suffix.days") : suffix,
            isValid: isValid,
            tooltip: isValid ? localizer.string("alertwin.step.tip") : invalidTip(spec)
        )
    }

    private func invalidTip(_ spec: AlertFieldSpec) -> String {
        guard case .number(_, _, let minimum, let maximum, _, _, _, _) = spec else { return "" }
        switch (minimum, maximum) {
        case (let low?, let high?):
            return localizer.slotted("alertwin.invalid.between", ["lo": spec.formatNumber(low), "hi": spec.formatNumber(high)])
        case (let low?, nil):
            return localizer.slotted("alertwin.invalid.from", ["lo": spec.formatNumber(low)])
        default:
            return localizer.string("alertwin.invalid.number")
        }
    }

    /// The sentence as one line, for the button's help tag and for accessibility.
    public var sentenceText: String {
        sentence.map { part in
            switch part {
            case .text(let text): return text
            case .number(let field): return (field.text.isEmpty ? KeelFormat.emDash : field.text) + field.suffix
            case .picker(let field): return field.selectedTitle
            }
        }.joined()
    }

    /// Why the alert cannot be added: what the first field that cannot be read takes. `nil` while every field is good.
    public var invalidText: String? {
        if kind == .reminderAtTime && !isCustomReminderMode,
           AlertReminderSpec.parse(parameters(for: .reminderAtTime).choice(for: .value)).isUnknown {
            return localizer.string("alerts.status.unreadable")
        }
        return sentence.lazy.compactMap { part in
            if case .number(let field) = part, !field.isValid { return field.tooltip }
            return nil
        }.first ?? unknownBreakevenText
    }

    /// A breakeven without a premium is no price to watch.
    private var unknownBreakevenText: String? {
        guard kind == .stockCrossesBreakeven, makeContext().optionBreakevenPrice == nil else { return nil }
        return localizer.string("alertwin.off.breakeven")
    }

    /// What stands in the place of the line about the market: a field that cannot be read, or that the alert could not be written.
    public var problemText: String? { invalidText ?? (hasSaveFailed ? localizer.string("alertwin.notSaved") : nil) }

    /// Names the sentence: another kind or another subject has other fields, also where they are called the same.
    public var sentenceId: [String] {
        [kind.rawValue, subject.category.rawValue, subject.contract?.id ?? ""]
    }

    /// The muted line under the sentence: where the market stands now, or that the condition is true already and what it waits for.
    public var nowText: String {
        if kind == .reminderAtTime && isCustomReminderMode {
            let schedule = makeContext().schedule
            let spec = AlertReminderSpec.atMinuteET(customReminderMinuteET)
            if let next = spec.nextDue(after: store.clock.now, schedule: schedule) {
                if !localizer.clock.isNewYork {
                    return localizer.formattedNewYorkReference(for: next.due)
                }
                let days = WorkspaceDayNames(language: localizer.language)
                let nyCal = EasternWallTime(date: next.due).calendarDate
                if nyCal == next.tradeDate {
                    return localizer.format("alertwin.now.tradeDate", days.weekdayAndDate(next.tradeDate))
                }
                return localizer.format(
                    "alertwin.now.eveningTradeDate",
                    days.weekdayAndDate(nyCal),
                    days.weekdayAndDate(next.tradeDate)
                )
            }
            return ""
        }
        return texts.nowText(alreadyTrueText ?? catalog.nowText(for: kind, parameters: parameters(for: kind), context: makeContext()))
    }

    private var alreadyTrueText: String? {
        // Of a last price that is none nothing is true already: a price of zero is no fall of a hundred percent (`A211`).
        guard invalidText == nil, quoteAsSent?.last == nil || quoteAsSent?.usableLast != nil else { return nil }
        let context = makeContext()
        return store.alreadyTrueText(
            subject: subject, condition: catalog.makeDefaultCondition(for: kind, overrides: parameters(for: kind), context: context), hours: hours,
            context: context
        )
    }

    /// Fields of the current sentence in reading order.
    public var fieldKeys: [AlertFieldKey] {
        sentence.compactMap { part in
            if case .number(let field) = part { return field.id }
            return nil
        }
    }

    /// Takes what is typed in a field. A number that can be read counts at once; anything else stays in the field, marked.
    public func typeText(_ text: String, in key: AlertFieldKey) {
        if kind == .reminderAtTime && isCustomReminderMode && key == .value {
            typedText[key] = text
            if let localMinute = TypedTime.parseMinute(text, clock: localizer.clock) {
                let nyMinute = TypedTime.easternMinuteOfDay(
                    forLocalReminderMinute: localMinute,
                    in: localizer.clock,
                    now: store.clock.now,
                    schedule: makeContext().schedule
                )
                values[.reminderAtTime, default: [:]][.value] = .choice(AlertReminderSpec.choiceValue(forMinuteET: nyMinute))
            }
            onChange?()
            return
        }
        guard let spec = catalog.spec(for: kind).fields[key] else { return }
        typedText[key] = text
        if let number = spec.parseNumber(text) {
            values[kind, default: [:]][key] = .number(number)
        }
        onChange?()
    }

    /// Leaves a field: a readable number is written in the usual form, an unreadable one stays marked.
    public func endEditing(_ key: AlertFieldKey) {
        if kind == .reminderAtTime && isCustomReminderMode && key == .value {
            guard let typed = typedText[key], TypedTime.parseMinute(typed, clock: localizer.clock) != nil else { return }
            typedText[key] = nil
            onChange?()
            return
        }
        guard let typed = typedText[key], let spec = catalog.spec(for: kind).fields[key], spec.parseNumber(typed) != nil else {
            return
        }
        typedText[key] = nil
        onChange?()
    }

    /// Up and Down in a field, or its two arrows. Shift takes ten steps.
    public func stepValue(_ key: AlertFieldKey, direction: Int, tenSteps: Bool = false) {
        let act = LoggedAct(store.log, "step-alert-value", ["field": key.rawValue, "direction": direction, "tenSteps": tenSteps]); defer { act.end() }
        if kind == .reminderAtTime && isCustomReminderMode && key == .value {
            let shownClock = localizer.clock
            let schedule = makeContext().schedule
            let currentLocal: Int
            if let typed = typedText[key], let parsed = TypedTime.parseMinute(typed, clock: shownClock) {
                currentLocal = parsed
            } else {
                let minuteET = customReminderMinuteET
                let due = AlertReminderSpec.atMinuteET(minuteET).nextDue(after: store.clock.now, schedule: schedule)?.due
                    ?? SessionSchedule.usEquities.tradeDate(at: store.clock.now).easternDate(minuteOfDay: minuteET)
                currentLocal = shownClock.wallTime(of: due).minuteOfDay
            }
            let nextLocal = TypedTime.steppedMinute(from: currentLocal, direction: direction, step: 15)
            let nextNY = TypedTime.easternMinuteOfDay(
                forLocalReminderMinute: nextLocal,
                in: shownClock,
                now: store.clock.now,
                schedule: schedule
            )
            typedText[key] = nil
            values[.reminderAtTime, default: [:]][.value] = .choice(AlertReminderSpec.choiceValue(forMinuteET: nextNY))
            onChange?()
            return
        }
        guard let spec = catalog.spec(for: kind).fields[key],
              let current = parameters(for: kind).number(for: key),
              let next = spec.stepNumber(current, direction: direction, tenSteps: tenSteps) else {
            act.no("there is no further step")
            return
        }
        typedText[key] = nil
        values[kind, default: [:]][key] = .number(next)
        onChange?()
    }

    /// Chooses a word of the sentence. Turning RSI around swaps 70 and 30.
    public func chooseOption(_ optionId: String, for key: AlertFieldKey) {
        let act = LoggedAct(store.log, "choose-alert-option", ["field": key.rawValue, "option": optionId]); defer { act.end() }
        if kind == .reminderAtTime && key == .value {
            if optionId == Self.customReminderOptionId {
                isCustomReminderMode = true
                if AlertReminderSpec.parse(parameters(for: .reminderAtTime).choice(for: .value)).customMinuteET == nil {
                    values[.reminderAtTime, default: [:]][.value] = .choice(AlertReminderTiming.at1530ET.rawValue)
                }
                typedText.removeAll()
                onChange?()
                return
            }
            isCustomReminderMode = false
        }
        guard case .picker(let options)? = catalog.spec(for: kind).fields[key], options.contains(where: { $0.id == optionId }) else {
            act.no("no such option")
            return
        }
        let current = AlertCondition(kind: kind, parameters: parameters(for: kind))
        values[kind] = current.updatingParameter(key, to: .choice(optionId)).parameters
        typedText.removeAll()
        onChange?()
    }

    // MARK: Repeat, Hours, Note

    public var repeatButtons: [AlertRepeatButton] {
        let counts = previewResult.counts
        return AlertRepeatRule.allCases.enumerated().map { index, rule in
            AlertRepeatButton(
                id: rule,
                title: texts.repeatTitle(rule),
                countText: counts.map { localizer.counted($0.count(for: rule), one: "alertwin.count.one", many: "alertwin.count.many") },
                isSelected: rule == repeatRule,
                hint: texts.repeatHint(rule, quietMinutes: previewResult.quietMinutes),
                keyDigit: index + 1
            )
        }
    }

    public var repeatHint: String {
        texts.repeatHint(repeatRule, quietMinutes: previewResult.quietMinutes)
    }

    public func chooseRepeat(_ rule: AlertRepeatRule) {
        let act = LoggedAct(store.log, "choose-alert-repeat", ["repeats": rule.rawValue]); defer { act.end() }
        repeatRule = rule
        onChange?()
    }

    public var hoursOptions: [AlertHoursOption] {
        AlertHoursChoice.standardChoices.map { choice in
            AlertHoursOption(
                choice: choice,
                title: texts.hoursTitle(choice),
                subtitle: texts.hoursSubtitle(choice),
                isSelected: choice == hours
            )
        }
    }

    public var hoursTitle: String { texts.hoursTitle(hours) }

    /// The session times next to the pop-up. An account alert is not bound to hours.
    public var hoursDetail: String {
        guard subject.category != .account else { return localizer.string("alertwin.hours.anyTime") }
        return [texts.hoursSubtitle(hours), watchedFromText].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// `"Watched from Mon 4:00 AM ET"` while the chosen hours have not begun: until then nothing sounds.
    private var watchedFromText: String? {
        guard !hours.isWatched(at: store.clock.now, subject: subject, conditionKind: kind) else { return nil }
        let when = hours.nextOpenFromNowLabel(at: store.clock.now, subject: subject, conditionKind: kind)
        return localizer.slotted("alertwin.hours.watchedFrom", ["when": store.engineText.momentOfHours(when)])
    }

    public var canChooseHours: Bool { subject.category != .account }

    public func chooseHours(_ choice: AlertHoursChoice) {
        let act = LoggedAct(store.log, "choose-alert-hours", ["hours": String(describing: choice)]); defer { act.end() }
        hours = choice
        onChange?()
    }

    public func setNote(_ text: String) {
        note = String(text.prefix(AlertRule.maxNoteLength))
        onChange?()
    }

    // MARK: Keys

    /// Keys of the window. Return saves from anywhere; Esc is the store's.
    public func handleKey(_ event: KeyInputEvent) -> AlertWindowKeyOutcome {
        if event.key == .return {
            return .save
        }
        if let field = focusedField, event.isEditingText, event.key == .arrowUp || event.key == .arrowDown {
            stepValue(field, direction: event.key == .arrowUp ? 1 : -1, tenSteps: event.modifiers.contains(.shift))
            return .handled
        }
        guard !event.isEditingText, event.modifiers.isEmpty else { return .ignored }
        switch event.key {
        case .arrowRight:
            moveKind(by: 1)
        case .arrowLeft:
            moveKind(by: -1)
        case .arrowDown:
            moveGroup(by: 1)
        case .arrowUp:
            moveGroup(by: -1)
        case .tab:
            return .focus(fieldKeys.first)
        case .space:
            break
        case .character(let text):
            guard let digit = Int(text), AlertRepeatRule.allCases.indices.contains(digit - 1) else { return .ignored }
            chooseRepeat(AlertRepeatRule.allCases[digit - 1])
        default:
            return .ignored
        }
        return .handled
    }

    // MARK: Saving

    /// False while a field holds something that is not a number within its limits.
    public var canSave: Bool { invalidText == nil }

    private var hasSaveFailed = false

    /// Adds or saves the alert and closes the window. Returns `false` and leaves the window open when a field cannot be read or the
    /// alert cannot be written.
    public func save() async -> Bool {
        let act = LoggedAct(store.log, "save-alert", ["alert": editedRuleId, "condition": kind.rawValue]); defer { act.end() }
        hasSaveFailed = false
        guard canSave else {
            onChange?()
            return act.no("a field cannot be read")
        }
        let context = makeContext()
        do {
            try await store.saveAlert(
                editing: editedRuleId,
                subject: subject,
                condition: catalog.makeDefaultCondition(for: kind, overrides: parameters(for: kind), context: context),
                repeatRule: repeatRule,
                hours: hours,
                note: note,
                context: context
            )
        } catch {
            hasSaveFailed = true
            onChange?()
            return act.no("it could not be written")
        }
        store.closeSheet("alertwin")
        return true
    }

    // MARK: Preview

    private var previewResult: AlertPreviewResult {
        // The levels of the day (its high, its low, the previous close) are those of the opening moment.
        let condition = AlertCondition(kind: kind, parameters: parameters(for: kind))
        let key = PreviewKey(
            condition: condition,
            repeatRule: repeatRule,
            hours: hours,
            subject: subject,
            historySymbol: history.symbol
        )
        if let cachedResult, cachedResult.key == key {
            return cachedResult.result
        }
        let result = AlertPreviewBacktester.evaluate(
            condition: condition,
            repeatRule: repeatRule,
            hours: hours,
            context: openingContext,
            dataset: dataset(for: hours),
            catalog: catalog,
            defaultQuietMinutes: store.settings.alertConfiguration.defaultQuietMinutes
        )
        cachedResult = (key, result)
        return result
    }

    private func dataset(for hours: AlertHoursChoice) -> AlertPreviewDataset? {
        guard let symbol = history.symbol, !history.fiveMinute.isEmpty else { return nil }
        if let known = datasets[hours] {
            return known
        }
        let built = AlertPreviewDataset(
            symbol: symbol,
            hours: hours,
            fiveMinuteBars: history.fiveMinute,
            todayOneMinuteBars: history.oneMinute,
            dailyBars: history.daily,
            currentQuotePreviousClose: openingContext.quote?.previousClose,
            currentTradeDate: openingContext.currentTradeDate,
            schedule: openingContext.schedule
        )
        datasets[hours] = built
        return built
    }

    /// The left half: when the alert would have sounded on the last five trading days.
    public var preview: AlertPreview {
        let result = previewResult
        let isAccount = subject.category == .account
        let data = isAccount ? nil : dataset(for: hours)
        let days = WorkspaceDayNames(language: localizer.language)

        let countText: String
        if let counts = result.counts {
            let count = localizer.counted(counts.count(for: repeatRule), one: "alertwin.count.one", many: "alertwin.count.many")
            countText = localizer.slotted(
                result.isTodayOnlySpan ? "alertwin.preview.today" : "alertwin.preview.fiveDays",
                ["count": count]
            )
        } else {
            countText = isWaitingForHistory && !isAccount ? "" : localizer.string("alertwin.preview.noCount")
        }

        var dateRange = ""
        if let data, let first = data.displayedTradeDates.first, let last = data.displayedTradeDates.last {
            if case .weekend(let saturday, let sunday, _) = data.newestCandleBlock {
                let end = days.weekendRange(saturday: saturday, sunday: sunday)
                dateRange = first == last ? end : "\(days.weekdayAndDate(first)) \u{2013} \(end)"
            } else {
                dateRange = "\(days.weekdayAndDate(first)) \u{2013} \(days.weekdayAndDate(last))"
            }
        }

        let placeholder: String?
        if isAccount {
            placeholder = localizer.string("alertwin.preview.account")
        } else if data == nil {
            placeholder = isLoadingHistory
                ? historyKeys?.all.compactMap { self.store.keelWaitsNote($0) }.first ?? store.waitingForCandlesText
                : historyRefusal.map { store.refusalText(for: $0) } ?? localizer.string("alertwin.nocount.noBars")
        } else {
            placeholder = nil
        }

        let chart = data.map { chartParts(result: result, dataset: $0, days: days) }
        return AlertPreview(
            caption: localizer.string("alertwin.preview"),
            countText: countText,
            dateRangeText: dateRange,
            soundedText: soundedText(result, days: days),
            soundsLegend: localizer.string("alertwin.legend.sounds"),
            quietLegend: localizer.string("alertwin.legend.quiet"),
            barsCaption: localizer.slotted("alertwin.preview.bars", ["hours": texts.hoursTitle(hours)]),
            placeholder: placeholder,
            frame: chart?.frame,
            priceTicks: chart?.priceTicks ?? [],
            level: chart?.level,
            lastPrice: chart?.last,
            zone: chart?.zone,
            overlay: chart?.overlay ?? [],
            dots: chart?.dots ?? [],
            pane: chart?.pane
        )
    }

    /// `"Would have sounded Dec 4 10:15 AM, … and 3 more"`, or why there is no count.
    private func soundedText(_ result: AlertPreviewResult, days: WorkspaceDayNames) -> String {
        guard result.hasCount else {
            if isWaitingForHistory && subject.category != .account { return "" }
            return offReason(kind, makeContext()) ?? texts.noCountReason(kind)
        }
        let moments = result.events.filter(\.soundsUnderSelectedRule).map { event in
            let local = localizer.clock.wallTime(easternCalendarDate: event.calendarDate, minuteET: event.minuteOfDayET)
            return "\(days.date(local.date)) \(localizer.clock.time(minute: local.minuteOfDay))"
        }
        guard !moments.isEmpty else {
            return localizer.string("alertwin.preview.silent")
        }
        let shown = localizer.list(Array(moments.prefix(Self.namedMoments)))
        guard moments.count > Self.namedMoments else {
            return localizer.slotted("alertwin.preview.sounded", ["list": shown])
        }
        return localizer.slotted("alertwin.preview.soundedMore", [
            "list": shown,
            "n": KeelFormat.integer(moments.count - Self.namedMoments)
        ])
    }

    static let namedMoments = 6

    private struct ChartParts {
        var frame: ChartFrame
        var priceTicks: [PriceTick]
        var level: AlertPreviewTag?
        var last: AlertPreviewTag?
        var zone: ChartPriceZone?
        var overlay: [[ChartPoint]]
        var dots: [AlertPreviewDot]
        var pane: AlertPreviewPane?
    }

    /// `Dec 4` (or `Dec 26–27` for a weekend block) in the words of the language, for each day block of `bars` (`A196`).
    private static func dayLabels(of bars: [Bar], schedule: SessionSchedule, days: WorkspaceDayNames) -> [(Int, String)] {
        bars.map { bar in
            let block = ChartDayBlock.of(bar, schedule: schedule)
            switch block {
            case .tradeDate(let day):
                return (block.labelKey, days.date(day))
            case .weekend:
                return (block.labelKey, days.chartBlock(block))
            }
        }
    }

    /// The decimals of the scale and the tags: what the newest price of the chart is written with.
    private func shownDecimals(of bars: [Bar]) -> Int {
        KeelFormat.priceDecimals(shownQuote?.last ?? bars.last?.close, isOption: isOption)
    }

    private func chartParts(result: AlertPreviewResult, dataset: AlertPreviewDataset, days: WorkspaceDayNames) -> ChartParts {
        let bars = dataset.displayedOneHourBars
        let decimals = shownDecimals(of: bars)
        let context = makeContext()
        let parameters = parameters(for: kind)
        let level = catalog.chartLevelPrice(for: kind, parameters: parameters, context: openingContext)
        let range = catalog.chartRangeZone(for: kind, parameters: parameters, context: openingContext)
        // The level is kept in view, but one far away would flatten the candles: then the tag waits at the edge.
        let included = Self.pricesWorthShowing([level, range?.low, range?.high], bars: bars)
        let frame = ChartGeometry.frame(
            bars: bars,
            box: Self.chartBox,
            options: ChartFrameOptions(
                volumeFraction: 48.0 / 348.0,
                padTop: 16,
                axisWidth: Self.axisWidth,
                includePrices: included,
                gapRight: 1.0,
                decimals: decimals,
                interval: .hour1,
                customDayLabels: Dictionary(
                    Self.dayLabels(of: bars, schedule: dataset.schedule, days: days),
                    uniquingKeysWith: { first, _ in first }
                ),
                schedule: dataset.schedule
            )
        )
        func y(_ price: Double) -> Double {
            min(max(frame.y(forPrice: price), frame.plot.minY), frame.plot.maxY)
        }
        let dots = result.events.compactMap { event -> AlertPreviewDot? in
            guard bars.indices.contains(event.displayedOneHourBarIndex) else { return nil }
            let height = event.price.map(y) ?? max(frame.plot.minY + 4, y(bars[event.displayedOneHourBarIndex].high) - 8)
            let local = localizer.clock.wallTime(easternCalendarDate: event.calendarDate, minuteET: event.minuteOfDayET)
            let moment = "\(days.date(local.date)) \(localizer.clock.time(minute: local.minuteOfDay))"
            return AlertPreviewDot(
                x: frame.x(forBarAt: event.displayedOneHourBarIndex),
                y: height,
                isFilled: event.soundsUnderSelectedRule,
                tooltip: localizer.slotted(
                    event.soundsUnderSelectedRule ? "alertwin.dot.sounds" : "alertwin.dot.quiet",
                    ["t": moment]
                )
            )
        }
        func tag(_ price: Double?, _ key: String) -> AlertPreviewTag? {
            price.map {
                let text = KeelFormat.price($0, upTo: decimals)
                return AlertPreviewTag(y: y($0), text: text, accessibilityLabel: "\(localizer.string(key)): \(text)")
            }
        }
        let levelTag = tag(level, "alertwin.level")
        let lastTag = tag(context.quote?.last, "alertwin.last")
        let tags = [levelTag, lastTag].compactMap(\.self)
        return ChartParts(
            frame: frame,
            priceTicks: frame.yTicks.filter { tick in !tags.contains { abs($0.y - tick.y) < Self.tagHeight } },
            level: levelTag,
            last: lastTag,
            zone: range.map { ChartGeometry.zone(in: frame, priceA: $0.low, priceB: $0.high) },
            overlay: Self.stretches(result.overlayLine) { index, price in
                ChartPoint(x: frame.x(forBarAt: index), y: y(price))
            },
            dots: dots,
            pane: result.subpane.map { pane(for: $0, frame: frame) }
        )
    }

    /// Prices within reach of the candles: at most one more of their height above or below.
    private static func pricesWorthShowing(_ prices: [Double?], bars: [Bar]) -> [Double] {
        guard let high = bars.map(\.high).max(), let low = bars.map(\.low).min() else { return [] }
        let reach = max(high - low, high * 0.01)
        return prices.compactMap(\.self).filter { $0 <= high + reach && $0 >= low - reach }
    }

    private func pane(for subpane: AlertPreviewSubpane, frame: ChartFrame) -> AlertPreviewPane {
        let values = subpane.lines.flatMap { $0.compactMap(\.self) } + subpane.referenceLevels
        let low = subpane.fixedMinimum ?? values.min() ?? 0
        let high = subpane.fixedMaximum ?? values.max() ?? 1
        let inset = 6.0
        let height = Self.paneBox.height - 2 * inset
        let span = high > low ? high - low : 1
        func y(_ value: Double) -> Double {
            inset + height * (1 - (min(max(value, low), high) - low) / span)
        }
        return AlertPreviewPane(
            title: subpane.title,
            lines: subpane.lines.map { line in
                Self.stretches(line) { index, value in
                    ChartPoint(x: frame.x(forBarAt: index), y: y(value))
                }
            },
            references: subpane.referenceLevels.map { level in
                let text = KeelFormat.decimal(level, decimals: 0)
                return AlertPreviewTag(y: y(level), text: text, accessibilityLabel: "\(localizer.string("alertwin.level")): \(text)")
            }
        )
    }

    /// Splits a line at its gaps.
    private static func stretches(_ line: [Double?], point: (Int, Double) -> ChartPoint) -> [[ChartPoint]] {
        var stretches: [[ChartPoint]] = []
        var current: [ChartPoint] = []
        for (index, value) in line.enumerated() {
            if let value {
                current.append(point(index, value))
            } else if !current.isEmpty {
                stretches.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            stretches.append(current)
        }
        return stretches
    }
}

// MARK: - A08: The Preview's Values for the Chart View

/// What the chart of the window draws: the bars of the last five trading days and the alert's values on them.
///
/// `AlertPreview` has the words around the chart; the chart view lays these values out itself.
public struct AlertPreviewSeries: Sendable, Hashable {
    /// Where the condition came true.
    public struct Mark: Sendable, Hashable {
        public let barIndex: Int
        /// `nil` puts the mark above the bar, for a volume.
        public let price: Double?
        public let isFilled: Bool
        public let tooltip: String
    }

    /// The pane of RSI, MACD or KDJ, with one value for each bar.
    public struct Pane: Sendable, Hashable {
        public let title: String
        public let lines: [[Double?]]
        public let referenceLevels: [Double]
        public let fixedMinimum: Double?
        public let fixedMaximum: Double?
    }

    public let bars: [Bar]
    public let decimals: Int
    public let schedule: SessionSchedule
    /// The day's name under its first bar, by trading day.
    public let dayLabels: [Int: String]
    public let level: Double?
    /// The part of `Enters a Range` that is near enough to be shown.
    public let rangeLow: Double?
    public let rangeHigh: Double?
    /// The prices of the alert that are near enough to be kept in view.
    public let pricesInView: [Double]
    public let lastPrice: Double?
    /// The average or the Bollinger band, one value for each bar.
    public let overlay: [Double?]
    public let marks: [Mark]
    public let pane: Pane?
    /// There is no price of now (`PriceOfNow`).
    public var lacksPrice = false
    /// The price of the stock is an old one: frozen, or from before the connection was lost.
    public var isFrozen = false
}

extension AlertWindowViewModel {
    /// The chart of the preview, or `nil` for the account and while there are no bars.
    public var previewSeries: AlertPreviewSeries? {
        guard subject.category != .account, let data = dataset(for: hours) else { return nil }
        let result = previewResult
        let bars = data.displayedOneHourBars
        let parameters = parameters(for: kind)
        let days = WorkspaceDayNames(language: localizer.language)
        let level = catalog.chartLevelPrice(for: kind, parameters: parameters, context: openingContext)
        let range = catalog.chartRangeZone(for: kind, parameters: parameters, context: openingContext)
            .flatMap { Self.partWithinReach(of: $0, bars: bars) }
        let now = priceNow
        var series = AlertPreviewSeries(
            bars: bars,
            decimals: shownDecimals(of: bars),
            schedule: data.schedule,
            dayLabels: Dictionary(
                Self.dayLabels(of: bars, schedule: data.schedule, days: days),
                uniquingKeysWith: { first, _ in first }
            ),
            level: level,
            rangeLow: range?.low,
            rangeHigh: range?.high,
            pricesInView: Self.pricesWorthShowing([level, range?.low, range?.high], bars: bars),
            lastPrice: now.value,
            overlay: result.overlayLine,
            // Several events can share a bar: one that sounds is drawn last, so that no quiet one hides it.
            marks: (result.events.filter { !$0.soundsUnderSelectedRule } + result.events.filter(\.soundsUnderSelectedRule)).map { event in
                AlertPreviewSeries.Mark(
                    barIndex: event.displayedOneHourBarIndex,
                    price: event.price,
                    isFilled: event.soundsUnderSelectedRule,
                    tooltip: localizer.slotted(
                        event.soundsUnderSelectedRule ? "alertwin.dot.sounds" : "alertwin.dot.quiet",
                        ["t": {
                            let local = localizer.clock.wallTime(easternCalendarDate: event.calendarDate, minuteET: event.minuteOfDayET)
                            return "\(days.date(local.date)) \(localizer.clock.time(minute: local.minuteOfDay))"
                        }()]
                    )
                )
            },
            pane: result.subpane.map { pane in
                AlertPreviewSeries.Pane(
                    title: pane.title,
                    lines: pane.lines.map { Self.valuePerBar($0, at: pane.displayedOneHourIndices, count: bars.count) },
                    referenceLevels: pane.referenceLevels,
                    fixedMinimum: pane.fixedMinimum,
                    fixedMaximum: pane.fixedMaximum
                )
            }
        )
        series.lacksPrice = now.isMissing
        series.isFrozen = liveQuote?.feedKind.isFrozen == true || !store.connectionState.isConnected && !store.replayEngine.isReplaying
        return series
    }

    /// A range far from the market would flatten the candles like a far level.
    private static func partWithinReach(of range: (low: Double, high: Double), bars: [Bar]) -> (low: Double, high: Double)? {
        guard let high = bars.map(\.high).max(), let low = bars.map(\.low).min() else { return nil }
        let reach = max(high - low, high * 0.01)
        let bottom = max(range.low, low - reach)
        let top = min(range.high, high + reach)
        return bottom < top ? (bottom, top) : nil
    }

    /// An indicator may stand on shorter or longer bars than the chart: the last value of an hour counts, and a straight line
    /// joins the hours between two values.
    private static func valuePerBar(_ line: [Double?], at barIndices: [Int], count: Int) -> [Double?] {
        var values = [Double?](repeating: nil, count: count)
        for (value, index) in zip(line, barIndices) where value != nil && values.indices.contains(index) {
            values[index] = value
        }
        let known = values.indices.filter { values[$0] != nil }
        for (start, end) in zip(known, known.dropFirst()) where end - start > 1 {
            guard let from = values[start], let to = values[end] else { continue }
            for index in (start + 1)..<end {
                values[index] = from + (to - from) * Double(index - start) / Double(end - start)
            }
        }
        return values
    }
}
