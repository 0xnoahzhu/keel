import Foundation

// MARK: - Account, Position & P&L Shared Structures

/// Family code entry (`FamilyCode`, tags `1..2`).
public struct IBFamilyCode: Sendable, Equatable, Hashable {
    public var accountId: String
    public var familyCode: String

    public init(accountId: String, familyCode: String) {
        self.accountId = accountId
        self.familyCode = familyCode
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, accountId)
        writer.writeNonEmptyString(fieldNumber: 2, familyCode)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBFamilyCode {
        var acct = ""
        var code = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): acct = try reader.readString()
            case (2, .lengthDelimited): code = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBFamilyCode(accountId: acct, familyCode: code)
    }
}

// MARK: - Outgoing Account, Position & P&L Requests

/// `REQ_ACCT_DATA` (`OUT 6`, Protobuf from `sv 207`).
public struct IBAccountDataRequest: Sendable, Equatable, Hashable {
    public var subscribe: Bool
    public var acctCode: String

    public init(subscribe: Bool, acctCode: String) {
        self.subscribe = subscribe
        self.acctCode = acctCode
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeTrueBool(fieldNumber: 1, subscribe)
        writer.writeNonEmptyString(fieldNumber: 2, acctCode)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountDataRequest {
        var subscribe = false
        var acct = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): subscribe = try reader.readBool()
            case (2, .lengthDelimited): acct = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountDataRequest(subscribe: subscribe, acctCode: acct)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(2) // VERSION = 2
        writer.writeBool(subscribe)
        try writer.writeString(acctCode)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountDataRequest {
        _ = try reader.readInt()
        return IBAccountDataRequest(subscribe: try reader.readBool(), acctCode: try reader.readString())
    }
}

/// `REQ_ACCOUNT_SUMMARY` (`OUT 62`, Protobuf from `sv 207`).
public struct IBAccountSummaryRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var group: String
    public var tags: String

    public init(reqId: Int32, group: String = "All", tags: String) {
        self.reqId = reqId
        self.group = group
        self.tags = tags
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, group)
        writer.writeNonEmptyString(fieldNumber: 3, tags)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountSummaryRequest {
        var reqId: Int32 = 0
        var group = ""
        var tags = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): group = try reader.readString()
            case (3, .lengthDelimited): tags = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountSummaryRequest(reqId: reqId, group: group, tags: tags)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(group)
        try writer.writeString(tags)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountSummaryRequest {
        _ = try reader.readInt()
        return IBAccountSummaryRequest(
            reqId: try reader.readInt32(),
            group: try reader.readString(),
            tags: try reader.readString()
        )
    }
}

/// `CANCEL_ACCOUNT_SUMMARY` (`OUT 63`, Protobuf from `sv 207`).
public struct IBCancelAccountSummaryRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelAccountSummaryRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelAccountSummaryRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelAccountSummaryRequest {
        _ = try reader.readInt()
        return IBCancelAccountSummaryRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_POSITIONS_MULTI` (`OUT 74`, Protobuf from `sv 207`).
public struct IBPositionsMultiRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var modelCode: String

    public init(reqId: Int32, account: String, modelCode: String = "") {
        self.reqId = reqId
        self.account = account
        self.modelCode = modelCode
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, account)
        writer.writeNonEmptyString(fieldNumber: 3, modelCode)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPositionsMultiRequest {
        var reqId: Int32 = 0
        var acct = ""
        var model = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): acct = try reader.readString()
            case (3, .lengthDelimited): model = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBPositionsMultiRequest(reqId: reqId, account: acct, modelCode: model)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(modelCode)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPositionsMultiRequest {
        _ = try reader.readInt()
        return IBPositionsMultiRequest(
            reqId: try reader.readInt32(),
            account: try reader.readString(),
            modelCode: try reader.readString()
        )
    }
}

/// `CANCEL_POSITIONS_MULTI` (`OUT 75`, Protobuf from `sv 207`).
public struct IBCancelPositionsMultiRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelPositionsMultiRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelPositionsMultiRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelPositionsMultiRequest {
        _ = try reader.readInt()
        return IBCancelPositionsMultiRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_ACCOUNT_UPDATES_MULTI` (`OUT 76`, Protobuf from `sv 207`).
public struct IBAccountUpdatesMultiRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var modelCode: String
    public var ledgerAndNLV: Bool

