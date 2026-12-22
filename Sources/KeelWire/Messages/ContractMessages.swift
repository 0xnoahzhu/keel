import Foundation
import KeelDomain

// MARK: - Wire Contract & Security Definition Schemas

/// Combo leg carried inside `IBWireContract.comboLegs` (`ComboLeg`, tags `1..9`; `IB-INTERFACES.md` §4.2 #20).
public struct IBWireComboLeg: Sendable, Equatable, Hashable {
    public var conId: Int32
    public var ratio: Int32
    public var action: String
    public var exchange: String
    public var openClose: Int32?
    public var shortSalesSlot: Int32?
    public var designatedLocation: String?
    public var exemptCode: Int32?
    /// Per-leg limit price for `BAG` combos (`ComboLeg.perLegPrice`, tag `9`).
    public var perLegPrice: Double?

    public init(
        conId: Int32,
        ratio: Int32,
        action: String,
        exchange: String = "SMART",
        openClose: Int32? = nil,
        shortSalesSlot: Int32? = nil,
        designatedLocation: String? = nil,
        exemptCode: Int32? = nil,
        perLegPrice: Double? = nil
    ) {
        self.conId = conId
        self.ratio = ratio
        self.action = action
        self.exchange = exchange
        self.openClose = openClose
        self.shortSalesSlot = shortSalesSlot
        self.designatedLocation = (designatedLocation?.isEmpty == true) ? nil : designatedLocation
        self.exemptCode = exemptCode
        self.perLegPrice = IBWireSentinels.normalizeOptionalDouble(perLegPrice)
    }

    public init(domainLeg: ComboOrderLeg) {
        self.init(
            conId: Int32(domainLeg.conId),
            ratio: Int32(domainLeg.ratio),
            action: domainLeg.side.rawValue,
            exchange: domainLeg.exchange,
            perLegPrice: domainLeg.perLegPrice
        )
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, conId)
        writer.writeInt32(fieldNumber: 2, ratio)
        writer.writeNonEmptyString(fieldNumber: 3, action)
        writer.writeNonEmptyString(fieldNumber: 4, exchange)
        writer.writeInt32(fieldNumber: 5, openClose)
        writer.writeInt32(fieldNumber: 6, shortSalesSlot)
        writer.writeNonEmptyString(fieldNumber: 7, designatedLocation)
        writer.writeInt32(fieldNumber: 8, exemptCode)
        writer.writeDouble(fieldNumber: 9, perLegPrice)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireComboLeg {
        var leg = IBWireComboLeg(conId: 0, ratio: 1, action: "", exchange: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): leg.conId = try reader.readInt32()
            case (2, .varint): leg.ratio = try reader.readInt32()
            case (3, .lengthDelimited): leg.action = try reader.readString()
            case (4, .lengthDelimited): leg.exchange = try reader.readString()
            case (5, .varint): leg.openClose = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (6, .varint): leg.shortSalesSlot = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (7, .lengthDelimited):
                let loc = try reader.readString()
                leg.designatedLocation = loc.isEmpty ? nil : loc
            case (8, .varint): leg.exemptCode = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (9, .fixed64): leg.perLegPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return leg
    }
}

/// Optional delta-neutral underlying attachment (`DeltaNeutralContract`, tags `1..3`).
public struct IBWireDeltaNeutralContract: Sendable, Equatable, Hashable {
    public var conId: Int32
    public var delta: Double
    public var price: Double

    public init(conId: Int32, delta: Double, price: Double) {
        self.conId = conId
        self.delta = delta
        self.price = price
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, conId)
        writer.writeDouble(fieldNumber: 2, delta)
        writer.writeDouble(fieldNumber: 3, price)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireDeltaNeutralContract {
        var conId: Int32 = 0
        var delta: Double = 0
        var price: Double = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): conId = try reader.readInt32()
            case (2, .fixed64): delta = try reader.readDouble()
            case (3, .fixed64): price = try reader.readDouble()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBWireDeltaNeutralContract(conId: conId, delta: delta, price: price)
    }
}

/// Wire contract schema for US stocks/ETFs (`STK`), listed options (`OPT`), multi-leg combos (`BAG`), and read-only indices (`IND`) (`Contract`, tags `1..21`).
public struct IBWireContract: Sendable, Equatable, Hashable {
    public var conId: Int32?
    public var symbol: String
    public var secType: String
    public var lastTradeDateOrContractMonth: String?
    public var strike: Double?
    public var right: String?
    /// Contract multiplier (`double` in `Contract.proto` tag `7`, string in Classic wire format).
    public var multiplier: Double?
    public var exchange: String
    public var primaryExch: String?
    public var currency: String
    public var localSymbol: String?
    public var tradingClass: String?
    public var secIdType: String?
    public var secId: String?
    public var description: String?
    public var issuerId: String?
    public var deltaNeutralContract: IBWireDeltaNeutralContract?
    public var includeExpired: Bool?
    public var comboLegsDescrip: String?
    public var comboLegs: [IBWireComboLeg]
    /// Separate `YYYYMMDD` expiration date (`sv >= 182`, tag `21`).
    public var lastTradeDate: String?

