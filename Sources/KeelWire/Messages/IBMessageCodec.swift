import Foundation

// MARK: - Numeric Wire Message IDs & Schema Errors

/// Logical IB outgoing request message IDs (before `+ 200` Protobuf wire offset).
public enum IBOutgoingMessageId: Int, Sendable, Hashable, CaseIterable {
    case reqMktData = 1
    case cancelMktData = 2
    case placeOrder = 3
    case cancelOrder = 4
    case reqOpenOrders = 5
    case reqAcctData = 6
    case reqExecutions = 7
    case reqIds = 8
    case reqContractData = 9
    case reqMktDepth = 10
    case cancelMktDepth = 11
    case reqNewsBulletins = 12
    case cancelNewsBulletins = 13
    case setServerLogLevel = 14
    case reqAutoOpenOrders = 15
    case reqAllOpenOrders = 16
    case reqManagedAccts = 17
    case reqHistoricalData = 20
    case exerciseOptions = 21
    case reqScannerSubscription = 22
    case cancelScannerSubscription = 23
    case reqScannerParameters = 24
    case cancelHistoricalData = 25
    case reqCurrentTime = 49
    case reqRealTimeBars = 50
    case cancelRealTimeBars = 51
    case reqCalcImpliedVolat = 54
    case reqCalcOptionPrice = 55
    case cancelCalcImpliedVolat = 56
    case cancelCalcOptionPrice = 57
    case reqGlobalCancel = 58
    case reqMarketDataType = 59
    case reqPositions = 61
    case reqAccountSummary = 62
    case cancelAccountSummary = 63
    case cancelPositions = 64
    case startApi = 71
    case reqPositionsMulti = 74
    case cancelPositionsMulti = 75
    case reqAccountUpdatesMulti = 76
    case cancelAccountUpdatesMulti = 77
    case reqSecDefOptParams = 78
    case reqFamilyCodes = 80
    case reqMatchingSymbols = 81
    case reqMktDepthExchanges = 82
    case reqSmartComponents = 83
    case reqNewsArticle = 84
    case reqNewsProviders = 85
    case reqHistoricalNews = 86
    case reqHeadTimestamp = 87
    case reqHistogramData = 88
    case cancelHistogramData = 89
    case cancelHeadTimestamp = 90
    case reqMarketRule = 91
    case reqPnL = 92
    case cancelPnL = 93
    case reqPnLSingle = 94
    case cancelPnLSingle = 95
    case reqHistoricalTicks = 96
    case reqTickByTickData = 97
    case cancelTickByTickData = 98
    case reqCompletedOrders = 99
    case reqUserInfo = 104
    case reqCurrentTimeInMillis = 105
    case cancelContractData = 106
    case cancelHistoricalTicks = 107
    case reqConfig = 108
    case updateConfig = 109
}

/// Logical IB incoming event message IDs (before `+ 200` Protobuf wire offset).
public enum IBIncomingMessageId: Int, Sendable, Hashable, CaseIterable {
    case tickPrice = 1
    case tickSize = 2
    case orderStatus = 3
    case errMsg = 4
    case openOrder = 5
    case acctValue = 6
    case portfolioValue = 7
    case acctUpdateTime = 8
    case nextValidId = 9
    case contractData = 10
    case executionData = 11
    case marketDepth = 12
    case marketDepthL2 = 13
    case newsBulletins = 14
    case managedAccts = 15
    case historicalData = 17
    case scannerParameters = 19
    case scannerData = 20
    case tickOptionComputation = 21
    case tickGeneric = 45
    case tickString = 46
    case currentTime = 49
    case realTimeBars = 50
    case contractDataEnd = 52
    case openOrderEnd = 53
    case acctDownloadEnd = 54
    case executionDataEnd = 55
    case tickSnapshotEnd = 57
    case marketDataType = 58
    case commissionAndFeesReport = 59
    case positionData = 61
    case positionEnd = 62
    case accountSummary = 63
    case accountSummaryEnd = 64
    case positionMulti = 71
    case positionMultiEnd = 72
    case accountUpdateMulti = 73
    case accountUpdateMultiEnd = 74
    case securityDefinitionOptionParameter = 75
    case securityDefinitionOptionParameterEnd = 76
    case familyCodes = 78
    case symbolSamples = 79
    case mktDepthExchanges = 80
    case tickReqParams = 81
    case smartComponents = 82
    case newsArticle = 83
    case tickNews = 84
    case newsProviders = 85
    case historicalNews = 86
    case historicalNewsEnd = 87
    case headTimestamp = 88
    case histogramData = 89
    case historicalDataUpdate = 90
    case rerouteMktDataReq = 91
    case rerouteMktDepthReq = 92
    case marketRule = 93
    case pnl = 94
    case pnlSingle = 95
    case historicalTicks = 96
    case historicalTicksBidAsk = 97
    case historicalTicksLast = 98
    case tickByTick = 99
    case orderBound = 100
    case completedOrder = 101
    case completedOrdersEnd = 102
    case historicalSchedule = 106
    case userInfo = 107
    case historicalDataEnd = 108
    case currentTimeInMillis = 109
    case configResponse = 110
    case updateConfigResponse = 111
}

/// Errors thrown by `IBMessageCodec` version-gate validation and schema dispatch.
public enum IBMessageSchemaError: Error, Sendable, Equatable {
    case unsupportedOutgoingMessageId(Int)
    case unsupportedIncomingMessageId(Int)
    case messageRequiresServerVersion(message: String, required: IBServerVersion, actual: IBServerVersion)
    case featureRequiresServerVersion(feature: String, required: IBServerVersion, actual: IBServerVersion)
    case protobufOnlyMessage(message: String, messageId: Int)
    case protobufOnlyFeature(feature: String)
}

extension IBServerVersion {
    /// Minimum server version at which an incoming event with logical `incomingMessageId` uses Protobuf framing (`rawMsgId = id + 200`).
    public static func minimumProtobufVersion(forIncomingMessageId incomingMessageId: Int) -> IBServerVersion? {
        switch incomingMessageId {
        case 4, 11, 55: // ERR_MSG, EXECUTION_DATA, EXECUTION_DATA_END
            return .protobuf
        case 3, 5, 53, 100: // ORDER_STATUS, OPEN_ORDER, OPEN_ORDER_END, ORDER_BOUND
            return .protobufPlaceOrder
        case 101, 102: // COMPLETED_ORDER, COMPLETED_ORDERS_END
            return .protobufCompletedOrder
        case 10, 18, 52: // CONTRACT_DATA, BOND_CONTRACT_DATA, CONTRACT_DATA_END
            return .protobufContractData
        case 1, 2, 12, 13, 21, 45, 46, 57, 58, 81: // Ticks, depth, market data type, tickReqParams
            return .protobufMarketData
        case 6, 7, 8, 15, 54, 61, 62, 63, 64, 71, 72, 73, 74: // Account & position events
            return .protobufAccountsPositions
        case 17, 50, 88, 89, 90, 96, 97, 98, 99, 106, 108: // Historical, schedule, realtime, histogram, ticks
            return .protobufHistoricalData
        case 14, 83, 84, 85, 86, 87, 104, 105: // Bulletins, news, WSH
            return .protobufNewsData
        case 19, 20, 94, 95: // Scanner & PnL
            return .protobufScanData
        case 16, 59, 91, 92, 103: // FA, commissionAndFeesReport, reroutes
            return .protobufRestMessages1
        case 75, 76, 77, 78, 79, 82, 93, 107: // SecDefOptParams, tiers, familyCodes, symbolSamples, smartComponents, marketRule, userInfo
            return .protobufRestMessages2
        case 9, 49, 65, 66, 67, 68, 80, 109: // NextValidId, currentTime, currentTimeInMillis, verify, displayGroup, mktDepthExchanges
            return .protobufRestMessages3
        case 110: // CONFIG_RESPONSE
            return .config
        case 111: // UPDATE_CONFIG_RESPONSE
            return .updateConfig
        default:
            return nil
        }
    }

    /// Returns `true` when `self` encodes the given logical `incomingMessageId` using Protobuf (`rawMsgId = incomingMessageId + 200`).
    public func usesProtobuf(forIncomingMessageId incomingMessageId: Int) -> Bool {
        guard let threshold = Self.minimumProtobufVersion(forIncomingMessageId: incomingMessageId) else {
            return false
        }
        return self >= threshold
    }
}

// MARK: - Unified Outgoing Request & Incoming Event Sum Types

/// Typed outgoing IB Gateway wire request (`PLAN.md` §1.1, `T10`).
public enum IBRequest: Sendable, Equatable, Hashable {
    // Session & Config
    case startApi(IBStartApiRequest)
    case reqIds(IBIdsRequest)
    case reqCurrentTime
    case reqCurrentTimeInMillis
    case setServerLogLevel(IBSetServerLogLevelRequest)
    case reqManagedAccts
    case reqUserInfo(IBUserInfoRequest)
    case reqConfig(IBConfigRequest)
    indirect case updateConfig(IBUpdateConfigRequest)

    // Contracts, Search, Option Chains & Market Rules
    indirect case reqContractData(IBContractDataRequest)
    case cancelContractData(IBCancelContractDataRequest)
    case reqMatchingSymbols(IBMatchingSymbolsRequest)
    case reqSecDefOptParams(IBSecDefOptParamsRequest)
    case reqMarketRule(IBMarketRuleRequest)

    // Live Quotes, Depth, Tick-by-Tick & Option Model Calculators
    case reqMarketDataType(IBMarketDataTypeRequest)
    indirect case reqMktData(IBMarketDataRequest)
    case cancelMktData(IBCancelMarketDataRequest)
    indirect case reqMktDepth(IBMarketDepthRequest)
    case cancelMktDepth(IBCancelMarketDepthRequest)
    case reqMktDepthExchanges
    case reqSmartComponents(IBSmartComponentsRequest)
    indirect case reqTickByTickData(IBTickByTickRequest)
    case cancelTickByTickData(IBCancelTickByTickRequest)
    indirect case calculateImpliedVolatility(IBCalculateImpliedVolatilityRequest)
    case cancelCalculateImpliedVolatility(IBCancelCalculateImpliedVolatilityRequest)
    indirect case calculateOptionPrice(IBCalculateOptionPriceRequest)
    case cancelCalculateOptionPrice(IBCancelCalculateOptionPriceRequest)

    // Historical Bars, Schedule, Histogram, Ticks, Scanners & News
    indirect case reqHistoricalData(IBHistoricalDataRequest)
    case cancelHistoricalData(IBCancelHistoricalDataRequest)
    indirect case reqRealTimeBars(IBRealTimeBarsRequest)
    case cancelRealTimeBars(IBCancelRealTimeBarsRequest)
    indirect case reqHeadTimestamp(IBHeadTimestampRequest)
    case cancelHeadTimestamp(IBCancelHeadTimestampRequest)
    indirect case reqHistogramData(IBHistogramDataRequest)
    case cancelHistogramData(IBCancelHistogramDataRequest)
    indirect case reqHistoricalTicks(IBHistoricalTicksRequest)
    case cancelHistoricalTicks(IBCancelHistoricalTicksRequest)
    case reqScannerParameters
    indirect case reqScannerSubscription(IBScannerSubscriptionRequest)
    case cancelScannerSubscription(IBCancelScannerSubscriptionRequest)
    case reqNewsProviders
    case reqNewsArticle(IBNewsArticleRequest)
    case reqHistoricalNews(IBHistoricalNewsRequest)
    case reqNewsBulletins(IBNewsBulletinsRequest)
    case cancelNewsBulletins

