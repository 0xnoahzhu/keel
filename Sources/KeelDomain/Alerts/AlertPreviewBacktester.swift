import Foundation

// MARK: - Preview Result Models

/// Count of historical soundings across the three `AlertRepeatRule` choices (`ALERTS2.md` §Sentences, `alertwin.js` `preview`).
public struct AlertPreviewCounts: Sendable, Hashable, Codable {
    public let onlyOnce: Int
    public let onceADay: Int
    public let everyTime: Int

    public init(onlyOnce: Int, onceADay: Int, everyTime: Int) {
        self.onlyOnce = onlyOnce
        self.onceADay = onceADay
        self.everyTime = everyTime
    }

    public func count(for rule: AlertRepeatRule) -> Int {
        switch rule {
        case .onlyOnce: return onlyOnce
        case .onceADay: return onceADay
        case .everyTime: return everyTime
        }
    }

    public func formattedCount(for rule: AlertRepeatRule) -> String {
        let n = count(for: rule)
        return n == 1 ? "1 time" : "\(n) times"
    }
}

/// One historical crossing event plotted as a filled dot (`soundsUnderSelectedRule == true`) or hollow quiet ring (`false`) on the 5-day 1-hour preview chart (`ALERTS2.md`, `alertwin.js`).
public struct AlertPreviewEventMark: Sendable, Hashable, Codable {
    public let fiveMinuteBarIndex: Int
    public let displayedOneHourBarIndex: Int
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let minuteOfDayET: Int
    /// Price coordinate on the chart (`nil` places the dot above the bar's high, e.g. for volume/turnover).
    public let price: Double?
    public let soundsUnderSelectedRule: Bool
    public let tooltip: String

    public init(
        fiveMinuteBarIndex: Int,
        displayedOneHourBarIndex: Int,
        timestamp: Date,
        tradeDate: TradeDate,
        minuteOfDayET: Int,
        price: Double?,
        soundsUnderSelectedRule: Bool,
        tooltip: String
    ) {
        self.fiveMinuteBarIndex = fiveMinuteBarIndex
        self.displayedOneHourBarIndex = displayedOneHourBarIndex
        self.timestamp = timestamp
        self.tradeDate = tradeDate
        self.minuteOfDayET = minuteOfDayET
        self.price = price
        self.soundsUnderSelectedRule = soundsUnderSelectedRule
        self.tooltip = tooltip
    }

    /// Short timestamp label (`e.g. "Dec 4 10:15 AM"`) used in `"Would have sounded ..."` (`alertwin.js`).
    public var shortMomentLabel: String {
        "\(calendarDate.shortLabel) \(KeelFormat.timeOfDay(minute: minuteOfDayET))"
    }

    /// The day on which it happened. The evening belongs to the trade date of the next day, Friday evening to that of Monday (`A103`).
    public var calendarDate: TradeDate { EasternWallTime(date: timestamp).calendarDate }
}

/// Indicator subpane series rendered beneath the 5-day 1-hour preview chart for `RSI`, `MACD`, and `KDJ` (`ALERTS2.md`, `alertwin.js` `pane`).
public struct AlertPreviewSubpane: Sendable, Hashable, Codable {
    public let title: String
    public let lines: [[Double?]]
    /// Displayed 1-hour bar index corresponding to each point in `lines`.
    public let displayedOneHourIndices: [Int]
    public let referenceLevels: [Double]
    public let fixedMinimum: Double?
    public let fixedMaximum: Double?

    public init(
        title: String,
        lines: [[Double?]],
        displayedOneHourIndices: [Int],
        referenceLevels: [Double],
        fixedMinimum: Double? = nil,
        fixedMaximum: Double? = nil
    ) {
        self.title = title
        self.lines = lines
        self.displayedOneHourIndices = displayedOneHourIndices
        self.referenceLevels = referenceLevels
        self.fixedMinimum = fixedMinimum
        self.fixedMaximum = fixedMaximum
    }
}

/// Complete output of `AlertPreviewBacktester` for the `New Alert` / `Edit Alert` sheet (`ALERTS2.md`, `alertwin.js` `preview` & `chartOf`).
public struct AlertPreviewResult: Sendable, Hashable, Codable {
    public let hasCount: Bool
    public let noCountReason: String?
    public let counts: AlertPreviewCounts?
    public let selectedRule: AlertRepeatRule
    public let quietMinutes: Int
    public let isTodayOnlySpan: Bool
    public let spanLabel: String
    public let dateRangeLabel: String
    public let headerText: String
    public let wouldHaveSoundedText: String
    public let barsCaption: String
    /// 1-hour bars spanning the displayed 5 trading days (`ALERTS2.md`: `"1-hour bars of the last 5 trading days in the chosen hours"`).
    public let displayedOneHourBars: [Bar]
    public let horizontalLevelPrice: Double?
    public let rangeZoneLow: Double?
    public let rangeZoneHigh: Double?
    /// Per-bar overlay curve aligned with `displayedOneHourBars` (`MA`, `EMA`, or `Bollinger` band).
    public let overlayLine: [Double?]
    public let subpane: AlertPreviewSubpane?
    public let events: [AlertPreviewEventMark]

    public init(
        hasCount: Bool,
        noCountReason: String? = nil,
        counts: AlertPreviewCounts? = nil,
        selectedRule: AlertRepeatRule,
        quietMinutes: Int,
        isTodayOnlySpan: Bool = false,
        spanLabel: String = "",
        dateRangeLabel: String = "",
        headerText: String = "No count",
        wouldHaveSoundedText: String = "",
        barsCaption: String = "",
        displayedOneHourBars: [Bar] = [],
        horizontalLevelPrice: Double? = nil,
        rangeZoneLow: Double? = nil,
        rangeZoneHigh: Double? = nil,
        overlayLine: [Double?] = [],
        subpane: AlertPreviewSubpane? = nil,
        events: [AlertPreviewEventMark] = []
    ) {
        self.hasCount = hasCount
        self.noCountReason = noCountReason
        self.counts = counts
        self.selectedRule = selectedRule
        self.quietMinutes = quietMinutes
        self.isTodayOnlySpan = isTodayOnlySpan
        self.spanLabel = spanLabel
        self.dateRangeLabel = dateRangeLabel
        self.headerText = headerText
        self.wouldHaveSoundedText = wouldHaveSoundedText
        self.barsCaption = barsCaption
        self.displayedOneHourBars = displayedOneHourBars
        self.horizontalLevelPrice = horizontalLevelPrice
        self.rangeZoneLow = rangeZoneLow
        self.rangeZoneHigh = rangeZoneHigh
        self.overlayLine = overlayLine
        self.subpane = subpane
        self.events = events
    }
}

// MARK: - Prepared Preview Dataset

