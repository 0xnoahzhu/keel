import Foundation

// MARK: - Broker Errors

/// Typed domain errors thrown across the single `KeelBroker` boundary (`SimulatedBroker` and `IBBroker`).
public enum BrokerError: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    case notConnected
    case readOnlyAPI(code: Int = 321, message: String = BrokerError.defaultReadOnlyMessage)
    case notTradedAroundTheClock(
        code: Int = 10_378,
        message: String = HoursSentences.alwaysRefused10378,
        suggestedChoices: [TradingHoursChoice] = [.extended]
    )
    case comboWhatIfUnsupported(code: Int = 360, message: String)
    case foreignClientOrderCannotModifyOrSingleCancel(orderId: String, clientId: Int)
    case orderNotFound(id: String)
    case orderNotModifiable(id: String, reason: String)
    case orderRejected(code: Int?, reason: String)
    case invalidOrderRequest(String)
    case exerciseNotAllowed(reason: String)
    case unknownSymbol(String)
    case articleNotFound(providerCode: String, articleId: String)
    /// The article comes as a PDF and not as text.
    case articleIsPDF
    case scannerNotFound(code: String)
    case scopeViolation(DomainScopeError)
    case gatewayError(code: Int, message: String)
    /// IBKR refused a change of a working order. The order works on as it was.
    case changeRefused(id: String, code: Int?, reason: String)
    /// A change left Keel, and neither an answer nor the list of the open orders shows it.
    case changeUnconfirmed(id: String)
    /// An order, or the change of one, left Keel, and the connection broke before IBKR answered. The lists of the next connection
    /// tell what became of it: `BrokerEvent.sentOrderResolved`. `cancelled` are the orders a closing order takes the place of: they are gone.
    case answerUnknown(id: String, isChange: Bool, cancelled: [Order] = [])
    /// A closing order was not sent, because an order it takes the place of could not be cancelled. `cancelled` are gone already.
    case closeStopped(blocking: Order, reason: String?, cancelled: [Order])
    /// IBKR refused a closing order after the orders it takes the place of had been cancelled.
    case closeRefused(code: Int?, reason: String, cancelled: [Order])
    /// A closing order never left Keel, and the orders it takes the place of are cancelled already.
    indirect case closeNotSent(why: BrokerError, cancelled: [Order])
    /// The account is not kept in US dollars: every figure of it would be shown in the wrong money.
    case accountNotInDollars(currency: String)
    /// The order or the change is of an account that is not the connected one any more. Nothing was sent (`A49`).
    case anotherAccount(AccountNumber)
    /// No IB Gateway that Keel can reach is signed in to this account.
    case accountNotReachable(AccountNumber)
    /// There is no connection, and this is why (`H01`).
    case gatewayProblem(GatewayProblem)

    public static let defaultNotConnectedMessage =
        "Not connected. Orders cannot be sent until the connection is back."
    public static let defaultReadOnlyMessage =
        "View only: Read-Only API is on. Orders cannot be sent, changed or cancelled."
    /// Keel's own switch is on, or this copy was opened for reading only.
    public static let viewOnlyMessage =
        "Keel is set to view only. Orders cannot be sent, changed or cancelled."
    /// Why a stop or a target is missing whose entry reached IBKR.
    public static let partNeverArrived = "It did not reach IBKR before the connection broke"
    /// An exercise that left Keel and may have arrived.
    public static let exerciseUnanswered = "The connection broke before IBKR answered. It is not known whether the exercise arrived: the position shows it after IBKR has worked on it in the evening."
    /// A closing order that would sell or buy back more than is held by now.
    public static let positionChanged = "The position has changed meanwhile. Nothing more was sent."
    public static let limitMissing = "The order has no limit price yet."
    public static let defaultForeignClientOrderMessage =
        "Placed in another app. Keel can only cancel it with Cancel All."

    /// What a closing order had cancelled before it failed: gone, although the position is still there.
    public var cancelledByClosing: [Order] {
        switch self {
        case .closeStopped(_, _, let cancelled), .closeRefused(_, _, let cancelled), .closeNotSent(_, let cancelled): cancelled
        default: []
        }
    }

    /// A closing order that was held back or refused with something to tell about the orders it takes the place of.
    public var isCloseHeldBack: Bool {
        if case .closeStopped = self { return true }
        return !cancelledByClosing.isEmpty
    }

    public var description: String {
        switch self {
        case .notConnected:
            return Self.defaultNotConnectedMessage
        case .readOnlyAPI(_, let message):
            return message
        case .notTradedAroundTheClock(_, let message, _):
            return message
        case .comboWhatIfUnsupported(_, let message):
            return message
        case .foreignClientOrderCannotModifyOrSingleCancel:
            return Self.defaultForeignClientOrderMessage
        case .orderNotFound(let id):
            return "Order '\(id)' is no longer working."
        case .orderNotModifiable(_, let reason):
            return reason
        case .orderRejected(_, let reason):
            return "Rejected by IBKR: \(reason)."
        case .invalidOrderRequest(let reason):
            return reason
        case .exerciseNotAllowed(let reason):
            return reason
        case .unknownSymbol(let symbol):
            let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unknown symbol." : "Unknown symbol \(trimmed)."
        case .articleNotFound(let providerCode, let articleId):
            return "News article '\(articleId)' from '\(providerCode)' was not found."
        case .articleIsPDF:
            return "This article is a PDF, which Keel does not show."
        case .scannerNotFound(let code):
            return "Market scanner '\(code)' is not offered."
        case .scopeViolation(let scopeError):
            return scopeError.description
        case .gatewayError(let code, let message):
            // Without a code the sentence is Keel's own.
            return code == 0 ? message : "IBKR (\(code)): \(message)"
        case .changeRefused(_, _, let reason):
            return "IBKR refused the change: \(reason). The order stays as it was."
        case .changeUnconfirmed:
            return "IBKR has not confirmed the change. The list of orders shows what works at IBKR."
        case .answerUnknown(_, let isChange, _):
            return isChange
                ? "The connection broke before IBKR answered. It is not known whether the change arrived. Keel looks for it when the connection is back."
                : "The connection broke before IBKR answered. It is not known whether the order arrived. Keel looks for it when the connection is back."
        case .closeStopped(let blocking, _, _):
            return "Not sent: IBKR has not cancelled order \(blocking.orderId), which would work beside the closing order."
        case .closeRefused(_, let reason, let cancelled):
            let ids = cancelled.map { String($0.orderId) }.joined(separator: ", ")
            return "Rejected by IBKR: \(reason). Cancelled before that: order \(ids)."
        case .closeNotSent(let why, let cancelled):
            return "\(why.description) Cancelled before that: order \(cancelled.map { String($0.orderId) }.joined(separator: ", "))."
        case .accountNotInDollars(let currency):
            return "This account is kept in \(currency). Keel works with accounts in US dollars only."
        case .anotherAccount(let account):
            return "Not sent: this is for \(account.mode.rawValue) \(account.masked), and another account is connected."
        case .accountNotReachable(let account):
            return "Nobody is signed in to \(account.mode.rawValue) \(account.masked)."
        case .gatewayProblem(let problem):
            switch problem {
            case .refused: return "The connection was refused."
            case .noAnswer: return "No answer came in time."
            case .unknownName: return "No computer of this name was found."
            case .localNetwork: return "The address cannot be reached, or the system does not let Keel use the local network."
            case .endedAtOnce: return "The connection was ended at once."
            case .namedNoAccount: return "No account was named."
            case .serversAway: return "There is no connection to IBKR’s servers."
            case .clientNumberInUse: return "Another program is connected under the same client number."
            case .notPaper: return "A live account is signed in. This copy of Keel has closed the connection."
            case .tooOld: return "This version of the program is too old for Keel."
            case .notInDollars: return "This account is not kept in US dollars. Keel works with accounts in US dollars only."
            }
        }
    }
}

// MARK: - Connection, Gateway Metadata, and Data Budget

/// Connectivity state of an individual IB market-data, historical, or security-definition farm (`2103`–`2108`, `2157`, `2158`).
public enum BrokerFarmConnectivity: String, Sendable, Hashable, Codable, CaseIterable {
    case connected
    case inactive
    case broken

    public var label: String {
        switch self {
        case .connected: return "Connected"
        case .inactive: return "On demand"
        case .broken: return "Broken"
        }
    }
}

/// Per-farm status reported by IB Gateway (`usfarm`, `usopt`, `ushmds`, `secdefil`).
public struct BrokerDataFarmStatus: Sendable, Hashable, Codable, Identifiable {
    public let name: String
    public let connectivity: BrokerFarmConnectivity
    public let statusCode: Int?
    public let detail: String?

    public init(
        name: String,
        connectivity: BrokerFarmConnectivity,
        statusCode: Int? = nil,
        detail: String? = nil
    ) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.connectivity = connectivity
        self.statusCode = statusCode
        self.detail = detail
    }

    public var id: String { name }
}

/// Summary of a recovered IB Gateway outage (`1100` -> `1101` / `1102`) for the persistent connection banner and notification log.
public struct BrokerOutageRecoverySummary: Sendable, Hashable, Codable {
    public let lostAt: Date
    public let restoredAt: Date
    public let downDurationSeconds: Int
    public let retryAttempts: Int
    public let backfilledBarsCount: Int
    public let missedFillsCount: Int
    public let subscriptionsPreservedByGateway: Bool
    /// `false` when IB did not answer the question for the fills: then nobody knows whether one was missed (`A99`).
    public let fillsWereRead: Bool

    public init(
        lostAt: Date,
        restoredAt: Date,
        downDurationSeconds: Int? = nil,
        retryAttempts: Int = 1,
        backfilledBarsCount: Int = 0,
        missedFillsCount: Int = 0,
        subscriptionsPreservedByGateway: Bool = true,
        fillsWereRead: Bool = true
    ) {
        self.lostAt = lostAt
        self.restoredAt = restoredAt
        let elapsed = restoredAt.timeIntervalSince(lostAt).rounded()
        let computed = Int(exactly: elapsed) ?? 0
        self.downDurationSeconds = max(0, downDurationSeconds ?? computed)
        self.retryAttempts = max(0, retryAttempts)
        self.backfilledBarsCount = max(0, backfilledBarsCount)
        self.missedFillsCount = max(0, missedFillsCount)
        self.subscriptionsPreservedByGateway = subscriptionsPreservedByGateway
        self.fillsWereRead = fillsWereRead
    }