    // Orders, Executions & Option Exercise
    indirect case placeOrder(IBPlaceOrderRequest)
    case cancelOrder(IBCancelOrderRequest)
    case reqOpenOrders
    case reqAutoOpenOrders(IBAutoOpenOrdersRequest)
    case reqAllOpenOrders
    case reqCompletedOrders(IBCompletedOrdersRequest)
    case reqGlobalCancel(IBGlobalCancelRequest)
    case reqExecutions(IBExecutionRequest)
    indirect case exerciseOptions(IBExerciseOptionsRequest)

    // Account, Positions & P&L
    case reqAcctData(IBAccountDataRequest)
    case reqPositions
    case cancelPositions
    case reqPositionsMulti(IBPositionsMultiRequest)
    case cancelPositionsMulti(IBCancelPositionsMultiRequest)
    case reqAccountSummary(IBAccountSummaryRequest)
    case cancelAccountSummary(IBCancelAccountSummaryRequest)
    case reqAccountUpdatesMulti(IBAccountUpdatesMultiRequest)
    case cancelAccountUpdatesMulti(IBCancelAccountUpdatesMultiRequest)
    case reqPnL(IBPnLRequest)
    case cancelPnL(IBCancelPnLRequest)
    case reqPnLSingle(IBPnLSingleRequest)
    case cancelPnLSingle(IBCancelPnLSingleRequest)
    case reqFamilyCodes

    public var messageId: IBOutgoingMessageId {
        switch self {
        case .startApi: return .startApi
        case .reqIds: return .reqIds
        case .reqCurrentTime: return .reqCurrentTime
        case .reqCurrentTimeInMillis: return .reqCurrentTimeInMillis
        case .setServerLogLevel: return .setServerLogLevel
        case .reqManagedAccts: return .reqManagedAccts
        case .reqUserInfo: return .reqUserInfo
        case .reqConfig: return .reqConfig
        case .updateConfig: return .updateConfig
        case .reqContractData: return .reqContractData
        case .cancelContractData: return .cancelContractData
        case .reqMatchingSymbols: return .reqMatchingSymbols
        case .reqSecDefOptParams: return .reqSecDefOptParams
        case .reqMarketRule: return .reqMarketRule
        case .reqMarketDataType: return .reqMarketDataType
        case .reqMktData: return .reqMktData
        case .cancelMktData: return .cancelMktData
        case .reqMktDepth: return .reqMktDepth
        case .cancelMktDepth: return .cancelMktDepth
        case .reqMktDepthExchanges: return .reqMktDepthExchanges
        case .reqSmartComponents: return .reqSmartComponents
        case .reqTickByTickData: return .reqTickByTickData
        case .cancelTickByTickData: return .cancelTickByTickData
        case .calculateImpliedVolatility: return .reqCalcImpliedVolat
        case .cancelCalculateImpliedVolatility: return .cancelCalcImpliedVolat
        case .calculateOptionPrice: return .reqCalcOptionPrice
        case .cancelCalculateOptionPrice: return .cancelCalcOptionPrice
        case .reqHistoricalData: return .reqHistoricalData
        case .cancelHistoricalData: return .cancelHistoricalData
        case .reqRealTimeBars: return .reqRealTimeBars
        case .cancelRealTimeBars: return .cancelRealTimeBars
        case .reqHeadTimestamp: return .reqHeadTimestamp
        case .cancelHeadTimestamp: return .cancelHeadTimestamp
        case .reqHistogramData: return .reqHistogramData
        case .cancelHistogramData: return .cancelHistogramData
        case .reqHistoricalTicks: return .reqHistoricalTicks
        case .cancelHistoricalTicks: return .cancelHistoricalTicks
        case .reqScannerParameters: return .reqScannerParameters
        case .reqScannerSubscription: return .reqScannerSubscription
        case .cancelScannerSubscription: return .cancelScannerSubscription
        case .reqNewsProviders: return .reqNewsProviders
        case .reqNewsArticle: return .reqNewsArticle
        case .reqHistoricalNews: return .reqHistoricalNews
        case .reqNewsBulletins: return .reqNewsBulletins
        case .cancelNewsBulletins: return .cancelNewsBulletins
        case .placeOrder: return .placeOrder
        case .cancelOrder: return .cancelOrder
        case .reqOpenOrders: return .reqOpenOrders
        case .reqAutoOpenOrders: return .reqAutoOpenOrders
        case .reqAllOpenOrders: return .reqAllOpenOrders
        case .reqCompletedOrders: return .reqCompletedOrders
        case .reqGlobalCancel: return .reqGlobalCancel
        case .reqExecutions: return .reqExecutions
        case .exerciseOptions: return .exerciseOptions
        case .reqAcctData: return .reqAcctData
        case .reqPositions: return .reqPositions
        case .cancelPositions: return .cancelPositions
        case .reqPositionsMulti: return .reqPositionsMulti
        case .cancelPositionsMulti: return .cancelPositionsMulti
        case .reqAccountSummary: return .reqAccountSummary
        case .cancelAccountSummary: return .cancelAccountSummary
        case .reqAccountUpdatesMulti: return .reqAccountUpdatesMulti
        case .cancelAccountUpdatesMulti: return .cancelAccountUpdatesMulti
        case .reqPnL: return .reqPnL
        case .cancelPnL: return .cancelPnL
        case .reqPnLSingle: return .reqPnLSingle
        case .cancelPnLSingle: return .cancelPnLSingle
        case .reqFamilyCodes: return .reqFamilyCodes
        }
    }
}

/// Typed incoming IB Gateway wire event (`PLAN.md` §1.1, `T10`).
public enum IBEvent: Sendable, Equatable, Hashable {
    // Session, Errors & Config
    case nextValidId(IBNextValidIdEvent)
    case managedAccounts(IBManagedAccountsEvent)
    case currentTime(IBCurrentTimeEvent)
    case currentTimeInMillis(IBCurrentTimeInMillisEvent)
    case errorMessage(IBErrorMessageEvent)
    case userInfo(IBUserInfoEvent)
    indirect case configResponse(IBConfigResponseEvent)
    case updateConfigResponse(IBUpdateConfigResponseEvent)

    // Contracts, Search, Option Chains & Market Rules
    indirect case contractData(IBContractDataEvent)
    case contractDataEnd(IBContractDataEndEvent)
    case symbolSamples(IBSymbolSamplesEvent)
    case secDefOptParameter(IBSecDefOptParameterEvent)
    case secDefOptParameterEnd(IBSecDefOptParameterEndEvent)
    case marketRule(IBMarketRuleEvent)

    // Live Quotes, Depth & Tick-by-Tick
    case marketDataType(IBMarketDataTypeEvent)
    case tickPrice(IBTickPriceEvent)
    case tickSize(IBTickSizeEvent)
    case tickOptionComputation(IBTickOptionComputationEvent)
    case tickGeneric(IBTickGenericEvent)
    case tickString(IBTickStringEvent)
    case tickReqParams(IBTickReqParamsEvent)
    case tickSnapshotEnd(IBTickSnapshotEndEvent)
    case marketDepth(IBMarketDepthEvent)
    case marketDepthExchanges(IBMarketDepthExchangesEvent)
    case smartComponents(IBSmartComponentsEvent)
    case tickByTick(IBTickByTickEvent)
    case rerouteRequest(IBRerouteRequestEvent)

    // Historical Bars, Schedule, Histogram, Ticks, Scanners & News
    case historicalData(IBHistoricalDataEvent)
    case historicalDataUpdate(IBHistoricalDataUpdateEvent)
    case historicalDataEnd(IBHistoricalDataEndEvent)
    case historicalSchedule(IBHistoricalScheduleEvent)
    case realTimeBar(IBRealTimeBarEvent)
    case headTimestamp(IBHeadTimestampEvent)
    case histogramData(IBHistogramDataEvent)
    case historicalTicks(IBHistoricalTicksEvent)
    case historicalTicksBidAsk(IBHistoricalTicksBidAskEvent)
    case historicalTicksLast(IBHistoricalTicksLastEvent)
    case scannerParameters(IBScannerParametersEvent)
    case scannerData(IBScannerDataEvent)
    case newsProviders(IBNewsProvidersEvent)
    case newsArticle(IBNewsArticleEvent)
    case tickNews(IBTickNewsEvent)
    case historicalNews(IBHistoricalNewsEvent)
    case historicalNewsEnd(IBHistoricalNewsEndEvent)
    case newsBulletin(IBNewsBulletinEvent)

    // Orders, Executions & Commissions
    case orderStatus(IBOrderStatusEvent)
    indirect case openOrder(IBOpenOrderEvent)
    case openOrdersEnd
    indirect case completedOrder(IBCompletedOrderEvent)
    case completedOrdersEnd
    case orderBound(IBOrderBoundEvent)
    indirect case executionDetails(IBExecutionDetailsEvent)
    case executionDetailsEnd(IBExecutionDetailsEndEvent)
    case commissionAndFeesReport(IBCommissionAndFeesReportEvent)

    // Account, Positions & P&L
    case accountValue(IBAccountValueEvent)
    indirect case portfolioValue(IBPortfolioValueEvent)
    case accountUpdateTime(IBAccountUpdateTimeEvent)
    case accountDataEnd(IBAccountDataEndEvent)
    indirect case position(IBPositionEvent)
    case positionEnd
    indirect case positionMulti(IBPositionMultiEvent)
    case positionMultiEnd(IBPositionMultiEndEvent)
    case accountSummary(IBAccountSummaryEvent)
    case accountSummaryEnd(IBAccountSummaryEndEvent)
    case accountUpdateMulti(IBAccountUpdateMultiEvent)
    case accountUpdateMultiEnd(IBAccountUpdateMultiEndEvent)
    case pnl(IBPnLEvent)
    case pnlSingle(IBPnLSingleEvent)
    case familyCodes(IBFamilyCodesEvent)

