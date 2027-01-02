import Foundation
import KeelDomain
import KeelWire

// MARK: - Configuration, Session State & Errors

/// Configuration for `IBClient` (`PLAN.md` §1.6, `T11`, `IB-INTERFACES.md`, `GATEWAY-FACTS.md`).
public struct IBClientConfiguration: Sendable, Equatable {
    public var clientId: Int32
    /// Keel's own switch when the client is made. Shut until somebody says otherwise (`H01`).
    public var isReadOnly = true
    /// This run was opened for reading only: the switch cannot be turned off.
    public var isForcedReadOnly = false
    /// Only a test may say so (`accept.sh`): Keel leaves a Gateway with any account that is not a paper account.
    package var admitsLiveAccounts = false
    /// A rehearsal that may send orders (`A77`) stays only where the Gateway names the first of these and no account that is not among them.
    package var onlyAccounts: [String]?
    public var optionalCapabilities: String?
    public var connectOptions: String?
    public var minServerVersion: IBServerVersion
    public var maxServerVersion: IBServerVersion
    public var handshakeTimeoutSeconds: TimeInterval
    /// Maximum wait after `NextValidId` for an out-of-order `ManagedAccounts` frame before asking for it with `reqManagedAccts` (`2.0 s`).
    /// Without a list there is no session.
    public var managedAccountsFallbackDelaySeconds: TimeInterval
    /// Periodic `reqCurrentTime` liveness probe interval (`30.0 s`).
    public var heartbeatIntervalSeconds: TimeInterval
    /// Number of consecutive unanswered `reqCurrentTime` heartbeats that declare a hung transport (`2`).
    public var maxMissedHeartbeats: Int
    /// After so long without any message, in hours in which prices flow and with lines open, the Gateway is asked at once (`A99`).
    public var silenceSeconds: TimeInterval = 10
    /// How long it then has to say anything.
    public var silenceAnswerSeconds: TimeInterval = 5
    /// How often it is asked again before it counts as lost, when the silence may be this Mac's own doing (`A246`).
    public var silenceMoreQuestions = 3
    /// How long after a standstill of Keel a silence may still be this Mac's own doing.
    public var standstillCountsSeconds: TimeInterval = 60
    /// When this Mac last held Keel up. Without one, silence is always the Gateway's.
    public var standstill: Standstill?
    /// Maximum wait for the second `openOrder` carrying margin figures during a two-step what-if preview (`3.0 s`; `GATEWAY-FACTS.md` §Previews).
    public var previewMarginWaitTimeoutSeconds: TimeInterval
    /// Grace window to join a trailing `201` rejection after a margin-deficient / `suggestedSize` preview (`0.25 s`; `GATEWAY-FACTS.md` §Previews).
    public var previewTrailingRejectGraceSeconds: TimeInterval
    /// How long a preview waits for the first answer of the Gateway. Somebody sits in front of it.
    public var previewAnswerSeconds: TimeInterval = 10
    /// How long every other request that is asked once waits for its answer.
    public var requestAnswerSeconds: TimeInterval = 60
    /// Starting `reqId` for non-order requests (`1_000_000_000`), keeping request IDs disjoint from `orderId`s in `ERR_MSG`.
    public var initialRequestId: Int32
    public var pacing: IBPacingConfiguration
    public var budget: IBMarketDataBudgetConfiguration
    /// When `true`, `1101` / socket reconnect also re-requests `reqAllOpenOrders` and `reqExecutions`.
    public var refreshOrdersAndExecutionsOnRestore: Bool

    public init(
        clientId: Int32 = 0,
        optionalCapabilities: String? = nil,
        connectOptions: String? = nil,
        minServerVersion: IBServerVersion = .keelMinimum,
        maxServerVersion: IBServerVersion = .keelMaximum,
        handshakeTimeoutSeconds: TimeInterval = 10.0,
        managedAccountsFallbackDelaySeconds: TimeInterval = 2.0,
        heartbeatIntervalSeconds: TimeInterval = 30.0,
        maxMissedHeartbeats: Int = 2,
        previewMarginWaitTimeoutSeconds: TimeInterval = 3.0,
        previewTrailingRejectGraceSeconds: TimeInterval = 0.25,
        initialRequestId: Int32 = IBClient.defaultInitialRequestId,
        pacing: IBPacingConfiguration = IBPacingConfiguration(),
        budget: IBMarketDataBudgetConfiguration = IBMarketDataBudgetConfiguration(),
        refreshOrdersAndExecutionsOnRestore: Bool = false
    ) {
        self.clientId = clientId
        self.optionalCapabilities = optionalCapabilities
        self.connectOptions = connectOptions
        self.minServerVersion = minServerVersion
        self.maxServerVersion = max(minServerVersion, maxServerVersion)
        self.handshakeTimeoutSeconds = max(0.1, handshakeTimeoutSeconds)
        self.managedAccountsFallbackDelaySeconds = max(0.01, managedAccountsFallbackDelaySeconds)
        self.heartbeatIntervalSeconds = max(0.1, heartbeatIntervalSeconds)
        self.maxMissedHeartbeats = max(1, maxMissedHeartbeats)
        self.previewMarginWaitTimeoutSeconds = max(0.05, previewMarginWaitTimeoutSeconds)
        self.previewTrailingRejectGraceSeconds = max(0.01, previewTrailingRejectGraceSeconds)
        self.initialRequestId = max(1, initialRequestId)
        self.pacing = pacing
        self.budget = budget
        self.refreshOrdersAndExecutionsOnRestore = refreshOrdersAndExecutionsOnRestore
    }
}

/// Reason why an `IBClient` session ended.
public enum IBSessionDisconnectReason: Sendable, Equatable {
    case clientRequested
    case transportClosed
    case transportFailed(String)
    case heartbeatTimedOut(missedCount: Int)
    case fatalGatewayError(code: Int, message: String)
    /// The Gateway named an account that is not a paper account.
    case notPaper
}

/// Established IB Gateway session metadata.
public struct IBSessionSnapshot: Sendable, Equatable {
    public let serverVersion: IBServerVersion
    public let connectionTime: String
    public let clientId: Int32
    public var nextValidOrderId: Int32
    public var managedAccounts: [String]
    public var usedManagedAccountsFallback: Bool
    public var isReadOnlyAPI: Bool
    public var isPausedByCompetingSession: Bool
    public var farms: [BrokerDataFarmStatus]

    public init(
        serverVersion: IBServerVersion,
        connectionTime: String,
        clientId: Int32,
        nextValidOrderId: Int32,
        managedAccounts: [String],
        usedManagedAccountsFallback: Bool = false,
        isReadOnlyAPI: Bool = false,
        isPausedByCompetingSession: Bool = false,
        farms: [BrokerDataFarmStatus] = []
    ) {
        self.serverVersion = serverVersion
        self.connectionTime = connectionTime
        self.clientId = clientId
        self.nextValidOrderId = nextValidOrderId
        self.managedAccounts = managedAccounts
        self.usedManagedAccountsFallback = usedManagedAccountsFallback
        self.isReadOnlyAPI = isReadOnlyAPI
        self.isPausedByCompetingSession = isPausedByCompetingSession
        self.farms = farms
    }

    /// Primary managed account ID (e.g. `"DU0000000"`).
    public var primaryAccountId: String? {
        managedAccounts.first
    }

    /// Account mode inferred strictly from `primaryAccountId` (`'D'` prefix -> `.paper`, never from port; `GATEWAY-FACTS.md` §Account).
    public var accountMode: AccountMode? {
        primaryAccountId.map(AccountMode.inferred(fromAccountId:))
    }
}

/// High-level lifecycle state of `IBClient`.
public enum IBClientSessionState: Sendable, Equatable {
    case disconnected(reason: IBSessionDisconnectReason?)
    case connecting
    case connected(IBSessionSnapshot)
    case upstreamOutage(session: IBSessionSnapshot, lostAt: Date, code: Int)

    public var isConnectedToGateway: Bool {
        switch self {
        case .connected, .upstreamOutage:
            return true
        case .disconnected, .connecting:
            return false
        }
    }

    public var isUpstreamHealthy: Bool {
        if case .connected = self {
            return true
        }
        return false
    }

    public var session: IBSessionSnapshot? {
        switch self {
        case .connected(let snap), .upstreamOutage(let snap, _, _):
            return snap
        case .disconnected, .connecting:
            return nil
        }
    }
}

/// Typed errors thrown by `IBClient` operations.
public enum IBClientError: Error, Sendable, Equatable {
    case notConnected
    case alreadyConnected
    case missingTransportFactory
    case unsupportedServerVersion(actual: IBServerVersion, supportedRange: ClosedRange<IBServerVersion>)
    case handshakeTimedOut
    case heartbeatTimedOut(missedCount: Int)
    case sessionClosed(IBSessionDisconnectReason)
    /// The Gateway never finished the answer to a request.
    case answerTimedOut
    /// The lock kept the message back: Keel may only read. It never left.
    case readOnly
    /// The Gateway named an account that is not a paper account, and Keel has left it.
    case notPaper
    /// The Gateway never named an account.
    case namedNoAccount
    /// The place cannot be connected to: no address, no such port, or the client number 0, which belongs to TWS.
    case unusablePlace
    /// The place can be changed only while there is no connection.
    case placeInUse
    case classifiedGatewayError(IBClassifiedError)
    case wireError(IBWireError)
    case schemaError(IBMessageSchemaError)
    case transportError(IBTransportError)
}

// MARK: - Live Quote Accumulator & Two-Step Order Preview Models

/// Decimal-accurate live/delayed quote snapshot maintained per subscribed `IBSubscriptionTarget` (`ANSWERS.md`, `GATEWAY-FACTS.md` §Quotes).
///
/// Normalizes IB's `-1` price with `size == 0` as `"no quote"` (`nil` price and `nil`/`0` size, clearing any stale quote)
/// and preserves fractional share sizes and volumes as `Decimal`.
public struct IBLiveQuoteSnapshot: Sendable, Equatable, Hashable {
    public var bid: Double?
    public var ask: Double?
    public var last: Double?
    public var bidSize: Decimal?
    public var askSize: Decimal?
    public var lastSize: Decimal?
    public var volume: Decimal?
    public var averageVolume: Decimal?
    public var open: Double?
    public var high: Double?
    public var low: Double?
    public var close: Double?
    public var regularSessionClose: Double?
    public var markPrice: Double?
    public var bidExchange: String?
    public var askExchange: String?
    public var lastExchange: String?
    public var lastTradeTimestamp: Int64?
    public var marketDataType: IBMarketDataType
    public var isDelayed: Bool
    public var isHalted: Bool
    public var bidIsNoQuote: Bool
    public var askIsNoQuote: Bool

    public init(
        bid: Double? = nil,
        ask: Double? = nil,
        last: Double? = nil,
        bidSize: Decimal? = nil,
        askSize: Decimal? = nil,
        lastSize: Decimal? = nil,
        volume: Decimal? = nil,
        averageVolume: Decimal? = nil,
        open: Double? = nil,
        high: Double? = nil,
        low: Double? = nil,
        close: Double? = nil,
        regularSessionClose: Double? = nil,
        markPrice: Double? = nil,
        bidExchange: String? = nil,
        askExchange: String? = nil,
        lastExchange: String? = nil,
        lastTradeTimestamp: Int64? = nil,
        marketDataType: IBMarketDataType = .realTime,
        isDelayed: Bool = false,
        isHalted: Bool = false,
        bidIsNoQuote: Bool = false,
        askIsNoQuote: Bool = false
    ) {
        self.bid = bid
        self.ask = ask
        self.last = last
        self.bidSize = bidSize
        self.askSize = askSize
        self.lastSize = lastSize
        self.volume = volume
        self.averageVolume = averageVolume
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.regularSessionClose = regularSessionClose
        self.markPrice = markPrice
        self.bidExchange = bidExchange
        self.askExchange = askExchange
        self.lastExchange = lastExchange
        self.lastTradeTimestamp = lastTradeTimestamp
        self.marketDataType = marketDataType
        self.isDelayed = isDelayed
        self.isHalted = isHalted
        self.bidIsNoQuote = bidIsNoQuote
        self.askIsNoQuote = askIsNoQuote
    }

    public mutating func applyTickPrice(_ event: IBTickPriceEvent) {
        guard let kind = event.tickKind else { return }
        if kind.isDelayed {
            isDelayed = true
        }
        switch kind {
        case .bid, .delayedBid:
            if event.hasNoData || event.price == nil {
                bid = nil
                bidSize = nil
                bidIsNoQuote = event.hasNoData
            } else {
                bid = event.price
                bidIsNoQuote = false
                if let sz = event.size {
                    bidSize = sz
                }
            }
        case .ask, .delayedAsk:
            if event.hasNoData || event.price == nil {
                ask = nil
                askSize = nil
                askIsNoQuote = event.hasNoData
            } else {
                ask = event.price
                askIsNoQuote = false
                if let sz = event.size {
                    askSize = sz
                }
            }
        case .last, .delayedLast:
            if let px = event.tradedPrice {
                last = px
                if let sz = event.size {
                    lastSize = sz
                }
            }
        case .open, .delayedOpen:
            if let px = event.tradedPrice { open = px }
        case .high, .delayedHigh:
            if let px = event.tradedPrice { high = px }
        case .low, .delayedLow:
            if let px = event.tradedPrice { low = px }
        case .close, .delayedClose:
            if let px = event.tradedPrice { close = px }
        case .lastRthTrade:
            if let px = event.tradedPrice { regularSessionClose = px }
        case .markPrice:
            if let px = event.tradedPrice { markPrice = px }
        default:
            break
        }
    }

    public mutating func applyTickSize(_ event: IBTickSizeEvent) {
        guard let kind = event.tickKind else { return }
        if kind.isDelayed {
            isDelayed = true
        }
        switch kind {
        case .bidSize, .delayedBidSize:
            bidSize = bidIsNoQuote ? nil : event.size
        case .askSize, .delayedAskSize:
            askSize = askIsNoQuote ? nil : event.size
        case .lastSize, .delayedLastSize:
            lastSize = event.size
        case .volume, .delayedVolume:
            volume = event.size
        case .avgVolume:
            // `GATEWAY-FACTS.md` §Quotes: tick 21 average volume is directly in shares, not hundreds.
            averageVolume = event.size
        default:
            break
        }
    }

    public mutating func applyTickGeneric(_ event: IBTickGenericEvent) {
        guard let kind = event.tickKind, let value = event.value else { return }
        if kind.isDelayed {
            isDelayed = true
        }
        if kind == .halted || kind == .delayedHalted {
            // IB halted values: 1 or 2 = halted; 0 = not halted (`-1` = unknown).
            if value >= 1.0 {
                isHalted = true
            } else if value == 0.0 {
                isHalted = false
            }
        }
    }

    public mutating func applyTickString(_ event: IBTickStringEvent) {
        guard let kind = event.tickKind else { return }
        if kind.isDelayed {
            isDelayed = true
        }
        switch kind {
        case .bidExch:
            bidExchange = event.value.isEmpty ? nil : event.value
        case .askExch:
            askExchange = event.value.isEmpty ? nil : event.value
        case .lastExch:
            lastExchange = event.value.isEmpty ? nil : event.value
        case .lastTimestamp, .delayedLastTimestamp:
            if let parsed = Int64(event.value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                lastTradeTimestamp = parsed
            }
        case .rtVolume, .rtTrdVolume:
            // Format: `"price;size;msEpoch;totalVolume;vwap;singleTradeFlag"` with fractional decimals (`GATEWAY-FACTS.md` §Quotes).
            // It also names trades that are no last price, such as average prices and late reports, and does not mark them: the last
            // price, its size and its time come from ticks 4, 5 and 45 alone.
            let parts = event.value.split(separator: ";", omittingEmptySubsequences: false)
            if parts.count >= 4, let totalVol = IBWireSentinels.parseOptionalDecimal(String(parts[3])) {
                volume = totalVol
            }
        default:
            break
        }
    }

    public mutating func applyMarketDataType(_ type: IBMarketDataType) {
        marketDataType = type
        if type == .delayed || type == .delayedFrozen {
            isDelayed = true
        } else if type == .realTime {
            isDelayed = false
        }
    }

    /// Effective feed kind, treating delayed ticks (66–76, 80–83, 88, 90) as delayed even without a `marketDataType(3/4)` message.
    public var effectiveFeedKind: MarketDataFeedKind {
        let base = MarketDataFeedKind(ibMarketDataType: Int(marketDataType.rawValue)) ?? .live
        guard isDelayed else { return base }
        return base.isFrozen ? .delayedFrozen : .delayed
    }
}

/// Assembled two-step IB what-if order preview (`ANSWERS.md`, `GATEWAY-FACTS.md` §Previews).
///
/// Joins:
/// 1. The initial warning-only `openOrder` (`warningText` with placeholder `0` commission),
/// 2. The follow-up `openOrder` carrying margin figures, commission/range, and optional `suggestedSize`, and
/// 3. Any trailing `201` margin-rejection message when the order exceeds account equity/margin.
public struct IBOrderPreviewResult: Sendable, Equatable, Hashable {
    public let orderId: Int32
    public let contract: IBWireContract
    public let order: IBWireOrder
    public let orderState: IBWireOrderState
    public let warnings: [String]
    public let suggestedSize: Decimal?
    public let trailingRejection201: IBClassifiedError?
    public let receivedTwoStepMarginUpdate: Bool

    public init(
        orderId: Int32,
        contract: IBWireContract,
        order: IBWireOrder,
        orderState: IBWireOrderState,
        warnings: [String],
        suggestedSize: Decimal?,
        trailingRejection201: IBClassifiedError?,
        receivedTwoStepMarginUpdate: Bool
    ) {
        self.orderId = orderId
        self.contract = contract
        self.order = order
        self.orderState = orderState
        self.warnings = warnings
        self.suggestedSize = suggestedSize
        self.trailingRejection201 = trailingRejection201
        self.receivedTwoStepMarginUpdate = receivedTwoStepMarginUpdate
    }
}

/// High-level and raw wire events emitted by `IBClient.events()`.
public enum IBClientEvent: Sendable, Equatable {
    case wireEvent(IBEvent)
    /// The same event once more, with the subscription it belongs to. The number of a line changes when it is asked for again.
    case lineEvent(IBLineOwner, IBEvent)
    /// Comes back in line behind everything that was emitted before `mark(_:)` was called.
    case mark(UUID)
    case sessionStateChanged(IBClientSessionState)
    case managedAccountsUpdated([String])
    case classifiedError(IBClassifiedError)
    case farmStatusUpdated(BrokerDataFarmStatus)
    case readOnlyDetected(code: Int, message: String)
    case competingSessionPaused(message: String)
    /// `10197` for this one line: it stands still, and the others go on.
    case quoteStopped(IBSubscriptionTarget)
    case messageRateHalved(newMaxPerSecond: Int)
    case quoteLineShed(IBShedQuoteRecord)
    /// A quote, a book, a tape or a running series has got a line, also when it got another one, or it has lost its line and waits.
    /// What came over the line before counts no more.
    case lineChanged(IBLineOwner, hasLine: Bool, reqId: Int32? = nil)
    /// The Gateway does not give this book or this tape, and nobody asks for it again.
    case lineRefused(IBLineOwner, IBClassifiedError)
    case quoteSnapshotUpdated(target: IBSubscriptionTarget, reqId: Int32, quote: IBLiveQuoteSnapshot)
    case depthUnsubscribedExchangesNoted(reqId: Int32, target: IBSubscriptionTarget?, exchanges: [String], message: String)
    case connectivityLost(code: Int, lostAt: Date, message: String)
    case connectivityRestored(summary: BrokerOutageRecoverySummary, replayedRequests: [IBRequest])
    /// The safety net ended and asked for the market data lines again after silence (`A250`).
    case marketDataLinesRenewed(since: Date)
    case heartbeatTimedOut(missedCount: Int, at: Date)
    /// The connection is lost, right before the state says so: the moment of the last message that came (`A99`).
    case outageBegan(at: Date)
    case budgetUpdated(BrokerDataBudget)
    /// A message Keel does not know or cannot read was left out. `count` is how many there were since the client was made.
    case messageSkipped(count: Int, reason: String)
}