    public init(reqId: Int32, account: String, modelCode: String = "", ledgerAndNLV: Bool = true) {
        self.reqId = reqId
        self.account = account
        self.modelCode = modelCode
        self.ledgerAndNLV = ledgerAndNLV
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, account)
        writer.writeNonEmptyString(fieldNumber: 3, modelCode)
        writer.writeTrueBool(fieldNumber: 4, ledgerAndNLV)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountUpdatesMultiRequest {
        var reqId: Int32 = 0
        var acct = ""
        var model = ""
        var ledger = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): acct = try reader.readString()
            case (3, .lengthDelimited): model = try reader.readString()
            case (4, .varint): ledger = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountUpdatesMultiRequest(reqId: reqId, account: acct, modelCode: model, ledgerAndNLV: ledger)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(modelCode)
        writer.writeBool(ledgerAndNLV)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountUpdatesMultiRequest {
        _ = try reader.readInt()
        return IBAccountUpdatesMultiRequest(
            reqId: try reader.readInt32(),
            account: try reader.readString(),
            modelCode: try reader.readString(),
            ledgerAndNLV: try reader.readBool()
        )
    }
}

/// `CANCEL_ACCOUNT_UPDATES_MULTI` (`OUT 77`, Protobuf from `sv 207`).
public struct IBCancelAccountUpdatesMultiRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelAccountUpdatesMultiRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelAccountUpdatesMultiRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelAccountUpdatesMultiRequest {
        _ = try reader.readInt()
        return IBCancelAccountUpdatesMultiRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_PNL` (`OUT 92`, Protobuf from `sv 210`).
public struct IBPnLRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var modelCode: String

    public init(reqId: Int32, account: String, modelCode: String = "") {
        self.reqId = reqId
        self.account = account
        self.modelCode = modelCode
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, account)
        writer.writeNonEmptyString(fieldNumber: 3, modelCode)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPnLRequest {
        var reqId: Int32 = 0
        var acct = ""
        var model = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): acct = try reader.readString()
            case (3, .lengthDelimited): model = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBPnLRequest(reqId: reqId, account: acct, modelCode: model)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(modelCode)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPnLRequest {
        IBPnLRequest(reqId: try reader.readInt32(), account: try reader.readString(), modelCode: try reader.readString())
    }
}

/// `CANCEL_PNL` (`OUT 93`, Protobuf from `sv 210`).
public struct IBCancelPnLRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelPnLRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelPnLRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelPnLRequest {
        IBCancelPnLRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_PNL_SINGLE` (`OUT 94`, Protobuf from `sv 210`).
public struct IBPnLSingleRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var modelCode: String
    public var conId: Int32