/// Pre-indexed 10-trading-day (5 warmup + 5 display) bar dataset matching `alertwin.js` `dataOf`.
public struct AlertPreviewDataset: Sendable, Hashable {
    internal struct IndexedFiveMinuteBar: Sendable, Hashable {
        let bar: Bar
        let tradeDate: TradeDate
        let session: SessionKind
        let minuteOfDayET: Int
        let linearMinuteET: Int
    }

    internal struct AggregatedHourBar: Sendable, Hashable {
        let bucketKey: String
        let bar: Bar
        let tradeDate: TradeDate
        let minuteOfDayET: Int
        let firstFiveMinuteIndex: Int
        let lastFiveMinuteIndex: Int
    }

    internal struct SlotVolumeAccumulator: Sendable, Hashable {
        var count: Int
        var totalVolume: Double
    }

    public let symbol: String
    public let hours: AlertHoursChoice
    public let schedule: SessionSchedule
    public let allTradeDates: [TradeDate]
    public let displayedTradeDates: [TradeDate]
    public let dailyBars: [Bar]
    public let previousCloseByTradeDate: [TradeDate: Double]

    internal let fiveMinuteBars: [IndexedFiveMinuteBar]
    internal let displayStartFiveMinuteIndex: Int
    internal let oneHourBars: [AggregatedHourBar]
    internal let hourIndexByFiveMinuteIndex: [Int]
    internal let displayStartOneHourIndex: Int
    internal let usualSlotTotals: [Int: SlotVolumeAccumulator]
    internal let todayOneMinuteBars: [IndexedFiveMinuteBar]
    internal let dailyIndexByTradeDate: [TradeDate: Int]

    /// The hour a five-minute bar belongs to: from half to half, so that one starts with the opening.
    private static func hourKey(tradeDate: TradeDate, linearMinute: Int) -> String {
        "\(tradeDate.yyyymmdd):\(Int(floor(Double(linearMinute + 30) / 60.0)))"
    }

    private static func joined(_ old: Bar, with bar: Bar, session: String?) -> Bar {
        Bar(
            timestamp: old.timestamp,
            open: old.open,
            high: max(old.high, bar.high),
            low: min(old.low, bar.low),
            close: bar.close,
            volume: old.volume + bar.volume,
            vwap: bar.vwap ?? old.vwap,
            interval: .hour1,
            session: session,
            tradeDayOffset: old.tradeDayOffset
        )
    }

    /// The same hours for the running engine, so that what the preview counts is what sounds.
    static func hourBars(of fiveMinuteBars: [Bar], schedule: SessionSchedule) -> [Bar] {
        var hours: [Bar] = []
        var lastKey = ""
        for bar in fiveMinuteBars {
            let wall = EasternWallTime(date: bar.timestamp)
            let key = hourKey(tradeDate: schedule.tradeDate(wallTime: wall), linearMinute: wall.linearMinute)
            if key == lastKey, let old = hours.last {
                hours[hours.count - 1] = joined(old, with: bar, session: old.session)
            } else {
                hours.append(Bar(
                    timestamp: bar.timestamp, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume,
                    vwap: bar.vwap, interval: .hour1, session: bar.session, tradeDayOffset: bar.tradeDayOffset
                ))
                lastKey = key
            }
        }
        return hours
    }

    /// When the hour that starts with a bar at `start` is over.
    static func hourBarEnd(startingAt start: Date) -> Date {
        let minute = EasternWallTime(date: start).minuteOfDay
        return start.addingTimeInterval(Double(60 - (minute + 30) % 60) * 60)
    }