    /// Formatted `m:ss` outage duration matching `core.js` `mmss` (e.g. `"0:42"`).
    public var formattedDuration: String {
        let minutes = downDurationSeconds / 60
        let seconds = downDurationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// High-level broker session state (`PLAN.md` §1.2).
public enum BrokerConnectionState: Sendable, Hashable, Codable {
    case connected(
        accountId: AccountNumber,
        mode: AccountMode,
        serverVersion: Int,
        readOnly: Bool,
        farms: [BrokerDataFarmStatus]
    )
    case reconnecting(lostAt: Date, attempt: Int)
    case disconnected

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isReconnecting: Bool {
        if case .reconnecting = self { return true }
        return false
    }

    public var isReadOnly: Bool {
        if case .connected(_, _, _, let readOnly, _) = self {
            return readOnly
        }
        return false
    }

    public var accountId: AccountNumber? {
        if case .connected(let accountId, _, _, _, _) = self {
            return accountId
        }
        return nil
    }

    public var mode: AccountMode? {
        if case .connected(_, let mode, _, _, _) = self {
            return mode
        }
        return nil
    }

    public var serverVersion: Int? {
        if case .connected(_, _, let serverVersion, _, _) = self {
            return serverVersion
        }
        return nil
    }

    public var farms: [BrokerDataFarmStatus] {
        if case .connected(_, _, _, _, let farms) = self {
            return farms
        }
        return []
    }
}

/// Active IB Gateway pacing and market-data line meters surfaced in `Settings › Data Budget` (`KD.BUDGET`).
public struct BrokerDataBudget: Sendable, Hashable, Codable {
    public static let defaultMarketDataLinesLimit = 100
    public static let defaultSoftMarketDataLinesCeiling = 95
    public static let defaultDepthLinesLimit = 3
    public static let defaultTickByTickStreamsLimit = 3
    public static let defaultScannersLimit = 10
    public static let defaultScannerRowsLimit = 50
    public static let defaultHistoryPer10MinLimit = 60
    public static let defaultAccountRefreshMinutes = 3

    public let marketDataLinesUsed: Int
    public let marketDataLinesLimit: Int
    public let depthLinesUsed: Int
    public let depthLinesLimit: Int
    public let tickByTickStreamsUsed: Int
    public let tickByTickStreamsLimit: Int
    public let scannersUsed: Int
    public let scannersLimit: Int
    public let scannerRowsLimit: Int
    public let historyRequestsLast10Min: Int
    public let historyRequestsPer10MinLimit: Int
    public let accountRefreshMinutes: Int
    public let liveBarStreamsUsed: Int
    public let depthSubscribedSymbols: [String]
    public let depthSubscribedContractIds: [String]
    public let isPausedByCompetingSession: Bool

    public init(
        marketDataLinesUsed: Int = 0,
        marketDataLinesLimit: Int = Self.defaultMarketDataLinesLimit,
        depthLinesUsed: Int = 0,
        depthLinesLimit: Int = Self.defaultDepthLinesLimit,
        tickByTickStreamsUsed: Int = 0,
        tickByTickStreamsLimit: Int = Self.defaultTickByTickStreamsLimit,
        scannersUsed: Int = 0,
        scannersLimit: Int = Self.defaultScannersLimit,
        scannerRowsLimit: Int = Self.defaultScannerRowsLimit,
        historyRequestsLast10Min: Int = 0,
        historyRequestsPer10MinLimit: Int = Self.defaultHistoryPer10MinLimit,
        accountRefreshMinutes: Int = Self.defaultAccountRefreshMinutes,
        liveBarStreamsUsed: Int = 0,
        depthSubscribedSymbols: [String] = [],
        depthSubscribedContractIds: [String] = [],
        isPausedByCompetingSession: Bool = false
    ) {
        self.marketDataLinesUsed = max(0, marketDataLinesUsed)
        self.marketDataLinesLimit = max(1, marketDataLinesLimit)
        self.depthLinesUsed = max(0, depthLinesUsed)
        self.depthLinesLimit = max(1, depthLinesLimit)
        self.tickByTickStreamsUsed = max(0, tickByTickStreamsUsed)
        self.tickByTickStreamsLimit = max(1, tickByTickStreamsLimit)
        self.scannersUsed = max(0, scannersUsed)
        self.scannersLimit = max(1, scannersLimit)
        self.scannerRowsLimit = max(1, scannerRowsLimit)
        self.historyRequestsLast10Min = max(0, historyRequestsLast10Min)
        self.historyRequestsPer10MinLimit = max(1, historyRequestsPer10MinLimit)
        self.accountRefreshMinutes = max(1, accountRefreshMinutes)
        self.liveBarStreamsUsed = max(0, liveBarStreamsUsed)
        self.depthSubscribedSymbols = depthSubscribedSymbols
        self.depthSubscribedContractIds = depthSubscribedContractIds
        self.isPausedByCompetingSession = isPausedByCompetingSession
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            marketDataLinesUsed: try container.decodeIfPresent(Int.self, forKey: .marketDataLinesUsed) ?? 0,
            marketDataLinesLimit: try container.decodeIfPresent(Int.self, forKey: .marketDataLinesLimit) ?? Self.defaultMarketDataLinesLimit,
            depthLinesUsed: try container.decodeIfPresent(Int.self, forKey: .depthLinesUsed) ?? 0,
            depthLinesLimit: try container.decodeIfPresent(Int.self, forKey: .depthLinesLimit) ?? Self.defaultDepthLinesLimit,
            tickByTickStreamsUsed: try container.decodeIfPresent(Int.self, forKey: .tickByTickStreamsUsed) ?? 0,
            tickByTickStreamsLimit: try container.decodeIfPresent(Int.self, forKey: .tickByTickStreamsLimit) ?? Self.defaultTickByTickStreamsLimit,
            scannersUsed: try container.decodeIfPresent(Int.self, forKey: .scannersUsed) ?? 0,
            scannersLimit: try container.decodeIfPresent(Int.self, forKey: .scannersLimit) ?? Self.defaultScannersLimit,
            scannerRowsLimit: try container.decodeIfPresent(Int.self, forKey: .scannerRowsLimit) ?? Self.defaultScannerRowsLimit,
            historyRequestsLast10Min: try container.decodeIfPresent(Int.self, forKey: .historyRequestsLast10Min) ?? 0,
            historyRequestsPer10MinLimit: try container.decodeIfPresent(Int.self, forKey: .historyRequestsPer10MinLimit) ?? Self.defaultHistoryPer10MinLimit,
            accountRefreshMinutes: try container.decodeIfPresent(Int.self, forKey: .accountRefreshMinutes) ?? Self.defaultAccountRefreshMinutes,
            liveBarStreamsUsed: try container.decodeIfPresent(Int.self, forKey: .liveBarStreamsUsed) ?? 0,
            depthSubscribedSymbols: try container.decodeIfPresent([String].self, forKey: .depthSubscribedSymbols) ?? [],
            depthSubscribedContractIds: try container.decodeIfPresent([String].self, forKey: .depthSubscribedContractIds) ?? [],
            isPausedByCompetingSession: try container.decodeIfPresent(Bool.self, forKey: .isPausedByCompetingSession) ?? false
        )
    }
}

/// Market-data entitlement status reported in `Settings › Connection` (`settings.js`).
public enum BrokerMarketDataPermission: String, Sendable, Hashable, Codable, CaseIterable {
    case streaming
    case delayed
    case unsubscribed
    case competingSessionPaused
    case unknown

    public var label: String {
        switch self {
        case .streaming:
            return "Streaming"
        case .delayed:
            return "Delayed 15\u{2013}20 min"
        case .unsubscribed:
            return "Not subscribed"
        case .competingSessionPaused:
            return "Paused"
        case .unknown:
            return "Unknown"
        }
    }

    public init(parsingLabel rawLabel: String) {
        let lower = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("stream") || lower == "live" {
            self = .streaming
        } else if lower.contains("delay") {
            self = .delayed
        } else if lower.contains("pause") || lower.contains("competing") {
            self = .competingSessionPaused
        } else if lower.contains("none") || lower.contains("unsub") || lower.contains("not sub") {
            self = .unsubscribed
        } else {
            self = .unknown
        }
    }
}

/// What a connection has brought for indexes and order books (`A120`): what IBKR was asked about, and how it answered. Empty lists mean that
/// nothing was asked yet, not that something is missing.
public struct BrokerDataSeen: Sendable, Hashable, Codable {
    public var liveIndexes: [String]
    public var delayedIndexes: [String]
    public var refusedIndexes: [String]
    /// The exchanges whose depth came.
    public var depthVenues: [String]
    /// Those for which IBKR asks for a subscription.
    public var missingDepthVenues: [String]
    /// IBKR has refused a book for want of a subscription and named no exchange.
    public var isDepthRefused: Bool

    public init(
        liveIndexes: [String] = [], delayedIndexes: [String] = [], refusedIndexes: [String] = [], depthVenues: [String] = [],
        missingDepthVenues: [String] = [], isDepthRefused: Bool = false
    ) {
        self.liveIndexes = liveIndexes
        self.delayedIndexes = delayedIndexes
        self.refusedIndexes = refusedIndexes
        self.depthVenues = depthVenues
        self.missingDepthVenues = missingDepthVenues
        self.isDepthRefused = isDepthRefused
    }
}

/// Read-only Gateway configuration and data-budget snapshot displayed in `Settings › Connection` and `Settings › Data Budget` (`settings.js`).
public struct GatewayInfoSnapshot: Sendable, Hashable, Codable {
    public static let defaultMockServerVersion = 228
    public static let defaultGatewayVersionLabel = String(defaultMockServerVersion)
    public static let defaultNightlyRestartMinuteET = 1_425

    public let host: String
    public let port: Int
    public let clientId: Int
    /// The account that is shown; `nil` before IB Gateway has named one.
    public let accountId: AccountNumber?
    public let accountMode: AccountMode?
    public let serverVersion: Int
    public let gatewayVersionLabel: String
    public let isReadOnlyAPI: Bool
    public let nightlyRestartMinuteET: Int?
    public let nightlyRestartLabel: String?
    public let autoReconnect: Bool
    public let usEquitiesPermission: BrokerMarketDataPermission
    public let usEquitiesPermissionLabel: String
    public let usOptionsPermission: BrokerMarketDataPermission
    public let usOptionsPermissionLabel: String
    public let delayedSymbols: [String]
    public let farms: [BrokerDataFarmStatus]
    public let budget: BrokerDataBudget
    /// Messages of the Gateway that Keel does not know or could not read, and left out.
    public let unreadMessages: Int
    /// Why Keel sends no orders: empty when it may.
    public let readOnlyReasons: Set<ReadOnlyReason>
    /// Why there is no connection. `nil` as long as there is one, or nobody has tried.
    public let problem: GatewayProblem?
    /// `false` when IB Gateway refused to show orders: a list without orders does not mean that there are none.
    public let showsOrders: Bool
    /// `false` until IBKR has named all positions of the account on this connection (`A107`): before that no list says that there are none.
    public let knowsPositions: Bool
    /// The same for its open orders.
    public let knowsOrders: Bool
    /// The same for its finished orders (`reqCompletedOrders` / `completedOrdersEnd`, A220).
    public let knowsFinishedOrders: Bool
    /// What IBKR has sent for indexes and order books since Keel connected.
    public let dataSeen: BrokerDataSeen

