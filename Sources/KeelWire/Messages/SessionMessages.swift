import Foundation

// MARK: - Gateway Configuration Schemas (`sv >= 219` Read, `sv >= 221` Update)

/// IB Gateway Lock and Exit schedule (`LockAndExitConfig`, tags `1..3`; `GATEWAY-FACTS.md` §Settings and connection).
public struct IBLockAndExitConfig: Sendable, Equatable, Hashable {
    /// Time of day string (e.g. `"11:45"`). Proto tag `1`.
    public var autoLogoffTime: String?
    /// `"AM"` or `"PM"`. Proto tag `2`.
    public var autoLogoffPeriod: String?
    /// `"restart"` or `"logoff"`. Proto tag `3`.
    public var autoLogoffType: String?

    public init(
        autoLogoffTime: String? = nil,
        autoLogoffPeriod: String? = nil,
        autoLogoffType: String? = nil
    ) {
        self.autoLogoffTime = autoLogoffTime
        self.autoLogoffPeriod = autoLogoffPeriod
        self.autoLogoffType = autoLogoffType
    }

    public var isAutoRestart: Bool {
        autoLogoffType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "restart"
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, autoLogoffTime)
        writer.writeString(fieldNumber: 2, autoLogoffPeriod)
        writer.writeString(fieldNumber: 3, autoLogoffType)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBLockAndExitConfig {
        var config = IBLockAndExitConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                config.autoLogoffTime = try reader.readString()
            case (2, .lengthDelimited):
                config.autoLogoffPeriod = try reader.readString()
            case (3, .lengthDelimited):
                config.autoLogoffType = try reader.readString()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return config
    }
}

/// Dialog message override entry (`MessageConfig`, tags `1..5`).
public struct IBMessageConfig: Sendable, Equatable, Hashable {
    public var id: Int32?
    public var title: String?
    public var message: String?
    public var defaultAction: String?
    public var enabled: Bool?

    public init(
        id: Int32? = nil,
        title: String? = nil,
        message: String? = nil,
        defaultAction: String? = nil,
        enabled: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.defaultAction = defaultAction
        self.enabled = enabled
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, id)
        writer.writeString(fieldNumber: 2, title)
        writer.writeString(fieldNumber: 3, message)
        writer.writeString(fieldNumber: 4, defaultAction)
        writer.writeBool(fieldNumber: 5, enabled)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMessageConfig {
        var item = IBMessageConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                item.id = try reader.readInt32()
            case (2, .lengthDelimited):
                item.title = try reader.readString()
            case (3, .lengthDelimited):
                item.message = try reader.readString()
            case (4, .lengthDelimited):
                item.defaultAction = try reader.readString()
            case (5, .varint):
                item.enabled = try reader.readBool()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return item
    }
}

/// API order precaution flags (`ApiPrecautionsConfig`, tags `1..10`).
public struct IBApiPrecautionsConfig: Sendable, Equatable, Hashable {
    public var bypassOrderPrecautions: Bool?
    public var bypassBondWarning: Bool?
    public var bypassNegativeYieldConfirmation: Bool?
    public var bypassCalledBondWarning: Bool?
    public var bypassSameActionPairTradeWarning: Bool?
    public var bypassFlaggedAccountsWarning: Bool?
    public var bypassPriceBasedVolatilityWarning: Bool?
    public var bypassRedirectOrderWarning: Bool?
    public var bypassNoOverfillProtection: Bool?
    public var bypassRouteMarketableToBBO: Bool?

    public init(
        bypassOrderPrecautions: Bool? = nil,
        bypassBondWarning: Bool? = nil,
        bypassNegativeYieldConfirmation: Bool? = nil,
        bypassCalledBondWarning: Bool? = nil,
        bypassSameActionPairTradeWarning: Bool? = nil,
        bypassFlaggedAccountsWarning: Bool? = nil,
        bypassPriceBasedVolatilityWarning: Bool? = nil,
        bypassRedirectOrderWarning: Bool? = nil,
        bypassNoOverfillProtection: Bool? = nil,
        bypassRouteMarketableToBBO: Bool? = nil
    ) {
        self.bypassOrderPrecautions = bypassOrderPrecautions
        self.bypassBondWarning = bypassBondWarning
        self.bypassNegativeYieldConfirmation = bypassNegativeYieldConfirmation
        self.bypassCalledBondWarning = bypassCalledBondWarning
        self.bypassSameActionPairTradeWarning = bypassSameActionPairTradeWarning
        self.bypassFlaggedAccountsWarning = bypassFlaggedAccountsWarning
        self.bypassPriceBasedVolatilityWarning = bypassPriceBasedVolatilityWarning
        self.bypassRedirectOrderWarning = bypassRedirectOrderWarning
        self.bypassNoOverfillProtection = bypassNoOverfillProtection
        self.bypassRouteMarketableToBBO = bypassRouteMarketableToBBO
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeBool(fieldNumber: 1, bypassOrderPrecautions)
        writer.writeBool(fieldNumber: 2, bypassBondWarning)
        writer.writeBool(fieldNumber: 3, bypassNegativeYieldConfirmation)
        writer.writeBool(fieldNumber: 4, bypassCalledBondWarning)
        writer.writeBool(fieldNumber: 5, bypassSameActionPairTradeWarning)
        writer.writeBool(fieldNumber: 6, bypassFlaggedAccountsWarning)
        writer.writeBool(fieldNumber: 7, bypassPriceBasedVolatilityWarning)
        writer.writeBool(fieldNumber: 8, bypassRedirectOrderWarning)
        writer.writeBool(fieldNumber: 9, bypassNoOverfillProtection)
        writer.writeBool(fieldNumber: 10, bypassRouteMarketableToBBO)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBApiPrecautionsConfig {
        var cfg = IBApiPrecautionsConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): cfg.bypassOrderPrecautions = try reader.readBool()
            case (2, .varint): cfg.bypassBondWarning = try reader.readBool()
            case (3, .varint): cfg.bypassNegativeYieldConfirmation = try reader.readBool()
            case (4, .varint): cfg.bypassCalledBondWarning = try reader.readBool()
            case (5, .varint): cfg.bypassSameActionPairTradeWarning = try reader.readBool()
            case (6, .varint): cfg.bypassFlaggedAccountsWarning = try reader.readBool()
            case (7, .varint): cfg.bypassPriceBasedVolatilityWarning = try reader.readBool()
            case (8, .varint): cfg.bypassRedirectOrderWarning = try reader.readBool()
            case (9, .varint): cfg.bypassNoOverfillProtection = try reader.readBool()
            case (10, .varint): cfg.bypassRouteMarketableToBBO = try reader.readBool()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return cfg
    }
}