    public init(
        symbol: String,
        hours: AlertHoursChoice = .preMarketToAfterHours,
        fiveMinuteBars rawFiveMinuteBars: [Bar],
        todayOneMinuteBars rawOneMinuteBars: [Bar] = [],
        dailyBars: [Bar] = [],
        previousCloseByTradeDate explicitPrevCloses: [TradeDate: Double] = [:],
        currentQuotePreviousClose: Double? = nil,
        currentTradeDate: TradeDate,
        schedule: SessionSchedule = .usEquities
    ) {
        self.symbol = symbol
        self.hours = hours
        self.schedule = schedule
        let sortedDaily = dailyBars.sorted { $0.timestamp < $1.timestamp }
        self.dailyBars = sortedDaily

        let allowedSessions: Set<SessionKind>
        switch schedule.profile {
        case .regularHoursOnly:
            allowedSessions = [.regular]
        case .extendedOptions:
            let filtered = Set(hours.coveredSessions).intersection([.pre, .regular, .after])
            allowedSessions = filtered.isEmpty ? [.regular] : filtered
        case .usEquities:
            allowedSessions = Set(hours.coveredSessions)
        }

        // Filter and index 5-minute bars in chronological order.
        let sorted5m = rawFiveMinuteBars.sorted { $0.timestamp < $1.timestamp }
        var prelim5m: [IndexedFiveMinuteBar] = []
        prelim5m.reserveCapacity(sorted5m.count)
        for b in sorted5m {
            let wall = EasternWallTime(date: b.timestamp)
            let session = b.session.flatMap(SessionKind.init(rawValue:)) ?? schedule.session(wallTime: wall)
            guard allowedSessions.contains(session) else { continue }
            let td = schedule.tradeDate(wallTime: wall)
            prelim5m.append(
                IndexedFiveMinuteBar(
                    bar: b,
                    tradeDate: td,
                    session: session,
                    minuteOfDayET: wall.minuteOfDay,
                    linearMinuteET: wall.linearMinute
                )
            )
        }

        let distinctDates = Array(Set(prelim5m.map(\.tradeDate))).sorted()
        let tenDates = Array(distinctDates.suffix(10))
        let tenDateSet = Set(tenDates)
        let filtered5m = prelim5m.filter { tenDateSet.contains($0.tradeDate) }
        let showDates = Array(tenDates.suffix(5))

        self.allTradeDates = tenDates
        self.displayedTradeDates = showDates
        self.fiveMinuteBars = filtered5m

        if let firstShowDate = showDates.first,
           let idx = filtered5m.firstIndex(where: { $0.tradeDate >= firstShowDate }) {
            self.displayStartFiveMinuteIndex = idx
        } else {
            self.displayStartFiveMinuteIndex = 0
        }

        // Aggregate 5-minute bars into half-hour-aligned 1-hour bars (`floor((at + 30) / 60)`, `alertwin.js` line 37).
        var builtHours: [AggregatedHourBar] = []
        var hourMap: [Int] = Array(repeating: 0, count: filtered5m.count)
        for (i, item) in filtered5m.enumerated() {
            let hk = Self.hourKey(tradeDate: item.tradeDate, linearMinute: item.linearMinuteET)
            if let last = builtHours.last, last.bucketKey == hk {
                let old = last.bar
                let mergedSession = (item.session == .regular || old.session == SessionKind.regular.rawValue)
                    ? SessionKind.regular.rawValue
                    : old.session
                let mergedBar = Self.joined(old, with: item.bar, session: mergedSession)
                builtHours[builtHours.count - 1] = AggregatedHourBar(
                    bucketKey: hk,
                    bar: mergedBar,
                    tradeDate: last.tradeDate,
                    minuteOfDayET: last.minuteOfDayET,
                    firstFiveMinuteIndex: last.firstFiveMinuteIndex,
                    lastFiveMinuteIndex: i
                )
            } else {
                let hrBar = Bar(
                    timestamp: item.bar.timestamp,
                    open: item.bar.open,
                    high: item.bar.high,
                    low: item.bar.low,
                    close: item.bar.close,
                    volume: item.bar.volume,
                    vwap: item.bar.vwap,
                    interval: .hour1,
                    session: item.session.rawValue,
                    tradeDayOffset: item.bar.tradeDayOffset
                )
                builtHours.append(
                    AggregatedHourBar(
                        bucketKey: hk,
                        bar: hrBar,
                        tradeDate: item.tradeDate,
                        minuteOfDayET: item.minuteOfDayET,
                        firstFiveMinuteIndex: i,
                        lastFiveMinuteIndex: i
                    )
                )
            }
            hourMap[i] = builtHours.count - 1
        }
        self.oneHourBars = builtHours
        self.hourIndexByFiveMinuteIndex = hourMap
        if filtered5m.isEmpty || builtHours.isEmpty {
            self.displayStartOneHourIndex = 0
        } else {
            self.displayStartOneHourIndex = hourMap[min(displayStartFiveMinuteIndex, hourMap.count - 1)]
        }

        // Usual 5-minute slot volumes across the 10-day window.
        var slots: [Int: SlotVolumeAccumulator] = [:]
        for item in filtered5m {
            let existing = slots[item.minuteOfDayET] ?? SlotVolumeAccumulator(count: 0, totalVolume: 0.0)
            slots[item.minuteOfDayET] = SlotVolumeAccumulator(
                count: existing.count + 1,
                totalVolume: existing.totalVolume + Double(item.bar.volume)
            )
        }
        self.usualSlotTotals = slots

        // Daily bar index by trade date & previous closes.
        var dIndex: [TradeDate: Int] = [:]
        for (idx, dBar) in sortedDaily.enumerated() {
            let td = TradeDate(easternCalendarDateOf: dBar.timestamp)
            dIndex[td] = idx
        }
        self.dailyIndexByTradeDate = dIndex

        var resolvedPrev = explicitPrevCloses
        if let currentQuotePreviousClose, resolvedPrev[currentTradeDate] == nil {
            resolvedPrev[currentTradeDate] = currentQuotePreviousClose
        }
        for (tIdx, td) in tenDates.enumerated() where resolvedPrev[td] == nil {
            if let dailyIdx = dIndex[td], dailyIdx > 0 {
                resolvedPrev[td] = sortedDaily[dailyIdx - 1].close
            } else if tIdx > 0 {
                let priorTD = tenDates[tIdx - 1]
                if let lastPriorRegular = filtered5m.last(where: { $0.tradeDate == priorTD && $0.session == .regular }) {
                    resolvedPrev[td] = lastPriorRegular.bar.close
                } else if let lastPrior = filtered5m.last(where: { $0.tradeDate == priorTD }) {
                    resolvedPrev[td] = lastPrior.bar.close
                }
            }
        }
        self.previousCloseByTradeDate = resolvedPrev

        // Filter today's 1-minute bars by `hours`.
        let sorted1m = rawOneMinuteBars.sorted { $0.timestamp < $1.timestamp }
        let latestTD = showDates.last ?? currentTradeDate
        var indexed1m: [IndexedFiveMinuteBar] = []
        for b in sorted1m {
            let wall = EasternWallTime(date: b.timestamp)
            let session = b.session.flatMap(SessionKind.init(rawValue:)) ?? schedule.session(wallTime: wall)
            guard allowedSessions.contains(session) else { continue }
            let td = schedule.tradeDate(wallTime: wall)
            guard td == latestTD else { continue }
            indexed1m.append(
                IndexedFiveMinuteBar(
                    bar: b,
                    tradeDate: td,
                    session: session,
                    minuteOfDayET: wall.minuteOfDay,
                    linearMinuteET: wall.linearMinute
                )
            )
        }
        self.todayOneMinuteBars = indexed1m
    }

    /// The day block of the newest candle in this dataset (`A198`).
    /// Reads the newest 5-minute candle so Sunday 9:00 PM (Overnight) is already `.tradeDate`
    /// even when the 8:30–9:30 PM 1-hour aggregate bar opened inside the weekend.
    public var newestCandleBlock: ChartDayBlock? {
        guard let newest = fiveMinuteBars.last?.bar ?? displayedOneHourBars.last else { return nil }
        return ChartDayBlock.of(newest, schedule: schedule)
    }

    /// 1-hour bars spanning the displayed 5-trading-day preview window.
    public var displayedOneHourBars: [Bar] {
        guard !oneHourBars.isEmpty, displayStartOneHourIndex < oneHourBars.count else { return [] }
        return oneHourBars[displayStartOneHourIndex...].map(\.bar)
    }
}

// MARK: - AlertPreviewBacktester

/// 5-trading-day historical preview backtester for `New Alert` / `Edit Alert` (`ALERTS2.md`, `ANSWERS.md`, `alertwin.js`).
public enum AlertPreviewBacktester: Sendable {
    private struct RawPreviewEvent: Sendable, Hashable {
        let fiveMinuteIndex: Int
        let price: Double?
    }