    public init(reqId: Int32, account: String, modelCode: String = "", conId: Int32) {
        self.reqId = reqId
        self.account = account
        self.modelCode = modelCode
        self.conId = conId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, account)
        writer.writeNonEmptyString(fieldNumber: 3, modelCode)
        writer.writeInt32(fieldNumber: 4, conId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPnLSingleRequest {
        var reqId: Int32 = 0
        var acct = ""
        var model = ""
        var conId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): acct = try reader.readString()
            case (3, .lengthDelimited): model = try reader.readString()
            case (4, .varint): conId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBPnLSingleRequest(reqId: reqId, account: acct, modelCode: model, conId: conId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(modelCode)
        writer.writeInt32(conId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPnLSingleRequest {
        IBPnLSingleRequest(
            reqId: try reader.readInt32(),
            account: try reader.readString(),
            modelCode: try reader.readString(),
            conId: try reader.readInt32()
        )
    }
}

/// `CANCEL_PNL_SINGLE` (`OUT 95`, Protobuf from `sv 210`).
public struct IBCancelPnLSingleRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelPnLSingleRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelPnLSingleRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelPnLSingleRequest {
        IBCancelPnLSingleRequest(reqId: try reader.readInt32())
    }
}

// MARK: - Incoming Account, Position & P&L Events

/// `ACCT_VALUE` (`IN 6`, tags `1..4`; `$LEDGER-` rows with `BASE` and `USD` currency, `GATEWAY-FACTS.md` §Account).
public struct IBAccountValueEvent: Sendable, Equatable, Hashable {
    public var key: String
    public var value: String
    public var currency: String
    public var accountName: String

    public init(key: String, value: String, currency: String, accountName: String) {
        self.key = key
        self.value = value
        self.currency = currency
        self.accountName = accountName
    }

    public var isUSDOrBaseCurrency: Bool {
        currency.isEmpty || currency == "USD" || currency == "BASE"
    }

    /// Strips any leading `"$LEDGER-"` prefix (`GATEWAY-FACTS.md` §Account).
    public var normalizedKey: String {
        if key.hasPrefix("$LEDGER-") {
            return String(key.dropFirst("$LEDGER-".count))
        }
        return key
    }

    public var decimalValue: Decimal? {
        IBWireSentinels.parseOptionalDecimal(value)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, key)
        writer.writeString(fieldNumber: 2, value)
        writer.writeString(fieldNumber: 3, currency)
        writer.writeString(fieldNumber: 4, accountName)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountValueEvent {
        var ev = IBAccountValueEvent(key: "", value: "", currency: "", accountName: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): ev.key = try reader.readString()
            case (2, .lengthDelimited): ev.value = try reader.readString()
            case (3, .lengthDelimited): ev.currency = try reader.readString()
            case (4, .lengthDelimited): ev.accountName = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(2) // VERSION = 2
        try writer.writeString(key)
        try writer.writeString(value)
        try writer.writeString(currency)
        try writer.writeString(accountName)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountValueEvent {
        let ver = try reader.readInt()
        let key = try reader.readString()
        let val = try reader.readString()
        let curr = try reader.readString()
        let acct = (ver >= 2 && reader.hasMore) ? try reader.readString() : ""
        return IBAccountValueEvent(key: key, value: val, currency: curr, accountName: acct)
    }
}

/// `PORTFOLIO_VALUE` (`IN 7`, tags `1..8`).
public struct IBPortfolioValueEvent: Sendable, Equatable, Hashable {
    public var contract: IBWireContract
    public var position: Decimal?
    public var marketPrice: Double
    public var marketValue: Double
    public var averageCost: Double
    public var unrealizedPNL: Double?
    public var realizedPNL: Double?
    public var accountName: String

    public init(
        contract: IBWireContract,
        position: Decimal?,
        marketPrice: Double,
        marketValue: Double,
        averageCost: Double,
        unrealizedPNL: Double? = nil,
        realizedPNL: Double? = nil,
        accountName: String
    ) {
        self.contract = contract
        self.position = position
        self.marketPrice = marketPrice
        self.marketValue = marketValue
        self.averageCost = averageCost
        self.unrealizedPNL = IBWireSentinels.normalizeOptionalDouble(unrealizedPNL)
        self.realizedPNL = IBWireSentinels.normalizeOptionalDouble(realizedPNL)
        self.accountName = accountName
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNestedMessage(fieldNumber: 1) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 2, position.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 3, marketPrice)
        writer.writeDouble(fieldNumber: 4, marketValue)
        writer.writeDouble(fieldNumber: 5, averageCost)
        writer.writeDouble(fieldNumber: 6, unrealizedPNL)
        writer.writeDouble(fieldNumber: 7, realizedPNL)
        writer.writeString(fieldNumber: 8, accountName)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPortfolioValueEvent {
        var ev = IBPortfolioValueEvent(
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            position: nil,
            marketPrice: 0,
            marketValue: 0,
            averageCost: 0,
            accountName: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ev.contract = try IBWireContract.decodeProto(from: &sub)
            case (2, .lengthDelimited): ev.position = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (3, .fixed64): ev.marketPrice = try reader.readDouble()
            case (4, .fixed64): ev.marketValue = try reader.readDouble()
            case (5, .fixed64): ev.averageCost = try reader.readDouble()
            case (6, .fixed64): ev.unrealizedPNL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (7, .fixed64): ev.realizedPNL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (8, .lengthDelimited): ev.accountName = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(8) // VERSION = 8
        writer.writeInt32(contract.conId ?? 0)
        try writer.writeString(contract.symbol)
        try writer.writeString(contract.secType)
        try writer.writeString(contract.lastTradeDateOrContractMonth ?? "")
        writer.writeOptionalDouble(contract.strike)
        try writer.writeString(contract.right ?? "")
        try writer.writeString(contract.classicMultiplierString)
        try writer.writeString(contract.primaryExch ?? "")
        try writer.writeString(contract.currency)
        try writer.writeString(contract.localSymbol ?? "")
        try writer.writeString(contract.tradingClass ?? "")
        writer.writeDecimal(position)
        try writer.writeDouble(marketPrice)
        try writer.writeDouble(marketValue)
        try writer.writeDouble(averageCost)
        writer.writeOptionalDouble(unrealizedPNL)
        writer.writeOptionalDouble(realizedPNL)
        try writer.writeString(accountName)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPortfolioValueEvent {
        let ver = try reader.readInt()
        let conId = try reader.readInt32()
        let sym = try reader.readString()
        let sec = try reader.readString()
        let expiry = try reader.readOptionalString()
        let strike = try reader.readOptionalDouble()
        let right = try reader.readOptionalString()
        let mult = (ver >= 7) ? IBWireContract.parseMultiplier(try reader.readOptionalString()) : nil
        let primExch = (ver >= 7) ? try reader.readOptionalString() : nil
        let curr = try reader.readString()
        let local = try reader.readOptionalString()
        let tClass = (ver >= 8) ? try reader.readOptionalString() : nil
        let pos = try reader.readOptionalDecimal()
        let mktPx = try reader.readDouble()
        let mktVal = try reader.readDouble()
        let avgCost = try reader.readDouble()
        let unreal = try reader.readOptionalDouble()
        let real = try reader.readOptionalDouble()
        let acct = try reader.readString()
        let contract = IBWireContract(
            conId: conId == 0 ? nil : conId,
            symbol: sym,
            secType: sec,
            lastTradeDateOrContractMonth: expiry,
            strike: strike,
            right: right,
            multiplier: mult,
            exchange: "",
            primaryExch: primExch,
            currency: curr,
            localSymbol: local,
            tradingClass: tClass
        )
        return IBPortfolioValueEvent(
            contract: contract,
            position: pos,
            marketPrice: mktPx,
            marketValue: mktVal,
            averageCost: avgCost,
            unrealizedPNL: unreal,
            realizedPNL: real,
            accountName: acct
        )
    }
}

/// `ACCT_UPDATE_TIME` (`IN 8`).
public struct IBAccountUpdateTimeEvent: Sendable, Equatable, Hashable {
    public var timeStamp: String

    public init(timeStamp: String) {
        self.timeStamp = timeStamp
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, timeStamp)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountUpdateTimeEvent {
        var ts = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): ts = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountUpdateTimeEvent(timeStamp: ts)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        try writer.writeString(timeStamp)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountUpdateTimeEvent {
        _ = try reader.readInt()
        return IBAccountUpdateTimeEvent(timeStamp: try reader.readString())
    }
}

/// `ACCT_DOWNLOAD_END` (`IN 54`).
public struct IBAccountDataEndEvent: Sendable, Equatable, Hashable {
    public var accountName: String

    public init(accountName: String) {
        self.accountName = accountName
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, accountName)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountDataEndEvent {
        var acct = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): acct = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountDataEndEvent(accountName: acct)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        try writer.writeString(accountName)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountDataEndEvent {
        _ = try reader.readInt()
        return IBAccountDataEndEvent(accountName: try reader.readString())
    }
}

/// `POSITION_DATA` (`IN 61`, tags `1..4`).
public struct IBPositionEvent: Sendable, Equatable, Hashable {
    public var account: String
    public var contract: IBWireContract
    public var position: Decimal?
    public var avgCost: Double

    public init(
        account: String,
        contract: IBWireContract,
        position: Decimal?,
        avgCost: Double
    ) {
        self.account = account
        self.contract = contract
        self.position = position
        self.avgCost = avgCost
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, account)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, position.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 4, avgCost)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPositionEvent {
        var ev = IBPositionEvent(
            account: "",
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            position: nil,
            avgCost: 0
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): ev.account = try reader.readString()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ev.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited): ev.position = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (4, .fixed64): ev.avgCost = try reader.readDouble()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        try writer.writeString(account)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        writer.writeDecimal(position)
        try writer.writeDouble(avgCost)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPositionEvent {
        let ver = try reader.readInt()
        let acct = try reader.readString()
        let conId = try reader.readInt32()
        let sym = try reader.readString()
        let sec = try reader.readString()
        let expiry = try reader.readOptionalString()
        let strike = try reader.readOptionalDouble()
        let right = try reader.readOptionalString()
        let mult = IBWireContract.parseMultiplier(try reader.readOptionalString())
        let exch = try reader.readString()
        let curr = try reader.readString()
        let local = try reader.readOptionalString()
        let tClass = (ver >= 2) ? try reader.readOptionalString() : nil
        let pos = try reader.readOptionalDecimal()
        let avgCost = (ver >= 3) ? try reader.readDouble() : 0
        let contract = IBWireContract(
            conId: conId == 0 ? nil : conId,
            symbol: sym,
            secType: sec,
            lastTradeDateOrContractMonth: expiry,
            strike: strike,
            right: right,
            multiplier: mult,
            exchange: exch,
            currency: curr,
            localSymbol: local,
            tradingClass: tClass
        )
        return IBPositionEvent(account: acct, contract: contract, position: pos, avgCost: avgCost)
    }
}

/// `POSITION_MULTI` (`IN 71`, tags `1..6`).
public struct IBPositionMultiEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var contract: IBWireContract
    public var position: Decimal?
    public var avgCost: Double
    public var modelCode: String

    public init(
        reqId: Int32,
        account: String,
        contract: IBWireContract,
        position: Decimal?,
        avgCost: Double,
        modelCode: String = ""
    ) {
        self.reqId = reqId
        self.account = account
        self.contract = contract
        self.position = position
        self.avgCost = avgCost
        self.modelCode = modelCode
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, account)
        writer.writeNestedMessage(fieldNumber: 3) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 4, position.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 5, avgCost)
        writer.writeNonEmptyString(fieldNumber: 6, modelCode)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPositionMultiEvent {
        var ev = IBPositionMultiEvent(
            reqId: IBWireSentinels.noValidId,
            account: "",
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            position: nil,
            avgCost: 0
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .lengthDelimited): ev.account = try reader.readString()
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ev.contract = try IBWireContract.decodeProto(from: &sub)
            case (4, .lengthDelimited): ev.position = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (5, .fixed64): ev.avgCost = try reader.readDouble()
            case (6, .lengthDelimited): ev.modelCode = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        writer.writeDecimal(position)
        try writer.writeDouble(avgCost)
        try writer.writeString(modelCode)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPositionMultiEvent {
        _ = try reader.readInt()
        let reqId = try reader.readInt32()
        let acct = try reader.readString()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: false)
        let pos = try reader.readOptionalDecimal()
        let avgCost = try reader.readDouble()
        let model = try reader.readString()
        return IBPositionMultiEvent(
            reqId: reqId,
            account: acct,
            contract: contract,
            position: pos,
            avgCost: avgCost,
            modelCode: model
        )
    }
}

/// `POSITION_MULTI_END` (`IN 72`).
public struct IBPositionMultiEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPositionMultiEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBPositionMultiEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPositionMultiEndEvent {
        _ = try reader.readInt()
        return IBPositionMultiEndEvent(reqId: try reader.readInt32())
    }
}

/// `ACCOUNT_SUMMARY` (`IN 63`, tags `1..5`).
public struct IBAccountSummaryEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var tag: String
    public var value: String
    public var currency: String

