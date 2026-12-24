import Foundation
import KeelDomain
import KeelWire

/// Kind of IB Gateway backend farm referenced by farm status notices (`2103`–`2108`, `2119`, `2157`, `2158`).
public enum IBDataFarmKind: String, Sendable, Hashable, Codable, CaseIterable {
    case marketData
    case historical
    case securityDefinition
}

/// Severity level assigned to an `ERR_MSG` (`IN 4`) wire event by `IBErrorClassifier`.
public enum IBErrorSeverity: String, Sendable, Hashable, Codable, CaseIterable {
    /// Non-failing informational note (`165`, `2104`, `2106`, `2107`, `2108`, `2119`, `2152`, `2158`, `202`).
    case note
    /// Actionable or cautionary notice that does not terminate the session (`399`, `404`, `2109`, `2148`, `2161`, `2172`, `2189`, `10167`).
    case warning
    /// Request-level or rate-limit failure (`100`, `101`, `110`, `162`, `200`, `201`, `321`, `354`, `360`, `387`, `462`, `10052`, `10168`, `10378`).
    case requestError
    /// Upstream IBKR-to-Gateway or farm connectivity transition (`1100`, `1101`, `1102`, `2103`, `2105`, `2110`, `2157`, `10197`).
    case connectivityChange
    /// Transport/session-ending error (`326`, `502`, `504`, `1300`).
    case fatalSessionError
}

/// Semantic category produced by `IBErrorClassifier` (`PLAN.md` `T11`, `IB-INTERFACES.md` §2.7–2.8, `GATEWAY-FACTS.md`, `ANSWERS.md`).
public enum IBErrorCategory: Sendable, Hashable {
    // Pacing & Market-Data Line Budgets
    /// Error `100`: Max rate of messages per second exceeded (triggers `PacingScheduler` halving).
    case maxMessageRateExceeded
    /// Error `101`: Max number of market-data tickers reached (triggers `MarketDataBudget` shedding alert-only lines first).
    case maxMarketDataLinesReached
    /// Error `162`, or `420` for five-second bars, with `"pacing violation"` text.
    case historicalPacingViolation
    /// Error `162` with `"no data"` / `"No data of type EODChart"` (e.g. option daily/`SCHEDULE` bars).
    case historicalNoData
    /// Error `162` / `366` acknowledging a cancelled historical or scanner request.
    case subscriptionCancelledNotice
    /// Other error `162` historical data service failure.
    case historicalServiceError
    /// Error `309` (max market depth requests) or `310` (unknown market depth id).
    case marketDepthLimitOrCancelError

    // Scanner & Depth Notes (`ANSWERS.md`, `GATEWAY-FACTS.md`)
    /// Error `165` with `"no items retrieved"` — treated as an empty scanner list, not an error.
    case emptyScannerResult
    /// Other `165` scanner/HMDS status message (e.g. `"50 out of 435 items retrieved"`).
    case scannerOrHmdsInfoNotice
    /// Notice `2152` naming exchanges whose Level 2 depth is not subscribed — a note, not an error.
    case depthUnsubscribedExchangesNote(exchanges: [String])

    // Read-Only API & Validation
    /// Error `321` whose text mentions `"Read-Only"` (`IB-INTERFACES.md` §2.8, §3).
    case readOnlyAPI
    /// Error `321` for non-Read-Only validation failures (e.g. invalid generic ticks or unsupported RTH flag), and `420` for an
    /// invalid query of five-second bars.
    case requestValidationError

    // Market Data Permissions & Competing Session
    /// Error `354`, `10168` or `10089`: market data is not subscribed (and delayed data is not enabled on `10168`; triggers index delayed fallback in `T20`).
    case marketDataNotSubscribed(delayedEnabled: Bool)
    /// Notice `10167`: displaying delayed market data.
    case displayingDelayedMarketData
    /// Notice `10090`, `10091`: partial/additional subscription required, delayed data available.
    case marketDataSubscriptionNotice
    /// Error `10186`: market data not subscribed and delayed data unavailable.
    case delayedMarketDataUnavailable
    /// Error `10197` (or `162` competing IP): quotes paused because the IB login is active in another live session.
    case competingLiveSession