/// API Settings block (`ApiSettingsConfig`, tags `1..36`; `IB-INTERFACES.md` §2.8, `GATEWAY-FACTS.md` §Settings and connection).
public struct IBApiSettingsConfig: Sendable, Equatable, Hashable {
    public var readOnlyApi: Bool?
    public var totalQuantityForMutualFunds: Bool?
    public var downloadOpenOrdersOnConnection: Bool?
    public var includeVirtualFxPositions: Bool?
    public var prepareDailyPnL: Bool?
    public var sendStatusUpdatesForVolatilityOrders: Bool?
    public var encodeApiMessages: String?
    public var socketPort: Int32?
    public var useNegativeAutoRange: Bool?
    public var createApiMessageLogFile: Bool?
    public var includeMarketDataInLogFile: Bool?
    public var exposeTradingScheduleToApi: Bool?
    public var splitInsuredDepositFromCashBalance: Bool?
    public var sendZeroPositionsForTodayOnly: Bool?
    public var letApiAccountRequestsSwitchSubscription: Bool?
    public var useAccountGroupsWithAllocationMethods: Bool?
    public var loggingLevel: String?
    public var masterClientId: Int32?
    public var bulkDataTimeout: Int32?
    public var componentExchSeparator: String?
    public var showForexDataIn1_10Pips: Bool?
    public var allowForexTradingIn1_10Pips: Bool?
    public var roundAccountValuesToNearestWholeNumber: Bool?
    public var sendMarketDataInLotsForUsStocks: Bool?
    public var showAdvancedOrderRejectInUi: Bool?
    public var rejectMessagesAboveMaxRate: Bool?
    public var maintainConnectionOnIncorrectFields: Bool?
    public var compatibilityModeNasdaqStocks: Bool?
    public var sendInstrumentTimezone: String?
    public var sendForexDataInCompatibilityMode: Bool?
    public var maintainAndResubmitOrdersOnReconnect: Bool?
    public var historicalDataMaxSize: Int32?
    public var autoReportNettingEventContractTrades: Bool?
    public var optionExerciseRequestType: String?
    public var allowLocalhostOnly: Bool?
    public var trustedIPs: [String]