    public init(reqId: Int32, account: String, tag: String, value: String, currency: String) {
        self.reqId = reqId
        self.account = account
        self.tag = tag
        self.value = value
        self.currency = currency
    }

    public var decimalValue: Decimal? {
        IBWireSentinels.parseOptionalDecimal(value)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, account)
        writer.writeString(fieldNumber: 3, tag)
        writer.writeString(fieldNumber: 4, value)
        writer.writeString(fieldNumber: 5, currency)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountSummaryEvent {
        var ev = IBAccountSummaryEvent(reqId: IBWireSentinels.noValidId, account: "", tag: "", value: "", currency: "")
        while let fieldTag = try reader.nextTag() {
            switch (fieldTag.fieldNumber, fieldTag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .lengthDelimited): ev.account = try reader.readString()
            case (3, .lengthDelimited): ev.tag = try reader.readString()
            case (4, .lengthDelimited): ev.value = try reader.readString()
            case (5, .lengthDelimited): ev.currency = try reader.readString()
            default: try reader.skipField(wireType: fieldTag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(tag)
        try writer.writeString(value)
        try writer.writeString(currency)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountSummaryEvent {
        _ = try reader.readInt()
        return IBAccountSummaryEvent(
            reqId: try reader.readInt32(),
            account: try reader.readString(),
            tag: try reader.readString(),
            value: try reader.readString(),
            currency: try reader.readString()
        )
    }
}

/// `ACCOUNT_SUMMARY_END` (`IN 64`).
public struct IBAccountSummaryEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountSummaryEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountSummaryEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountSummaryEndEvent {
        _ = try reader.readInt()
        return IBAccountSummaryEndEvent(reqId: try reader.readInt32())
    }
}

/// `ACCOUNT_UPDATE_MULTI` (`IN 73`, tags `1..6`).
public struct IBAccountUpdateMultiEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var account: String
    public var modelCode: String
    public var key: String
    public var value: String
    public var currency: String

    public init(
        reqId: Int32,
        account: String,
        modelCode: String,
        key: String,
        value: String,
        currency: String
    ) {
        self.reqId = reqId
        self.account = account
        self.modelCode = modelCode
        self.key = key
        self.value = value
        self.currency = currency
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, account)
        writer.writeString(fieldNumber: 3, modelCode)
        writer.writeString(fieldNumber: 4, key)
        writer.writeString(fieldNumber: 5, value)
        writer.writeString(fieldNumber: 6, currency)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountUpdateMultiEvent {
        var ev = IBAccountUpdateMultiEvent(reqId: IBWireSentinels.noValidId, account: "", modelCode: "", key: "", value: "", currency: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .lengthDelimited): ev.account = try reader.readString()
            case (3, .lengthDelimited): ev.modelCode = try reader.readString()
            case (4, .lengthDelimited): ev.key = try reader.readString()
            case (5, .lengthDelimited): ev.value = try reader.readString()
            case (6, .lengthDelimited): ev.currency = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        try writer.writeString(account)
        try writer.writeString(modelCode)
        try writer.writeString(key)
        try writer.writeString(value)
        try writer.writeString(currency)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountUpdateMultiEvent {
        _ = try reader.readInt()
        return IBAccountUpdateMultiEvent(
            reqId: try reader.readInt32(),
            account: try reader.readString(),
            modelCode: try reader.readString(),
            key: try reader.readString(),
            value: try reader.readString(),
            currency: try reader.readString()
        )
    }
}

/// `ACCOUNT_UPDATE_MULTI_END` (`IN 74`).
public struct IBAccountUpdateMultiEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAccountUpdateMultiEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAccountUpdateMultiEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAccountUpdateMultiEndEvent {
        _ = try reader.readInt()
        return IBAccountUpdateMultiEndEvent(reqId: try reader.readInt32())
    }
}

/// `PNL` (`IN 94`, tags `1..4`; `DBL_MAX` unset sentinels normalized to `nil`).
public struct IBPnLEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var dailyPnL: Double?
    public var unrealizedPnL: Double?
    public var realizedPnL: Double?

