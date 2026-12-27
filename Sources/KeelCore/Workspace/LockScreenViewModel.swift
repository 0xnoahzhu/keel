import Foundation
import KeelDomain
import KeelStorage

// MARK: - Chart

/// The picture on the lock screen: 15-minute candles of one stock, its last price, and now (`LOCK6-IB.md`, `lock.js`).
///
/// The last candle always stands at the same place, and the past runs to the left as far as it fits. Now is on the last
/// candle and moves away from it only while no new candles come: that gap is the only sign of a lost connection.
public struct LockChart: Sendable, Hashable {
    public static let barSpacing: Double = 16
    public static let bodyWidth: Double = 8
    /// Above the highest and below the lowest visible price.
    static let priceInset: Double = 40
    /// Room for the hours to come, right of the last candle.
    static let futureWidth: Double = 258
    static let barSeconds: Double = 900

    public struct Candle: Sendable, Hashable {
        public let x: Double
        public let wickTop: Double
        public let bodyTop: Double
        public let bodyBottom: Double
        public let wickBottom: Double
        public let isRising: Bool
    }

    /// A line of the grid with its label. The label is empty where a tag would cover it.
    public struct Mark: Sendable, Hashable {
        public let position: Double
        public let text: String
    }

    public let candles: [Candle]
    public let prices: [Mark]
    public let hours: [Mark]
    /// The dashed line and its tag, in a neutral color.
    public let lastPrice: Mark?
    /// No line keeps the last price up to date: its tag is paler.
    public var isStanding = false
    /// `Frozen`, under a price that stands still (A117). Without a quote the tag names the close of the last candle.
    public var standingWord: String?
    /// Since when and why, for the help tag and for VoiceOver.
    public var standingHelp: String?
    /// The line at now and its tag on the time axis: the only clock of the screen.
    public let now: Mark
    /// The display clock used for axis ticks and the `Now` tag (`A162`).
    public let clock: ShownClock
    /// True only when the displayed span includes a weekend block (`A196`).
    public let hasWeekendBlock: Bool

    /// `lastPrice` closes the last candle while that candle runs, so the chart shows the price that the rest of the app shows; a price of a
    /// later time has only its line and its tag (`A91`, `A101`).
    public init(
        bars: [Bar], lastPrice: Double?, closesLastCandle: Bool = true, now date: Date, width: Double, height: Double,
        clock: ShownClock = .default,
        dayName: (TradeDate) -> String = { $0.shortLabel }
    ) {
        self.init(
            bars: bars, lastPrice: lastPrice, closesLastCandle: closesLastCandle, now: date, width: width, height: height,
            schedule: .usEquities,
            clock: clock,
            blockName: { block, short in
                switch block {
                case .tradeDate(let day): return dayName(day)
                case .weekend: return short ? block.shortLabel : block.label
                }
            }
        )
    }

    public init(
        bars: [Bar], lastPrice: Double?, closesLastCandle: Bool = true, now date: Date, width: Double, height: Double,
        schedule: SessionSchedule,
        clock: ShownClock = .default,
        weekday: (TradeDate.Weekday) -> String = { $0.shortName },
        blockName: (ChartDayBlock, Bool) -> String
    ) {
        self.clock = clock
        let lastX = max(width - min(Self.futureWidth, width * 0.2), Self.bodyWidth)
        let visible = bars.suffix(Int((lastX - Self.barSpacing / 2) / Self.barSpacing) + 1)
        let current = Self.slot(of: date)
        let newest = visible.last.map { Self.slot(of: $0.timestamp) } ?? current
        let slotsSince = max(0, (current - newest) / Self.barSeconds)
        // Long after the last candle the tag waits at the right edge.
        let nowX = min(lastX + slotsSince * Self.barSpacing, max(lastX, width - Self.priceInset))
        now = Mark(position: nowX, text: LockClockDisplay.format(date: date, clock: clock).accessibilityLabel)
        let resolvedHours = Self.hourMarks(
            visible: Array(visible), newest: newest, lastX: lastX, nowX: nowX, width: width,
            schedule: schedule, clock: clock, weekday: weekday, blockName: blockName
        )
        hours = resolvedHours.marks
        hasWeekendBlock = resolvedHours.hasWeekend

        guard let newestBar = visible.last else {
            candles = []
            prices = []
            self.lastPrice = nil
            return
        }

        let last = lastPrice ?? newestBar.close
        let lowest = visible.map(\.low).reduce(last, min)
        let highest = visible.map(\.high).reduce(last, max)
        // A stock that has not moved gets a line through the middle.
        let span = max(highest - lowest, highest * 0.002)
        let low = (lowest + highest - span) / 2
        let plotHeight = height - 2 * Self.priceInset
        func y(_ price: Double) -> Double { height - Self.priceInset - (price - low) / span * plotHeight }
        func price(at y: Double) -> Double { low + (height - Self.priceInset - y) / plotHeight * span }

        candles = visible.enumerated().map { index, bar in
            let isNewest = index == visible.count - 1
            let close = isNewest && closesLastCandle && newest >= current ? last : bar.close
            var bodyTop = y(max(bar.open, close))
            var bodyBottom = y(min(bar.open, close))
            if bodyBottom - bodyTop < 1 {
                bodyTop = (bodyTop + bodyBottom - 1) / 2
                bodyBottom = bodyTop + 1
            }
            return Candle(
                x: lastX - Double(visible.count - 1 - index) * Self.barSpacing,
                wickTop: min(y(max(bar.high, close)), bodyTop),
                bodyTop: bodyTop,
                bodyBottom: bodyBottom,
                wickBottom: max(y(min(bar.low, close)), bodyBottom),
                isRising: close >= bar.open
            )
        }

        let lastY = y(last)
        self.lastPrice = Mark(position: lastY, text: KeelFormat.price(last))
        let ticks = ChartGeometry.niceTicks(min: price(at: height - 12), max: price(at: 10), targetCount: max(2, Int((height - 22) / 72)))
        prices = ticks.ticks.map { tick in
            let position = y(tick)
            return Mark(position: position, text: abs(position - lastY) < 15 ? "" : KeelFormat.decimal(tick, decimals: KeelFormat.priceDecimals(last)))
        }
    }