    public init(
        host: String = "127.0.0.1",
        port: Int = 4_002,
        clientId: Int = 0,
        accountId: AccountNumber?,
        accountMode: AccountMode? = nil,
        serverVersion: Int = Self.defaultMockServerVersion,
        gatewayVersionLabel: String = Self.defaultGatewayVersionLabel,
        isReadOnlyAPI: Bool = false,
        nightlyRestartMinuteET: Int? = nil,
        nightlyRestartLabel: String? = "11:45 PM ET",
        autoReconnect: Bool = true,
        usEquitiesPermission: BrokerMarketDataPermission? = nil,
        usEquitiesPermissionLabel: String? = nil,
        usOptionsPermission: BrokerMarketDataPermission? = nil,
        usOptionsPermissionLabel: String? = nil,
        delayedSymbols: [String] = ["F", "PFE"],
        farms: [BrokerDataFarmStatus] = [],
        budget: BrokerDataBudget = BrokerDataBudget(),
        unreadMessages: Int = 0,
        readOnlyReasons: Set<ReadOnlyReason> = [],
        problem: GatewayProblem? = nil,
        showsOrders: Bool = true,
        knowsPositions: Bool = true,
        knowsOrders: Bool = true,
        knowsFinishedOrders: Bool = true,
        dataSeen: BrokerDataSeen = BrokerDataSeen()
    ) {
        _ = accountMode
        self.host = host
        self.port = port
        self.clientId = clientId
        self.accountId = accountId
        self.accountMode = accountId?.mode
        self.serverVersion = serverVersion
        self.gatewayVersionLabel = gatewayVersionLabel
        self.isReadOnlyAPI = isReadOnlyAPI
        if let explicitMinute = nightlyRestartMinuteET {
            let normalizedMinute = ((explicitMinute % 1_440) + 1_440) % 1_440
            self.nightlyRestartMinuteET = normalizedMinute
            if let nightlyRestartLabel,
               !(nightlyRestartLabel == "11:45 PM ET" && normalizedMinute != Self.defaultNightlyRestartMinuteET) {
                self.nightlyRestartLabel = nightlyRestartLabel
            } else {
                self.nightlyRestartLabel = "\(KeelFormat.timeOfDay(minute: normalizedMinute)) ET"
            }
        } else if let nightlyRestartLabel {
            self.nightlyRestartLabel = nightlyRestartLabel
            self.nightlyRestartMinuteET = KeelLabelRawParser.parseMinuteET(in: nightlyRestartLabel)
        } else {
            self.nightlyRestartMinuteET = nil
            self.nightlyRestartLabel = nil
        }
        self.autoReconnect = autoReconnect

        let resolvedEquitiesPerm = usEquitiesPermission
            ?? usEquitiesPermissionLabel.map(BrokerMarketDataPermission.init(parsingLabel:))
            ?? .streaming
        self.usEquitiesPermission = resolvedEquitiesPerm
        self.usEquitiesPermissionLabel = usEquitiesPermissionLabel ?? resolvedEquitiesPerm.label

        let resolvedOptionsPerm = usOptionsPermission
            ?? usOptionsPermissionLabel.map(BrokerMarketDataPermission.init(parsingLabel:))
            ?? .streaming
        self.usOptionsPermission = resolvedOptionsPerm
        self.usOptionsPermissionLabel = usOptionsPermissionLabel ?? resolvedOptionsPerm.label

        self.delayedSymbols = delayedSymbols
        self.farms = farms
        self.budget = budget
        self.unreadMessages = max(0, unreadMessages)
        self.readOnlyReasons = readOnlyReasons
        self.problem = problem
        self.showsOrders = showsOrders
        self.knowsPositions = knowsPositions
        self.knowsOrders = knowsOrders
        self.knowsFinishedOrders = knowsFinishedOrders
        self.dataSeen = dataSeen
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            host: try container.decode(String.self, forKey: .host),
            port: try container.decode(Int.self, forKey: .port),
            clientId: try container.decode(Int.self, forKey: .clientId),
            accountId: try container.decodeIfPresent(AccountNumber.self, forKey: .accountId),
            accountMode: try container.decodeIfPresent(AccountMode.self, forKey: .accountMode),
            serverVersion: try container.decode(Int.self, forKey: .serverVersion),
            gatewayVersionLabel: try container.decode(String.self, forKey: .gatewayVersionLabel),
            isReadOnlyAPI: try container.decode(Bool.self, forKey: .isReadOnlyAPI),
            nightlyRestartMinuteET: try container.decodeIfPresent(Int.self, forKey: .nightlyRestartMinuteET),
            nightlyRestartLabel: try container.decodeIfPresent(String.self, forKey: .nightlyRestartLabel),
            autoReconnect: try container.decode(Bool.self, forKey: .autoReconnect),
            usEquitiesPermission: try container.decodeIfPresent(BrokerMarketDataPermission.self, forKey: .usEquitiesPermission),
            usEquitiesPermissionLabel: try container.decodeIfPresent(String.self, forKey: .usEquitiesPermissionLabel),
            usOptionsPermission: try container.decodeIfPresent(BrokerMarketDataPermission.self, forKey: .usOptionsPermission),
            usOptionsPermissionLabel: try container.decodeIfPresent(String.self, forKey: .usOptionsPermissionLabel),
            delayedSymbols: try container.decodeIfPresent([String].self, forKey: .delayedSymbols) ?? [],
            farms: try container.decodeIfPresent([BrokerDataFarmStatus].self, forKey: .farms) ?? [],
            budget: try container.decodeIfPresent(BrokerDataBudget.self, forKey: .budget) ?? BrokerDataBudget(),
            unreadMessages: try container.decodeIfPresent(Int.self, forKey: .unreadMessages) ?? 0,
            readOnlyReasons: try container.decodeIfPresent(Set<ReadOnlyReason>.self, forKey: .readOnlyReasons) ?? [],
            problem: try container.decodeIfPresent(GatewayProblem.self, forKey: .problem),
            showsOrders: try container.decodeIfPresent(Bool.self, forKey: .showsOrders) ?? true,
            knowsPositions: try container.decodeIfPresent(Bool.self, forKey: .knowsPositions) ?? true,
            knowsOrders: try container.decodeIfPresent(Bool.self, forKey: .knowsOrders) ?? true,
            knowsFinishedOrders: try container.decodeIfPresent(Bool.self, forKey: .knowsFinishedOrders) ?? true,
            dataSeen: try container.decodeIfPresent(BrokerDataSeen.self, forKey: .dataSeen) ?? BrokerDataSeen()
        )
    }
}

// MARK: - Market Data, Bars, Volume Profile, and Options

/// Historical top-of-book bid/ask snapshot around a fill timestamp (`reqHistoricalTicks` `BID_ASK`).
public struct BidAskSnapshot: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let bid: Double
    public let ask: Double
    public let bidSize: Int
    public let askSize: Int

    public init(
        timestamp: Date,
        bid: Double,
        ask: Double,
        bidSize: Int = 100,
        askSize: Int = 100
    ) {
        self.timestamp = timestamp
        self.bid = bid.isFinite ? max(0, bid) : 0
        self.ask = ask.isFinite ? max(self.bid, ask) : self.bid
        self.bidSize = max(0, bidSize)
        self.askSize = max(0, askSize)
    }

    public var midpoint: Double {
        (bid + ask) / 2.0
    }

    public var spread: Double {
        max(0, ask - bid)
    }
}

/// Historical bar window selector supporting trade-date queries, replay `until` cutoffs, and multi-day bar counts (`KD.bars`, `reqHistoricalData`).
public struct BarQuery: Sendable, Hashable, Codable {
    /// Target trade date (`nil` means the active/current trade date).
    public let tradeDate: TradeDate?
    /// Optional Eastern wall-clock minute cutoff relative to `tradeDate` (supports negative values for the preceding evening, e.g. `-180` = `9:00 PM` ET).
    public let untilMinuteET: Int?
    /// Optional absolute end timestamp cutoff (used by live/IB `endDateTime` queries).
    public let endTimestamp: Date?
    /// Optional maximum number of bars to return (reaching backward across earlier trade dates when needed).
    public let maxCount: Int?
    /// Optional lookback span in trading days (`reqHistoricalData` `"N D"`).
    public let durationTradingDays: Int?
    /// Only the bars from this moment of the running trade date on are wanted (`A100`). The answer may begin earlier.
    public let since: Date?

    public init(
        tradeDate: TradeDate? = nil,
        untilMinuteET: Int? = nil,
        endTimestamp: Date? = nil,
        maxCount: Int? = nil,
        durationTradingDays: Int? = nil,
        since: Date? = nil
    ) {
        self.tradeDate = tradeDate
        self.untilMinuteET = untilMinuteET
        self.endTimestamp = endTimestamp
        self.maxCount = maxCount.map { max(1, $0) }
        self.durationTradingDays = durationTradingDays.map { max(1, $0) }
        self.since = since
    }

    /// What has come since `moment`, up to now: the gap after an outage.
    public static func since(_ moment: Date) -> BarQuery { BarQuery(since: moment) }

    public static func latest(count: Int? = nil) -> BarQuery {
        BarQuery(maxCount: count)
    }

    public static func tradeDay(
        _ tradeDate: TradeDate,
        untilMinuteET: Int? = nil,
        count: Int? = nil
    ) -> BarQuery {
        BarQuery(tradeDate: tradeDate, untilMinuteET: untilMinuteET, maxCount: count)
    }

    public static func mockDayOffset(
        _ dayOffset: Int,
        untilMinuteET: Int? = nil,
        count: Int? = nil
    ) -> BarQuery {
        BarQuery(
            tradeDate: TradeDate(mockDayOffset: dayOffset),
            untilMinuteET: untilMinuteET,
            maxCount: count
        )
    }

    public static func dailyHistory(days: Int = 400, asOf tradeDate: TradeDate? = nil) -> BarQuery {
        BarQuery(tradeDate: tradeDate, maxCount: max(1, days))
    }

    public static func ending(
        at endTimestamp: Date,
        count: Int? = nil,
        durationTradingDays: Int? = nil
    ) -> BarQuery {
        BarQuery(
            endTimestamp: endTimestamp,
            maxCount: count,
            durationTradingDays: durationTradingDays
        )
    }
}

/// Priority role of a quote subscriber across the shared market-data line budget (`PLAN.md` `T26` §3).
public enum QuoteReaderRole: String, Sendable, Hashable, Codable, CaseIterable {
    /// Active UI consumer (visible surface, held position, working order, or market strip) — retained ahead of alert-only lines.
    case foreground
    /// Background alert watcher — first to be shed when shared market-data lines reach capacity.
    case alert
    /// The instrument an order is being written on, or a position being closed — its line is never taken away.
    case order
}

/// The lines IB counts one by one, for one instrument.
public enum MarketLineKind: String, Sendable, Hashable, Codable, CaseIterable {
    case quote
    case book
    case trades
}

/// Kind of annualized volatility series requested from `KeelBroker.volatilityHistory` (`PLAN.md` `T26` §2, `GATEWAY-FACTS.md`).
public enum VolatilityKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// Option implied volatility (IB `reqHistoricalData` `whatToShow = "OPTION_IMPLIED_VOLATILITY"`).
    case implied
    /// Realized / historical volatility (IB `reqHistoricalData` `whatToShow = "HISTORICAL_VOLATILITY"`).
    case realized

    /// Convenience alias for `.realized` matching IB's `"HISTORICAL_VOLATILITY"` naming.
    public static let historical: VolatilityKind = .realized

    /// IB `reqHistoricalData` `whatToShow` string corresponding to this volatility kind.
    public var ibWhatToShow: String {
        switch self {
        case .implied:
            return "OPTION_IMPLIED_VOLATILITY"
        case .realized:
            return "HISTORICAL_VOLATILITY"
        }
    }
}