// MARK: - Historical `SCHEDULE` Parser (`ANSWERS.md` T02, `PLAN.md` T21 §4, `GATEWAY-FACTS.md` §Hours)

/// Converts IB `HISTORICAL_SCHEDULE` (`IN 106`, `whatToShow == "SCHEDULE"`) sessions into `KeelDomain` schedule types.
public enum IBHistoricalScheduleConverter: Sendable {
    /// Parses an `IBHistoricalScheduleEvent` into Eastern-time `[HistoricalDaySchedule]` entries and their covered `TradeDate` span.
    /// `ofRegularHours` says what was asked for; left out, it is read from the length of the sessions. The answer for regular hours says
    /// nothing about the rest of a day, so its days have no trading hours and the standard ones hold.
    public static func parse(
        _ event: IBHistoricalScheduleEvent, ofRegularHours: Bool? = nil
    ) -> (days: [HistoricalDaySchedule], coveredRange: ClosedRange<TradeDate>?) {
        let sourceTZ = (try? HoursParser.resolveTimeZone(event.timeZone)) ?? TradeDate.easternTimeZone

        var groupedIntervals: [TradeDate: [HoursInterval]] = [:]
        for session in event.sessions {
            guard let startWT = parseScheduleDateTime(session.startDateTime, sourceTimeZone: sourceTZ),
                  let endWT = parseScheduleDateTime(session.endDateTime, sourceTimeZone: sourceTZ),
                  endWT > startWT,
                  let interval = try? HoursInterval(start: startWT, end: endWT)
            else {
                continue
            }
            let tradeDate = parseTradeDateToken(session.refDate) ?? interval.associatedTradeDate
            groupedIntervals[tradeDate, default: []].append(interval)
        }

        var daySchedules: [HistoricalDaySchedule] = []
        for (tradeDate, rawIntervals) in groupedIntervals {
            let sorted = rawIntervals.sorted { $0.start < $1.start }
            guard let first = sorted.first, let last = sorted.last else { continue }

            let totalSpanMinutes = sorted.reduce(0) { $0 + $1.durationMinutes }
            let isRegularOnlyQuery = ofRegularHours == true || (totalSpanMinutes <= 450 && first.start.calendarDate == tradeDate)

            let regOpen: Int
            let regClose: Int
            let extClose: Int?
            let includesEarly: Bool
            let hasEarlyGap: Bool

            if isRegularOnlyQuery {
                regOpen = first.start.minuteOfDay
                regClose = last.end.minuteOfDay
                extClose = nil
                includesEarly = false
                hasEarlyGap = false
            } else {
                regOpen = 570
                let rawEndMinute = (last.end.calendarDate == tradeDate) ? last.end.minuteOfDay : TradeDate.rollMinuteET
                extClose = rawEndMinute
                // On a half day (such as Fri Nov 27 ending at 17:00 = 1020), regular close is 13:00 (780); otherwise 16:00 (960).
                regClose = (rawEndMinute <= 1_020) ? min(780, rawEndMinute) : 960
                let prevDay = tradeDate.addingCalendarDays(-1)
                includesEarly = first.start.calendarDate == prevDay && first.start.minuteOfDay < 1_260 && first.start.minuteOfDay >= 1_080
                hasEarlyGap = first.start.calendarDate == prevDay && first.start.minuteOfDay == 1_260
            }

            daySchedules.append(
                HistoricalDaySchedule(
                    tradeDate: tradeDate,
                    tradingIntervals: ofRegularHours ?? isRegularOnlyQuery ? [] : sorted,
                    liquidIntervals: isRegularOnlyQuery ? sorted : [],
                    regularOpenMinute: regOpen,
                    regularCloseMinute: regClose,
                    extendedCloseMinute: extClose,
                    includesEarlyInTradingHours: includesEarly,
                    hasEarlyPauseGap: hasEarlyGap
                )
            )
        }
        daySchedules.sort { $0.tradeDate < $1.tradeDate }

        let startDate = parseScheduleDateTime(event.startDateTime, sourceTimeZone: sourceTZ)?.calendarDate
            ?? parseTradeDateToken(event.startDateTime)
            ?? daySchedules.first?.tradeDate
        let endDate = parseScheduleDateTime(event.endDateTime, sourceTimeZone: sourceTZ)?.calendarDate
            ?? parseTradeDateToken(event.endDateTime)
            ?? daySchedules.last?.tradeDate

        let range: ClosedRange<TradeDate>?
        if let s = startDate, let e = endDate, s <= e {
            range = s...e
        } else if let first = daySchedules.first?.tradeDate, let last = daySchedules.last?.tradeDate, first <= last {
            range = first...last
        } else {
            range = nil
        }

        return (daySchedules, range)
    }

    private static func parseTradeDateToken(_ raw: String) -> TradeDate? {
        let digits = raw.prefix { $0.isNumber }
        guard digits.count == 8,
              let y = Int(digits.prefix(4)),
              let m = Int(digits.dropFirst(4).prefix(2)),
              let d = Int(digits.dropFirst(6).prefix(2)),
              (1...12).contains(m),
              (1...31).contains(d)
        else {
            return nil
        }
        return TradeDate(year: y, month: m, day: d)
    }

    private static func parseScheduleDateTime(_ raw: String, sourceTimeZone: TimeZone) -> EasternWallTime? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }

        // Extract leading `YYYYMMDD`
        let dateDigits = trimmed.prefix(8)
        guard dateDigits.allSatisfy(\.isNumber),
              let year = Int(dateDigits.prefix(4)),
              let month = Int(dateDigits.dropFirst(4).prefix(2)),
              let day = Int(dateDigits.dropFirst(6).prefix(2))
        else {
            return nil
        }

        var remainder = trimmed.dropFirst(8)
        while let first = remainder.first, first == "-" || first == " " || first == ":" || first == "T" {
            remainder = remainder.dropFirst()
        }

        var hour = 0
        var minute = 0
        var second = 0
        var explicitTZ: TimeZone?

        if !remainder.isEmpty {
            let tokens = remainder.split(whereSeparator: \.isWhitespace)
            if let timeToken = tokens.first {
                let parts = timeToken.split(separator: ":")
                if parts.count >= 2,
                   let h = Int(parts[0]),
                   let m = Int(parts[1])
                {
                    hour = h
                    minute = m
                    if parts.count >= 3, let s = Int(parts[2].prefix(while: \.isNumber)) {
                        second = s
                    }
                } else if timeToken.count == 4,
                          let h = Int(timeToken.prefix(2)),
                          let m = Int(timeToken.suffix(2))
                {
                    hour = h
                    minute = m
                }
            }
            if tokens.count >= 2 {
                let tzToken = tokens.dropFirst().joined(separator: " ")
                explicitTZ = try? HoursParser.resolveTimeZone(tzToken)
            }
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = explicitTZ ?? sourceTimeZone
        let comps = DateComponents(
            timeZone: cal.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        guard let instant = cal.date(from: comps) else { return nil }
        return EasternWallTime(date: instant)
    }
}

// MARK: - `IBClient` Session Actor