    public init(
        readOnlyApi: Bool? = nil,
        totalQuantityForMutualFunds: Bool? = nil,
        downloadOpenOrdersOnConnection: Bool? = nil,
        includeVirtualFxPositions: Bool? = nil,
        prepareDailyPnL: Bool? = nil,
        sendStatusUpdatesForVolatilityOrders: Bool? = nil,
        encodeApiMessages: String? = nil,
        socketPort: Int32? = nil,
        useNegativeAutoRange: Bool? = nil,
        createApiMessageLogFile: Bool? = nil,
        includeMarketDataInLogFile: Bool? = nil,
        exposeTradingScheduleToApi: Bool? = nil,
        splitInsuredDepositFromCashBalance: Bool? = nil,
        sendZeroPositionsForTodayOnly: Bool? = nil,
        letApiAccountRequestsSwitchSubscription: Bool? = nil,
        useAccountGroupsWithAllocationMethods: Bool? = nil,
        loggingLevel: String? = nil,
        masterClientId: Int32? = nil,
        bulkDataTimeout: Int32? = nil,
        componentExchSeparator: String? = nil,
        showForexDataIn1_10Pips: Bool? = nil,
        allowForexTradingIn1_10Pips: Bool? = nil,
        roundAccountValuesToNearestWholeNumber: Bool? = nil,
        sendMarketDataInLotsForUsStocks: Bool? = nil,
        showAdvancedOrderRejectInUi: Bool? = nil,
        rejectMessagesAboveMaxRate: Bool? = nil,
        maintainConnectionOnIncorrectFields: Bool? = nil,
        compatibilityModeNasdaqStocks: Bool? = nil,
        sendInstrumentTimezone: String? = nil,
        sendForexDataInCompatibilityMode: Bool? = nil,
        maintainAndResubmitOrdersOnReconnect: Bool? = nil,
        historicalDataMaxSize: Int32? = nil,
        autoReportNettingEventContractTrades: Bool? = nil,
        optionExerciseRequestType: String? = nil,
        allowLocalhostOnly: Bool? = nil,
        trustedIPs: [String] = []
    ) {
        self.readOnlyApi = readOnlyApi
        self.totalQuantityForMutualFunds = totalQuantityForMutualFunds
        self.downloadOpenOrdersOnConnection = downloadOpenOrdersOnConnection
        self.includeVirtualFxPositions = includeVirtualFxPositions
        self.prepareDailyPnL = prepareDailyPnL
        self.sendStatusUpdatesForVolatilityOrders = sendStatusUpdatesForVolatilityOrders
        self.encodeApiMessages = encodeApiMessages
        self.socketPort = socketPort
        self.useNegativeAutoRange = useNegativeAutoRange
        self.createApiMessageLogFile = createApiMessageLogFile
        self.includeMarketDataInLogFile = includeMarketDataInLogFile
        self.exposeTradingScheduleToApi = exposeTradingScheduleToApi
        self.splitInsuredDepositFromCashBalance = splitInsuredDepositFromCashBalance
        self.sendZeroPositionsForTodayOnly = sendZeroPositionsForTodayOnly
        self.letApiAccountRequestsSwitchSubscription = letApiAccountRequestsSwitchSubscription
        self.useAccountGroupsWithAllocationMethods = useAccountGroupsWithAllocationMethods
        self.loggingLevel = loggingLevel
        self.masterClientId = masterClientId
        self.bulkDataTimeout = bulkDataTimeout
        self.componentExchSeparator = componentExchSeparator
        self.showForexDataIn1_10Pips = showForexDataIn1_10Pips
        self.allowForexTradingIn1_10Pips = allowForexTradingIn1_10Pips
        self.roundAccountValuesToNearestWholeNumber = roundAccountValuesToNearestWholeNumber
        self.sendMarketDataInLotsForUsStocks = sendMarketDataInLotsForUsStocks
        self.showAdvancedOrderRejectInUi = showAdvancedOrderRejectInUi
        self.rejectMessagesAboveMaxRate = rejectMessagesAboveMaxRate
        self.maintainConnectionOnIncorrectFields = maintainConnectionOnIncorrectFields
        self.compatibilityModeNasdaqStocks = compatibilityModeNasdaqStocks
        self.sendInstrumentTimezone = sendInstrumentTimezone
        self.sendForexDataInCompatibilityMode = sendForexDataInCompatibilityMode
        self.maintainAndResubmitOrdersOnReconnect = maintainAndResubmitOrdersOnReconnect
        self.historicalDataMaxSize = historicalDataMaxSize
        self.autoReportNettingEventContractTrades = autoReportNettingEventContractTrades
        self.optionExerciseRequestType = optionExerciseRequestType
        self.allowLocalhostOnly = allowLocalhostOnly
        self.trustedIPs = trustedIPs
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeBool(fieldNumber: 1, readOnlyApi)
        writer.writeBool(fieldNumber: 2, totalQuantityForMutualFunds)
        writer.writeBool(fieldNumber: 3, downloadOpenOrdersOnConnection)
        writer.writeBool(fieldNumber: 4, includeVirtualFxPositions)
        writer.writeBool(fieldNumber: 5, prepareDailyPnL)
        writer.writeBool(fieldNumber: 6, sendStatusUpdatesForVolatilityOrders)
        writer.writeString(fieldNumber: 7, encodeApiMessages)
        writer.writeInt32(fieldNumber: 8, socketPort)
        writer.writeBool(fieldNumber: 9, useNegativeAutoRange)
        writer.writeBool(fieldNumber: 10, createApiMessageLogFile)
        writer.writeBool(fieldNumber: 11, includeMarketDataInLogFile)
        writer.writeBool(fieldNumber: 12, exposeTradingScheduleToApi)
        writer.writeBool(fieldNumber: 13, splitInsuredDepositFromCashBalance)
        writer.writeBool(fieldNumber: 14, sendZeroPositionsForTodayOnly)
        writer.writeBool(fieldNumber: 15, letApiAccountRequestsSwitchSubscription)
        writer.writeBool(fieldNumber: 16, useAccountGroupsWithAllocationMethods)
        writer.writeString(fieldNumber: 17, loggingLevel)
        writer.writeInt32(fieldNumber: 18, masterClientId)
        writer.writeInt32(fieldNumber: 19, bulkDataTimeout)
        writer.writeString(fieldNumber: 20, componentExchSeparator)
        writer.writeBool(fieldNumber: 21, showForexDataIn1_10Pips)
        writer.writeBool(fieldNumber: 22, allowForexTradingIn1_10Pips)
        writer.writeBool(fieldNumber: 23, roundAccountValuesToNearestWholeNumber)
        writer.writeBool(fieldNumber: 24, sendMarketDataInLotsForUsStocks)
        writer.writeBool(fieldNumber: 25, showAdvancedOrderRejectInUi)
        writer.writeBool(fieldNumber: 26, rejectMessagesAboveMaxRate)
        writer.writeBool(fieldNumber: 27, maintainConnectionOnIncorrectFields)
        writer.writeBool(fieldNumber: 28, compatibilityModeNasdaqStocks)
        writer.writeString(fieldNumber: 29, sendInstrumentTimezone)
        writer.writeBool(fieldNumber: 30, sendForexDataInCompatibilityMode)
        writer.writeBool(fieldNumber: 31, maintainAndResubmitOrdersOnReconnect)
        writer.writeInt32(fieldNumber: 32, historicalDataMaxSize)
        writer.writeBool(fieldNumber: 33, autoReportNettingEventContractTrades)
        writer.writeString(fieldNumber: 34, optionExerciseRequestType)
        writer.writeBool(fieldNumber: 35, allowLocalhostOnly)
        writer.writeRepeatedStrings(fieldNumber: 36, trustedIPs)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBApiSettingsConfig {
        var cfg = IBApiSettingsConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): cfg.readOnlyApi = try reader.readBool()
            case (2, .varint): cfg.totalQuantityForMutualFunds = try reader.readBool()
            case (3, .varint): cfg.downloadOpenOrdersOnConnection = try reader.readBool()
            case (4, .varint): cfg.includeVirtualFxPositions = try reader.readBool()
            case (5, .varint): cfg.prepareDailyPnL = try reader.readBool()
            case (6, .varint): cfg.sendStatusUpdatesForVolatilityOrders = try reader.readBool()
            case (7, .lengthDelimited): cfg.encodeApiMessages = try reader.readString()
            case (8, .varint): cfg.socketPort = try reader.readInt32()
            case (9, .varint): cfg.useNegativeAutoRange = try reader.readBool()
            case (10, .varint): cfg.createApiMessageLogFile = try reader.readBool()
            case (11, .varint): cfg.includeMarketDataInLogFile = try reader.readBool()
            case (12, .varint): cfg.exposeTradingScheduleToApi = try reader.readBool()
            case (13, .varint): cfg.splitInsuredDepositFromCashBalance = try reader.readBool()
            case (14, .varint): cfg.sendZeroPositionsForTodayOnly = try reader.readBool()
            case (15, .varint): cfg.letApiAccountRequestsSwitchSubscription = try reader.readBool()
            case (16, .varint): cfg.useAccountGroupsWithAllocationMethods = try reader.readBool()
            case (17, .lengthDelimited): cfg.loggingLevel = try reader.readString()
            case (18, .varint): cfg.masterClientId = try reader.readInt32()
            case (19, .varint): cfg.bulkDataTimeout = try reader.readInt32()
            case (20, .lengthDelimited): cfg.componentExchSeparator = try reader.readString()
            case (21, .varint): cfg.showForexDataIn1_10Pips = try reader.readBool()
            case (22, .varint): cfg.allowForexTradingIn1_10Pips = try reader.readBool()
            case (23, .varint): cfg.roundAccountValuesToNearestWholeNumber = try reader.readBool()
            case (24, .varint): cfg.sendMarketDataInLotsForUsStocks = try reader.readBool()
            case (25, .varint): cfg.showAdvancedOrderRejectInUi = try reader.readBool()
            case (26, .varint): cfg.rejectMessagesAboveMaxRate = try reader.readBool()
            case (27, .varint): cfg.maintainConnectionOnIncorrectFields = try reader.readBool()
            case (28, .varint): cfg.compatibilityModeNasdaqStocks = try reader.readBool()
            case (29, .lengthDelimited): cfg.sendInstrumentTimezone = try reader.readString()
            case (30, .varint): cfg.sendForexDataInCompatibilityMode = try reader.readBool()
            case (31, .varint): cfg.maintainAndResubmitOrdersOnReconnect = try reader.readBool()
            case (32, .varint): cfg.historicalDataMaxSize = try reader.readInt32()
            case (33, .varint): cfg.autoReportNettingEventContractTrades = try reader.readBool()
            case (34, .lengthDelimited): cfg.optionExerciseRequestType = try reader.readString()
            case (35, .varint): cfg.allowLocalhostOnly = try reader.readBool()
            case (36, .lengthDelimited): cfg.trustedIPs.append(try reader.readString())
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return cfg
    }
}

