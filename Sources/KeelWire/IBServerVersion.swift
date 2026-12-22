import Foundation

/// Interactive Brokers TWS / IB Gateway wire protocol server version (`176..228`, plus `v100` framing floor).
///
/// Modeled as a `RawRepresentable` value type rather than a closed `enum` so intermediate or newer server versions
/// reported by a Gateway banner compare naturally (`sv >= .protobuf`, `sv >= .earlySession`) without failing decode.
public struct IBServerVersion:
    RawRepresentable,
    Sendable,
    Hashable,
    Comparable,
    Codable,
    CustomStringConvertible,
    ExpressibleByIntegerLiteral
{
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(integerLiteral value: Int) {
        self.rawValue = value
    }

    public static func < (lhs: IBServerVersion, rhs: IBServerVersion) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String {
        "sv\(rawValue)"
    }

    // MARK: - Envelope & Known Server Versions (176..228)

    /// Minimum `v100+` framing protocol version (`"API\0"` + 4-byte big-endian length prefixes).
    public static let v100Envelope = IBServerVersion(100)

    /// Known classic floor (`176`).
    public static let bondIssuerId = IBServerVersion(176)
    public static let faProfileDesupport = IBServerVersion(177)
    /// `Execution.pendingPriceRevision` (API 10.25).
    public static let pendingPriceRevision = IBServerVersion(178)
    public static let fundDataFields = IBServerVersion(179)
    public static let manualOrderTimeExerciseOptions = IBServerVersion(180)
    public static let openOrderADStrategy = IBServerVersion(181)
    /// `Contract.lastTradeDate`.
    public static let lastTradeDate = IBServerVersion(182)
    public static let customerAccount = IBServerVersion(183)
    public static let professionalCustomer = IBServerVersion(184)
    public static let bondAccruedInterest = IBServerVersion(185)
    /// `ContractDetails.ineligibilityReasonList` (API 10.30).
    public static let ineligibilityReasons = IBServerVersion(186)
    public static let rfqFields = IBServerVersion(187)
    public static let bondTradingHours = IBServerVersion(188)
    public static let includeOvernight = IBServerVersion(189)
    public static let undoRfqFields = IBServerVersion(190)
    /// 64-bit `permId` (API 10.32).
    public static let permIdAsLong = IBServerVersion(191)
    public static let cmeTaggingFields = IBServerVersion(192)
    public static let cmeTaggingFieldsInOpenOrder = IBServerVersion(193)
    /// `errorTime` timestamp on error messages (API 10.33).
    public static let errorTime = IBServerVersion(194)
    /// Full what-if `OrderState`: before/change/after, OutsideRTH margins, commission min/max, `rejectReason`, `suggestedSize` (API 10.33).
    public static let fullOrderPreviewFields = IBServerVersion(195)
    /// `historicalDataEnd` carrying start and end strings.
    public static let historicalDataEnd = IBServerVersion(196)
    /// `reqCurrentTimeInMillis` (API 10.34.01).
    public static let currentTimeInMillis = IBServerVersion(197)
    /// `submitter` field on orders and executions (API 10.34.01).
    public static let submitter = IBServerVersion(198)
    public static let imbalanceOnly = IBServerVersion(199)
    /// `ExecutionFilter.lastNDays` and `specificDates`.
    public static let parametrizedDaysOfExecutions = IBServerVersion(200)

    /// Binary 4-byte `rawMsgId` header + `+200` Protobuf offset (`REQ_EXECUTIONS` first, API 10.35.01).
    public static let protobuf = IBServerVersion(201)
    public static let zeroStrike = IBServerVersion(202)
    /// Protobuf `PLACE_ORDER`, `CANCEL_ORDER`, `REQ_GLOBAL_CANCEL`.
    public static let protobufPlaceOrder = IBServerVersion(203)
    /// Protobuf `REQ_ALL_OPEN_ORDERS`, `REQ_AUTO_OPEN_ORDERS`, `REQ_OPEN_ORDERS`, `REQ_COMPLETED_ORDERS`.
    public static let protobufCompletedOrder = IBServerVersion(204)
    /// Protobuf `REQ_CONTRACT_DATA`.
    public static let protobufContractData = IBServerVersion(205)
    /// Protobuf `REQ_MKT_DATA`, `CANCEL_MKT_DATA`, `REQ_MKT_DEPTH`, `CANCEL_MKT_DEPTH`, `REQ_MARKET_DATA_TYPE`.
    public static let protobufMarketData = IBServerVersion(206)
    /// Protobuf account and position requests.
    public static let protobufAccountsPositions = IBServerVersion(207)
    /// Protobuf historical data, real-time bars, head timestamp, histogram, historical ticks, and tick-by-tick requests.
    public static let protobufHistoricalData = IBServerVersion(208)
    /// Protobuf news bulletins, articles, providers, historical news, and WSH requests.
    public static let protobufNewsData = IBServerVersion(209)
    /// Protobuf scanner and P&L requests.
    public static let protobufScanData = IBServerVersion(210)
    /// Protobuf `EXERCISE_OPTIONS`, `REQ_CALC_IMPLIED_VOLAT`, `REQ_CALC_OPTION_PRICE`, and FA requests.
    public static let protobufRestMessages1 = IBServerVersion(211)
    /// Protobuf `REQ_SEC_DEF_OPT_PARAMS`, `REQ_MATCHING_SYMBOLS`, `REQ_SMART_COMPONENTS`, `REQ_MARKET_RULE`, `REQ_USER_INFO`, etc.
    public static let protobufRestMessages2 = IBServerVersion(212)
    /// Final batch of classic requests migrated to Protobuf (`START_API`, `REQ_IDS`, `REQ_CURRENT_TIME`, `REQ_CURRENT_TIME_IN_MILLIS`, `REQ_MKT_DEPTH_EXCHANGES`, etc.).
    public static let protobufRestMessages3 = IBServerVersion(213)

    public static let addZSuffixToUTCDateTime = IBServerVersion(214)
    /// `CancelContractData` and `CancelHistoricalTicks` Protobuf requests.
    public static let cancelContractData = IBServerVersion(215)
    /// `postOnly`, `allowPreOpen`, `ignoreOpenAuction`, `deactivate` (API 10.41).
    public static let additionalOrderParams1 = IBServerVersion(216)
    public static let additionalOrderParams2 = IBServerVersion(217)
    /// `AttachedOrders` on `PlaceOrderRequest` (API 10.42).
    public static let attachedOrders = IBServerVersion(218)
    /// `ConfigRequest` / `ConfigResponse` (API 10.43/10.44).
    public static let config = IBServerVersion(219)
    /// Market data volumes reported directly in shares.
    public static let marketDataVolumesInShares = IBServerVersion(220)
    /// `UpdateConfigRequest` / `UpdateConfigResponse` (Stable 10.50 floor for Keel, API 10.44).
    public static let updateConfig = IBServerVersion(221)
    /// Fractional last trade size (API 10.44).
    public static let fractionalLastSize = IBServerVersion(222)
    public static let hedgeMaxSize = IBServerVersion(223)
    /// Price precision fields from security definition.
    public static let usePrecisionFromSecDef = IBServerVersion(224)
    /// Odd-lot bid/ask quotes (tick 787, API 10.46).
    public static let oddLotBidAskQuotes = IBServerVersion(225)
    /// Conditional order overnight parameter (Stable 10.50).
    public static let condOrderWithOvernightParam = IBServerVersion(226)
    /// Combo implied bid/ask ticks 112/113 (API 10.53).
    public static let comboImpliedBidAsk = IBServerVersion(227)
    /// Early session (`EARLY` venue, `includeEarly`, `conditionsIncludeEarly`, API 10.53 / 10.53.01).
    public static let earlySession = IBServerVersion(228)

    // MARK: - Canonical Ranges & Floors

    /// Full audited server version range (`176...228`, `IB-INTERFACES.md` §8).
    public static let supportedRange: ClosedRange<IBServerVersion> = .bondIssuerId ... .earlySession

    /// Keel's default minimum server version (`221`, Stable Gateway floor where all requests are Protobuf and Config read/update exist).
    public static let keelMinimum: IBServerVersion = .updateConfig

    /// Highest server version known to this release (`228`).
    public static let keelMaximum: IBServerVersion = .earlySession

    /// Default client handshake range advertised in `"v221..228"` (`PLAN.md` §1.6, `IB-INTERFACES.md` §8).
    public static let defaultHandshakeRange: ClosedRange<IBServerVersion> = .keelMinimum ... .keelMaximum

    // MARK: - Capability Queries

    /// Whether `self` lies within the audited `176...228` range.
    public var isWithinSupportedRange: Bool {
        Self.supportedRange.contains(self)
    }

    /// Whether `self` meets Keel's `221...228` default handshake range.
    public var isWithinKeelDefaultRange: Bool {
        Self.defaultHandshakeRange.contains(self)
    }

    /// Post-handshake frames carry a 4-byte big-endian binary `rawMsgId` starting at `sv >= 201`.
    public var usesBinaryMessageIdHeader: Bool {
        self >= .protobuf
    }

    /// Every classic request group has migrated to Protobuf at `sv >= 213`.
    public var supportsAllProtobufRequests: Bool {
        self >= .protobufRestMessages3
    }

    public var supportsPermIdAsInt64: Bool {
        self >= .permIdAsLong
    }

    public var supportsErrorTime: Bool {
        self >= .errorTime
    }

    public var supportsFullOrderPreview: Bool {
        self >= .fullOrderPreviewFields
    }

    public var supportsCurrentTimeInMillis: Bool {
        self >= .currentTimeInMillis
    }

    public var supportsExecutionDaysFilter: Bool {
        self >= .parametrizedDaysOfExecutions
    }

    public var supportsCancelContractData: Bool {
        self >= .cancelContractData
    }

    public var supportsConfigRead: Bool {
        self >= .config
    }

    public var supportsConfigUpdate: Bool {
        self >= .updateConfig
    }

    public var supportsFractionalLastSize: Bool {
        self >= .fractionalLastSize
    }

    public var supportsEarlySession: Bool {
        self >= .earlySession
    }

    /// Minimum server version at which an outgoing request with logical `outgoingMessageId` uses Protobuf framing (`rawMsgId = id + 200`),
    /// or `nil` if the ID is unrecognized.
    public static func minimumProtobufVersion(forOutgoingMessageId outgoingMessageId: Int) -> IBServerVersion? {
        switch outgoingMessageId {
        case 7: // REQ_EXECUTIONS
            return .protobuf
        case 3, 4, 58: // PLACE_ORDER, CANCEL_ORDER, REQ_GLOBAL_CANCEL
            return .protobufPlaceOrder
        case 5, 15, 16, 99: // REQ_OPEN_ORDERS, REQ_AUTO_OPEN_ORDERS, REQ_ALL_OPEN_ORDERS, REQ_COMPLETED_ORDERS
            return .protobufCompletedOrder
        case 9: // REQ_CONTRACT_DATA
            return .protobufContractData
        case 1, 2, 10, 11, 59: // REQ_MKT_DATA, CANCEL_MKT_DATA, REQ_MKT_DEPTH, CANCEL_MKT_DEPTH, REQ_MARKET_DATA_TYPE
            return .protobufMarketData
        case 6, 17, 61, 62, 63, 64, 74, 75, 76, 77: // Account & position requests
            return .protobufAccountsPositions
        case 20, 25, 50, 51, 87, 88, 89, 90, 96, 97, 98: // Historical, real-time bars, head timestamp, histogram, ticks
            return .protobufHistoricalData
        case 12, 13, 84, 85, 86, 100, 101, 102, 103: // News & WSH requests
            return .protobufNewsData
        case 22, 23, 24, 92, 93, 94, 95: // Scanner & PnL requests
            return .protobufScanData
        case 18, 19, 21, 54, 55, 56, 57: // FA, exerciseOptions, option price / IV calculators
            return .protobufRestMessages1
        case 78, 79, 80, 81, 83, 91, 104: // SecDefOptParams, tiers, family codes, matching symbols, smart components, market rule, user info
            return .protobufRestMessages2
        case 8, 14, 49, 65, 66, 67, 68, 69, 70, 71, 82, 105: // ReqIds, log level, currentTime, display groups, StartApi, depth exchanges, currentTimeInMillis
            return .protobufRestMessages3
        case 106, 107: // CANCEL_CONTRACT_DATA, CANCEL_HISTORICAL_TICKS
            return .cancelContractData
        case 108: // REQ_CONFIG
            return .config
        case 109: // UPDATE_CONFIG
            return .updateConfig
        default:
            return nil
        }
    }

    /// Returns `true` when `self` encodes the given logical `outgoingMessageId` using Protobuf (`rawMsgId = outgoingMessageId + 200`).
    public func usesProtobuf(forOutgoingMessageId outgoingMessageId: Int) -> Bool {
        guard let threshold = Self.minimumProtobufVersion(forOutgoingMessageId: outgoingMessageId) else {
            return false
        }
        return self >= threshold
    }

    /// Formats the `v100+` handshake version token (`"v221..228"` or `"v228"`, optionally followed by `" <connectOptions>"`).
    public static func handshakeBannerString(
        minVersion: IBServerVersion = .keelMinimum,
        maxVersion: IBServerVersion = .keelMaximum,
        connectOptions: String? = nil
    ) throws -> String {
        guard minVersion >= .v100Envelope, minVersion <= maxVersion else {
            throw IBWireError.invalidHandshakeVersionRange(min: minVersion.rawValue, max: maxVersion.rawValue)
        }
        let versionPart: String
        if minVersion == maxVersion {
            versionPart = "v\(minVersion.rawValue)"
        } else {
            versionPart = "v\(minVersion.rawValue)..\(maxVersion.rawValue)"
        }
        guard let connectOptions, !connectOptions.isEmpty else {
            return versionPart
        }
        guard ClassicFieldCodec.isPrintableASCII(connectOptions) else {
            throw IBWireError.invalidClassicCharacter(field: connectOptions)
        }
        return "\(versionPart) \(connectOptions)"
    }
}