/// Clean-room IB Gateway session actor (`PLAN.md` `T11`; Rules 1, 3, 12, 13: zero socket/network imports).
///
/// Coordinates:
/// - `v100+` handshake (`"API\0"` + `"v221..228"`, `StartApi`, `NextValidId` gate + `2 s` `ManagedAccounts` fallback, `reqIds` starting at `1_000_000_000`)
/// - `30 s` `reqCurrentTime` heartbeat and hung-transport detection after `2` missed heartbeats on `KeelClock`
/// - Outbound message, historical (`60 / 10m`, `BID_ASK` 2×, `15 s` identical, `2 s` burst), and `1 s` symbol-search pacing via `PacingScheduler`
/// - `95/100` reference-counted market-data line budget (shedding `.alert`-only streams first at ceiling `95` or error `101`, `<= 3` depth, `<= 3` tick-by-tick, `<= 10` scanners)
/// - Error classification (`321`, `354/10167/10168`, `10197`, `1100/1101/1102/2110`, `10378`, `360`, `165`, `2152`, farm codes)
/// - Full subscription replay on `1101` (and socket reconnect) vs kept subscriptions on `1102`
/// - Two-step what-if order previews (waiting for margins, joining `warningText`, `suggestedSize`, and trailing `201`) and `SCHEDULE` fallback resolution
public actor IBClient {
    public static let defaultInitialRequestId: Int32 = 1_000_000_000

    // MARK: - Internal Continuation Waiter Types

    private struct HandshakeAttempt {
        var receivedNextValidId: Int32?
        var receivedManagedAccounts: [String]?
        var usedManagedAccountsFallback: Bool = false
        var completed: Bool = false
        var failure: IBClientError?
        var continuation: CheckedContinuation<Void, any Error>?
        var fallbackTask: Task<Void, Never>?
    }

    private struct ContractDetailsWaiter {
        var events: [IBContractDataEvent] = []
        let continuation: CheckedContinuation<[IBContractDataEvent], any Error>
    }

    private struct OrderPreviewAccumulator {
        let orderId: Int32
        let contract: IBWireContract
        let order: IBWireOrder
        var warnings: [String] = []
        var latestOrder: IBWireOrder?
        var latestContract: IBWireContract?
        var firstWarningOnlyState: IBWireOrderState?
        var marginState: IBWireOrderState?
        var receivedTwoStepUpdate: Bool = false
        var awaitingTrailing201: Bool = false
        var completed: Bool = false
        var marginTimeoutTask: Task<Void, Never>?
        var trailing201Task: Task<Void, Never>?
        let continuation: CheckedContinuation<IBOrderPreviewResult, any Error>
    }

    private struct StandingAccountSummarySub: Sendable {
        var reqId: Int32
        let group: String
        let tags: String
    }

    private struct StandingPnLSub: Sendable {
        var reqId: Int32
        let account: String
        let modelCode: String
    }

    struct StandingPnLSingleSub: Sendable {
        var reqId: Int32
        let account: String
        let modelCode: String
        let conId: Int32
    }

    // MARK: - Stored Properties

    public private(set) var configuration: IBClientConfiguration
    /// Whether Keel may only read, for this connection and all later ones (`H01`).
    public nonisolated let readOnly: IBReadOnlySwitch
    public let pacing: PacingScheduler
    let clock: any KeelClock
    /// What is written into the log, and kept for the last minutes (`A53`).
    let logbook: IBLogbook
    nonisolated let log: KeelLog
    nonisolated let lastMinutes: (any LastMinutesKeeper)?
    private var slowQuestionsTask: Task<Void, Never>?
    /// Waits that ended because no answer came in time.
    private var timedOut: Set<Wait> = []

    private var currentTransport: (any IBTransport)?
    private let transportFactory: (@Sendable (GatewayPlace) async throws -> any IBTransport)?
    /// Where the next attempt goes. `nil` for a client that was handed its transport.
    private var place: GatewayPlace?
    private(set) var frameConnection: IBFrameConnection?
    var connectionGeneration: UInt64 = 0
    /// Asks for every line again after 1101, beside the loop that reads.
    var restoreReplayTask: Task<Void, Never>?
    /// Checks sixty seconds after a kept `1102` or a `2104` whether watched lines got a real price (`A250`).
    var silentLineCheckTask: Task<Void, Never>?
    /// Who waits for the answer to a request (`IBClient+Answers.swift`).
    var answerWaiters: [UUID: IBAnswerWaiter] = [:]

    public private(set) var state: IBClientSessionState = .disconnected(reason: nil)
    public internal(set) var marketDataBudget: MarketDataBudget

    private var nextRequestIdCounter: Int32
    private var nextOrderIdCounter: Int32?
    private var isNumberTurnTaken = false
    private var numberTurns: [CheckedContinuation<Void, Never>] = []

    // Heartbeat state
    private var inboundTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    /// Raises the ceiling an error 101 has set, step by step.
    private var ceilingTask: Task<Void, Never>?
    private var tapeRetryTask: Task<Void, Never>?
    /// The open lines refused with `10197`, each until its next price.
    private var stoppedLines: Set<Int32> = []
    private var competitionTask: Task<Void, Never>?
    private var hasPriceSinceRefusal = false
    var liveness = IBLiveness()
    public private(set) var missedHeartbeatCount: Int = 0
    public private(set) var heartbeatsSentCount: Int = 0
    public private(set) var lastServerTimeEpochSeconds: Int64?
    public private(set) var lastHeartbeatAckAt: Date?

    // Handshake state
    private var activeHandshake: HandshakeAttempt?
    /// Why an attempt ended before `connect()` had begun to wait for it: `326` is the first thing such a Gateway says.
    private var earlyHandshakeFailure: (generation: UInt64, error: IBClientError)?
    /// The connection that ended last, and why. It is known from the first moment of the end; `state` says it only when all is shut.
    private var lastEnd: (generation: UInt64, reason: IBSessionDisconnectReason)?

    // Farm & Outage state
    private var farmStatusesByName: [String: BrokerDataFarmStatus] = [:]
    private var farmOrder: [String] = []
    private var outageLostAt: Date?
    private var outageRetryAttempts: Int = 0
    public private(set) var lastReplayRequestCount: Int = 0

    // Live quote snapshots & depth notes
    private var quoteSnapshotsByTargetKey: [String: IBLiveQuoteSnapshot] = [:]
    private var depthUnsubscribedExchangesByTargetKey: [String: [String]] = [:]
    /// The number of every line as it was last told.
    private var announcedLines: [IBLineOwner: Int32?] = [:]
    /// The lines whose request has gone out, and the ones whose request waits for its turn.
    var writtenLines: Set<Int32> = []
    /// Lines ended while IB's servers were away. The Gateway can have let that go unheard, and after 1102 they would run on.
    private var endedInOutage: [IBRequest] = []
    private var waitingLineRequests: [Int32: Task<Void, any Error>] = [:]
    /// What left in the last two seconds without an answer, and the questions for history that are open (`IBClient+Limits.swift`).
    var limits = IBLimitsBook()
    /// What brings the lines through an outage (`A96`).
    var outages = IBOutageBook()
    /// The books that had a row since they were asked for.
    private var startedDepthLines: Set<Int32> = []

    // Standing non-market-data subscriptions replayed on `1101` / socket reconnect
    private var lastManagedAccounts: [String]?
    private var desiredMarketDataType: IBMarketDataType?
    private var isPositionsSubscribed: Bool = false
    private var subscribedAccountUpdatesCode: String?
    private var standingAccountSummaries: [String: StandingAccountSummarySub] = [:]
    private var standingPnLSubscriptions: [String: StandingPnLSub] = [:]
    /// The profit of an account carries only the number of its request: what still comes on one of these is of an account of before.
    private var givenUpPnLLines: Set<Int32> = []
    var standingPnLSingleSubscriptions: [String: StandingPnLSingleSub] = [:]
    private var standingNewsBulletinsAllMessages: Bool?

    // Pending one-shot RPC waiters
    private var configWaiters: [Int32: CheckedContinuation<IBConfigResponseEvent, any Error>] = [:]
    private var contractDetailsWaiters: [Int32: ContractDetailsWaiter] = [:]
    private var historicalScheduleWaiters: [Int32: CheckedContinuation<IBHistoricalScheduleEvent, any Error>] = [:]
    private var symbolSearchWaiters: [Int32: CheckedContinuation<[IBWireContractDescription], any Error>] = [:]
    private struct ScannerSlotWaiter {
        let id: UUID
        let priority: IBScannerPriority
        let continuation: CheckedContinuation<Int32, any Error>
    }

    private var scannerSnapshotWaiters: [Int32: CheckedContinuation<[IBScannerDataElement], any Error>] = [:]
    private var scannerSlotWaiters: [ScannerSlotWaiter] = []
    private var orderPreviewWaiters: [Int32: OrderPreviewAccumulator] = [:]
    /// The loss of IB's servers behind the connection with this number, until they are back.
    private var upstreamLoss: (generation: UInt64, at: Date, code: Int)?
    private var waits: Set<Wait> = []
    private var waitLimits: [Wait: Task<Void, Never>] = [:]
    /// Messages that were left out since the client was made: Keel does not know them, or cannot read them.
    private(set) var skippedMessageCount = 0

    // Multi-subscriber event broadcast
    private var nextSubscriberId: UInt64 = 1
    private var eventSubscribers: [UInt64: AsyncStream<IBClientEvent>.Continuation] = [:]

    // MARK: - Initialization

    public init(
        transport: any IBTransport,
        configuration: IBClientConfiguration = IBClientConfiguration(),
        clock: any KeelClock = SystemClock(),
        log: KeelLog = .silent,
        lastMinutes: (any LastMinutesKeeper)? = nil
    ) {
        self.configuration = configuration
        self.clock = clock
        self.log = log
        self.lastMinutes = log.isSilent ? nil : lastMinutes
        self.logbook = IBLogbook(log: log, keeper: lastMinutes)
        self.readOnly = IBReadOnlySwitch(isOn: configuration.isReadOnly, isForced: configuration.isForcedReadOnly)
        self.currentTransport = transport
        self.transportFactory = nil
        self.pacing = PacingScheduler(configuration: configuration.pacing, clock: clock)
        self.marketDataBudget = MarketDataBudget(configuration: configuration.budget)
        self.nextRequestIdCounter = configuration.initialRequestId
    }

    public init(
        transportFactory: @escaping @Sendable () async throws -> any IBTransport,
        configuration: IBClientConfiguration = IBClientConfiguration(),
        clock: any KeelClock = SystemClock(),
        log: KeelLog = .silent,
        lastMinutes: (any LastMinutesKeeper)? = nil
    ) {
        self.configuration = configuration
        self.clock = clock
        self.log = log
        self.lastMinutes = log.isSilent ? nil : lastMinutes
        self.logbook = IBLogbook(log: log, keeper: lastMinutes)
        self.readOnly = IBReadOnlySwitch(isOn: configuration.isReadOnly, isForced: configuration.isForcedReadOnly)
        self.currentTransport = nil
        self.transportFactory = { _ in try await transportFactory() }
        self.pacing = PacingScheduler(configuration: configuration.pacing, clock: clock)
        self.marketDataBudget = MarketDataBudget(configuration: configuration.budget)
        self.nextRequestIdCounter = configuration.initialRequestId
    }

    /// A client that is told where to go, and can be told anew between two connections. The client number of `place` counts.
    public init(
        place: GatewayPlace,
        transportTo: @escaping @Sendable (GatewayPlace) async throws -> any IBTransport,
        configuration: IBClientConfiguration,
        clock: any KeelClock,
        log: KeelLog = .silent,
        lastMinutes: (any LastMinutesKeeper)? = nil
    ) {
        var configuration = configuration
        configuration.clientId = Int32(clamping: place.clientId)
        self.configuration = configuration
        self.clock = clock
        self.log = log
        self.lastMinutes = log.isSilent ? nil : lastMinutes
        self.logbook = IBLogbook(log: log, keeper: lastMinutes)
        self.readOnly = IBReadOnlySwitch(isOn: configuration.isReadOnly, isForced: configuration.isForcedReadOnly)
        self.currentTransport = nil
        self.place = place
        self.transportFactory = transportTo
        self.pacing = PacingScheduler(configuration: configuration.pacing, clock: clock)
        self.marketDataBudget = MarketDataBudget(configuration: configuration.budget)
        self.nextRequestIdCounter = configuration.initialRequestId
    }

    /// Another place for the next attempt.
    public func use(_ place: GatewayPlace) throws {
        guard !state.isConnectedToGateway else { throw IBClientError.placeInUse }
        guard Self.isUsable(place) else { throw IBClientError.unusablePlace }
        self.place = place
        configuration.clientId = Int32(clamping: place.clientId)
        // The number of the next order is the one that the other place names, but never one that Keel has used in this run: its orders
        // are known by these numbers.
    }

    private static func isUsable(_ place: GatewayPlace) -> Bool {
        !place.host.isEmpty && (1...65_535).contains(place.port) && (1...Int(Int32.max)).contains(place.clientId)
    }

    /// A new transport, or the one the client was handed.
    private func nextTransport() async throws -> any IBTransport {
        guard let transportFactory else {
            guard let currentTransport else { throw IBClientError.missingTransportFactory }
            return currentTransport
        }
        if let place, !Self.isUsable(place) { throw IBClientError.unusablePlace }
        let place = self.place ?? GatewayPlace(host: "", port: 0, clientId: Int(configuration.clientId))
        let created = try await wrapTransportCall { try await transportFactory(place) }
        currentTransport = created
        return created
    }

    deinit {
        inboundTask?.cancel()
        heartbeatTask?.cancel()
        ceilingTask?.cancel()
        tapeRetryTask?.cancel()
        tapeRetryTask = nil
        competitionTask?.cancel()
        slowQuestionsTask?.cancel()
        activeHandshake?.fallbackTask?.cancel()
        for (_, preview) in orderPreviewWaiters {
            preview.marginTimeoutTask?.cancel()
            preview.trailing201Task?.cancel()
        }
        for (_, continuation) in eventSubscribers {
            continuation.finish()
        }
    }

    // MARK: - Event Stream

    /// Creates a new stream receiving all `IBClientEvent`s emitted by this client.
    public func events() -> AsyncStream<IBClientEvent> {
        let id = nextSubscriberId
        nextSubscriberId += 1
        return AsyncStream { continuation in
            eventSubscribers[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeEventSubscriber(id: id) }
            }
        }
    }

    private func removeEventSubscriber(id: UInt64) {
        eventSubscribers.removeValue(forKey: id)
    }

    func emit(_ event: IBClientEvent) {
        for continuation in eventSubscribers.values {
            continuation.yield(event)
        }
    }

    // MARK: - ID Allocation (`reqIds` >= `1_000_000_000` vs `orderId` from `NextValidId`)

    /// Allocates a unique request/ticker ID (`1_000_000_000`, `1_000_000_001`, ...), disjoint from order IDs.
    public func allocateRequestId() -> Int32 {
        let allocated = nextRequestIdCounter
        if nextRequestIdCounter == Int32.max {
            nextRequestIdCounter = configuration.initialRequestId
        } else {
            nextRequestIdCounter += 1
        }
        return allocated
    }

    /// Current next valid order ID supplied by `NextValidId` (or `nil` prior to handshake).
    public var nextValidOrderId: Int32? {
        nextOrderIdCounter
    }

    /// Allocates the next valid `orderId` and increments the local order sequence.
    public func allocateOrderId() throws -> Int32 {
        guard let current = nextOrderIdCounter else {
            throw IBClientError.notConnected
        }
        nextOrderIdCounter = current + 1
        syncSessionSnapshotOrderId(current + 1)
        return current
    }

    /// Allocates `count` contiguous `orderId`s (e.g. parent + bracket profit-taker & stop-loss children).
    public func allocateOrderIds(count: Int) throws -> [Int32] {
        guard count > 0 else { return [] }
        guard let start = nextOrderIdCounter else {
            throw IBClientError.notConnected
        }
        let ids = (0..<count).map { start + Int32($0) }
        let updated = start + Int32(count)
        nextOrderIdCounter = updated
        syncSessionSnapshotOrderId(updated)
        return ids
    }

    /// Waits until everything that has a number already has left. IB refuses a new number that is not above the last one it saw from this
    /// client (103), so whoever takes one keeps the turn from `allocateOrderId` until the last part of its message is out.
    func takeNumberTurn() async {
        guard isNumberTurnTaken else {
            isNumberTurnTaken = true
            return
        }
        await withCheckedContinuation { numberTurns.append($0) }
    }

    func endNumberTurn() {
        if numberTurns.isEmpty { isNumberTurnTaken = false } else { numberTurns.removeFirst().resume() }
    }

    /// Requests fresh `NextValidId` sequence reservation from IB Gateway (`OUT 8` `REQ_IDS`).
    public func requestIds(count: Int32 = 1) async throws {
        try await send(.reqIds(IBIdsRequest(numIds: max(1, count))))
    }

    // MARK: - Connection, Handshake & Socket Reconnect

    /// Establishes the `v100+` wire handshake, awaits `NextValidId` (plus `ManagedAccounts` with a `2 s` fallback), and starts the `30 s` heartbeat.
    @discardableResult
    public func connect() async throws -> IBSessionSnapshot {
        switch state {
        case .connected, .upstreamOutage, .connecting:
            throw IBClientError.alreadyConnected
        case .disconnected:
            break
        }

        // The transport of an earlier session is closed for good: with a factory every session gets its own.
        return try await establishSession(on: try await nextTransport(), isReconnect: false, replaySubscriptions: false)
    }

    /// Reconnects over `newTransport` (or `transportFactory`) after a transport loss/timeout.
    /// When `replaySubscriptions` is `true` and the gateway names the same login, active subscriptions are replayed.
    @discardableResult
    public func reconnect(
        using newTransport: (any IBTransport)? = nil,
        replaySubscriptions: Bool = true
    ) async throws -> IBSessionSnapshot {
        // An attempt that is still under way ends too: two of them would hold the client number against each other.
        if state.isConnectedToGateway || state == .connecting {
            await tearDownSession(reason: .clientRequested, clearSubscriptions: false)
        }

        let transportToUse: any IBTransport
        if let explicit = newTransport {
            self.currentTransport = explicit
            transportToUse = explicit
        } else {
            transportToUse = try await nextTransport()
        }

        outageRetryAttempts += 1
        return try await establishSession(on: transportToUse, isReconnect: true, replaySubscriptions: replaySubscriptions)
    }

    /// Cleanly closes the active transport, cancels the heartbeat and paced queues, and ends the session.
    public func disconnect() async {
        await tearDownSession(reason: .clientRequested, clearSubscriptions: true)
    }

    private func establishSession(
        on transport: any IBTransport,
        isReconnect: Bool,
        replaySubscriptions: Bool
    ) async throws -> IBSessionSnapshot {
        connectionGeneration += 1
        let generation = connectionGeneration
        // The place may change while this attempt goes on: that counts for the next one.
        let clientId = configuration.clientId

        state = .connecting
        emit(.sessionStateChanged(state))
        let versions = min(.v100Envelope, configuration.minServerVersion) ... configuration.maxServerVersion
        let beganAt = clock.now
        logbook.connecting(attempt: max(1, outageRetryAttempts), clientId: clientId, versions: versions)

        await pacing.resetMessageRate()
        await pacing.forgetOpenHistory()
        liveness.end()
        missedHeartbeatCount = 0
        heartbeatsSentCount = 0
        farmStatusesByName.removeAll()
        farmOrder.removeAll()
        cancelSilentLineCheck()
        outages.connectionEnded()
        competitionTask?.cancel()
        competitionTask = nil
        ceilingTask?.cancel()
        ceilingTask = nil
        tapeRetryTask?.cancel()
        tapeRetryTask = nil
        stoppedLines.removeAll()
        hasPriceSinceRefusal = false

        do {
            if !(await transport.isConnected) {
                try await wrapTransportCall { try await transport.connect() }
            }

            // Somebody ended the attempt while the way was opened.
            guard generation == connectionGeneration else {
                await transport.close()
                throw IBClientError.sessionClosed(.clientRequested)
            }

            // Its lock is shut until the accounts are checked.
            let connection = IBFrameConnection(transport: transport, readOnly: readOnly)
            self.frameConnection = connection

            logbook.handshakeLeaves(versions: versions)
            try await wrapSendHandshake(on: connection)
            let banner = try await readBannerWithTimeout(on: connection)
            logbook.bannerCame(banner)

            let supportedRange = configuration.minServerVersion ... configuration.maxServerVersion
            guard supportedRange.contains(banner.serverVersion) else {
                await transport.close()
                self.frameConnection = nil
                let err = IBClientError.unsupportedServerVersion(
                    actual: banner.serverVersion,
                    supportedRange: supportedRange
                )
                state = .disconnected(reason: .transportFailed("Unsupported server version \(banner.serverVersion.rawValue)"))
                emit(.sessionStateChanged(state))
                throw err
            }

            activeHandshake = HandshakeAttempt()
            let serverVersion = banner.serverVersion

            // Start inbound frame reader before sending `StartApi` so immediate replies are processed without delay.
            inboundTask = Task {
                await self.runInboundLoop(
                    connection: connection,
                    serverVersion: serverVersion,
                    generation: generation
                )
            }

            // Send `START_API` (`OUT 71`).
            try await sendRawWithoutSessionGate(
                .startApi(
                    IBStartApiRequest(
                        clientId: clientId,
                        optionalCapabilities: configuration.optionalCapabilities
                    )
                ),
                on: connection,
                serverVersion: serverVersion
            )

            // Wait for `NextValidId` + `ManagedAccounts` (or 2 s `ManagedAccounts` fallback), bounded by `handshakeTimeoutSeconds`.
            try await awaitHandshakeCompletion(generation: generation)

            // A second list right behind the first one can have ended it already.
            guard generation == connectionGeneration else { throw errorOfEnd(of: generation) }
            guard let completedHandshake = activeHandshake,
                  let resolvedNextOrderId = completedHandshake.receivedNextValidId
            else {
                throw IBClientError.handshakeTimedOut
            }
            guard let accounts = completedHandshake.receivedManagedAccounts, !accounts.isEmpty else { throw IBClientError.namedNoAccount }
            let usedFallback = completedHandshake.usedManagedAccountsFallback
            activeHandshake?.fallbackTask?.cancel()
            activeHandshake = nil

            if let current = nextOrderIdCounter {
                nextOrderIdCounter = max(current, resolvedNextOrderId)
            } else {
                nextOrderIdCounter = resolvedNextOrderId
            }

            let snapshot = IBSessionSnapshot(
                serverVersion: serverVersion,
                connectionTime: banner.connectionTime,
                clientId: clientId,
                nextValidOrderId: nextOrderIdCounter ?? resolvedNextOrderId,
                managedAccounts: accounts,
                usedManagedAccountsFallback: usedFallback,
                isReadOnlyAPI: state.session?.isReadOnlyAPI ?? false,
                isPausedByCompetingSession: false,
                farms: orderedFarms()
            )

            let isDifferentLogin = lastManagedAccounts.map { Set($0) != Set(accounts) } ?? false
            lastManagedAccounts = accounts
            let shouldReplay = replaySubscriptions && !isDifferentLogin
            if isDifferentLogin {
                outages.clearTapes()
                skippedMessageCount = 0
            }
            if !shouldReplay {
                clearTrackedSubscriptions()
            }

            // Every list of accounts was checked when it came (`handleManagedAccounts`). From here on orders may leave, when Keel may send.
            connection.lock.open()

            // IB's servers can be away from the first moment on (2110), before there is a session to say so.
            func opened() -> IBClientSessionState {
                guard let loss = upstreamLoss, loss.generation == generation else { return .connected(snapshot) }
                return .upstreamOutage(session: snapshot, lostAt: loss.at, code: loss.code)
            }
            if let previousOutageStart = outageLostAt, shouldReplay {
                state = opened()
                emit(.sessionStateChanged(state))
                logbook.connected(snapshot, state: state, isReplay: true, took: clock.now.timeIntervalSince(beganAt))
                startHeartbeatLoop(generation: generation)

                let replayed = try await replayAllActiveSubscriptions()
                guard generation == connectionGeneration else { throw errorOfEnd(of: generation) }
                // Connected to a Gateway that lost IB's servers meanwhile (2110, 1100): that outage goes on.
                guard state.isUpstreamHealthy else {
                    await emitBudgetSnapshot()
                    return snapshot
                }
                let restoredAt = clock.now
                let summary = BrokerOutageRecoverySummary(
                    lostAt: previousOutageStart,
                    restoredAt: restoredAt,
                    retryAttempts: max(1, outageRetryAttempts),
                    subscriptionsPreservedByGateway: false
                )
                outageLostAt = nil
                outageRetryAttempts = 0
                emit(.connectivityRestored(summary: summary, replayedRequests: replayed))
                await emitBudgetSnapshot()
                return snapshot
            } else {
                state = opened()
                // What an attempt before this one noted is no outage of this connection.
                if state.isUpstreamHealthy {
                    outageLostAt = nil
                    outageRetryAttempts = 0
                }
                emit(.sessionStateChanged(state))
                logbook.connected(snapshot, state: state, isReplay: isReconnect, took: clock.now.timeIntervalSince(beganAt))
                startHeartbeatLoop(generation: generation)

                if shouldReplay {
                    _ = try await replayAllActiveSubscriptions()
                }
                await emitBudgetSnapshot()
                guard generation == connectionGeneration else { throw errorOfEnd(of: generation) }
                return snapshot
            }
        } catch {
            if generation == connectionGeneration {
                await tearDownSession(
                    reason: .transportFailed(String(describing: mapToClientError(error))),
                    clearSubscriptions: false
                )
            } else {
                // Another attempt has taken over. What this one opened is its own to close, or it holds the client number for ever.
                await transport.close()
            }
            throw mapToClientError(error)
        }
    }

    /// What an attempt says whose connection was ended before it was done.
    private func errorOfEnd(of generation: UInt64) -> IBClientError {
        guard let lastEnd, lastEnd.generation == generation, lastEnd.reason == .notPaper else { return .notConnected }
        return .notPaper
    }

    private func wrapSendHandshake(on connection: IBFrameConnection) async throws {
        do {
            try await connection.sendClientHandshake(
                // A Gateway that is older than every version asked for hangs up without a word. Asked for any version, it names its own, and Keel
                // can say that it is too old (`establishSession`).
                minVersion: min(.v100Envelope, configuration.minServerVersion),
                maxVersion: configuration.maxServerVersion,
                connectOptions: configuration.connectOptions
            )
        } catch {
            throw mapToClientError(error)
        }
    }

    private func readBannerWithTimeout(on connection: IBFrameConnection) async throws -> IBServerHandshakeBanner {
        let timeoutSeconds = configuration.handshakeTimeoutSeconds
        let clock = self.clock
        return try await withThrowingTaskGroup(of: IBServerHandshakeBanner.self) { group in
            group.addTask {
                try await connection.readServerHandshakeBanner()
            }
            group.addTask {
                try await clock.sleep(seconds: timeoutSeconds)
                throw IBClientError.handshakeTimedOut
            }
            guard let first = try await group.next() else {
                throw IBClientError.handshakeTimedOut
            }
            group.cancelAll()
            return first
        }
    }

    private func awaitHandshakeCompletion(generation: UInt64) async throws {
        let timeoutSeconds = configuration.handshakeTimeoutSeconds
        let clock = self.clock
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                        Task {
                            await self.installHandshakeContinuation(continuation, generation: generation)
                        }
                    }
                } onCancel: {
                    Task {
                        await self.failHandshakeIfPending(
                            generation: generation,
                            error: .sessionClosed(.clientRequested)
                        )
                    }
                }
            }
            group.addTask {
                try await clock.sleep(seconds: timeoutSeconds)
                let error = await self.handshakeTookTooLong(generation: generation)
                await self.failHandshakeIfPending(generation: generation, error: error)
                throw error
            }
            _ = try await group.next()
            group.cancelAll()
        }
    }

    private func installHandshakeContinuation(
        _ continuation: CheckedContinuation<Void, any Error>,
        generation: UInt64
    ) {
        guard generation == connectionGeneration, var handshake = activeHandshake else {
            let early = earlyHandshakeFailure.flatMap { $0.generation == generation ? $0.error : nil }
            continuation.resume(throwing: early ?? IBClientError.sessionClosed(.clientRequested))
            return
        }
        if let failure = handshake.failure {
            continuation.resume(throwing: failure)
            return
        }
        if handshake.completed {
            continuation.resume()
            return
        }
        handshake.continuation = continuation
        activeHandshake = handshake
    }

    private func onManagedAccountsFallbackTimerFired(generation: UInt64) async {
        guard generation == connectionGeneration,
              var handshake = activeHandshake,
              !handshake.completed,
              handshake.receivedNextValidId != nil,
              handshake.receivedManagedAccounts == nil
        else {
            return
        }

        handshake.usedManagedAccountsFallback = true
        activeHandshake = handshake

        // Request `REQ_MANAGED_ACCTS` (`OUT 17`) so Gateway delivers the account list if it omitted the initial push. There is no
        // session without one: the limit of the handshake ends the wait.
        if let connection = frameConnection {
            let sv = state.session?.serverVersion ?? configuration.minServerVersion
            log.write(.gateway, "accounts-asked-again", ["connection": logbook.connection, "waited": configuration.managedAccountsFallbackDelaySeconds])
            try? await sendRawWithoutSessionGate(.reqManagedAccts, on: connection, serverVersion: sv)
        }
    }

    /// The limit of the handshake is over. A Gateway that has said everything but its accounts has named none.
    private func handshakeTookTooLong(generation: UInt64) -> IBClientError {
        guard generation == connectionGeneration, let handshake = activeHandshake, handshake.receivedNextValidId != nil else {
            return .handshakeTimedOut
        }
        return .namedNoAccount
    }

    private func failHandshakeIfPending(generation: UInt64, error: IBClientError) {
        guard generation == connectionGeneration,
              var handshake = activeHandshake,
              !handshake.completed
        else {
            return
        }
        handshake.fallbackTask?.cancel()
        handshake.fallbackTask = nil
        handshake.failure = error
        let waiter = handshake.continuation
        handshake.continuation = nil
        activeHandshake = handshake
        waiter?.resume(throwing: error)
    }

    // MARK: - 30 s `reqCurrentTime` Heartbeat Loop

    private func startHeartbeatLoop(generation: UInt64) {
        heartbeatTask?.cancel()
        let interval = configuration.heartbeatIntervalSeconds
        let clock = self.clock
        heartbeatTask = Task {
            while !Task.isCancelled {
                do {
                    try await clock.sleep(seconds: interval)
                } catch {
                    return
                }
                let keepRunning = await self.handleHeartbeatTick(generation: generation)
                if !keepRunning {
                    return
                }
            }
        }
    }

    private func handleHeartbeatTick(generation: UInt64) async -> Bool {
        guard generation == connectionGeneration, state.isConnectedToGateway else {
            return false
        }

        logbook.writeTrafficNowAndThen(await frameConnection?.traffic, history: await historyFigures(), now: clock.now)
        guard generation == connectionGeneration, state.isConnectedToGateway else { return false }
        // Late answers are a matter of their own: as long as anything comes, the Gateway is there.
        if liveness.messagesAtHeartbeat == liveness.messages {
            missedHeartbeatCount += 1
            log.write(.gateway, "heartbeat-missed", [
                "connection": logbook.connection, "missed": missedHeartbeatCount, "limit": configuration.maxMissedHeartbeats,
                "lastAnswer": lastHeartbeatAckAt, "lastMessage": liveness.lastMessage
            ])
            if missedHeartbeatCount >= configuration.maxMissedHeartbeats {
                await gatewayHangs(missed: missedHeartbeatCount)
                return false
            }
        } else {
            missedHeartbeatCount = 0
        }

        liveness.messagesAtHeartbeat = liveness.messages
        heartbeatsSentCount += 1
        do {
            try await send(.reqCurrentTime)
            return true
        } catch {
            return false
        }
    }

    func isStanding(_ generation: UInt64) -> Bool { generation == connectionGeneration && state.isConnectedToGateway }

    var hasOpenLines: Bool { !writtenLines.isEmpty }

    /// It said nothing at all although it was asked.
    func gatewayHangs(missed: Int) async {
        noteOutage()
        emit(.heartbeatTimedOut(missedCount: missed, at: clock.now))
        await tearDownSession(reason: .heartbeatTimedOut(missedCount: missed), clearSubscriptions: false)
    }

    /// What was on the screen is as old as the last message, not as the moment in which the loss was noticed.
    private func noteOutage() {
        outageLostAt = outageLostAt ?? liveness.lastMessage ?? clock.now
    }

    // MARK: - Outbound Request Sending

    /// Paces `request` through `PacingScheduler` and writes its encoded wire frame onto the active connection.
    public func send(_ request: IBRequest, askedBy place: String = #function) async throws {
        try await send(request, asLine: nil, question: ask(request, by: place))
    }

    /// Opens the question a request asks, for the log. The number is the same in every line up to the answer.
    func ask(_ request: IBRequest, by place: String) -> IBQuestion.ID? {
        guard !log.isSilent, let question = logbook.ask(request, by: place, now: clock.now) else { return nil }
        if slowQuestionsTask == nil {
            let clock = self.clock
            slowQuestionsTask = Task { [weak self] in
                while (try? await clock.sleep(seconds: IBQuestionBook.slowSeconds)) != nil {
                    guard let self, await self.nameSlowQuestions() else { return }
                }
            }
        }
        return question
    }

    /// Returns whether any question is open.
    private func nameSlowQuestions() -> Bool {
        logbook.questions.nameSlow(now: clock.now, log: log)
        guard logbook.questions.allOpen.isEmpty else { return true }
        slowQuestionsTask = nil
        return false
    }

    /// Waits for the turn of a request, and says which limit it waits for.
    private func turn(for request: IBRequest, question: IBQuestion.ID?) async throws -> IBPacingTurn {
        guard let question else { return try await pacing.turn(for: request) }
        let log = logbook.questions[question]?.isOnce == true ? KeelLog.silent : self.log
        return try await PacingScheduler.$whenItWaits.withValue({ limit, ahead in
            log.write(.question, "waiting", ["question": question, "limit": limit, "ahead": ahead])
        }) {
            do { return try await pacing.turn(for: request) } catch {
                logbook.drop(question, why: error is CancellationError ? "nobody waits for it any more" : String(describing: error), now: clock.now)
                throw error
            }
        }
    }

    /// With the number of a line of the budget, the request is dropped when nobody wants that line any more once its turn has come.
    func send(_ request: IBRequest, asLine lineNumber: Int32? = nil, question: IBQuestion.ID?) async throws {
        guard let connection = frameConnection,
              let serverVersion = activeServerVersion()
        else {
            logbook.drop(question, why: "there is no connection", now: clock.now)
            throw IBClientError.notConnected
        }
        // Nobody waits for the turn of a message that may not leave.
        try requireLeave(for: request, over: connection, question: question)
        guard isWorthSending(request) else {
            logbook.drop(question, why: "the question has ended already", now: clock.now)
            return
        }
        let generation = connectionGeneration
        let candles = Self.asksForCandles(request) ? BrokerAsker.attention : nil
        candles?.waits()
        let turn: IBPacingTurn
        do { turn = try await self.turn(for: request, question: question) } catch {
            candles?.endsWait(hasLeft: false)
            throw error
        }
        do {
            let hasLeft = try await sendInTurn(request, asLine: lineNumber, question: question, generation: generation, serverVersion: serverVersion)
            candles?.endsWait(hasLeft: hasLeft)
            // Nobody waits for this: until it is told, the message holds its place.
            Task { if hasLeft { await pacing.left(turn) } else { await pacing.didNotLeave(turn) } }
        } catch {
            candles?.endsWait(hasLeft: false)
            await pacing.didNotLeave(turn)
            throw error
        }
    }

    /// Returns whether the message was handed to the socket.
    private func sendInTurn(
        _ request: IBRequest, asLine lineNumber: Int32?, question: IBQuestion.ID?, generation: UInt64, serverVersion: IBServerVersion
    ) async throws -> Bool {
        guard generation == connectionGeneration,
              let liveConnection = frameConnection
        else {
            logbook.drop(question, why: "the connection was lost before its turn", now: clock.now)
            throw IBClientError.notConnected
        }
        // The switch may have gone on while it waited.
        try requireLeave(for: request, over: liveConnection, question: question)
        if let lineNumber {
            guard isStillWanted(request) else {
                logbook.drop(question, why: "nobody wants the line any more", now: clock.now)
                return false
            }
            writtenLines.insert(lineNumber)
        } else if Task.isCancelled, request.effect == .reads {
            logbook.drop(question, why: "nobody waits for it any more", now: clock.now)
            throw CancellationError()
        }
        logbook.leaves(request, question: question, now: clock.now)
        noteTape(request)
        limits.leaves(request, attention: BrokerAsker.attention, isRepeat: IBLimitsBook.asksAgain, isHeard: state.isUpstreamHealthy, now: clock.now)
        do {
            try await liveConnection.sendRequest(request, serverVersion: serverVersion)
        } catch {
            logbook.didNotLeave(request, question: question, error, now: clock.now)
            throw mapToClientError(error)
        }
        if lineNumber != nil { watchForSilence() }
        if case .cancelHistoricalData(let cancel) = request { Task { await pacing.historyEnded(cancel.reqId, isAnswered: false) } }
        return true
    }

    /// The lock of the connection is asked again directly before the bytes leave; here the log hears of it, and no line says that the
    /// message has left.
    private func requireLeave(for request: IBRequest, over connection: IBFrameConnection, question: IBQuestion.ID?) throws(IBClientError) {
        do { try connection.lock.check(request) } catch {
            guard error == .readOnly else {
                logbook.drop(question, why: "the connection was given up", now: clock.now)
                throw .notConnected
            }
            logbook.keptBack(request, question: question, switches: readOnly, now: clock.now)
            throw .readOnly
        }
    }

    /// Sends what the budget decided, in a task of its own: a line belongs to all its readers, so the one who asked for it first cannot
    /// take it along when he leaves.
    private func sendSequence(_ requests: [IBRequest]) async throws {
        guard !requests.isEmpty else { return }
        try await Task { for request in requests { try await self.sendLine(request) } }.value
    }

    func sendLine(_ request: IBRequest) async throws {
        if let ended = Self.lineEnded(by: request) {
            // Nobody has to end what was never asked for.
            guard writtenLines.remove(ended) != nil else {
                waitingLineRequests[ended]?.cancel()
                return
            }
            // The Gateway can let it go unheard now. It hears of it once, when IB's servers are back.
            guard state.isUpstreamHealthy else { return endedInOutage.append(request) }
            try await send(request)
        } else if let number = Self.lineOpened(by: request) {
            guard isStillWanted(request), !postponesTape(request) else { return }
            let sending = Task { try await self.send(request, asLine: number, question: self.ask(request, by: "line")) }
            waitingLineRequests[number] = sending
            defer { waitingLineRequests[number] = nil }
            do { try await sending.value } catch { if isStillWanted(request) { throw error } }
        } else {
            try await send(request)
        }
    }

    private static func lineOpened(by request: IBRequest) -> Int32? {
        switch request {
        case .reqMktData(let line): line.reqId
        case .reqMktDepth(let line): line.reqId
        case .reqTickByTickData(let line): line.reqId
        case .reqHistoricalData(let line): line.reqId
        case .reqScannerSubscription(let line): line.reqId
        default: nil
        }
    }

    private static func lineEnded(by request: IBRequest) -> Int32? {
        switch request {
        case .cancelMktData(let line): line.reqId
        case .cancelMktDepth(let line): line.reqId
        case .cancelTickByTickData(let line): line.reqId
        case .cancelHistoricalData(let line): line.reqId
        case .cancelScannerSubscription(let line): line.reqId
        default: nil
        }
    }

    /// Tells who has got a line, another line or none since the last time. Follows every change of the budget at once.
    func announceLines() {
        let numbers = marketDataBudget.lineNumbers
        let before = announcedLines
        announcedLines = numbers
        logbook.linesChanged(from: before, to: numbers, budget: marketDataBudget)
        for (owner, number) in numbers {
            if let known = before[owner], known == number { continue }
            if number != nil, case .quote(let target) = owner { quoteSnapshotsByTargetKey[target.key] = nil }
            emit(.lineChanged(owner, hasLine: number != nil, reqId: number))
        }
        startedDepthLines.formIntersection(marketDataBudget.activeDepthLines.map(\.reqId))
    }

    /// Announces a change of the budget and sends its requests. When they cannot be sent, `giveBack` takes the new reader out again:
    /// whoever gets an error has no line.
    private func carryOut(_ requests: [IBRequest], orElse giveBack: () -> [IBRequest] = { [] }) async throws {
        announceLines()
        do {
            try await sendSequence(requests)
        } catch {
            let undo = giveBack()
            announceLines()
            if state.isConnectedToGateway { try? await sendSequence(undo) }
            await emitBudgetSnapshot()
            throw error
        }
    }

    func sendRenewed(_ requests: [IBRequest]) async throws { try await carryOut(requests) }

    /// The same beside the loop that reads: the pacing can hold a request up for seconds, and the answers are read at once.
    private func carryOutBeside(_ requests: [IBRequest]) {
        announceLines()
        guard state.isConnectedToGateway, !requests.isEmpty else { return }
        Task { [weak self] in try? await self?.sendSequence(requests) }
    }

    private func sendRawWithoutSessionGate(
        _ request: IBRequest,
        on connection: IBFrameConnection,
        serverVersion: IBServerVersion
    ) async throws {
        let question = ask(request, by: "connecting")
        let turn = try await turn(for: request, question: question)
        logbook.leaves(request, question: question, now: clock.now)
        do {
            try await connection.sendRequest(request, serverVersion: serverVersion)
            await pacing.left(turn)
        } catch {
            await pacing.didNotLeave(turn)
            logbook.didNotLeave(request, question: question, error, now: clock.now)
            throw mapToClientError(error)
        }
    }

    private func activeServerVersion() -> IBServerVersion? {
        if let sv = state.session?.serverVersion {
            return sv
        }
        return nil
    }

    // MARK: - Reference-Counted Subscriptions (`MarketDataBudget` + Standing Replay)

    /// Sets and remembers `IBMarketDataType` (`1..4`), replaying it automatically after `1101` or socket reconnect.
    public func setMarketDataType(_ type: IBMarketDataType) async throws {
        desiredMarketDataType = type
        try await send(.reqMarketDataType(IBMarketDataTypeRequest(type: type)))
    }

    /// Acquires or shares a reference-counted market-data quote line (`95/100` budget; `.alert` lines shed first at `96th` line or error `101`).
    @discardableResult
    public func subscribeMarketData(
        target: IBSubscriptionTarget,
        role: IBQuoteConsumerRole = .foreground,
        genericTickList: String = "",
        marketDataOptions: [String: String] = [:]
    ) async throws -> IBQuoteLineEntry {
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        let outcome = marketDataBudget.acquireQuote(
            target: target,
            role: role,
            genericTickList: genericTickList,
            marketDataOptions: marketDataOptions,
            allocateReqId: { self.allocateRequestId() }
        )
        for shed in outcome.shedLines {
            emit(.quoteLineShed(shed))
        }
        try await carryOut(outcome.wireRequests) {
            marketDataBudget.releaseQuote(target: target, role: role, allocateReqId: { self.allocateRequestId() })
        }
        await emitBudgetSnapshot()
        return outcome.entry
    }

    /// Somebody has opened an instrument that waits for a line: it gets one, and the quote that was asked for longest ago waits instead.
    public func claimMarketData(target: IBSubscriptionTarget) async throws {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        guard let outcome = marketDataBudget.claimQuote(target: target, allocateReqId: { self.allocateRequestId() }) else { return }
        for shed in outcome.shedLines { emit(.quoteLineShed(shed)) }
        try await carryOut(outcome.wireRequests)
        await emitBudgetSnapshot()
    }

    /// IBKR has refused the quote for good: its place is free for another one, and there is nothing to end (`JN4-L7`).
    func noteRefusedQuote(target: IBSubscriptionTarget) async throws {
        let (ended, requests) = marketDataBudget.refuseQuote(target: target, allocateReqId: { self.allocateRequestId() })
        guard let ended else { return }
        writtenLines.remove(ended)
        try await carryOut(requests)
        await emitBudgetSnapshot()
    }

    /// Who keeps a line when there are too few (`A97`): the lines go to the highest places at once.
    func rankMarketData(_ places: [String: QuotePlace]) async throws {
        let (requests, shed) = marketDataBudget.rank(places, allocateReqId: { self.allocateRequestId() })
        guard !requests.isEmpty else { return }
        for record in shed { emit(.quoteLineShed(record)) }
        guard state.isConnectedToGateway else { return }
        try await carryOut(requests)
        await emitBudgetSnapshot()
    }

    /// Releases one reader lease on `target`'s quote subscription, sending `cancelMktData` only when the last reader leaves.
    public func unsubscribeMarketData(
        target: IBSubscriptionTarget,
        role: IBQuoteConsumerRole = .foreground
    ) async throws {
        let requests = marketDataBudget.releaseQuote(
            target: target,
            role: role,
            allocateReqId: { self.allocateRequestId() }
        )
        if marketDataBudget.quoteEntry(for: target) == nil {
            quoteSnapshotsByTargetKey.removeValue(forKey: target.key)
            outages.forgetLine(targetKey: target.key)
        }
        announceLines()
        if state.isConnectedToGateway, !requests.isEmpty {
            try await sendSequence(requests)
        }
        await emitBudgetSnapshot()
    }

    /// Latest accumulated decimal-accurate quote snapshot for `target`, if subscribed.
    public func quoteSnapshot(for target: IBSubscriptionTarget) -> IBLiveQuoteSnapshot? {
        quoteSnapshotsByTargetKey[target.key]
    }

    /// Unsubscribed Level 2 depth exchanges noted via `2152` for `target`.
    public func depthUnsubscribedExchanges(for target: IBSubscriptionTarget) -> [String] {
        depthUnsubscribedExchangesByTargetKey[target.key] ?? []
    }

    /// Acquires or shares a reference-counted Level 2 market-depth line (`<= 3` lines, LRU eviction).
    @discardableResult
    public func subscribeMarketDepth(
        target: IBSubscriptionTarget,
        numRows: Int32 = 10,
        isSmartDepth: Bool = true,
        marketDepthOptions: [String: String] = [:]
    ) async throws -> IBDepthLineEntry? {
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        let (entry, requests) = marketDataBudget.acquireDepth(
            target: target,
            numRows: numRows,
            isSmartDepth: isSmartDepth,
            marketDepthOptions: marketDepthOptions,
            allocateReqId: { self.allocateRequestId() }
        )
        try await carryOut(requests) { marketDataBudget.releaseDepth(target: target, allocateReqId: { self.allocateRequestId() }) }
        await emitBudgetSnapshot()
        return entry
    }

    /// Releases one reader lease on `target`'s Level 2 market-depth subscription.
    public func unsubscribeMarketDepth(target: IBSubscriptionTarget) async throws {
        let requests = marketDataBudget.releaseDepth(target: target, allocateReqId: { self.allocateRequestId() })
        announceLines()
        if marketDataBudget.activeDepthLines.first(where: { $0.target.key == target.key }) == nil {
            depthUnsubscribedExchangesByTargetKey.removeValue(forKey: target.key)
        }
        if state.isConnectedToGateway, !requests.isEmpty {
            try await sendSequence(requests)
        }
        await emitBudgetSnapshot()
    }

    /// Acquires or shares a reference-counted tick-by-tick Time & Sales stream (`<= 5` streams, `STK` only).
    @discardableResult
    public func subscribeTickByTick(
        target: IBSubscriptionTarget,
        tickType: String = "AllLast",
        numberOfTicks: Int32 = 0,
        ignoreSize: Bool = false
    ) async throws -> IBTickByTickLineEntry? {
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        let (entry, requests) = marketDataBudget.acquireTickByTick(
            target: target,
            tickType: tickType,
            numberOfTicks: numberOfTicks,
            ignoreSize: ignoreSize,
            allocateReqId: { self.allocateRequestId() }
        )
        try await carryOut(requests) {
            marketDataBudget.releaseTickByTick(target: target, tickType: tickType, allocateReqId: { self.allocateRequestId() })
        }
        await emitBudgetSnapshot()
        return entry
    }

    /// Releases one reader lease on `target`'s tick-by-tick Time & Sales stream.
    public func unsubscribeTickByTick(
        target: IBSubscriptionTarget,
        tickType: String = "AllLast"
    ) async throws {
        let requests = marketDataBudget.releaseTickByTick(
            target: target, tickType: tickType, allocateReqId: { self.allocateRequestId() }
        )
        announceLines()
        if state.isConnectedToGateway, !requests.isEmpty {
            try await sendSequence(requests)
        }
        await emitBudgetSnapshot()
    }

    /// Acquires or shares a `keepUpToDate` live candlestick subscription (`PacingScheduler` + `MarketDataBudget` shared 95/100 pool).
    @discardableResult
    public func subscribeLiveBars(
        streamKey: IBLiveBarStreamKey,
        formatDate: Int32 = 1,
        chartOptions: [String: String] = [:]
    ) async throws -> IBLiveBarLineEntry {
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        let outcome = marketDataBudget.acquireLiveBars(
            streamKey: streamKey,
            formatDate: formatDate,
            chartOptions: chartOptions,
            allocateReqId: { self.allocateRequestId() }
        )
        for shed in outcome.shedLines {
            emit(.quoteLineShed(shed))
        }
        try await carryOut(outcome.wireRequests) {
            marketDataBudget.releaseLiveBars(streamKey: streamKey, allocateReqId: { self.allocateRequestId() })
        }
        await emitBudgetSnapshot()
        return outcome.entry
    }

    /// Releases one reader lease on `streamKey`'s `keepUpToDate` live candlestick subscription.
    public func unsubscribeLiveBars(streamKey: IBLiveBarStreamKey) async throws {
        _ = try await releaseLiveBarLine(streamKey: streamKey)
    }

    /// Releases one reader lease on `streamKey`, returning `true` if a matching active or waiting line existed in the budget.
    func releaseLiveBarLine(streamKey: IBLiveBarStreamKey) async throws -> Bool {
        let wasPresent = marketDataBudget.hasLiveBar(streamKey: streamKey)
        let requests = marketDataBudget.releaseLiveBars(
            streamKey: streamKey,
            allocateReqId: { self.allocateRequestId() }
        )
        announceLines()
        if state.isConnectedToGateway, !requests.isEmpty {
            try await sendSequence(requests)
        }
        await emitBudgetSnapshot()
        return wasPresent
    }

    /// Acquires or shares a market scanner subscription (`<= 10` active scanners, clamped to `<= 50` rows).
    @discardableResult
    public func subscribeScanner(
        _ subscription: IBScannerSubscription
    ) async throws -> IBScannerLineEntry {
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        let (entry, _, requests) = marketDataBudget.acquireScanner(
            subscription: subscription,
            allocateReqId: { self.allocateRequestId() }
        )
        do {
            try await carryOut(requests) { marketDataBudget.releaseScanner(key: entry.key) }
        } catch {
            grantWaitingScannerSlots()
            throw error
        }
        await emitBudgetSnapshot()
        return entry
    }

    /// Releases one reader lease on a market scanner subscription.
    public func unsubscribeScanner(_ subscription: IBScannerSubscription) async throws {
        let requests = marketDataBudget.releaseScanner(subscription: subscription)
        if state.isConnectedToGateway, !requests.isEmpty {
            try await sendSequence(requests)
        }
        grantWaitingScannerSlots()
        await emitBudgetSnapshot()
    }

    /// Subscribes standing account positions (`REQ_POSITIONS`, replayed on `1101` / reconnect).
    public func subscribePositions() async throws {
        isPositionsSubscribed = true
        try await send(.reqPositions)
    }

    public func unsubscribePositions() async throws {
        isPositionsSubscribed = false
        if state.isConnectedToGateway {
            try await send(.cancelPositions)
        }
    }

    /// Subscribes standing `REQ_ACCT_DATA` account values/portfolio updates for `account`.
    public func subscribeAccountUpdates(account: String) async throws {
        subscribedAccountUpdatesCode = account
        try await send(.reqAcctData(IBAccountDataRequest(subscribe: true, acctCode: account)))
    }

    public func unsubscribeAccountUpdates(account: String) async throws {
        if subscribedAccountUpdatesCode == account {
            subscribedAccountUpdatesCode = nil
        }
        if state.isConnectedToGateway {
            try await send(.reqAcctData(IBAccountDataRequest(subscribe: false, acctCode: account)))
        }
    }

    /// Subscribes standing 3-minute `REQ_ACCOUNT_SUMMARY` updates (`group`, `tags`), replayed on `1101` / reconnect.
    @discardableResult
    public func subscribeAccountSummary(group: String = "All", tags: String) async throws -> Int32 {
        let key = "\(group)|\(tags)"
        if let existing = standingAccountSummaries[key] {
            return existing.reqId
        }
        let reqId = allocateRequestId()
        standingAccountSummaries[key] = StandingAccountSummarySub(reqId: reqId, group: group, tags: tags)
        try await send(.reqAccountSummary(IBAccountSummaryRequest(reqId: reqId, group: group, tags: tags)))
        return reqId
    }

    public func unsubscribeAccountSummary(reqId: Int32) async throws {
        if let match = standingAccountSummaries.first(where: { $0.value.reqId == reqId }) {
            standingAccountSummaries.removeValue(forKey: match.key)
        }
        if state.isConnectedToGateway {
            try await send(.cancelAccountSummary(IBCancelAccountSummaryRequest(reqId: reqId)))
        }
    }

    /// Ends every standing account summary subscription (for example when leaving an account on the same connection).
    public func unsubscribeAccountSummaries() async throws {
        for sub in standingAccountSummaries.values {
            try await unsubscribeAccountSummary(reqId: sub.reqId)
        }
    }

    /// Subscribes standing account-level `REQ_PNL` updates, replayed on `1101` / reconnect.
    @discardableResult
    public func subscribePnL(account: String, modelCode: String = "") async throws -> Int32 {
        let key = "\(account)|\(modelCode)"
        if let existing = standingPnLSubscriptions[key] {
            return existing.reqId
        }
        let reqId = allocateRequestId()
        standingPnLSubscriptions[key] = StandingPnLSub(reqId: reqId, account: account, modelCode: modelCode)
        try await send(.reqPnL(IBPnLRequest(reqId: reqId, account: account, modelCode: modelCode)))
        return reqId
    }

    public func unsubscribePnL(account: String) async throws {
        for line in standingPnLSubscriptions.values where line.account == account { try await unsubscribePnL(reqId: line.reqId) }
    }

    public func unsubscribePnL(reqId: Int32) async throws {
        if let match = standingPnLSubscriptions.first(where: { $0.value.reqId == reqId }) {
            standingPnLSubscriptions.removeValue(forKey: match.key)
            givenUpPnLLines.insert(reqId)
        }
        if state.isConnectedToGateway {
            try await send(.cancelPnL(IBCancelPnLRequest(reqId: reqId)))
        }
    }

    /// Subscribes standing per-position `REQ_PNL_SINGLE` updates, replayed on `1101` / reconnect.
    @discardableResult
    public func subscribePnLSingle(account: String, modelCode: String = "", conId: Int32) async throws -> Int32 {
        let key = "\(account)|\(modelCode)|\(conId)"
        if let existing = standingPnLSingleSubscriptions[key] {
            return existing.reqId
        }
        let reqId = allocateRequestId()
        standingPnLSingleSubscriptions[key] = StandingPnLSingleSub(
            reqId: reqId,
            account: account,
            modelCode: modelCode,
            conId: conId
        )
        try await send(.reqPnLSingle(IBPnLSingleRequest(reqId: reqId, account: account, modelCode: modelCode, conId: conId)))
        return reqId
    }

    public func unsubscribePnLSingle(reqId: Int32) async throws {
        if let match = standingPnLSingleSubscriptions.first(where: { $0.value.reqId == reqId }) {
            standingPnLSingleSubscriptions.removeValue(forKey: match.key)
        }
        if state.isConnectedToGateway {
            try await send(.cancelPnLSingle(IBCancelPnLSingleRequest(reqId: reqId)))
        }
    }

    /// Ends the line of one position, whatever number it runs under by now: every outage gives it another one.
    public func unsubscribePnLSingle(account: String, modelCode: String = "", conId: Int32) async throws {
        guard let line = standingPnLSingleSubscriptions["\(account)|\(modelCode)|\(conId)"] else { return }
        try await unsubscribePnLSingle(reqId: line.reqId)
    }

    /// Subscribes exchange news bulletins (`REQ_NEWS_BULLETINS`), replayed on `1101` / reconnect.
    public func subscribeNewsBulletins(allMessages: Bool = true) async throws {
        standingNewsBulletinsAllMessages = allMessages
        try await send(.reqNewsBulletins(IBNewsBulletinsRequest(allMessages: allMessages)))
    }

    public func unsubscribeNewsBulletins() async throws {
        standingNewsBulletinsAllMessages = nil
        if state.isConnectedToGateway {
            try await send(.cancelNewsBulletins)
        }
    }

    /// Current `BrokerDataBudget` snapshot combining `MarketDataBudget` and `PacingScheduler`'s 10-minute history counter.
    public func currentDataBudget() async -> BrokerDataBudget {
        let histWeight = await pacing.historyWeightUsedInWindow()
        let paused = state.session?.isPausedByCompetingSession ?? false
        return marketDataBudget.brokerDataBudget(
            historyRequestsLast10Min: histWeight,
            historyRequestsPer10MinLimit: configuration.pacing.maxHistoryWeightPer10Min,
            isPausedByCompetingSession: paused
        )
    }

    // MARK: - High-Level One-Shot Queries (Config, Contracts, `SCHEDULE`, Search, Scanner, Two-Step What-If Preview)

    /// Reads Gateway configuration (`REQ_CONFIG`, `sv >= 219`), updating session `isReadOnlyAPI` from `api.settings.readOnlyApi`.
    public func fetchConfig() async throws -> IBConfigResponseEvent {
        let reqId = allocateRequestId()
        waits.insert(.request(reqId))
        defer { endWait(.request(reqId)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                configWaiters[reqId] = continuation
                limits.sending[reqId] = Task {
                    defer { self.limits.sending[reqId] = nil }
                    do {
                        try await self.send(.reqConfig(IBConfigRequest(reqId: reqId)))
                        self.limitWait(.request(reqId), configuration.requestAnswerSeconds) { client, late in
                            client.failConfigWaiter(reqId: reqId, error: late)
                        }
                    } catch {
                        self.failConfigWaiter(reqId: reqId, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.failConfigWaiter(reqId: reqId, error: CancellationError()) }
        }
    }

    /// Fetches all `IBContractDataEvent` rows for `contract` until `CONTRACT_DATA_END` (`IN 52`).
    /// `within`: how long the answer may take, where that is less than for other questions.
    public func fetchContractDetails(_ contract: IBWireContract, within seconds: TimeInterval? = nil) async throws -> [IBContractDataEvent] {
        let reqId = allocateRequestId()
        waits.insert(.request(reqId))
        defer { endWait(.request(reqId)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                contractDetailsWaiters[reqId] = ContractDetailsWaiter(continuation: continuation)
                limits.sending[reqId] = Task {
                    defer { self.limits.sending[reqId] = nil }
                    do {
                        try await self.send(.reqContractData(IBContractDataRequest(reqId: reqId, contract: contract)))
                        self.limitWait(.request(reqId), min(seconds ?? .infinity, configuration.requestAnswerSeconds)) { client, late in
                            client.failContractDetailsWaiter(reqId: reqId, error: late)
                        }
                    } catch {
                        self.failContractDetailsWaiter(reqId: reqId, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancelContractDetailsWaiter(reqId: reqId) }
        }
    }

    /// Queries IB historical `SCHEDULE` (`whatToShow: "SCHEDULE"`, `barSizeSetting: "1 day"`, paced via `PacingScheduler`).
    public func fetchHistoricalSchedule(
        contract: IBWireContract,
        duration: String = "35 D",
        useRTH: Bool = true,
        endDateTime: String = ""
    ) async throws -> IBHistoricalScheduleEvent {
        let reqId = allocateRequestId()
        let normalizedEnd = endDateTime.isEmpty ? "" : (IBTimeText.moment(endDateTime).map(IBTimeText.utc) ?? endDateTime)
        let request = IBHistoricalDataRequest(
            reqId: reqId,
            contract: contract,
            endDateTime: normalizedEnd,
            barSizeSetting: "1 day",
            duration: duration,
            useRTH: useRTH,
            whatToShow: "SCHEDULE",
            formatDate: 1,
            keepUpToDate: false
        )
        waits.insert(.request(reqId))
        defer { endWait(.request(reqId)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                historicalScheduleWaiters[reqId] = continuation
                limits.sending[reqId] = Task {
                    defer { self.limits.sending[reqId] = nil }
                    do {
                        try await self.send(.reqHistoricalData(request))
                        self.limitWait(.request(reqId), configuration.requestAnswerSeconds) { client, late in
                            client.failHistoricalScheduleWaiter(reqId: reqId, error: late)
                        }
                    } catch {
                        self.failHistoricalScheduleWaiter(reqId: reqId, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancelHistoricalScheduleWaiter(reqId: reqId) }
        }
    }

    /// Builds a contract's `SessionSchedule` from `IBWireContractDetails`, automatically querying `whatToShow: "SCHEDULE"`
    /// when `liquidHours` is missing or contains a post-23x5 full-day span (`liquidHoursIsFullDaySpan == true`) so regular-session edges
    /// from `SCHEDULE` are preferred while keeping `HoursParser`'s inference as the fallback (`ANSWERS.md` T02, `PLAN.md` T21 §4).
    public func resolveContractSchedule(
        for domainContract: Contract,
        details: IBWireContractDetails,
        wireContract: IBWireContract? = nil,
        underlyingForOptionSchedule: IBWireContract? = nil,
        historicalDuration: String = "35 D",
        alwaysFetchHistoricalCalendar: Bool = false,
        asksForCalendar: Bool = true
    ) async -> (schedule: SessionSchedule, queriedHistoricalSchedule: Bool) {
        let sv = activeServerVersion() ?? configuration.maxServerVersion
        let supportsEarly = sv.supportsEarlySession

        let base: SessionSchedule
        switch domainContract.kind {
        case .stock, .etf:
            base = SessionSchedule(profile: .usEquities, hasEarlySession: supportsEarly)
        case .option:
            base = .usOptions
        case .index:
            base = .usIndices
        }

        let parsed = try? HoursParser.parse(
            tradingHours: HoursParser.inNewYorkTime(details.tradingHours, timeZoneId: details.timeZoneId) ?? domainContract.tradingHours,
            liquidHours: HoursParser.inNewYorkTime(details.liquidHours, timeZoneId: details.timeZoneId) ?? domainContract.liquidHours
        )

        var workingSchedule: SessionSchedule
        if let parsed {
            workingSchedule = base.applying(
                parsedHours: parsed,
                hasEarlySession: (domainContract.kind == .stock || domainContract.kind == .etf) ? supportsEarly : false,
                allowExtendedUpgrade: true
            )
        } else {
            workingSchedule = base
        }

        let hasAmbiguousRegularEdges: Bool = {
            guard let parsed else {
                return details.liquidHours == nil && domainContract.liquidHours == nil
            }
            if details.liquidHours == nil && domainContract.liquidHours == nil {
                return true
            }
            return parsed.daysByTradeDate.values.contains(where: \.liquidHoursIsFullDaySpan)
        }()

        guard asksForCalendar, hasAmbiguousRegularEdges || alwaysFetchHistoricalCalendar else {
            return (workingSchedule, false)
        }

        // `GATEWAY-FACTS.md` §Hours: options refuse `SCHEDULE` with `162 ("No data of type EODChart")`; use underlying if provided.
        let scheduleTargetContract: IBWireContract?
        if domainContract.kind == .option {
            scheduleTargetContract = underlyingForOptionSchedule
        } else {
            scheduleTargetContract = wireContract ?? IBWireContract(domainContract: domainContract)
        }

        guard let queryContract = scheduleTargetContract else {
            return (workingSchedule, false)
        }

        do {
            let scheduleEvent = try await sharedSchedule(
                of: queryContract, duration: historicalDuration,
                hours: domainContract.kind == .option ? nil : [details.tradingHours, details.liquidHours, details.timeZoneId]
            )
            var converted = IBHistoricalScheduleConverter.parse(scheduleEvent, ofRegularHours: true)
            let scheduleByDate = Dictionary(uniqueKeysWithValues: converted.days.map { ($0.tradeDate, $0) })

            // Prefer `SCHEDULE` regular-session edges over `HoursParser`'s full-day `liquidHours` inference (`ANSWERS.md` T02).
            if let parsed {
                var upgradedDays = parsed.daysByTradeDate
                for (date, daySummary) in upgradedDays where daySummary.liquidHoursIsFullDaySpan {
                    if let histDay = scheduleByDate[date],
                       let regOpen = histDay.regularOpenMinute,
                       let regClose = histDay.regularCloseMinute
                    {
                        let isHalf = regClose <= 810
                        let extClose: Int?
                        if let existingExt = daySummary.extendedCloseMinute {
                            extClose = existingExt
                        } else {
                            extClose = isHalf ? 1_020 : TradeDate.rollMinuteET
                        }
                        upgradedDays[date] = ParsedTradeDayHours(
                            tradeDate: date,
                            isClosed: false,
                            isHalfDay: isHalf,
                            tradingIntervals: daySummary.tradingIntervals,
                            liquidIntervals: histDay.liquidIntervals.isEmpty ? daySummary.liquidIntervals : histDay.liquidIntervals,
                            regularOpenMinute: regOpen,
                            regularCloseMinute: regClose,
                            extendedCloseMinute: extClose,
                            includesEarlyInTradingHours: daySummary.includesEarlyInTradingHours,
                            hasEarlyPauseGap: daySummary.hasEarlyPauseGap,
                            liquidHoursIsFullDaySpan: false
                        )
                    }
                }
                let upgradedParsed = ParsedContractHours(
                    sourceTimeZoneIdentifier: parsed.sourceTimeZoneIdentifier,
                    tradingIntervals: parsed.tradingIntervals,
                    liquidIntervals: parsed.liquidIntervals,
                    closedDates: parsed.closedDates,
                    gaps: parsed.gaps,
                    daysByTradeDate: upgradedDays
                )
                workingSchedule = base.applying(
                    parsedHours: upgradedParsed,
                    hasEarlySession: (domainContract.kind == .stock || domainContract.kind == .etf) ? supportsEarly : false,
                    allowExtendedUpgrade: true
                )
            }

            // The answer is that of the underlying, and options have hours of their own.
            if domainContract.kind == .option {
                converted.days = converted.days.map { IBBroker.optionDay($0, schedule: workingSchedule) }
            }
            if let range = converted.coveredRange {
                // Only apply historical holiday fill across dates up to the latest date returned by `SCHEDULE`
                // so future open days from `ContractDetails` are never marked as missing holidays.
                let knownOpenDates = workingSchedule.parsedOverrides.filter { !$0.value.isClosed }.map(\.key)
                var mergedDays = converted.days
                for openDate in knownOpenDates where range.contains(openDate) && scheduleByDate[openDate] == nil {
                    if let existing = workingSchedule.parsedOverrides[openDate] {
                        mergedDays.append(
                            HistoricalDaySchedule(
                                tradeDate: openDate,
                                tradingIntervals: existing.tradingIntervals,
                                liquidIntervals: existing.liquidIntervals,
                                regularOpenMinute: existing.regularOpenMinute,
                                regularCloseMinute: existing.regularCloseMinute,
                                extendedCloseMinute: existing.extendedCloseMinute,
                                includesEarlyInTradingHours: existing.includesEarlyInTradingHours,
                                hasEarlyPauseGap: existing.hasEarlyPauseGap
                            )
                        )
                    }
                }
                workingSchedule = workingSchedule.applyingHistoricalSchedule(
                    days: mergedDays,
                    coveredRange: range
                )
            }

            return (workingSchedule, true)
        } catch {
            // Keep `HoursParser` inference as fallback when `SCHEDULE` is refused or unavailable (`ANSWERS.md` T02).
            return (workingSchedule, true)
        }
    }

    /// Searches matching symbols via `REQ_MATCHING_SYMBOLS` (`OUT 81`), normalizing share-class punctuation (`BRK.B` -> `BRK B`)
    /// and enforcing `1 s` spacing through `PacingScheduler` (`GATEWAY-FACTS.md` §Search).
    public func searchSymbols(pattern: String) async throws -> [IBWireContractDescription] {
        let normalizedPattern = Contract.normalizeSymbolSearchQuery(pattern)
        guard !normalizedPattern.isEmpty else { return [] }
        let reqId = allocateRequestId()
        waits.insert(.request(reqId))
        defer { endWait(.request(reqId)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                symbolSearchWaiters[reqId] = continuation
                limits.sending[reqId] = Task {
                    defer { self.limits.sending[reqId] = nil }
                    do {
                        try await self.send(
                            .reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: reqId, pattern: normalizedPattern))
                        )
                        self.limitWait(.request(reqId), configuration.requestAnswerSeconds) { client, late in
                            client.failSymbolSearchWaiter(reqId: reqId, error: late)
                        }
                    } catch {
                        self.failSymbolSearchWaiter(reqId: reqId, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.failSymbolSearchWaiter(reqId: reqId, error: CancellationError()) }
        }
    }

    /// Executes a one-shot market scanner query, returning `[]` cleanly when IB Gateway answers with error `165` (`"no items retrieved"`; `ANSWERS.md`).
    /// Acquires a slot in `MarketDataBudget`'s scanner limit (`10`) while open and gives it back when it ends, fails, or is cancelled (`A233`).
    public func runScannerSnapshot(
        _ subscription: IBScannerSubscription,
        priority: IBScannerPriority = .foreground
    ) async throws -> [IBScannerDataElement] {
        var clamped = subscription
        let maxRows = configuration.budget.scannerRowsLimit
        let requestedRows = Int(clamped.numberOfRows ?? Int32(maxRows))
        clamped.numberOfRows = Int32(max(1, min(requestedRows, maxRows)))

        let reqId = try await acquireOneShotScannerSlot(priority: priority)
        waits.insert(.request(reqId))
        do {
            try Task.checkCancellation()
            guard state.isConnectedToGateway else {
                throw IBClientError.notConnected
            }
            let rows: [IBScannerDataElement] = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    scannerSnapshotWaiters[reqId] = continuation
                    limits.sending[reqId] = Task {
                        defer { self.limits.sending[reqId] = nil }
                        do {
                            try await self.send(
                                .reqScannerSubscription(
                                    IBScannerSubscriptionRequest(reqId: reqId, subscription: clamped)
                                )
                            )
                            self.limitWait(.request(reqId), configuration.requestAnswerSeconds) { client, late in
                                // IBKR keeps a scan that nobody ends, ten at most (`JN4-L1`).
                                Task { await client.cancelScannerSnapshotWaiter(reqId: reqId, error: late) }
                            }
                        } catch {
                            self.failScannerSnapshotWaiter(reqId: reqId, error: error)
                        }
                    }
                }
            } onCancel: {
                Task { await self.cancelScannerSnapshotWaiter(reqId: reqId) }
            }

            if state.isConnectedToGateway {
                if Task.isCancelled {
                    await Task { try? await self.send(.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: reqId))) }.value
                } else {
                    try? await send(.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: reqId)))
                }
            }
            endWait(.request(reqId))
            await releaseOneShotScannerSlot(reqId: reqId)
            return rows
        } catch {
            endWait(.request(reqId))
            await releaseOneShotScannerSlot(reqId: reqId)
            throw error
        }
    }

    private func acquireOneShotScannerSlot(priority: IBScannerPriority) async throws -> Int32 {
        try Task.checkCancellation()
        guard state.isConnectedToGateway else {
            throw IBClientError.notConnected
        }
        if marketDataBudget.hasFreeScannerSlot, !scannerSlotWaiters.contains(where: { $0.priority < priority }) {
            let reqId = allocateRequestId()
            _ = marketDataBudget.acquireOneShotScanner(reqId: reqId)
            await emitBudgetSnapshot()
            return reqId
        }
        let waiterId = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard state.isConnectedToGateway else {
                    continuation.resume(throwing: IBClientError.notConnected)
                    return
                }
                scannerSlotWaiters.append(ScannerSlotWaiter(id: waiterId, priority: priority, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelScannerSlotWaiter(id: waiterId) }
        }
    }

    private func cancelScannerSlotWaiter(id: UUID) {
        guard let idx = scannerSlotWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = scannerSlotWaiters.remove(at: idx)
        waiter.continuation.resume(throwing: CancellationError())
        grantWaitingScannerSlots()
    }

    private func grantWaitingScannerSlots() {
        guard state.isConnectedToGateway else { return }
        while marketDataBudget.hasFreeScannerSlot, !scannerSlotWaiters.isEmpty {
            var bestIdx = 0
            for idx in scannerSlotWaiters.indices.dropFirst() {
                if scannerSlotWaiters[idx].priority < scannerSlotWaiters[bestIdx].priority {
                    bestIdx = idx
                }
            }
            let waiter = scannerSlotWaiters.remove(at: bestIdx)
            let reqId = allocateRequestId()
            _ = marketDataBudget.acquireOneShotScanner(reqId: reqId)
            waiter.continuation.resume(returning: reqId)
        }
    }

    private func releaseOneShotScannerSlot(reqId: Int32) async {
        let released = marketDataBudget.releaseOneShotScanner(reqId: reqId)
        grantWaitingScannerSlots()
        if released {
            await emitBudgetSnapshot()
        }
    }

    /// Executes a what-if order preview (`whatIf = true`), waiting up to `3 s` for the margin-bearing `openOrder` frame in IB's two-step
    /// preview sequence and joining `warningText`, `suggestedSize`, and any trailing `201` rejection (`ANSWERS.md`, `GATEWAY-FACTS.md` §Previews).
    public func previewOrder(
        contract: IBWireContract,
        order rawOrder: IBWireOrder,
        attachedOrders: IBWireAttachedOrders? = nil
    ) async throws -> IBOrderPreviewResult {
        await takeNumberTurn()
        let orderId: Int32
        do { orderId = try allocateOrderId() } catch {
            endNumberTurn()
            throw error
        }
        var whatIfOrder = rawOrder
        whatIfOrder.orderId = orderId
        whatIfOrder.whatIf = true
        if whatIfOrder.transmit == nil {
            whatIfOrder.transmit = true
        }

        let request = IBPlaceOrderRequest(
            orderId: orderId,
            contract: contract,
            order: whatIfOrder,
            attachedOrders: attachedOrders
        )

        waits.insert(.preview(orderId))
        defer { endWait(.preview(orderId)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                orderPreviewWaiters[orderId] = OrderPreviewAccumulator(
                    orderId: orderId,
                    contract: contract,
                    order: whatIfOrder,
                    continuation: continuation
                )
                Task {
                    do {
                        defer { self.endNumberTurn() }
                        try await self.send(.placeOrder(request))
                        // A preview that has its first answer waits for the margins on its own timer.
                        self.limitWait(.preview(orderId), configuration.previewAnswerSeconds) { client, late in
                            guard client.orderPreviewWaiters[orderId]?.firstWarningOnlyState == nil else { return }
                            client.failOrderPreviewWaiter(orderId: orderId, error: late)
                        }
                    } catch {
                        self.failOrderPreviewWaiter(orderId: orderId, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.failOrderPreviewWaiter(orderId: orderId, error: CancellationError()) }
        }
    }

    // MARK: - Inbound Frame Loop & Event Dispatch

    private func runInboundLoop(
        connection: IBFrameConnection,
        serverVersion: IBServerVersion,
        generation: UInt64
    ) async {
        do {
            while !Task.isCancelled && generation == connectionGeneration {
                guard let frame = try await connection.readFrame() else {
                    // Clean EOF from transport.
                    if generation == connectionGeneration {
                        await handleUnexpectedTransportEnd(reason: .transportClosed)
                    }
                    return
                }
                if generation != connectionGeneration {
                    return
                }
                liveness.hears(at: clock.now)
                // The frame is whole, so the next one starts where it should: one message that Keel does not know, or cannot read, is
                // left out and counted. It does not cost the connection, on which orders work.
                let event: IBEvent
                do {
                    event = try IBMessageCodec.decodeEvent(
                        from: IBFrameCodec.decodeMessage(fromFramePayload: frame, serverVersion: serverVersion),
                        serverVersion: serverVersion
                    )
                } catch {
                    skippedMessageCount += 1
                    logbook.couldNotRead(frame, error, now: clock.now)
                    emit(.messageSkipped(count: skippedMessageCount, reason: String(describing: error)))
                    continue
                }
                logbook.received(event, frame: frame, now: clock.now)
                await handleInboundWireEvent(event, generation: generation)
            }
        } catch is CancellationError {
            return
        } catch {
            if generation == connectionGeneration {
                if case IBTransportError.ended(let code) = error { logbook.systemError = code }
                await handleUnexpectedTransportEnd(
                    reason: .transportFailed(String(describing: error))
                )
            }
        }
    }

    private func handleInboundWireEvent(_ event: IBEvent, generation: UInt64) async {
        if case .pnl(let pnl) = event, givenUpPnLLines.contains(pnl.reqId) { return }
        emit(.wireEvent(event))
        await noteForLimits(event)
        if let owner = lineOwner(of: event), !asksAgain(after: event) { emit(.lineEvent(owner, event)) }
        feedAnswers(event)

        switch event {
        case .nextValidId(let nextValid):
            handleNextValidId(nextValid, generation: generation)

        case .managedAccounts(let managed):
            await handleManagedAccounts(managed, generation: generation)

        case .currentTime(let timeEvent):
            missedHeartbeatCount = 0
            lastServerTimeEpochSeconds = timeEvent.currentTime
            lastHeartbeatAckAt = clock.now
            noteClocks(server: Double(timeEvent.currentTime), precision: 1)

        case .currentTimeInMillis(let millisEvent):
            missedHeartbeatCount = 0
            lastServerTimeEpochSeconds = millisEvent.currentTimeInMillis / 1_000
            lastHeartbeatAckAt = clock.now
            noteClocks(server: Double(millisEvent.currentTimeInMillis) / 1_000, precision: 0.001)

        case .configResponse(let configEvent):
            if let readOnly = configEvent.api?.settings?.readOnlyApi {
                updateSessionReadOnly(readOnly)
            }
            if let waiter = configWaiters.removeValue(forKey: configEvent.reqId) {
                waiter.resume(returning: configEvent)
            }

        case .contractData(let cd):
            if var waiter = contractDetailsWaiters[cd.reqId] {
                waiter.events.append(cd)
                contractDetailsWaiters[cd.reqId] = waiter
            }

        case .contractDataEnd(let cdEnd):
            if let waiter = contractDetailsWaiters.removeValue(forKey: cdEnd.reqId) {
                waiter.continuation.resume(returning: waiter.events)
            }

        case .historicalSchedule(let scheduleEvent):
            if let waiter = historicalScheduleWaiters.removeValue(forKey: scheduleEvent.reqId) {
                waiter.resume(returning: scheduleEvent)
            }

        case .symbolSamples(let samplesEvent):
            if let waiter = symbolSearchWaiters.removeValue(forKey: samplesEvent.reqId) {
                waiter.resume(returning: samplesEvent.contractDescriptions)
            }

        case .scannerData(let scannerEvent):
            if let waiter = scannerSnapshotWaiters.removeValue(forKey: scannerEvent.reqId) {
                waiter.resume(returning: scannerEvent.elements)
            }

        case .openOrder(let openOrderEvent):
            handleOpenOrder(openOrderEvent)

        case .marketDepth(let row):
            if marketDataBudget.depthEntry(forReqId: row.reqId) != nil { startedDepthLines.insert(row.reqId) }

        case .tickPrice(let tickPrice):
            handleQuoteTick(reqId: tickPrice.reqId) { $0.applyTickPrice(tickPrice) }
            if tickPrice.rawPrice ?? 0 > 0, let kind = tickPrice.tickKind {
                if [.bid, .ask, .last, .delayedBid, .delayedAsk, .delayedLast].contains(kind),
                   let entry = marketDataBudget.quoteEntry(forReqId: tickPrice.reqId) {
                    outages.noteRealPrice(targetKey: entry.target.key, reqId: tickPrice.reqId, at: clock.now)
                }
                if [.bid, .ask, .last, .delayedBid, .delayedAsk, .delayedLast, .close, .delayedClose].contains(kind) {
                    await priceCame(overLine: tickPrice.reqId)
                }
            }
            if tickPrice.rawPrice ?? 0 > 0, marketDataBudget.refusedQuoteGivesPrices(reqId: tickPrice.reqId) {
                writtenLines.insert(tickPrice.reqId)
                await emitBudgetSnapshot()
            }

        case .tickSize(let tickSize):
            handleQuoteTick(reqId: tickSize.reqId) { $0.applyTickSize(tickSize) }

        case .tickGeneric(let tickGeneric):
            handleQuoteTick(reqId: tickGeneric.reqId) { $0.applyTickGeneric(tickGeneric) }

        case .tickString(let tickString):
            handleQuoteTick(reqId: tickString.reqId) { $0.applyTickString(tickString) }

        case .tickOptionComputation(let tickOption):
            if tickOption.tickKind?.isDelayed == true {
                handleQuoteTick(reqId: tickOption.reqId) { $0.isDelayed = true }
            }

        case .marketDataType(let mdTypeEvent):
            if let kind = mdTypeEvent.kind {
                handleQuoteTick(reqId: mdTypeEvent.reqId) { $0.applyMarketDataType(kind) }
            }

        case .errorMessage(let errorEvent):
            await handleErrorMessage(errorEvent, generation: generation)

        default:
            break
        }
    }

    /// The distance of the clock of this Mac from the one of the Gateway, once a minute.
    private func noteClocks(server: TimeInterval, precision: Double) {
        log.count(.gateway, "heartbeat", of: "connection \(logbook.connection)", [
            "macIsAheadBy": clock.now.timeIntervalSince1970 - server, "precision": precision
        ])
    }

    private func handleNextValidId(_ event: IBNextValidIdEvent, generation: UInt64) {
        if let current = nextOrderIdCounter {
            nextOrderIdCounter = max(current, event.orderId)
        } else {
            nextOrderIdCounter = event.orderId
        }
        syncSessionSnapshotOrderId(nextOrderIdCounter ?? event.orderId)

        guard var handshake = activeHandshake, !handshake.completed else {
            return
        }
        handshake.receivedNextValidId = event.orderId

        if handshake.receivedManagedAccounts != nil {
            handshake.fallbackTask?.cancel()
            handshake.fallbackTask = nil
            handshake.completed = true
            let waiter = handshake.continuation
            handshake.continuation = nil
            activeHandshake = handshake
            waiter?.resume()
        } else {
            // Gate passed, wait up to `managedAccountsFallbackDelaySeconds` (`2.0 s`) for out-of-order `ManagedAccounts`.
            handshake.fallbackTask?.cancel()
            let delay = configuration.managedAccountsFallbackDelaySeconds
            let clock = self.clock
            handshake.fallbackTask = Task {
                do {
                    try await clock.sleep(seconds: delay)
                    await self.onManagedAccountsFallbackTimerFired(generation: generation)
                } catch {
                    // Cancelled when `ManagedAccounts` arrives before the 2 s fallback deadline.
                }
            }
            activeHandshake = handshake
        }
    }

    /// Paper accounts only (`H01`): every name, as IBKR wrote it, is a D, perhaps more capital letters, and digits. Whatever looks
    /// different is not let in; an empty piece of the list is no such name either, but for the one after the last comma.
    private func mayStay(with names: [Substring]) -> Bool {
        if let only = configuration.onlyAccounts { return names.contains { $0 == only.first ?? "" } && names.allSatisfy { only.contains(String($0)) } }
        return configuration.admitsLiveAccounts || names.allSatisfy { name in
            name.wholeMatch(of: /D[A-Z]*[0-9]+/) != nil && (try? AccountNumber(String(name)))?.mode == .paper
        }
    }

    private func handleManagedAccounts(_ event: IBManagedAccountsEvent, generation: UInt64) async {
        var names = event.accountsList.split(separator: ",", omittingEmptySubsequences: false)
        if names.last?.isEmpty == true { names.removeLast() }
        guard mayStay(with: names) else {
            // In the same moment nothing leaves any more, not even a question.
            frameConnection?.lock.end()
            log.write(.gateway, "not-paper", ["connection": logbook.connection, "accounts": names.count])
            failHandshakeIfPending(generation: generation, error: .notPaper)
            await tearDownSession(reason: .notPaper, clearSubscriptions: false)
            return
        }
        let accounts = event.accounts
        guard !accounts.isEmpty else {
            // It names nobody. A new connection goes on waiting for a list; a session whose accounts nobody knows any more ends.
            if state.isConnectedToGateway { await handleUnexpectedTransportEnd(reason: .transportFailed("the list of accounts is empty")) }
            return
        }

        if var handshake = activeHandshake, !handshake.completed {
            handshake.receivedManagedAccounts = accounts
            handshake.fallbackTask?.cancel()
            handshake.fallbackTask = nil
            if handshake.receivedNextValidId != nil {
                handshake.completed = true
                let waiter = handshake.continuation
                handshake.continuation = nil
                activeHandshake = handshake
                waiter?.resume()
            } else {
                activeHandshake = handshake
            }
        }

        updateSessionManagedAccounts(accounts)
        emit(.managedAccountsUpdated(accounts))
    }

    private func handleQuoteTick(reqId: Int32, mutate: (inout IBLiveQuoteSnapshot) -> Void) {
        guard let entry = marketDataBudget.quoteEntry(forReqId: reqId) else { return }
        var snapshot = quoteSnapshotsByTargetKey[entry.target.key] ?? IBLiveQuoteSnapshot()
        mutate(&snapshot)
        quoteSnapshotsByTargetKey[entry.target.key] = snapshot
        emit(.quoteSnapshotUpdated(target: entry.target, reqId: reqId, quote: snapshot))
    }

    // MARK: - Two-Step What-If Preview Coordinator (`ANSWERS.md`, `GATEWAY-FACTS.md` §Previews)

    private func handleOpenOrder(_ event: IBOpenOrderEvent) {
        guard var acc = orderPreviewWaiters[event.orderId], !acc.completed else {
            return
        }

        acc.latestContract = event.contract
        acc.latestOrder = event.order
        if let warn = event.orderState.warningText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !warn.isEmpty,
           !acc.warnings.contains(warn)
        {
            acc.warnings.append(warn)
        }

        let stateHasMargins = event.orderState.hasMarginFigures
            || event.orderState.hasOutsideRTHMarginFigures
            || event.orderState.suggestedSize != nil
            || event.orderState.rejectReason != nil

        if !stateHasMargins {
            // Step 1 of IB's two-step preview: warning-only `openOrder` with placeholder `0` commission.
            // Keep the warning and wait up to `3.0 s` (`previewMarginWaitTimeoutSeconds`) for the margin-bearing `openOrder`.
            acc.firstWarningOnlyState = event.orderState
            if acc.marginTimeoutTask == nil {
                let orderId = event.orderId
                let timeout = configuration.previewMarginWaitTimeoutSeconds
                let clock = self.clock
                acc.marginTimeoutTask = Task {
                    do {
                        try await clock.sleep(seconds: timeout)
                        self.completeOrderPreviewOnMarginTimeout(orderId: orderId)
                    } catch {
                        // Cancelled once margins arrive.
                    }
                }
            }
            orderPreviewWaiters[event.orderId] = acc
            return
        }

        // Margin-bearing `openOrder` arrived!
        acc.marginTimeoutTask?.cancel()
        acc.marginTimeoutTask = nil
        if acc.firstWarningOnlyState != nil {
            acc.receivedTwoStepUpdate = true
        }
        acc.marginState = mergePreviewOrderStates(
            earlier: acc.firstWarningOnlyState,
            later: event.orderState,
            joinedWarnings: acc.warnings
        )

        let likelyFollowedBy201: Bool = {
            if event.orderState.suggestedSize != nil || event.orderState.rejectReason != nil {
                return true
            }
            if let eqAfter = event.orderState.equityWithLoanAfter,
               let initAfter = event.orderState.initMarginAfter,
               eqAfter < initAfter
            {
                return true
            }
            return false
        }()

        if likelyFollowedBy201 {
            // Wait briefly for the trailing `201` rejection that IB sends right after `openOrder` with `suggestedSize` (`GATEWAY-FACTS.md` §Previews).
            acc.awaitingTrailing201 = true
            let orderId = event.orderId
            let grace = configuration.previewTrailingRejectGraceSeconds
            let clock = self.clock
            acc.trailing201Task?.cancel()
            acc.trailing201Task = Task {
                do {
                    try await clock.sleep(seconds: grace)
                    self.completeOrderPreviewAfter201Grace(orderId: orderId, trailing201: nil)
                } catch {
                    // Cancelled as soon as `201` arrives.
                }
            }
            orderPreviewWaiters[event.orderId] = acc
        } else {
            orderPreviewWaiters.removeValue(forKey: event.orderId)
            acc.completed = true
            let finalResult = buildPreviewResult(from: acc, trailing201: nil)
            acc.continuation.resume(returning: finalResult)
        }
    }

    private func completeOrderPreviewOnMarginTimeout(orderId: Int32) {
        guard var acc = orderPreviewWaiters.removeValue(forKey: orderId), !acc.completed else {
            return
        }
        acc.completed = true
        acc.trailing201Task?.cancel()
        let result = buildPreviewResult(from: acc, trailing201: nil)
        acc.continuation.resume(returning: result)
    }

    private func completeOrderPreviewAfter201Grace(orderId: Int32, trailing201: IBClassifiedError?) {
        guard var acc = orderPreviewWaiters.removeValue(forKey: orderId), !acc.completed else {
            return
        }
        acc.completed = true
        acc.marginTimeoutTask?.cancel()
        acc.trailing201Task?.cancel()
        let result = buildPreviewResult(from: acc, trailing201: trailing201)
        acc.continuation.resume(returning: result)
    }

    private func mergePreviewOrderStates(
        earlier: IBWireOrderState?,
        later: IBWireOrderState,
        joinedWarnings: [String]
    ) -> IBWireOrderState {
        var merged = later
        if !joinedWarnings.isEmpty {
            merged.warningText = joinedWarnings.joined(separator: "\n")
        } else if merged.warningText == nil {
            merged.warningText = earlier?.warningText
        }
        if merged.suggestedSize == nil {
            merged.suggestedSize = earlier?.suggestedSize
        }
        if merged.rejectReason == nil {
            merged.rejectReason = earlier?.rejectReason
        }
        return merged
    }

    private func buildPreviewResult(
        from acc: OrderPreviewAccumulator,
        trailing201: IBClassifiedError?
    ) -> IBOrderPreviewResult {
        var state = acc.marginState ?? acc.firstWarningOnlyState ?? IBWireOrderState()
        var allWarnings = acc.warnings
        if let trailing201 {
            if state.rejectReason == nil {
                state.rejectReason = trailing201.message
            }
            if !allWarnings.contains(trailing201.message) {
                allWarnings.append(trailing201.message)
            }
        }
        if !allWarnings.isEmpty {
            state.warningText = allWarnings.joined(separator: "\n")
        }
        return IBOrderPreviewResult(
            orderId: acc.orderId,
            contract: acc.latestContract ?? acc.contract,
            order: acc.latestOrder ?? acc.order,
            orderState: state,
            warnings: allWarnings,
            suggestedSize: state.suggestedSize,
            trailingRejection201: trailing201,
            receivedTwoStepMarginUpdate: acc.receivedTwoStepUpdate
        )
    }

    // MARK: - Error Classification, Pacing Feedback, Line Shedding & `1100`/`1101`/`1102` Recovery

    private func handleErrorMessage(_ event: IBErrorMessageEvent, generation: UInt64) async {
        let classified = IBErrorClassifier.classify(event)
        if !logbook.isEmptyEarlyHour(classified) { log.write(.error, String(classified.code), ([
            "code": classified.code, "text": classified.message, "about": event.id == IBWireSentinels.noValidId ? nil : event.id,
            "question": logbook.questions.open(.request(event.id)) ?? logbook.questions.open(.order(event.id)),
            "madeOfIt": String(describing: classified.category), "severity": String(describing: classified.severity),
            "isNotice": classified.isNonFailingNotice, "reject": classified.advancedOrderRejectJson, "connection": logbook.connection
        ] as LogFields).with(logbook.questions.subject(of: event.id)), atMostPerMinute: 60, per: "\(classified.code)") }
        logbook.refused(classified, now: clock.now)
        emit(.classifiedError(classified))
        if classified.category == .maxMessageRateExceeded { return await tooManyMessages(classified) }
        if limits.forgives(event) { return }
        await noteEndedLine(event.id, classified)

        switch classified.category {
        case .maxMessageRateExceeded:
            break

        case .maxMarketDataLinesReached:
            // Error `101`: shed oldest `.alert`-only stream first and retry if foreground. A one-time question is refused, and that is all.
            guard marketDataBudget.quoteEntry(forReqId: event.id) != nil || marketDataBudget.liveBarEntry(forReqId: event.id) != nil else {
                failPendingRequestWaiters(forReqId: event.id, classified: classified)
                break
            }
            let resolution = marketDataBudget.handleMaxTickersError101(
                failedReqId: event.id,
                allocateReqId: { self.allocateRequestId() }
            )
            for shed in resolution.shedLines {
                log.write(.line, "given-back", [
                    "symbol": shed.target.symbol, "request": shed.cancelledReqId, "why": String(describing: shed.reason), "onlyAlerts": shed.wasAlertOnly
                ])
                emit(.quoteLineShed(shed))
            }
            carryOutBeside(resolution.wireRequests)
            await emitBudgetSnapshot()
            tryForMoreLines()

        case .historicalPacingViolation:
            await historyWasTooMuch(event.id)
            failPendingRequestWaiters(forReqId: event.id, classified: classified)

        case .readOnlyAPI:
            updateSessionReadOnly(true)
            emit(.readOnlyDetected(code: classified.code, message: classified.message))
            if event.id == IBWireSentinels.noValidId { failAnswers(classified: classified) }
            failPendingRequestWaiters(forReqId: event.id, classified: classified)

        case .competingLiveSession:
            // Said to one request by its number (also `162` about the trading days): nobody waits for its answer any longer.
            failPendingRequestWaiters(forReqId: event.id, classified: classified)
            if event.id == IBWireSentinels.noValidId {
                await pricesAreTaken(classified.message)
            } else {
                lineStopped(event.id, classified.message)
            }

        case .dataFarmStatus:
            if let farm = classified.farmStatus {
                recordFarmStatus(farm)
                emit(.farmStatusUpdated(farm))
            }

        case .depthUnsubscribedExchangesNote(let exchanges):
            // Notice `2152`: a note naming unsubscribed depth venues, NOT an error (`ANSWERS.md`, `GATEWAY-FACTS.md`).
            let depthEntry = marketDataBudget.depthEntry(forReqId: event.id)
            if let target = depthEntry?.target, !exchanges.isEmpty {
                depthUnsubscribedExchangesByTargetKey[target.key] = exchanges
            }
            emit(
                .depthUnsubscribedExchangesNoted(
                    reqId: event.id,
                    target: depthEntry?.target,
                    exchanges: exchanges,
                    message: classified.message
                )
            )

        case .emptyScannerResult:
            // Error `165` `"no items retrieved"`: resolve one-shot scanner query as `[]`, NOT an error (`ANSWERS.md`).
            if let waiter = scannerSnapshotWaiters.removeValue(forKey: event.id) {
                waiter.resume(returning: [])
            }

        case .connectivityLost, .connectivityBrokenOnConnect:
            // `1100` or `2110` (`IB-INTERFACES.md` §3): upstream IBKR link lost.
            let lostInstant = outageLostAt ?? clock.now
            outageLostAt = lostInstant
            upstreamLoss = (generation, lostInstant, classified.code)
            if let snap = state.session {
                state = .upstreamOutage(session: snap, lostAt: lostInstant, code: classified.code)
                emit(.sessionStateChanged(state))
            }
            log.write(.gateway, "ibkr-lost", ["connection": logbook.connection, "code": classified.code, "lostAt": lostInstant])
            logbook.loseAnswers(now: clock.now)
            logbook.keeper?.putAside(why: "connection-lost", ["code": classified.code])
            emit(.connectivityLost(code: classified.code, lostAt: lostInstant, message: classified.message))
            // What was asked before the loss gets no answer any more (`GATEWAY-FACTS.md`): nobody waits for it.
            failAllOneShotWaiters(with: IBClientError.classifiedGatewayError(classified))
            cancelSilentLineCheck()
            outages.serversLost(at: clock.now)
            await pacing.forgetOpenHistory()

        case .connectivityRestoredDataLost:
            // `1101`: upstream IBKR link restored, subscriptions were wiped -> full restore replay!
            takeFarms(namedIn: classified.message)
            failAnswersOfTheOutage()
            await handleUpstreamRestored(subscriptionsPreservedByGateway: false)

        case .connectivityRestoredDataMaintained:
            // `1102`: upstream IBKR link restored, subscriptions were kept by IB Gateway -> do NOT re-subscribe lines!
            takeFarms(namedIn: classified.message)
            failAnswersOfTheOutage()
            await handleUpstreamRestored(subscriptionsPreservedByGateway: true)

        case .clientIdInUse, .socketPortReset, .transportDisconnected:
            let reason = IBSessionDisconnectReason.fatalGatewayError(
                code: classified.code,
                message: classified.message
            )
            failHandshakeIfPending(generation: generation, error: .classifiedGatewayError(classified))
            await tearDownSession(reason: reason, clearSubscriptions: false)

        default:
            failPendingRequestWaiters(forReqId: event.id, classified: classified)
        }
    }

    // MARK: - Another session of the login has the prices

    /// The real Gateway says `10197` of one request at a time, and not only when another session has the prices: also of a contract without
    /// any, of a one-time quote and of a line given up before its first price, while every other line goes on (`GATEWAY-FACTS.md`). So the
    /// line that is named stands still, and the login is judged when no further refusal has come for a while.
    private func lineStopped(_ reqId: Int32, _ message: String) {
        guard let line = marketDataBudget.quoteEntry(forReqId: reqId) else { return }
        stoppedLines.insert(reqId)
        hasPriceSinceRefusal = false
        emit(.quoteStopped(line.target))
        competitionTask?.cancel()
        competitionTask = Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: Self.secondsOfSilence)) != nil, !Task.isCancelled else { return }
            await self?.judgeSilence(message)
        }
    }

    /// So long no line may bring a price behind the last refusal, before Keel says that another session has the prices.
    private static let secondsOfSilence = 3.0

    private func judgeSilence(_ message: String) async {
        competitionTask = nil
        let lines = tellingLines
        stoppedLines.formIntersection(marketDataBudget.activeQuoteLines.compactMap(\.reqId))
        guard case .connected = state, !hasPriceSinceRefusal, lines.count(where: stoppedLines.contains) * 2 > lines.count else { return }
        await pricesAreTaken(message)
    }

    private func pricesAreTaken(_ message: String) async {
        updateSessionCompetingPause(true)
        emit(.competingSessionPaused(message: message))
        await emitBudgetSnapshot()
    }

    /// The lines whose prices tell whether the login has them. Delayed ones can go on beside another session: they count when there are
    /// no others.
    private var tellingLines: [Int32] {
        let lines = marketDataBudget.activeQuoteLines.compactMap { line in line.reqId.map { (number: $0, key: line.target.key) } }
        let live = lines.filter { line in
            guard let snapshot = quoteSnapshotsByTargetKey[line.key] else { return true }
            return !snapshot.effectiveFeedKind.isDelayed
        }
        return (live.isEmpty ? lines : live).map(\.number)
    }

    /// IB does not say when the other session of the login has ended: the prices come again.
    private func priceCame(overLine reqId: Int32) async {
        let isPaused = if case .connected(let session) = state { session.isPausedByCompetingSession } else { false }
        guard isPaused || competitionTask != nil || !stoppedLines.isEmpty else { return }
        stoppedLines.remove(reqId)
        guard isPaused || competitionTask != nil, tellingLines.contains(reqId) else { return }
        hasPriceSinceRefusal = true
        guard isPaused else { return }
        stoppedLines = []
        updateSessionCompetingPause(false)
        await emitBudgetSnapshot()
    }

    /// A book or a tape the Gateway refuses holds no line. When there were too many, it waits for one of the others to close; a book that
    /// IB stops (`316`) is asked for again, once per book that has begun.
    private func noteEndedLine(_ reqId: Int32, _ error: IBClassifiedError) async {
        guard reqId != IBWireSentinels.noValidId, !error.isNonFailingNotice, error.category != .competingLiveSession, error.code != 317
        else { return }
        let allocate: () -> Int32 = { self.allocateRequestId() }
        if let line = marketDataBudget.depthEntry(forReqId: reqId) {
            writtenLines.remove(reqId)
            if error.code == 316, startedDepthLines.contains(reqId) {
                carryOutBeside(marketDataBudget.renewDepth(target: line.target, allocateReqId: allocate).map { [$0] } ?? [])
            } else {
                if error.code != 309 { emit(.lineRefused(.depth(line.target), error)) }
                carryOutBeside(marketDataBudget.refuseDepth(reqId: reqId, waits: error.code == 309, allocateReqId: allocate))
            }
        } else if let line = marketDataBudget.tickByTickEntry(forReqId: reqId) {
            writtenLines.remove(reqId)
            if error.code != 10_190 { emit(.lineRefused(.tape(line.target), error)) }
            carryOutBeside(marketDataBudget.refuseTickByTick(reqId: reqId, waits: error.code == 10_190, allocateReqId: allocate))
            if error.code == 10_190 { askLaterForTapes() }
        } else {
            return
        }
        await emitBudgetSnapshot()
    }

    /// `10190` counts the streams of a program that has just ended too: half a minute later there may be a place, else every minute, as
    /// long as somebody wants the trades (`A110`).
    private func askLaterForTapes(after seconds: Double = 30) {
        guard tapeRetryTask == nil else { return }
        tapeRetryTask = Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
            await self?.asksForRefusedTapes()
        }
    }

    private func asksForRefusedTapes() async {
        tapeRetryTask = nil
        guard marketDataBudget.hasRefusedTapes else { return }
        guard state.isConnectedToGateway else { return askLaterForTapes(after: 60) }
        carryOutBeside(marketDataBudget.askForRefusedTapes { self.allocateRequestId() })
        askLaterForTapes(after: 60)
        await emitBudgetSnapshot()
    }

    func failPendingRequestWaiters(forReqId reqId: Int32, classified: IBClassifiedError) {
        guard reqId != IBWireSentinels.noValidId else { return }

        // Check active what-if preview waiters first:
        // If `201` arrives after `openOrder` with margins/`suggestedSize`, join `201` to the preview instead of throwing!
        if let previewAcc = orderPreviewWaiters[reqId], !previewAcc.completed {
            if classified.code == 201 && (previewAcc.marginState != nil || previewAcc.awaitingTrailing201) {
                completeOrderPreviewAfter201Grace(orderId: reqId, trailing201: classified)
                return
            }
            // A code without a meaning of its own can be a warning: the figures come after it, or they do not.
            let isDoubtful = classified.category == .otherError
            if classified.isNonFailingNotice || isDoubtful {
                var updated = previewAcc
                if isDoubtful, updated.firstWarningOnlyState == nil, updated.marginTimeoutTask == nil {
                    let clock = self.clock
                    let seconds = configuration.previewMarginWaitTimeoutSeconds
                    updated.marginTimeoutTask = Task {
                        guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
                        if self.orderPreviewWaiters[reqId]?.firstWarningOnlyState != nil {
                            self.completeOrderPreviewOnMarginTimeout(orderId: reqId)
                        } else {
                            self.failOrderPreviewWaiter(orderId: reqId, error: IBClientError.classifiedGatewayError(classified))
                        }
                    }
                }
                if !updated.warnings.contains(classified.message) {
                    updated.warnings.append(classified.message)
                }
                orderPreviewWaiters[reqId] = updated
                return
            }
            failOrderPreviewWaiter(orderId: reqId, error: IBClientError.classifiedGatewayError(classified))
            return
        }

        guard !classified.isNonFailingNotice else { return }
        let clientErr = IBClientError.classifiedGatewayError(classified)
        failAnswers(classified: classified)

        if let waiter = configWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: clientErr)
        }
        if let waiter = contractDetailsWaiters.removeValue(forKey: reqId) {
            waiter.continuation.resume(throwing: clientErr)
        }
        if let waiter = historicalScheduleWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: clientErr)
        }
        if let waiter = symbolSearchWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: clientErr)
        }
        if let waiter = scannerSnapshotWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: clientErr)
        }
    }

    /// Another program may have given its lines back: while the ceiling of a 101 stands, Keel goes a little above it every minute.
    private func tryForMoreLines() {
        guard ceilingTask == nil else { return }
        let clock = self.clock
        ceilingTask = Task { [weak self] in
            while (try? await clock.sleep(seconds: MarketDataBudget.secondsUntilMoreLines)) != nil {
                guard let self, await self.raiseLineCeiling() else { return }
            }
        }
    }

    /// Returns whether there is more to try for.
    private func raiseLineCeiling() async -> Bool {
        let requests = marketDataBudget.raiseCeiling(allocateReqId: { self.allocateRequestId() })
        guard marketDataBudget.dynamicError101Ceiling != nil else {
            ceilingTask = nil
            carryOutBeside(requests)
            await emitBudgetSnapshot()
            return false
        }
        carryOutBeside(requests)
        await emitBudgetSnapshot()
        return true
    }

    private func handleUpstreamRestored(subscriptionsPreservedByGateway keptByGateway: Bool) async {
        // The lines were being asked for again when the servers went away once more, or a price farm broke:
        // nobody has kept what was never asked for or what the price farm dropped (`A96`, `A250`).
        cancelSilentLineCheck()
        let back = outages.serversReturned()
        let subscriptionsPreservedByGateway = keptByGateway && !back.wasBrokenOff && !back.priceFarmBroke
        let restoredAt = clock.now
        let lostAt = outageLostAt ?? restoredAt
        let attempts = max(1, outageRetryAttempts == 0 ? 1 : outageRetryAttempts)
        outageLostAt = nil
        upstreamLoss = nil
        outageRetryAttempts = 0
        log.write(.gateway, "ibkr-back", [
            "connection": logbook.connection, "lostAt": lostAt, "away": restoredAt.timeIntervalSince(lostAt), "keptTheLines": subscriptionsPreservedByGateway,
            "brokeOffAReplay": back.wasBrokenOff, "priceFarmBroke": back.priceFarmBroke
        ])

        if var snap = state.session {
            snap.isPausedByCompetingSession = false
            snap.farms = orderedFarms()
            state = .connected(snap)
            emit(.sessionStateChanged(state))
        }

        let summary = BrokerOutageRecoverySummary(
            lostAt: lostAt,
            restoredAt: restoredAt,
            retryAttempts: attempts,
            subscriptionsPreservedByGateway: subscriptionsPreservedByGateway
        )
        restoreReplayTask?.cancel()
        let ended = endedInOutage
        endedInOutage = []
        if keptByGateway, !ended.isEmpty { Task { [weak self] in for request in ended { try? await self?.send(request) } } }
        guard !subscriptionsPreservedByGateway else {
            // Nobody answers any more what was asked before the loss: its places are free.
            await pacing.forgetOpenHistory()
            // `1102`: Gateway maintained all market-data, depth, tick-by-tick, live-bar, and scanner subscriptions!
            restoreReplayTask = nil
            lastReplayRequestCount = 0
            scheduleSilentLineCheck(lossAt: lostAt, reason: "1102")
            emit(.connectivityRestored(summary: summary, replayedRequests: []))
            await emitBudgetSnapshot()
            return
        }
        // `1101`: Gateway lost market-data and streaming subscriptions -> clear duplicate cooldowns and replay everything with fresh
        // `reqId`s. The pacing can hold that up for seconds, so it runs beside the loop that reads: the answers are read at once.
        let generation = connectionGeneration
        // Of a replay that was broken off some lines run already, under numbers that are given up now.
        let running = keptByGateway ? endsOfLines { writtenLines.contains($0) } : []
        writtenLines.removeAll()
        let replay = outages.beginReplay()
        restoreReplayTask = Task { [weak self] in
            for request in running { try? await self?.send(request) }
            await self?.replayAfterDataLoss(summary, generation: generation, replay: replay)
        }
    }

    private func replayAfterDataLoss(_ summary: BrokerOutageRecoverySummary, generation: UInt64, replay: Int) async {
        guard !Task.isCancelled, generation == connectionGeneration else { return }
        await pacing.forgetOpenHistory()
        guard !Task.isCancelled, generation == connectionGeneration else { return }
        let replayedRequests = (try? await replayAllActiveSubscriptions(onSameConnection: true, replay: replay)) ?? []
        guard !Task.isCancelled, generation == connectionGeneration else { return }
        emit(.connectivityRestored(summary: summary, replayedRequests: replayedRequests))
        await emitBudgetSnapshot()
    }

    /// Whether a line that is asked for again is still wanted: its reader can have gone while the pacing held the request up.
    func isStillWanted(_ request: IBRequest) -> Bool {
        switch request {
        case .reqMktData(let line): marketDataBudget.quoteEntry(forReqId: line.reqId) != nil
        case .reqMktDepth(let line): marketDataBudget.depthEntry(forReqId: line.reqId) != nil
        case .reqTickByTickData(let line): marketDataBudget.tickByTickEntry(forReqId: line.reqId) != nil
        case .reqHistoricalData(let line): marketDataBudget.liveBarEntry(forReqId: line.reqId) != nil
        case .reqScannerSubscription(let line): marketDataBudget.scannerEntry(forReqId: line.reqId) != nil
        case .reqPnLSingle(let line): standingPnLSingleSubscriptions.values.contains { $0.reqId == line.reqId }
        default: true
        }
    }

    /// Whether somebody waits for the answer to a question with a number, or follows what it brings.
    func isStillAwaited(_ number: Int32) -> Bool {
        answerWaiters.values.contains { $0.reqId == number } || configWaiters[number] != nil || contractDetailsWaiters[number] != nil
            || historicalScheduleWaiters[number] != nil || symbolSearchWaiters[number] != nil || scannerSnapshotWaiters[number] != nil
            || standingAccountSummaries.values.contains { $0.reqId == number } || standingPnLSubscriptions.values.contains { $0.reqId == number }
            || standingPnLSingleSubscriptions.values.contains { $0.reqId == number }
    }

    /// Re-sends all active market-data, depth, tick-by-tick, live-bar, scanner, and standing account subscriptions (`1101` & socket reconnect).
    ///
    /// `onSameConnection`: after `1101` the lines of the account may run on, for IB names only the market data as lost. Each of them is
    /// ended before it is asked for under its new number: IB allows two summaries at a time.
    private func replayAllActiveSubscriptions(onSameConnection: Bool = false, replay: Int? = nil) async throws -> [IBRequest] {
        cancelSilentLineCheck()
        let replay = replay ?? outages.beginReplay()
        var requests: [IBRequest] = []

        if let mdType = desiredMarketDataType {
            requests.append(.reqMarketDataType(IBMarketDataTypeRequest(type: mdType)))
        }

        if isPositionsSubscribed {
            requests.append(.reqPositions)
        }

        if let acctCode = subscribedAccountUpdatesCode {
            requests.append(.reqAcctData(IBAccountDataRequest(subscribe: true, acctCode: acctCode)))
        }

        for key in standingAccountSummaries.keys.sorted() {
            if var sub = standingAccountSummaries[key] {
                let newId = allocateRequestId()
                if onSameConnection { requests.append(.cancelAccountSummary(IBCancelAccountSummaryRequest(reqId: sub.reqId))) }
                sub.reqId = newId
                standingAccountSummaries[key] = sub
                requests.append(.reqAccountSummary(IBAccountSummaryRequest(reqId: newId, group: sub.group, tags: sub.tags)))
            }
        }

        for key in standingPnLSubscriptions.keys.sorted() {
            if var sub = standingPnLSubscriptions[key] {
                let newId = allocateRequestId()
                if onSameConnection { requests.append(.cancelPnL(IBCancelPnLRequest(reqId: sub.reqId))) }
                sub.reqId = newId
                standingPnLSubscriptions[key] = sub
                requests.append(.reqPnL(IBPnLRequest(reqId: newId, account: sub.account, modelCode: sub.modelCode)))
            }
        }

        for key in standingPnLSingleSubscriptions.keys.sorted() {
            if var sub = standingPnLSingleSubscriptions[key] {
                let newId = allocateRequestId()
                if onSameConnection { requests.append(.cancelPnLSingle(IBCancelPnLSingleRequest(reqId: sub.reqId))) }
                sub.reqId = newId
                standingPnLSingleSubscriptions[key] = sub
                requests.append(
                    .reqPnLSingle(
                        IBPnLSingleRequest(reqId: newId, account: sub.account, modelCode: sub.modelCode, conId: sub.conId)
                    )
                )
            }
        }

        if let allBulletins = standingNewsBulletinsAllMessages {
            requests.append(.reqNewsBulletins(IBNewsBulletinsRequest(allMessages: allBulletins)))
        }

        let marketDataReplays = marketDataBudget.buildFullRestoreReplayRequests(
            resetDynamicError101Ceiling: true,
            allocateReqId: { self.allocateRequestId() }
        )
        requests.append(contentsOf: marketDataReplays)
        announceLines()

        if configuration.refreshOrdersAndExecutionsOnRestore {
            requests.append(.reqAllOpenOrders)
            requests.append(
                .reqExecutions(
                    IBExecutionRequest(
                        reqId: allocateRequestId(),
                        filter: IBWireExecutionFilter()
                    )
                )
            )
        }

        lastReplayRequestCount = requests.count
        // Whoever is connected again waits for nothing of the history: its turn can be minutes away.
        func isHistory(_ request: IBRequest) -> Bool { if case .reqHistoricalData = request { true } else { false } }
        for request in requests where !isHistory(request) && isStillWanted(request) { try await sendLine(request) }
        let candles = requests.filter(isHistory).map { request in
            // One after the other would let the first one hold up the rest. A number of a session before is not wanted any more.
            Task { await log.attempt("ask for running candles again") { if isStillWanted(request) { try await sendLine(request) } } }
        }
        Task { [weak self] in
            for question in candles { await question.value }
            await self?.outagesEndReplay(replay)
        }
        return requests
    }

    func outagesEndReplay(_ number: Int) { outages.endReplay(number) }

    // MARK: - Session Metadata & Teardown Helpers

    /// The return of IBKR's servers names the farms. Whoever hears of the return knows by then which of them are missing (`A110`).
    private func takeFarms(namedIn message: String) {
        for farm in IBErrorClassifier.farmsNamedOnReturn(in: message) {
            // What is there on demand counts as there.
            if farm.connectivity == .connected, farmStatusesByName[farm.name]?.connectivity == .connected { continue }
            recordFarmStatus(farm, fromReturn: true)
            emit(.farmStatusUpdated(farm))
        }
    }

    private func recordFarmStatus(_ status: BrokerDataFarmStatus, fromReturn: Bool = false) {
        log.writeWhenChanged(.gateway, "farm", of: status.name, [
            "farm": status.name, "state": String(describing: status.connectivity), "code": status.statusCode
        ])
        if farmStatusesByName[status.name] == nil {
            farmOrder.append(status.name)
        }
        farmStatusesByName[status.name] = status
        updateSessionFarms()
        if status.sendsPrices, status.connectivity == .broken {
            cancelSilentLineCheck()
        }
        if let brokeAt = outages.farmStatus(status, at: clock.now, fromReturn: fromReturn),
           case .connected = state {
            scheduleSilentLineCheck(lossAt: brokeAt, reason: "2104")
        }
    }

    private func orderedFarms() -> [BrokerDataFarmStatus] {
        farmOrder.compactMap { farmStatusesByName[$0] }
    }

    private func updateSessionFarms() {
        let farms = orderedFarms()
        switch state {
        case .connected(var snap):
            snap.farms = farms
            state = .connected(snap)
        case .upstreamOutage(var snap, let lostAt, let code):
            snap.farms = farms
            state = .upstreamOutage(session: snap, lostAt: lostAt, code: code)
        case .disconnected, .connecting:
            break
        }
    }

    private func updateSessionReadOnly(_ readOnly: Bool) {
        // The accounts were checked before there was a session: only then the lock can be open at all.
        if state.isConnectedToGateway, let lock = frameConnection?.lock {
            if readOnly { lock.shut() } else { lock.open() }
        }
        switch state {
        case .connected(var snap):
            guard snap.isReadOnlyAPI != readOnly else { return }
            snap.isReadOnlyAPI = readOnly
            state = .connected(snap)
            emit(.sessionStateChanged(state))
        case .upstreamOutage(var snap, let lostAt, let code):
            guard snap.isReadOnlyAPI != readOnly else { return }
            snap.isReadOnlyAPI = readOnly
            state = .upstreamOutage(session: snap, lostAt: lostAt, code: code)
            emit(.sessionStateChanged(state))
        case .disconnected, .connecting:
            break
        }
    }

    private func updateSessionCompetingPause(_ paused: Bool) {
        switch state {
        case .connected(var snap):
            guard snap.isPausedByCompetingSession != paused else { return }
            snap.isPausedByCompetingSession = paused
            state = .connected(snap)
            emit(.sessionStateChanged(state))
        case .upstreamOutage(var snap, let lostAt, let code):
            guard snap.isPausedByCompetingSession != paused else { return }
            snap.isPausedByCompetingSession = paused
            state = .upstreamOutage(session: snap, lostAt: lostAt, code: code)
            emit(.sessionStateChanged(state))
        case .disconnected, .connecting:
            break
        }
    }

    private func updateSessionManagedAccounts(_ accounts: [String]) {
        switch state {
        case .connected(var snap):
            guard snap.managedAccounts != accounts else { return }
            snap.managedAccounts = accounts
            state = .connected(snap)
            emit(.sessionStateChanged(state))
        case .upstreamOutage(var snap, let lostAt, let code):
            guard snap.managedAccounts != accounts else { return }
            snap.managedAccounts = accounts
            state = .upstreamOutage(session: snap, lostAt: lostAt, code: code)
            emit(.sessionStateChanged(state))
        case .disconnected, .connecting:
            break
        }
    }

    private func syncSessionSnapshotOrderId(_ orderId: Int32) {
        switch state {
        case .connected(var snap):
            snap.nextValidOrderId = orderId
            state = .connected(snap)
        case .upstreamOutage(var snap, let lostAt, let code):
            snap.nextValidOrderId = orderId
            state = .upstreamOutage(session: snap, lostAt: lostAt, code: code)
        case .disconnected, .connecting:
            break
        }
    }

    func emitBudgetSnapshot() async {
        let snapshot = await currentDataBudget()
        emit(.budgetUpdated(snapshot))
    }

    private func handleUnexpectedTransportEnd(reason: IBSessionDisconnectReason) async {
        noteOutage()
        await tearDownSession(reason: reason, clearSubscriptions: false)
    }

    private func tearDownSession(
        reason: IBSessionDisconnectReason,
        clearSubscriptions: Bool
    ) async {
        lastEnd = (connectionGeneration, reason)
        connectionGeneration += 1
        // What still waits for this connection does not leave over it any more.
        frameConnection?.lock.end()

        inboundTask?.cancel()
        inboundTask = nil

        heartbeatTask?.cancel()
        heartbeatTask = nil
        let lostAt = outageLostAt ?? liveness.lastMessage ?? clock.now
        liveness.end()

        restoreReplayTask?.cancel()
        restoreReplayTask = nil
        cancelSilentLineCheck()
        competitionTask?.cancel()
        competitionTask = nil
        ceilingTask?.cancel()
        ceilingTask = nil
        tapeRetryTask?.cancel()
        tapeRetryTask = nil

        if var handshake = activeHandshake {
            handshake.fallbackTask?.cancel()
            handshake.fallbackTask = nil
            let waiter = handshake.continuation
            handshake.continuation = nil
            activeHandshake = nil
            if waiter == nil, !handshake.completed {
                earlyHandshakeFailure = (connectionGeneration - 1, handshake.failure ?? .sessionClosed(reason))
            }
            waiter?.resume(throwing: IBClientError.sessionClosed(reason))
        }

        await pacing.cancelAll()

        let traffic = await frameConnection?.traffic
        if let transport = currentTransport {
            await transport.close()
        }
        if frameConnection != nil || state != .disconnected(reason: reason) {
            logbook.disconnected(reason, traffic: traffic, now: clock.now)
        }
        frameConnection = nil
        limits.end()
        writtenLines.removeAll()
        endedInOutage = []
        outages.connectionEnded()

        let closeErr = IBClientError.sessionClosed(reason)
        failAllOneShotWaiters(with: closeErr)

        if clearSubscriptions {
            clearTrackedSubscriptions()
            lastManagedAccounts = nil
            outages.clearTapes()
            skippedMessageCount = 0
            outageLostAt = nil
            outageRetryAttempts = 0
        }

        let nextState = IBClientSessionState.disconnected(reason: reason)
        if state != nextState {
            state = nextState
            if reason != .clientRequested { emit(.outageBegan(at: lostAt)) }
            emit(.sessionStateChanged(state))
        }
    }

    private func clearTrackedSubscriptions() {
        marketDataBudget.removeAll()
        quoteSnapshotsByTargetKey.removeAll()
        stoppedLines.removeAll()
        announcedLines.removeAll()
        depthUnsubscribedExchangesByTargetKey.removeAll()
        desiredMarketDataType = nil
        isPositionsSubscribed = false
        subscribedAccountUpdatesCode = nil
        standingAccountSummaries.removeAll()
        standingPnLSubscriptions.removeAll()
        standingPnLSingleSubscriptions.removeAll()
        standingNewsBulletinsAllMessages = nil
        givenUpPnLLines.removeAll()
        startedDepthLines.removeAll()
        hasPriceSinceRefusal = false
        endedInOutage = []
        outages.clearRealPrices()
    }

    /// What was asked while IBKR's servers were away gets no answer either: nobody waits a minute for it (A114).
    private func failAnswersOfTheOutage() {
        if case .upstreamOutage = state { failAllAnswers(with: IBClientError.notConnected) }
    }

    private func failAllOneShotWaiters(with error: any Error) {
        failAllAnswers(with: error)
        // What still waits for its turn would leave for nobody, in front of what is asked anew.
        for sending in limits.sending.values { sending.cancel() }

        let configs = configWaiters
        configWaiters.removeAll()
        for (_, cont) in configs {
            cont.resume(throwing: error)
        }

        let contracts = contractDetailsWaiters
        contractDetailsWaiters.removeAll()
        for (_, waiter) in contracts {
            waiter.continuation.resume(throwing: error)
        }

        let schedules = historicalScheduleWaiters
        historicalScheduleWaiters.removeAll()
        for (_, cont) in schedules {
            cont.resume(throwing: error)
        }

        let searches = symbolSearchWaiters
        symbolSearchWaiters.removeAll()
        for (_, cont) in searches {
            cont.resume(throwing: error)
        }

        let scannerSlots = scannerSlotWaiters
        scannerSlotWaiters.removeAll()
        for waiter in scannerSlots {
            waiter.continuation.resume(throwing: error)
        }

        let scanners = scannerSnapshotWaiters
        scannerSnapshotWaiters.removeAll()
        for (_, cont) in scanners {
            cont.resume(throwing: error)
        }

        let previews = orderPreviewWaiters
        orderPreviewWaiters.removeAll()
        for (_, acc) in previews {
            acc.marginTimeoutTask?.cancel()
            acc.trailing201Task?.cancel()
            acc.continuation.resume(throwing: error)
        }
    }

    /// Somebody who waits for the answer to a request that is asked once.
    private enum Wait: Hashable {
        case request(Int32)
        case preview(Int32)
    }

    /// Ends the wait for an answer that does not come. The time counts from when the request left: the pacing can hold it back.
    private func limitWait(
        _ wait: Wait, _ seconds: TimeInterval, giveUp: @escaping @Sendable (isolated IBClient, IBClientError) -> Void
    ) {
        guard waits.contains(wait), seconds.isFinite else { return }
        let clock = self.clock
        waitLimits[wait] = Task { [weak self] in
            guard (try? await clock.sleep(seconds: seconds)) != nil, let self else { return }
            await self.noteTimedOut(wait)
            await giveUp(self, .answerTimedOut)
        }
    }

    private func noteTimedOut(_ wait: Wait) {
        timedOut.insert(wait)
        askWhetherItIsThere("a question got no answer in time")
    }

    private func endWait(_ wait: Wait) {
        waits.remove(wait)
        let why = timedOut.remove(wait) != nil ? "no answer in time" : "nobody waits for it any more"
        switch wait {
        case .request(let number): logbook.giveUp(request: number, why: why, now: clock.now)
        case .preview(let orderId): logbook.giveUp(logbook.questions.open(.order(orderId)), why: why, now: clock.now)
        }
        waitLimits.removeValue(forKey: wait)?.cancel()
    }

    private func failConfigWaiter(reqId: Int32, error: any Error) {
        if let waiter = configWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: error)
        }
    }

    private func failContractDetailsWaiter(reqId: Int32, error: any Error) {
        if let waiter = contractDetailsWaiters.removeValue(forKey: reqId) {
            waiter.continuation.resume(throwing: error)
        }
    }

    private func cancelContractDetailsWaiter(reqId: Int32) async {
        guard let waiter = contractDetailsWaiters.removeValue(forKey: reqId) else { return }
        // One that still waits for its turn is not open at IB: ending it would only cost another message.
        let hasLeft = limits.sending[reqId] == nil
        limits.sending[reqId]?.cancel()
        waiter.continuation.resume(throwing: CancellationError())
        if hasLeft, let sv = activeServerVersion(), sv.supportsCancelContractData {
            try? await send(.cancelContractData(IBCancelContractDataRequest(reqId: reqId)))
        }
    }

    private func failHistoricalScheduleWaiter(reqId: Int32, error: any Error) {
        if let waiter = historicalScheduleWaiters.removeValue(forKey: reqId) {
            waiter.resume(throwing: error)
        }
    }

    private func cancelHistoricalScheduleWaiter(reqId: Int32) async {
        guard let waiter = historicalScheduleWaiters.removeValue(forKey: reqId) else { return }
        limits.sending[reqId]?.cancel()
        waiter.resume(throwing: CancellationError())
        if state.isConnectedToGateway {
            try? await send(.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: reqId)))
        }
    }

    private func failSymbolSearchWaiter(reqId: Int32, error: any Error) {
        if let waiter = symbolSearchWaiters.removeValue(forKey: reqId) {
            limits.sending[reqId]?.cancel()
            waiter.resume(throwing: error)
        }
    }

    private func failScannerSnapshotWaiter(reqId: Int32, error: any Error) {
        if let waiter = scannerSnapshotWaiters.removeValue(forKey: reqId) {
            limits.sending[reqId]?.cancel()
            waiter.resume(throwing: error)
        }
    }

    private func cancelScannerSnapshotWaiter(reqId: Int32, error: any Error = CancellationError()) async {
        guard let waiter = scannerSnapshotWaiters.removeValue(forKey: reqId) else { return }
        limits.sending[reqId]?.cancel()
        // Before the waiter goes on: with it the number leaves the open questions, and an end for it would not be sent.
        if state.isConnectedToGateway {
            try? await send(.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: reqId)))
        }
        waiter.resume(throwing: error)
    }

    private func failOrderPreviewWaiter(orderId: Int32, error: any Error) {
        guard let acc = orderPreviewWaiters.removeValue(forKey: orderId), !acc.completed else {
            return
        }
        acc.marginTimeoutTask?.cancel()
        acc.trailing201Task?.cancel()
        acc.continuation.resume(throwing: error)
    }

    private func wrapTransportCall<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            throw mapToClientError(error)
        }
    }

    private func mapToClientError(_ error: any Error) -> IBClientError {
        if let clientErr = error as? IBClientError {
            return clientErr
        }
        if let kept = error as? IBSendLockError {
            return kept == .readOnly ? .readOnly : .notConnected
        }
        if let classified = error as? IBClassifiedError {
            return .classifiedGatewayError(classified)
        }
        if let wireErr = error as? IBWireError {
            return .wireError(wireErr)
        }
        if let schemaErr = error as? IBMessageSchemaError {
            return .schemaError(schemaErr)
        }
        if let transportErr = error as? IBTransportError {
            return .transportError(transportErr)
        }
        return .sessionClosed(.transportFailed(String(describing: error)))
    }
}

extension IBTickPriceEvent {
    /// "A price of -1 or 0 followed by a size of 0": there is no quote at this moment. A bid of 0 with a size is one, that of an option.
    var hasNoData: Bool { isNoQuote || (price == 0 && (size ?? 0) == 0) }

    /// A price something traded at, or was valued at. Nothing trades at 0: then IB has no data.
    var tradedPrice: Double? {
        guard !isNoQuote, let price, price > 0 else { return nil }
        return price
    }
}