    public init(
        reqId: Int32,
        dailyPnL: Double? = nil,
        unrealizedPnL: Double? = nil,
        realizedPnL: Double? = nil
    ) {
        self.reqId = reqId
        self.dailyPnL = IBWireSentinels.normalizeOptionalDouble(dailyPnL)
        self.unrealizedPnL = IBWireSentinels.normalizeOptionalDouble(unrealizedPnL)
        self.realizedPnL = IBWireSentinels.normalizeOptionalDouble(realizedPnL)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeDouble(fieldNumber: 2, dailyPnL)
        writer.writeDouble(fieldNumber: 3, unrealizedPnL)
        writer.writeDouble(fieldNumber: 4, realizedPnL)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPnLEvent {
        var ev = IBPnLEvent(reqId: IBWireSentinels.noValidId)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .fixed64): ev.dailyPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (3, .fixed64): ev.unrealizedPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (4, .fixed64): ev.realizedPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
        writer.writeOptionalDouble(dailyPnL)
        writer.writeOptionalDouble(unrealizedPnL)
        writer.writeOptionalDouble(realizedPnL)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPnLEvent {
        IBPnLEvent(
            reqId: try reader.readInt32(),
            dailyPnL: try reader.readOptionalDouble(),
            unrealizedPnL: try reader.readOptionalDouble(),
            realizedPnL: try reader.readOptionalDouble()
        )
    }
}

/// `PNL_SINGLE` (`IN 95`, tags `1..6`; `DBL_MAX` `realizedPnL` normalized to `nil`, `GATEWAY-FACTS.md` §Account).
public struct IBPnLSingleEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var position: Decimal?
    public var dailyPnL: Double?
    public var unrealizedPnL: Double?
    public var realizedPnL: Double?
    public var value: Double?