    private static func slot(of date: Date) -> Double {
        (date.timeIntervalSince1970 / barSeconds).rounded(.down) * barSeconds
    }

    /// Every second hour, on the left edge of its candle, and with the name of its day or weekend where a block begins (`A196`).
    /// Without a weekend block the original NY 12-hour rules run verbatim; non-default clocks align ticks to the chosen zone (`A162`).
    private static func hourMarks(
        visible: [Bar], newest: Double, lastX: Double, nowX: Double, width: Double,
        schedule: SessionSchedule, clock: ShownClock,
        weekday: (TradeDate.Weekday) -> String,
        blockName: (ChartDayBlock, Bool) -> String
    ) -> (marks: [Mark], hasWeekend: Bool) {
        let past = visible.isEmpty
            ? (0...Int(lastX / barSpacing)).map { newest - Double($0) * barSeconds }.reversed()
            : visible.map { slot(of: $0.timestamp) }
        let future = (0..<Int((width - lastX) / barSpacing) + 1).map { newest + Double($0 + 1) * barSeconds }
        let slots = past + future
        var hasWeekend = false
        if schedule.profile == .usEquities && schedule.hasEarlySession {
            for seconds in slots {
                if ChartDayBlock.of(wallTime: EasternWallTime(date: Date(timeIntervalSince1970: seconds)), schedule: schedule).isWeekend {
                    hasWeekend = true
                    break
                }
            }
        }
        if !hasWeekend && clock.isDefault {
            var before: TradeDate?
            let marks = slots.enumerated().compactMap { index, seconds -> Mark? in
                let wall = EasternWallTime(date: Date(timeIntervalSince1970: seconds))
                let (minute, day) = (wall.minuteOfDay, schedule.tradeDate(wallTime: wall))
                defer { before = day }
                let isNewDay = before != nil && before != day
                let x = lastX + Double(index - past.count + 1) * barSpacing - barSpacing / 2
                guard minute % 120 == 0 || isNewDay, (0...width).contains(x) else { return nil }
                let text = isNewDay ? blockName(.tradeDate(day), false) : KeelFormat.timeOfDay(minute: minute).replacingOccurrences(of: ":00", with: "")
                return Mark(position: x, text: abs(x - nowX) < 64 ? "" : text)
            }
            return (marks, false)
        }
        var before: ChartDayBlock?
        var prevLocalEpochDay: Int?
        var markedMidnightForLocalDay: Int?
        struct Candidate {
            let x: Double
            let text: String
            let shortText: String?
            let isMajor: Bool
        }
        var candidates: [Candidate] = []
        for (index, seconds) in slots.enumerated() {
            let instant = Date(timeIntervalSince1970: seconds)
            let wall = EasternWallTime(date: instant)
            let block: ChartDayBlock = hasWeekend
                ? ChartDayBlock.of(wallTime: wall, schedule: schedule)
                : .tradeDate(schedule.tradeDate(wallTime: wall))
            defer { before = block }
            let isNewBlock = before != nil && before != block
            let local = clock.isDefault ? nil : clock.wallTime(of: instant)
            let localEpochDay: Int? = local == nil ? nil : clock.localEpochDay(of: instant)
            let crossedMidnight = !clock.isNewYork
                && prevLocalEpochDay != nil
                && localEpochDay != prevLocalEpochDay
            if let localEpochDay {
                if isNewBlock {
                    // Start of a new market block resets the midnight badge tracker for the new day.
                    markedMidnightForLocalDay = localEpochDay
                }
                prevLocalEpochDay = localEpochDay
            }
            let x = lastX + Double(index - past.count + 1) * barSpacing - barSpacing / 2
            let minute = local?.minuteOfDay ?? wall.minuteOfDay
            let isRepeated = !clock.isDefault && clock.isRepeatedFallBackHour(at: instant)
            let onHourMark = (minute % 120 == 0 && !isRepeated)
            guard onHourMark || isNewBlock, (0...width).contains(x) else { continue }
            let text: String
            if isNewBlock {
                text = blockName(block, false)
            } else if clock.isDefault {
                text = KeelFormat.timeOfDay(minute: minute).replacingOccurrences(of: ":00", with: "")
            } else {
                let showWeekday: Bool
                if !clock.isNewYork, let localEpochDay,
                   (crossedMidnight || markedMidnightForLocalDay != localEpochDay) && markedMidnightForLocalDay != nil {
                    showWeekday = true
                    markedMidnightForLocalDay = localEpochDay
                } else {
                    if let localEpochDay, markedMidnightForLocalDay == nil {
                        markedMidnightForLocalDay = localEpochDay
                    }
                    showWeekday = false
                }
                text = clock.tick(of: instant, showWeekday: showWeekday, weekday: weekday)
            }
            let shortText: String? = isNewBlock && block.isWeekend ? blockName(block, true) : nil
            let clearNow = max(64.0, HorizontalAxisTag.estimatedWidth(for: text, horizontalPadding: 6.0) * 0.5 + 36.0)
            let shown: String
            if abs(x - nowX) >= clearNow {
                shown = text
            } else if let shortText, abs(x - nowX) >= max(64.0, HorizontalAxisTag.estimatedWidth(for: shortText, horizontalPadding: 6.0) * 0.5 + 36.0) {
                shown = shortText
            } else {
                shown = ""
            }
            candidates.append(Candidate(x: x, text: shown, shortText: shortText, isMajor: isNewBlock))
        }
        // De-collide from newest back so the newest block keeps its label and wider labels never overlap a neighbor.
        var placed: [(x: Double, halfW: Double)] = []
        var result: [Mark] = Array(repeating: Mark(position: 0, text: ""), count: candidates.count)
        for idx in candidates.indices.reversed() {
            let c = candidates[idx]
            guard !c.text.isEmpty else {
                result[idx] = Mark(position: c.x, text: "")
                continue
            }
            func fits(_ label: String) -> Double? {
                let hw = HorizontalAxisTag.estimatedWidth(for: label, horizontalPadding: 6.0) * 0.5
                guard placed.allSatisfy({ abs($0.x - c.x) >= $0.halfW + hw + 6.0 }) else { return nil }
                return hw
            }
            if let hw = fits(c.text) {
                placed.append((c.x, hw))
                result[idx] = Mark(position: c.x, text: c.text)
            } else if let short = c.shortText, short != c.text, let hw = fits(short) {
                placed.append((c.x, hw))
                result[idx] = Mark(position: c.x, text: short)
            } else {
                result[idx] = Mark(position: c.x, text: "")
            }
        }
        return (result, hasWeekend)
    }
}