    /// Evaluates a 5-trading-day historical preview for `condition` under `repeatRule` and `hours` (`alertwin.js` `preview` & `chartOf`).
    public static func evaluate(
        condition: AlertCondition,
        repeatRule: AlertRepeatRule = .onlyOnce,
        hours: AlertHoursChoice = .preMarketToAfterHours,
        context: AlertSubjectContext,
        dataset existingDataset: AlertPreviewDataset? = nil,
        catalog: AlertKindCatalog = .shared,
        defaultQuietMinutes: Int = 5
    ) -> AlertPreviewResult {
        let kind = condition.kind
        let spec = catalog.spec(for: kind)
        let params = catalog.resolvedParameters(for: kind, overrides: condition.parameters, context: context)
        let quiet = spec.quietMinutes(for: params, defaultQuietMinutes: defaultQuietMinutes)
        let minTick = context.subject.minTick

        if let disabledReason = catalog.disabledReason(for: kind, context: context) {
            return AlertPreviewResult(
                hasCount: false,
                noCountReason: disabledReason,
                selectedRule: repeatRule,
                quietMinutes: quiet
            )
        }

        guard context.subject.category != .account,
              let sym = context.subject.underlyingSymbol,
              spec.supportsHistoricalPreview else {
            return AlertPreviewResult(
                hasCount: false,
                noCountReason: spec.noPreviewReason ?? "No count for this kind.",
                selectedRule: repeatRule,
                quietMinutes: quiet
            )
        }

        let resolvedPreviewSchedule: SessionSchedule
        if context.subject.category == .option && kind.watchesOptionContract {
            if let contract = context.subject.contract,
               (contract.tradingHours != nil || contract.liquidHours != nil) {
                resolvedPreviewSchedule = SessionSchedule.schedule(for: contract)
            } else {
                resolvedPreviewSchedule = (context.schedule.profile != .usEquities) ? context.schedule : .usOptions
            }
        } else {
            resolvedPreviewSchedule = context.schedule
        }

        let dataset = existingDataset ?? AlertPreviewDataset(
            symbol: sym,
            hours: hours,
            fiveMinuteBars: context.fiveMinuteBars,
            todayOneMinuteBars: context.oneMinuteBars,
            dailyBars: context.dailyBars,
            currentQuotePreviousClose: context.quote?.previousClose,
            currentTradeDate: context.currentTradeDate,
            schedule: resolvedPreviewSchedule
        )

        let windowMinutes = params.int(for: .windowMinutes, default: 5) ?? 5
        let isThreeMinFast = (kind == .fastRise || kind == .fastFall) && windowMinutes == 3

        guard !dataset.fiveMinuteBars.isEmpty else {
            return AlertPreviewResult(
                hasCount: false,
                noCountReason: "No historical bars available for preview.",
                selectedRule: repeatRule,
                quietMinutes: quiet
            )
        }

        let rawEvents = detectRawEvents(
            kind: kind,
            parameters: params,
            condition: condition,
            context: context,
            dataset: dataset,
            minTick: minTick
        )

        let offSelected = filterEvents(rawEvents, rule: .onlyOnce, quietMinutes: quiet, dataset: dataset)
        let daySelected = filterEvents(rawEvents, rule: .onceADay, quietMinutes: quiet, dataset: dataset)
        let everySelected = filterEvents(rawEvents, rule: .everyTime, quietMinutes: quiet, dataset: dataset)

        let counts = AlertPreviewCounts(
            onlyOnce: offSelected.count,
            onceADay: daySelected.count,
            everyTime: everySelected.count
        )

        let activeSet: Set<Int>
        switch repeatRule {
        case .onlyOnce:
            activeSet = Set(offSelected.map(\.fiveMinuteIndex))
        case .onceADay:
            activeSet = Set(daySelected.map(\.fiveMinuteIndex))
        case .everyTime:
            activeSet = Set(everySelected.map(\.fiveMinuteIndex))
        }

        // Note: multiple crossings inside one 5-minute bar are rare, so track exact index positions in `rawEvents`.
        let soundingEventIndices = soundingPositions(
            rawEvents: rawEvents,
            rule: repeatRule,
            quietMinutes: quiet,
            dataset: dataset
        )
        _ = activeSet

        var marks: [AlertPreviewEventMark] = []
        marks.reserveCapacity(rawEvents.count)
        for (pos, raw) in rawEvents.enumerated() {
            let b5 = dataset.fiveMinuteBars[raw.fiveMinuteIndex]
            let fullHourIndex = dataset.hourIndexByFiveMinuteIndex[raw.fiveMinuteIndex]
            let displayedHourIndex = max(0, fullHourIndex - dataset.displayStartOneHourIndex)
            let doesSound = soundingEventIndices.contains(pos)
            let timeStr = "\(EasternWallTime(date: b5.bar.timestamp).calendarDate.shortLabel) \(KeelFormat.timeOfDay(minute: b5.minuteOfDayET))"
            let tip = doesSound
                ? "\(timeStr): would have sounded"
                : "\(timeStr): true, but the Repeat rule keeps it quiet"
            marks.append(
                AlertPreviewEventMark(
                    fiveMinuteBarIndex: raw.fiveMinuteIndex,
                    displayedOneHourBarIndex: displayedHourIndex,
                    timestamp: b5.bar.timestamp,
                    tradeDate: b5.tradeDate,
                    minuteOfDayET: b5.minuteOfDayET,
                    price: raw.price,
                    soundsUnderSelectedRule: doesSound,
                    tooltip: tip
                )
            )
        }

        let soundingMarks = marks.filter(\.soundsUnderSelectedRule)
        let selectedCount = counts.count(for: repeatRule)
        let spanLabel = isThreeMinFast ? "Today" : "Last 5 trading days"
        let lastWeekend: String? = dataset.newestCandleBlock.flatMap { block in
            block.isWeekend ? block.label : nil
        }
        let rangeLabel: String
        if isThreeMinFast {
            rangeLabel = lastWeekend ?? (dataset.displayedTradeDates.last ?? context.currentTradeDate).label
        } else if let firstTD = dataset.displayedTradeDates.first, let lastTD = dataset.displayedTradeDates.last {
            if let lastWeekend {
                rangeLabel = firstTD == lastTD ? lastWeekend : "\(firstTD.label) \u{2013} \(lastWeekend)"
            } else {
                rangeLabel = "\(firstTD.label) \u{2013} \(lastTD.label)"
            }
        } else {
            rangeLabel = lastWeekend ?? context.currentTradeDate.label
        }

        let headerText = "\(spanLabel): \(selectedCount) \(selectedCount == 1 ? "time" : "times")"
        let whenText: String
        if soundingMarks.isEmpty {
            whenText = "It would not have sounded."
        } else {
            let shown = soundingMarks.prefix(6).map(\.shortMomentLabel).joined(separator: ", ")
            let remainder = soundingMarks.count - min(6, soundingMarks.count)
            whenText = "Would have sounded \(shown)" + (remainder > 0 ? " and \(remainder) more" : "")
        }

        let levelPx = catalog.chartLevelPrice(for: kind, parameters: params, context: context)
        let rangeZone = catalog.chartRangeZone(for: kind, parameters: params, context: context)
        let overlay = buildOverlayLine(kind: kind, parameters: params, dataset: dataset)
        let subpane = buildSubpane(kind: kind, parameters: params, dataset: dataset)

        return AlertPreviewResult(
            hasCount: true,
            noCountReason: nil,
            counts: counts,
            selectedRule: repeatRule,
            quietMinutes: quiet,
            isTodayOnlySpan: isThreeMinFast,
            spanLabel: spanLabel,
            dateRangeLabel: rangeLabel,
            headerText: headerText,
            wouldHaveSoundedText: whenText,
            barsCaption: "1-hour bars \u{00B7} \(hours.label)",
            displayedOneHourBars: dataset.displayedOneHourBars,
            horizontalLevelPrice: levelPx,
            rangeZoneLow: rangeZone?.low,
            rangeZoneHigh: rangeZone?.high,
            overlayLine: overlay,
            subpane: subpane,
            events: marks
        )
    }