/// Single daily volatility sample returned by `KeelBroker.volatilityHistory` (`PLAN.md` `T26` §2).
public struct VolatilityPoint: Sendable, Hashable, Codable, Identifiable {
    public let tradeDate: TradeDate
    /// Annualized volatility fraction (e.g. `0.48` for `48.0%`), corresponding to the daily bar's `close`.
    public let value: Double
    public let open: Double?
    public let high: Double?
    public let low: Double?

    public init(
        tradeDate: TradeDate,
        value: Double,
        open: Double? = nil,
        high: Double? = nil,
        low: Double? = nil
    ) {
        self.tradeDate = tradeDate
        self.value = value.isFinite ? max(0.0, value) : 0.0
        self.open = open.flatMap { $0.isFinite ? max(0.0, $0) : nil }
        self.high = high.flatMap { $0.isFinite ? max(0.0, $0) : nil }
        self.low = low.flatMap { $0.isFinite ? max(0.0, $0) : nil }
    }

    public var id: TradeDate { tradeDate }
    public var close: Double { value }
    public var volatility: Double { value }
    public var percent: Double { value * 100.0 }
}

/// Price-level volume bucket returned by `KeelBroker.volumeProfile` (`reqHistogramData` / `KD.volumeProfile`).
public struct VolumePriceBucket: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Double

    public init(price: Double, size: Double) {
        self.price = price.isFinite ? price : 0.0
        self.size = size.isFinite ? max(0.0, size) : 0.0
    }

    public init(price: Double, volume: Int) {
        self.init(price: price, size: Double(max(0, volume)))
    }

    public init(_ bin: VolumeProfileBin) {
        self.init(price: bin.price, size: bin.size)
    }

    public var volume: Int {
        Int(size.rounded())
    }

    public var profileBin: VolumeProfileBin {
        VolumeProfileBin(price: price, size: size)
    }
}

/// Option expiration metadata returned by `KeelBroker.optionExpirations` (`reqSecDefOptParams`, `KD.expiries`).
public struct OptionExpirationSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tradeDate: TradeDate
    public let label: String
    public let longLabel: String
    public let dte: Int
    public let kind: OptionExpiryKind
    public let expectedMove: Double
    public let expectedMovePercent: Double
    /// The volatility the expected move was made with: with it the move is reckoned anew while the page stays open (`A75`).
    public let volatility: Double?
    public let spansEarnings: Bool
    public let strikes: [Double]
    public let multiplier: Int
    public let tradingClass: String?
    public let lastTradeMinuteET: Int
    public let lastTradeTimeLabel: String

    public init(
        id: String? = nil,
        tradeDate: TradeDate,
        dte: Int,
        kind: OptionExpiryKind,
        expectedMove: Double,
        expectedMovePercent: Double,
        spansEarnings: Bool = false,
        strikes: [Double] = [],
        multiplier: Int = 100,
        tradingClass: String? = nil,
        lastTradeMinuteET: Int? = nil,
        lastTradeTimeLabel: String? = nil,
        volatility: Double? = nil
    ) {
        self.volatility = volatility.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.id = id ?? tradeDate.yyyymmdd
        self.tradeDate = tradeDate
        self.label = tradeDate.shortLabel
        self.longLabel = "\(tradeDate.shortLabel) \(tradeDate.year)"
        self.dte = max(0, dte)
        self.kind = kind
        self.expectedMove = expectedMove
        self.expectedMovePercent = expectedMovePercent
        self.spansEarnings = spansEarnings
        self.strikes = strikes
        self.multiplier = max(1, multiplier)
        self.tradingClass = tradingClass
        if let lastTradeMinuteET {
            let clamped = ((lastTradeMinuteET % 1_440) + 1_440) % 1_440
            self.lastTradeMinuteET = clamped
            self.lastTradeTimeLabel = lastTradeTimeLabel ?? "Last trade \(KeelFormat.timeOfDay(minute: clamped)) ET"
        } else if let lastTradeTimeLabel {
            self.lastTradeTimeLabel = lastTradeTimeLabel
            self.lastTradeMinuteET = KeelLabelRawParser.parseMinuteET(in: lastTradeTimeLabel) ?? 960
        } else {
            self.lastTradeMinuteET = 960
            self.lastTradeTimeLabel = "Last trade 4:00 PM ET"
        }
    }

    public init(
        summary: OptionExpirySummary, strikes: [Double] = [], multiplier: Int = 100, tradingClass: String? = nil, volatility: Double? = nil
    ) {
        self.init(
            id: summary.id,
            tradeDate: summary.tradeDate,
            dte: summary.dte,
            kind: summary.kind,
            expectedMove: summary.expectedMove,
            expectedMovePercent: summary.expectedMovePercent,
            spansEarnings: summary.spansEarnings,
            strikes: strikes,
            multiplier: multiplier,
            tradingClass: tradingClass,
            lastTradeMinuteET: summary.lastTradeMinuteET,
            lastTradeTimeLabel: summary.lastTradeTimeLabel,
            volatility: volatility
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            tradeDate: try container.decode(TradeDate.self, forKey: .tradeDate),
            dte: try container.decode(Int.self, forKey: .dte),
            kind: try container.decode(OptionExpiryKind.self, forKey: .kind),
            expectedMove: try container.decode(Double.self, forKey: .expectedMove),
            expectedMovePercent: try container.decode(Double.self, forKey: .expectedMovePercent),
            spansEarnings: try container.decodeIfPresent(Bool.self, forKey: .spansEarnings) ?? false,
            strikes: try container.decodeIfPresent([Double].self, forKey: .strikes) ?? [],
            multiplier: try container.decodeIfPresent(Int.self, forKey: .multiplier) ?? 100,
            tradingClass: try container.decodeIfPresent(String.self, forKey: .tradingClass),
            lastTradeMinuteET: try container.decodeIfPresent(Int.self, forKey: .lastTradeMinuteET),
            lastTradeTimeLabel: try container.decodeIfPresent(String.self, forKey: .lastTradeTimeLabel),
            volatility: try container.decodeIfPresent(Double.self, forKey: .volatility)
        )
    }

    public var summary: OptionExpirySummary {
        OptionExpirySummary(
            id: id,
            tradeDate: tradeDate,
            dte: dte,
            kind: kind,
            expectedMove: expectedMove,
            expectedMovePercent: expectedMovePercent,
            spansEarnings: spansEarnings,
            lastTradeMinuteET: lastTradeMinuteET,
            lastTradeTimeLabel: lastTradeTimeLabel
        )
    }
}

/// Complete option-chain snapshot for an underlying stock/ETF and expiration (`KeelBroker.optionChain`).
public struct OptionChainSnapshot: Sendable, Hashable, Codable {
    public let chain: OptionChain
    public let historicalVolatility: Double?
    public let feedKind: MarketDataFeedKind
    public let asOfTimestamp: Date?

    public init(
        chain: OptionChain,
        historicalVolatility: Double? = nil,
        feedKind: MarketDataFeedKind = .live,
        asOfTimestamp: Date? = nil
    ) {
        self.chain = chain
        self.historicalVolatility = historicalVolatility
        self.feedKind = feedKind
        self.asOfTimestamp = asOfTimestamp
    }

    public var symbol: String { chain.symbol }
    public var expiryId: String { chain.expiryId }
    public var expiryDate: TradeDate? { chain.expiryDate }
    public var expiryLabel: String { chain.expiryLabel }
    public var dte: Int { chain.dte }
    public var spot: Double { chain.spot }
    public var impliedVolatility: Double { chain.impliedVolatility }
    public var ivRank: Int { chain.ivRank }
    public var ivRankBand: IVRankBand { chain.ivRankBand }
    public var expectedMove: Double { chain.expectedMove }
    public var strikeStep: Double { chain.strikeStep }
    public var rows: [OptionChainRow] { chain.rows }
    public var atmIndex: Int { chain.atmIndex }
}

/// Origin of an `OptionModelQuote` evaluation (`calculateOptionPrice` / `calculateImpliedVolatility`).
public enum OptionModelSource: String, Sendable, Hashable, Codable, CaseIterable {
    case ibModel
    case localBlackScholes

    public var label: String {
        switch self {
        case .ibModel:
            return "IB model"
        case .localBlackScholes:
            return "Black-Scholes model"
        }
    }

    public init(parsingLabel raw: String) {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("scholes") || lower.contains("local") {
            self = .localBlackScholes
        } else {
            self = .ibModel
        }
    }
}

/// Theoretical option price, implied volatility, and greeks returned by `KeelBroker.calculateOptionModel` (`calculateOptionPrice` / `calculateImpliedVolatility`).
public struct OptionModelQuote: Sendable, Hashable, Codable {
    public let contract: Contract
    public let spot: Double
    public let optionPrice: Double?
    public let impliedVolatility: Double?
    public let greeks: OptionGreeks
    public let source: OptionModelSource
    public let sourceLabel: String

    public init(
        contract: Contract,
        spot: Double,
        optionPrice: Double?,
        impliedVolatility: Double?,
        greeks: OptionGreeks,
        source: OptionModelSource? = nil,
        sourceLabel: String? = nil
    ) {
        self.contract = contract
        self.spot = spot
        self.optionPrice = optionPrice
        self.impliedVolatility = impliedVolatility
        self.greeks = greeks
        let resolvedSource = source
            ?? sourceLabel.map(OptionModelSource.init(parsingLabel:))
            ?? .ibModel
        self.source = resolvedSource
        self.sourceLabel = sourceLabel ?? resolvedSource.label
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            contract: try container.decode(Contract.self, forKey: .contract),
            spot: try container.decode(Double.self, forKey: .spot),
            optionPrice: try container.decodeIfPresent(Double.self, forKey: .optionPrice),
            impliedVolatility: try container.decodeIfPresent(Double.self, forKey: .impliedVolatility),
            greeks: try container.decode(OptionGreeks.self, forKey: .greeks),
            source: try container.decodeIfPresent(OptionModelSource.self, forKey: .source),
            sourceLabel: try container.decodeIfPresent(String.self, forKey: .sourceLabel)
        )
    }
}

// MARK: - News, Bulletins, Scanners, Symbol Search, and Contract Metadata

/// News feed provider descriptor (`reqNewsProviders`: `BRFG`, `BRFUPDN`, `DJNL`).
public struct NewsProvider: Sendable, Hashable, Codable, Identifiable {
    public let code: String
    public let name: String
    public let isIncludedFree: Bool

    public init(code: String, name: String, isIncludedFree: Bool = true) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isIncludedFree = isIncludedFree
    }

    public var id: String { code }
}