// MARK: - Presentation Values

public struct LockMessageLine: Sendable, Hashable {
    public let text: String
    public let tone: LockMessageTone
}

/// The question behind `Forgot PIN?`.
public struct LockResetForm: Sendable, Hashable {
    public let title: String
    public let text: String
    /// Markdown: the verb is bold.
    public let clears: String
    /// Markdown: the verb is bold.
    public let keeps: String
    public let fieldLabel: String
    public let typedText: String
    public let cancelTitle: String
    public let submitTitle: String
    public let canSubmit: Bool
}

// MARK: - Lock Screen

/// State and presentation of the lock screen: one stock's candles, the six PIN places, Touch ID, and the way to reset Keel
/// (`LOCK-SPEC.md`, `lock.js`).
///
/// The screen gives no state away: no connection, account, order, or alert. `LockManager` holds the rules; this type asks it
/// for the time, fetches the candles while Keel is locked, and puts everything in the user's language.
@MainActor
public final class LockScreenViewModel {
    static let barCount = 160
    static let retrySeconds: Double = 60

    public let store: KeelStore
    public var onChange: (@MainActor () -> Void)?
    /// Fired once when the one-shot lock-screen candle snapshot finishes while the main window is minimized (`A173`).
    public var onHiddenSnapshotReady: (@MainActor () -> Void)?

    private struct Series {
        let symbol: String
        let contract: Contract?
        /// The candles the disk kept, shown until IB answers.
        var keptBars: [Bar]
        var hasLoadedDiskCache: Bool = false
        var nextRequest: Date?
        /// The start of the last candle the disk has.
        var newestKept: Date?

        var key: MarketBarSeriesKey? {
            contract.map { MarketBarSeriesKey(contract: $0, interval: .minute15, extendedHours: true, isLive: true) }
        }