    // MARK: - Event Detectors (alertwin.js parity + T04 Indicators)

    private static func intraBarPath(_ bar: Bar) -> [Double] {
        if bar.close >= bar.open {
            return [bar.open, bar.low, bar.high, bar.close]
        } else {
            return [bar.open, bar.high, bar.low, bar.close]
        }
    }

    private static func detectRawEvents(
        kind: AlertKindId,
        parameters v: AlertParameterValues,
        condition: AlertCondition,
        context: AlertSubjectContext,
        dataset D: AlertPreviewDataset,
        minTick: Double
    ) -> [RawPreviewEvent] {
        switch kind {
        case .risesAbove:
            let lvl = v.number(for: .value) ?? 0
            return levelEvents(D, minTick: minTick, up: true, resetsDaily: false) { _ in lvl }

        case .fallsBelow:
            let lvl = v.number(for: .value) ?? 0
            return levelEvents(D, minTick: minTick, up: false, resetsDaily: false) { _ in lvl }

        case .entersRange:
            let a = v.number(for: .low) ?? 0
            let b = v.number(for: .high) ?? 0
            return rangeEvents(D, low: min(a, b), high: max(a, b), minTick: minTick)

        case .upMoreThanPct:
            let pct = v.number(for: .value) ?? 5.0
            return levelEvents(D, minTick: minTick, up: true, resetsDaily: true) { item in
                guard let prev = D.previousCloseByTradeDate[item.tradeDate] else { return nil }
                return prev * (1.0 + pct / 100.0)
            }

        case .downMoreThanPct:
            let pct = v.number(for: .value) ?? 5.0
            return levelEvents(D, minTick: minTick, up: false, resetsDaily: true) { item in
                guard let prev = D.previousCloseByTradeDate[item.tradeDate] else { return nil }
                return prev * (1.0 - pct / 100.0)
            }

        case .breaksTodayHigh:
            return extremeEvents(D, up: true, minTick: minTick)

        case .breaksTodayLow:
            return extremeEvents(D, up: false, minTick: minTick)

        case .crossesPreviousClose:
            guard let prev = condition.capturedReferencePrice ?? context.quote?.previousClose else { return [] }
            return crossEvents(D, level: prev, minTick: minTick)

        case .fastRise:
            let pct = v.number(for: .value) ?? 1.5
            let win = v.int(for: .windowMinutes, default: 5) ?? 5
            return fastEvents(D, up: true, percent: pct, windowMinutes: win)

        case .fastFall:
            let pct = v.number(for: .value) ?? 1.5
            let win = v.int(for: .windowMinutes, default: 5) ?? 5
            return fastEvents(D, up: false, percent: pct, windowMinutes: win)

        case .pullbackFromHigh:
            let pct = v.number(for: .value) ?? 2.0
            return pullbackEvents(D, fromHigh: true, percent: pct)

        case .bounceFromLow:
            let pct = v.number(for: .value) ?? 2.0
            return pullbackEvents(D, fromHigh: false, percent: pct)

        case .volumeAbove:
            let total = v.number(for: .value) ?? 1e8
            return cumulativeEvents(D, threshold: total, isTurnover: false)

        case .usualFiveMinVolume:
            let multiple = v.number(for: .value) ?? 2.0
            return usualVolumeEvents(D, multiple: multiple)

        case .turnoverAbove:
            let total = v.number(for: .value) ?? 1e9
            return cumulativeEvents(D, threshold: total, isTurnover: true)

        case .movingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let up = (v.choice(for: .direction) == "up")
            let levels = dailyMovingAverageLevels(D, period: n, exponential: false)
            return levelEvents(D, minTick: minTick, up: up, resetsDaily: false) { item in
                levels[item.tradeDate]
            }

        case .exponentialMovingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let up = (v.choice(for: .direction) == "up")
            let levels = dailyMovingAverageLevels(D, period: n, exponential: true)
            return levelEvents(D, minTick: minTick, up: up, resetsDaily: false) { item in
                levels[item.tradeDate]
            }

        case .rsi:
            let up = (v.choice(for: .direction) != "down")
            let threshold = v.number(for: .value) ?? 70.0
            let s = indicatorSeriesBars(D, intervalChoice: v.choice(for: .interval))
            let rsiValues = Indicators.rsi(s.bars, period: 14)
            return crossConstantSeriesEvents(
                seriesBars: s.bars,
                fiveMinuteIndices: s.fiveMinuteIndices,
                displayStartFiveMinuteIndex: D.displayStartFiveMinuteIndex,
                values: rsiValues,
                threshold: threshold,
                up: up
            )

        case .macd:
            let up = (v.choice(for: .direction) != "down")
            let s = indicatorSeriesBars(D, intervalChoice: v.choice(for: .interval))
            let macdPoints = Indicators.macd(s.bars, fast: 12, slow: 26, signal: 9)
            let dif: [Double?] = macdPoints.map { Optional($0.dif) }
            let dea: [Double?] = macdPoints.map { Optional($0.dea) }
            return crossTwoSeriesEvents(
                seriesBars: s.bars,
                fiveMinuteIndices: s.fiveMinuteIndices,
                displayStartFiveMinuteIndex: D.displayStartFiveMinuteIndex,
                first: dif,
                second: dea,
                up: up
            )

        case .bollinger:
            let up = (v.choice(for: .direction) != "down")
            let s = indicatorSeriesBars(D, intervalChoice: v.choice(for: .interval))
            let bb = Indicators.bollinger(s.bars, period: 20, width: 2.0, useSampleStdDev: false)
            var out: [RawPreviewEvent] = []
            var wasTouching = false
            for (idx, bar) in s.bars.enumerated() {
                guard let point = bb[idx] else { continue }
                let touching = up ? (bar.high >= point.upper) : (bar.low <= point.lower)
                let i5 = s.fiveMinuteIndices[idx]
                if touching && !wasTouching && i5 >= D.displayStartFiveMinuteIndex {
                    let px = AlertKindCatalog.roundCents(up ? point.upper : point.lower)
                    out.append(RawPreviewEvent(fiveMinuteIndex: i5, price: px))
                }
                wasTouching = touching
            }
            return out

        case .kdj:
            let up = (v.choice(for: .direction) != "down")
            let s = indicatorSeriesBars(D, intervalChoice: v.choice(for: .interval))
            let kdjPoints = Indicators.kdj(s.bars, period: 9, kSmooth: 3, dSmooth: 3)
            let kSeries: [Double?] = kdjPoints.map { Optional($0.k) }
            let dSeries: [Double?] = kdjPoints.map { Optional($0.d) }
            return crossTwoSeriesEvents(
                seriesBars: s.bars,
                fiveMinuteIndices: s.fiveMinuteIndices,
                displayStartFiveMinuteIndex: D.displayStartFiveMinuteIndex,
                first: kSeries,
                second: dSeries,
                up: up
            )

        case .backToMyCost:
            guard let cost = condition.capturedReferencePrice ?? context.position?.averagePrice else { return [] }
            let last = context.quote?.last ?? cost
            let up = last < cost
            return levelEvents(D, minTick: minTick, up: up, resetsDaily: false) { _ in cost }

        case .positionPnLAbove:
            guard let pos = context.position, pos.quantity != 0 else { return [] }
            let target = v.number(for: .value) ?? 0
            let lvl = pos.averagePrice + target / Double(pos.quantity)
            return levelEvents(D, minTick: minTick, up: pos.quantity > 0, resetsDaily: false) { _ in lvl }

        case .positionPnLBelow:
            guard let pos = context.position, pos.quantity != 0 else { return [] }
            let target = v.number(for: .value) ?? 0
            let lvl = pos.averagePrice + target / Double(pos.quantity)
            return levelEvents(D, minTick: minTick, up: pos.quantity < 0, resetsDaily: false) { _ in lvl }

        case .nearMyStop:
            guard let stop = condition.capturedReferencePrice ?? context.workingStopPrice else { return [] }
            let pct = v.number(for: .value) ?? 1.0
            let isShort = (context.position?.quantity ?? 1) < 0
            let lvl = isShort ? stop * (1.0 - pct / 100.0) : stop * (1.0 + pct / 100.0)
            return levelEvents(D, minTick: minTick, up: isShort, resetsDaily: false) { _ in lvl }

        case .losesMoreThanToday:
            guard let pos = context.position, pos.quantity != 0 else { return [] }
            let loss = v.number(for: .value) ?? 1_000.0
            return levelEvents(D, minTick: minTick, up: pos.quantity < 0, resetsDaily: true) { item in
                guard let prev = D.previousCloseByTradeDate[item.tradeDate] else { return nil }
                return prev - loss / Double(pos.quantity)
            }

        case .stockNearStrike:
            guard let strike = context.subject.contract?.option?.strike else { return [] }
            let pct = v.number(for: .value) ?? 1.0
            let last = context.quote?.last ?? strike
            let up = last < strike
            let lvl = strike * (1.0 + (up ? -1.0 : 1.0) * pct / 100.0)
            return levelEvents(D, minTick: minTick, up: up, resetsDaily: false) { _ in lvl }

        case .stockCrossesBreakeven:
            guard let be = condition.capturedReferencePrice ?? context.optionBreakevenPrice else { return [] }
            return crossEvents(D, level: be, minTick: minTick)

        default:
            return []
        }
    }