/// Single news headline item (`reqHistoricalNews` / `tickNews`, `KD.news`).
public struct NewsHeadline: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let providerName: String
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let dayOffset: Int
    public let minuteET: Int
    public let timeLabel: String
    public let headline: String
    public let relatedSymbols: [String]
    public let directlyMentionsQuerySymbol: Bool

    public init(
        id: String,
        articleId: String? = nil,
        providerCode: String,
        providerName: String,
        timestamp: Date,
        tradeDate: TradeDate? = nil,
        dayOffset: Int,
        minuteET: Int,
        timeLabel: String,
        headline: String,
        relatedSymbols: [String] = [],
        directlyMentionsQuerySymbol: Bool = false
    ) {
        self.id = id
        self.articleId = articleId ?? id
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.providerName = providerName
        self.timestamp = timestamp
        self.tradeDate = tradeDate ?? SessionSchedule.usEquities.tradeDate(at: timestamp)
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.timeLabel = timeLabel
        self.headline = headline
        self.relatedSymbols = relatedSymbols
        self.directlyMentionsQuerySymbol = directlyMentionsQuerySymbol
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            articleId: try container.decodeIfPresent(String.self, forKey: .articleId),
            providerCode: try container.decode(String.self, forKey: .providerCode),
            providerName: try container.decode(String.self, forKey: .providerName),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            tradeDate: try container.decodeIfPresent(TradeDate.self, forKey: .tradeDate),
            dayOffset: try container.decode(Int.self, forKey: .dayOffset),
            minuteET: try container.decode(Int.self, forKey: .minuteET),
            timeLabel: try container.decode(String.self, forKey: .timeLabel),
            headline: try container.decode(String.self, forKey: .headline),
            relatedSymbols: try container.decodeIfPresent([String].self, forKey: .relatedSymbols) ?? [],
            directlyMentionsQuerySymbol: try container.decodeIfPresent(Bool.self, forKey: .directlyMentionsQuerySymbol) ?? false
        )
    }
}

/// Full news article body (`reqNewsArticle`, `KD.article`).
public struct NewsArticleBody: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let providerName: String
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let dayOffset: Int
    public let minuteET: Int
    public let timeLabel: String
    public let headline: String
    public let relatedSymbols: [String]
    public let paragraphs: [String]

    public init(
        id: String,
        articleId: String? = nil,
        providerCode: String,
        providerName: String,
        timestamp: Date,
        tradeDate: TradeDate? = nil,
        dayOffset: Int,
        minuteET: Int,
        timeLabel: String,
        headline: String,
        relatedSymbols: [String] = [],
        paragraphs: [String]
    ) {
        self.id = id
        self.articleId = articleId ?? id
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.providerName = providerName
        self.timestamp = timestamp
        self.tradeDate = tradeDate ?? SessionSchedule.usEquities.tradeDate(at: timestamp)
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.timeLabel = timeLabel
        self.headline = headline
        self.relatedSymbols = relatedSymbols
        self.paragraphs = paragraphs
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            articleId: try container.decodeIfPresent(String.self, forKey: .articleId),
            providerCode: try container.decode(String.self, forKey: .providerCode),
            providerName: try container.decode(String.self, forKey: .providerName),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            tradeDate: try container.decodeIfPresent(TradeDate.self, forKey: .tradeDate),
            dayOffset: try container.decode(Int.self, forKey: .dayOffset),
            minuteET: try container.decode(Int.self, forKey: .minuteET),
            timeLabel: try container.decode(String.self, forKey: .timeLabel),
            headline: try container.decode(String.self, forKey: .headline),
            relatedSymbols: try container.decodeIfPresent([String].self, forKey: .relatedSymbols) ?? [],
            paragraphs: try container.decode([String].self, forKey: .paragraphs)
        )
    }

    public var bodyText: String {
        paragraphs.joined(separator: "\n\n")
    }
}

/// Category of an IB system or exchange bulletin (`reqNewsBulletins`, `KD.BULLETINS`).
public enum ExchangeBulletinKind: String, Sendable, Hashable, Codable, CaseIterable {
    case system
    case exchange
}

/// IB system or exchange bulletin (`KD.BULLETINS`).
public struct ExchangeBulletin: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ExchangeBulletinKind
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let dayOffset: Int
    public let minuteET: Int
    public let title: String
    public let text: String
    public let originatingExchange: String?

    public init(
        id: String,
        kind: ExchangeBulletinKind,
        timestamp: Date,
        tradeDate: TradeDate? = nil,
        dayOffset: Int,
        minuteET: Int,
        title: String,
        text: String,
        originatingExchange: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.tradeDate = tradeDate ?? SessionSchedule.usEquities.tradeDate(at: timestamp)
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.title = title
        self.text = text
        self.originatingExchange = originatingExchange
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            kind: try container.decode(ExchangeBulletinKind.self, forKey: .kind),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            tradeDate: try container.decodeIfPresent(TradeDate.self, forKey: .tradeDate),
            dayOffset: try container.decode(Int.self, forKey: .dayOffset),
            minuteET: try container.decode(Int.self, forKey: .minuteET),
            title: try container.decode(String.self, forKey: .title),
            text: try container.decode(String.self, forKey: .text),
            originatingExchange: try container.decodeIfPresent(String.self, forKey: .originatingExchange)
        )
    }
}

/// Canonical IB market scanner preset codes offered by Keel (`KD.SCANNER_NAMES`).
public enum ScannerPresetCode: String, Sendable, Hashable, Codable, CaseIterable {
    case topPercGain = "TOP_PERC_GAIN"
    case topPercLose = "TOP_PERC_LOSE"
    case mostActive = "MOST_ACTIVE"
    case hotByVolume = "HOT_BY_VOLUME"
    case topOpenPercGain = "TOP_OPEN_PERC_GAIN"
    case highOptImpVolat = "HIGH_OPT_IMP_VOLAT"

    public var displayName: String {
        switch self {
        case .topPercGain: return "Top % gainers"
        case .topPercLose: return "Top % losers"
        case .mostActive: return "Most active"
        case .hotByVolume: return "Hot by volume"
        case .topOpenPercGain: return "Gap up at the open"
        case .highOptImpVolat: return "Highest option IV"
        }
    }

    public var defaultExtraKind: ScannerExtraKind {
        switch self {
        case .topPercGain, .topPercLose:
            return .priceChange
        case .mostActive:
            return .dollarVolume
        case .hotByVolume:
            return .usualVolumeMultiple
        case .topOpenPercGain:
            return .openGapPercent
        case .highOptImpVolat:
            return .optionImpliedVolatility
        }
    }
}

/// Semantic kind of the secondary metric behind `ScannerRow.extraLabel` (`KD.SCANNERS`).
public enum ScannerExtraKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// Signed dollar change vs previous close (`+2.66`, `−0.71`).
    case priceChange
    /// Dollar turnover (`$9.1B` = `volume * last`).
    case dollarVolume
    /// Multiple of usual cumulative volume by this time of day (`1.8× usual volume`).
    case usualVolumeMultiple
    /// Percentage gap from previous close to today's open (`Opened +3.40%`).
    case openGapPercent
    /// Option implied volatility fraction (`0.92` -> `IV 92%`).
    case optionImpliedVolatility
}

/// Market scanner preset descriptor (`KD.SCANNER_NAMES`, `reqScannerSubscription`).
public struct ScannerDescriptor: Sendable, Hashable, Codable, Identifiable {
    public let code: String
    public let preset: ScannerPresetCode?
    public let displayName: String
    public let instrument: String
    public let locationCode: String

    public init(
        code: String,
        preset: ScannerPresetCode? = nil,
        displayName: String? = nil,
        instrument: String = "STK",
        locationCode: String = "STK.US.MAJOR"
    ) {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let resolvedPreset = preset ?? ScannerPresetCode(rawValue: cleaned)
        self.code = cleaned
        self.preset = resolvedPreset
        self.displayName = displayName ?? resolvedPreset?.displayName ?? cleaned
        self.instrument = instrument
        self.locationCode = locationCode
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            code: try container.decode(String.self, forKey: .code),
            preset: try container.decodeIfPresent(ScannerPresetCode.self, forKey: .preset),
            displayName: try container.decodeIfPresent(String.self, forKey: .displayName),
            instrument: try container.decodeIfPresent(String.self, forKey: .instrument) ?? "STK",
            locationCode: try container.decodeIfPresent(String.self, forKey: .locationCode) ?? "STK.US.MAJOR"
        )
    }

    public var id: String { code }
}

/// Ranked row returned by `KeelBroker.runScanner` (`KD.SCANNERS`).
public struct ScannerRow: Sendable, Hashable, Codable, Identifiable {
    public let scannerCode: String
    public let preset: ScannerPresetCode?
    public let rank: Int
    public let contract: Contract
    public let symbol: String
    public let name: String
    public let last: Double?
    public let changePercent: Double?
    public let volume: Int?
    public let extraKind: ScannerExtraKind?
    public let extraValue: Double?
    public let extraLabel: String
    public let metricValue: Double?

    public init(
        scannerCode: String,
        preset: ScannerPresetCode? = nil,
        rank: Int,
        contract: Contract,
        symbol: String? = nil,
        name: String? = nil,
        last: Double? = nil,
        changePercent: Double? = nil,
        volume: Int? = nil,
        extraKind: ScannerExtraKind? = nil,
        extraValue: Double? = nil,
        extraLabel: String = "",
        metricValue: Double? = nil
    ) {
        let cleanedCode = scannerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let resolvedPreset = preset ?? ScannerPresetCode(rawValue: cleanedCode)
        let resolvedExtraKind = extraKind ?? ((!extraLabel.isEmpty || metricValue != nil) ? resolvedPreset?.defaultExtraKind : nil)
        // The ranking value stands in only where it has the unit of the extra: neither a percentage nor a number of shares is dollars.
        let resolvedExtraValue: Double?
        if let extraValue {
            resolvedExtraValue = extraValue
        } else {
            switch resolvedExtraKind {
            case .priceChange:
                resolvedExtraValue = Self.priceChange(label: extraLabel, last: last, changePercent: changePercent)
            case .dollarVolume:
                resolvedExtraValue = volume.flatMap { volume in last.map { Double(volume) * $0 } }
            case .usualVolumeMultiple, .openGapPercent, .optionImpliedVolatility, nil:
                resolvedExtraValue = metricValue
            }
        }

        self.scannerCode = cleanedCode
        self.preset = resolvedPreset
        self.rank = max(1, rank)
        self.contract = contract
        self.symbol = symbol ?? contract.symbol
        self.name = name ?? contract.name ?? contract.symbol
        self.last = last
        self.changePercent = changePercent
        self.volume = volume
        self.extraKind = resolvedExtraKind
        self.extraValue = resolvedExtraValue
        self.extraLabel = extraLabel
        self.metricValue = metricValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            scannerCode: try container.decode(String.self, forKey: .scannerCode),
            preset: try container.decodeIfPresent(ScannerPresetCode.self, forKey: .preset),
            rank: try container.decode(Int.self, forKey: .rank),
            contract: try container.decode(Contract.self, forKey: .contract),
            symbol: try container.decodeIfPresent(String.self, forKey: .symbol),
            name: try container.decodeIfPresent(String.self, forKey: .name),
            last: try container.decodeIfPresent(Double.self, forKey: .last),
            changePercent: try container.decodeIfPresent(Double.self, forKey: .changePercent),
            volume: try container.decodeIfPresent(Int.self, forKey: .volume),
            extraKind: try container.decodeIfPresent(ScannerExtraKind.self, forKey: .extraKind),
            extraValue: try container.decodeIfPresent(Double.self, forKey: .extraValue),
            extraLabel: try container.decodeIfPresent(String.self, forKey: .extraLabel) ?? "",
            metricValue: try container.decodeIfPresent(Double.self, forKey: .metricValue)
        )
    }

    public var id: String {
        "\(scannerCode)-\(rank)-\(symbol)"
    }

    /// Dollars since the previous close: the number of the label (`"+2.66"`), else computed from the last price and the percentage.
    private static func priceChange(label: String, last: Double?, changePercent: Double?) -> Double? {
        if !label.contains("%"),
           let labelled = Double(KeelFormat.normalizeMinus(label).filter { "+-.0123456789".contains($0) }) {
            return labelled
        }
        guard let last, let changePercent, last.isFinite, changePercent.isFinite, changePercent > -100 else { return nil }
        return OrderPriceGrid.cleanDecimal(last - last / (1 + changePercent / 100), decimals: 2)
    }
}