        var snapshotKey: MarketBarSeriesKey? {
            contract.map { MarketBarSeriesKey(contract: $0, interval: .minute15, extendedHours: true, isLive: false) }
        }
    }

    private var series: Series?
    private var preparedHiddenLockSymbol: String?
    private var isUpdatingSeries = false
    private var needsSeriesUpdate = false
    private var isAskingTouchID = false
    private var lastActivity: Date?
    private var lastActivityUptime: TimeInterval?
    private var timer: Task<Void, Never>?
    private var timerGeneration: UInt64 = 0
    private var observerId: UUID?
    private var seenObserverId: UUID?
    private var isRunning = false
    private var lastObservedScheduleKey: (isLocked: Bool, isSeen: Bool, hasPIN: Bool, timeout: AutoLockTimeoutChoice, lockout: Int)?

    /// True when the lock screen's clock/idle/lockout sleep task is currently running.
    public var hasActiveTimer: Bool { timer != nil }

    public init(store: KeelStore) {
        self.store = store
    }

    private var state: LockState? { store.lockState }
    private var localizer: Localizer { store.localizer }

    private func text(_ key: String, _ values: [String: String] = [:]) -> String {
        localizer.slotted("lock.\(key)", values)
    }

    /// Seconds of the transition into the app. Unlocking goes straight to where the person was.
    public static func openingDuration(reducesMotion: Bool) -> Double {
        reducesMotion ? 0 : 0.45
    }

    /// Synchronously prepares `series` with already-known market data so an immediate lock flush on a minimized
    /// main window has the active symbol and any in-memory candles before async loading finishes (`A173`).
    public func prepareImmediateLockDisplay() {
        guard store.isLocked, let wanted = state?.activeSymbol else { return }
        if series?.symbol != wanted {
            series = Series(symbol: wanted, contract: store.lockStockContract(forSymbol: wanted), keptBars: [], hasLoadedDiskCache: false)
        }
    }

    // MARK: Time

    /// Follows the lock and the clock until `stop()`.
    /// Sleeps only until the next real deadline (idle-lock timeout, minute boundary on a visible lock screen, or lockout tick).
    public func start() {
        guard !isRunning else { return }
        isRunning = true
        observerId = store.addObserver(isVisible: { true }, restsWithMainWindow: false) { [weak self] in
            guard let self else { return }
            let wantsSeries = self.store.isLocked && self.store.isMainWindowSeen
            let wantsHiddenSnapshot = self.store.isLocked && !self.store.isMainWindowSeen
                && self.preparedHiddenLockSymbol != self.state?.activeSymbol
            if (wantsSeries && (self.series == nil || self.series?.symbol != self.state?.activeSymbol || self.series?.hasLoadedDiskCache != true || self.hasBarsToKeep))
                || wantsHiddenSnapshot
                || (!self.store.isLocked && (self.series != nil || self.preparedHiddenLockSymbol != nil)) {
                Task { await self.updateSeries() }
            }
            let key = self.currentScheduleKey()
            let prev = self.lastObservedScheduleKey
            if prev.map({ $0 != key }) ?? true {
                // Unlocking or setting an initial PIN resets LockManager.lastActivityAt; keep the idle deadline in sync.
                if (prev?.isLocked == true && !key.isLocked) || (prev?.hasPIN == false && key.hasPIN) {
                    self.lastActivityUptime = self.store.clock.uptime
                }
                self.lastObservedScheduleKey = key
                self.rescheduleTimer(immediateTickIfVisibleLock: key.isLocked && key.isSeen)
            }
        }
        seenObserverId = store.addMainWindowSeenObserver { [weak self] isSeen in
            self?.mainWindowSeenChanged(isSeen)
        }
        lastActivityUptime = store.clock.uptime
        lastObservedScheduleKey = currentScheduleKey()
        rescheduleTimer(immediateTickIfVisibleLock: store.isLocked && store.isMainWindowSeen)
        if store.isLocked && !store.isMainWindowSeen {
            Task { await self.updateSeries() }
        }
    }

    public func stop() async {
        isRunning = false
        timer?.cancel()
        timer = nil
        lastObservedScheduleKey = nil
        preparedHiddenLockSymbol = nil
        observerId.map(store.removeObserver)
        observerId = nil
        seenObserverId.map(store.removeMainWindowSeenObserver)
        seenObserverId = nil
        releaseSeries()
    }

    /// Reacts synchronously when the main window hides or returns into sight so the lock screen's very first frame
    /// shows fresh clock, lockout countdown, and kept candles immediately (`A138`).
    private func mainWindowSeenChanged(_ isSeen: Bool) {
        let key = currentScheduleKey()
        lastObservedScheduleKey = key
        guard store.isLocked else {
            rescheduleTimer(immediateTickIfVisibleLock: false)
            return
        }
        if isSeen {
            if series != nil, series?.symbol == state?.activeSymbol, series?.hasLoadedDiskCache == true {
                needSeries()
            } else {
                Task { await self.updateSeries() }
            }
            onChange?()
            rescheduleTimer(immediateTickIfVisibleLock: true)
        } else {
            // Release live broker subscriptions while hidden, keep `series` and its cached bars in memory for instant return.
            store.market.release(.lockScreen)
            timer?.cancel()
            timer = nil
            if let wanted = state?.activeSymbol, series?.symbol == wanted, fetchedBars != nil {
                preparedHiddenLockSymbol = wanted
            } else if preparedHiddenLockSymbol != state?.activeSymbol {
                Task { await self.updateSeries() }
            }
        }
    }