    // Upstream Connectivity & Outages (`1100`, `1101`, `1102`, `2110`, `1300`, `326`, `502`, `504`)
    /// Error `1100`: Connectivity between IBKR and IB Gateway lost.
    case connectivityLost
    /// Notice `1101`: Connectivity restored — market-data subscriptions lost and must be re-subscribed.
    case connectivityRestoredDataLost
    /// Notice `1102`: Connectivity restored — market-data subscriptions preserved by IB Gateway.
    case connectivityRestoredDataMaintained
    /// Notice `2110`: Connectivity between IB Gateway and server is broken at connect time (`IB-INTERFACES.md` §3).
    case connectivityBrokenOnConnect
    /// Error `1300`: Socket port reset in Gateway settings; connection dropped.
    case socketPortReset
    /// Error `326`: Client ID already in use.
    case clientIdInUse
    /// Error `502` / `504`: Not connected / could not connect.
    case transportDisconnected
    /// Notice `503` / `2172`: Upgrade or advance desupport warning.
    case versionWarning

    // Data Farm Status (`2103`–`2108`, `2119`, `2157`, `2158`)
    /// Farm connectivity transition (`usfarm`, `usopt`, `ushmds`, `secdefil`, etc.).
    case dataFarmStatus(farm: String, kind: IBDataFarmKind, connectivity: BrokerFarmConnectivity)
    /// Notice `2119`: Market data farm is currently connecting.
    case dataFarmConnecting(farm: String)

    // Orders, Previews & Contracts (`10378`, `10379`, `360`, `200`, `201`, `202`, `387`, `10052`, `399`, `404`, `2109`, `2161`, etc.)
    /// Error `10378`: IBKR does not trade this contract 24/7 (`BrokerError.notTradedAroundTheClock`).
    case notTradedAroundTheClock
    /// Error `10379`: Conditional order in Early session unsupported.
    case earlyConditionUnsupported
    /// Error `360`: What-if preview unsupported for this `BAG` combo (`BrokerError.comboWhatIfUnsupported`, fallback to `.keelEstimate`).
    case comboWhatIfUnsupported
    /// Error `200`: No security definition found for contract.
    case unknownContract
    /// Error `201`, `387`, `10052`, `10243`, `10244`, `10255`, `10257`, `10267`, `10329`, `10375`, `10376`: Order rejected by IBKR.
    case orderRejected
    /// Error `104`, `105`, `439`, `440`, `462`, `10326`, `10327`: Order modification refused.
    case orderModifyRejected
    /// Error `161`, `10147`, `10148`: Order cancellation refused / order not found.
    case orderCancelRejected
    /// Error `110`: Price does not conform to minimum price increment.
    case priceIncrementViolation
    /// Error `148`: Conditional cancel/submit not allowed for this order type.
    case orderConditionRejected
    /// Notice `202`: Order cancelled confirmation (not an error).
    case orderCancelledNotice
    /// Notice `399`, `2189`: Order warning message (not a failure).
    case orderWarningNotice
    /// Notice `404`: Order held while locating shares to borrow (not a failure).
    case orderHeldForLocateNotice
    /// Notice `2109`: Outside Regular Trading Hours attribute ignored (not a failure).
    case outsideRthIgnoredNotice
    /// Notice `2161`: Order price capped by IBKR (not a failure).
    case orderPriceCappedNotice
    /// Notice `2148`: Runtime margin warning from TWS/Gateway.
    case marginWarningNotice
    /// Error `10276`: News feed or Wall Street Horizon not subscribed.
    case newsOrWshNotSubscribed
    /// Notice `2100`: Account updates subscription switched to another client.
    case accountSubscriptionNotice