/// Raw `ContractDescription` candidate returned by IB `reqMatchingSymbols` before Keel's scope filter (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §6).
public struct RawSymbolSearchCandidate: Sendable, Hashable, Codable {
    public let conId: Int?
    public let symbol: String
    public let secType: String
    public let stockType: String?
    public let name: String?
    public let primaryExchange: String
    public let currency: String
    public let derivativeSecTypes: [String]

    public init(
        conId: Int? = nil,
        symbol: String,
        secType: String,
        stockType: String? = nil,
        name: String? = nil,
        primaryExchange: String,
        currency: String,
        derivativeSecTypes: [String] = []
    ) {
        self.conId = conId
        self.symbol = symbol
        self.secType = secType
        self.stockType = stockType
        self.name = name
        self.primaryExchange = primaryExchange
        self.currency = currency
        self.derivativeSecTypes = derivativeSecTypes
    }
}

/// US stock, ETF, or read-only index match returned by `KeelBroker.searchSymbols` (`reqMatchingSymbols`, `KD.search`, `KLL.search`).
public struct SymbolSearchMatch: Sendable, Hashable, Codable, Identifiable {
    public static let delistedPrimaryExchange = "VALUE"

    public let conId: Int?
    public let symbol: String
    public let name: String
    public let kind: AssetKind
    public let primaryExchange: String
    public let currency: String
    public let hasOptions: Bool
    public let contract: Contract

    public init(
        contract: Contract,
        name: String? = nil,
        primaryExchange: String? = nil,
        hasOptions: Bool? = nil
    ) {
        self.conId = contract.conId
        self.symbol = contract.symbol
        self.name = name ?? contract.name ?? contract.symbol
        self.kind = contract.kind
        self.primaryExchange = primaryExchange ?? contract.primaryExchange ?? contract.exchange
        self.currency = contract.currency
        self.hasOptions = hasOptions ?? (contract.kind == .stock || contract.kind == .etf)
        self.contract = contract
    }

    public var id: String { contract.id }

    /// Normalizes a symbol search query before sending to IB `reqMatchingSymbols`, turning `.`, `/` and `-` before a share class into a space (`GATEWAY-FACTS.md` §Search).
    public static func normalizeQuery(_ rawQuery: String) -> String {
        Contract.normalizeSymbolSearchQuery(rawQuery)
    }

    /// Keel's own read-only US index matches (`SPX`, `NDX`, `RUT`, `VIX`; `PLAN.md` T23 §6).
    public static let builtInIndexMatches: [SymbolSearchMatch] = Contract.builtInIndices.map {
        SymbolSearchMatch(contract: $0, hasOptions: false)
    }

    /// Converts one raw broker search candidate into a `SymbolSearchMatch`, keeping strictly `secType == "STK"` in `"USD"` whose `primaryExchange` is non-empty, US, and not `"VALUE"` (`GATEWAY-FACTS.md` §Real orders, `PLAN.md` T23 §6).
    public static func fromBrokerCandidate(_ candidate: RawSymbolSearchCandidate) -> SymbolSearchMatch? {
        let normalizedSecType = candidate.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalizedSecType == "STK" else {
            return nil
        }
        let normalizedCurrency = candidate.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalizedCurrency == "USD" else {
            return nil
        }
        let normalizedPrimary = candidate.primaryExchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedPrimary.isEmpty, normalizedPrimary != delistedPrimaryExchange else {
            return nil
        }
        guard let contract = try? Contract.fromIB(
            conId: candidate.conId,
            symbol: candidate.symbol,
            secType: "STK",
            stockType: candidate.stockType,
            name: candidate.name,
            currency: "USD",
            exchange: "SMART",
            primaryExchange: normalizedPrimary
        ) else {
            return nil
        }
        let hasOpt: Bool?
        if candidate.derivativeSecTypes.isEmpty {
            hasOpt = nil
        } else {
            hasOpt = candidate.derivativeSecTypes.contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "OPT"
            }
        }
        return SymbolSearchMatch(
            contract: contract,
            name: candidate.name,
            primaryExchange: normalizedPrimary,
            hasOptions: hasOpt
        )
    }

    /// True when an existing `SymbolSearchMatch` satisfies the broker `STK` + `USD` + `primaryExchange != "VALUE"` rule (excluding broker-supplied indices).
    public static func isAllowedBrokerEquityMatch(_ match: SymbolSearchMatch) -> Bool {
        guard match.contract.kind == .stock || match.contract.kind == .etf else {
            return false
        }
        guard match.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "USD" else {
            return false
        }
        let primary = match.primaryExchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return !primary.isEmpty && primary != delistedPrimaryExchange
    }

    /// Ranks `symbol` and `name` against an uppercased normalized search query (`0` exact symbol .. `4` substring, `nil` when unmatched).
    public static func matchRank(symbol: String, name: String, normalizedUpperQuery u: String) -> Int? {
        guard !u.isEmpty else { return nil }
        let upperSym = symbol.uppercased()
        let upperName = name.uppercased()
        // A name is compared word by word, so that "20-Year" finds "20+ Year" and "Chase & Co" finds "Chase & Co.".
        func words(_ text: String) -> String {
            text.split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
        }
        let nameWords = words(upperName)
        let queryWords = words(u)
        if upperSym == u {
            return 0
        }
        if upperSym.hasPrefix(u) {
            return 1
        }
        if upperName.hasPrefix(u) || (!queryWords.isEmpty && nameWords.hasPrefix(queryWords)) {
            return 2
        }
        if !queryWords.isEmpty && nameWords.contains(" " + queryWords) {
            return 3
        }
        if u.count > 2 && upperName.contains(u) {
            return 4
        }
        return nil
    }

    /// Matches `rawQuery` strictly against Keel's own built-in index list (`SPX`, `NDX`, `RUT`, `VIX`).
    public static func matchingBuiltInIndices(query rawQuery: String) -> [SymbolSearchMatch] {
        let u = normalizeQuery(rawQuery).uppercased()
        guard !u.isEmpty else { return [] }
        var ranked: [(rank: Int, order: Int, match: SymbolSearchMatch)] = []
        for (idx, item) in builtInIndexMatches.enumerated() {
            if let r = matchRank(symbol: item.symbol, name: item.name, normalizedUpperQuery: u) {
                ranked.append((r, idx, item))
            }
        }
        ranked.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.order < rhs.order
        }
        return ranked.map(\.match)
    }

    /// Filters raw broker `reqMatchingSymbols` candidates (`STK` in `USD` with `primaryExchange != "VALUE"`) and merges matching indexes strictly from Keel's own list (`PLAN.md` T23 §6).
    public static func resolve(
        query rawQuery: String,
        brokerCandidates: [RawSymbolSearchCandidate],
        limit: Int = 8
    ) -> [SymbolSearchMatch] {
        let u = normalizeQuery(rawQuery).uppercased()
        guard !u.isEmpty, limit > 0 else { return [] }

        var seenIds: Set<String> = []
        var ranked: [(rank: Int, order: Int, match: SymbolSearchMatch)] = []
        var orderCounter = 0

        for candidate in brokerCandidates {
            guard let match = fromBrokerCandidate(candidate),
                  seenIds.insert(match.id).inserted else {
                continue
            }
            let r = matchRank(symbol: match.symbol, name: match.name, normalizedUpperQuery: u) ?? 5
            ranked.append((r, orderCounter, match))
            orderCounter += 1
        }

        for indexMatch in builtInIndexMatches {
            guard let r = matchRank(symbol: indexMatch.symbol, name: indexMatch.name, normalizedUpperQuery: u),
                  seenIds.insert(indexMatch.id).inserted else {
                continue
            }
            ranked.append((r, orderCounter, indexMatch))
            orderCounter += 1
        }

        ranked.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.order < rhs.order
        }
        return Array(ranked.prefix(limit)).map(\.match)
    }
}

/// Full contract details, hours schedule, tick-increment rule, fundamental/quote facts, and trading ineligibility reasons (`reqContractDetails` + `reqMarketRule`, `KD.SY`).
public struct ContractMetadata: Sendable, Hashable, Codable {
    public internal(set) var contract: Contract
    public let timeZoneId: String
    public let tradingHours: String?
    public let liquidHours: String?
    public let schedule: SessionSchedule
    public let priceIncrementRule: PriceIncrementRule
    public let supportedOrderTypes: [String]
    public let validExchanges: [String]
    public let ineligibilityReasons: [String]
    public let beta: Double?
    public let averageVolume: Int?
    public let week52High: Double?
    public let week52Low: Double?
    public let optionImpliedVolatility: Double?
    public let historicalVolatility: Double?
    public let strikeStep: Double?
    public let shortableShares: Int?
    public let shortableLevel: Double?
    public let borrowFeeRate: Double?
    public internal(set) var dividend: DividendInfo?
    public internal(set) var earnings: EarningsEstimate?
    public let feedKind: MarketDataFeedKind
    public let isCoreUniverseSymbol: Bool
    /// What IBKR said of the dividends; missing when it has said nothing (`A92`).
    public internal(set) var dividendReport: DividendReport?
    /// The search for the next earnings; missing when nobody has searched.
    public internal(set) var earningsSearch: EarningsSearch?
    /// The borrow fee was not asked for or not answered: that is no answer for the day.
    public var isBorrowFeeOpen: Bool?
    /// The hours are those of the contract details alone: IBKR has not sent its calendar yet, and it is asked for again (A118).
    public var areHoursOpen: Bool?

    /// Something in the facts still waits for an answer.
    public var isAnswerOpen: Bool { isBorrowFeeOpen == true || areHoursOpen == true }

    public init(
        contract: Contract,
        timeZoneId: String = "America/New_York",
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        schedule: SessionSchedule? = nil,
        priceIncrementRule: PriceIncrementRule,
        supportedOrderTypes: [String] = [],
        validExchanges: [String] = ["SMART"],
        ineligibilityReasons: [String] = [],
        beta: Double? = nil,
        averageVolume: Int? = nil,
        week52High: Double? = nil,
        week52Low: Double? = nil,
        optionImpliedVolatility: Double? = nil,
        historicalVolatility: Double? = nil,
        strikeStep: Double? = nil,
        shortableShares: Int? = nil,
        shortableLevel: Double? = nil,
        borrowFeeRate: Double? = nil,
        dividend: DividendInfo? = nil,
        earnings: EarningsEstimate? = nil,
        feedKind: MarketDataFeedKind = .live,
        isCoreUniverseSymbol: Bool = false
    ) {
        self.contract = contract
        self.timeZoneId = timeZoneId
        self.tradingHours = tradingHours ?? contract.tradingHours
        self.liquidHours = liquidHours ?? contract.liquidHours
        self.schedule = schedule ?? contract.sessionSchedule(timeZoneId: timeZoneId)
        self.priceIncrementRule = priceIncrementRule
        self.supportedOrderTypes = supportedOrderTypes.isEmpty ? contract.supportedOrderTypes : supportedOrderTypes
        self.validExchanges = validExchanges
        self.ineligibilityReasons = ineligibilityReasons
        self.beta = beta
        self.averageVolume = averageVolume
        self.week52High = week52High
        self.week52Low = week52Low
        self.optionImpliedVolatility = optionImpliedVolatility
        self.historicalVolatility = historicalVolatility
        self.strikeStep = strikeStep
        self.shortableShares = shortableShares
        self.shortableLevel = shortableLevel
        self.borrowFeeRate = borrowFeeRate
        self.dividend = dividend ?? contract.dividend
        self.earnings = earnings ?? contract.earnings
        self.feedKind = feedKind
        self.isCoreUniverseSymbol = isCoreUniverseSymbol
    }
}