    public init(
        reqId: Int32,
        position: Decimal?,
        dailyPnL: Double? = nil,
        unrealizedPnL: Double? = nil,
        realizedPnL: Double? = nil,
        value: Double? = nil
    ) {
        self.reqId = reqId
        self.position = position
        self.dailyPnL = IBWireSentinels.normalizeOptionalDouble(dailyPnL)
        self.unrealizedPnL = IBWireSentinels.normalizeOptionalDouble(unrealizedPnL)
        self.realizedPnL = IBWireSentinels.normalizeOptionalDouble(realizedPnL)
        self.value = IBWireSentinels.normalizeOptionalDouble(value)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, position.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 3, dailyPnL)
        writer.writeDouble(fieldNumber: 4, unrealizedPnL)
        writer.writeDouble(fieldNumber: 5, realizedPnL)
        writer.writeDouble(fieldNumber: 6, value)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPnLSingleEvent {
        var ev = IBPnLSingleEvent(reqId: IBWireSentinels.noValidId, position: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .lengthDelimited): ev.position = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (3, .fixed64): ev.dailyPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (4, .fixed64): ev.unrealizedPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (5, .fixed64): ev.realizedPnL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (6, .fixed64): ev.value = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
        writer.writeDecimal(position)
        writer.writeOptionalDouble(dailyPnL)
        writer.writeOptionalDouble(unrealizedPnL)
        writer.writeOptionalDouble(realizedPnL)
        writer.writeOptionalDouble(value)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBPnLSingleEvent {
        IBPnLSingleEvent(
            reqId: try reader.readInt32(),
            position: try reader.readOptionalDecimal(),
            dailyPnL: try reader.readOptionalDouble(),
            unrealizedPnL: try reader.readOptionalDouble(),
            realizedPnL: try reader.readOptionalDouble(),
            value: try reader.readOptionalDouble()
        )
    }
}

/// `FAMILY_CODES` (`IN 78`).
public struct IBFamilyCodesEvent: Sendable, Equatable, Hashable {
    public var familyCodes: [IBFamilyCode]

    public init(familyCodes: [IBFamilyCode]) {
        self.familyCodes = familyCodes
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        for fc in familyCodes {
            writer.writeNestedMessage(fieldNumber: 1) { fc.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBFamilyCodesEvent {
        var codes: [IBFamilyCode] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                codes.append(try IBFamilyCode.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBFamilyCodesEvent(familyCodes: codes)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(familyCodes.count)
        for fc in familyCodes {
            try writer.writeString(fc.accountId)
            try writer.writeString(fc.familyCode)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBFamilyCodesEvent {
        let count = try reader.readInt()
        var codes: [IBFamilyCode] = []
        if count > 0 {
            for _ in 0..<count {
                codes.append(IBFamilyCode(accountId: try reader.readString(), familyCode: try reader.readString()))
            }
        }
        return IBFamilyCodesEvent(familyCodes: codes)
    }
}