    // Fallbacks
    /// Other `2100..2199` informational notice.
    case informationalNotice
    /// Uncategorized IB error code.
    case otherError
}

/// Structured classification of an `IBErrorMessageEvent` (`PLAN.md` `T11`).
public struct IBClassifiedError: Error, Sendable, Equatable, Hashable {
    public let id: Int32
    public let code: Int
    public let message: String
    public let errorTime: Int64?
    public let advancedOrderRejectJson: String?
    public let category: IBErrorCategory
    public let severity: IBErrorSeverity

    public init(
        id: Int32,
        code: Int,
        message: String,
        errorTime: Int64? = nil,
        advancedOrderRejectJson: String? = nil,
        category: IBErrorCategory,
        severity: IBErrorSeverity
    ) {
        self.id = id
        self.code = code
        self.message = AccountNumber.masked(in: message)
        self.errorTime = errorTime
        self.advancedOrderRejectJson = advancedOrderRejectJson
        self.category = category
        self.severity = severity
    }

    /// True when `id == -1` (system, farm, or global session notice).
    public var isSystemMessage: Bool {
        id == IBWireSentinels.noValidId
    }

    /// True when this message is a non-failing note or warning (such as `165` empty scanner, `2152` depth note, farm OK, `202`, `399`, `404`, `2109`, `2161`).
    public var isNonFailingNotice: Bool {
        severity == .note || severity == .warning
    }

    /// True when this error triggers delayed market-data fallback for index or equity quotes (`354`, `10168`, `10186` or `10089`, `ANSWERS.md` & `GATEWAY-FACTS.md`).
    public var shouldFallbackToDelayedMarketData: Bool {
        code == 354 || code == 10_168 || code == 10_186 || code == 10_089
    }

    /// Converts this classified wire error into a domain `BrokerError` where applicable.
    public func toBrokerError() -> BrokerError {
        switch category {
        case .readOnlyAPI:
            return .readOnlyAPI(code: code, message: message)
        case .notTradedAroundTheClock:
            return .notTradedAroundTheClock(code: code)
        case .comboWhatIfUnsupported:
            return .comboWhatIfUnsupported(code: code, message: message)
        case .unknownContract:
            return .unknownSymbol(message)
        case .orderModifyRejected:
            return .orderNotModifiable(id: String(id), reason: message)
        case .orderCancelRejected:
            return .orderNotFound(id: String(id))
        case .orderRejected, .earlyConditionUnsupported, .priceIncrementViolation, .orderConditionRejected:
            return .orderRejected(code: code, reason: message)
        case .transportDisconnected, .socketPortReset:
            return .notConnected
        default:
            return .gatewayError(code: code, message: message)
        }
    }

    /// Extracts a `BrokerDataFarmStatus` if `category` is `.dataFarmStatus`.
    public var farmStatus: BrokerDataFarmStatus? {
        guard case .dataFarmStatus(let farm, _, let connectivity) = category else {
            return nil
        }
        return BrokerDataFarmStatus(
            name: farm,
            connectivity: connectivity,
            statusCode: code,
            detail: message
        )
    }
}

/// Stateless classifier mapping IB Gateway `ERR_MSG` (`IN 4`) wire events to strongly typed categories and severities (`PLAN.md` `T11`).
public enum IBErrorClassifier: Sendable {
    /// Classifies a wire `IBErrorMessageEvent`.
    public static func classify(_ event: IBErrorMessageEvent) -> IBClassifiedError {
        let code = Int(event.errorCode)
        let text = event.errorMsg
        let (category, severity) = classifyCodeAndText(code: code, message: text)
        return IBClassifiedError(
            id: event.id,
            code: code,
            message: text,
            errorTime: event.errorTime,
            advancedOrderRejectJson: event.advancedOrderRejectJson,
            category: category,
            severity: severity
        )
    }