// MARK: - Order Placement, Modification, and Option Exercise Requests

/// Protective stop and profit-taker child orders attached to an entry `BrokerOrderRequest`.
public struct BrokerBracketAttachment: Sendable, Hashable, Codable {
    public let stopPrice: Double?
    public let stopLimitPrice: Double?
    public let stopOrderType: String
    public let targetPrice: Double?
    public let tif: TimeInForce

    public init(
        stopPrice: Double? = nil,
        stopLimitPrice: Double? = nil,
        stopOrderType: String = "STP LMT",
        targetPrice: Double? = nil,
        tif: TimeInForce = .gtc
    ) {
        self.stopPrice = stopPrice
        self.stopLimitPrice = stopLimitPrice
        self.stopOrderType = stopOrderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.targetPrice = targetPrice
        self.tif = tif
    }
}

/// Complete order preview or placement request supporting all 18 stock/ETF types, 10 option types, `BAG` combos, parent/OCA brackets, and conditions.
public struct BrokerOrderRequest: Sendable, Hashable, Codable {
    public let accountId: AccountNumber
    public let clientId: Int
    public let contract: Contract
    public let comboLegs: [ComboOrderLeg]
    public let nonGuaranteedCombo: Bool
    public let side: OrderSide
    public let orderType: String
    public let quantity: Int
    public let limitPrice: Double?
    public let auxPrice: Double?
    public let trailingPercent: Double?
    public let trailStopPrice: Double?
    public let limitPriceOffset: Double?
    public let percentOffset: Double?
    public let tif: TimeInForce
    public let goodTillDate: String?
    public let goodAfterTime: String?
    public let tradingHours: TradingHoursChoice
    public let displaySize: Int?
    public let allOrNone: Bool
    public let algoStrategy: String?
    public let adaptivePriority: AdaptivePriority?
    public let conditions: [OrderConditionSpec]
    public let conditionsCancelOrder: Bool
    public let conditionsIgnoreRth: Bool
    public let adjustableStop: OneTimeStopAdjustment?
    public let bracket: BrokerBracketAttachment?
    public let ocaGroup: String?
    public let orderRef: String?
    public let closesPosition: Bool
    public let cancelsWorkingOrderIds: [String]
    /// Ticked in the review: IBKR's list of open orders has not come, and the closing order goes without it (`A116`).
    public var acceptsUnknownOrders: Bool?

    public init(
        accountId: AccountNumber,
        clientId: Int = 0,
        contract: Contract,
        comboLegs: [ComboOrderLeg] = [],
        nonGuaranteedCombo: Bool = false,
        side: OrderSide,
        orderType: String,
        quantity: Int,
        limitPrice: Double? = nil,
        auxPrice: Double? = nil,
        trailingPercent: Double? = nil,
        trailStopPrice: Double? = nil,
        limitPriceOffset: Double? = nil,
        percentOffset: Double? = nil,
        tif: TimeInForce = .day,
        goodTillDate: String? = nil,
        goodAfterTime: String? = nil,
        tradingHours: TradingHoursChoice = .regular,
        displaySize: Int? = nil,
        allOrNone: Bool = false,
        algoStrategy: String? = nil,
        adaptivePriority: AdaptivePriority? = nil,
        conditions: [OrderConditionSpec] = [],
        conditionsCancelOrder: Bool = false,
        conditionsIgnoreRth: Bool = false,
        adjustableStop: OneTimeStopAdjustment? = nil,
        bracket: BrokerBracketAttachment? = nil,
        ocaGroup: String? = nil,
        orderRef: String? = nil,
        closesPosition: Bool = false,
        cancelsWorkingOrderIds: [String] = []
    ) {
        self.accountId = accountId
        self.clientId = clientId
        self.contract = contract
        self.comboLegs = comboLegs
        self.nonGuaranteedCombo = nonGuaranteedCombo
        self.side = side
        self.orderType = OrderMenuEntryId.canonicalAPIOrderType(orderType)
        self.quantity = quantity
        self.limitPrice = limitPrice
        self.auxPrice = auxPrice
        self.trailingPercent = trailingPercent
        self.trailStopPrice = trailStopPrice
        self.limitPriceOffset = limitPriceOffset
        self.percentOffset = percentOffset
        self.tif = tif
        self.goodTillDate = goodTillDate
        self.goodAfterTime = goodAfterTime
        self.tradingHours = tradingHours
        self.displaySize = displaySize
        self.allOrNone = allOrNone
        self.algoStrategy = algoStrategy
        self.adaptivePriority = adaptivePriority
        self.conditions = conditions
        self.conditionsCancelOrder = conditionsCancelOrder
        self.conditionsIgnoreRth = conditionsIgnoreRth
        self.adjustableStop = adjustableStop
        self.bracket = bracket
        self.ocaGroup = ocaGroup
        self.orderRef = orderRef
        self.closesPosition = closesPosition
        self.cancelsWorkingOrderIds = cancelsWorkingOrderIds
    }

    /// Maps an `OrderDraft` (and its computed share/contract `resolvedQuantity`) into a wire-ready `BrokerOrderRequest`.
    ///
    /// Without a `resolvedQuantity` the size is computed from the draft the way `OrderDraft.toOrder` does it; `quote` and `rule`
    /// are needed only when the reference price of a dollar or risk size is not in the draft itself (a market order).
    public init(
        draft: OrderDraft,
        resolvedQuantity: Int? = nil,
        accountId: AccountNumber,
        clientId: Int = 0,
        bracketStopType: String = "STP LMT",
        cancelsWorkingOrderIds: [String] = [],
        quote: Quote? = nil,
        rule: PriceIncrementRule? = nil
    ) {
        let normalizedType = OrderMenuEntryId.canonicalAPIOrderType(draft.orderType)
        let levels = TicketCalculator.levels(for: draft, quote: quote, rule: rule)
        let isTrailing = ["TRAIL", "TRAIL LIMIT", "TRAIL MIT"].contains(normalizedType)
        let resolvedLimit: Double?
        let resolvedAux: Double?
        let resolvedTrailingPct: Double?
        let resolvedPercentOffset: Double?

        switch normalizedType {
        case "LMT", "LOC":
            resolvedLimit = draft.limitPrice
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "STP":
            resolvedLimit = nil
            resolvedAux = draft.stopPrice ?? draft.limitPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "STP LMT":
            resolvedLimit = draft.limitPrice
            resolvedAux = draft.stopPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "MIT":
            resolvedLimit = nil
            resolvedAux = draft.triggerPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "LIT":
            resolvedLimit = draft.limitPrice
            resolvedAux = draft.triggerPrice
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "MIDPRICE":
            resolvedLimit = draft.priceCap
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "REL":
            resolvedLimit = draft.priceCap
            if draft.offsetMode == .percent {
                resolvedAux = nil
                resolvedPercentOffset = draft.offsetValue
            } else {
                resolvedAux = draft.offsetValue
                resolvedPercentOffset = nil
            }
            resolvedTrailingPct = nil
        case "SNAP MID", "SNAP MKT":
            resolvedLimit = nil
            resolvedAux = draft.offsetValue ?? 0.0
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            resolvedLimit = nil
            if let trailing = draft.trailing {
                if trailing.mode == .percent {
                    resolvedAux = nil
                    resolvedTrailingPct = trailing.value
                } else {
                    resolvedAux = trailing.value
                    resolvedTrailingPct = nil
                }
            } else {
                resolvedAux = nil
                resolvedTrailingPct = nil
            }
            resolvedPercentOffset = nil
        default:
            resolvedLimit = nil
            resolvedAux = nil
            resolvedTrailingPct = nil
            resolvedPercentOffset = nil
        }

        let bracketAttachment: BrokerBracketAttachment?
        if draft.hasBracket, draft.bracketStopPrice != nil || draft.bracketTargetPrice != nil {
            bracketAttachment = BrokerBracketAttachment(
                stopPrice: draft.bracketStopPrice,
                stopLimitPrice: bracketStopType.uppercased() == "STP LMT" ? draft.bracketStopPrice : nil,
                stopOrderType: bracketStopType,
                targetPrice: draft.bracketTargetPrice,
                tif: .gtc
            )
        } else {
            bracketAttachment = nil
        }

        let allConditions: [OrderConditionSpec]
        let cancelFlag: Bool
        if let cancelCondition = draft.cancelCondition {
            allConditions = [cancelCondition]
            cancelFlag = true
        } else {
            allConditions = draft.conditions
            cancelFlag = false
        }

        self.init(
            accountId: accountId,
            clientId: clientId,
            contract: (try? draft.routedContract()) ?? draft.contract,
            comboLegs: draft.comboLegs,
            nonGuaranteedCombo: draft.nonGuaranteed,
            side: draft.side,
            orderType: normalizedType,
            quantity: resolvedQuantity ?? draft.resolvedUnitCount(levels: levels),
            limitPrice: resolvedLimit,
            auxPrice: resolvedAux,
            trailingPercent: resolvedTrailingPct,
            trailStopPrice: isTrailing ? draft.initialStop : nil,
            limitPriceOffset: normalizedType == "TRAIL LIMIT" ? draft.limitOffset : nil,
            percentOffset: resolvedPercentOffset,
            tif: draft.tif,
            goodTillDate: draft.tif == .gtd ? draft.goodTillDate : nil,
            goodAfterTime: draft.goodAfterTime,
            tradingHours: draft.tradingHours,
            displaySize: draft.displaySize,
            algoStrategy: draft.algoStrategy,
            adaptivePriority: draft.algoStrategy == "Adaptive" ? (draft.adaptivePriority ?? .normal) : nil,
            conditions: allConditions,
            conditionsCancelOrder: cancelFlag,
            conditionsIgnoreRth: draft.tradingHours != .regular,
            adjustableStop: draft.adjustableStop?.complete == nil ? nil : draft.adjustableStop,
            bracket: bracketAttachment,
            orderRef: draft.note,
            closesPosition: draft.isClosingPosition,
            cancelsWorkingOrderIds: cancelsWorkingOrderIds
        )
    }
}