    public init(
        conId: Int32? = nil,
        symbol: String = "",
        secType: String = "STK",
        lastTradeDateOrContractMonth: String? = nil,
        strike: Double? = nil,
        right: String? = nil,
        multiplier: Double? = nil,
        exchange: String = "SMART",
        primaryExch: String? = nil,
        currency: String = "USD",
        localSymbol: String? = nil,
        tradingClass: String? = nil,
        secIdType: String? = nil,
        secId: String? = nil,
        description: String? = nil,
        issuerId: String? = nil,
        deltaNeutralContract: IBWireDeltaNeutralContract? = nil,
        includeExpired: Bool? = nil,
        comboLegsDescrip: String? = nil,
        comboLegs: [IBWireComboLeg] = [],
        lastTradeDate: String? = nil
    ) {
        self.conId = (conId == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(conId)
        self.symbol = symbol
        self.secType = secType
        self.lastTradeDateOrContractMonth = Self.nonEmpty(lastTradeDateOrContractMonth)
        let normalizedStrike = IBWireSentinels.normalizeOptionalDouble(strike)
        self.strike = (normalizedStrike == 0 && secType != "OPT") ? nil : normalizedStrike
        self.right = Self.nonEmpty(right)
        self.multiplier = IBWireSentinels.normalizeOptionalDouble(multiplier)
        self.exchange = exchange
        self.primaryExch = Self.nonEmpty(primaryExch)
        self.currency = currency
        self.localSymbol = Self.nonEmpty(localSymbol)
        self.tradingClass = Self.nonEmpty(tradingClass)
        self.secIdType = Self.nonEmpty(secIdType)
        self.secId = Self.nonEmpty(secId)
        self.description = Self.nonEmpty(description)
        self.issuerId = Self.nonEmpty(issuerId)
        self.deltaNeutralContract = deltaNeutralContract
        self.includeExpired = includeExpired
        self.comboLegsDescrip = Self.nonEmpty(comboLegsDescrip)
        self.comboLegs = comboLegs
        self.lastTradeDate = Self.nonEmpty(lastTradeDate)
    }

    /// Creates a wire contract from a validated `KeelDomain.Contract` (and optional `BAG` combo legs).
    public init(domainContract: Contract, comboLegs: [ComboOrderLeg] = []) {
        if !comboLegs.isEmpty {
            self.init(
                conId: domainContract.conId.map(Int32.init),
                symbol: domainContract.symbol,
                secType: "BAG",
                exchange: domainContract.exchange,
                primaryExch: domainContract.primaryExchange,
                currency: domainContract.currency,
                comboLegs: comboLegs.map(IBWireComboLeg.init(domainLeg:))
            )
        } else if let opt = domainContract.option {
            self.init(
                conId: domainContract.conId.map(Int32.init),
                symbol: domainContract.symbol,
                secType: "OPT",
                lastTradeDateOrContractMonth: opt.expiry,
                strike: opt.strike,
                right: opt.right.rawValue,
                multiplier: Double(opt.multiplier),
                exchange: domainContract.exchange,
                primaryExch: domainContract.primaryExchange,
                currency: domainContract.currency,
                tradingClass: opt.tradingClass
            )
        } else {
            self.init(
                conId: domainContract.conId.map(Int32.init),
                symbol: domainContract.symbol,
                secType: domainContract.kind.ibSecType,
                exchange: domainContract.exchange,
                primaryExch: domainContract.primaryExchange,
                currency: domainContract.currency
            )
        }
    }

    /// Multiplier formatted cleanly as an integer or decimal string for classic wire fields (e.g. `"100"`).
    public var classicMultiplierString: String {
        guard let multiplier else { return "" }
        if multiplier.rounded(.towardZero) == multiplier,
           multiplier >= Double(Int.min),
           multiplier <= Double(Int.max) {
            return String(Int(multiplier))
        }
        return String(multiplier)
    }

    public static func parseMultiplier(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        return IBWireSentinels.parseOptionalDecimalDouble(raw)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, conId)
        writer.writeNonEmptyString(fieldNumber: 2, symbol)
        writer.writeNonEmptyString(fieldNumber: 3, secType)
        writer.writeNonEmptyString(fieldNumber: 4, lastTradeDateOrContractMonth)
        writer.writeDouble(fieldNumber: 5, strike)
        writer.writeNonEmptyString(fieldNumber: 6, right)
        writer.writeDouble(fieldNumber: 7, multiplier)
        writer.writeNonEmptyString(fieldNumber: 8, exchange)
        writer.writeNonEmptyString(fieldNumber: 9, primaryExch)
        writer.writeNonEmptyString(fieldNumber: 10, currency)
        writer.writeNonEmptyString(fieldNumber: 11, localSymbol)
        writer.writeNonEmptyString(fieldNumber: 12, tradingClass)
        writer.writeNonEmptyString(fieldNumber: 13, secIdType)
        writer.writeNonEmptyString(fieldNumber: 14, secId)
        writer.writeNonEmptyString(fieldNumber: 15, description)
        writer.writeNonEmptyString(fieldNumber: 16, issuerId)
        if let deltaNeutralContract {
            writer.writeNestedMessage(fieldNumber: 17) { deltaNeutralContract.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 18, includeExpired)
        writer.writeNonEmptyString(fieldNumber: 19, comboLegsDescrip)
        for leg in comboLegs {
            writer.writeNestedMessage(fieldNumber: 20) { leg.encodeProto(into: &$0) }
        }
        writer.writeNonEmptyString(fieldNumber: 21, lastTradeDate)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireContract {
        var c = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                let id = try reader.readInt32()
                c.conId = (id == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(id)
            case (2, .lengthDelimited): c.symbol = try reader.readString()
            case (3, .lengthDelimited): c.secType = try reader.readString()
            case (4, .lengthDelimited): c.lastTradeDateOrContractMonth = nonEmpty(try reader.readString())
            case (5, .fixed64):
                let strike = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
                c.strike = strike
            case (6, .lengthDelimited): c.right = nonEmpty(try reader.readString())
            case (7, .fixed64): c.multiplier = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (8, .lengthDelimited): c.exchange = try reader.readString()
            case (9, .lengthDelimited): c.primaryExch = nonEmpty(try reader.readString())
            case (10, .lengthDelimited): c.currency = try reader.readString()
            case (11, .lengthDelimited): c.localSymbol = nonEmpty(try reader.readString())
            case (12, .lengthDelimited): c.tradingClass = nonEmpty(try reader.readString())
            case (13, .lengthDelimited): c.secIdType = nonEmpty(try reader.readString())
            case (14, .lengthDelimited): c.secId = nonEmpty(try reader.readString())
            case (15, .lengthDelimited): c.description = nonEmpty(try reader.readString())
            case (16, .lengthDelimited): c.issuerId = nonEmpty(try reader.readString())
            case (17, .lengthDelimited):
                var sub = try reader.readSubmessage()
                c.deltaNeutralContract = try IBWireDeltaNeutralContract.decodeProto(from: &sub)
            case (18, .varint):
                c.includeExpired = try reader.readBool()
            case (19, .lengthDelimited): c.comboLegsDescrip = nonEmpty(try reader.readString())
            case (20, .lengthDelimited):
                var sub = try reader.readSubmessage()
                c.comboLegs.append(try IBWireComboLeg.decodeProto(from: &sub))
            case (21, .lengthDelimited): c.lastTradeDate = nonEmpty(try reader.readString())
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        if c.strike == 0 && c.secType != "OPT" {
            c.strike = nil
        }
        return c
    }

    // MARK: - Classic Contract Field Helpers

    /// Writes the standard 12-field classic contract header (`conId..tradingClass`).
    public func writeClassicStandardFields(
        into writer: inout ClassicFieldWriter,
        includePrimaryExch: Bool = true
    ) throws {
        writer.writeInt32(conId ?? 0)
        try writer.writeString(symbol)
        try writer.writeString(secType)
        try writer.writeString(lastTradeDateOrContractMonth ?? "")
        writer.writeOptionalDouble(strike)
        try writer.writeString(right ?? "")
        try writer.writeString(classicMultiplierString)
        try writer.writeString(exchange)
        if includePrimaryExch {
            try writer.writeString(primaryExch ?? "")
        }
        try writer.writeString(currency)
        try writer.writeString(localSymbol ?? "")
        try writer.writeString(tradingClass ?? "")
    }

    /// Reads the standard 12-field classic contract header (`conId..tradingClass`).
    public static func readClassicStandardFields(
        from reader: inout ClassicFieldReader,
        includePrimaryExch: Bool = true
    ) throws -> IBWireContract {
        let conId = try reader.readInt32()
        let symbol = try reader.readString()
        let secType = try reader.readString()
        let expiry = try reader.readOptionalString()
        let strike = try reader.readOptionalDouble()
        let right = try reader.readOptionalString()
        let multiplier = parseMultiplier(try reader.readOptionalString())
        let exchange = try reader.readString()
        let primaryExch = includePrimaryExch ? try reader.readOptionalString() : nil
        let currency = try reader.readString()
        let localSymbol = try reader.readOptionalString()
        let tradingClass = try reader.readOptionalString()
        return IBWireContract(
            conId: conId == 0 ? nil : conId,
            symbol: symbol,
            secType: secType,
            lastTradeDateOrContractMonth: expiry,
            strike: strike,
            right: right,
            multiplier: multiplier,
            exchange: exchange,
            primaryExch: primaryExch,
            currency: currency,
            localSymbol: localSymbol,
            tradingClass: tradingClass
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// Account trading ineligibility reason (`IneligibilityReason`, tags `1..2`, `sv >= 186`).
public struct IBWireIneligibilityReason: Sendable, Equatable, Hashable {
    public var id: String
    public var description: String

    public init(id: String, description: String) {
        self.id = id
        self.description = description
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, id)
        writer.writeNonEmptyString(fieldNumber: 2, description)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireIneligibilityReason {
        var id = ""
        var desc = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): id = try reader.readString()
            case (2, .lengthDelimited): desc = try reader.readString()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBWireIneligibilityReason(id: id, description: desc)
    }
}

/// Wire contract details (`ContractDetails`, tags `1..26`, `58`, `62..65`; `IB-INTERFACES.md` §2.1, `GATEWAY-FACTS.md` §Hours).
public struct IBWireContractDetails: Sendable, Equatable, Hashable {
    public var marketName: String?
    public var minTick: Decimal?
    public var orderTypes: String?
    public var validExchanges: String?
    public var priceMagnifier: Int32?
    public var underConId: Int32?
    public var longName: String?
    public var contractMonth: String?
    public var industry: String?
    public var category: String?
    public var subcategory: String?
    public var timeZoneId: String?
    public var tradingHours: String?
    public var liquidHours: String?
    public var evRule: String?
    public var evMultiplier: Double?
    public var secIdList: [String: String]
    public var aggGroup: Int32?
    public var underSymbol: String?
    public var underSecType: String?
    public var marketRuleIds: String?
    public var realExpirationDate: String?
    public var stockType: String?
    public var minSize: Decimal?
    public var sizeIncrement: Decimal?
    public var suggestedSizeIncrement: Decimal?
    public var ineligibilityReasonList: [IBWireIneligibilityReason]
    public var minAlgoSize: Decimal?
    public var lastPricePrecision: Decimal?
    public var lastSizePrecision: Decimal?
    /// How an option is settled, in the Gateway's words. `OptionSettlement` reads it.
    public var settlementMethod: String?

    public init(
        marketName: String? = nil,
        minTick: Decimal? = nil,
        orderTypes: String? = nil,
        validExchanges: String? = nil,
        priceMagnifier: Int32? = nil,
        underConId: Int32? = nil,
        longName: String? = nil,
        contractMonth: String? = nil,
        industry: String? = nil,
        category: String? = nil,
        subcategory: String? = nil,
        timeZoneId: String? = nil,
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        evRule: String? = nil,
        evMultiplier: Double? = nil,
        secIdList: [String: String] = [:],
        aggGroup: Int32? = nil,
        underSymbol: String? = nil,
        underSecType: String? = nil,
        marketRuleIds: String? = nil,
        realExpirationDate: String? = nil,
        stockType: String? = nil,
        minSize: Decimal? = nil,
        sizeIncrement: Decimal? = nil,
        suggestedSizeIncrement: Decimal? = nil,
        ineligibilityReasonList: [IBWireIneligibilityReason] = [],
        minAlgoSize: Decimal? = nil,
        lastPricePrecision: Decimal? = nil,
        lastSizePrecision: Decimal? = nil,
        settlementMethod: String? = nil
    ) {
        self.marketName = Self.nonEmpty(marketName)
        self.minTick = minTick
        self.orderTypes = Self.nonEmpty(orderTypes)
        self.validExchanges = Self.nonEmpty(validExchanges)
        self.priceMagnifier = IBWireSentinels.normalizeOptionalInt32(priceMagnifier)
        self.underConId = (underConId == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(underConId)
        self.longName = Self.nonEmpty(longName)
        self.contractMonth = Self.nonEmpty(contractMonth)
        self.industry = Self.nonEmpty(industry)
        self.category = Self.nonEmpty(category)
        self.subcategory = Self.nonEmpty(subcategory)
        self.timeZoneId = Self.nonEmpty(timeZoneId)
        self.tradingHours = Self.nonEmpty(tradingHours)
        self.liquidHours = Self.nonEmpty(liquidHours)
        self.evRule = Self.nonEmpty(evRule)
        self.evMultiplier = IBWireSentinels.normalizeOptionalDouble(evMultiplier)
        self.secIdList = secIdList
        self.aggGroup = IBWireSentinels.normalizeOptionalInt32(aggGroup)
        self.underSymbol = Self.nonEmpty(underSymbol)
        self.underSecType = Self.nonEmpty(underSecType)
        self.marketRuleIds = Self.nonEmpty(marketRuleIds)
        self.realExpirationDate = Self.nonEmpty(realExpirationDate)
        self.stockType = Self.nonEmpty(stockType)
        self.minSize = minSize
        self.sizeIncrement = sizeIncrement
        self.suggestedSizeIncrement = suggestedSizeIncrement
        self.ineligibilityReasonList = ineligibilityReasonList
        self.minAlgoSize = minAlgoSize
        self.lastPricePrecision = lastPricePrecision
        self.lastSizePrecision = lastSizePrecision
        self.settlementMethod = Self.nonEmpty(settlementMethod)
    }

    public var minTickDouble: Double? {
        minTick.map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    public var parsedMarketRuleIds: [Int] {
        guard let marketRuleIds else { return [] }
        return marketRuleIds
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    public var parsedOrderTypes: [String] {
        guard let orderTypes else { return [] }
        return orderTypes
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, marketName)
        writer.writeNonEmptyString(fieldNumber: 2, minTick.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 3, orderTypes)
        writer.writeNonEmptyString(fieldNumber: 4, validExchanges)
        writer.writeInt32(fieldNumber: 5, priceMagnifier)
        writer.writeInt32(fieldNumber: 6, underConId)
        writer.writeNonEmptyString(fieldNumber: 7, longName)
        writer.writeNonEmptyString(fieldNumber: 8, contractMonth)
        writer.writeNonEmptyString(fieldNumber: 9, industry)
        writer.writeNonEmptyString(fieldNumber: 10, category)
        writer.writeNonEmptyString(fieldNumber: 11, subcategory)
        writer.writeNonEmptyString(fieldNumber: 12, timeZoneId)
        writer.writeNonEmptyString(fieldNumber: 13, tradingHours)
        writer.writeNonEmptyString(fieldNumber: 14, liquidHours)
        writer.writeNonEmptyString(fieldNumber: 15, evRule)
        writer.writeDouble(fieldNumber: 16, evMultiplier)
        writer.writeStringMap(fieldNumber: 17, secIdList)
        writer.writeInt32(fieldNumber: 18, aggGroup)
        writer.writeNonEmptyString(fieldNumber: 19, underSymbol)
        writer.writeNonEmptyString(fieldNumber: 20, underSecType)
        writer.writeNonEmptyString(fieldNumber: 21, marketRuleIds)
        writer.writeNonEmptyString(fieldNumber: 22, realExpirationDate)
        writer.writeNonEmptyString(fieldNumber: 23, stockType)
        writer.writeNonEmptyString(fieldNumber: 24, minSize.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 25, sizeIncrement.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 26, suggestedSizeIncrement.map(IBWireSentinels.formatDecimal))
        for reason in ineligibilityReasonList {
            writer.writeNestedMessage(fieldNumber: 58) { reason.encodeProto(into: &$0) }
        }
        writer.writeNonEmptyString(fieldNumber: 62, minAlgoSize.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 63, lastPricePrecision.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 64, lastSizePrecision.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 65, settlementMethod)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireContractDetails {
        var details = IBWireContractDetails()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): details.marketName = nonEmpty(try reader.readString())
            case (2, .lengthDelimited): details.minTick = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (3, .lengthDelimited): details.orderTypes = nonEmpty(try reader.readString())
            case (4, .lengthDelimited): details.validExchanges = nonEmpty(try reader.readString())
            case (5, .varint): details.priceMagnifier = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (6, .varint):
                let u = try reader.readInt32()
                details.underConId = (u == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(u)
            case (7, .lengthDelimited): details.longName = nonEmpty(try reader.readString())
            case (8, .lengthDelimited): details.contractMonth = nonEmpty(try reader.readString())
            case (9, .lengthDelimited): details.industry = nonEmpty(try reader.readString())
            case (10, .lengthDelimited): details.category = nonEmpty(try reader.readString())
            case (11, .lengthDelimited): details.subcategory = nonEmpty(try reader.readString())
            case (12, .lengthDelimited): details.timeZoneId = nonEmpty(try reader.readString())
            case (13, .lengthDelimited): details.tradingHours = nonEmpty(try reader.readString())
            case (14, .lengthDelimited): details.liquidHours = nonEmpty(try reader.readString())
            case (15, .lengthDelimited): details.evRule = nonEmpty(try reader.readString())
            case (16, .fixed64): details.evMultiplier = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (17, .lengthDelimited): try reader.readStringMapEntry(into: &details.secIdList)
            case (18, .varint): details.aggGroup = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (19, .lengthDelimited): details.underSymbol = nonEmpty(try reader.readString())
            case (20, .lengthDelimited): details.underSecType = nonEmpty(try reader.readString())
            case (21, .lengthDelimited): details.marketRuleIds = nonEmpty(try reader.readString())
            case (22, .lengthDelimited): details.realExpirationDate = nonEmpty(try reader.readString())
            case (23, .lengthDelimited): details.stockType = nonEmpty(try reader.readString())
            case (24, .lengthDelimited): details.minSize = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (25, .lengthDelimited): details.sizeIncrement = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (26, .lengthDelimited): details.suggestedSizeIncrement = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (58, .lengthDelimited):
                var sub = try reader.readSubmessage()
                details.ineligibilityReasonList.append(try IBWireIneligibilityReason.decodeProto(from: &sub))
            case (62, .lengthDelimited): details.minAlgoSize = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (63, .lengthDelimited): details.lastPricePrecision = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (64, .lengthDelimited): details.lastSizePrecision = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (65, .lengthDelimited): details.settlementMethod = nonEmpty(try reader.readString())
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return details
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// Symbol-search match description (`ContractDescription`, tags `1..2`).
public struct IBWireContractDescription: Sendable, Equatable, Hashable {
    public var contract: IBWireContract
    public var derivativeSecTypes: [String]

    public init(contract: IBWireContract, derivativeSecTypes: [String] = []) {
        self.contract = contract
        self.derivativeSecTypes = derivativeSecTypes
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNestedMessage(fieldNumber: 1) { contract.encodeProto(into: &$0) }
        writer.writeRepeatedStrings(fieldNumber: 2, derivativeSecTypes)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireContractDescription {
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var derivs: [String] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (2, .lengthDelimited):
                derivs.append(try reader.readString())
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBWireContractDescription(contract: contract, derivativeSecTypes: derivs)
    }
}

/// One tier of a `MarketRule` price-increment table (`PriceIncrement`, tags `1..2`).
public struct IBWirePriceIncrement: Sendable, Equatable, Hashable {
    public var lowEdge: Double
    public var increment: Double

    public init(lowEdge: Double, increment: Double) {
        self.lowEdge = lowEdge
        self.increment = increment
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeDouble(fieldNumber: 1, lowEdge)
        writer.writeDouble(fieldNumber: 2, increment)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWirePriceIncrement {
        var lowEdge: Double = 0
        var increment: Double = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .fixed64): lowEdge = try reader.readDouble()
            case (2, .fixed64): increment = try reader.readDouble()
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBWirePriceIncrement(lowEdge: lowEdge, increment: increment)
    }
}

// MARK: - Outgoing Contract Requests

/// `REQ_CONTRACT_DATA` (`OUT 9`, Protobuf from `sv 205`).
public struct IBContractDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract

    public init(reqId: Int32, contract: IBWireContract) {
        self.reqId = reqId
        self.contract = contract
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBContractDataRequest {
        var reqId: Int32 = 0
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBContractDataRequest(reqId: reqId, contract: contract)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt(8) // VERSION = 8
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeBool(contract.includeExpired ?? false)
        try writer.writeString(contract.secIdType ?? "")
        try writer.writeString(contract.secId ?? "")
        if serverVersion >= .bondIssuerId {
            try writer.writeString(contract.issuerId ?? "")
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBContractDataRequest {
        _ = try reader.readInt() // VERSION = 8
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let includeExpired = try reader.readBool()
        contract.includeExpired = includeExpired ? true : nil
        contract.secIdType = try reader.readOptionalString()
        contract.secId = try reader.readOptionalString()
        if serverVersion >= .bondIssuerId, reader.hasMore {
            contract.issuerId = try reader.readOptionalString()
        }
        return IBContractDataRequest(reqId: reqId, contract: contract)
    }
}

/// `CANCEL_CONTRACT_DATA` (`OUT 106`, Protobuf-only, requires `sv >= 215`).
public struct IBCancelContractDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelContractDataRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelContractDataRequest(reqId: reqId)
    }
}

/// `REQ_MATCHING_SYMBOLS` (`OUT 81`, Protobuf from `sv 212`).
public struct IBMatchingSymbolsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var pattern: String

    public init(reqId: Int32, pattern: String) {
        self.reqId = reqId
        self.pattern = pattern
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, pattern)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMatchingSymbolsRequest {
        var reqId: Int32 = 0
        var pattern = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): pattern = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMatchingSymbolsRequest(reqId: reqId, pattern: pattern)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(pattern)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMatchingSymbolsRequest {
        IBMatchingSymbolsRequest(reqId: try reader.readInt32(), pattern: try reader.readString())
    }
}

/// `REQ_SEC_DEF_OPT_PARAMS` (`OUT 78`, Protobuf from `sv 212`).
public struct IBSecDefOptParamsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var underlyingSymbol: String
    public var futFopExchange: String
    public var underlyingSecType: String
    public var underlyingConId: Int32

    public init(
        reqId: Int32,
        underlyingSymbol: String,
        futFopExchange: String = "",
        underlyingSecType: String = "STK",
        underlyingConId: Int32
    ) {
        self.reqId = reqId
        self.underlyingSymbol = underlyingSymbol
        self.futFopExchange = futFopExchange
        self.underlyingSecType = underlyingSecType
        self.underlyingConId = underlyingConId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, underlyingSymbol)
        writer.writeNonEmptyString(fieldNumber: 3, futFopExchange)
        writer.writeNonEmptyString(fieldNumber: 4, underlyingSecType)
        writer.writeInt32(fieldNumber: 5, underlyingConId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSecDefOptParamsRequest {
        var reqId: Int32 = 0
        var symbol = ""
        var exch = ""
        var secType = ""
        var conId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): symbol = try reader.readString()
            case (3, .lengthDelimited): exch = try reader.readString()
            case (4, .lengthDelimited): secType = try reader.readString()
            case (5, .varint): conId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSecDefOptParamsRequest(
            reqId: reqId,
            underlyingSymbol: symbol,
            futFopExchange: exch,
            underlyingSecType: secType,
            underlyingConId: conId
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(underlyingSymbol)
        try writer.writeString(futFopExchange)
        try writer.writeString(underlyingSecType)
        writer.writeInt32(underlyingConId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSecDefOptParamsRequest {
        IBSecDefOptParamsRequest(
            reqId: try reader.readInt32(),
            underlyingSymbol: try reader.readString(),
            futFopExchange: try reader.readString(),
            underlyingSecType: try reader.readString(),
            underlyingConId: try reader.readInt32()
        )
    }
}

/// `REQ_MARKET_RULE` (`OUT 91`, Protobuf from `sv 212`).
public struct IBMarketRuleRequest: Sendable, Equatable, Hashable {
    public var marketRuleId: Int32

    public init(marketRuleId: Int32) {
        self.marketRuleId = marketRuleId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, marketRuleId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketRuleRequest {
        var ruleId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ruleId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketRuleRequest(marketRuleId: ruleId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(marketRuleId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketRuleRequest {
        IBMarketRuleRequest(marketRuleId: try reader.readInt32())
    }
}

// MARK: - Incoming Contract Events

/// `CONTRACT_DATA` (`IN 10`).
public struct IBContractDataEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var contractDetails: IBWireContractDetails

    public init(
        reqId: Int32,
        contract: IBWireContract,
        contractDetails: IBWireContractDetails
    ) {
        self.reqId = reqId
        self.contract = contract
        self.contractDetails = contractDetails
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 3) { contractDetails.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBContractDataEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var details = IBWireContractDetails()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                details = try IBWireContractDetails.decodeProto(from: &sub)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBContractDataEvent(reqId: reqId, contract: contract, contractDetails: details)
    }

    /// Encodes `CONTRACT_DATA` in classic field order (`sv >= 176`, no leading `version` field since `sv >= 164`).
    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(reqId)
        try writer.writeString(contract.symbol)
        try writer.writeString(contract.secType)
        try writer.writeString(contract.lastTradeDateOrContractMonth ?? "")
        if serverVersion >= .lastTradeDate {
            try writer.writeString(contract.lastTradeDate ?? "")
        }
        writer.writeOptionalDouble(contract.strike)
        try writer.writeString(contract.right ?? "")
        try writer.writeString(contract.exchange)
        try writer.writeString(contract.currency)
        try writer.writeString(contract.localSymbol ?? "")
        try writer.writeString(contractDetails.marketName ?? "")
        try writer.writeString(contract.tradingClass ?? "")
        writer.writeInt32(contract.conId ?? 0)
        writer.writeDecimal(contractDetails.minTick)
        try writer.writeString(contract.classicMultiplierString)
        try writer.writeString(contractDetails.orderTypes ?? "")
        try writer.writeString(contractDetails.validExchanges ?? "")
        writer.writeOptionalInt32(contractDetails.priceMagnifier)
        writer.writeInt32(contractDetails.underConId ?? 0)
        try writer.writeRawUTF8String(contractDetails.longName ?? "")
        try writer.writeString(contract.primaryExch ?? "")
        try writer.writeString(contractDetails.contractMonth ?? "")
        try writer.writeString(contractDetails.industry ?? "")
        try writer.writeString(contractDetails.category ?? "")
        try writer.writeString(contractDetails.subcategory ?? "")
        try writer.writeString(contractDetails.timeZoneId ?? "")
        try writer.writeString(contractDetails.tradingHours ?? "")
        try writer.writeString(contractDetails.liquidHours ?? "")
        try writer.writeString(contractDetails.evRule ?? "")
        writer.writeOptionalDouble(contractDetails.evMultiplier)

        let sortedSecIds = contractDetails.secIdList.keys.sorted()
        writer.writeInt(sortedSecIds.count)
        for key in sortedSecIds {
            try writer.writeString(key)
            try writer.writeString(contractDetails.secIdList[key] ?? "")
        }

        writer.writeOptionalInt32(contractDetails.aggGroup)
        try writer.writeString(contractDetails.underSymbol ?? "")
        try writer.writeString(contractDetails.underSecType ?? "")
        try writer.writeString(contractDetails.marketRuleIds ?? "")
        try writer.writeString(contractDetails.realExpirationDate ?? "")
        try writer.writeString(contractDetails.stockType ?? "")
        writer.writeDecimal(contractDetails.minSize)
        writer.writeDecimal(contractDetails.sizeIncrement)
        writer.writeDecimal(contractDetails.suggestedSizeIncrement)

        if serverVersion >= .ineligibilityReasons {
            writer.writeInt(contractDetails.ineligibilityReasonList.count)
            for reason in contractDetails.ineligibilityReasonList {
                try writer.writeString(reason.id)
                try writer.writeRawUTF8String(reason.description)
            }
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBContractDataEvent {
        let reqId = try reader.readInt32()
        let symbol = try reader.readString()
        let secType = try reader.readString()
        let lastTradeDateOrMonth = try reader.readOptionalString()
        let lastTradeDate = (serverVersion >= .lastTradeDate) ? try reader.readOptionalString() : nil
        let strike = try reader.readOptionalDouble()
        let right = try reader.readOptionalString()
        let exchange = try reader.readString()
        let currency = try reader.readString()
        let localSymbol = try reader.readOptionalString()
        let marketName = try reader.readOptionalString()
        let tradingClass = try reader.readOptionalString()
        let conId = try reader.readInt32()
        let minTick = try reader.readOptionalDecimal()
        let multiplier = IBWireContract.parseMultiplier(try reader.readOptionalString())
        let orderTypes = try reader.readOptionalString()
        let validExchanges = try reader.readOptionalString()
        let priceMagnifier = try reader.readOptionalInt32()
        let underConIdRaw = try reader.readInt32()
        let longName = try reader.readUnicodeUnescapedString()
        let primaryExch = try reader.readOptionalString()
        let contractMonth = try reader.readOptionalString()
        let industry = try reader.readOptionalString()
        let category = try reader.readOptionalString()
        let subcategory = try reader.readOptionalString()
        let timeZoneId = try reader.readOptionalString()
        let tradingHours = try reader.readOptionalString()
        let liquidHours = try reader.readOptionalString()
        let evRule = try reader.readOptionalString()
        let evMultiplier = try reader.readOptionalDouble()

        let secIdCount = try reader.readInt()
        var secIdList: [String: String] = [:]
        if secIdCount > 0 {
            for _ in 0..<secIdCount {
                let k = try reader.readString()
                let v = try reader.readString()
                secIdList[k] = v
            }
        }

        let aggGroup = try reader.readOptionalInt32()
        let underSymbol = try reader.readOptionalString()
        let underSecType = try reader.readOptionalString()
        let marketRuleIds = try reader.readOptionalString()
        let realExpirationDate = try reader.readOptionalString()
        let stockType = try reader.readOptionalString()
        let minSize = try reader.readOptionalDecimal()
        let sizeIncrement = try reader.readOptionalDecimal()
        let suggestedSizeIncrement = try reader.readOptionalDecimal()

        var reasons: [IBWireIneligibilityReason] = []
        if serverVersion >= .ineligibilityReasons, reader.hasMore {
            let reasonCount = try reader.readInt()
            if reasonCount > 0 {
                for _ in 0..<reasonCount {
                    let id = try reader.readString()
                    let desc = try reader.readUnicodeUnescapedString()
                    reasons.append(IBWireIneligibilityReason(id: id, description: desc))
                }
            }
        }

        let contract = IBWireContract(
            conId: conId == 0 ? nil : conId,
            symbol: symbol,
            secType: secType,
            lastTradeDateOrContractMonth: lastTradeDateOrMonth,
            strike: strike,
            right: right,
            multiplier: multiplier,
            exchange: exchange,
            primaryExch: primaryExch,
            currency: currency,
            localSymbol: localSymbol,
            tradingClass: tradingClass,
            lastTradeDate: lastTradeDate
        )
        let details = IBWireContractDetails(
            marketName: marketName,
            minTick: minTick,
            orderTypes: orderTypes,
            validExchanges: validExchanges,
            priceMagnifier: priceMagnifier,
            underConId: underConIdRaw == 0 ? nil : underConIdRaw,
            longName: longName.isEmpty ? nil : longName,
            contractMonth: contractMonth,
            industry: industry,
            category: category,
            subcategory: subcategory,
            timeZoneId: timeZoneId,
            tradingHours: tradingHours,
            liquidHours: liquidHours,
            evRule: evRule,
            evMultiplier: evMultiplier,
            secIdList: secIdList,
            aggGroup: aggGroup,
            underSymbol: underSymbol,
            underSecType: underSecType,
            marketRuleIds: marketRuleIds,
            realExpirationDate: realExpirationDate,
            stockType: stockType,
            minSize: minSize,
            sizeIncrement: sizeIncrement,
            suggestedSizeIncrement: suggestedSizeIncrement,
            ineligibilityReasonList: reasons
        )
        return IBContractDataEvent(reqId: reqId, contract: contract, contractDetails: details)
    }
}

/// `CONTRACT_DATA_END` (`IN 52`).
public struct IBContractDataEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBContractDataEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBContractDataEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBContractDataEndEvent {
        _ = try reader.readInt() // VERSION
        return IBContractDataEndEvent(reqId: try reader.readInt32())
    }
}

/// `SYMBOL_SAMPLES` (`IN 79`).
public struct IBSymbolSamplesEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contractDescriptions: [IBWireContractDescription]

    public init(reqId: Int32, contractDescriptions: [IBWireContractDescription]) {
        self.reqId = reqId
        self.contractDescriptions = contractDescriptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for desc in contractDescriptions {
            writer.writeNestedMessage(fieldNumber: 2) { desc.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSymbolSamplesEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var descs: [IBWireContractDescription] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                descs.append(try IBWireContractDescription.decodeProto(from: &sub))
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSymbolSamplesEvent(reqId: reqId, contractDescriptions: descs)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(reqId)
        writer.writeInt(contractDescriptions.count)
        for desc in contractDescriptions {
            writer.writeInt32(desc.contract.conId ?? 0)
            try writer.writeString(desc.contract.symbol)
            try writer.writeString(desc.contract.secType)
            try writer.writeString(desc.contract.primaryExch ?? "")
            try writer.writeString(desc.contract.currency)
            writer.writeInt(desc.derivativeSecTypes.count)
            for deriv in desc.derivativeSecTypes {
                try writer.writeString(deriv)
            }
            if serverVersion >= .bondIssuerId {
                try writer.writeRawUTF8String(desc.contract.description ?? "")
                try writer.writeString(desc.contract.issuerId ?? "")
            }
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBSymbolSamplesEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var descs: [IBWireContractDescription] = []
        if count > 0 {
            for _ in 0..<count {
                let conId = try reader.readInt32()
                let symbol = try reader.readString()
                let secType = try reader.readString()
                let primaryExch = try reader.readOptionalString()
                let currency = try reader.readString()
                let derivCount = try reader.readInt()
                var derivs: [String] = []
                if derivCount > 0 {
                    for _ in 0..<derivCount {
                        derivs.append(try reader.readString())
                    }
                }
                var descriptionText: String?
                var issuerId: String?
                if serverVersion >= .bondIssuerId {
                    let d = try reader.readUnicodeUnescapedString()
                    descriptionText = d.isEmpty ? nil : d
                    issuerId = try reader.readOptionalString()
                }
                let contract = IBWireContract(
                    conId: conId == 0 ? nil : conId,
                    symbol: symbol,
                    secType: secType,
                    exchange: "",
                    primaryExch: primaryExch,
                    currency: currency,
                    description: descriptionText,
                    issuerId: issuerId
                )
                descs.append(IBWireContractDescription(contract: contract, derivativeSecTypes: derivs))
            }
        }
        return IBSymbolSamplesEvent(reqId: reqId, contractDescriptions: descs)
    }
}

/// `SECURITY_DEFINITION_OPTION_PARAMETER` (`IN 75`).
public struct IBSecDefOptParameterEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var exchange: String
    public var underlyingConId: Int32
    public var tradingClass: String
    public var multiplier: String
    public var expirations: [String]
    public var strikes: [Double]

    public init(
        reqId: Int32,
        exchange: String,
        underlyingConId: Int32,
        tradingClass: String,
        multiplier: String,
        expirations: [String],
        strikes: [Double]
    ) {
        self.reqId = reqId
        self.exchange = exchange
        self.underlyingConId = underlyingConId
        self.tradingClass = tradingClass
        self.multiplier = multiplier
        self.expirations = expirations
        self.strikes = strikes
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, exchange)
        writer.writeInt32(fieldNumber: 3, underlyingConId)
        writer.writeNonEmptyString(fieldNumber: 4, tradingClass)
        writer.writeNonEmptyString(fieldNumber: 5, multiplier)
        writer.writeRepeatedStrings(fieldNumber: 6, expirations)
        writer.writePackedDouble(fieldNumber: 7, strikes)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSecDefOptParameterEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var exchange = ""
        var underlyingConId: Int32 = 0
        var tradingClass = ""
        var multiplier = ""
        var expirations: [String] = []
        var strikes: [Double] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): exchange = try reader.readString()
            case (3, .varint): underlyingConId = try reader.readInt32()
            case (4, .lengthDelimited): tradingClass = try reader.readString()
            case (5, .lengthDelimited): multiplier = try reader.readString()
            case (6, .lengthDelimited): expirations.append(try reader.readString())
            case (7, _): try reader.readRepeatedDouble(wireType: tag.wireType, into: &strikes)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSecDefOptParameterEvent(
            reqId: reqId,
            exchange: exchange,
            underlyingConId: underlyingConId,
            tradingClass: tradingClass,
            multiplier: multiplier,
            expirations: expirations,
            strikes: strikes
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(exchange)
        writer.writeInt32(underlyingConId)
        try writer.writeString(tradingClass)
        try writer.writeString(multiplier)
        writer.writeInt(expirations.count)
        for exp in expirations {
            try writer.writeString(exp)
        }
        writer.writeInt(strikes.count)
        for strike in strikes {
            try writer.writeDouble(strike)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSecDefOptParameterEvent {
        let reqId = try reader.readInt32()
        let exchange = try reader.readString()
        let underlyingConId = try reader.readInt32()
        let tradingClass = try reader.readString()
        let multiplier = try reader.readString()
        let expCount = try reader.readInt()
        var expirations: [String] = []
        if expCount > 0 {
            for _ in 0..<expCount {
                expirations.append(try reader.readString())
            }
        }
        let strikeCount = try reader.readInt()
        var strikes: [Double] = []
        if strikeCount > 0 {
            for _ in 0..<strikeCount {
                strikes.append(try reader.readDouble())
            }
        }
        return IBSecDefOptParameterEvent(
            reqId: reqId,
            exchange: exchange,
            underlyingConId: underlyingConId,
            tradingClass: tradingClass,
            multiplier: multiplier,
            expirations: expirations,
            strikes: strikes
        )
    }
}

/// `SECURITY_DEFINITION_OPTION_PARAMETER_END` (`IN 76`).
public struct IBSecDefOptParameterEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSecDefOptParameterEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSecDefOptParameterEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSecDefOptParameterEndEvent {
        IBSecDefOptParameterEndEvent(reqId: try reader.readInt32())
    }
}

/// `MARKET_RULE` (`IN 93`).
public struct IBMarketRuleEvent: Sendable, Equatable, Hashable {
    public var marketRuleId: Int32
    public var priceIncrements: [IBWirePriceIncrement]

    public init(marketRuleId: Int32, priceIncrements: [IBWirePriceIncrement]) {
        self.marketRuleId = marketRuleId
        self.priceIncrements = priceIncrements
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, marketRuleId)
        for inc in priceIncrements {
            writer.writeNestedMessage(fieldNumber: 2) { inc.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketRuleEvent {
        var ruleId: Int32 = 0
        var increments: [IBWirePriceIncrement] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint):
                ruleId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                increments.append(try IBWirePriceIncrement.decodeProto(from: &sub))
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketRuleEvent(marketRuleId: ruleId, priceIncrements: increments)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(marketRuleId)
        writer.writeInt(priceIncrements.count)
        for inc in priceIncrements {
            try writer.writeDouble(inc.lowEdge)
            try writer.writeDouble(inc.increment)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketRuleEvent {
        let ruleId = try reader.readInt32()
        let count = try reader.readInt()
        var increments: [IBWirePriceIncrement] = []
        if count > 0 {
            for _ in 0..<count {
                let low = try reader.readDouble()
                let inc = try reader.readDouble()
                increments.append(IBWirePriceIncrement(lowEdge: low, increment: inc))
            }
        }
        return IBMarketRuleEvent(marketRuleId: ruleId, priceIncrements: increments)
    }
}