    public var messageId: IBIncomingMessageId {
        switch self {
        case .nextValidId: return .nextValidId
        case .managedAccounts: return .managedAccts
        case .currentTime: return .currentTime
        case .currentTimeInMillis: return .currentTimeInMillis
        case .errorMessage: return .errMsg
        case .userInfo: return .userInfo
        case .configResponse: return .configResponse
        case .updateConfigResponse: return .updateConfigResponse
        case .contractData: return .contractData
        case .contractDataEnd: return .contractDataEnd
        case .symbolSamples: return .symbolSamples
        case .secDefOptParameter: return .securityDefinitionOptionParameter
        case .secDefOptParameterEnd: return .securityDefinitionOptionParameterEnd
        case .marketRule: return .marketRule
        case .marketDataType: return .marketDataType
        case .tickPrice: return .tickPrice
        case .tickSize: return .tickSize
        case .tickOptionComputation: return .tickOptionComputation
        case .tickGeneric: return .tickGeneric
        case .tickString: return .tickString
        case .tickReqParams: return .tickReqParams
        case .tickSnapshotEnd: return .tickSnapshotEnd
        case .marketDepth(let ev): return ev.isLevel2 ? .marketDepthL2 : .marketDepth
        case .marketDepthExchanges: return .mktDepthExchanges
        case .smartComponents: return .smartComponents
        case .tickByTick: return .tickByTick
        case .rerouteRequest(let ev): return ev.isDepth ? .rerouteMktDepthReq : .rerouteMktDataReq
        case .historicalData: return .historicalData
        case .historicalDataUpdate: return .historicalDataUpdate
        case .historicalDataEnd: return .historicalDataEnd
        case .historicalSchedule: return .historicalSchedule
        case .realTimeBar: return .realTimeBars
        case .headTimestamp: return .headTimestamp
        case .histogramData: return .histogramData
        case .historicalTicks: return .historicalTicks
        case .historicalTicksBidAsk: return .historicalTicksBidAsk
        case .historicalTicksLast: return .historicalTicksLast
        case .scannerParameters: return .scannerParameters
        case .scannerData: return .scannerData
        case .newsProviders: return .newsProviders
        case .newsArticle: return .newsArticle
        case .tickNews: return .tickNews
        case .historicalNews: return .historicalNews
        case .historicalNewsEnd: return .historicalNewsEnd
        case .newsBulletin: return .newsBulletins
        case .orderStatus: return .orderStatus
        case .openOrder: return .openOrder
        case .openOrdersEnd: return .openOrderEnd
        case .completedOrder: return .completedOrder
        case .completedOrdersEnd: return .completedOrdersEnd
        case .orderBound: return .orderBound
        case .executionDetails: return .executionData
        case .executionDetailsEnd: return .executionDataEnd
        case .commissionAndFeesReport: return .commissionAndFeesReport
        case .accountValue: return .acctValue
        case .portfolioValue: return .portfolioValue
        case .accountUpdateTime: return .acctUpdateTime
        case .accountDataEnd: return .acctDownloadEnd
        case .position: return .positionData
        case .positionEnd: return .positionEnd
        case .positionMulti: return .positionMulti
        case .positionMultiEnd: return .positionMultiEnd
        case .accountSummary: return .accountSummary
        case .accountSummaryEnd: return .accountSummaryEnd
        case .accountUpdateMulti: return .accountUpdateMulti
        case .accountUpdateMultiEnd: return .accountUpdateMultiEnd
        case .pnl: return .pnl
        case .pnlSingle: return .pnlSingle
        case .familyCodes: return .familyCodes
        }
    }
}

// MARK: - Stateless Bidirectional `IBMessageCodec`

/// Bidirectional encoder and decoder for all US stock, ETF, option, and index IB Gateway requests and events (`T10`).
///
/// Selects binary Protobuf (`rawMsgId = msgId + 200`, omitting unset fields) automatically at `sv >= 213`
/// (and per-message migration thresholds `sv 201..212`), while providing full Classic NUL-delimited fallback codecs
/// and enforcing `MIN_SERVER_VER_*` gates (`197`, `200`, `215`, `216`, `218`, `219`, `221`, `228`).
public enum IBMessageCodec {

    // MARK: - Request Validation & Encoding

    public static func validateRequest(
        _ request: IBRequest,
        serverVersion: IBServerVersion,
        encoding: IBWirePayloadEncoding
    ) throws {
        switch request {
        case .reqCurrentTimeInMillis:
            guard serverVersion >= .currentTimeInMillis else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "REQ_CURRENT_TIME_IN_MILLIS",
                    required: .currentTimeInMillis,
                    actual: serverVersion
                )
            }