/// Patch applied to an existing working order via `KeelBroker.modifyOrder` (`ORDER-WINDOW-TYPES.md` `MODK`).
public struct BrokerOrderPatch: Sendable, Hashable, Codable {
    public var quantity: Int?
    public var limitPrice: Double?
    public var stopPrice: Double?
    public var triggerPrice: Double?
    public var trailing: TrailingDistance?
    public var initialStop: Double?
    public var limitPriceOffset: Double?
    public var offsetValue: Double?
    public var offsetMode: OrderOffsetMode?
    public var priceCap: Double?
    /// Takes the price cap of a MidPrice or Relative order away. `priceCap` cannot say it: nil there means that the cap stays.
    public var removesPriceCap = false
    public var tif: TimeInForce?
    public var goodTillDate: String?
    public var tradingHours: TradingHoursChoice?
    public var displaySize: Int?
    public var adjustableStop: OneTimeStopAdjustment?

    public init(
        quantity: Int? = nil,
        limitPrice: Double? = nil,
        stopPrice: Double? = nil,
        triggerPrice: Double? = nil,
        trailing: TrailingDistance? = nil,
        initialStop: Double? = nil,
        limitPriceOffset: Double? = nil,
        offsetValue: Double? = nil,
        offsetMode: OrderOffsetMode? = nil,
        priceCap: Double? = nil,
        removesPriceCap: Bool = false,
        tif: TimeInForce? = nil,
        goodTillDate: String? = nil,
        tradingHours: TradingHoursChoice? = nil,
        displaySize: Int? = nil,
        adjustableStop: OneTimeStopAdjustment? = nil
    ) {
        self.removesPriceCap = removesPriceCap
        self.quantity = quantity
        self.limitPrice = limitPrice
        self.stopPrice = stopPrice
        self.triggerPrice = triggerPrice
        self.trailing = trailing
        self.initialStop = initialStop
        self.limitPriceOffset = limitPriceOffset
        self.offsetValue = offsetValue
        self.offsetMode = offsetMode
        self.priceCap = priceCap
        self.tif = tif
        self.goodTillDate = goodTillDate
        self.tradingHours = tradingHours
        self.displaySize = displaySize
        self.adjustableStop = adjustableStop
    }

    public var isEmpty: Bool {
        quantity == nil
            && limitPrice == nil
            && stopPrice == nil
            && triggerPrice == nil
            && trailing == nil
            && initialStop == nil
            && limitPriceOffset == nil
            && offsetValue == nil
            && offsetMode == nil
            && priceCap == nil
            && !removesPriceCap
            && tif == nil
            && goodTillDate == nil
            && tradingHours == nil
            && displaySize == nil
            && adjustableStop == nil
    }
}

/// Exercise or do-not-exercise (`lapse`) instruction for an option position (`IB-INTERFACES.md` §2.6, `exerciseOptions`).
public enum OptionExerciseAction: String, Sendable, Hashable, Codable, CaseIterable {
    case exercise
    case lapse

    /// IB wire `exerciseAction` integer (`1` = exercise, `2` = lapse).
    public var ibActionCode: Int {
        switch self {
        case .exercise: return 1
        case .lapse: return 2
        }
    }
}

/// Request sent to `KeelBroker.exerciseOption` (`FEATURE-SPEC.md` §6, `IB-INTERFACES.md` §2.6).
public struct OptionExerciseRequest: Sendable, Hashable, Codable {
    public let accountId: AccountNumber
    public let contract: Contract
    public let action: OptionExerciseAction
    public let quantity: Int
    public let overrideAutomaticAction: Bool
    /// As in `BrokerOrderRequest`.
    public var acceptsUnknownOrders: Bool?

    public init(
        accountId: AccountNumber,
        contract: Contract,
        action: OptionExerciseAction = .exercise,
        quantity: Int,
        overrideAutomaticAction: Bool = true
    ) {
        self.accountId = accountId
        self.contract = contract
        self.action = action
        self.quantity = quantity
        self.overrideAutomaticAction = overrideAutomaticAction
    }
}

// MARK: - Internal Ready-Made Label Raw-Value Parser

/// Parses Eastern time-of-day minutes, Unix timestamps, and US month/day/year labels so raw values stay paired with ready-made English strings (`T21` §5).
internal enum KeelLabelRawParser {
    private static let monthLookup: [String: Int] = [
        "JAN": 1, "JANUARY": 1,
        "FEB": 2, "FEBRUARY": 2,
        "MAR": 3, "MARCH": 3,
        "APR": 4, "APRIL": 4,
        "MAY": 5,
        "JUN": 6, "JUNE": 6,
        "JUL": 7, "JULY": 7,
        "AUG": 8, "AUGUST": 8,
        "SEP": 9, "SEPT": 9, "SEPTEMBER": 9,
        "OCT": 10, "OCTOBER": 10,
        "NOV": 11, "NOVEMBER": 11,
        "DEC": 12, "DECEMBER": 12
    ]

    private static let weekdayNames: Set<String> = [
        "SUN", "SUNDAY", "MON", "MONDAY", "TUE", "TUESDAY", "WED", "WEDNESDAY", "THU", "THURSDAY", "FRI", "FRIDAY", "SAT", "SATURDAY"
    ]

    /// What may stand around a time in a sentence: `"(4:00 PM)"`, `"as of 13:50,"`.
    private static let surroundingPunctuation = CharacterSet(charactersIn: "()[].,;")

    /// Extracts an Eastern wall-clock minute (`0...1439`) from strings like `"1:50 PM"`, `"(8 PM)"`, `"Last trade 4:00 PM ET"`, `"16:00"`, `"15:00:00 US/Central"`, or a 10-digit Unix epoch.
    static func parseMinuteET(in raw: String) -> Int? {
        return parseTimeToken(raw)?.minuteET
    }

    /// Parses an IB or display time token into its Eastern `minuteET` and, when `raw` is a Unix epoch or names its day (`20261222 15:00:00 US/Central`), its `Date`.
    static func parseTimeToken(_ raw: String) -> (minuteET: Int, timestamp: Date?, formattedLabel: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. 10-digit Unix epoch seconds (e.g. IB `LookAheadNextChange`).
        if trimmed.count >= 9,
           trimmed.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
           let epoch = TimeInterval(trimmed),
           epoch > 1_000_000_000 {
            let date = Date(timeIntervalSince1970: epoch)
            let wall = EasternWallTime(date: date)
            return (wall.minuteOfDay, date, KeelFormat.timeOfDay(minute: wall.minuteOfDay))
        }

        // 2. Scan whitespace tokens for `H:MM`, `HH:MM(:SS)`, or a whole hour with `AM` / `PM`.
        let tokens = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: surroundingPunctuation) }
            .filter { !$0.isEmpty }
        for (idx, token) in tokens.enumerated() {
            var timePart = token
            var meridiem: String?
            var following = idx + 1
            let upperToken = token.uppercased()
            if upperToken.hasSuffix("AM") || upperToken.hasSuffix("PM") {
                meridiem = String(upperToken.suffix(2))
                timePart = String(token.dropLast(2))
            } else if following < tokens.count, ["AM", "PM"].contains(tokens[following].uppercased()) {
                meridiem = tokens[following].uppercased()
                following += 1
            }

            let parts = timePart.split(separator: ":").map { Int($0) }
            guard (1...3).contains(parts.count), parts.count > 1 || meridiem != nil,
                  let rawHour = parts[0],
                  let minute = parts.count > 1 ? parts[1] : 0,
                  let second = parts.count > 2 ? parts[2] : 0,
                  (0...59).contains(minute),
                  (0...59).contains(second) else {
                continue
            }

            let hour24: Int
            if let meridiem {
                guard (1...12).contains(rawHour) else { continue }
                if meridiem == "AM" {
                    hour24 = (rawHour == 12) ? 0 : rawHour
                } else {
                    hour24 = (rawHour == 12) ? 12 : (rawHour + 12)
                }
            } else {
                guard (0...23).contains(rawHour) else { continue }
                hour24 = rawHour
            }

            let minuteOfDay = hour24 * 60 + minute
            let day = idx > 0 ? parseTradeDate(from: tokens[idx - 1]) : nil
            guard following < tokens.count,
                  let zone = try? HoursParser.resolveTimeZone(tokens[following]),
                  zone.identifier != TradeDate.easternTimeZone.identifier else {
                return (
                    minuteOfDay,
                    day?.easternDate(minuteOfDay: minuteOfDay, second: second),
                    KeelFormat.timeOfDay(minute: minuteOfDay)
                )
            }
            // Without its day a time can be converted only from a zone that changes its clock together with New York;
            // the distance is then the same on every day of the year.
            guard day != nil || changesClockWithNewYork(zone),
                  let wall = try? HoursParser.convertSourceWallTimeToEastern(
                      EasternWallTime(calendarDate: day ?? TradeDate(year: 2026, month: 1, day: 15), minuteOfDay: minuteOfDay),
                      rawToken: trimmed,
                      sourceTimeZone: zone
                  ) else {
                return nil
            }
            return (
                wall.minuteOfDay,
                day == nil ? nil : wall.toDate().addingTimeInterval(TimeInterval(second)),
                KeelFormat.timeOfDay(minute: wall.minuteOfDay)
            )
        }

        return nil
    }

    private static func changesClockWithNewYork(_ zone: TimeZone) -> Bool {
        func distance(_ month: Int) -> Int {
            let date = TradeDate(year: 2026, month: month, day: 15).easternDate(hour: 12, minute: 0)
            return zone.secondsFromGMT(for: date) - TradeDate.easternTimeZone.secondsFromGMT(for: date)
        }
        return distance(1) == distance(7)
    }

    /// Parses `"20261218"`, `"2026-12-18"`, `"Dec 18 2026"`, `"Mar 10, 2027"`, or (when `referenceDate` is given) `"Dec 18"` into a `TradeDate`; the day of the week may stand before it.
    static func parseTradeDate(from raw: String, referenceDate: TradeDate? = nil) -> TradeDate? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.count == 8, let ymd = TradeDate(yyyymmdd: trimmed) {
            return ymd
        }

        let dashParts = trimmed.split(separator: "-")
        if dashParts.count == 3,
           let y = Int(dashParts[0]),
           let m = Int(dashParts[1]),
           let d = Int(dashParts[2]),
           (1990...2100).contains(y),
           (1...12).contains(m),
           (1...31).contains(d) {
            let candidate = TradeDate(year: y, month: m, day: d)
            if candidate.year == y && candidate.month == m && candidate.day == d {
                return candidate
            }
        }

        var cleanedTokens = trimmed
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        if let first = cleanedTokens.first, weekdayNames.contains(first.uppercased()) {
            cleanedTokens.removeFirst()
        }
        guard cleanedTokens.count == 2 || cleanedTokens.count == 3 else {
            return nil
        }
        guard let month = monthLookup[cleanedTokens[0].uppercased()],
              let day = Int(cleanedTokens[1]),
              (1...31).contains(day) else {
            return nil
        }

        let year: Int
        if cleanedTokens.count == 3 {
            guard let explicitYear = Int(cleanedTokens[2]), (1990...2100).contains(explicitYear) else {
                return nil
            }
            year = explicitYear
        } else if let ref = referenceDate {
            let sameYear = TradeDate(year: ref.year, month: month, day: day)
            year = (sameYear < ref.addingCalendarDays(-30)) ? (ref.year + 1) : ref.year
        } else {
            return nil
        }

        let built = TradeDate(year: year, month: month, day: day)
        guard built.year == year && built.month == month && built.day == day else {
            return nil
        }
        return built
    }
}