/// Combined API Precautions + Settings block (`ApiConfig`, tags `1..2`).
public struct IBApiConfig: Sendable, Equatable, Hashable {
    public var precautions: IBApiPrecautionsConfig?
    public var settings: IBApiSettingsConfig?

    public init(
        precautions: IBApiPrecautionsConfig? = nil,
        settings: IBApiSettingsConfig? = nil
    ) {
        self.precautions = precautions
        self.settings = settings
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        if let precautions {
            writer.writeNestedMessage(fieldNumber: 1) { precautions.encodeProto(into: &$0) }
        }
        if let settings {
            writer.writeNestedMessage(fieldNumber: 2) { settings.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBApiConfig {
        var cfg = IBApiConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                cfg.precautions = try IBApiPrecautionsConfig.decodeProto(from: &sub)
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                cfg.settings = try IBApiSettingsConfig.decodeProto(from: &sub)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return cfg
    }
}

/// Orders SMART routing settings (`OrdersSmartRoutingConfig`, tags `1..4`).
public struct IBOrdersSmartRoutingConfig: Sendable, Equatable, Hashable {
    public var seekPriceImprovement: Bool?
    public var preOpenReroute: Bool?
    public var doNotRouteToDarkPools: Bool?
    public var defaultAlgorithm: String?

    public init(
        seekPriceImprovement: Bool? = nil,
        preOpenReroute: Bool? = nil,
        doNotRouteToDarkPools: Bool? = nil,
        defaultAlgorithm: String? = nil
    ) {
        self.seekPriceImprovement = seekPriceImprovement
        self.preOpenReroute = preOpenReroute
        self.doNotRouteToDarkPools = doNotRouteToDarkPools
        self.defaultAlgorithm = defaultAlgorithm
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeBool(fieldNumber: 1, seekPriceImprovement)
        writer.writeBool(fieldNumber: 2, preOpenReroute)
        writer.writeBool(fieldNumber: 3, doNotRouteToDarkPools)
        writer.writeString(fieldNumber: 4, defaultAlgorithm)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBOrdersSmartRoutingConfig {
        var cfg = IBOrdersSmartRoutingConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): cfg.seekPriceImprovement = try reader.readBool()
            case (2, .varint): cfg.preOpenReroute = try reader.readBool()
            case (3, .varint): cfg.doNotRouteToDarkPools = try reader.readBool()
            case (4, .lengthDelimited): cfg.defaultAlgorithm = try reader.readString()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return cfg
    }
}

/// Orders configuration block (`OrdersConfig`, tag `1`).
public struct IBOrdersConfig: Sendable, Equatable, Hashable {
    public var smartRouting: IBOrdersSmartRoutingConfig?

    public init(smartRouting: IBOrdersSmartRoutingConfig? = nil) {
        self.smartRouting = smartRouting
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        if let smartRouting {
            writer.writeNestedMessage(fieldNumber: 1) { smartRouting.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBOrdersConfig {
        var cfg = IBOrdersConfig()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                cfg.smartRouting = try IBOrdersSmartRoutingConfig.decodeProto(from: &sub)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return cfg
    }
}

/// Configuration update confirmation warning (`UpdateConfigWarning`, tags `1..3`).
public struct IBUpdateConfigWarning: Sendable, Equatable, Hashable {
    public var messageId: Int32?
    public var title: String?
    public var message: String?

    public init(
        messageId: Int32? = nil,
        title: String? = nil,
        message: String? = nil
    ) {
        self.messageId = messageId
        self.title = title
        self.message = message
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, messageId)
        writer.writeString(fieldNumber: 2, title)
        writer.writeString(fieldNumber: 3, message)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBUpdateConfigWarning {
        var warning = IBUpdateConfigWarning()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): warning.messageId = try reader.readInt32()
            case (2, .lengthDelimited): warning.title = try reader.readString()
            case (3, .lengthDelimited): warning.message = try reader.readString()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return warning
    }
}

// MARK: - Outgoing Session & Config Requests

/// `START_API` (`OUT 71`, Protobuf from `sv 213`).
public struct IBStartApiRequest: Sendable, Equatable, Hashable {
    public var clientId: Int32
    public var optionalCapabilities: String?

    public init(clientId: Int32, optionalCapabilities: String? = nil) {
        self.clientId = clientId
        let trimmed = optionalCapabilities?.isEmpty == true ? nil : optionalCapabilities
        self.optionalCapabilities = trimmed
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, clientId)
        writer.writeNonEmptyString(fieldNumber: 2, optionalCapabilities)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBStartApiRequest {
        var clientId: Int32 = 0
        var optionalCapabilities: String?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                clientId = try reader.readInt32()
            case (2, .lengthDelimited):
                let cap = try reader.readString()
                optionalCapabilities = cap.isEmpty ? nil : cap
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBStartApiRequest(clientId: clientId, optionalCapabilities: optionalCapabilities)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt(2) // VERSION = 2
        writer.writeInt32(clientId)
        try writer.writeString(optionalCapabilities ?? "")
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBStartApiRequest {
        _ = try reader.readInt() // VERSION
        let clientId = try reader.readInt32()
        let cap = reader.hasMore ? try reader.readOptionalString() : nil
        return IBStartApiRequest(clientId: clientId, optionalCapabilities: cap)
    }
}

/// `REQ_IDS` (`OUT 8`, Protobuf from `sv 213`).
public struct IBIdsRequest: Sendable, Equatable, Hashable {
    public var numIds: Int32

    public init(numIds: Int32 = 1) {
        self.numIds = numIds
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, numIds)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBIdsRequest {
        var numIds: Int32 = 1
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                numIds = try reader.readInt32()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBIdsRequest(numIds: numIds)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(numIds)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBIdsRequest {
        _ = try reader.readInt() // VERSION
        let numIds = try reader.readInt32()
        return IBIdsRequest(numIds: numIds)
    }
}

/// `SET_SERVER_LOGLEVEL` (`OUT 14`, Protobuf from `sv 213`).
public struct IBSetServerLogLevelRequest: Sendable, Equatable, Hashable {
    public var logLevel: Int32

    public init(logLevel: Int32) {
        self.logLevel = logLevel
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, logLevel)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSetServerLogLevelRequest {
        var level: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                level = try reader.readInt32()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSetServerLogLevelRequest(logLevel: level)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(logLevel)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSetServerLogLevelRequest {
        _ = try reader.readInt() // VERSION
        return IBSetServerLogLevelRequest(logLevel: try reader.readInt32())
    }
}

/// `REQ_USER_INFO` (`OUT 104`, Protobuf from `sv 212`).
public struct IBUserInfoRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBUserInfoRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBUserInfoRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBUserInfoRequest {
        IBUserInfoRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_CONFIG` (`OUT 108`, Protobuf-only, requires `sv >= 219`).
public struct IBConfigRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBConfigRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBConfigRequest(reqId: reqId)
    }
}

/// `UPDATE_CONFIG` (`OUT 109`, Protobuf-only, requires `sv >= 221`).
public struct IBUpdateConfigRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var lockAndExit: IBLockAndExitConfig?
    public var messages: [IBMessageConfig]
    public var api: IBApiConfig?
    public var orders: IBOrdersConfig?
    public var acceptedWarnings: [IBUpdateConfigWarning]
    public var resetAPIOrderSequence: Bool?

    public init(
        reqId: Int32,
        lockAndExit: IBLockAndExitConfig? = nil,
        messages: [IBMessageConfig] = [],
        api: IBApiConfig? = nil,
        orders: IBOrdersConfig? = nil,
        acceptedWarnings: [IBUpdateConfigWarning] = [],
        resetAPIOrderSequence: Bool? = nil
    ) {
        self.reqId = reqId
        self.lockAndExit = lockAndExit
        self.messages = messages
        self.api = api
        self.orders = orders
        self.acceptedWarnings = acceptedWarnings
        self.resetAPIOrderSequence = resetAPIOrderSequence
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        if let lockAndExit {
            writer.writeNestedMessage(fieldNumber: 2) { lockAndExit.encodeProto(into: &$0) }
        }
        for msg in messages {
            writer.writeNestedMessage(fieldNumber: 3) { msg.encodeProto(into: &$0) }
        }
        if let api {
            writer.writeNestedMessage(fieldNumber: 4) { api.encodeProto(into: &$0) }
        }
        if let orders {
            writer.writeNestedMessage(fieldNumber: 5) { orders.encodeProto(into: &$0) }
        }
        for warning in acceptedWarnings {
            writer.writeNestedMessage(fieldNumber: 6) { warning.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 7, resetAPIOrderSequence)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBUpdateConfigRequest {
        var req = IBUpdateConfigRequest(reqId: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.lockAndExit = try IBLockAndExitConfig.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.messages.append(try IBMessageConfig.decodeProto(from: &sub))
            case (4, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.api = try IBApiConfig.decodeProto(from: &sub)
            case (5, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.orders = try IBOrdersConfig.decodeProto(from: &sub)
            case (6, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.acceptedWarnings.append(try IBUpdateConfigWarning.decodeProto(from: &sub))
            case (7, .varint):
                req.resetAPIOrderSequence = try reader.readBool()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }
}

// MARK: - Incoming Session, Error & Config Events

/// `NEXT_VALID_ID` (`IN 9`).
public struct IBNextValidIdEvent: Sendable, Equatable, Hashable {
    public var orderId: Int32

    public init(orderId: Int32) {
        self.orderId = orderId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNextValidIdEvent {
        var orderId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                orderId = try reader.readInt32()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBNextValidIdEvent(orderId: orderId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(orderId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNextValidIdEvent {
        _ = try reader.readInt() // VERSION
        return IBNextValidIdEvent(orderId: try reader.readInt32())
    }
}

/// `MANAGED_ACCTS` (`IN 15`).
public struct IBManagedAccountsEvent: Sendable, Equatable, Hashable {
    public var accountsList: String

    public init(accountsList: String) {
        self.accountsList = accountsList
    }

    public init(accounts: [String]) {
        self.accountsList = accounts.joined(separator: ",")
    }

    /// Parsed non-empty account identifiers (paper accounts begin with `"D"`, `GATEWAY-FACTS.md` §Account).
    public var accounts: [String] {
        accountsList
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, accountsList)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBManagedAccountsEvent {
        var accountsList = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                accountsList = try reader.readString()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBManagedAccountsEvent(accountsList: accountsList)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        try writer.writeString(accountsList)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBManagedAccountsEvent {
        _ = try reader.readInt() // VERSION
        return IBManagedAccountsEvent(accountsList: try reader.readString())
    }
}

/// `CURRENT_TIME` (`IN 49`).
public struct IBCurrentTimeEvent: Sendable, Equatable, Hashable {
    public var currentTime: Int64

    public init(currentTime: Int64) {
        self.currentTime = currentTime
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, currentTime)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCurrentTimeEvent {
        var currentTime: Int64 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                currentTime = try reader.readInt64()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCurrentTimeEvent(currentTime: currentTime)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt64(currentTime)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCurrentTimeEvent {
        _ = try reader.readInt() // VERSION
        return IBCurrentTimeEvent(currentTime: try reader.readInt64())
    }
}

/// `CURRENT_TIME_IN_MILLIS` (`IN 109`, `sv >= 197`).
public struct IBCurrentTimeInMillisEvent: Sendable, Equatable, Hashable {
    public var currentTimeInMillis: Int64

    public init(currentTimeInMillis: Int64) {
        self.currentTimeInMillis = currentTimeInMillis
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, currentTimeInMillis)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCurrentTimeInMillisEvent {
        var millis: Int64 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                millis = try reader.readInt64()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCurrentTimeInMillisEvent(currentTimeInMillis: millis)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt64(currentTimeInMillis)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCurrentTimeInMillisEvent {
        IBCurrentTimeInMillisEvent(currentTimeInMillis: try reader.readInt64())
    }
}

/// `ERR_MSG` (`IN 4`, tags `1..5`; `IB-INTERFACES.md` §2.7, `GATEWAY-FACTS.md`, `ANSWERS.md`).
public struct IBErrorMessageEvent: Sendable, Equatable, Hashable {
    /// Request or order ID (`-1` for system, farm, or connection notices). Proto tag `1`.
    public var id: Int32
    /// Gateway-reported error timestamp (`sv >= 194`). Proto tag `2`.
    public var errorTime: Int64?
    /// Numeric IB error or notice code. Proto tag `3`.
    public var errorCode: Int32
    /// IB error or notice text. Proto tag `4`.
    public var errorMsg: String
    /// Optional structured JSON override payload (`sv >= 166`). Proto tag `5`.
    public var advancedOrderRejectJson: String?

    public init(
        id: Int32 = IBWireSentinels.noValidId,
        errorTime: Int64? = nil,
        errorCode: Int32,
        errorMsg: String,
        advancedOrderRejectJson: String? = nil
    ) {
        self.id = id
        self.errorTime = (errorTime == 0) ? nil : errorTime
        self.errorCode = errorCode
        self.errorMsg = errorMsg
        let trimmedJson = advancedOrderRejectJson?.isEmpty == true ? nil : advancedOrderRejectJson
        self.advancedOrderRejectJson = trimmedJson
    }

    /// True when `errorCode == 165` and the text indicates an empty scanner result (`"no items retrieved"`, `ANSWERS.md` & `GATEWAY-FACTS.md`).
    public var isEmptyScannerResult: Bool {
        errorCode == 165 && errorMsg.localizedCaseInsensitiveContains("no items retrieved")
    }

    /// True when `errorCode == 2152` naming depth exchanges that are not subscribed (a note, not an error; `ANSWERS.md` & `GATEWAY-FACTS.md`).
    public var isDepthUnsubscribedExchangeNote: Bool {
        errorCode == 2152
    }

    /// True when `errorCode` is a farm or informational notice (`2100..2199`, `165`, `399`, `404`, `2109`, `2152`, `2161`).
    public var isInformationalNotice: Bool {
        if isDepthUnsubscribedExchangeNote || isEmptyScannerResult {
            return true
        }
        switch errorCode {
        case 165, 399, 404, 2100...2109, 2119, 2148, 2152, 2157, 2158, 2161, 2172, 2189:
            return true
        default:
            return false
        }
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, id)
        writer.writeInt64(fieldNumber: 2, errorTime)
        writer.writeInt32(fieldNumber: 3, errorCode)
        writer.writeString(fieldNumber: 4, errorMsg)
        writer.writeNonEmptyString(fieldNumber: 5, advancedOrderRejectJson)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBErrorMessageEvent {
        var id: Int32 = IBWireSentinels.noValidId
        var errorTime: Int64?
        var errorCode: Int32 = 0
        var errorMsg = ""
        var advancedJson: String?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                id = try reader.readInt32()
            case (2, .varint):
                let t = try reader.readInt64()
                errorTime = (t == 0) ? nil : t
            case (3, .varint):
                errorCode = try reader.readInt32()
            case (4, .lengthDelimited):
                errorMsg = try reader.readString()
            case (5, .lengthDelimited):
                let json = try reader.readString()
                advancedJson = json.isEmpty ? nil : json
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBErrorMessageEvent(
            id: id,
            errorTime: errorTime,
            errorCode: errorCode,
            errorMsg: errorMsg,
            advancedOrderRejectJson: advancedJson
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        if !serverVersion.supportsErrorTime {
            writer.writeInt(2) // VERSION = 2
        }
        writer.writeInt32(id)
        writer.writeInt32(errorCode)
        try writer.writeRawUTF8String(errorMsg)
        try writer.writeRawUTF8String(advancedOrderRejectJson ?? "")
        if serverVersion.supportsErrorTime {
            writer.writeInt64(errorTime ?? 0)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBErrorMessageEvent {
        if !serverVersion.supportsErrorTime {
            _ = try reader.readInt() // VERSION
        }
        let id = try reader.readInt32()
        let code = try reader.readInt32()
        let message = try reader.readUnicodeUnescapedString()
        let advancedJson = reader.hasMore ? try reader.readUnicodeUnescapedString() : ""
        var errorTime: Int64?
        if serverVersion.supportsErrorTime, reader.hasMore {
            let parsedTime = try reader.readInt64()
            errorTime = (parsedTime == 0) ? nil : parsedTime
        }
        return IBErrorMessageEvent(
            id: id,
            errorTime: errorTime,
            errorCode: code,
            errorMsg: message,
            advancedOrderRejectJson: advancedJson.isEmpty ? nil : advancedJson
        )
    }
}

/// `USER_INFO` (`IN 107`).
public struct IBUserInfoEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var whiteBrandingId: String?

    public init(reqId: Int32, whiteBrandingId: String? = nil) {
        self.reqId = reqId
        self.whiteBrandingId = (whiteBrandingId?.isEmpty == true) ? nil : whiteBrandingId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, whiteBrandingId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBUserInfoEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var branding: String?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                let s = try reader.readString()
                branding = s.isEmpty ? nil : s
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBUserInfoEvent(reqId: reqId, whiteBrandingId: branding)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(whiteBrandingId ?? "")
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBUserInfoEvent {
        let reqId = try reader.readInt32()
        let branding = try reader.readOptionalString()
        return IBUserInfoEvent(reqId: reqId, whiteBrandingId: branding)
    }
}

/// `CONFIG_RESPONSE` (`IN 110`, Protobuf-only, `sv >= 219`).
public struct IBConfigResponseEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var lockAndExit: IBLockAndExitConfig?
    public var messages: [IBMessageConfig]
    public var api: IBApiConfig?
    public var orders: IBOrdersConfig?

    public init(
        reqId: Int32,
        lockAndExit: IBLockAndExitConfig? = nil,
        messages: [IBMessageConfig] = [],
        api: IBApiConfig? = nil,
        orders: IBOrdersConfig? = nil
    ) {
        self.reqId = reqId
        self.lockAndExit = lockAndExit
        self.messages = messages
        self.api = api
        self.orders = orders
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        if let lockAndExit {
            writer.writeNestedMessage(fieldNumber: 2) { lockAndExit.encodeProto(into: &$0) }
        }
        for msg in messages {
            writer.writeNestedMessage(fieldNumber: 3) { msg.encodeProto(into: &$0) }
        }
        if let api {
            writer.writeNestedMessage(fieldNumber: 4) { api.encodeProto(into: &$0) }
        }
        if let orders {
            writer.writeNestedMessage(fieldNumber: 5) { orders.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBConfigResponseEvent {
        var event = IBConfigResponseEvent(reqId: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                event.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                event.lockAndExit = try IBLockAndExitConfig.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                event.messages.append(try IBMessageConfig.decodeProto(from: &sub))
            case (4, .lengthDelimited):
                var sub = try reader.readSubmessage()
                event.api = try IBApiConfig.decodeProto(from: &sub)
            case (5, .lengthDelimited):
                var sub = try reader.readSubmessage()
                event.orders = try IBOrdersConfig.decodeProto(from: &sub)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return event
    }
}

/// `UPDATE_CONFIG_RESPONSE` (`IN 111`, Protobuf-only, `sv >= 221`).
public struct IBUpdateConfigResponseEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var status: String?
    public var message: String?
    public var changedFields: [String]
    public var errors: [String]
    public var warnings: [IBUpdateConfigWarning]

    public init(
        reqId: Int32,
        status: String? = nil,
        message: String? = nil,
        changedFields: [String] = [],
        errors: [String] = [],
        warnings: [IBUpdateConfigWarning] = []
    ) {
        self.reqId = reqId
        self.status = status
        self.message = message
        self.changedFields = changedFields
        self.errors = errors
        self.warnings = warnings
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, status)
        writer.writeString(fieldNumber: 3, message)
        writer.writeRepeatedStrings(fieldNumber: 4, changedFields)
        writer.writeRepeatedStrings(fieldNumber: 5, errors)
        for warning in warnings {
            writer.writeNestedMessage(fieldNumber: 6) { warning.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBUpdateConfigResponseEvent {
        var event = IBUpdateConfigResponseEvent(reqId: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                event.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                event.status = try reader.readString()
            case (3, .lengthDelimited):
                event.message = try reader.readString()
            case (4, .lengthDelimited):
                event.changedFields.append(try reader.readString())
            case (5, .lengthDelimited):
                event.errors.append(try reader.readString())
            case (6, .lengthDelimited):
                var sub = try reader.readSubmessage()
                event.warnings.append(try IBUpdateConfigWarning.decodeProto(from: &sub))
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return event
    }
}