    /// Classifies a raw `(id, code, message)` tuple.
    public static func classify(
        id: Int32 = IBWireSentinels.noValidId,
        code: Int,
        message: String,
        errorTime: Int64? = nil,
        advancedOrderRejectJson: String? = nil
    ) -> IBClassifiedError {
        let (category, severity) = classifyCodeAndText(code: code, message: message)
        return IBClassifiedError(
            id: id,
            code: code,
            message: message,
            errorTime: errorTime,
            advancedOrderRejectJson: advancedOrderRejectJson,
            category: category,
            severity: severity
        )
    }

    // MARK: - Classification Rules

    private static func classifyCodeAndText(
        code: Int,
        message: String
    ) -> (IBErrorCategory, IBErrorSeverity) {
        switch code {
        case 100:
            return (.maxMessageRateExceeded, .requestError)

        case 101:
            return (.maxMarketDataLinesReached, .requestError)

        case 104, 105, 439, 440, 462, 10_326, 10_327:
            return (.orderModifyRejected, .requestError)

        case 110:
            return (.priceIncrementViolation, .requestError)

        case 148:
            return (.orderConditionRejected, .requestError)

        case 162:
            return classifyHistorical162(message: message)

        case 165:
            if message.localizedCaseInsensitiveContains("no items retrieved") {
                return (.emptyScannerResult, .note)
            }
            return (.scannerOrHmdsInfoNotice, .note)

        case 200:
            return (.unknownContract, .requestError)

        case 103, 135, 201, 387, 434, 163, 10_052, 10_243, 10_244, 10_255, 10_257, 10_267, 10_329, 10_375, 10_376:
            return (.orderRejected, .requestError)

        case 202:
            return (.orderCancelledNotice, .note)

        case 309, 310:
            return (.marketDepthLimitOrCancelError, .requestError)

        case 321:
            if isReadOnlyText(message) {
                return (.readOnlyAPI, .requestError)
            }
            return (.requestValidationError, .requestError)

        case 322:
            // "Error processing request": the same word for an exercise that no long position stands behind.
            return (.requestValidationError, .requestError)

        case 326:
            return (.clientIdInUse, .fatalSessionError)

        case 420:
            // Five-second bars are refused with a code of their own: for the pacing of history, or because the query makes no sense.
            if message.localizedCaseInsensitiveContains("pacing violation") {
                return (.historicalPacingViolation, .requestError)
            }
            return (.requestValidationError, .requestError)

        case 354:
            return (.marketDataNotSubscribed(delayedEnabled: true), .requestError)

        case 360:
            return (.comboWhatIfUnsupported, .requestError)

        case 300, 366:
            return (.subscriptionCancelledNotice, .note)

        case 399, 2_189:
            return (.orderWarningNotice, .warning)

        case 404:
            return (.orderHeldForLocateNotice, .warning)

        case 502, 504:
            return (.transportDisconnected, .fatalSessionError)

        case 503, 2_172:
            return (.versionWarning, .warning)

        case 1_100:
            return (.connectivityLost, .connectivityChange)

        case 1_101:
            return (.connectivityRestoredDataLost, .connectivityChange)

        case 1_102:
            return (.connectivityRestoredDataMaintained, .connectivityChange)

        case 1_300:
            return (.socketPortReset, .fatalSessionError)

        case 2_100:
            return (.accountSubscriptionNotice, .warning)

        case 2_103:
            let farm = parseFarmName(from: message, defaultName: "usfarm")
            return (.dataFarmStatus(farm: farm, kind: .marketData, connectivity: .broken), .connectivityChange)

        case 2_104:
            let farm = parseFarmName(from: message, defaultName: "usfarm")
            return (.dataFarmStatus(farm: farm, kind: .marketData, connectivity: .connected), .note)

        case 2_105:
            let farm = parseFarmName(from: message, defaultName: "ushmds")
            return (.dataFarmStatus(farm: farm, kind: .historical, connectivity: .broken), .connectivityChange)

        case 2_106:
            let farm = parseFarmName(from: message, defaultName: "ushmds")
            return (.dataFarmStatus(farm: farm, kind: .historical, connectivity: .connected), .note)

        case 2_107:
            let farm = parseFarmName(from: message, defaultName: "ushmds")
            return (.dataFarmStatus(farm: farm, kind: .historical, connectivity: .inactive), .note)

        case 2_108:
            let farm = parseFarmName(from: message, defaultName: "usfarm")
            return (.dataFarmStatus(farm: farm, kind: .marketData, connectivity: .inactive), .note)

        case 2_109:
            return (.outsideRthIgnoredNotice, .warning)

        case 2_110:
            return (.connectivityBrokenOnConnect, .connectivityChange)

        case 2_119:
            let farm = parseFarmName(from: message, defaultName: "usfarm")
            return (.dataFarmConnecting(farm: farm), .note)

        case 2_148:
            return (.marginWarningNotice, .warning)

        case 2_152:
            return (.depthUnsubscribedExchangesNote(exchanges: parseDepthExchanges(from: message)), .note)

        case 2_157:
            let farm = parseFarmName(from: message, defaultName: "secdefil")
            return (.dataFarmStatus(farm: farm, kind: .securityDefinition, connectivity: .broken), .connectivityChange)

        case 2_158:
            let farm = parseFarmName(from: message, defaultName: "secdefil")
            return (.dataFarmStatus(farm: farm, kind: .securityDefinition, connectivity: .connected), .note)

        case 2_161:
            return (.orderPriceCappedNotice, .warning)

        case 10_089:
            // The prices need a subscription of their own for programs: nothing comes over the line, as with `10168`.
            return (.marketDataNotSubscribed(delayedEnabled: false), .requestError)

        case 10_090, 10_091:
            return (.marketDataSubscriptionNotice, .warning)

        case 161, 10_147, 10_148:
            return (.orderCancelRejected, .requestError)

        case 10_167:
            return (.displayingDelayedMarketData, .warning)

        case 10_168:
            return (.marketDataNotSubscribed(delayedEnabled: false), .requestError)

        case 10_186:
            return (.delayedMarketDataUnavailable, .requestError)

        case 10_197:
            return (.competingLiveSession, .connectivityChange)

        case 10_276:
            return (.newsOrWshNotSubscribed, .requestError)

        case 10_378:
            return (.notTradedAroundTheClock, .requestError)

        case 10_379:
            return (.earlyConditionUnsupported, .requestError)

        case 2_100...2_199:
            return (.informationalNotice, .note)

        default:
            return (.otherError, .requestError)
        }
    }