    private static func levelEvents(
        _ D: AlertPreviewDataset,
        minTick: Double,
        up: Bool,
        resetsDaily: Bool,
        levelForBar: (AlertPreviewDataset.IndexedFiveMinuteBar) -> Double?
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        var armed: Bool? = nil
        var currentTD: TradeDate? = nil

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            if resetsDaily && item.tradeDate != currentTD {
                armed = nil
            }
            currentTD = item.tradeDate
            guard let level = levelForBar(item) else { continue }
            let bd = AlertKindCatalog.priceRearmBand(forLevel: level, minTick: minTick)
            for p in intraBarPath(item.bar) {
                let met = up ? (p >= level) : (p <= level)
                if armed == nil {
                    armed = !met
                    continue
                }
                if armed == true && met {
                    events.append(RawPreviewEvent(fiveMinuteIndex: i, price: level))
                    armed = false
                } else if armed == false && (up ? (p <= level - bd) : (p >= level + bd)) {
                    armed = true
                }
            }
        }
        return events
    }

    private static func crossEvents(
        _ D: AlertPreviewDataset,
        level: Double,
        minTick: Double
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        let bd = AlertKindCatalog.priceRearmBand(forLevel: level, minTick: minTick)
        var side = 0
        var ready = true

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            for p in intraBarPath(D.fiveMinuteBars[i].bar) {
                let s = (p >= level) ? 1 : -1
                if side == 0 {
                    side = s
                    continue
                }
                if s != side {
                    if ready {
                        events.append(RawPreviewEvent(fiveMinuteIndex: i, price: level))
                        ready = false
                    }
                    side = s
                }
                if !ready && abs(p - level) >= bd {
                    ready = true
                }
            }
        }
        return events
    }

    private static func rangeEvents(
        _ D: AlertPreviewDataset,
        low: Double,
        high: Double,
        minTick: Double
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        let lowBand = AlertKindCatalog.priceRearmBand(forLevel: low, minTick: minTick)
        let highBand = AlertKindCatalog.priceRearmBand(forLevel: high, minTick: minTick)
        var armed: Bool? = nil
        var prevPrice: Double? = nil

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            for p in intraBarPath(D.fiveMinuteBars[i].bar) {
                let inside = (p >= low && p <= high)
                let gappedAcross: Bool
                if let pv = prevPrice {
                    gappedAcross = (pv < low && p > high) || (pv > high && p < low)
                } else {
                    gappedAcross = false
                }
                let met = inside || gappedAcross
                if armed == nil {
                    armed = !met
                } else if armed == true && met {
                    events.append(
                        RawPreviewEvent(
                            fiveMinuteIndex: i,
                            price: inside ? p : (low + high) / 2.0
                        )
                    )
                    armed = false
                } else if armed == false && (p < low - lowBand || p > high + highBand) {
                    armed = true
                }
                prevPrice = p
            }
        }
        return events
    }

    private static func extremeEvents(
        _ D: AlertPreviewDataset,
        up: Bool,
        minTick: Double
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        var currentTD: TradeDate? = nil
        var extreme: Double? = nil
        var armed = true

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            if item.tradeDate != currentTD {
                currentTD = item.tradeDate
                extreme = nil
                armed = true
            }
            guard item.session == .regular else { continue }
            let rangeReadyMinute = (D.schedule.regularOpenMinute(on: item.tradeDate) ?? 570) + 30
            for p in intraBarPath(item.bar) {
                guard let x = extreme else {
                    extreme = p
                    continue
                }
                let beyond = up ? (p > x) : (p < x)
                if beyond && armed && item.minuteOfDayET >= rangeReadyMinute {
                    events.append(RawPreviewEvent(fiveMinuteIndex: i, price: p))
                    armed = false
                }
                if beyond {
                    extreme = p
                } else if !armed {
                    let bd = AlertKindCatalog.priceRearmBand(forLevel: x, minTick: minTick)
                    if up ? (p <= x - bd) : (p >= x + bd) {
                        armed = true
                    }
                }
            }
        }
        return events
    }

    private static func fastEvents(
        _ D: AlertPreviewDataset,
        up: Bool,
        percent: Double,
        windowMinutes: Int
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        let fraction = percent / 100.0

        if windowMinutes == 3 {
            let O = D.todayOneMinuteBars
            guard O.count >= 3, let latestTD = D.displayedTradeDates.last else { return [] }
            var fiveMinLookup: [Int: Int] = [:]
            for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
                let item = D.fiveMinuteBars[i]
                if item.tradeDate == latestTD {
                    fiveMinLookup[item.linearMinuteET - (item.linearMinuteET % 5)] = i
                }
            }
            var wasOn = false
            for i in 2..<O.count {
                let slice = O[(i - 2)...i]
                let move: Double
                if up {
                    let minLow = slice.map(\.bar.low).min() ?? O[i].bar.low
                    move = minLow > 0 ? (O[i].bar.high / minLow - 1.0) : 0.0
                } else {
                    let maxHigh = slice.map(\.bar.high).max() ?? O[i].bar.high
                    move = maxHigh > 0 ? (1.0 - O[i].bar.low / maxHigh) : 0.0
                }
                let isOn = move >= fraction
                if isOn && !wasOn {
                    let slot = O[i].linearMinuteET - (O[i].linearMinuteET % 5)
                    if let j = fiveMinLookup[slot] {
                        events.append(
                            RawPreviewEvent(
                                fiveMinuteIndex: j,
                                price: up ? O[i].bar.high : O[i].bar.low
                            )
                        )
                    }
                }
                wasOn = isOn
            }
            return events
        }

        var wasOn = false
        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            let b = item.bar
            let priorPrice: Double
            if i > 0 && D.fiveMinuteBars[i - 1].tradeDate == item.tradeDate {
                priorPrice = D.fiveMinuteBars[i - 1].bar.close
            } else {
                priorPrice = b.open
            }
            let move: Double
            if up {
                let ref = (b.close >= b.open) ? min(priorPrice, b.low) : priorPrice
                move = ref > 0 ? (b.high / ref - 1.0) : 0.0
            } else {
                let ref = (b.close < b.open) ? max(priorPrice, b.high) : priorPrice
                move = ref > 0 ? (1.0 - b.low / ref) : 0.0
            }
            let isOn = move >= fraction
            if isOn && !wasOn {
                events.append(RawPreviewEvent(fiveMinuteIndex: i, price: up ? b.high : b.low))
            }
            wasOn = isOn
        }
        return events
    }

    private static func pullbackEvents(
        _ D: AlertPreviewDataset,
        fromHigh: Bool,
        percent: Double
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        let fraction = percent / 100.0
        var currentTD: TradeDate? = nil
        var refExtreme: Double? = nil
        var armed = true

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            if item.tradeDate != currentTD {
                currentTD = item.tradeDate
                refExtreme = nil
                armed = true
            }
            for p in intraBarPath(item.bar) {
                if let existing = refExtreme {
                    if fromHigh ? (p > existing) : (p < existing) {
                        refExtreme = p
                    }
                } else {
                    refExtreme = p
                }
                guard let ref = refExtreme else { continue }
                let level = fromHigh ? ref * (1.0 - fraction) : ref * (1.0 + fraction)
                if armed && (fromHigh ? (p <= level) : (p >= level)) {
                    events.append(
                        RawPreviewEvent(
                            fiveMinuteIndex: i,
                            price: AlertKindCatalog.roundCents(level)
                        )
                    )
                    armed = false
                } else if !armed {
                    let halfBack = fromHigh ? ref * (1.0 - fraction / 2.0) : ref * (1.0 + fraction / 2.0)
                    if fromHigh ? (p >= halfBack) : (p <= halfBack) {
                        armed = true
                    }
                }
            }
        }
        return events
    }

    private static func cumulativeEvents(
        _ D: AlertPreviewDataset,
        threshold: Double,
        isTurnover: Bool
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        var currentTD: TradeDate? = nil
        var runningTotal = 0.0
        var firedToday = false

        for i in 0..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            if item.tradeDate != currentTD {
                currentTD = item.tradeDate
                runningTotal = 0.0
                firedToday = false
            }
            let b = item.bar
            if isTurnover {
                let typical = (b.open + b.high + b.low + b.close) / 4.0
                runningTotal += Double(b.volume) * typical
            } else {
                runningTotal += Double(b.volume)
            }
            if !firedToday && runningTotal >= threshold {
                firedToday = true
                if i >= D.displayStartFiveMinuteIndex {
                    events.append(RawPreviewEvent(fiveMinuteIndex: i, price: nil))
                }
            }
        }
        return events
    }

    private static func usualVolumeEvents(
        _ D: AlertPreviewDataset,
        multiple: Double
    ) -> [RawPreviewEvent] {
        var events: [RawPreviewEvent] = []
        var wasOn = false

        for i in D.displayStartFiveMinuteIndex..<D.fiveMinuteBars.count {
            let item = D.fiveMinuteBars[i]
            let vol = Double(item.bar.volume)
            let meanOtherDays: Double
            if let slot = D.usualSlotTotals[item.minuteOfDayET], slot.count > 1 {
                meanOtherDays = (slot.totalVolume - vol) / Double(slot.count - 1)
            } else {
                meanOtherDays = 0.0
            }
            let isOn = meanOtherDays > 0 && vol >= multiple * meanOtherDays
            if isOn && !wasOn {
                events.append(RawPreviewEvent(fiveMinuteIndex: i, price: nil))
            }
            wasOn = isOn
        }
        return events
    }

    private static func dailyMovingAverageLevels(
        _ D: AlertPreviewDataset,
        period: Int,
        exponential: Bool
    ) -> [TradeDate: Double] {
        let n = max(2, period)
        let closes = D.dailyBars.map(\.close)
        let emaSeries = exponential ? Indicators.ema(closes, period: n) : []
        var result: [TradeDate: Double] = [:]

        for td in D.allTradeDates {
            guard let dailyIdx = D.dailyIndexByTradeDate[td], dailyIdx >= n else {
                continue
            }
            if exponential {
                result[td] = emaSeries[dailyIdx - 1]
            } else {
                var sum = 0.0
                for j in (dailyIdx - n + 1)..<dailyIdx {
                    sum += closes[j]
                }
                result[td] = sum / Double(n - 1)
            }
        }
        return result
    }

    private static func indicatorSeriesBars(
        _ D: AlertPreviewDataset,
        intervalChoice: String?
    ) -> (bars: [Bar], fiveMinuteIndices: [Int]) {
        if intervalChoice == "5m" {
            return (
                D.fiveMinuteBars.map(\.bar),
                Array(0..<D.fiveMinuteBars.count)
            )
        } else {
            return (
                D.oneHourBars.map(\.bar),
                D.oneHourBars.map(\.lastFiveMinuteIndex)
            )
        }
    }

    private static func crossConstantSeriesEvents(
        seriesBars: [Bar],
        fiveMinuteIndices: [Int],
        displayStartFiveMinuteIndex: Int,
        values: [Double?],
        threshold: Double,
        up: Bool
    ) -> [RawPreviewEvent] {
        guard seriesBars.count >= 2 else { return [] }
        var events: [RawPreviewEvent] = []
        for i in 1..<seriesBars.count {
            guard let x0 = values[i - 1],
                  let x1 = values[i],
                  fiveMinuteIndices[i] >= displayStartFiveMinuteIndex else {
                continue
            }
            let crossed = up ? (x0 <= threshold && x1 > threshold) : (x0 >= threshold && x1 < threshold)
            if crossed {
                events.append(RawPreviewEvent(fiveMinuteIndex: fiveMinuteIndices[i], price: seriesBars[i].close))
            }
        }
        return events
    }

    private static func crossTwoSeriesEvents(
        seriesBars: [Bar],
        fiveMinuteIndices: [Int],
        displayStartFiveMinuteIndex: Int,
        first: [Double?],
        second: [Double?],
        up: Bool
    ) -> [RawPreviewEvent] {
        guard seriesBars.count >= 2 else { return [] }
        var events: [RawPreviewEvent] = []
        for i in 1..<seriesBars.count {
            guard let x0 = first[i - 1],
                  let x1 = first[i],
                  let y0 = second[i - 1],
                  let y1 = second[i],
                  fiveMinuteIndices[i] >= displayStartFiveMinuteIndex else {
                continue
            }
            let crossed = up ? (x0 <= y0 && x1 > y1) : (x0 >= y0 && x1 < y1)
            if crossed {
                events.append(RawPreviewEvent(fiveMinuteIndex: fiveMinuteIndices[i], price: seriesBars[i].close))
            }
        }
        return events
    }

    // MARK: - Repeat Rule Filtering & Chart Overlays

    private static func soundingPositions(
        rawEvents: [RawPreviewEvent],
        rule: AlertRepeatRule,
        quietMinutes: Int,
        dataset D: AlertPreviewDataset
    ) -> Set<Int> {
        var selectedPositions = Set<Int>()
        var lastSoundMinute = Int.min / 2
        var soundedDays = Set<TradeDate>()

        for (pos, ev) in rawEvents.enumerated() {
            let b = D.fiveMinuteBars[ev.fiveMinuteIndex]
            let shouldSound: Bool
            switch rule {
            case .onlyOnce:
                shouldSound = selectedPositions.isEmpty
            case .onceADay:
                shouldSound = !soundedDays.contains(b.tradeDate)
            case .everyTime:
                shouldSound = (b.linearMinuteET - lastSoundMinute) >= quietMinutes
            }
            if shouldSound {
                selectedPositions.insert(pos)
                lastSoundMinute = b.linearMinuteET
                soundedDays.insert(b.tradeDate)
            }
        }
        return selectedPositions
    }

    private static func filterEvents(
        _ rawEvents: [RawPreviewEvent],
        rule: AlertRepeatRule,
        quietMinutes: Int,
        dataset D: AlertPreviewDataset
    ) -> [RawPreviewEvent] {
        let positions = soundingPositions(rawEvents: rawEvents, rule: rule, quietMinutes: quietMinutes, dataset: D)
        return rawEvents.enumerated().compactMap { positions.contains($0.offset) ? $0.element : nil }
    }

    private static func buildOverlayLine(
        kind: AlertKindId,
        parameters v: AlertParameterValues,
        dataset D: AlertPreviewDataset
    ) -> [Double?] {
        guard !D.oneHourBars.isEmpty, D.displayStartOneHourIndex < D.oneHourBars.count else {
            return []
        }
        switch kind {
        case .movingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let map = dailyMovingAverageLevels(D, period: n, exponential: false)
            return D.oneHourBars[D.displayStartOneHourIndex...].map { map[$0.tradeDate] }
        case .exponentialMovingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let map = dailyMovingAverageLevels(D, period: n, exponential: true)
            return D.oneHourBars[D.displayStartOneHourIndex...].map { map[$0.tradeDate] }
        case .bollinger:
            let up = (v.choice(for: .direction) != "down")
            let allHours = D.oneHourBars.map(\.bar)
            let bb = Indicators.bollinger(allHours, period: 20, width: 2.0, useSampleStdDev: false)
            return Array(bb[D.displayStartOneHourIndex...]).map { point in
                guard let point else { return nil }
                return up ? point.upper : point.lower
            }
        default:
            return []
        }
    }

    private static func buildSubpane(
        kind: AlertKindId,
        parameters v: AlertParameterValues,
        dataset D: AlertPreviewDataset
    ) -> AlertPreviewSubpane? {
        let intervalChoice = v.choice(for: .interval) ?? "1h"
        let s = indicatorSeriesBars(D, intervalChoice: intervalChoice)
        guard !s.bars.isEmpty else { return nil }
        guard let startIdx = s.fiveMinuteIndices.firstIndex(where: { $0 >= D.displayStartFiveMinuteIndex }) else {
            return nil
        }
        let hourCoords = s.fiveMinuteIndices[startIdx...].map { i5 in
            max(0, D.hourIndexByFiveMinuteIndex[i5] - D.displayStartOneHourIndex)
        }

        switch kind {
        case .rsi:
            let rsiFull = Indicators.rsi(s.bars, period: 14)
            let threshold = v.number(for: .value) ?? 70.0
            return AlertPreviewSubpane(
                title: "RSI 14",
                lines: [Array(rsiFull[startIdx...])],
                displayedOneHourIndices: hourCoords,
                referenceLevels: [threshold],
                fixedMinimum: 0,
                fixedMaximum: 100
            )
        case .macd:
            let macdFull = Indicators.macd(s.bars, fast: 12, slow: 26, signal: 9)
            let difSlice = macdFull[startIdx...].map { Optional($0.dif) }
            let deaSlice = macdFull[startIdx...].map { Optional($0.dea) }
            return AlertPreviewSubpane(
                title: "MACD 12, 26, 9",
                lines: [difSlice, deaSlice],
                displayedOneHourIndices: hourCoords,
                referenceLevels: [0]
            )
        case .kdj:
            let kdjFull = Indicators.kdj(s.bars, period: 9, kSmooth: 3, dSmooth: 3)
            let kSlice = kdjFull[startIdx...].map { Optional($0.k) }
            let dSlice = kdjFull[startIdx...].map { Optional($0.d) }
            return AlertPreviewSubpane(
                title: "KDJ 9, 3, 3",
                lines: [kSlice, dSlice],
                displayedOneHourIndices: hourCoords,
                referenceLevels: [20, 80],
                fixedMinimum: 0,
                fixedMaximum: 100
            )
        default:
            return nil
        }
    }
}