    private var liveRemainingLockoutSeconds: Int {
        guard let until = state?.lockoutUntil else { return 0 }
        return max(0, Int(ceil(until.timeIntervalSince(store.clock.now))))
    }

    private func currentScheduleKey() -> (isLocked: Bool, isSeen: Bool, hasPIN: Bool, timeout: AutoLockTimeoutChoice, lockout: Int) {
        (
            isLocked: store.isLocked,
            isSeen: store.isMainWindowSeen,
            hasPIN: state?.hasPIN ?? false,
            timeout: state?.autoLockTimeout ?? store.settings.autoLockTimeout,
            lockout: liveRemainingLockoutSeconds
        )
    }

    /// Computes when the lock timer genuinely needs to wake next, or `nil` when nothing is moving.
    private func nextWakeDelay() -> Duration? {
        if store.isLocked {
            // While locked and hidden/occluded, nothing on screen needs a clock tick or chart poll.
            guard store.isMainWindowSeen else { return nil }
            if liveRemainingLockoutSeconds > 0 {
                return .seconds(1)
            }
            let nowEpoch = store.clock.now.timeIntervalSince1970
            let secondsIntoMinute = Int(floor(nowEpoch)) % 60
            let waitSecs = max(1, 60 - (secondsIntoMinute < 0 ? secondsIntoMinute + 60 : secondsIntoMinute))
            return .seconds(waitSecs)
        }
        guard let s = state, s.hasPIN, let timeoutSecs = s.autoLockTimeout.durationSeconds else {
            return nil
        }
        let elapsed = lastActivityUptime.map { max(0, store.clock.uptime - $0) } ?? 0
        let remaining = max(1.0, timeoutSecs - elapsed)
        return .seconds(remaining)
    }