        case .cancelContractData:
            guard serverVersion >= .cancelContractData else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "CANCEL_CONTRACT_DATA",
                    required: .cancelContractData,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_CONTRACT_DATA", messageId: 106)
            }

        case .cancelHistoricalTicks:
            guard serverVersion >= .cancelHistoricalTicksCompat else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "CANCEL_HISTORICAL_TICKS",
                    required: .cancelContractData,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_HISTORICAL_TICKS", messageId: 107)
            }

        case .reqConfig:
            guard serverVersion >= .config else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "REQ_CONFIG",
                    required: .config,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "REQ_CONFIG", messageId: 108)
            }

        case .updateConfig:
            guard serverVersion >= .updateConfig else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "UPDATE_CONFIG",
                    required: .updateConfig,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG", messageId: 109)
            }

        case .reqExecutions(let req):
            if req.filter.lastNDays != nil || !req.filter.specificDates.isEmpty {
                guard serverVersion >= .parametrizedDaysOfExecutions else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "ExecutionFilter.lastNDays/specificDates",
                        required: .parametrizedDaysOfExecutions,
                        actual: serverVersion
                    )
                }
            }

        case .placeOrder(let req):
            if req.order.includeEarly == true {
                guard serverVersion >= .earlySession else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "Order.includeEarly",
                        required: .earlySession,
                        actual: serverVersion
                    )
                }
                guard encoding == .protobuf else {
                    throw IBMessageSchemaError.protobufOnlyFeature(feature: "Order.includeEarly")
                }
            }
            if req.order.conditionsIncludeEarly == true {
                guard serverVersion >= .earlySession else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "Order.conditionsIncludeEarly",
                        required: .earlySession,
                        actual: serverVersion
                    )
                }
                guard encoding == .protobuf else {
                    throw IBMessageSchemaError.protobufOnlyFeature(feature: "Order.conditionsIncludeEarly")
                }
            }
            if req.contract.exchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "EARLY" {
                guard serverVersion >= .earlySession else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "Contract.exchange=EARLY",
                        required: .earlySession,
                        actual: serverVersion
                    )
                }
            }
            if req.attachedOrders != nil {
                guard serverVersion >= .attachedOrders else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "PlaceOrderRequest.attachedOrders",
                        required: .attachedOrders,
                        actual: serverVersion
                    )
                }
                guard encoding == .protobuf else {
                    throw IBMessageSchemaError.protobufOnlyFeature(feature: "PlaceOrderRequest.attachedOrders")
                }
            }
            if req.order.deactivate == true
                || req.order.postOnly == true
                || req.order.allowPreOpen == true
                || req.order.ignoreOpenAuction == true {
                guard serverVersion >= .additionalOrderParams1 else {
                    throw IBMessageSchemaError.featureRequiresServerVersion(
                        feature: "Order.postOnly/allowPreOpen/ignoreOpenAuction/deactivate",
                        required: .additionalOrderParams1,
                        actual: serverVersion
                    )
                }
                guard encoding == .protobuf else {
                    throw IBMessageSchemaError.protobufOnlyFeature(
                        feature: "Order.postOnly/allowPreOpen/ignoreOpenAuction/deactivate"
                    )
                }
            }

        default:
            break
        }
    }

    public static func encodeRequestBody(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        encoding: IBWirePayloadEncoding
    ) throws -> Data {
        try validateRequest(request, serverVersion: serverVersion, encoding: encoding)

        switch encoding {
        case .protobuf:
            var writer = ProtoWriter()
            switch request {
            case .startApi(let r): r.encodeProto(into: &writer)
            case .reqIds(let r): r.encodeProto(into: &writer)
            case .reqCurrentTime, .reqCurrentTimeInMillis, .reqManagedAccts, .reqMktDepthExchanges,
                 .reqScannerParameters, .reqNewsProviders, .cancelNewsBulletins,
                 .reqOpenOrders, .reqAllOpenOrders, .reqPositions, .cancelPositions, .reqFamilyCodes:
                break // Empty protobuf body (0 bytes)
            case .setServerLogLevel(let r): r.encodeProto(into: &writer)
            case .reqUserInfo(let r): r.encodeProto(into: &writer)
            case .reqConfig(let r): r.encodeProto(into: &writer)
            case .updateConfig(let r): r.encodeProto(into: &writer)
            case .reqContractData(let r): r.encodeProto(into: &writer)
            case .cancelContractData(let r): r.encodeProto(into: &writer)
            case .reqMatchingSymbols(let r): r.encodeProto(into: &writer)
            case .reqSecDefOptParams(let r): r.encodeProto(into: &writer)
            case .reqMarketRule(let r): r.encodeProto(into: &writer)
            case .reqMarketDataType(let r): r.encodeProto(into: &writer)
            case .reqMktData(let r): r.encodeProto(into: &writer)
            case .cancelMktData(let r): r.encodeProto(into: &writer)
            case .reqMktDepth(let r): r.encodeProto(into: &writer)
            case .cancelMktDepth(let r): r.encodeProto(into: &writer)
            case .reqSmartComponents(let r): r.encodeProto(into: &writer)
            case .reqTickByTickData(let r): r.encodeProto(into: &writer)
            case .cancelTickByTickData(let r): r.encodeProto(into: &writer)
            case .calculateImpliedVolatility(let r): r.encodeProto(into: &writer)
            case .cancelCalculateImpliedVolatility(let r): r.encodeProto(into: &writer)
            case .calculateOptionPrice(let r): r.encodeProto(into: &writer)
            case .cancelCalculateOptionPrice(let r): r.encodeProto(into: &writer)
            case .reqHistoricalData(let r): r.encodeProto(into: &writer)
            case .cancelHistoricalData(let r): r.encodeProto(into: &writer)
            case .reqRealTimeBars(let r): r.encodeProto(into: &writer)
            case .cancelRealTimeBars(let r): r.encodeProto(into: &writer)
            case .reqHeadTimestamp(let r): r.encodeProto(into: &writer)
            case .cancelHeadTimestamp(let r): r.encodeProto(into: &writer)
            case .reqHistogramData(let r): r.encodeProto(into: &writer)
            case .cancelHistogramData(let r): r.encodeProto(into: &writer)
            case .reqHistoricalTicks(let r): r.encodeProto(into: &writer)
            case .cancelHistoricalTicks(let r): r.encodeProto(into: &writer)
            case .reqScannerSubscription(let r): r.encodeProto(into: &writer)
            case .cancelScannerSubscription(let r): r.encodeProto(into: &writer)
            case .reqNewsArticle(let r): r.encodeProto(into: &writer)
            case .reqHistoricalNews(let r): r.encodeProto(into: &writer)
            case .reqNewsBulletins(let r): r.encodeProto(into: &writer)
            case .placeOrder(let r): r.encodeProto(into: &writer)
            case .cancelOrder(let r): r.encodeProto(into: &writer)
            case .reqAutoOpenOrders(let r): r.encodeProto(into: &writer)
            case .reqCompletedOrders(let r): r.encodeProto(into: &writer)
            case .reqGlobalCancel(let r): r.encodeProto(into: &writer)
            case .reqExecutions(let r): r.encodeProto(into: &writer)
            case .exerciseOptions(let r): r.encodeProto(into: &writer)
            case .reqAcctData(let r): r.encodeProto(into: &writer)
            case .reqPositionsMulti(let r): r.encodeProto(into: &writer)
            case .cancelPositionsMulti(let r): r.encodeProto(into: &writer)
            case .reqAccountSummary(let r): r.encodeProto(into: &writer)
            case .cancelAccountSummary(let r): r.encodeProto(into: &writer)
            case .reqAccountUpdatesMulti(let r): r.encodeProto(into: &writer)
            case .cancelAccountUpdatesMulti(let r): r.encodeProto(into: &writer)
            case .reqPnL(let r): r.encodeProto(into: &writer)
            case .cancelPnL(let r): r.encodeProto(into: &writer)
            case .reqPnLSingle(let r): r.encodeProto(into: &writer)
            case .cancelPnLSingle(let r): r.encodeProto(into: &writer)
            }
            return writer.data

        case .classic:
            var writer = ClassicFieldWriter()
            switch request {
            case .startApi(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .reqIds(let r): r.encodeClassic(into: &writer)
            case .reqCurrentTime, .reqManagedAccts, .reqScannerParameters, .cancelNewsBulletins,
                 .reqOpenOrders, .reqAllOpenOrders, .reqPositions, .cancelPositions:
                writer.writeInt(1) // VERSION = 1
            case .reqCurrentTimeInMillis, .reqMktDepthExchanges, .reqNewsProviders, .reqFamilyCodes:
                break // No version field, 0 body bytes after msgId
            case .setServerLogLevel(let r): r.encodeClassic(into: &writer)
            case .reqUserInfo(let r): r.encodeClassic(into: &writer)
            case .reqConfig:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "REQ_CONFIG", messageId: 108)
            case .updateConfig:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG", messageId: 109)
            case .reqContractData(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .cancelContractData:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_CONTRACT_DATA", messageId: 106)
            case .reqMatchingSymbols(let r): try r.encodeClassic(into: &writer)
            case .reqSecDefOptParams(let r): try r.encodeClassic(into: &writer)
            case .reqMarketRule(let r): r.encodeClassic(into: &writer)
            case .reqMarketDataType(let r): r.encodeClassic(into: &writer)
            case .reqMktData(let r): try r.encodeClassic(into: &writer)
            case .cancelMktData(let r): r.encodeClassic(into: &writer)
            case .reqMktDepth(let r): try r.encodeClassic(into: &writer)
            case .cancelMktDepth(let r): r.encodeClassic(into: &writer)
            case .reqSmartComponents(let r): try r.encodeClassic(into: &writer)
            case .reqTickByTickData(let r): try r.encodeClassic(into: &writer)
            case .cancelTickByTickData(let r): r.encodeClassic(into: &writer)
            case .calculateImpliedVolatility(let r): try r.encodeClassic(into: &writer)
            case .cancelCalculateImpliedVolatility(let r): r.encodeClassic(into: &writer)
            case .calculateOptionPrice(let r): try r.encodeClassic(into: &writer)
            case .cancelCalculateOptionPrice(let r): r.encodeClassic(into: &writer)
            case .reqHistoricalData(let r): try r.encodeClassic(into: &writer)
            case .cancelHistoricalData(let r): r.encodeClassic(into: &writer)
            case .reqRealTimeBars(let r): try r.encodeClassic(into: &writer)
            case .cancelRealTimeBars(let r): r.encodeClassic(into: &writer)
            case .reqHeadTimestamp(let r): try r.encodeClassic(into: &writer)
            case .cancelHeadTimestamp(let r): r.encodeClassic(into: &writer)
            case .reqHistogramData(let r): try r.encodeClassic(into: &writer)
            case .cancelHistogramData(let r): r.encodeClassic(into: &writer)
            case .reqHistoricalTicks(let r): try r.encodeClassic(into: &writer)
            case .cancelHistoricalTicks:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_HISTORICAL_TICKS", messageId: 107)
            case .reqScannerSubscription(let r): try r.encodeClassic(into: &writer)
            case .cancelScannerSubscription(let r): r.encodeClassic(into: &writer)
            case .reqNewsArticle(let r): try r.encodeClassic(into: &writer)
            case .reqHistoricalNews(let r): try r.encodeClassic(into: &writer)
            case .reqNewsBulletins(let r): r.encodeClassic(into: &writer)
            case .placeOrder(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .cancelOrder(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .reqAutoOpenOrders(let r): r.encodeClassic(into: &writer)
            case .reqCompletedOrders(let r): r.encodeClassic(into: &writer)
            case .reqGlobalCancel(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .reqExecutions(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .exerciseOptions(let r): try r.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .reqAcctData(let r): try r.encodeClassic(into: &writer)
            case .reqPositionsMulti(let r): try r.encodeClassic(into: &writer)
            case .cancelPositionsMulti(let r): r.encodeClassic(into: &writer)
            case .reqAccountSummary(let r): try r.encodeClassic(into: &writer)
            case .cancelAccountSummary(let r): r.encodeClassic(into: &writer)
            case .reqAccountUpdatesMulti(let r): try r.encodeClassic(into: &writer)
            case .cancelAccountUpdatesMulti(let r): r.encodeClassic(into: &writer)
            case .reqPnL(let r): try r.encodeClassic(into: &writer)
            case .cancelPnL(let r): r.encodeClassic(into: &writer)
            case .reqPnLSingle(let r): try r.encodeClassic(into: &writer)
            case .cancelPnLSingle(let r): r.encodeClassic(into: &writer)
            }
            return writer.data
        }
    }

    public static func encodeRequestEnvelope(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> IBWireMessageEnvelope {
        let msgId = request.messageId.rawValue
        let encoding = encodingOverride ?? (serverVersion.usesProtobuf(forOutgoingMessageId: msgId) ? .protobuf : .classic)
        if encoding == .protobuf, !serverVersion.usesBinaryMessageIdHeader {
            throw IBWireError.protobufUnsupportedForServerVersion(messageId: msgId, serverVersion: serverVersion.rawValue)
        }
        let body = try encodeRequestBody(request, serverVersion: serverVersion, encoding: encoding)
        let rawMsgId = (encoding == .protobuf) ? (msgId + IBFrameCodec.protobufMessageIdOffset) : msgId
        return IBWireMessageEnvelope(
            messageId: msgId,
            rawMessageId: rawMsgId,
            encoding: encoding,
            body: body
        )
    }

    public static func encodeRequestPayload(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> Data {
        let env = try encodeRequestEnvelope(request, serverVersion: serverVersion, encodingOverride: encodingOverride)
        return try IBFrameCodec.encodeMessagePayload(
            messageId: env.messageId,
            encoding: env.encoding,
            body: env.body,
            serverVersion: serverVersion
        )
    }

    public static func encodeRequestFrame(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> Data {
        let payload = try encodeRequestPayload(request, serverVersion: serverVersion, encodingOverride: encodingOverride)
        return try IBFrameCodec.encodeFrame(payload: payload)
    }

    // MARK: - Request Decoding

    public static func decodeRequest(
        from envelope: IBWireMessageEnvelope,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBRequest {
        guard let id = IBOutgoingMessageId(rawValue: envelope.messageId) else {
            throw IBMessageSchemaError.unsupportedOutgoingMessageId(envelope.messageId)
        }
        switch envelope.encoding {
        case .protobuf:
            var reader = ProtoReader(data: envelope.body)
            switch id {
            case .startApi: return .startApi(try IBStartApiRequest.decodeProto(from: &reader))
            case .reqIds: return .reqIds(try IBIdsRequest.decodeProto(from: &reader))
            case .reqCurrentTime: return .reqCurrentTime
            case .reqCurrentTimeInMillis: return .reqCurrentTimeInMillis
            case .setServerLogLevel: return .setServerLogLevel(try IBSetServerLogLevelRequest.decodeProto(from: &reader))
            case .reqManagedAccts: return .reqManagedAccts
            case .reqUserInfo: return .reqUserInfo(try IBUserInfoRequest.decodeProto(from: &reader))
            case .reqConfig: return .reqConfig(try IBConfigRequest.decodeProto(from: &reader))
            case .updateConfig: return .updateConfig(try IBUpdateConfigRequest.decodeProto(from: &reader))
            case .reqContractData: return .reqContractData(try IBContractDataRequest.decodeProto(from: &reader))
            case .cancelContractData: return .cancelContractData(try IBCancelContractDataRequest.decodeProto(from: &reader))
            case .reqMatchingSymbols: return .reqMatchingSymbols(try IBMatchingSymbolsRequest.decodeProto(from: &reader))
            case .reqSecDefOptParams: return .reqSecDefOptParams(try IBSecDefOptParamsRequest.decodeProto(from: &reader))
            case .reqMarketRule: return .reqMarketRule(try IBMarketRuleRequest.decodeProto(from: &reader))
            case .reqMarketDataType: return .reqMarketDataType(try IBMarketDataTypeRequest.decodeProto(from: &reader))
            case .reqMktData: return .reqMktData(try IBMarketDataRequest.decodeProto(from: &reader))
            case .cancelMktData: return .cancelMktData(try IBCancelMarketDataRequest.decodeProto(from: &reader))
            case .reqMktDepth: return .reqMktDepth(try IBMarketDepthRequest.decodeProto(from: &reader))
            case .cancelMktDepth: return .cancelMktDepth(try IBCancelMarketDepthRequest.decodeProto(from: &reader))
            case .reqMktDepthExchanges: return .reqMktDepthExchanges
            case .reqSmartComponents: return .reqSmartComponents(try IBSmartComponentsRequest.decodeProto(from: &reader))
            case .reqTickByTickData: return .reqTickByTickData(try IBTickByTickRequest.decodeProto(from: &reader))
            case .cancelTickByTickData: return .cancelTickByTickData(try IBCancelTickByTickRequest.decodeProto(from: &reader))
            case .reqCalcImpliedVolat: return .calculateImpliedVolatility(try IBCalculateImpliedVolatilityRequest.decodeProto(from: &reader))
            case .cancelCalcImpliedVolat: return .cancelCalculateImpliedVolatility(try IBCancelCalculateImpliedVolatilityRequest.decodeProto(from: &reader))
            case .reqCalcOptionPrice: return .calculateOptionPrice(try IBCalculateOptionPriceRequest.decodeProto(from: &reader))
            case .cancelCalcOptionPrice: return .cancelCalculateOptionPrice(try IBCancelCalculateOptionPriceRequest.decodeProto(from: &reader))
            case .reqHistoricalData: return .reqHistoricalData(try IBHistoricalDataRequest.decodeProto(from: &reader))
            case .cancelHistoricalData: return .cancelHistoricalData(try IBCancelHistoricalDataRequest.decodeProto(from: &reader))
            case .reqRealTimeBars: return .reqRealTimeBars(try IBRealTimeBarsRequest.decodeProto(from: &reader))
            case .cancelRealTimeBars: return .cancelRealTimeBars(try IBCancelRealTimeBarsRequest.decodeProto(from: &reader))
            case .reqHeadTimestamp: return .reqHeadTimestamp(try IBHeadTimestampRequest.decodeProto(from: &reader))
            case .cancelHeadTimestamp: return .cancelHeadTimestamp(try IBCancelHeadTimestampRequest.decodeProto(from: &reader))
            case .reqHistogramData: return .reqHistogramData(try IBHistogramDataRequest.decodeProto(from: &reader))
            case .cancelHistogramData: return .cancelHistogramData(try IBCancelHistogramDataRequest.decodeProto(from: &reader))
            case .reqHistoricalTicks: return .reqHistoricalTicks(try IBHistoricalTicksRequest.decodeProto(from: &reader))
            case .cancelHistoricalTicks: return .cancelHistoricalTicks(try IBCancelHistoricalTicksRequest.decodeProto(from: &reader))
            case .reqScannerParameters: return .reqScannerParameters
            case .reqScannerSubscription: return .reqScannerSubscription(try IBScannerSubscriptionRequest.decodeProto(from: &reader))
            case .cancelScannerSubscription: return .cancelScannerSubscription(try IBCancelScannerSubscriptionRequest.decodeProto(from: &reader))
            case .reqNewsProviders: return .reqNewsProviders
            case .reqNewsArticle: return .reqNewsArticle(try IBNewsArticleRequest.decodeProto(from: &reader))
            case .reqHistoricalNews: return .reqHistoricalNews(try IBHistoricalNewsRequest.decodeProto(from: &reader))
            case .reqNewsBulletins: return .reqNewsBulletins(try IBNewsBulletinsRequest.decodeProto(from: &reader))
            case .cancelNewsBulletins: return .cancelNewsBulletins
            case .placeOrder: return .placeOrder(try IBPlaceOrderRequest.decodeProto(from: &reader))
            case .cancelOrder: return .cancelOrder(try IBCancelOrderRequest.decodeProto(from: &reader))
            case .reqOpenOrders: return .reqOpenOrders
            case .reqAutoOpenOrders: return .reqAutoOpenOrders(try IBAutoOpenOrdersRequest.decodeProto(from: &reader))
            case .reqAllOpenOrders: return .reqAllOpenOrders
            case .reqCompletedOrders: return .reqCompletedOrders(try IBCompletedOrdersRequest.decodeProto(from: &reader))
            case .reqGlobalCancel: return .reqGlobalCancel(try IBGlobalCancelRequest.decodeProto(from: &reader))
            case .reqExecutions: return .reqExecutions(try IBExecutionRequest.decodeProto(from: &reader))
            case .exerciseOptions: return .exerciseOptions(try IBExerciseOptionsRequest.decodeProto(from: &reader))
            case .reqAcctData: return .reqAcctData(try IBAccountDataRequest.decodeProto(from: &reader))
            case .reqPositions: return .reqPositions
            case .cancelPositions: return .cancelPositions
            case .reqPositionsMulti: return .reqPositionsMulti(try IBPositionsMultiRequest.decodeProto(from: &reader))
            case .cancelPositionsMulti: return .cancelPositionsMulti(try IBCancelPositionsMultiRequest.decodeProto(from: &reader))
            case .reqAccountSummary: return .reqAccountSummary(try IBAccountSummaryRequest.decodeProto(from: &reader))
            case .cancelAccountSummary: return .cancelAccountSummary(try IBCancelAccountSummaryRequest.decodeProto(from: &reader))
            case .reqAccountUpdatesMulti: return .reqAccountUpdatesMulti(try IBAccountUpdatesMultiRequest.decodeProto(from: &reader))
            case .cancelAccountUpdatesMulti: return .cancelAccountUpdatesMulti(try IBCancelAccountUpdatesMultiRequest.decodeProto(from: &reader))
            case .reqPnL: return .reqPnL(try IBPnLRequest.decodeProto(from: &reader))
            case .cancelPnL: return .cancelPnL(try IBCancelPnLRequest.decodeProto(from: &reader))
            case .reqPnLSingle: return .reqPnLSingle(try IBPnLSingleRequest.decodeProto(from: &reader))
            case .cancelPnLSingle: return .cancelPnLSingle(try IBCancelPnLSingleRequest.decodeProto(from: &reader))
            case .reqFamilyCodes: return .reqFamilyCodes
            }

        case .classic:
            var reader = ClassicFieldReader(data: envelope.body)
            switch id {
            case .startApi: return .startApi(try IBStartApiRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .reqIds: return .reqIds(try IBIdsRequest.decodeClassic(from: &reader))
            case .reqCurrentTime:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqCurrentTime
            case .reqCurrentTimeInMillis: return .reqCurrentTimeInMillis
            case .setServerLogLevel: return .setServerLogLevel(try IBSetServerLogLevelRequest.decodeClassic(from: &reader))
            case .reqManagedAccts:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqManagedAccts
            case .reqUserInfo: return .reqUserInfo(try IBUserInfoRequest.decodeClassic(from: &reader))
            case .reqConfig: throw IBMessageSchemaError.protobufOnlyMessage(message: "REQ_CONFIG", messageId: 108)
            case .updateConfig: throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG", messageId: 109)
            case .reqContractData: return .reqContractData(try IBContractDataRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .cancelContractData: throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_CONTRACT_DATA", messageId: 106)
            case .reqMatchingSymbols: return .reqMatchingSymbols(try IBMatchingSymbolsRequest.decodeClassic(from: &reader))
            case .reqSecDefOptParams: return .reqSecDefOptParams(try IBSecDefOptParamsRequest.decodeClassic(from: &reader))
            case .reqMarketRule: return .reqMarketRule(try IBMarketRuleRequest.decodeClassic(from: &reader))
            case .reqMarketDataType: return .reqMarketDataType(try IBMarketDataTypeRequest.decodeClassic(from: &reader))
            case .reqMktData: return .reqMktData(try IBMarketDataRequest.decodeClassic(from: &reader))
            case .cancelMktData: return .cancelMktData(try IBCancelMarketDataRequest.decodeClassic(from: &reader))
            case .reqMktDepth: return .reqMktDepth(try IBMarketDepthRequest.decodeClassic(from: &reader))
            case .cancelMktDepth: return .cancelMktDepth(try IBCancelMarketDepthRequest.decodeClassic(from: &reader))
            case .reqMktDepthExchanges: return .reqMktDepthExchanges
            case .reqSmartComponents: return .reqSmartComponents(try IBSmartComponentsRequest.decodeClassic(from: &reader))
            case .reqTickByTickData: return .reqTickByTickData(try IBTickByTickRequest.decodeClassic(from: &reader))
            case .cancelTickByTickData: return .cancelTickByTickData(try IBCancelTickByTickRequest.decodeClassic(from: &reader))
            case .reqCalcImpliedVolat: return .calculateImpliedVolatility(try IBCalculateImpliedVolatilityRequest.decodeClassic(from: &reader))
            case .cancelCalcImpliedVolat: return .cancelCalculateImpliedVolatility(try IBCancelCalculateImpliedVolatilityRequest.decodeClassic(from: &reader))
            case .reqCalcOptionPrice: return .calculateOptionPrice(try IBCalculateOptionPriceRequest.decodeClassic(from: &reader))
            case .cancelCalcOptionPrice: return .cancelCalculateOptionPrice(try IBCancelCalculateOptionPriceRequest.decodeClassic(from: &reader))
            case .reqHistoricalData: return .reqHistoricalData(try IBHistoricalDataRequest.decodeClassic(from: &reader))
            case .cancelHistoricalData: return .cancelHistoricalData(try IBCancelHistoricalDataRequest.decodeClassic(from: &reader))
            case .reqRealTimeBars: return .reqRealTimeBars(try IBRealTimeBarsRequest.decodeClassic(from: &reader))
            case .cancelRealTimeBars: return .cancelRealTimeBars(try IBCancelRealTimeBarsRequest.decodeClassic(from: &reader))
            case .reqHeadTimestamp: return .reqHeadTimestamp(try IBHeadTimestampRequest.decodeClassic(from: &reader))
            case .cancelHeadTimestamp: return .cancelHeadTimestamp(try IBCancelHeadTimestampRequest.decodeClassic(from: &reader))
            case .reqHistogramData: return .reqHistogramData(try IBHistogramDataRequest.decodeClassic(from: &reader))
            case .cancelHistogramData: return .cancelHistogramData(try IBCancelHistogramDataRequest.decodeClassic(from: &reader))
            case .reqHistoricalTicks: return .reqHistoricalTicks(try IBHistoricalTicksRequest.decodeClassic(from: &reader))
            case .cancelHistoricalTicks: throw IBMessageSchemaError.protobufOnlyMessage(message: "CANCEL_HISTORICAL_TICKS", messageId: 107)
            case .reqScannerParameters:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqScannerParameters
            case .reqScannerSubscription: return .reqScannerSubscription(try IBScannerSubscriptionRequest.decodeClassic(from: &reader))
            case .cancelScannerSubscription: return .cancelScannerSubscription(try IBCancelScannerSubscriptionRequest.decodeClassic(from: &reader))
            case .reqNewsProviders: return .reqNewsProviders
            case .reqNewsArticle: return .reqNewsArticle(try IBNewsArticleRequest.decodeClassic(from: &reader))
            case .reqHistoricalNews: return .reqHistoricalNews(try IBHistoricalNewsRequest.decodeClassic(from: &reader))
            case .reqNewsBulletins: return .reqNewsBulletins(try IBNewsBulletinsRequest.decodeClassic(from: &reader))
            case .cancelNewsBulletins:
                if reader.hasMore { _ = try reader.readInt() }
                return .cancelNewsBulletins
            case .placeOrder: return .placeOrder(try IBPlaceOrderRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .cancelOrder: return .cancelOrder(try IBCancelOrderRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .reqOpenOrders:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqOpenOrders
            case .reqAutoOpenOrders: return .reqAutoOpenOrders(try IBAutoOpenOrdersRequest.decodeClassic(from: &reader))
            case .reqAllOpenOrders:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqAllOpenOrders
            case .reqCompletedOrders: return .reqCompletedOrders(try IBCompletedOrdersRequest.decodeClassic(from: &reader))
            case .reqGlobalCancel: return .reqGlobalCancel(try IBGlobalCancelRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .reqExecutions: return .reqExecutions(try IBExecutionRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .exerciseOptions: return .exerciseOptions(try IBExerciseOptionsRequest.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .reqAcctData: return .reqAcctData(try IBAccountDataRequest.decodeClassic(from: &reader))
            case .reqPositions:
                if reader.hasMore { _ = try reader.readInt() }
                return .reqPositions
            case .cancelPositions:
                if reader.hasMore { _ = try reader.readInt() }
                return .cancelPositions
            case .reqPositionsMulti: return .reqPositionsMulti(try IBPositionsMultiRequest.decodeClassic(from: &reader))
            case .cancelPositionsMulti: return .cancelPositionsMulti(try IBCancelPositionsMultiRequest.decodeClassic(from: &reader))
            case .reqAccountSummary: return .reqAccountSummary(try IBAccountSummaryRequest.decodeClassic(from: &reader))
            case .cancelAccountSummary: return .cancelAccountSummary(try IBCancelAccountSummaryRequest.decodeClassic(from: &reader))
            case .reqAccountUpdatesMulti: return .reqAccountUpdatesMulti(try IBAccountUpdatesMultiRequest.decodeClassic(from: &reader))
            case .cancelAccountUpdatesMulti: return .cancelAccountUpdatesMulti(try IBCancelAccountUpdatesMultiRequest.decodeClassic(from: &reader))
            case .reqPnL: return .reqPnL(try IBPnLRequest.decodeClassic(from: &reader))
            case .cancelPnL: return .cancelPnL(try IBCancelPnLRequest.decodeClassic(from: &reader))
            case .reqPnLSingle: return .reqPnLSingle(try IBPnLSingleRequest.decodeClassic(from: &reader))
            case .cancelPnLSingle: return .cancelPnLSingle(try IBCancelPnLSingleRequest.decodeClassic(from: &reader))
            case .reqFamilyCodes: return .reqFamilyCodes
            }
        }
    }

    public static func decodeRequest(
        fromFramePayload payload: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBRequest {
        let envelope = try IBFrameCodec.decodeMessage(fromFramePayload: payload, serverVersion: serverVersion)
        return try decodeRequest(from: envelope, serverVersion: serverVersion)
    }

    public static func decodeRequestFrame(
        _ frame: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBRequest {
        guard let (payload, consumed) = try IBFrameCodec.decodeSingleFrame(from: frame),
              consumed == frame.count
        else {
            throw IBWireError.unexpectedEOF(remainingBytes: frame.count)
        }
        return try decodeRequest(fromFramePayload: payload, serverVersion: serverVersion)
    }

    // MARK: - Event Validation & Encoding

    public static func validateEvent(
        _ event: IBEvent,
        serverVersion: IBServerVersion,
        encoding: IBWirePayloadEncoding
    ) throws {
        switch event {
        case .currentTimeInMillis:
            guard serverVersion >= .currentTimeInMillis else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "CURRENT_TIME_IN_MILLIS",
                    required: .currentTimeInMillis,
                    actual: serverVersion
                )
            }
        case .configResponse:
            guard serverVersion >= .config else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "CONFIG_RESPONSE",
                    required: .config,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CONFIG_RESPONSE", messageId: 110)
            }
        case .updateConfigResponse:
            guard serverVersion >= .updateConfig else {
                throw IBMessageSchemaError.messageRequiresServerVersion(
                    message: "UPDATE_CONFIG_RESPONSE",
                    required: .updateConfig,
                    actual: serverVersion
                )
            }
            guard encoding == .protobuf else {
                throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG_RESPONSE", messageId: 111)
            }
        default:
            break
        }
    }

    public static func encodeEventBody(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        encoding: IBWirePayloadEncoding
    ) throws -> Data {
        try validateEvent(event, serverVersion: serverVersion, encoding: encoding)

        switch encoding {
        case .protobuf:
            var writer = ProtoWriter()
            switch event {
            case .nextValidId(let e): e.encodeProto(into: &writer)
            case .managedAccounts(let e): e.encodeProto(into: &writer)
            case .currentTime(let e): e.encodeProto(into: &writer)
            case .currentTimeInMillis(let e): e.encodeProto(into: &writer)
            case .errorMessage(let e): e.encodeProto(into: &writer)
            case .userInfo(let e): e.encodeProto(into: &writer)
            case .configResponse(let e): e.encodeProto(into: &writer)
            case .updateConfigResponse(let e): e.encodeProto(into: &writer)
            case .contractData(let e): e.encodeProto(into: &writer)
            case .contractDataEnd(let e): e.encodeProto(into: &writer)
            case .symbolSamples(let e): e.encodeProto(into: &writer)
            case .secDefOptParameter(let e): e.encodeProto(into: &writer)
            case .secDefOptParameterEnd(let e): e.encodeProto(into: &writer)
            case .marketRule(let e): e.encodeProto(into: &writer)
            case .marketDataType(let e): e.encodeProto(into: &writer)
            case .tickPrice(let e): e.encodeProto(into: &writer)
            case .tickSize(let e): e.encodeProto(into: &writer)
            case .tickOptionComputation(let e): e.encodeProto(into: &writer)
            case .tickGeneric(let e): e.encodeProto(into: &writer)
            case .tickString(let e): e.encodeProto(into: &writer)
            case .tickReqParams(let e): e.encodeProto(into: &writer)
            case .tickSnapshotEnd(let e): e.encodeProto(into: &writer)
            case .marketDepth(let e): e.encodeProto(into: &writer)
            case .marketDepthExchanges(let e): e.encodeProto(into: &writer)
            case .smartComponents(let e): e.encodeProto(into: &writer)
            case .tickByTick(let e): e.encodeProto(into: &writer)
            case .rerouteRequest(let e): e.encodeProto(into: &writer)
            case .historicalData(let e): e.encodeProto(into: &writer)
            case .historicalDataUpdate(let e): e.encodeProto(into: &writer)
            case .historicalDataEnd(let e): e.encodeProto(into: &writer)
            case .historicalSchedule(let e): e.encodeProto(into: &writer)
            case .realTimeBar(let e): e.encodeProto(into: &writer)
            case .headTimestamp(let e): e.encodeProto(into: &writer)
            case .histogramData(let e): e.encodeProto(into: &writer)
            case .historicalTicks(let e): e.encodeProto(into: &writer)
            case .historicalTicksBidAsk(let e): e.encodeProto(into: &writer)
            case .historicalTicksLast(let e): e.encodeProto(into: &writer)
            case .scannerParameters(let e): e.encodeProto(into: &writer)
            case .scannerData(let e): e.encodeProto(into: &writer)
            case .newsProviders(let e): e.encodeProto(into: &writer)
            case .newsArticle(let e): e.encodeProto(into: &writer)
            case .tickNews(let e): e.encodeProto(into: &writer)
            case .historicalNews(let e): e.encodeProto(into: &writer)
            case .historicalNewsEnd(let e): e.encodeProto(into: &writer)
            case .newsBulletin(let e): e.encodeProto(into: &writer)
            case .orderStatus(let e): e.encodeProto(into: &writer)
            case .openOrder(let e): e.encodeProto(into: &writer)
            case .openOrdersEnd, .completedOrdersEnd, .positionEnd:
                break // Empty protobuf body
            case .completedOrder(let e): e.encodeProto(into: &writer)
            case .orderBound(let e): e.encodeProto(into: &writer)
            case .executionDetails(let e): e.encodeProto(into: &writer)
            case .executionDetailsEnd(let e): e.encodeProto(into: &writer)
            case .commissionAndFeesReport(let e): e.encodeProto(into: &writer)
            case .accountValue(let e): e.encodeProto(into: &writer)
            case .portfolioValue(let e): e.encodeProto(into: &writer)
            case .accountUpdateTime(let e): e.encodeProto(into: &writer)
            case .accountDataEnd(let e): e.encodeProto(into: &writer)
            case .position(let e): e.encodeProto(into: &writer)
            case .positionMulti(let e): e.encodeProto(into: &writer)
            case .positionMultiEnd(let e): e.encodeProto(into: &writer)
            case .accountSummary(let e): e.encodeProto(into: &writer)
            case .accountSummaryEnd(let e): e.encodeProto(into: &writer)
            case .accountUpdateMulti(let e): e.encodeProto(into: &writer)
            case .accountUpdateMultiEnd(let e): e.encodeProto(into: &writer)
            case .pnl(let e): e.encodeProto(into: &writer)
            case .pnlSingle(let e): e.encodeProto(into: &writer)
            case .familyCodes(let e): e.encodeProto(into: &writer)
            }
            return writer.data

        case .classic:
            var writer = ClassicFieldWriter()
            switch event {
            case .nextValidId(let e): e.encodeClassic(into: &writer)
            case .managedAccounts(let e): try e.encodeClassic(into: &writer)
            case .currentTime(let e): e.encodeClassic(into: &writer)
            case .currentTimeInMillis(let e): e.encodeClassic(into: &writer)
            case .errorMessage(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .userInfo(let e): try e.encodeClassic(into: &writer)
            case .configResponse:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "CONFIG_RESPONSE", messageId: 110)
            case .updateConfigResponse:
                throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG_RESPONSE", messageId: 111)
            case .contractData(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .contractDataEnd(let e): e.encodeClassic(into: &writer)
            case .symbolSamples(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .secDefOptParameter(let e): try e.encodeClassic(into: &writer)
            case .secDefOptParameterEnd(let e): e.encodeClassic(into: &writer)
            case .marketRule(let e): try e.encodeClassic(into: &writer)
            case .marketDataType(let e): e.encodeClassic(into: &writer)
            case .tickPrice(let e): e.encodeClassic(into: &writer)
            case .tickSize(let e): e.encodeClassic(into: &writer)
            case .tickOptionComputation(let e): try e.encodeClassic(into: &writer)
            case .tickGeneric(let e): e.encodeClassic(into: &writer)
            case .tickString(let e): try e.encodeClassic(into: &writer)
            case .tickReqParams(let e): try e.encodeClassic(into: &writer)
            case .tickSnapshotEnd(let e): e.encodeClassic(into: &writer)
            case .marketDepth(let e): try e.encodeClassic(into: &writer)
            case .marketDepthExchanges(let e): try e.encodeClassic(into: &writer)
            case .smartComponents(let e): try e.encodeClassic(into: &writer)
            case .tickByTick(let e): try e.encodeClassic(into: &writer)
            case .rerouteRequest(let e): try e.encodeClassic(into: &writer)
            case .historicalData(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .historicalDataUpdate(let e): try e.encodeClassic(into: &writer)
            case .historicalDataEnd(let e): try e.encodeClassic(into: &writer)
            case .historicalSchedule(let e): try e.encodeClassic(into: &writer)
            case .realTimeBar(let e): try e.encodeClassic(into: &writer)
            case .headTimestamp(let e): try e.encodeClassic(into: &writer)
            case .histogramData(let e): try e.encodeClassic(into: &writer)
            case .historicalTicks(let e): try e.encodeClassic(into: &writer)
            case .historicalTicksBidAsk(let e): try e.encodeClassic(into: &writer)
            case .historicalTicksLast(let e): try e.encodeClassic(into: &writer)
            case .scannerParameters(let e): try e.encodeClassic(into: &writer)
            case .scannerData(let e): try e.encodeClassic(into: &writer)
            case .newsProviders(let e): try e.encodeClassic(into: &writer)
            case .newsArticle(let e): try e.encodeClassic(into: &writer)
            case .tickNews(let e): try e.encodeClassic(into: &writer)
            case .historicalNews(let e): try e.encodeClassic(into: &writer)
            case .historicalNewsEnd(let e): e.encodeClassic(into: &writer)
            case .newsBulletin(let e): try e.encodeClassic(into: &writer)
            case .orderStatus(let e): try e.encodeClassic(into: &writer)
            case .openOrder(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .openOrdersEnd, .positionEnd:
                writer.writeInt(1) // VERSION = 1
            case .completedOrdersEnd:
                break // No version field in classic COMPLETED_ORDERS_END
            case .completedOrder(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .orderBound(let e): e.encodeClassic(into: &writer)
            case .executionDetails(let e): try e.encodeClassic(into: &writer, serverVersion: serverVersion)
            case .executionDetailsEnd(let e): e.encodeClassic(into: &writer)
            case .commissionAndFeesReport(let e): try e.encodeClassic(into: &writer)
            case .accountValue(let e): try e.encodeClassic(into: &writer)
            case .portfolioValue(let e): try e.encodeClassic(into: &writer)
            case .accountUpdateTime(let e): try e.encodeClassic(into: &writer)
            case .accountDataEnd(let e): try e.encodeClassic(into: &writer)
            case .position(let e): try e.encodeClassic(into: &writer)
            case .positionMulti(let e): try e.encodeClassic(into: &writer)
            case .positionMultiEnd(let e): e.encodeClassic(into: &writer)
            case .accountSummary(let e): try e.encodeClassic(into: &writer)
            case .accountSummaryEnd(let e): e.encodeClassic(into: &writer)
            case .accountUpdateMulti(let e): try e.encodeClassic(into: &writer)
            case .accountUpdateMultiEnd(let e): e.encodeClassic(into: &writer)
            case .pnl(let e): e.encodeClassic(into: &writer)
            case .pnlSingle(let e): e.encodeClassic(into: &writer)
            case .familyCodes(let e): try e.encodeClassic(into: &writer)
            }
            return writer.data
        }
    }

    public static func encodeEventEnvelope(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> IBWireMessageEnvelope {
        let msgId = event.messageId.rawValue
        let encoding = encodingOverride ?? (serverVersion.usesProtobuf(forIncomingMessageId: msgId) ? .protobuf : .classic)
        if encoding == .protobuf, !serverVersion.usesBinaryMessageIdHeader {
            throw IBWireError.protobufUnsupportedForServerVersion(messageId: msgId, serverVersion: serverVersion.rawValue)
        }
        let body = try encodeEventBody(event, serverVersion: serverVersion, encoding: encoding)
        let rawMsgId = (encoding == .protobuf) ? (msgId + IBFrameCodec.protobufMessageIdOffset) : msgId
        return IBWireMessageEnvelope(
            messageId: msgId,
            rawMessageId: rawMsgId,
            encoding: encoding,
            body: body
        )
    }

    public static func encodeEventPayload(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> Data {
        let env = try encodeEventEnvelope(event, serverVersion: serverVersion, encodingOverride: encodingOverride)
        return try IBFrameCodec.encodeMessagePayload(
            messageId: env.messageId,
            encoding: env.encoding,
            body: env.body,
            serverVersion: serverVersion
        )
    }

    public static func encodeEventFrame(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) throws -> Data {
        let payload = try encodeEventPayload(event, serverVersion: serverVersion, encodingOverride: encodingOverride)
        return try IBFrameCodec.encodeFrame(payload: payload)
    }

    // MARK: - Event Decoding

    public static func decodeEvent(
        from envelope: IBWireMessageEnvelope,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBEvent {
        guard let id = IBIncomingMessageId(rawValue: envelope.messageId) else {
            throw IBMessageSchemaError.unsupportedIncomingMessageId(envelope.messageId)
        }
        switch envelope.encoding {
        case .protobuf:
            var reader = ProtoReader(data: envelope.body)
            switch id {
            case .nextValidId: return .nextValidId(try IBNextValidIdEvent.decodeProto(from: &reader))
            case .managedAccts: return .managedAccounts(try IBManagedAccountsEvent.decodeProto(from: &reader))
            case .currentTime: return .currentTime(try IBCurrentTimeEvent.decodeProto(from: &reader))
            case .currentTimeInMillis: return .currentTimeInMillis(try IBCurrentTimeInMillisEvent.decodeProto(from: &reader))
            case .errMsg: return .errorMessage(try IBErrorMessageEvent.decodeProto(from: &reader))
            case .userInfo: return .userInfo(try IBUserInfoEvent.decodeProto(from: &reader))
            case .configResponse: return .configResponse(try IBConfigResponseEvent.decodeProto(from: &reader))
            case .updateConfigResponse: return .updateConfigResponse(try IBUpdateConfigResponseEvent.decodeProto(from: &reader))
            case .contractData: return .contractData(try IBContractDataEvent.decodeProto(from: &reader))
            case .contractDataEnd: return .contractDataEnd(try IBContractDataEndEvent.decodeProto(from: &reader))
            case .symbolSamples: return .symbolSamples(try IBSymbolSamplesEvent.decodeProto(from: &reader))
            case .securityDefinitionOptionParameter: return .secDefOptParameter(try IBSecDefOptParameterEvent.decodeProto(from: &reader))
            case .securityDefinitionOptionParameterEnd: return .secDefOptParameterEnd(try IBSecDefOptParameterEndEvent.decodeProto(from: &reader))
            case .marketRule: return .marketRule(try IBMarketRuleEvent.decodeProto(from: &reader))
            case .marketDataType: return .marketDataType(try IBMarketDataTypeEvent.decodeProto(from: &reader))
            case .tickPrice: return .tickPrice(try IBTickPriceEvent.decodeProto(from: &reader))
            case .tickSize: return .tickSize(try IBTickSizeEvent.decodeProto(from: &reader))
            case .tickOptionComputation: return .tickOptionComputation(try IBTickOptionComputationEvent.decodeProto(from: &reader))
            case .tickGeneric: return .tickGeneric(try IBTickGenericEvent.decodeProto(from: &reader))
            case .tickString: return .tickString(try IBTickStringEvent.decodeProto(from: &reader))
            case .tickReqParams: return .tickReqParams(try IBTickReqParamsEvent.decodeProto(from: &reader))
            case .tickSnapshotEnd: return .tickSnapshotEnd(try IBTickSnapshotEndEvent.decodeProto(from: &reader))
            case .marketDepth: return .marketDepth(try IBMarketDepthEvent.decodeProto(from: &reader, isLevel2: false))
            case .marketDepthL2: return .marketDepth(try IBMarketDepthEvent.decodeProto(from: &reader, isLevel2: true))
            case .mktDepthExchanges: return .marketDepthExchanges(try IBMarketDepthExchangesEvent.decodeProto(from: &reader))
            case .smartComponents: return .smartComponents(try IBSmartComponentsEvent.decodeProto(from: &reader))
            case .tickByTick: return .tickByTick(try IBTickByTickEvent.decodeProto(from: &reader))
            case .rerouteMktDataReq: return .rerouteRequest(try IBRerouteRequestEvent.decodeProto(from: &reader, isDepth: false))
            case .rerouteMktDepthReq: return .rerouteRequest(try IBRerouteRequestEvent.decodeProto(from: &reader, isDepth: true))
            case .historicalData: return .historicalData(try IBHistoricalDataEvent.decodeProto(from: &reader))
            case .historicalDataUpdate: return .historicalDataUpdate(try IBHistoricalDataUpdateEvent.decodeProto(from: &reader))
            case .historicalDataEnd: return .historicalDataEnd(try IBHistoricalDataEndEvent.decodeProto(from: &reader))
            case .historicalSchedule: return .historicalSchedule(try IBHistoricalScheduleEvent.decodeProto(from: &reader))
            case .realTimeBars: return .realTimeBar(try IBRealTimeBarEvent.decodeProto(from: &reader))
            case .headTimestamp: return .headTimestamp(try IBHeadTimestampEvent.decodeProto(from: &reader))
            case .histogramData: return .histogramData(try IBHistogramDataEvent.decodeProto(from: &reader))
            case .historicalTicks: return .historicalTicks(try IBHistoricalTicksEvent.decodeProto(from: &reader))
            case .historicalTicksBidAsk: return .historicalTicksBidAsk(try IBHistoricalTicksBidAskEvent.decodeProto(from: &reader))
            case .historicalTicksLast: return .historicalTicksLast(try IBHistoricalTicksLastEvent.decodeProto(from: &reader))
            case .scannerParameters: return .scannerParameters(try IBScannerParametersEvent.decodeProto(from: &reader))
            case .scannerData: return .scannerData(try IBScannerDataEvent.decodeProto(from: &reader))
            case .newsProviders: return .newsProviders(try IBNewsProvidersEvent.decodeProto(from: &reader))
            case .newsArticle: return .newsArticle(try IBNewsArticleEvent.decodeProto(from: &reader))
            case .tickNews: return .tickNews(try IBTickNewsEvent.decodeProto(from: &reader))
            case .historicalNews: return .historicalNews(try IBHistoricalNewsEvent.decodeProto(from: &reader))
            case .historicalNewsEnd: return .historicalNewsEnd(try IBHistoricalNewsEndEvent.decodeProto(from: &reader))
            case .newsBulletins: return .newsBulletin(try IBNewsBulletinEvent.decodeProto(from: &reader))
            case .orderStatus: return .orderStatus(try IBOrderStatusEvent.decodeProto(from: &reader))
            case .openOrder: return .openOrder(try IBOpenOrderEvent.decodeProto(from: &reader))
            case .openOrderEnd: return .openOrdersEnd
            case .completedOrder: return .completedOrder(try IBCompletedOrderEvent.decodeProto(from: &reader))
            case .completedOrdersEnd: return .completedOrdersEnd
            case .orderBound: return .orderBound(try IBOrderBoundEvent.decodeProto(from: &reader))
            case .executionData: return .executionDetails(try IBExecutionDetailsEvent.decodeProto(from: &reader))
            case .executionDataEnd: return .executionDetailsEnd(try IBExecutionDetailsEndEvent.decodeProto(from: &reader))
            case .commissionAndFeesReport: return .commissionAndFeesReport(try IBCommissionAndFeesReportEvent.decodeProto(from: &reader))
            case .acctValue: return .accountValue(try IBAccountValueEvent.decodeProto(from: &reader))
            case .portfolioValue: return .portfolioValue(try IBPortfolioValueEvent.decodeProto(from: &reader))
            case .acctUpdateTime: return .accountUpdateTime(try IBAccountUpdateTimeEvent.decodeProto(from: &reader))
            case .acctDownloadEnd: return .accountDataEnd(try IBAccountDataEndEvent.decodeProto(from: &reader))
            case .positionData: return .position(try IBPositionEvent.decodeProto(from: &reader))
            case .positionEnd: return .positionEnd
            case .positionMulti: return .positionMulti(try IBPositionMultiEvent.decodeProto(from: &reader))
            case .positionMultiEnd: return .positionMultiEnd(try IBPositionMultiEndEvent.decodeProto(from: &reader))
            case .accountSummary: return .accountSummary(try IBAccountSummaryEvent.decodeProto(from: &reader))
            case .accountSummaryEnd: return .accountSummaryEnd(try IBAccountSummaryEndEvent.decodeProto(from: &reader))
            case .accountUpdateMulti: return .accountUpdateMulti(try IBAccountUpdateMultiEvent.decodeProto(from: &reader))
            case .accountUpdateMultiEnd: return .accountUpdateMultiEnd(try IBAccountUpdateMultiEndEvent.decodeProto(from: &reader))
            case .pnl: return .pnl(try IBPnLEvent.decodeProto(from: &reader))
            case .pnlSingle: return .pnlSingle(try IBPnLSingleEvent.decodeProto(from: &reader))
            case .familyCodes: return .familyCodes(try IBFamilyCodesEvent.decodeProto(from: &reader))
            }

        case .classic:
            var reader = ClassicFieldReader(data: envelope.body)
            switch id {
            case .nextValidId: return .nextValidId(try IBNextValidIdEvent.decodeClassic(from: &reader))
            case .managedAccts: return .managedAccounts(try IBManagedAccountsEvent.decodeClassic(from: &reader))
            case .currentTime: return .currentTime(try IBCurrentTimeEvent.decodeClassic(from: &reader))
            case .currentTimeInMillis: return .currentTimeInMillis(try IBCurrentTimeInMillisEvent.decodeClassic(from: &reader))
            case .errMsg: return .errorMessage(try IBErrorMessageEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .userInfo: return .userInfo(try IBUserInfoEvent.decodeClassic(from: &reader))
            case .configResponse: throw IBMessageSchemaError.protobufOnlyMessage(message: "CONFIG_RESPONSE", messageId: 110)
            case .updateConfigResponse: throw IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG_RESPONSE", messageId: 111)
            case .contractData: return .contractData(try IBContractDataEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .contractDataEnd: return .contractDataEnd(try IBContractDataEndEvent.decodeClassic(from: &reader))
            case .symbolSamples: return .symbolSamples(try IBSymbolSamplesEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .securityDefinitionOptionParameter: return .secDefOptParameter(try IBSecDefOptParameterEvent.decodeClassic(from: &reader))
            case .securityDefinitionOptionParameterEnd: return .secDefOptParameterEnd(try IBSecDefOptParameterEndEvent.decodeClassic(from: &reader))
            case .marketRule: return .marketRule(try IBMarketRuleEvent.decodeClassic(from: &reader))
            case .marketDataType: return .marketDataType(try IBMarketDataTypeEvent.decodeClassic(from: &reader))
            case .tickPrice: return .tickPrice(try IBTickPriceEvent.decodeClassic(from: &reader))
            case .tickSize: return .tickSize(try IBTickSizeEvent.decodeClassic(from: &reader))
            case .tickOptionComputation: return .tickOptionComputation(try IBTickOptionComputationEvent.decodeClassic(from: &reader))
            case .tickGeneric: return .tickGeneric(try IBTickGenericEvent.decodeClassic(from: &reader))
            case .tickString: return .tickString(try IBTickStringEvent.decodeClassic(from: &reader))
            case .tickReqParams: return .tickReqParams(try IBTickReqParamsEvent.decodeClassic(from: &reader))
            case .tickSnapshotEnd: return .tickSnapshotEnd(try IBTickSnapshotEndEvent.decodeClassic(from: &reader))
            case .marketDepth: return .marketDepth(try IBMarketDepthEvent.decodeClassic(from: &reader, isLevel2: false))
            case .marketDepthL2: return .marketDepth(try IBMarketDepthEvent.decodeClassic(from: &reader, isLevel2: true))
            case .mktDepthExchanges: return .marketDepthExchanges(try IBMarketDepthExchangesEvent.decodeClassic(from: &reader))
            case .smartComponents: return .smartComponents(try IBSmartComponentsEvent.decodeClassic(from: &reader))
            case .tickByTick: return .tickByTick(try IBTickByTickEvent.decodeClassic(from: &reader))
            case .rerouteMktDataReq: return .rerouteRequest(try IBRerouteRequestEvent.decodeClassic(from: &reader, isDepth: false))
            case .rerouteMktDepthReq: return .rerouteRequest(try IBRerouteRequestEvent.decodeClassic(from: &reader, isDepth: true))
            case .historicalData: return .historicalData(try IBHistoricalDataEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .historicalDataUpdate: return .historicalDataUpdate(try IBHistoricalDataUpdateEvent.decodeClassic(from: &reader))
            case .historicalDataEnd: return .historicalDataEnd(try IBHistoricalDataEndEvent.decodeClassic(from: &reader))
            case .historicalSchedule: return .historicalSchedule(try IBHistoricalScheduleEvent.decodeClassic(from: &reader))
            case .realTimeBars: return .realTimeBar(try IBRealTimeBarEvent.decodeClassic(from: &reader))
            case .headTimestamp: return .headTimestamp(try IBHeadTimestampEvent.decodeClassic(from: &reader))
            case .histogramData: return .histogramData(try IBHistogramDataEvent.decodeClassic(from: &reader))
            case .historicalTicks: return .historicalTicks(try IBHistoricalTicksEvent.decodeClassic(from: &reader))
            case .historicalTicksBidAsk: return .historicalTicksBidAsk(try IBHistoricalTicksBidAskEvent.decodeClassic(from: &reader))
            case .historicalTicksLast: return .historicalTicksLast(try IBHistoricalTicksLastEvent.decodeClassic(from: &reader))
            case .scannerParameters: return .scannerParameters(try IBScannerParametersEvent.decodeClassic(from: &reader))
            case .scannerData: return .scannerData(try IBScannerDataEvent.decodeClassic(from: &reader))
            case .newsProviders: return .newsProviders(try IBNewsProvidersEvent.decodeClassic(from: &reader))
            case .newsArticle: return .newsArticle(try IBNewsArticleEvent.decodeClassic(from: &reader))
            case .tickNews: return .tickNews(try IBTickNewsEvent.decodeClassic(from: &reader))
            case .historicalNews: return .historicalNews(try IBHistoricalNewsEvent.decodeClassic(from: &reader))
            case .historicalNewsEnd: return .historicalNewsEnd(try IBHistoricalNewsEndEvent.decodeClassic(from: &reader))
            case .newsBulletins: return .newsBulletin(try IBNewsBulletinEvent.decodeClassic(from: &reader))
            case .orderStatus: return .orderStatus(try IBOrderStatusEvent.decodeClassic(from: &reader))
            case .openOrder: return .openOrder(try IBOpenOrderEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .openOrderEnd:
                if reader.hasMore { _ = try reader.readInt() }
                return .openOrdersEnd
            case .completedOrder: return .completedOrder(try IBCompletedOrderEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .completedOrdersEnd: return .completedOrdersEnd
            case .orderBound: return .orderBound(try IBOrderBoundEvent.decodeClassic(from: &reader))
            case .executionData: return .executionDetails(try IBExecutionDetailsEvent.decodeClassic(from: &reader, serverVersion: serverVersion))
            case .executionDataEnd: return .executionDetailsEnd(try IBExecutionDetailsEndEvent.decodeClassic(from: &reader))
            case .commissionAndFeesReport: return .commissionAndFeesReport(try IBCommissionAndFeesReportEvent.decodeClassic(from: &reader))
            case .acctValue: return .accountValue(try IBAccountValueEvent.decodeClassic(from: &reader))
            case .portfolioValue: return .portfolioValue(try IBPortfolioValueEvent.decodeClassic(from: &reader))
            case .acctUpdateTime: return .accountUpdateTime(try IBAccountUpdateTimeEvent.decodeClassic(from: &reader))
            case .acctDownloadEnd: return .accountDataEnd(try IBAccountDataEndEvent.decodeClassic(from: &reader))
            case .positionData: return .position(try IBPositionEvent.decodeClassic(from: &reader))
            case .positionEnd:
                if reader.hasMore { _ = try reader.readInt() }
                return .positionEnd
            case .positionMulti: return .positionMulti(try IBPositionMultiEvent.decodeClassic(from: &reader))
            case .positionMultiEnd: return .positionMultiEnd(try IBPositionMultiEndEvent.decodeClassic(from: &reader))
            case .accountSummary: return .accountSummary(try IBAccountSummaryEvent.decodeClassic(from: &reader))
            case .accountSummaryEnd: return .accountSummaryEnd(try IBAccountSummaryEndEvent.decodeClassic(from: &reader))
            case .accountUpdateMulti: return .accountUpdateMulti(try IBAccountUpdateMultiEvent.decodeClassic(from: &reader))
            case .accountUpdateMultiEnd: return .accountUpdateMultiEnd(try IBAccountUpdateMultiEndEvent.decodeClassic(from: &reader))
            case .pnl: return .pnl(try IBPnLEvent.decodeClassic(from: &reader))
            case .pnlSingle: return .pnlSingle(try IBPnLSingleEvent.decodeClassic(from: &reader))
            case .familyCodes: return .familyCodes(try IBFamilyCodesEvent.decodeClassic(from: &reader))
            }
        }
    }

    public static func decodeEvent(
        fromFramePayload payload: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBEvent {
        let envelope = try IBFrameCodec.decodeMessage(fromFramePayload: payload, serverVersion: serverVersion)
        return try decodeEvent(from: envelope, serverVersion: serverVersion)
    }

    public static func decodeEventFrame(
        _ frame: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBEvent {
        guard let (payload, consumed) = try IBFrameCodec.decodeSingleFrame(from: frame),
              consumed == frame.count
        else {
            throw IBWireError.unexpectedEOF(remainingBytes: frame.count)
        }
        return try decodeEvent(fromFramePayload: payload, serverVersion: serverVersion)
    }
}

private extension IBServerVersion {
    static let cancelHistoricalTicksCompat = IBServerVersion.cancelContractData
}

// MARK: - Stream & Connection Typed Message Extensions

extension IBFrameStreamDecoder {
    /// Pops and decodes the next typed `IBRequest` from the stream buffer, or returns `nil` if more bytes are required.
    public mutating func nextRequest(serverVersion: IBServerVersion = .keelMaximum) throws -> IBRequest? {
        guard let envelope = try nextMessage(serverVersion: serverVersion) else {
            return nil
        }
        return try IBMessageCodec.decodeRequest(from: envelope, serverVersion: serverVersion)
    }

    /// Pops and decodes the next typed `IBEvent` from the stream buffer, or returns `nil` if more bytes are required.
    public mutating func nextEvent(serverVersion: IBServerVersion = .keelMaximum) throws -> IBEvent? {
        guard let envelope = try nextMessage(serverVersion: serverVersion) else {
            return nil
        }
        return try IBMessageCodec.decodeEvent(from: envelope, serverVersion: serverVersion)
    }
}

extension IBFrameConnection {
    /// Encodes and sends a typed `IBRequest` frame for `serverVersion`, when the lock lets it pass. Nothing waits between its answer and
    /// the bytes.
    public func sendRequest(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) async throws {
        try lock.check(request)
        let frame = try IBMessageCodec.encodeRequestFrame(
            request,
            serverVersion: serverVersion,
            encodingOverride: encodingOverride
        )
        try await transport.send(frame)
        noteSent(frame.count)
    }

    /// Reads and decodes the next typed `IBRequest` frame, or returns `nil` on clean EOF.
    public func readRequest(serverVersion: IBServerVersion = .keelMaximum) async throws -> IBRequest? {
        guard let envelope = try await readMessage(serverVersion: serverVersion) else {
            return nil
        }
        return try IBMessageCodec.decodeRequest(from: envelope, serverVersion: serverVersion)
    }

    /// Encodes and sends a typed `IBEvent` frame for `serverVersion`. The other side of the wire: for tests.
    package func sendEvent(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        encodingOverride: IBWirePayloadEncoding? = nil
    ) async throws {
        let frame = try IBMessageCodec.encodeEventFrame(
            event,
            serverVersion: serverVersion,
            encodingOverride: encodingOverride
        )
        try await transport.send(frame)
        noteSent(frame.count)
    }

    /// Reads and decodes the next typed `IBEvent` frame, or returns `nil` on clean EOF.
    public func readEvent(serverVersion: IBServerVersion = .keelMaximum) async throws -> IBEvent? {
        guard let envelope = try await readMessage(serverVersion: serverVersion) else {
            return nil
        }
        return try IBMessageCodec.decodeEvent(from: envelope, serverVersion: serverVersion)
    }
}