    private static func classifyHistorical162(message: String) -> (IBErrorCategory, IBErrorSeverity) {
        if message.localizedCaseInsensitiveContains("pacing violation") {
            return (.historicalPacingViolation, .requestError)
        }
        if message.localizedCaseInsensitiveContains("cancelled") || message.localizedCaseInsensitiveContains("canceled") {
            return (.subscriptionCancelledNotice, .note)
        }
        if message.localizedCaseInsensitiveContains("different IP address")
            || message.localizedCaseInsensitiveContains("competing")
        {
            return (.competingLiveSession, .connectivityChange)
        }
        if message.localizedCaseInsensitiveContains("returned no data")
            || message.localizedCaseInsensitiveContains("No data of type")
            || message.localizedCaseInsensitiveContains("No historical market data")
        {
            return (.historicalNoData, .requestError)
        }
        return (.historicalServiceError, .requestError)
    }

    private static func isReadOnlyText(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("read-only")
            || message.localizedCaseInsensitiveContains("read only")
    }

    /// Extracts the trailing farm identifier from IB farm messages such as
    /// `"Market data farm connection is OK:usfarm"` or `"HMDS data farm connection is inactive but should be available upon demand.ushmds"`.
    public static func parseFarmName(from message: String, defaultName: String = "unknown") -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colonIdx = trimmed.lastIndex(of: ":") {
            let candidate = trimmed[trimmed.index(after: colonIdx)...]
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if !candidate.isEmpty, candidate.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }) {
                return candidate
            }
        }
        if !trimmed.contains(":"), let dotIdx = trimmed.lastIndex(of: ".") {
            let tail = trimmed[trimmed.index(after: dotIdx)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty,
               !tail.contains(" "),
               tail.count <= 24,
               tail.allSatisfy({ $0.isLetter || $0.isNumber })
            {
                return tail
            }
        }
        return defaultName
    }

    /// The farms that `1102` and `1101` name, as reports of each of them: the text says which are connected and which are not
    /// (`GATEWAY-FACTS.md`, the outage of 2026-12-24).
    public static func farmsNamedOnReturn(in message: String) -> [BrokerDataFarmStatus] {
        func names(after words: String) -> [String] {
            guard let start = message.range(of: words, options: .caseInsensitive) else { return [] }
            // Names have dots of their own (`usfarm.nj`): the list ends with a dot that a space or the end follows.
            let rest = message[start.upperBound...]
            let list = rest.range(of: #"\.(\s|$)"#, options: .regularExpression).map { rest[..<$0.lowerBound] } ?? rest
            return list.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) } }
        }
        return names(after: "farms are connected:").map { BrokerDataFarmStatus(name: $0, connectivity: .connected) }
            + names(after: "farms are not connected:").map { BrokerDataFarmStatus(name: $0, connectivity: .broken) }
    }

    /// What stands behind the names that are there in a `2152`: `Exchanges - Depth: IEX; Top: BYX; PEARL; Need additional market data
    /// permissions - Depth: BATS; NYSE; ` (`GATEWAY-FACTS.md`, "The App Itself on the Paper Gateway").
    private static let missingDepthWords = "Need additional market data permissions"

    /// The exchanges of a `2152` whose depth is missing: only those behind "Need additional market data permissions".
    public static func parseDepthExchanges(from message: String) -> [String] {
        guard let words = message.range(of: missingDepthWords, options: .caseInsensitive) else { return [] }
        return exchangeNames(in: message[words.upperBound...])
    }

    /// The exchanges of a `2152` that give their best bid and ask, but no depth: those behind "Top:".
    public static func parseTopOfBookExchanges(from message: String) -> [String] {
        let there = message.range(of: missingDepthWords, options: .caseInsensitive).map { message[..<$0.lowerBound] } ?? message[...]
        guard let top = there.range(of: "Top:", options: .caseInsensitive) else { return [] }
        // IB could name them before the others as well.
        let end = there.range(of: "Depth:", options: .caseInsensitive, range: top.upperBound..<there.endIndex)?.lowerBound ?? there.endIndex
        return exchangeNames(in: there[top.upperBound..<end])
    }

    /// The exchanges of a `2152` whose depth comes: those behind the first "Depth:", before "Top:" and what is missing.
    static func parseDepthThere(from message: String) -> [String] {
        let there = message.range(of: missingDepthWords, options: .caseInsensitive).map { message[..<$0.lowerBound] } ?? message[...]
        guard let depth = there.range(of: "Depth:", options: .caseInsensitive) else { return [] }
        let end = there.range(of: "Top:", options: .caseInsensitive, range: depth.upperBound..<there.endIndex)?.lowerBound ?? there.endIndex
        return exchangeNames(in: there[depth.upperBound..<end])
    }

    /// Each name once, in the order of the message. The words between them have small letters.
    private static func exchangeNames(in region: Substring) -> [String] {
        var seen = Set<String>()
        return region.split(whereSeparator: { ";,:".contains($0) || $0.isWhitespace }).compactMap { raw in
            let name = raw.trimmingCharacters(in: .punctuationCharacters)
            // SMART is the way an order is sent, and no exchange that a person knows (`A116`).
            guard (2...12).contains(name.count), name != "SMART", name.allSatisfy({ $0.isUppercase || $0.isNumber }) else { return nil }
            return seen.insert(name).inserted ? name : nil
        }
    }
}