    private func rescheduleTimer(immediateTickIfVisibleLock: Bool) {
        timer?.cancel()
        timer = nil
        timerGeneration &+= 1
        guard isRunning else { return }
        guard immediateTickIfVisibleLock || nextWakeDelay() != nil else { return }
        let generation = timerGeneration
        let clock = store.clock
        timer = Task { [weak self] in
            defer {
                if self?.timerGeneration == generation {
                    self?.timer = nil
                }
            }
            if immediateTickIfVisibleLock {
                guard await self?.tick() != nil else { return }
            }
            while !Task.isCancelled {
                guard let self else { return }
                guard let delay = self.nextWakeDelay() else { return }
                do {
                    try await clock.sleep(for: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await self.tick()
            }
        }
    }

    /// Checks the clock, lockout countdown, idle auto-lock, and lock-screen candles when due.
    public func tick() async {
        await store.updateLock { try await $0.state() }
        if store.isLocked && store.isMainWindowSeen {
            await updateSeries()
        }
    }

    /// A key press or a movement of the pointer in the open app: the idle time starts again.
    public func noteActivity() async {
        let now = store.clock.now
        if let lastActivity, (0..<1).contains(now.timeIntervalSince(lastActivity)) { return }
        lastActivity = now
        lastActivityUptime = store.clock.uptime
        await store.updateLock { lock in
            try await lock.recordUserActivity()
            return try await lock.state()
        }
        if isRunning, !store.isLocked {
            rescheduleTimer(immediateTickIfVisibleLock: false)
        }
    }

    private func change(_ action: @MainActor (LockManager) async throws -> LockState) async {
        await store.updateLock(action)
        await updateSeries()
        onChange?()
    }

    // MARK: Header

    public var title: String { localizer.string("app.name") }

    /// `Friday, December 4` (in the chosen time zone, `A162`).
    public var dateText: String {
        let shownDate = localizer.clock.isNewYork
            ? EasternWallTime(date: store.clock.now).calendarDate
            : localizer.clock.wallTime(of: store.clock.now).date
        return WorkspaceDayNames(language: localizer.language).longWeekdayAndDate(shownDate)
    }

    // MARK: PIN

    public var cells: [LockPinCellState] { state?.cells ?? [] }
    /// True while the places take nothing: during the wait, and while Touch ID asks.
    public var areCellsInert: Bool {
        guard let state else { return true }
        if state.lockoutUntil != nil, liveRemainingLockoutSeconds == 0 {
            return state.isAuthenticatingBiometrics || isAskingTouchID || state.isPINUnreadable
        }
        return state.areCellsInert
    }
    /// True after a wrong PIN until `endShake()` or the next character.
    public var isShaking: Bool { state?.isShaking ?? false }
    public var cellsLabel: String { text("message.prompt") }
    /// `2 of 6 entered`: how many characters are there, never which.
    public var cellsValue: String {
        text("cells.value", ["n": String(cells.count(where: \.isFilled)), "total": String(max(cells.count, 6))])
    }

    public func endShake() async {
        await change { try await $0.clearShakeAnimation() }
    }

    /// The one line under the places (evaluates lockout countdown live against `store.clock.now` for fresh first frames).
    public var message: LockMessageLine {
        let message = state?.message ?? .prompt
        let line: String
        var tone = message.tone
        switch message {
        case .lockout:
            let remaining = liveRemainingLockoutSeconds
            if remaining > 0 {
                line = text("message.lockout", ["t": LockMessage.formatCountdown(remaining)])
            } else {
                line = text("message.prompt")
                tone = LockMessage.prompt.tone
            }
        case .incorrectPIN: line = text("message.incorrect")
        case .capsLockOn: line = text("message.capsLock")
        case .spacesNotAllowed: line = text("message.spaces")
        case .biometricFailed: line = text("message.touchID")
        case .prompt: line = text("message.prompt")
        case .unreadable: line = text("message.unreadable")
        case .notReset: line = text("message.notReset")
        }
        return LockMessageLine(text: line, tone: tone)
    }

    /// Every key while Keel is locked. Characters go to the places wherever the keyboard focus is.
    public func handleKey(_ event: KeyInputEvent) async {
        let presses = event.key == .return || event.key == .space
        if presses, isFocused(.touchID), !isResetOpen, event.modifiers.isDisjoint(with: [.command, .control, .option]) {
            await unlockWithTouchID()
            return
        }
        _ = await store.handleKeyEvent(event)
        await updateSeries()
        onChange?()
    }

    public func isFocused(_ control: LockControlFocus) -> Bool {
        state?.focusedControl == control
    }

    // MARK: Touch ID

    public var showsTouchID: Bool { state?.showTouchIDButton ?? false }
    public var isTouchIDEnabled: Bool { !isAskingTouchID && state?.isTouchIDEnabled ?? false }
    /// macOS waits for the finger.
    public var isAskingForFinger: Bool { isAskingTouchID }
    /// While the file of the PIN cannot be read, the same button reads it again.
    public var readsPINAgain: Bool { state?.isPINUnreadable ?? false }
    public var touchIDTitle: String {
        text(readsPINAgain ? "tryAgain" : isAskingTouchID ? "touchID.asking" : "touchID")
    }

    /// macOS asks for the finger only after a press of this button.
    public func unlockWithTouchID() async {
        guard isTouchIDEnabled else { return }
        guard !readsPINAgain else { return await change { try await $0.readPINAgain() } }
        isAskingTouchID = true
        onChange?()
        _ = await store.unlockWithTouchID()
        isAskingTouchID = false
        await updateSeries()
        onChange?()
    }

    // MARK: Stock

    public var symbol: String { state?.activeSymbol ?? LockSymbolList.fallbackSymbol }
    public var symbolName: String { state?.activeSymbolName ?? "" }
    public var pickerLabel: String { text("picker.label", ["sym": symbol, "name": symbolName]) }
    public var isPickerOpen: Bool { state?.isPickerMenuOpen ?? false }
    public var pickerItems: [LockPickerItem] { state?.pickerItems ?? [] }

    /// Opens or closes the menu, also during the wait after wrong PINs: choosing a stock opens nothing.
    public func togglePicker() async {
        await change { try await $0.toggleStockPickerMenu() }
    }

    public func closePicker() async {
        await change { try await $0.closeStockPickerMenu() }
    }

    public func pointAtPickerItem(_ index: Int) async {
        guard state?.highlightedPickerIndex != index else { return }
        await change { try await $0.hoverPickerIndex(index) }
    }

    public func chooseStock(_ symbol: String) async {
        await change { try await $0.choosePickerStock(symbol: symbol) }
    }

    // MARK: Reset

    public var forgotTitle: String { text("forgot") }
    private var isResetOpen: Bool { state?.resetDialog.isOpen ?? false }

    public var resetForm: LockResetForm? {
        guard let dialog = state?.resetDialog, dialog.isOpen else { return nil }
        return LockResetForm(
            title: text("reset.title"),
            text: text("reset.text"),
            clears: text("reset.clears"),
            keeps: text("reset.keeps"),
            fieldLabel: text("reset.field"),
            typedText: dialog.confirmationText,
            cancelTitle: localizer.string("settings.cancel"),
            submitTitle: text("reset.submit"),
            canSubmit: dialog.canConfirm
        )
    }

    public func openReset() async {
        await change { try await $0.openResetDialog() }
    }

    public func typeResetText(_ typed: String) async {
        await change { try await $0.updateResetConfirmationText(typed) }
    }

    public func cancelReset() async {
        await change { try await $0.cancelResetDialog() }
    }

    /// `Reset Keel`: works only with the word RESET in the field.
    @discardableResult
    public func confirmReset() async -> Bool {
        let didReset = await store.resetKeelFromLock()
        await updateSeries()
        onChange?()
        return didReset
    }

    // MARK: Candles

    public func chart(width: Double, height: Double) -> LockChart {
        let live = series?.contract.flatMap { store.liveQuote(for: $0) }
        let schedule = series?.contract.map { store.chartSchedule(for: $0) } ?? store.marketSchedule
        let phrases = TradingPhrases(localizer: store.localizer, now: store.clock.now)
        let days = WorkspaceDayNames(language: store.localizer.language)
        let today = EasternWallTime(date: store.clock.now).calendarDate
        var chart = LockChart(
            bars: bars,
            lastPrice: live?.last.flatMap { $0 > 0 ? $0 : nil },
            closesLastCandle: fetchedBars != nil && lastCandle?.holdsPrice != false,
            now: store.clock.now,
            width: width,
            height: height,
            schedule: schedule,
            clock: store.localizer.clock,
            weekday: { store.localizer.shortWeekday($0) },
            blockName: { block, short in
                switch block {
                case .tradeDate(let day): return phrases.shortDay(day)
                case .weekend: return days.chartBlock(block, short: short, referenceYear: today.year)
                }
            }
        )
        // Without a quote the tag names the close of the last candle.
        chart.isStanding = live?.hasPrice != true || live?.feedKind.isFrozen == true
        chart.standingWord = chart.isStanding && live?.hasPrice == true ? store.localizer.string("common.frozen") : nil
        chart.standingHelp = live?.hasPrice == true ? live?.standstill.map { store.localizer.standingHelp($0, now: store.clock.now) } : nil
        return chart
    }

    /// Why the chart is empty or ends in the past (`A82`). `nil` when the candles are there.
    public var chartNote: String? {
        guard let key = series?.key else { return nil }
        guard fetchedBars == nil else { return lastCandle?.isBehind == true ? store.silentHistoryNote(lastBar: bars.last, of: key) : nil }
        guard store.connectionState.isConnected else { return bars.isEmpty ? store.localizer.string("start.notConnected") : nil }
        if let last = bars.last { return store.keelWaitsNote(key, lastBar: last) ?? store.silentHistoryNote(lastBar: last, of: key) }
        return store.market.bars(key).error.map { store.refusalText(for: $0) } ?? store.keelWaitsNote(key) ?? store.waitingForCandlesText
    }

    /// How the last candle stands to the price; `nil` without a price.
    private var lastCandle: LastCandle? {
        guard let contract = series?.contract, let key = series?.key, let last = bars.last,
              let quote = store.liveQuote(for: contract), quote.last != nil else { return nil }
        return LastCandle(
            last: last, interval: key.interval, extendedHours: key.extendedHours, trade: quote.lastTradeTimestamp, now: store.clock.now,
            schedule: store.chartSchedule(for: contract), bars: bars
        )
    }

    /// The candles of the hub, which follow the market; those of the disk until they are there.
    private var bars: [Bar] {
        guard let series else { return [] }
        if let fetchedBars { return fetchedBars }
        let finished = series.key.map { Self.shown(store.market.keptBars($0)) } ?? []
        let others = series.contract.map { Self.shown(LockCandles.ofOtherPages($0, in: store.market)) } ?? []
        let known = LockCandles.joined(finished, others)
        guard let end = known.last?.timestamp, let other = series.keptBars.last?.timestamp, other >= end else {
            return known.isEmpty ? series.keptBars : known
        }
        return series.keptBars
    }

    private var fetchedBars: [Bar]? {
        guard let series, let key = series.key else { return nil }
        let raw = store.market.bars(key).value ?? series.snapshotKey.flatMap { store.market.bars($0).value }
        guard let bars = raw else { return nil }
        guard let contract = series.contract else { return Self.shown(bars) }
        return LockCandles.besideTrade(Self.shown(bars), of: contract, extendedHours: key.extendedHours, in: store.market)
    }

    private static func shown(_ bars: [Bar]) -> [Bar] {
        Array(bars.filter { SessionSchedule.usEquities.session(at: $0.timestamp) != .closed }.suffix(barCount))
    }

    private var hasBarsToKeep: Bool {
        guard let series, let newest = fetchedBars?.last?.timestamp else { return false }
        return newest != series.newestKept
    }

    /// One change at a time: the disk may answer after another stock was chosen, or after Keel was unlocked.
    private func updateSeries() async {
        guard !isUpdatingSeries else {
            needsSeriesUpdate = true
            return
        }
        isUpdatingSeries = true
        repeat {
            needsSeriesUpdate = false
            await matchSeriesToLock()
        } while needsSeriesUpdate
        isUpdatingSeries = false
    }

    /// Needs the candles of the chosen stock while Keel is locked and visible; when locked while minimized,
    /// performs a single non-live snapshot load so the minimized backing holds the complete lock screen without
    /// leaving any live subscription or timer running (`A138`, `A173`).
    private func matchSeriesToLock() async {
        guard store.isLocked, let wanted = state?.activeSymbol else {
            preparedHiddenLockSymbol = nil
            releaseSeries()
            return
        }
        guard store.isMainWindowSeen else {
            await prepareHiddenLockSnapshot(for: wanted)
            return
        }
        if series?.symbol != wanted || series?.hasLoadedDiskCache != true {
            // Until IB answers, and at launch before there is a connection: what the disk has.
            let kept = await store.log.attempt("cached lock bars") { try await store.marketDisk.passing.cachedLockBars(symbol: wanted) }
            guard store.isLocked, state?.activeSymbol == wanted else { return needsSeriesUpdate = true }
            series = Series(symbol: wanted, contract: store.lockStockContract(forSymbol: wanted), keptBars: kept?.bars ?? [], hasLoadedDiskCache: true)
            needSeries()
            onChange?()
        } else {
            needSeries()
        }
        askAgainAfterRefusal()
        await keepBars()
    }

    private func prepareHiddenLockSnapshot(for wanted: String) async {
        guard preparedHiddenLockSymbol != wanted else {
            store.market.release(.lockScreen)
            return
        }
        preparedHiddenLockSymbol = wanted
        if series?.symbol != wanted || series?.hasLoadedDiskCache != true {
            let kept = await store.log.attempt("cached lock bars") { try await store.marketDisk.passing.cachedLockBars(symbol: wanted) }
            guard store.isLocked, state?.activeSymbol == wanted else {
                preparedHiddenLockSymbol = nil
                needsSeriesUpdate = true
                return
            }
            series = Series(
                symbol: wanted,
                contract: store.lockStockContract(forSymbol: wanted),
                keptBars: kept?.bars ?? [],
                hasLoadedDiskCache: true
            )
        }
        guard !store.isMainWindowSeen else {
            needSeries()
            onChange?()
            return
        }
        if store.connectionState.isConnected,
           let series,
           let contract = series.contract,
           let snapshotKey = series.snapshotKey,
           fetchedBars == nil || store.liveQuote(for: contract)?.hasPrice != true {
            var needs: Set<MarketNeed> = []
            if fetchedBars == nil {
                needs.insert(.bars(snapshotKey, count: Self.barCount))
            }
            if store.liveQuote(for: contract)?.hasPrice != true {
                needs.insert(.quote(contract))
            }
            if !needs.isEmpty {
                store.market.setNeeds(needs, for: .lockScreen)
                await store.market.settled()
                guard store.isLocked, state?.activeSymbol == wanted else {
                    if !store.isLocked { releaseSeries() }
                    preparedHiddenLockSymbol = nil
                    needsSeriesUpdate = true
                    return
                }
                if store.isMainWindowSeen {
                    needSeries()
                    await keepBars()
                    onChange?()
                    return
                }
            }
        }
        await keepBars(notify: false)
        store.market.release(.lockScreen)
        onHiddenSnapshotReady?()
    }

    private func needSeries() {
        guard let series, let contract = series.contract, let key = series.key else {
            store.market.release(.lockScreen)
            return
        }
        store.market.setNeeds([.quote(contract), .bars(key, count: Self.barCount)], for: .lockScreen)
    }

    private func releaseSeries() {
        guard series != nil else { return }
        series = nil
        store.market.release(.lockScreen)
    }

    /// A lock lasts for hours: what IB refused is asked for once more every minute. What was taken back while the account was read
    /// has no answer and no question on its way: it is asked for again at once (`REH-F7`).
    private func askAgainAfterRefusal() {
        let isForgotten = series?.key.map { store.market.isWaitingForNothing($0) } ?? false
        guard let key = series?.key, store.connectionState.isConnected, store.market.bars(key).error != nil || isForgotten else {
            series?.nextRequest = nil
            return
        }
        let now = store.clock.now
        guard let next = series?.nextRequest else {
            series?.nextRequest = now.addingTimeInterval(isForgotten ? 2 : Self.retrySeconds)
            return
        }
        guard now >= next else { return }
        series?.nextRequest = nil
        store.market.release(.lockScreen)
        needSeries()
    }

    /// The disk keeps the candles for the next lock, once for each new quarter of an hour.
    private func keepBars(notify: Bool = true) async {
        guard hasBarsToKeep, let symbol = series?.symbol, let bars = fetchedBars, let newest = bars.last?.timestamp else { return }
        series?.newestKept = newest
        await store.log.attempt("cache lock bars") { try await store.marketDisk.passing.cacheLockBars(symbol: symbol, bars: bars, at: store.clock.now) }
        if notify { onChange?() }
    }
}
